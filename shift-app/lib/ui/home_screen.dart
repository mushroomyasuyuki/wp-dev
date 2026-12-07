import 'package:flutter/material.dart';

import '../models.dart';
import 'attendance_screen.dart';
import 'availability_screen.dart';
import 'common.dart';
import 'pin_flows.dart';
import 'requirements_screen.dart';
import 'result_screen.dart';
import 'settings_screen.dart';
import 'staff_screen.dart';

/// S06 ホーム。状態に応じて主ボタンが1つだけ変わる（設計書 §4.3）。
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final d = state.data;
    final p = state.currentPeriod();
    final active = d.activeStaff;
    final submitted = active.where((s) => p.submitted.contains(s.id)).length;
    final unsubmitted = active.where((s) => !p.submitted.contains(s.id)).toList();

    void go(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));

    final (String title, String button, VoidCallback action) = switch (p.status) {
      _ when active.isEmpty => ('まずスタッフを登録しましょう', 'スタッフを登録する', () => go(const StaffScreen())),
      PeriodStatus.collecting when submitted < active.length =>
        ('希望を集めています', '従業員にシフト希望をリクエスト', () => go(const AvailabilityScreen())),
      PeriodStatus.collecting => ('希望がそろいました', '自動作成する', () => go(const ResultScreen(autoGenerate: true))),
      PeriodStatus.draft => ('下書きがあります', '確認して確定する', () => go(const ResultScreen())),
      PeriodStatus.published => ('シフトが確定しました', '出力・共有する', () => go(const ResultScreen())),
    };

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(d.store!.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            Text('${p.label}分のシフト', style: const TextStyle(fontSize: 13, color: C.muted, fontWeight: FontWeight.w400)),
          ],
        ),
        toolbarHeight: 72,
        actions: [
          IconButton(tooltip: '設定', icon: const Icon(Icons.settings_outlined), onPressed: () => go(const SettingsScreen())),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (state.loadError != null) ...[Notice(state.loadError!, kind: NoticeKind.bad), const SizedBox(height: 12)],
            CardBox(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('今の状況', style: TextStyle(fontSize: 12, color: C.muted)),
                  const SizedBox(height: 4),
                  Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  if (active.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('希望の入力済み', style: TextStyle(fontSize: 13)),
                        Text('$submitted / ${active.length}名', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: active.isEmpty ? 0 : submitted / active.length,
                        minHeight: 8,
                        backgroundColor: C.soft,
                        color: C.accent,
                      ),
                    ),
                  ],
                  if (unsubmitted.isNotEmpty && p.status == PeriodStatus.collecting && submitted > 0) ...[
                    const SizedBox(height: 12),
                    Notice('未入力：${unsubmitted.map((s) => s.name).take(5).join('、')}${unsubmitted.length > 5 ? ' ほか' : ''}\n'
                        '自動作成では「${p.policy.label}」になります（設定で変更できます）'),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: action, child: Text(button)),
            if (p.status == PeriodStatus.collecting && submitted > 0 && submitted < active.length) ...[
              const SizedBox(height: 8),
              OutlinedButton(onPressed: () => go(const ResultScreen(autoGenerate: true)), child: const Text('いまの希望で自動作成する')),
            ],
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: active.isEmpty
                  ? null
                  : () async {
                      // 初めてのときは、店長のPINを決めてから打刻の画面にする。
                      if (!state.data.hasManagerPin) {
                        final ok = await setupManagerPin(context, state);
                        if (!ok || !context.mounted) return;
                      }
                      await state.update((d) => d.punchMode = true);
                    },
              icon: const Icon(Icons.access_time),
              label: const Text('打刻の画面にする（スタッフが使う）'),
            ),
            const SizedBox(height: 16),
            CardBox(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  _link('勤怠（打刻の記録）', '${state.data.records.where((r) => r.outAt == null).length}人出勤中', () => go(const AttendanceScreen())),
                  _link('希望の入力', '$submitted / ${active.length}名', () => go(const AvailabilityScreen())),
                  _link('シフト作成', switch (p.status) { PeriodStatus.collecting => '未作成', PeriodStatus.draft => '下書き', PeriodStatus.published => '確定済み' },
                      () => go(const ResultScreen())),
                  _link('スタッフと条件', '${active.length}名', () => go(const StaffScreen())),
                  _link('必要人数', '曜日・日ごと', () => go(const RequirementsScreen()), last: true),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const Text('このアプリのデータは、この端末の中だけに保存されます。', style: TextStyle(fontSize: 12, color: C.muted)),
          ],
        ),
      ),
    );
  }

  Widget _link(String label, String value, VoidCallback onTap, {bool last = false}) => InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: C.soft))),
          child: Row(
            children: [
              Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
              Text(value, style: const TextStyle(fontSize: 13, color: C.muted)),
              const Icon(Icons.chevron_right, color: C.muted),
            ],
          ),
        ),
      );
}
