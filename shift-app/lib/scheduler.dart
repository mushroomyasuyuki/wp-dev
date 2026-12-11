// 自動作成（設計書 §8）。入力からシフトの割当と不足の一覧を作る、画面に依存しない処理。
//
// ハード制約（必ず守る）
//   H1 ×の日には入れない / H2 固定休には入れない / H3 1人1日1区分まで
//   H4 連勤の上限 / H5 週の上限 / H6 ロック済みの割当は変えない
//   H7 必要人数を超えない / H8 入れる区分以外には入れない
//   （休業日には枠を作らない。未提出者は「入れない」設定なら自動では入れない）
// 評価（できるだけ良くする）
//   不足を最小 → △の割当を少なく → 出勤回数の偏りを小さく → 同じ区分への偏りを小さく

import 'dart:math';

import 'holidays.dart';
import 'models.dart';
import 'rules.dart';

class Shortage {
  Shortage({required this.day, required this.typeId, required this.missing, required this.reason});
  final int day;
  final String typeId;
  final int missing;
  final String reason;
}

class ScheduleResult {
  ScheduleResult({required this.assignments, required this.shortages, required this.maybeCount, required this.okRate});
  final List<Assignment> assignments;
  final List<Shortage> shortages;
  final int maybeCount;
  final int okRate; // 希望どおり（○の日）に入った割合（%）

  int get shortageSlots => shortages.fold(0, (a, s) => a + s.missing);
}

/// その人のその日の希望。自動作成で使えない（未提出で「入れない」）ときは null。
Avail? effectiveAvail(Period p, String staffId, int day) {
  if (!p.submitted.contains(staffId)) {
    return switch (p.policy) {
      UnsubmittedPolicy.exclude => null,
      UnsubmittedPolicy.maybe => Avail.maybe,
      UnsubmittedPolicy.ok => Avail.ok,
    };
  }
  // 提出済みで未入力の日は、迷う（△）として扱う。
  return p.availability[staffId]?[day] ?? Avail.maybe;
}

/// 休業日か。定休日の曜日、または「祝日は休む」設定のときの祝日。
bool isClosed(AppData data, Period p, int day) => isClosedDate(data, p.date(day));

bool isClosedDate(AppData data, DateTime date) {
  final s = data.store;
  return s != null && storeClosedOn(s, date);
}

/// 日付ごとの例外を除いた、ふだんの休み（定休日の曜日、または「祝日は休む」のときの祝日）。
bool isClosedByRule(Store s, DateTime date) {
  if (s.closedWeekdays.contains(date.weekday)) return true;
  return s.closedOnHolidays && isHoliday(date);
}

/// その日を休み／営業にする。ふだんと同じなら、例外の記録は残さない。
void setClosedOn(Store s, DateTime date, bool closed) {
  final key = AppData.dayKey(date);
  s.closedDates.remove(key);
  s.openDates.remove(key);
  if (closed != isClosedByRule(s, date)) (closed ? s.closedDates : s.openDates).add(key);
}

/// 設定を変えたとき、休業日になった日の割当を、確定前の月から取り除く（確定済みの月は変えない）。
void pruneClosedDayAssignments(AppData data) {
  for (final p in data.periods) {
    if (p.status == PeriodStatus.published) continue;
    p.assignments.removeWhere((a) => isClosed(data, p, a.day));
  }
}

/// 割当の状態を持ち、制約を判定する補助クラス。
class _Board {
  _Board(this.data, this.period) {
    for (final s in data.staff) {
      workDays[s.id] = <int>{};
      count[s.id] = 0;
      typeCount[s.id] = {};
    }
    // 前後の期間の割当も、連勤・週の上限の数え方に入れる（期間の境目をまたぐ）。人数や回数には、数えない。
    for (final o in data.periods) {
      if (identical(o, period) || o.id == period.id) continue;
      if (o.end.isBefore(period.start.subtract(const Duration(days: 14))) || o.start.isAfter(period.end.add(const Duration(days: 14)))) continue;
      for (final a in o.assignments) {
        final idx = period.dayNumberOf(o.date(a.day));
        if (idx < 1 || idx > period.length) workDays.putIfAbsent(a.staffId, () => <int>{}).add(idx); // 期間の外の日だけ
      }
    }
  }

