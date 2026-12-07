// 出力（設計書 §9）。CSVは給与ソフトや表計算で開けるよう、UTF-8（BOM付き）で作る。

import 'attendance.dart';
import 'holidays.dart';
import 'models.dart';
import 'rules.dart';

/// 表計算ソフトで計算式として解釈されないよう、危険な先頭文字を無害化してから、必ず引用符で囲む。
String csvCell(String v) {
  var s = v.replaceAll('\r', ' ').replaceAll('\n', ' ');
  if (s.isNotEmpty && '=+-@\t'.contains(s[0])) s = "'$s";
  return '"${s.replaceAll('"', '""')}"';
}

String buildCsv(AppData data, Period p) {
  final rows = <List<String>>[
    ['スタッフ', '日付', '曜日', '日の区分', '祝日名', '区分', '開始', '終了', '休憩（分）', '実働（時間）', '休日出勤', '休日割増率（%）', '休日手当（円）'],
  ];
  final sorted = [...p.assignments]
    ..sort((a, b) {
      final na = data.staffById(a.staffId)?.name ?? '';
      final nb = data.staffById(b.staffId)?.name ?? '';
      final c = na.compareTo(nb);
      return c != 0 ? c : a.day.compareTo(b.day);
    });
  for (final a in sorted) {
    final s = data.staffById(a.staffId);
    final t = data.typeById(a.shiftTypeId);
    if (s == null || t == null) continue;
    final date = p.date(a.day);
    final store = data.store!;
    final premium = holidayPremiumPercent(store, date);
    rows.add([
      s.name,
      '${date.year}/${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')}',
      weekdayLabels[date.weekday]!,
      dayKindLabel(dayKind(date)),
      holidayName(date) ?? '',
      t.name,
      hhmm(t.startMin),
      hhmm(t.endMin),
      '${t.breakMin}',
      (t.workMin / 60).toStringAsFixed(2),
      // 休日出勤の対象の日（設定で選んだ日）に働いた分を、設定が「割増なし」でないときだけ「対象」にする。
      isHolidayPaid(store, date) ? '対象' : '対象外',
      '$premium',
      '${holidayAllowanceYen(store, date, t.workMin)}',
    ]);
  }
  return '﻿${rows.map((r) => r.map(csvCell).join(',')).join('\r\n')}\r\n';
}

/// 勤怠（打刻の実績）のCSV。給与ソフトや表計算で使えるよう、時間と休日出勤の扱いを並べる。
String buildAttendanceCsv(AppData data, int year, int month, DateTime now) {
  final rows = <List<String>>[
    [
      'スタッフ', '日付', '曜日', '日の区分', '祝日名', '予定の区分', '予定の開始', '予定の終了', '出勤（打刻）', '退勤（打刻）',
      '出勤（丸め後）', '退勤（丸め後）', '休憩（分）', '実働（時間）', '深夜（時間）', '遅刻（分）', '早退（分）', '予定より長い（分）', '状態', '修正', '休日出勤', '休日割増率（%）', '休日手当（円）',
    ],
  ];
  final list = monthAttendance(data, year, month, now)
    ..sort((a, b) {
      final c = (a.staff?.name ?? '').compareTo(b.staff?.name ?? '');
      return c != 0 ? c : a.record.inAt.compareTo(b.record.inAt);
    });
  final store = data.store!;
  String hm(DateTime? t) => t == null ? '' : clockLabel(t);
  String hours(int m) => (m / 60).toStringAsFixed(2);
  for (final a in list) {
    final date = a.date;
    final premium = a.workMin > 0 ? holidayPremiumPercent(store, date) : 0;
    rows.add([
      a.staff?.name ?? '（削除済み）',
      '${date.year}/${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')}',
      weekdayLabels[date.weekday]!,
      dayKindLabel(dayKind(date)),
      holidayName(date) ?? '',
      a.type?.name ?? '',
      hm(a.scheduledStart),
      hm(a.scheduledEnd),
      hm(a.record.inAt),
      hm(a.record.outAt),
      hm(a.roundedIn),
      hm(a.roundedOut),
      '${a.breakMin}',
      hours(a.workMin),
      hours(a.nightMin),
      '${a.lateMin}',
      '${a.earlyLeaveMin}',
      '${a.overtimeMin}',
      a.forgotOut ? '退勤の打刻忘れ' : (a.stillWorking ? '出勤中' : ''),
      a.record.edited ? '修正あり' : '',
      a.workMin > 0 && isHolidayPaid(store, date) ? '対象' : '対象外',
      '$premium',
      '${holidayAllowanceYen(store, date, a.workMin)}',
    ]);
  }
  return '\uFEFF${rows.map((r) => r.map(csvCell).join(',')).join('\r\n')}\r\n';
}

/// ファイル名に使えない文字を取り除く。
String safeFileName(String s) => s.replaceAll(RegExp(r'[^\w\-ぁ-んァ-ヶ一-龠ー]'), '_');
