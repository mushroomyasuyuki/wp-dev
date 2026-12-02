import 'package:flutter/material.dart';

import '../models.dart';
import '../rules.dart';
import 'common.dart';
import 'pin_flows.dart';

const maxStaff = 30; // スタンダードの上限（設計書 §10）

/// スタッフと条件の一覧（S02）。
class StaffScreen extends StatelessWidget {
  const StaffScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final d = state.data;
    return Scaffold(
      appBar: AppBar(title: const Text('スタッフと条件')),
      floatingActionButton: d.staff.length >= maxStaff
          ? null
          : FloatingActionButton.extended(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StaffEditScreen())),
              icon: const Icon(Icons.add),
              label: const Text('スタッフを追加'),
            ),
      body: SafeArea(
        child: d.staff.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Text('まだスタッフがいません。右下の「スタッフを追加」から登録してください。', style: TextStyle(height: 1.7)),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                children: [
                  for (final s in d.staff)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: CardBox(
                        padding: EdgeInsets.zero,
                        child: ListTile(
                          minVerticalPadding: 12,
                          title: Text(s.name, style: TextStyle(fontWeight: FontWeight.w700, color: s.active ? C.ink : C.muted)),
                          subtitle: Text(_summary(d, s), style: const TextStyle(fontSize: 12, color: C.muted)),
                          trailing: s.active ? const Icon(Icons.chevron_right) : const Pill('お休み中'),
                          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => StaffEditScreen(staff: s))),
                        ),
                      ),
                    ),
                  if (d.staff.length >= maxStaff) const Notice('登録できるのは$maxStaff名までです。'),
                ],
              ),
      ),
    );
  }

  String _summary(AppData d, Staff s) {
    final parts = <String>['連勤${s.maxConsecutive}日まで'];
    if (s.maxPerWeek != null) parts.add('週${s.maxPerWeek}日まで');
    if (s.allowedShiftTypeIds.isNotEmpty) {
      parts.add('${s.allowedShiftTypeIds.map((id) => d.typeById(id)?.name).whereType<String>().join('・')}のみ');
    }
    if (s.fixedOffWeekdays.isNotEmpty) {
      parts.add('${(s.fixedOffWeekdays.toList()..sort()).map((w) => weekdayLabels[w]).join('')}曜休み');
    }
    return parts.join('／');
  }
}

/// スタッフの登録・編集（S03）。
class StaffEditScreen extends StatefulWidget {
  const StaffEditScreen({super.key, this.staff});
  final Staff? staff;

  @override
  State<StaffEditScreen> createState() => _StaffEditScreenState();
}