  final AppData data;
  final Period period;
  final List<Assignment> list = [];
  final Map<String, Set<int>> workDays = {};
  final Map<String, int> count = {};
  final Map<String, Map<String, int>> typeCount = {};

  void add(Assignment a) {
    list.add(a);
    workDays.putIfAbsent(a.staffId, () => <int>{}).add(a.day);
    count[a.staffId] = (count[a.staffId] ?? 0) + 1;
    final tc = typeCount.putIfAbsent(a.staffId, () => {});
    tc[a.shiftTypeId] = (tc[a.shiftTypeId] ?? 0) + 1;
  }

  void remove(Assignment a) {
    list.remove(a);
    workDays[a.staffId]?.remove(a.day);
    count[a.staffId] = (count[a.staffId] ?? 1) - 1;
    final tc = typeCount[a.staffId];
    if (tc != null) tc[a.shiftTypeId] = (tc[a.shiftTypeId] ?? 1) - 1;
  }

  int filled(int day, String typeId) => list.where((a) => a.day == day && a.shiftTypeId == typeId).length;

  bool worksOn(String staffId, int day) => workDays[staffId]?.contains(day) ?? false;

  /// 連勤：その日を加えたときの連続日数。
  int runIfAdded(String staffId, int day) {
    final days = workDays[staffId] ?? const <int>{};
    var before = 0;
    for (var d = day - 1; days.contains(d); d--) {
      before++;
    }
    var after = 0;
    for (var d = day + 1; days.contains(d); d++) {
      after++;
    }
    return before + 1 + after;
  }

  /// 週（月曜はじまり）の出勤日数。その日を加えたとき。
  int weekCountIfAdded(String staffId, int day) {
    final days = workDays[staffId] ?? const <int>{};
    final date = period.date(day);
    final monday = day - (date.weekday - 1);
    var n = 1;
    for (var d = monday; d < monday + 7; d++) {
      if (d != day && days.contains(d)) n++;
    }
    return n;
  }

  /// 希望の時間帯（あれば）に、その勤務区分が収まるか。時間帯がなければ、いつでも収まる。
  bool timeFits(String staffId, int day, String typeId) {
    if (!period.submitted.contains(staffId)) return true;
    final t = period.availTimes[staffId]?[day];
    final type = data.typeById(typeId);
    if (t == null || type == null) return true;
    return t.$1 <= type.startMin && type.endMin <= t.$2;
  }

  /// 制約を満たさない理由。満たすなら null。
  String? blockReason(Staff s, int day, String typeId, {bool allowExcluded = false}) {
    if (!s.active) return '無効';
    if (!s.canWorkType(typeId)) return '区分外';
    if (s.fixedOffWeekdays.contains(period.date(day).weekday)) return '固定休';
    final av = effectiveAvail(period, s.id, day);
    if (av == null && !allowExcluded) return '未提出';
    if (av == Avail.ng) return '×';
    if (!timeFits(s.id, day, typeId)) return '時間が合わない';
    if (worksOn(s.id, day)) return '同じ日に勤務';
    if (runIfAdded(s.id, day) > s.maxConsecutive) return '連勤の上限';
    final w = s.maxPerWeek;
    if (w != null && weekCountIfAdded(s.id, day) > w) return '週の上限';
    return null;
  }
}

