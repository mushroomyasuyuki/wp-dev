import 'package:flutter/material.dart';

import '../models.dart';
import '../rules.dart';
import '../templates.dart';
import 'common.dart';
import 'holiday_settings.dart';
import 'shift_type_editor.dart';

/// 初期設定アンケート（設計書 §20 の STEP 1〜3 をまとめたもの）。
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  int step = 0;
  final nameCtrl = TextEditingController();
  IndustryTemplate template = templates.first;
  final draft = AppData();
  late final openCtrl = TextEditingController();
  late final closeCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _applyTemplate();
  }

  @override
  void dispose() {
    nameCtrl.dispose();
    openCtrl.dispose();
    closeCtrl.dispose();
    super.dispose();
  }

  void _applyTemplate() {
    applyTemplate(draft, template, cleanText(nameCtrl.text));
    openCtrl.text = hhmm(template.openMin);
    closeCtrl.text = hhmm(template.closeMin);
  }

  bool get _canNext => switch (step) {
        0 => cleanText(nameCtrl.text).isNotEmpty,
        1 => parseHhmm(openCtrl.text) != null && parseHhmm(closeCtrl.text) != null,
        _ => draft.shiftTypes.isNotEmpty,
      };

  Future<void> _finish() async {
    final state = AppScope.of(context);
    draft.store!.name = cleanText(nameCtrl.text);
    await state.update((d) {
      d.store = draft.store;
      d.shiftTypes = draft.shiftTypes;
      d.requirements = draft.requirements;
      d.nextId = draft.nextId;
    });
  }

  @override
  Widget build(BuildContext context) {
    const titles = ['お店について教えてください', '営業時間と休みを教えてください', '勤務の時間帯と休憩'];
    const steps = ['お店について', '営業時間と休み', '勤務区分と休憩'];
    return Scaffold(
      appBar: AppBar(
        leading: step == 0 ? null : IconButton(icon: const Icon(Icons.chevron_left), tooltip: '前の質問へ戻る', onPressed: () => setState(() => step--)),
        title: Text('${steps[step]}　${step + 1} / 3', style: const TextStyle(fontSize: 14, color: C.muted)),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(value: (step + 1) / 3, minHeight: 6, backgroundColor: C.soft, color: C.accent),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(titles[step], style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 14),
                  ...switch (step) { 0 => _step1(), 1 => _step2(), _ => _step3() },
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: FilledButton(
                onPressed: _canNext ? () => step < 2 ? setState(() => step++) : _finish() : null,
                child: Text(step < 2 ? '次へ' : 'はじめる'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _step1() => [
        TextField(
          controller: nameCtrl,
          maxLength: 30,
          decoration: const InputDecoration(labelText: '店舗名'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        const SectionLabel('業種'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in templates)
              ChoiceChip(
                label: Text(t.name),
                selected: template == t,
                onSelected: (_) => setState(() {
                  template = t;
                  _applyTemplate();
                }),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Notice('${template.name}のおすすめ設定を入れておきます。違うところだけ、次の画面で直してください。', kind: NoticeKind.info),
      ];

  List<Widget> _step2() {
    final store = draft.store!;
    return [
      const SectionLabel('定休日（複数選べます）'),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (var wd = 1; wd <= 7; wd++)
            FilterChip(
              label: Text(weekdayLabels[wd]!),
              selected: store.closedWeekdays.contains(wd),
              onSelected: (v) => setState(() => v ? store.closedWeekdays.add(wd) : store.closedWeekdays.remove(wd)),
            ),
        ],
      ),
      const SizedBox(height: 12),
      HolidayClosedSwitch(store: store, onChanged: () => setState(() {})),
      const SizedBox(height: 16),
      const SectionLabel('営業時間'),
      Row(
        children: [
          Expanded(child: TextField(controller: openCtrl, maxLength: 5, decoration: const InputDecoration(labelText: '開店', counterText: ''), onChanged: (_) => _syncHours())),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('〜')),
          Expanded(child: TextField(controller: closeCtrl, maxLength: 5, decoration: const InputDecoration(labelText: '閉店', counterText: ''), onChanged: (_) => _syncHours())),
        ],
      ),
      const SizedBox(height: 16),
      const Text('なぜ聞くの？　定休日はシフトの枠から外し、営業時間は確認のために使います。あとで「設定」から変えられます。',
          style: TextStyle(fontSize: 12, color: C.muted, height: 1.6)),
    ];
  }

  void _syncHours() {
    final o = parseHhmm(openCtrl.text);
    final c = parseHhmm(closeCtrl.text);
    setState(() {
      if (o != null) draft.store!.openMin = o;
      if (c != null) draft.store!.closeMin = c;
    });
  }

  List<Widget> _step3() => [
        const Text('業種の例を入れてあります。お店に合わせて直してください。時間は休憩を含めた時間で入れます。',
            style: TextStyle(fontSize: 13, color: C.muted, height: 1.6)),
        const SizedBox(height: 12),
        ShiftTypeEditor(types: draft.shiftTypes, onChanged: () => setState(() {}), newId: () => draft.newId('t')),
      ];
}
