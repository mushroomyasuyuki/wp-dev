import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../export.dart';
import '../export_files.dart';
import '../models.dart';
import '../rules.dart';
import '../scheduler.dart';
import '../server_client.dart';
import 'common.dart';
import 'day_edit_screen.dart';
import 'export_image_screen.dart';

/// S10 結果カレンダー と S12 確定・出力。
class ResultScreen extends StatefulWidget {
  const ResultScreen({super.key, this.autoGenerate = false});
  final bool autoGenerate;

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  bool _generated = false;
  int _seed = 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.autoGenerate && !_generated) {
      _generated = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _generate());
    }
  }

  Future<void> _generate({bool again = false}) async {
    final state = AppScope.of(context);
    final p = state.currentPeriod();
    if (p.status == PeriodStatus.published || state.isPastPeriod(p)) return;
    if (again) _seed++;
    final r = generateSchedule(state.data, p, seed: _seed);
    await state.update((_) {
      p.assignments = r.assignments;
      p.status = PeriodStatus.draft;
    });
    if (mounted) toast(context, r.shortageSlots == 0 ? '作成しました。不足はありません。' : '作成しました。不足が${r.shortageSlots}枠あります。');
  }

  Future<void> _publish(Period p, ScheduleResult r) async {
    final state = AppScope.of(context);
    if (r.shortageSlots > 0) {
      final ok = await confirmDialog(context, '不足が残っています', '不足が${r.shortageSlots}枠ありますが、このまま確定しますか？', ok: '確定する');
      if (!ok) return;
    }
    await state.update((_) {
      p.status = PeriodStatus.published;
      p.publishedAt = DateTime.now();
    });
    if (!mounted) return;
    toast(context, '確定しました');
    await _publishToServer(p);
  }

  /// サーバーにつながっていれば、スタッフのページにも公開する。失敗しても、確定はアプリに残る。
  Future<void> _publishToServer(Period p) async {
    final state = AppScope.of(context);
    if (!state.sync.connected) return;
    try {
      await state.sync.publish(p);
      if (mounted) toast(context, 'スタッフのページにも公開しました');
    } on ServerException catch (e) {
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('スタッフのページに公開できませんでした', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            content: Text('${e.message}\n\n確定は、このアプリに保存されています。通信が戻ったら、「スタッフのページに公開し直す」を押してください。', style: const TextStyle(height: 1.6)),
            actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('閉じる'))],
          ),
        );
      }
    }
  }

  Future<void> _unpublish(Period p) async {
    final ok = await confirmDialog(context, '確定を取り消しますか？', '下書きに戻して、修正できるようにします。');
    if (!ok || !mounted) return;
    final state = AppScope.of(context);
    await state.update((_) => p.status = PeriodStatus.draft);
    // スタッフのページからも、確定シフトを引っ込める（失敗しても、アプリの操作は続ける）。
    if (state.sync.connected) {
      try {
        await state.sync.syncPeriod(p);
      } on ServerException catch (e) {
        if (mounted) toast(context, 'スタッフのページの更新に失敗しました：${e.message}');
      }
    }
  }

  Future<void> _shareCsv(AppData d, Period p) async {
    await cleanupExportFiles();
    final dir = await getTemporaryDirectory();
    final name = 'shift_${p.year}${p.month.toString().padLeft(2, '0')}_${safeFileName(d.store!.name)}.csv';
    final file = File('${dir.path}/$name');
    await file.writeAsString(buildCsv(d, p), flush: true);
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'text/csv')], subject: '${p.label}のシフト'));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final d = state.data;
    final p = state.currentPeriod();
    final hasDraft = p.status != PeriodStatus.collecting;
    final past = state.isPastPeriod(p); // 過去のシフトは、見るだけ
    final r = evaluateSchedule(d, p);
    final shortDays = {for (final s in r.shortages) s.day};

    return Scaffold(
      appBar: AppBar(
        title: Text('${p.label} シフト作成'),
        actions: [
          if (p.status != PeriodStatus.published && !past)
            TextButton(onPressed: () => _generate(again: hasDraft), child: Text(hasDraft ? '作り直す' : '自動作成')),
        ],
      ),
      body: SafeArea(
        child: !hasDraft
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    const Notice('まだ作成していません。希望を入力してから「自動作成」を押してください。', kind: NoticeKind.info),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: _generate, child: const Text('自動作成する')),
                  ],
                ),
              )
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (past)
                    const Padding(padding: EdgeInsets.only(bottom: 12), child: Notice('過去のシフトです。見るだけで、直せません。', kind: NoticeKind.info))
                  else if (p.status == PeriodStatus.published)
                    const Padding(padding: EdgeInsets.only(bottom: 12), child: Notice('確定済みです。直すときは、下の「確定を取り消す」を押します。', kind: NoticeKind.ok)),
                  Row(
                    children: [
                      _stat('人数不足', '${r.shortageSlots}枠', C.badBg, C.badText),
                      const SizedBox(width: 8),
                      _stat('△で入れた', '${r.maybeCount}回', C.warnBg, C.warnText),
                      const SizedBox(width: 8),
                      _stat('希望どおり', '${r.okRate}%', C.okBg, C.okText),
                    ],
                  ),
                  const SizedBox(height: 12),
                  CardBox(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        weekdayHeader(),
                        const SizedBox(height: 4),
                        GridView.count(
                          crossAxisCount: 7,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          mainAxisSpacing: 4,
                          crossAxisSpacing: 4,
                          childAspectRatio: 0.95,
                          children: [for (final day in monthCells(p)) _cell(d, p, day, shortDays.contains(day), past)],
                        ),
                        const SizedBox(height: 6),
                        Text(past ? '数字は「入る人数 / 必要人数」。' : '数字は「入る人数 / 必要人数」。日付をタップして調整します。', style: TextStyle(fontSize: 11, color: C.muted)),
                      ],
                    ),
                  ),
                  if (r.shortages.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const SectionLabel('不足している日'),
                    CardBox(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          for (final s in r.shortages.take(8))
                            ListTile(
                              title: Text('${p.date(s.day).month}/${p.date(s.day).day}（${weekdayLabels[p.date(s.day).weekday]}）　${d.typeById(s.typeId)?.name ?? ''} あと${s.missing}人',
                                  style: const TextStyle(fontSize: 14, color: C.badText, fontWeight: FontWeight.w700)),
                              subtitle: Text('理由：${s.reason}', style: const TextStyle(fontSize: 12)),
                              trailing: past ? null : const Icon(Icons.chevron_right),
                              onTap: past ? null : () => _openDay(s.day),
                            ),
                          if (r.shortages.length > 8)
                            Padding(padding: const EdgeInsets.all(12), child: Text('ほか${r.shortages.length - 8}件', style: const TextStyle(color: C.muted))),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  if (p.status == PeriodStatus.draft && !past) ...[
                    FilledButton(onPressed: () => _publish(p, r), child: const Text('確認して確定する')),
                    const SizedBox(height: 6),
                    const Text('不足が残っていても確定できます。', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: C.muted)),
                  ] else ...[
                    FilledButton.icon(
                      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ExportImageScreen())),
                      icon: const Icon(Icons.image_outlined),
                      label: const Text('画像で共有する'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(onPressed: () => _shareCsv(d, p), icon: const Icon(Icons.table_view_outlined), label: const Text('CSVで共有する（給与ソフト・表計算向け）')),
                    const SizedBox(height: 8),
                    if (AppScope.of(context).sync.connected && !past) ...[
                      OutlinedButton.icon(onPressed: () => _publishToServer(p), icon: const Icon(Icons.cloud_upload_outlined), label: const Text('スタッフのページに公開し直す')),
                      const SizedBox(height: 8),
                    ],
                    if (!past) TextButton(onPressed: () => _unpublish(p), child: const Text('確定を取り消す')),
                  ],
                ],
              ),
      ),
    );
  }

  void _openDay(int day) => Navigator.push(context, MaterialPageRoute(builder: (_) => DayEditScreen(day: day)));

  Widget _stat(String label, String value, Color bg, Color fg) => Expanded(
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(fontSize: 12, color: fg)),
              Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: fg)),
            ],
          ),
        ),
      );

  Widget _cell(AppData d, Period p, int? day, bool short, bool past) {
    if (day == null) return const SizedBox.shrink();
    if (isClosed(d, p, day)) {
      return Container(
        decoration: BoxDecoration(color: C.soft, borderRadius: BorderRadius.circular(8)),
        alignment: Alignment.center,
        child: Text('${p.dayText(day)}\n休', textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: C.muted)),
      );
    }
    final need = d.shiftTypes.fold<int>(0, (a, t) => a + d.needOn(p.date(day), t.id));
    final filled = p.assignments.where((a) => a.day == day).length;
    final note = d.noteOn(p.date(day));
    return Semantics(
      button: true,
      label: '${p.date(day).month}月${p.date(day).day}日 $filled人 必要$need人${short ? ' 不足あり' : ''}${note.isEmpty ? '' : ' メモ：$note'}',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: past ? null : () => _openDay(day),
        child: Container(
          decoration: BoxDecoration(
            color: short ? C.badBg : Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: short ? C.bad : C.line, width: short ? 2 : 1),
          ),
          alignment: Alignment.center,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FittedBox(fit: BoxFit.scaleDown, child: Text(p.dayText(day), style: TextStyle(fontSize: 12, color: dateTextColor(p.date(day))))),
              if (note.isNotEmpty) const Icon(Icons.sticky_note_2_outlined, size: 10, color: C.accent),
              FittedBox(fit: BoxFit.scaleDown, child: Text('$filled/$need', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: short ? C.badText : C.okText))),
            ],
          ),
        ),
      ),
    );
  }
}
