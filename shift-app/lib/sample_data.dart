import 'models.dart';

/// 以前の版（v0.9.1〜v0.10.3）にあった「見本の過去シフト」の後始末。
/// 見本の印は、IDの先頭（期間は psample、記録は rsample）。本物のデータには、触らない。
const samplePeriodPrefix = 'psample_';
const sampleRecordPrefix = 'rsample_';

bool isSamplePeriod(Period p) => p.id.startsWith(samplePeriodPrefix);
bool isSampleRecord(TimeRecord r) => r.id.startsWith(sampleRecordPrefix);

/// 見本だけを消す（期間のIDの一覧を返す。サーバーからも消すため）。
List<String> removeSampleData(AppData d) {
  final ids = [for (final p in d.periods) if (isSamplePeriod(p)) p.id];
  d.periods.removeWhere(isSamplePeriod);
  d.records.removeWhere(isSampleRecord);
  return ids;
}
