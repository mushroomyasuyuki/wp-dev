import 'package:flutter/material.dart';

import '../models.dart';
import '../scheduler.dart';
import 'common.dart';

/// 希望の入力（S09 の回収状況に相当）。
/// v0.1 では、店長がスタッフから聞いた希望を入力する。スタッフ用のWeb入力（W01）はサーバー版で提供する。
class AvailabilityScreen extends StatelessWidget {
  const AvailabilityScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final p = state.currentPeriod();
    final staff = state.data.activeStaff;
    return Scaffold(
      appBar: AppBar(title: Text('${p.label}分の希望')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (p.status == PeriodStatus.published)
              const Padding(padding: EdgeInsets.only(bottom: 12), child: Notice('この月は確定済みです。希望を変えても、確定したシフトは変わりません。')),
            const Text('スタッフを選んで、出られる日を入力します。', style: TextStyle(fontSize: 13, color: C.muted)),
            const SizedBox(height: 12),
            for (final s in staff)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: CardBox(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    minVerticalPadding: 12,
                    title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(_summary(p, s.id), style: const TextStyle(fontSize: 12, color: C.muted)),
                    trailing: p.submitted.contains(s.id) ? const Pill('入力済み', bg: C.okBg, fg: C.okText) : const Pill('未入力', bg: C.warnBg, fg: C.warnText),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AvailabilityEditScreen(staff: s))),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            CardBox(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('未入力の人の扱い（自動作成のとき）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                  RadioGroup<UnsubmittedPolicy>(
                    groupValue: p.policy,
                    onChanged: (v) {
                      if (v != null) state.update((_) => p.policy = v);
                    },
                    child: Column(
                      children: [
                        for (final pol in UnsubmittedPolicy.values)
                          RadioListTile<UnsubmittedPolicy>(
                            contentPadding: EdgeInsets.zero,
                            value: pol,
                            title: Text(pol.label, style: const TextStyle(fontSize: 14)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _summary(Period p, String staffId) {
    final m = p.availability[staffId] ?? const {};
    final ok = m.values.where((v) => v == Avail.ok).length;
    final maybe = m.values.where((v) => v == Avail.maybe).length;
    final ng = m.values.where((v) => v == Avail.ng).length;
    if (m.isEmpty) return 'まだ入力がありません';
    return '○$ok日・△$maybe日・×$ng日';
  }
}

/// 1人分の希望の入力（W01 と同じ操作）。日付をタップするたびに ○ → △ → × → 未入力 と切り替わる。
class AvailabilityEditScreen extends StatefulWidget {
  const AvailabilityEditScreen({super.key, required this.staff});
  final Staff staff;

  @override
  State<AvailabilityEditScreen> createState() => _AvailabilityEditScreenState();
}

class _AvailabilityEditScreenState extends State<AvailabilityEditScreen> {
  late Map<int, Avail> values;
  late Period period;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return; // 入力途中の内容を、画面の更新で消さない
    _initialized = true;
    period = AppScope.of(context).currentPeriod();
    values = {...?period.availability[widget.staff.id]};
  }

  void _cycle(int day) {
    setState(() {
      switch (values[day]) {
        case null:
          values[day] = Avail.ok;
        case Avail.ok:
          values[day] = Avail.maybe;
        case Avail.maybe:
          values[day] = Avail.ng;
        case Avail.ng:
          values.remove(day);
      }
    });
  }

  Future<void> _save() async {
    final state = AppScope.of(context);
    await state.update((_) {
      period.availability[widget.staff.id] = {...values};
      period.submitted.add(widget.staff.id);
    });
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context).data;
    final openDays = [for (var day = 1; day <= period.daysInMonth; day++) if (!isClosed(d, period, day)) day];
    final entered = openDays.where(values.containsKey).length;
    return Scaffold(
      appBar: AppBar(title: Text('${widget.staff.name}さんの希望')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => setState(() {
                      for (final day in openDays) {
                        values[day] = Avail.ok;
                      }
                    }),
                    child: const Text('全部 ○'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => setState(() {
                      for (final day in openDays) {
                        final wd = period.date(day).weekday;
                        values[day] = wd >= 6 ? Avail.ng : (values[day] ?? Avail.ok);
                      }
                    }),
                    child: const Text('土日だけ ×'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            CardBox(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(period.label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                      Text('入力済み $entered / ${openDays.length}日', style: const TextStyle(fontSize: 12, color: C.muted)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  weekdayHeader(),
                  const SizedBox(height: 4),
                  GridView.count(
                    crossAxisCount: 7,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                    childAspectRatio: 0.95,
                    children: [for (final day in monthCells(period)) _cell(d, day)],
                  ),
                  const SizedBox(height: 8),
                  const Text('○ 出られる　△ 迷う・条件つき　× 出られない', style: TextStyle(fontSize: 12, color: C.sub)),
                  const Text('日付をタップするたびに ○ → △ → × → 未入力 と切り替わります。', style: TextStyle(fontSize: 11, color: C.muted)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: _save, child: const Text('この内容で保存する')),
            const SizedBox(height: 8),
            const Text('保存すると「入力済み」になります。未入力の日は「△」として扱います。', style: TextStyle(fontSize: 12, color: C.muted)),
          ],
        ),
      ),
    );
  }

  Widget _cell(AppData d, int? day) {
    if (day == null) return const SizedBox.shrink();
    if (isClosed(d, period, day)) {
      return Container(
        decoration: BoxDecoration(color: C.soft, borderRadius: BorderRadius.circular(8)),
        alignment: Alignment.center,
        child: Text('$day\n休', textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: C.muted)),
      );
    }
    final v = values[day];
    final (bg, fg, border) = switch (v) {
      Avail.ok => (C.okBg, C.okText, const Color(0xFF1E7A4D)),
      Avail.maybe => (C.warnBg, C.warnText, const Color(0xFFC9A24A)),
      Avail.ng => (C.badBg, C.badText, C.bad),
      null => (Colors.white, C.muted, const Color(0xFF9AA5B3)),
    };
    return Semantics(
      button: true,
      label: '$day日 ${v?.mark ?? '未入力'}',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _cycle(day),
        child: Container(
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8), border: Border.all(color: border, width: 1.5)),
          alignment: Alignment.center,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('$day', style: TextStyle(fontSize: 11, color: weekdayTextColor(period.date(day).weekday))),
              Text(v?.mark ?? '–', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}