/// 自動作成。ロック済みの割当は残し、それ以外は作り直す。seed が同じなら同じ結果になる。
ScheduleResult generateSchedule(AppData data, Period period, {int seed = 1}) {
  final board = _Board(data, period);
  final rnd = Random(seed);
  // 同点のときの順番（seedで決まる）。
  final tiebreak = <String, double>{for (final s in data.staff) s.id: rnd.nextDouble()};

  // H6：ロック済みの割当を先に置く。
  for (final a in period.assignments.where((a) => a.locked)) {
    if (data.staffById(a.staffId) != null && data.typeById(a.shiftTypeId) != null) {
      board.add(Assignment(day: a.day, shiftTypeId: a.shiftTypeId, staffId: a.staffId, locked: true));
    }
  }

  // 枠を列挙する（休業日は除く）。
  final slots = <(int, String)>[];
  for (var day = 1; day <= period.length; day++) {
    if (isClosed(data, period, day)) continue;
    for (final t in data.shiftTypes) {
      final need = data.needOn(period.date(day), t.id) - board.filled(day, t.id);
      for (var i = 0; i < need; i++) {
        slots.add((day, t.id));
      }
    }
  }

  int candidateCount(int day, String typeId) =>
      data.staff.where((s) => board.blockReason(s, day, typeId) == null).length;

  // 候補が少ない枠から埋める。
  final initialCandidates = {for (final sl in slots.toSet()) sl: candidateCount(sl.$1, sl.$2)};
  slots.sort((a, b) {
    final c = initialCandidates[a]!.compareTo(initialCandidates[b]!);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });

  double score(Staff s, int day, String typeId) {
    final av = effectiveAvail(period, s.id, day);
    var sc = 0.0;
    if (av == Avail.maybe) sc += 10;
    sc += 2.0 * (board.count[s.id] ?? 0);
    sc += 0.5 * (board.typeCount[s.id]?[typeId] ?? 0);
    sc += board.runIfAdded(s.id, day) * 0.3; // 短い連勤を好む
    sc += tiebreak[s.id] ?? 0;
    return sc;
  }

  final unfilled = <(int, String)>[];
  for (final (day, typeId) in slots) {
    final cands = data.staff.where((s) => board.blockReason(s, day, typeId) == null).toList();
    if (cands.isEmpty) {
      unfilled.add((day, typeId));
      continue;
    }
    cands.sort((a, b) => score(a, day, typeId).compareTo(score(b, day, typeId)));
    board.add(Assignment(day: day, shiftTypeId: typeId, staffId: cands.first.id));
  }

  // 改善：空いた枠を、同じ日の別区分の人と入れ替えて埋められないか試す。
  final stillUnfilled = <(int, String)>[];
  for (final (day, typeId) in unfilled) {
    if (!_tryFill(board, data, day, typeId, score)) {
      stillUnfilled.add((day, typeId));
    }
  }

  // 不足の一覧と理由。
  final grouped = <(int, String), int>{};
  for (final sl in stillUnfilled) {
    grouped[sl] = (grouped[sl] ?? 0) + 1;
  }
  final shortages = grouped.entries
      .map((e) => Shortage(day: e.key.$1, typeId: e.key.$2, missing: e.value, reason: _reason(board, data, e.key.$1, e.key.$2)))
      .toList()
    ..sort((a, b) => a.day != b.day ? a.day.compareTo(b.day) : a.typeId.compareTo(b.typeId));

  var maybe = 0;
  var ok = 0;
  for (final a in board.list) {
    final av = effectiveAvail(period, a.staffId, a.day);
    if (av == Avail.maybe) maybe++;
    if (av == Avail.ok && period.submitted.contains(a.staffId)) ok++;
  }
  final okRate = board.list.isEmpty ? 0 : (ok * 100 / board.list.length).round();

  board.list.sort((a, b) => a.day != b.day ? a.day.compareTo(b.day) : a.shiftTypeId.compareTo(b.shiftTypeId));
  return ScheduleResult(assignments: board.list, shortages: shortages, maybeCount: maybe, okRate: okRate);
}

bool _tryFill(_Board board, AppData data, int day, String typeId, double Function(Staff, int, String) score) {
  // 1. まだ入れる人がいれば入れる（他の枠を埋めた結果、条件が変わることがある）。
  final direct = data.staff.where((s) => board.blockReason(s, day, typeId) == null).toList();
  if (direct.isNotEmpty) {
    direct.sort((a, b) => score(a, day, typeId).compareTo(score(b, day, typeId)));
    board.add(Assignment(day: day, shiftTypeId: typeId, staffId: direct.first.id));
    return true;
  }
  // 2. 同じ日に別区分で入っている人Xをこの枠に移し、Xの元の枠に別の人Yを入れる。
  final sameDay = board.list.where((a) => a.day == day && a.shiftTypeId != typeId && !a.locked).toList();
  for (final ax in sameDay) {
    final x = data.staffById(ax.staffId);
    if (x == null || !x.canWorkType(typeId)) continue;
    board.remove(ax);
    final ys = data.staff.where((s) => s.id != x.id && board.blockReason(s, day, ax.shiftTypeId) == null).toList();
    if (board.blockReason(x, day, typeId) == null && ys.isNotEmpty) {
      ys.sort((a, b) => score(a, day, ax.shiftTypeId).compareTo(score(b, day, ax.shiftTypeId)));
      board.add(Assignment(day: day, shiftTypeId: typeId, staffId: x.id));
      board.add(Assignment(day: day, shiftTypeId: ax.shiftTypeId, staffId: ys.first.id));
      return true;
    }
    board.add(ax); // 元に戻す
  }
  return false;
}

