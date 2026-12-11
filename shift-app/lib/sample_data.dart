import 'models.dart';
import 'scheduler.dart';

/// 動作を確かめるための「見本」。過去3か月分の確定シフトと、出勤・退勤の記録。
/// 見本の印は、IDの先頭（期間は psample、記録は rsample）。本物のデータには、触らない。
const samplePeriodPrefix = 'psample_';
const sampleRecordPrefix = 'rsample_';

bool isSamplePeriod(Period p) => p.id.startsWith(samplePeriodPrefix);
bool isSampleRecord(TimeRecord r) => r.id.startsWith(sampleRecordPrefix);

/// 見本を入れる。すでにシフトがある月は、飛ばす。入れた月の数を返す。
int addSampleData(AppData d, DateTime now) {
  final closing = d.store?.closingDay ?? 0;
  final (cy, cm) = periodLabelOf(closing, now);
  var added = 0;
  for (var back = 1; back <= 3; back++) {
    final l = DateTime(cy, cm - back, 1);
    if (d.periods.any((p) => p.year == l.year && p.month == l.month)) continue;
    final p = Period(
      id: '$samplePeriodPrefix${l.year}${l.month.toString().padLeft(2, '0')}',
      year: l.year,
      month: l.month,
      closingDay: closing,
      policy: UnsubmittedPolicy.ok, // 希望がなくても、入れる（見本なので）
    );
    final r = generateSchedule(d, p, seed: back);
    p.assignments = r.assignments;
    p.status = PeriodStatus.published;
    p.publishedAt = p.end;
    d.periods.add(p);
    added++;
    // 勤怠：シフトのうち、数日分だけ、出勤・退勤の記録を入れる（少しずらして）
    var n = 0;
    for (final a in p.assignments) {
      if (a.day % 3 != 0) continue;
      final t = d.typeById(a.shiftTypeId);
      final dt = p.date(a.day);
      if (t == null) continue;
      final base = DateTime(dt.year, dt.month, dt.day);
      d.records.add(TimeRecord(
        id: '$sampleRecordPrefix${p.id}_${n++}',
        staffId: a.staffId,
        inAt: base.add(Duration(minutes: t.startMin + (n % 4))),
        outAt: base.add(Duration(minutes: t.endMin + (n % 7))),
      ));
    }
  }
  return added;
}

/// 見本だけを消す（期間のIDの一覧を返す。サーバーからも消すため）。
List<String> removeSampleData(AppData d) {
  final ids = [for (final p in d.periods) if (isSamplePeriod(p)) p.id];
  d.periods.removeWhere(isSamplePeriod);
  d.records.removeWhere(isSampleRecord);
  return ids;
}
