// 業種別のおすすめ設定（設計書 §20.8 の初期案）。

import 'models.dart';

class IndustryTemplate {
  const IndustryTemplate(this.name, this.openMin, this.closeMin, this.closed, this.types);
  final String name;
  final int openMin;
  final int closeMin;
  final Set<int> closed;
  final List<(String, int, int, int, int, int)> types; // 名前, 開始, 終了, 休憩, 平日の人数, 土日の人数
}

const templates = [
  IndustryTemplate('飲食', 9 * 60, 22 * 60, {3}, [
    ('早番', 9 * 60, 15 * 60, 0, 2, 3),
    ('遅番', 15 * 60, 22 * 60, 45, 2, 3),
  ]),
  IndustryTemplate('美容・サロン', 10 * 60, 20 * 60, {2}, [
    ('通常', 10 * 60, 19 * 60, 60, 3, 4),
  ]),
  IndustryTemplate('小売', 10 * 60, 21 * 60, {}, [
    ('早番', 10 * 60, 16 * 60, 0, 2, 3),
    ('遅番', 15 * 60, 21 * 60, 0, 2, 3),
  ]),
  IndustryTemplate('整骨院・クリニック', 9 * 60, 20 * 60, {4, 7}, [
    ('午前', 9 * 60, 13 * 60, 0, 2, 2),
    ('午後', 15 * 60, 20 * 60, 0, 2, 2),
  ]),
  IndustryTemplate('清掃・建設', 8 * 60, 17 * 60, {7}, [
    ('日勤', 8 * 60, 17 * 60, 60, 3, 2),
  ]),
  IndustryTemplate('その他', 9 * 60, 18 * 60, {7}, [
    ('日勤', 9 * 60, 18 * 60, 60, 2, 2),
  ]),
];

/// テンプレートを店舗データに当てはめる（区分と必要人数を置き換える）。
void applyTemplate(AppData d, IndustryTemplate t, String storeName) {
  d.store = Store(
    name: storeName,
    industry: t.name,
    closedWeekdays: {...t.closed},
    openMin: t.openMin,
    closeMin: t.closeMin,
  );
  d.shiftTypes = [];
  d.requirements = {};
  var color = 0;
  for (final (name, start, end, brk, weekday, weekend) in t.types) {
    final type = ShiftType(id: d.newId('t'), name: name, startMin: start, endMin: end, breakMin: brk, colorIndex: color++);
    d.shiftTypes.add(type);
    for (var wd = 1; wd <= 7; wd++) {
      d.requirements.putIfAbsent(wd, () => {})[type.id] = wd >= 6 ? weekend : weekday;
    }
  }
}
