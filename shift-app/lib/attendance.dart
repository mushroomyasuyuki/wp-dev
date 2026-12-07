// 勤怠の計算（設計書 §21.4 のうち、打刻から実働時間などを出す部分）。画面に依存しない。
// 金額の計算（給与）はまだ行わない。ここで出すのは、時間と、遅刻・早退などの目安。

import 'models.dart';
import 'rules.dart';

/// 秒を切り捨てて、分の単位にそろえる。
DateTime floorToMinute(DateTime t) => DateTime(t.year, t.month, t.day, t.hour, t.minute);

/// 出勤時刻の丸め。
DateTime roundIn(DateTime t, Store s) => _round(floorToMinute(t), s.punchRoundMin, switch (s.roundMode) {
      RoundMode.employee => _Dir.down,
      RoundMode.nearest => _Dir.nearest,
      RoundMode.employer => _Dir.up,
    });

/// 退勤時刻の丸め。
DateTime roundOut(DateTime t, Store s) => _round(floorToMinute(t), s.punchRoundMin, switch (s.roundMode) {
      RoundMode.employee => _Dir.up,
      RoundMode.nearest => _Dir.nearest,
      RoundMode.employer => _Dir.down,
    });

enum _Dir { down, up, nearest }

DateTime _round(DateTime t, int unit, _Dir dir) {
  if (unit <= 1) return t;
  final total = t.hour * 60 + t.minute;
  final rem = total % unit;
  if (rem == 0) return t;
  final base = total - rem;
  final target = switch (dir) {
    _Dir.down => base,
    _Dir.up => base + unit,
    _Dir.nearest => rem * 2 >= unit ? base + unit : base,
  };
  // 分が24時間を超えても、DateTime が翌日に直してくれる。
  return DateTime(t.year, t.month, t.day, 0, target);
}

/// 22時〜翌5時にあたる分（深夜の時間帯）。休憩は引かない（目安）。
int nightMinutes(DateTime from, DateTime to) {
  if (!to.isAfter(from)) return 0;
  var n = 0;
  var t = from;
  while (t.isBefore(to)) {
    if (t.hour >= 22 || t.hour < 5) n++;
    t = t.add(const Duration(minutes: 1));
  }
  return n;
}

/// 打刻忘れとみなす時間（出勤の打刻から、退勤がないまま経った時間）。
const forgottenOutAfter = Duration(hours: 20);

class DayAttendance {
  DayAttendance({
    required this.record,
    required this.staff,
    required this.date,
    this.type,
    this.scheduledStart,
    this.scheduledEnd,
    required this.roundedIn,
    this.roundedOut,
    required this.breakMin,
    required this.workMin,
    required this.nightMin,
    required this.lateMin,
    required this.earlyLeaveMin,
    required this.overtimeMin,
    required this.forgotOut,
    required this.stillWorking,
  });

  final TimeRecord record;
  final Staff? staff;
  final DateTime date; // 出勤した日（日付の区切りは出勤の時刻で決める）
  final ShiftType? type;
  final DateTime? scheduledStart;
  final DateTime? scheduledEnd;
  final DateTime roundedIn;
  final DateTime? roundedOut;
  final int breakMin;
  final int workMin;
  final int nightMin;
  final int lateMin; // 予定の開始より遅れた分
  final int earlyLeaveMin; // 予定の終了より早く帰った分
  final int overtimeMin; // 予定の終了より遅くまで働いた分
  final bool forgotOut; // 退勤の打刻忘れ
  final bool stillWorking; // いま出勤中
}

/// その人のその日の予定（確定前の下書きも含む）。なければ null。
Assignment? scheduledFor(AppData d, String staffId, DateTime day) {
  for (final p in d.periods) {
    if (p.status == PeriodStatus.collecting) continue;
    final i = p.indexOf(day);
    if (i == null) continue;
    for (final a in p.assignments) {
      if (a.staffId == staffId && a.day == i) return a;
    }
  }
  return null;
}

/// 休憩の分。設定が「自動で差し引く」のとき、区分の休憩と法定の目安の大きいほう。
int breakFor(Store s, ShiftType? type, int spanMin) {
  if (!s.autoBreak) return 0;
  final legal = requiredBreakMin(spanMin, 0);
  final configured = type?.breakMin ?? 0;
  final b = configured > legal ? configured : legal;
  return b > spanMin ? spanMin : b;
}