class _StaffEditScreenState extends State<StaffEditScreen> {
  late final name = TextEditingController(text: widget.staff?.name ?? '');
  late int maxConsecutive = widget.staff?.maxConsecutive ?? 5;
  late int? maxPerWeek = widget.staff?.maxPerWeek;
  late final Set<String> allowed = {...?widget.staff?.allowedShiftTypeIds};
  late final Set<int> fixedOff = {...?widget.staff?.fixedOffWeekdays};
  late bool active = widget.staff?.active ?? true;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final n = cleanText(name.text, max: 20);
    if (n.isEmpty) return;
    final state = AppScope.of(context);
    await state.update((d) {
      final s = widget.staff ?? Staff(id: d.newId('s'), name: n);
      s
        ..name = n
        ..maxConsecutive = maxConsecutive
        ..maxPerWeek = maxPerWeek
        ..allowedShiftTypeIds = {...allowed}
        ..fixedOffWeekdays = {...fixedOff}
        ..active = active;
      if (widget.staff == null) d.staff.add(s);
    });
    // サーバーにつながっていれば、名前の変更や新しいスタッフを、そっと反映する（失敗しても、保存はできている）。
    try {
      await state.sync.syncStaff();
    } catch (_) {}
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final s = widget.staff!;
    final ok = await confirmDialog(context, '${s.name}さんを削除しますか？', 'この人の希望と、作成済みのシフトからも外れます。元に戻せません。', ok: '削除する', danger: true);
    if (!ok || !mounted) return;
    final state = AppScope.of(context);
    try {
      await state.sync.removeStaff(s.id);
    } catch (_) {}
    await state.update((d) {
      d.staff.remove(s);
      for (final p in d.periods) {
        p.availability.remove(s.id);
        p.submitted.remove(s.id);
        p.assignments.removeWhere((a) => a.staffId == s.id);
      }
    });
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context).data;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.staff == null ? 'スタッフを追加' : 'スタッフを編集'),
        actions: [
          if (widget.staff != null) IconButton(tooltip: '削除', icon: const Icon(Icons.delete_outline), onPressed: _delete),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: name,
              maxLength: 20,
              autofocus: widget.staff == null,
              decoration: const InputDecoration(labelText: '名前（ニックネームでも可）'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            _stepper('連続して働ける日数', '$maxConsecutive日まで', () => setState(() => maxConsecutive = (maxConsecutive - 1).clamp(1, 14)),
                () => setState(() => maxConsecutive = (maxConsecutive + 1).clamp(1, 14))),
            const SizedBox(height: 8),
            _stepper(
              '1週間に働ける日数',
              maxPerWeek == null ? '上限なし' : '$maxPerWeek日まで',
              () => setState(() => maxPerWeek = maxPerWeek == null ? 6 : (maxPerWeek! <= 1 ? 1 : maxPerWeek! - 1)),
              () => setState(() => maxPerWeek = maxPerWeek == null || maxPerWeek! >= 6 ? null : maxPerWeek! + 1),
            ),
            const SizedBox(height: 16),
            const SectionLabel('入れる区分（選ばなければ全部）'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in d.shiftTypes)
                  FilterChip(
                    label: Text(t.name),
                    selected: allowed.contains(t.id),
                    onSelected: (v) => setState(() => v ? allowed.add(t.id) : allowed.remove(t.id)),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const SectionLabel('毎週決まって休む曜日'),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var wd = 1; wd <= 7; wd++)
                  FilterChip(
                    label: Text(weekdayLabels[wd]!),
                    selected: fixedOff.contains(wd),
                    onSelected: (v) => setState(() => v ? fixedOff.add(wd) : fixedOff.remove(wd)),
                  ),
              ],
            ),
            if (widget.staff != null) ...[
              const SizedBox(height: 16),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('シフトに入れる'),
                subtitle: const Text('長期のお休みや退職のときはオフにします（記録は残ります）'),
                value: active,
                onChanged: (v) => setState(() => active = v),
              ),
            ],
            if (widget.staff != null && widget.staff!.hasPin) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () async {
                  final state = AppScope.of(context);
                  final s = widget.staff!;
                  if (!await requireManager(context, state, title: '店長のPINを入れてください')) return;
                  if (!context.mounted) return;
                  final ok = await confirmDialog(context, '${s.name}さんの打刻のPINをリセットしますか？', '次に打刻するときに、本人が新しいPINを決めます。', ok: 'リセットする');
                  if (!ok) return;
                  await state.update((_) {
                    s.pinHash = null;
                    s.pinSalt = null;
                    s.pinFails = 0;
                    s.pinLockedUntil = null;
                  });
                  if (context.mounted) {
                    toast(context, 'リセットしました');
                    setState(() {});
                  }
                },
                icon: const Icon(Icons.lock_reset),
                label: const Text('打刻のPINをリセットする'),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(onPressed: cleanText(name.text).isEmpty ? null : _save, child: const Text('保存する')),
          ],
        ),
      ),
    );
  }

  Widget _stepper(String label, String value, VoidCallback minus, VoidCallback plus) => CardBox(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 14))),
            IconButton(tooltip: '減らす', onPressed: minus, icon: const Icon(Icons.remove_circle_outline)),
            SizedBox(width: 84, child: Text(value, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
            IconButton(tooltip: '増やす', onPressed: plus, icon: const Icon(Icons.add_circle_outline)),
          ],
        ),
      );
}
