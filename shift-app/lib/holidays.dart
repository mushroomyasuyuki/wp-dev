// 日本の祝日（「国民の祝日に関する法律」に基づく計算。端末だけで判定し、外部に問い合わせない）。
// 2020年以降の規則で計算する（2020・2021年の東京五輪に伴う特例も含む）。
// 春分・秋分は天文計算による近似式（1980〜2099年で有効）。正式には前年2月の官報で決まる。
// 法改正で祝日が変わった場合は、このファイルを更新する。

final Map<int, Map<int, String>> _cache = {};

/// その日が祝日なら名前（振替休日・国民の休日を含む）。祝日でなければ null。
String? holidayName(DateTime date) {
  final y = date.year;
  final map = _cache.putIfAbsent(y, () => _build(y));
  return map[_key(date.month, date.day)];
}

bool isHoliday(DateTime date) => holidayName(date) != null;

int _key(int m, int d) => m * 100 + d;

/// その月の第n月曜日。
int _nthMonday(int y, int m, int n) {
  final first = DateTime(y, m, 1).weekday; // 1=月
  final firstMonday = 1 + (8 - first) % 7;
  return firstMonday + 7 * (n - 1);
}

int _vernalEquinox(int y) => (20.8431 + 0.242194 * (y - 1980) - ((y - 1980) ~/ 4)).floor();
int _autumnalEquinox(int y) => (23.2488 + 0.242194 * (y - 1980) - ((y - 1980) ~/ 4)).floor();

Map<int, String> _build(int y) {
  final h = <int, String>{};
  void add(int m, int d, String name) => h[_key(m, d)] = name;

  add(1, 1, '元日');
  add(1, _nthMonday(y, 1, 2), '成人の日');
  add(2, 11, '建国記念の日');
  if (y >= 2020) add(2, 23, '天皇誕生日');
  add(3, _vernalEquinox(y), '春分の日');
  add(4, 29, '昭和の日');
  add(5, 3, '憲法記念日');
  add(5, 4, 'みどりの日');
  add(5, 5, 'こどもの日');
  if (y == 2020) {
    add(7, 23, '海の日');
    add(7, 24, 'スポーツの日');
    add(8, 10, '山の日');
  } else if (y == 2021) {
    add(7, 22, '海の日');
    add(7, 23, 'スポーツの日');
    add(8, 8, '山の日');
  } else {
    add(7, _nthMonday(y, 7, 3), '海の日');
    add(8, 11, '山の日');
    add(10, _nthMonday(y, 10, 2), 'スポーツの日');
  }
  add(9, _nthMonday(y, 9, 3), '敬老の日');
  add(9, _autumnalEquinox(y), '秋分の日');
  add(11, 3, '文化の日');
  add(11, 23, '勤労感謝の日');

  bool has(DateTime d) => d.year == y && h.containsKey(_key(d.month, d.day));

  // 振替休日：祝日が日曜日に当たるときは、その後の最初の「祝日でない日」を休日にする。
  final sundays = [
    for (final k in h.keys.toList()..sort())
      if (DateTime(y, k ~/ 100, k % 100).weekday == DateTime.sunday) DateTime(y, k ~/ 100, k % 100),
  ];
  for (final s in sundays) {
    var d = DateTime(y, s.month, s.day + 1);
    while (has(d)) {
      d = DateTime(d.year, d.month, d.day + 1);
    }
    if (d.year == y) add(d.month, d.day, '振替休日');
  }

  // 国民の休日：前日と翌日が祝日で、その日が祝日でも日曜でもないとき。
  // 日付は DateTime(年, 月, 日±1) で進める（夏時間のある地域の端末でもずれないように）。
  for (var d = DateTime(y, 1, 2); d.year == y && !(d.month == 12 && d.day == 31); d = DateTime(y, d.month, d.day + 1)) {
    if (has(d) || d.weekday == DateTime.sunday) continue;
    if (has(DateTime(y, d.month, d.day - 1)) && has(DateTime(y, d.month, d.day + 1))) {
      add(d.month, d.day, '国民の休日');
    }
  }
  return h;
}