DayAttendance evaluateRecord(AppData d, TimeRecord r, DateTime now) {
  final store = d.store!;
  final day = DateTime(r.inAt.year, r.inAt.month, r.inAt.day);
  final sched = scheduledFor(d, r.staffId, day);
  final type = sched == null ? null : d.typeById(sched.shiftTypeId);
  DateTime? sStart;
  DateTime? sEnd;
  if (type != null) {
    sStart = DateTime(day.year, day.month, day.day, 0, type.startMin);
    sEnd = DateTime(day.year, day.month, day.day, 0, type.endMin <= type.startMin ? type.endMin + 24 * 60 : type.endMin);
  }
  final rIn = roundIn(r.inAt, store);
  final out = r.outAt;
  final rOut = out == null ? null : roundOut(out, store);
  var span = 0;
  var brk = 0;
  var work = 0;
  var night = 0;
  if (rOut != null && rOut.isAfter(rIn)) {
    span = rOut.difference(rIn).inMinutes;
    brk = breakFor(store, type, span);
    work = span - brk;
    night = nightMinutes(rIn, rOut);
  }
  final late = sStart == null ? 0 : (rIn.isAfter(sStart) ? rIn.difference(sStart).inMinutes : 0);
  final early = (sEnd == null || rOut == null) ? 0 : (rOut.isBefore(sEnd) ? sEnd.difference(rOut).inMinutes : 0);
  final over = (sEnd == null || rOut == null) ? 0 : (rOut.isAfter(sEnd) ? rOut.difference(sEnd).inMinutes : 0);
  final open = out == null;
  final forgot = open && now.difference(r.inAt) > forgottenOutAfter;
  return DayAttendance(
    record: r,
    staff: d.staffById(r.staffId),
    date: day,
    type: type,
    scheduledStart: sStart,
    scheduledEnd: sEnd,
    roundedIn: rIn,
    roundedOut: rOut,
    breakMin: brk,
    workMin: work,
    nightMin: night,
    lateMin: late,
    earlyLeaveMin: early,
    overtimeMin: over,
    forgotOut: forgot,
    stillWorking: open && !forgot,
  );
}

/// その月の打刻（出勤した日が、その月のもの）を、日付→名前の順で。
List<DayAttendance> monthAttendance(AppData d, int year, int month, DateTime now, {String? staffId}) {
  // 締め日が決まっているお店は、その期間（例：12/21〜1/20）の打刻を集める。
  final (start, end) = periodRange(d.store?.closingDay ?? 0, year, month);
  bool inRange(DateTime t) {
    final x = DateTime(t.year, t.month, t.day);
    return !x.isBefore(start) && !x.isAfter(end);
  }

  final list = [
    for (final r in d.records)
      if (inRange(r.inAt) && (staffId == null || r.staffId == staffId)) evaluateRecord(d, r, now),
  ]..sort((a, b) {
      final c = a.record.inAt.compareTo(b.record.inAt);
      return c != 0 ? c : (a.staff?.name ?? '').compareTo(b.staff?.name ?? '');
    });
  return list;
}

/// スタッフごとの月の集計。
class MonthTotal {
  int days = 0;
  int workMin = 0;
  int nightMin = 0;
  int lateCount = 0;
  int earlyLeaveCount = 0;
  int forgotCount = 0;
  int holidayWorkDays = 0;
}

Map<String, MonthTotal> totalsByStaff(AppData d, List<DayAttendance> list) {
  final m = <String, MonthTotal>{};
  for (final a in list) {
    final t = m.putIfAbsent(a.record.staffId, MonthTotal.new);
    t.days++;
    t.workMin += a.workMin;
    t.nightMin += a.nightMin;
    if (a.lateMin > 0) t.lateCount++;
    if (a.earlyLeaveMin > 0) t.earlyLeaveCount++;
    if (a.forgotOut) t.forgotCount++;
    if (d.store != null && isHolidayWorkDay(d.store!, a.date)) t.holidayWorkDays++;
  }
  return m;
}

String minutesLabel(int m) => '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}';

String clockLabel(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';
