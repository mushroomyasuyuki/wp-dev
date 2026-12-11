import 'package:flutter/material.dart';

import '../rules.dart';
import '../server_client.dart';
import '../models.dart';
import '../scheduler.dart';
import 'common.dart';
import 'closed_calendar.dart';
import 'holiday_settings.dart';
import 'server_settings.dart';
import 'web_punch.dart';
import 'shift_type_editor.dart';
import 'store_edit_screen.dart';
import 'past_periods_screen.dart';
import '../sample_data.dart';

const appVersion = '0.10.3';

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
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StoreEditScreen())),
                trailing: const Row(mainAxisSize: MainAxisSize.min, children: [Text('変える', style: TextStyle(fontSize: 13, color: C.muted)), Icon(Icons.chevron_right, color: C.muted)]),
                title: Text(store.name),
                subtitle: Text('${store.industry}・${hhmm(store.openMin)}〜${hhmm(store.closeMin)}・'
                    '定休：${store.closedWeekdays.isEmpty ? 'なし' : (store.closedWeekdays.toList()..sort()).map((w) => weekdayLabels[w]).join('')}'
                    '${store.closedOnHolidays ? '・祝日' : ''}'),
              ),
            ),
            const SizedBox(height: 8),
            CardBox(
              padding: EdgeInsets.zero,
              child: ListTile(
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PastPeriodsScreen())),
                trailing: const Icon(Icons.chevron_right, color: C.muted),
                title: const Text('過去のシフト'),
                subtitle: const Text('終わった月のシフトを見る（見るだけ）'),
              ),
            ),
            const SizedBox(height: 8),
            const SectionLabel('締め日とシフトの期間'),
            CardBox(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: store.closingDay,
                    decoration: const InputDecoration(labelText: '締め日'),
                    items: [
                      const DropdownMenuItem(value: 0, child: Text('末日（月ごと）')),
                      for (var c = 1; c <= 28; c++) DropdownMenuItem(value: c, child: Text('毎月$c日')),
                    ],
                    onChanged: (v) async {
                      if (v == null || v == store.closingDay) return;
                      await state.update((_) => store.closingDay = v);
                      await state.applyPeriodSettings();
                    },
                  ),
                  const SizedBox(height: 4),
                  Text(
                    store.closingDay == 0
                        ? 'シフトは、月ごと（1日〜末日）に作ります。'
                        : 'シフトは、締め日の翌日から、次の締め日までの期間に作ります（例：${store.closingDay + 1}日〜翌月${store.closingDay}日）。期間は、終わる月の名前で呼びます。',
                    style: const TextStyle(fontSize: 12, color: C.muted),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    initialValue: store.deadlineDaysBefore,
                    decoration: const InputDecoration(labelText: 'シフト希望の提出期限'),
                    items: [
                      const DropdownMenuItem<int?>(value: null, child: Text('自動で決めない')),
                      for (var n = 0; n <= 14; n++) DropdownMenuItem<int?>(value: n, child: Text(n == 0 ? '締め日の当日' : '締め日の$n日前')),
                    ],
                    onChanged: (v) async {
                      if (v == store.deadlineDaysBefore) return;
                      await state.update((_) => store.deadlineDaysBefore = v);
                      await state.applyPeriodSettings();
                    },
                  ),
                  const SizedBox(height: 4),
                  const Text('従業員が、次の期間のシフト希望を出す期限を、今の期間の締め日の何日前にするかを決めます。期間を作るときに、自動で入ります（あとから、手で変えられます）。',
                      style: TextStyle(fontSize: 12, color: C.muted)),
                  const SizedBox(height: 4),
                  const Text('設定を変えると、まだ希望や作成結果が入っていない期間は、作り直されます。', style: TextStyle(fontSize: 12, color: C.muted)),
                ],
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
            const ClosedCalendarCard(),
            const SizedBox(height: 8),
            const Text('休みにした日の割当は、確定前の月から取り除かれます（確定済みの月は変わりません）。', style: TextStyle(fontSize: 11, color: C.muted)),
            const SizedBox(height: 16),
            const SectionLabel('休日出勤の扱い（給与）'),
            HolidayPayEditor(store: store, onChanged: () => state.update((_) {})),
            const SizedBox(height: 16),
            if (state.sync.connected) ...[const SizedBox(height: 16), const SectionLabel('スタッフのページでの打刻'), const WebPunchCard()],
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
            const SectionLabel('スタッフのページ（サーバー）'),
            const ServerCard(),
            const SizedBox(height: 16),
            const SectionLabel('データ'),
            const Notice('このアプリのデータは、この端末の中だけに保存され、外部には送信されません。機種変更やアプリの削除でデータは消えます（引き継ぎはサーバー版で対応予定）。',
                kind: NoticeKind.info),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () async {
                final msg = state.sync.connected
                    ? '過去3か月分の確定シフトと、出勤・退勤の記録の見本を入れます。サーバーにつながっているので、スタッフのページにも出ます（あとで「見本を消す」で、消せます）。'
                    : '過去3か月分の確定シフトと、出勤・退勤の記録の見本を入れます（あとで「見本を消す」で、消せます）。すでにシフトがある月は、飛ばします。';
                final ok = await confirmDialog(context, '見本の過去シフトを入れますか？', msg, ok: '入れる');
                if (!ok || !context.mounted) return;
                var n = 0;
                await state.update((d) => n = addSampleData(d, state.clock()));
                if (context.mounted) toast(context, n == 0 ? '入れる月がありませんでした（すでにシフトがあります）' : '$nか月分を入れました。「過去のシフト」で見られます');
              },
              child: const Text('見本の過去シフトを入れる'),
            ),
            if (state.data.periods.any(isSamplePeriod) || state.data.records.any(isSampleRecord)) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () async {
                  final ok = await confirmDialog(context, '見本を消しますか？', '見本のシフトと記録だけを消します（サーバーの見本も消えます）。本物のデータは消えません。', ok: '消す');
                  if (!ok || !context.mounted) return;
                  late List<String> ids;
                  await state.update((d) => ids = removeSampleData(d));
                  try {
                    await state.sync.removePeriods(ids);
                  } on ServerException catch (e) {
                    if (context.mounted) toast(context, 'サーバーの見本は消せませんでした：${e.message}');
                  }
                  state.showLabel(state.defaultLabel.$1, state.defaultLabel.$2);
                },
                child: const Text('見本を消す'),
              ),
            ],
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
