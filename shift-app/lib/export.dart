// 出力（設計書 §9）。CSVは給与ソフトや表計算で開けるよう、UTF-8（BOM付き）で作る。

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
    ['スタッフ', '日付', '曜日', '日の区分', '祝日名', '区分', '開始', '終了', '休憩（分）', '実働（時間）', '休日出勤', '休日割増率（%）'],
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
      // 日曜・祝日に働いた分を休日出勤として扱う設定のときだけ「対象」にする。
      premium > 0 ? '対象' : '対象外',
      '$premium',
    ]);
  }
  return '﻿${rows.map((r) => r.map(csvCell).join(',')).join('\r\n')}\r\n';
}

/// ファイル名に使えない文字を取り除く。
String safeFileName(String s) => s.replaceAll(RegExp(r'[^\w\-ぁ-んァ-ヶ一-龠ー]'), '_');
