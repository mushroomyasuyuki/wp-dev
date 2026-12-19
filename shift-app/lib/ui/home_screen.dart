import 'package:flutter/material.dart';

import '../models.dart';
import 'attendance_screen.dart';
import 'availability_screen.dart';
import 'common.dart';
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

    final past = state.isPastPeriod(p);
    final (String title, String button, VoidCallback action) = switch (p.status) {
      _ when past => ('過去のシフトです（見るだけ）', 'シフトを見る', () => go(const ResultScreen())),
      _ when active.isEmpty => ('まずスタッフを登録しましょう', 'スタッフを登録する', () => go(const StaffScreen())),
      PeriodStatus.collecting when submitted < active.length =>
        ('希望を集めています', '従業員にシフト希望をリクエスト', () => go(const AvailabilityScreen())),
      PeriodStatus.collecting => ('希望がそろいました', '自動作成する', () => go(const ResultScreen(autoGenerate: true))),
      PeriodStatus.draft => ('下書きがあります', 'シフト確認して確定する', () => go(const ResultScreen())),
      PeriodStatus.published => ('シフトが確定しました', 'シフト作成（確定済み）', () => go(const ResultScreen())),
    };

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(d.store!.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _arrow(Icons.chevron_left, '前の月', state.canMoveView(-1) ? () => state.moveView(-1) : null),
                Flexible(child: Text('${p.label}分のシフト', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, color: C.ink, fontWeight: FontWeight.w700))),
                _arrow(Icons.chevron_right, '次の月', state.canMoveView(1) ? () => state.moveView(1) : null),
              ],
            ),
          ],
        ),
        toolbarHeight: 92,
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
                  if (active.isNotEmpty && !past) ...[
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
            if (p.status == PeriodStatus.collecting && !past && submitted > 0 && submitted < active.length) ...[
              const SizedBox(height: 8),
              OutlinedButton(onPressed: () => go(const ResultScreen(autoGenerate: true)), child: const Text('いまの希望で自動作成する')),
            ],
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: active.isEmpty
                  ? null
                  : () async {
                      await state.update((d) => d.punchMode = true);
                    },
              icon: const Icon(Icons.access_time),
              label: const Text('タイムカード打刻（スタッフ用）'),
            ),
            const SizedBox(height: 16),
            CardBox(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  _link('勤怠（打刻の記録）', '${state.data.records.where((r) => r.outAt == null).length}人出勤中', () => go(const AttendanceScreen())),
                  if (!past) _link('シフト希望の入力', '$submitted / ${active.length}名', () => go(const AvailabilityScreen())),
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

  Widget _arrow(IconData icon, String tip, VoidCallback? onTap) => IconButton(
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 40),
        padding: EdgeInsets.zero,
        iconSize: 30,
        onPressed: onTap,
        icon: Icon(icon),
      );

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
