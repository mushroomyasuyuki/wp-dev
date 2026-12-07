import 'package:flutter/material.dart';

import '../rules.dart';
import 'common.dart';
import 'daily_requirements_screen.dart';

/// 必要人数（S05）。曜日×区分の人数を決める。
class RequirementsScreen extends StatelessWidget {
  const RequirementsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final d = state.data;
    final closed = d.store?.closedWeekdays ?? const <int>{};
    return Scaffold(
      appBar: AppBar(title: const Text('必要人数')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(d.store?.closedOnHolidays == true ? '曜日ごとに、各区分に何人必要かを決めます。祝日は休みなので、枠を作りません。' : '曜日ごとに、各区分に何人必要かを決めます。', style: const TextStyle(fontSize: 13, color: C.muted)),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DailyRequirementsScreen())),
              icon: const Icon(Icons.calendar_month_outlined),
              label: const Text('カレンダーで、日ごとに決める'),
            ),
            const SizedBox(height: 4),
            const Text('特定の日だけ人数を変えたいときは、こちら。変えない日は、下の曜日ごとの標準になります。', style: TextStyle(fontSize: 12, color: C.muted)),
            const SizedBox(height: 12),
            const SectionLabel('曜日ごとの標準'),
            for (var wd = 1; wd <= 7; wd++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: CardBox(
                  color: closed.contains(wd) ? C.soft : null,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${weekdayLabels[wd]}曜日${closed.contains(wd) ? '（定休日）' : ''}',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      if (!closed.contains(wd))
                        for (final t in d.shiftTypes)
                          Row(
                            children: [
                              Expanded(child: Text('${t.name}（${hhmm(t.startMin)}〜${hhmm(t.endMin)}）', style: const TextStyle(fontSize: 13))),
                              IconButton(
                                tooltip: '${t.name}を減らす',
                                icon: const Icon(Icons.remove_circle_outline),
                                onPressed: () => state.update((d) {
                                  final m = d.requirements.putIfAbsent(wd, () => {});
                                  m[t.id] = ((m[t.id] ?? 0) - 1).clamp(0, 20);
                                }),
                              ),
                              SizedBox(width: 40, child: Text('${d.need(wd, t.id)}人', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
                              IconButton(
                                tooltip: '${t.name}を増やす',
                                icon: const Icon(Icons.add_circle_outline),
                                onPressed: () => state.update((d) {
                                  final m = d.requirements.putIfAbsent(wd, () => {});
                                  m[t.id] = ((m[t.id] ?? 0) + 1).clamp(0, 20);
                                }),
                              ),
                            ],
                          ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
