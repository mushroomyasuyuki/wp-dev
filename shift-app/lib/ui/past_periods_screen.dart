import 'package:flutter/material.dart';

import '../models.dart';
import 'common.dart';

/// 過去のシフトの一覧。選ぶと、ホームにその月が出る（見るだけで、直せない）。
class PastPeriodsScreen extends StatelessWidget {
  const PastPeriodsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final past = [for (final p in state.data.periods) if (state.isPastPeriod(p) && (p.status != PeriodStatus.collecting || p.assignments.isNotEmpty)) p]
      ..sort((a, b) => (b.year * 100 + b.month).compareTo(a.year * 100 + a.month));
    return Scaffold(
      appBar: AppBar(title: const Text('過去のシフト')),
      body: SafeArea(
        child: past.isEmpty
            ? const Padding(padding: EdgeInsets.all(16), child: Notice('過去のシフトは、まだありません。', kind: NoticeKind.info))
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text('見るだけです。直すことはできません。', style: TextStyle(fontSize: 12, color: C.muted)),
                  ),
                  CardBox(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (final p in past)
                          ListTile(
                            title: Text('${p.label}分のシフト'),
                            subtitle: Text(p.status == PeriodStatus.published ? '確定済み' : '下書き'),
                            trailing: const Icon(Icons.chevron_right, color: C.muted),
                            onTap: () {
                              state.showLabel(p.year, p.month);
                              Navigator.of(context).popUntil((r) => r.isFirst);
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
