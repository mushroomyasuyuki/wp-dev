import 'package:flutter/material.dart';

import '../holidays.dart';
import '../models.dart';
import '../rules.dart';
import '../scheduler.dart';
import 'common.dart';

/// 必要人数を、カレンダーを見ながら、日ごとに決める画面。
/// 曜日ごとの標準（必要人数の画面）を、その日だけ上書きする。
class DailyRequirementsScreen extends StatefulWidget {
  const DailyRequirementsScreen({super.key, this.initialMonth});
  final DateTime? initialMonth;

  @override
  State<DailyRequirementsScreen> createState() => _DailyRequirementsScreenState();
}

class _DailyRequirementsScreenState extends State<DailyRequirementsScreen> {
  DateTime month = DateTime(2000, 1, 1); // その月の1日。最初の表示は、didChangeDependencies で決める
  bool _init = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_init) return;
    _init = true;
    // 来月のシフトを作る時期が多いので、アプリが今作っている月から始める。
    final m = widget.initialMonth;
    if (m != null) {
      month = DateTime(m.year, m.month, 1);
    } else {
      final p = AppScope.of(context).currentPeriod();
      month = DateTime(p.start.year, p.start.month, 1);
    }
  }

  void _move(int delta) => setState(() => month = DateTime(month.year, month.month + delta, 1));

  Period? _periodOf(AppData d) {
    for (final p in d.periods) {
      if (p.year == month.year && p.month == month.month) return p;
    }
    return null;
  }

  Future<void> _edit(DateTime date) async {
    final state = AppScope.of(context);
    final d = state.data;
    final counts = {for (final t in d.shiftTypes) t.id: d.needOn(date, t.id)};
    final hadOverride = d.hasDayOverride(date);
    final note = d.noteOn(date);
    final result = await showModalBottomSheet<_EditResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => _DayEditSheet(date: date, types: d.shiftTypes, counts: counts, hadOverride: hadOverride, note: note, standard: {
        for (final t in d.shiftTypes) t.id: d.need(date.weekday, t.id),
      }),
    );
    if (result == null || !mounted) return;
    await state.update((d) {
      final key = AppData.dayKey(date);
      if (result.reset) {
        d.dayRequirements.remove(key);
      } else {
        d.dayRequirements[key] = {...result.counts};
      }
      if (result.note.isEmpty) {
        d.dayNotes.remove(key);
      } else {
        d.dayNotes[key] = result.note;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final d = state.data;
    final p = _periodOf(d);
    final days = DateTime(month.year, month.month + 1, 0).day;
    final first = month.weekday % 7; // 日曜=0
    final cells = <int?>[for (var i = 0; i < first; i++) null, for (var x = 1; x <= days; x++) x];
    while (cells.length % 7 != 0) {
      cells.add(null);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('日ごとの必要人数')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('日を押すと、その日だけ、必要な人数を変えられます。何も変えない日は、曜日ごとの標準になります。', style: TextStyle(fontSize: 13, color: C.muted)),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(tooltip: '前の月', icon: const Icon(Icons.chevron_left), onPressed: () => _move(-1)),
                Text('${month.year}年${month.month}月', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                IconButton(tooltip: '次の月', icon: const Icon(Icons.chevron_right), onPressed: () => _move(1)),
              ],
            ),
            if (p != null && p.status == PeriodStatus.published) ...[
              const Notice('この月は、シフトが確定しています。ここで変えても、作成済みのシフトは変わりません。', kind: NoticeKind.info),
              const SizedBox(height: 8),
            ],
            weekdayHeader(),
            const SizedBox(height: 4),
            for (var r = 0; r < cells.length ~/ 7; r++)
              Row(
                children: [
                  for (var c = 0; c < 7; c++) Expanded(child: _cell(d, cells[r * 7 + c])),
                ],
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Container(width: 10, height: 10, decoration: const BoxDecoration(color: C.accent, shape: BoxShape.circle)),
                const SizedBox(width: 6),
                const Text('その日だけ変えた日', style: TextStyle(fontSize: 12, color: C.muted)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _cell(AppData d, int? day) {
    if (day == null) return const SizedBox(height: 72);
    final date = DateTime(month.year, month.month, day);
    final closed = isClosedDate(d, date);
    final total = d.shiftTypes.fold<int>(0, (a, t) => a + d.needOn(date, t.id));
    final over = d.hasDayOverride(date);
    final note = d.noteOn(date);
    final holiday = isHoliday(date);
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Semantics(
        button: !closed,
        label: '${month.month}月$day日 ${closed ? '休み' : '必要$total人${over ? '（変更あり）' : ''}'}${note.isEmpty ? '' : ' メモ：$note'}',
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: closed ? null : () => _edit(date),
          child: Container(
            height: 72,
            decoration: BoxDecoration(
              color: closed ? C.soft : (dateBg(date) ?? Colors.white),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: over ? C.accent : C.soft, width: over ? 2 : 1),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('$day', style: TextStyle(fontSize: 12, color: dateTextColor(date), fontWeight: holiday ? FontWeight.w700 : FontWeight.w400)),
                const SizedBox(height: 2),
                Text(closed ? '休' : '$total人', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: closed ? C.muted : C.ink)),
                if (note.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Text(note, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 9, color: C.accent)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EditResult {
  _EditResult({required this.counts, this.reset = false, this.note = ''});
  final Map<String, int> counts;
  final bool reset;
  final String note;
}

class _DayEditSheet extends StatefulWidget {
  const _DayEditSheet({required this.date, required this.types, required this.counts, required this.hadOverride, required this.note, required this.standard});
  final DateTime date;
  final List<ShiftType> types;
  final Map<String, int> counts;
  final bool hadOverride;
  final String note;
  final Map<String, int> standard;

  @override
  State<_DayEditSheet> createState() => _DayEditSheetState();
}

class _DayEditSheetState extends State<_DayEditSheet> {
  late final Map<String, int> counts = {...widget.counts};
  late final TextEditingController noteCtrl = TextEditingController(text: widget.note);

  @override
  void dispose() {
    noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final date = widget.date;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${date.month}月${date.day}日（${weekdayLabels[date.weekday]}）の必要人数', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('曜日ごとの標準：${widget.types.map((t) => '${t.name} ${widget.standard[t.id]}人').join('、')}', style: const TextStyle(fontSize: 12, color: C.muted)),
          const SizedBox(height: 8),
          for (final t in widget.types)
            Row(
              children: [
                Expanded(child: Text('${t.name}（${hhmm(t.startMin)}〜${hhmm(t.endMin)}）', style: const TextStyle(fontSize: 14))),
                IconButton(
                  tooltip: '${t.name}を減らす',
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: () => setState(() => counts[t.id] = ((counts[t.id] ?? 0) - 1).clamp(0, 20)),
                ),
                SizedBox(width: 40, child: Text('${counts[t.id] ?? 0}人', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
                IconButton(
                  tooltip: '${t.name}を増やす',
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: () => setState(() => counts[t.id] = ((counts[t.id] ?? 0) + 1).clamp(0, 20)),
                ),
              ],
            ),
          const SizedBox(height: 8),
          TextField(
            controller: noteCtrl,
            maxLength: 40,
            decoration: const InputDecoration(labelText: 'メモ（任意）', hintText: '例：団体予約、棚卸し'),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              if (widget.hadOverride)
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context, _EditResult(counts: const {}, reset: true, note: noteCtrl.text.trim())),
                    child: const Text('人数を標準に戻す'),
                  ),
                ),
              if (widget.hadOverride) const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: () {
                    // 標準と同じ人数なら、「変えた日」にはしない。
                    final same = widget.types.every((t) => (counts[t.id] ?? 0) == (widget.standard[t.id] ?? 0));
                    final note = noteCtrl.text.trim();
                    Navigator.pop(context, same ? _EditResult(counts: const {}, reset: true, note: note) : _EditResult(counts: counts, note: note));
                  },
                  child: const Text('保存する'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
