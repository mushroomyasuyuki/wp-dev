import 'package:flutter/material.dart';

import '../models.dart';
import '../rules.dart';
import '../scheduler.dart';
import 'avail_time_dialog.dart';
import 'common.dart';

/// S11 日別編集。手で入れた割当はロックされ、作り直しても残る。
class DayEditScreen extends StatelessWidget {
  const DayEditScreen({super.key, required this.day});
  final int day;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final d = state.data;
    final p = state.currentPeriod();
    final wd = p.date(day).weekday;
    final editable = p.status != PeriodStatus.published;
    final totalNeed = d.shiftTypes.fold<int>(0, (a, t) => a + d.needOn(p.date(day), t.id));
    final totalFilled = p.assignments.where((a) => a.day == day).length;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${p.date(day).month}月${p.date(day).day}日（${weekdayLabels[wd]}）'),
            Text('入る人 $totalFilled / 必要 $totalNeed名', style: const TextStyle(fontSize: 12, color: C.muted, fontWeight: FontWeight.w400)),
          ],
        ),
        toolbarHeight: 64,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (d.noteOn(p.date(day)).isNotEmpty)
              Padding(padding: const EdgeInsets.only(bottom: 12), child: Notice('メモ：${d.noteOn(p.date(day))}', kind: NoticeKind.info)),
            if (!editable) const Padding(padding: EdgeInsets.only(bottom: 12), child: Notice('確定済みのため、変更できません。', kind: NoticeKind.info)),
            for (final t in d.shiftTypes) ...[
              _TypeBlock(day: day, type: t, editable: editable),
              const SizedBox(height: 12),
            ],
            const Text('手で入れた人はロックされ、「作り直す」でも残ります。「×」の人を入れるときは確認が出ます。',
                style: TextStyle(fontSize: 11, color: C.muted, height: 1.6)),
          ],
        ),
      ),
    );
  }
}

class _TypeBlock extends StatelessWidget {
  const _TypeBlock({required this.day, required this.type, required this.editable});
  final int day;
  final ShiftType type;
  final bool editable;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final d = state.data;
    final p = state.currentPeriod();
    final need = d.needOn(p.date(day), type.id);
    final assigned = p.assignments.where((a) => a.day == day && a.shiftTypeId == type.id).toList();
    final short = assigned.length < need;
    final (bg, fg, _) = typeColors(type);

    return CardBox(
      border: short ? C.bad : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: type.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  TextSpan(text: '　${hhmm(type.startMin)}–${hhmm(type.endMin)}', style: const TextStyle(fontSize: 12, color: C.muted)),
                ])),
              ),
              Text('${assigned.length} / $need', style: TextStyle(fontWeight: FontWeight.w700, color: short ? C.badText : C.okText)),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in assigned)
                InputChip(
                  backgroundColor: bg,
                  label: Text(d.staffById(a.staffId)?.name ?? '（削除済み）', style: TextStyle(color: fg, fontWeight: FontWeight.w700)),
                  avatar: a.locked ? Icon(Icons.lock_outline, size: 16, color: fg) : null,
                  onDeleted: editable ? () => state.update((_) => p.assignments.remove(a)) : null,
                  deleteButtonTooltipMessage: '外す',
                ),
              for (var i = assigned.length; i < need; i++)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(color: C.badBg, borderRadius: BorderRadius.circular(20), border: Border.all(color: C.bad, width: 1.5)),
                  child: const Text('空き', style: TextStyle(color: C.badText, fontWeight: FontWeight.w700)),
                ),
            ],
          ),
          if (editable) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => _pick(context),
                icon: const Icon(Icons.person_add_alt),
                label: Text('${type.name}に入れる人を選ぶ'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _pick(BuildContext context) async {
    final state = AppScope.of(context);
    final p = state.currentPeriod();
    final list = candidatesFor(state.data, p, day, type.id);
    final chosen = await showModalBottomSheet<Candidate>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.7),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text('${type.name}に入れる人（入りやすい順）', style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
              if (list.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('入れられる人がいません（全員がこの日に勤務しています）。')),
              for (final cnd in list)
                ListTile(
                  leading: _badge(cnd.avail),
                  title: Text(cnd.staff.name),
                  subtitle: Text('${cnd.block == null ? '問題なし' : '注意：${cnd.block}'}${_timeText(p, cnd.staff.id, day)}', style: TextStyle(fontSize: 12, color: cnd.block == null ? C.okText : C.badText)),
                  trailing: cnd.avail == Avail.ok || cnd.avail == Avail.maybe
                      ? IconButton(
                          tooltip: '出られる時間を直す',
                          icon: const Icon(Icons.schedule),
                          onPressed: () async {
                            final st = state.data.store!;
                            final r = await editAvailTime(
                              c,
                              title: '${cnd.staff.name}さんが、この日に出られる時間',
                              openMin: st.openMin,
                              closeMin: st.closeMin,
                              current: p.availTimes[cnd.staff.id]?[day],
                            );
                            if (r == null) return;
                            await state.update((_) {
                              final m = p.availTimes.putIfAbsent(cnd.staff.id, () => {});
                              if (r.all) {
                                m.remove(day);
                              } else {
                                m[day] = (r.from, r.to);
                              }
                            });
                            if (c.mounted) Navigator.pop(c);
                            if (context.mounted) await _pick(context); // 直したあとの、並びと注意で、開き直す
                          },
                        )
                      : null,
                  onTap: () => Navigator.pop(c, cnd),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || !context.mounted) return;
    if (chosen.block != null) {
      final ok = await confirmDialog(context, '${chosen.staff.name}さんを入れますか？', '「${chosen.block}」に当たります。それでも入れますか？', ok: '入れる');
      if (!ok || !context.mounted) return;
    }
    await state.update((_) => p.assignments.add(Assignment(day: day, shiftTypeId: type.id, staffId: chosen.staff.id, locked: true)));
  }

  Widget _badge(Avail? a) {
    final (text, bg, fg) = switch (a) {
      Avail.ok => ('○ 可', C.okBg, C.okText),
      Avail.maybe => ('△', C.warnBg, C.warnText),
      Avail.ng => ('× 休み', C.badBg, C.badText),
      null => ('未入力', C.soft, C.sub),
    };
    return SizedBox(width: 60, child: Pill(text, bg: bg, fg: fg));
  }
}

/// その人の、その日に出られる時間（あれば）。「　希望：10:00〜15:00」
String _timeText(Period p, String staffId, int day) {
  final t = p.availTimes[staffId]?[day];
  if (t == null || p.availability[staffId]?[day] == Avail.ng) return '';
  String hm(int m) => '${(m ~/ 60) % 24}:${(m % 60).toString().padLeft(2, '0')}${m >= 1440 ? '（翌）' : ''}';
  return '　希望：${hm(t.$1)}〜${hm(t.$2)}';
}
