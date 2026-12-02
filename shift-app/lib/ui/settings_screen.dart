import 'package:flutter/material.dart';

import '../rules.dart';
import 'common.dart';
import 'shift_type_editor.dart';

const appVersion = '0.1.1';

/// S14 設定。
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final d = state.data;
    final store = d.store!;
    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const SectionLabel('お店'),
            CardBox(
              padding: EdgeInsets.zero,
              child: ListTile(
                title: Text(store.name),
                subtitle: Text('${store.industry}・${hhmm(store.openMin)}〜${hhmm(store.closeMin)}・'
                    '定休：${store.closedWeekdays.isEmpty ? 'なし' : (store.closedWeekdays.toList()..sort()).map((w) => weekdayLabels[w]).join('')}'),
              ),
            ),
            const SizedBox(height: 8),
            const SectionLabel('定休日'),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var wd = 1; wd <= 7; wd++)
                  FilterChip(
                    label: Text(weekdayLabels[wd]!),
                    selected: store.closedWeekdays.contains(wd),
                    onSelected: (v) => state.update((_) => v ? store.closedWeekdays.add(wd) : store.closedWeekdays.remove(wd)),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const SectionLabel('勤務区分と休憩'),
            const Text('変更は、これから作るシフトに使われます。', style: TextStyle(fontSize: 12, color: C.muted)),
            const SizedBox(height: 8),
            ShiftTypeEditor(
              types: d.shiftTypes,
              newId: () => d.newId('t'),
              onChanged: () => state.update((_) {}),
            ),
            const SizedBox(height: 24),
            const SectionLabel('データ'),
            const Notice('このアプリのデータは、この端末の中だけに保存され、外部には送信されません。機種変更やアプリの削除でデータは消えます（引き継ぎはサーバー版で対応予定）。',
                kind: NoticeKind.info),
            const SizedBox(height: 8),
            OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: C.bad, side: const BorderSide(color: C.bad)),
              onPressed: () async {
                final ok = await confirmDialog(context, 'すべてのデータを消しますか？', 'お店・スタッフ・希望・シフトがすべて消えます。元に戻せません。', ok: 'すべて消す', danger: true);
                if (ok && context.mounted) {
                  await state.resetAll();
                  if (context.mounted) Navigator.popUntil(context, (r) => r.isFirst);
                }
              },
              child: const Text('すべてのデータを消す'),
            ),
            const SizedBox(height: 24),
            const Center(child: Text('バージョン $appVersion', style: TextStyle(fontSize: 12, color: C.muted))),
          ],
        ),
      ),
    );
  }
}