String _reason(_Board board, AppData data, int day, String typeId) {
  final counts = <String, int>{};
  for (final s in data.staff.where((s) => s.active)) {
    final r = board.blockReason(s, day, typeId);
    if (r != null && r != '無効') counts[r] = (counts[r] ?? 0) + 1;
  }
  if (data.staff.where((s) => s.active && s.canWorkType(typeId)).isEmpty) {
    return 'この区分に入れる人が登録されていません';
  }
  const order = ['×', '未提出', '時間が合わない', '同じ日に勤務', '連勤の上限', '週の上限', '固定休', '区分外'];
  final parts = [for (final k in order) if ((counts[k] ?? 0) > 0) '$k ${counts[k]}人'];
  return parts.isEmpty ? '入れる人がいません' : parts.join('・');
}

/// 今の割当（手で直した後を含む）を評価して、不足と集計を出す。割当は変えない。
ScheduleResult evaluateSchedule(AppData data, Period period) {
  final board = _Board(data, period);
  for (final a in period.assignments) {
    board.add(a);
  }
  final shortages = <Shortage>[];
  for (var day = 1; day <= period.length; day++) {
    if (isClosed(data, period, day)) continue;
    for (final t in data.shiftTypes) {
      final missing = data.needOn(period.date(day), t.id) - board.filled(day, t.id);
      if (missing > 0) {
        shortages.add(Shortage(day: day, typeId: t.id, missing: missing, reason: _reason(board, data, day, t.id)));
      }
    }
  }
  var maybe = 0;
  var ok = 0;
  for (final a in board.list) {
    final av = effectiveAvail(period, a.staffId, a.day);
    if (av == Avail.maybe) maybe++;
    if (av == Avail.ok && period.submitted.contains(a.staffId)) ok++;
  }
  final okRate = board.list.isEmpty ? 0 : (ok * 100 / board.list.length).round();
  return ScheduleResult(assignments: [...period.assignments], shortages: shortages, maybeCount: maybe, okRate: okRate);
}

/// 日別編集の候補。並び順は ○ → △ → 未提出 → ×（設計書 §4.3）。
class Candidate {
  Candidate(this.staff, this.avail, this.block);
  final Staff staff;
  final Avail? avail; // null は未提出
  final String? block; // 制約に当たる理由（null なら問題なし）
}

List<Candidate> candidatesFor(AppData data, Period period, int day, String typeId) {
  final board = _Board(data, period);
  for (final a in period.assignments) {
    board.add(a);
  }
  final list = <Candidate>[];
  for (final s in data.activeStaff) {
    if (board.worksOn(s.id, day)) continue;
    final av = period.submitted.contains(s.id) ? (period.availability[s.id]?[day] ?? Avail.maybe) : null;
    list.add(Candidate(s, av, board.blockReason(s, day, typeId, allowExcluded: true)));
  }
  int rank(Candidate c) => switch (c.avail) { Avail.ok => 0, Avail.maybe => 1, null => 2, Avail.ng => 3 };
  list.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    if (r != 0) return r;
    final bl = (a.block == null ? 0 : 1).compareTo(b.block == null ? 0 : 1);
    if (bl != 0) return bl;
    return (board.count[a.staff.id] ?? 0).compareTo(board.count[b.staff.id] ?? 0);
  });
  return list;
}

/// 月の出勤回数。
Map<String, int> countByStaff(Period p) {
  final m = <String, int>{};
  for (final a in p.assignments) {
    m[a.staffId] = (m[a.staffId] ?? 0) + 1;
  }
  return m;
}
