import 'package:flutter/material.dart';

import '../rules.dart';
import '../models.dart';
import '../scheduler.dart';
import 'common.dart';
import 'holiday_settings.dart';
import 'pin_flows.dart';
import 'server_settings.dart';
import 'shift_type_editor.dart';

const appVersion = '0.3.6';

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
                    '定休：${store.closedWeekdays.isEmpty ? 'なし' : (store.closedWeekdays.toList()..sort()).map((w) => weekdayLabels[w]).join('')}'
                    '${store.closedOnHolidays ? '・祝日' : ''}'),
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
                    onSelected: (v) => state.update((d) {
                      v ? store.closedWeekdays.add(wd) : store.closedWeekdays.remove(wd);
                      pruneClosedDayAssignments(d);
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            HolidayClosedSwitch(
              store: store,
              onChanged: () => state.update((d) => pruneClosedDayAssignments(d)),
            ),
            const SizedBox(height: 8),
            const Text('休みにした日の割当は、確定前の月から取り除かれます（確定済みの月は変わりません）。', style: TextStyle(fontSize: 11, color: C.muted)),
            const SizedBox(height: 16),
            const SectionLabel('給与（休日出勤の扱い）'),
            HolidayPayEditor(store: store, onChanged: () => state.update((_) {})),
            const SizedBox(height: 16),
            const SectionLabel('サーバーとの連携（スタッフのページ）'),
            const ServerCard(),
            const SizedBox(height: 16),
            const SectionLabel('打刻（タイムカード）'),
            CardBox(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('打刻の時刻の丸め', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final m in const [1, 5, 10, 15, 30])
                        ChoiceChip(
                          label: Text('$m分'),
                          selected: store.punchRoundMin == m,
                          onSelected: (_) => state.update((_) => store.punchRoundMin = m),
                        ),
                    ],
                  ),
                  if (store.punchRoundMin > 1) ...[
                    const SizedBox(height: 8),
                    RadioGroup<RoundMode>(
                      groupValue: store.roundMode,
                      onChanged: (v) {
                        if (v != null) state.update((_) => store.roundMode = v);
                      },
                      child: Column(
                        children: [
                          for (final m in RoundMode.values)
                            RadioListTile<RoundMode>(contentPadding: EdgeInsets.zero, value: m, title: Text(m.label, style: const TextStyle(fontSize: 13))),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Notice(
                    store.punchRoundMin == 1 || store.roundMode != RoundMode.employer
                        ? '迷うときは「1分」がおすすめです。1日ごとに端数を切り捨てると、働いた分の賃金が足りなくなるおそれがあります。'
                        : '「お店に有利」な丸めは、1日ごとに働いた時間が切り捨てられ、賃金が足りなくなるおそれがあります。専門家に確認してから使ってください。',
                    kind: store.punchRoundMin > 1 && store.roundMode == RoundMode.employer ? NoticeKind.bad : NoticeKind.warn,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('休憩を自動で差し引く', style: TextStyle(fontSize: 14)),
                    subtitle: const Text('勤務区分の休憩と、法律の目安（6時間超45分・8時間超60分）の大きいほう', style: TextStyle(fontSize: 12)),
                    value: store.autoBreak,
                    onChanged: (v) => state.update((_) => store.autoBreak = v),
                  ),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('店長のPINを変える', style: TextStyle(fontSize: 14)),
                    subtitle: Text(d.hasManagerPin ? '変えると、新しい引き継ぎコードが出ます' : 'まだ決めていません（打刻の画面にするときに決めます）', style: const TextStyle(fontSize: 12)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      final ok = d.hasManagerPin ? await changeManagerPin(context, state) : await setupManagerPin(context, state);
                      if (ok && context.mounted) toast(context, '店長のPINを決めました');
                    },
                  ),
                ],
              ),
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
