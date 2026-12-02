import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../export.dart';
import '../export_files.dart';
import '../models.dart';
import '../rules.dart';
import '../scheduler.dart';
import 'common.dart';

/// 確定シフトの画像（PNG）。スタッフ×日の表を作り、端末の共有機能で好きなアプリへ送る（設計書 §22.5）。
class ExportImageScreen extends StatefulWidget {
  const ExportImageScreen({super.key});

  @override
  State<ExportImageScreen> createState() => _ExportImageScreenState();
}

class _ExportImageScreenState extends State<ExportImageScreen> {
  final _key = GlobalKey();
  bool _busy = false;

  Future<void> _share(AppData d, Period p) async {
    setState(() => _busy = true);
    try {
      final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2.5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await cleanupExportFiles();
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/shift_${p.year}${p.month.toString().padLeft(2, '0')}_${safeFileName(d.store!.name)}.png');
      await file.writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'image/png')], subject: '${p.label}のシフト'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final d = state.data;
    final p = state.currentPeriod();
    return Scaffold(
      appBar: AppBar(title: const Text('画像で共有')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: InteractiveViewer(
                constrained: false,
                minScale: 0.3,
                maxScale: 3,
                child: RepaintBoundary(key: _key, child: _Sheet(d: d, p: p)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(onPressed: _busy ? null : () => _share(d, p), child: Text(_busy ? '作成中…' : 'この画像を共有する')),
            ),
          ],
        ),
      ),
    );
  }
}

class _Sheet extends StatelessWidget {
  const _Sheet({required this.d, required this.p});
  final AppData d;
  final Period p;

  @override
  Widget build(BuildContext context) {
    const nameW = 64.0;
    const cellW = 28.0;
    const rowH = 28.0;
    final staff = d.staff.where((s) => s.active || p.assignments.any((a) => a.staffId == s.id)).toList();
    final byKey = {for (final a in p.assignments) '${a.staffId}_${a.day}': a};
    final width = nameW + cellW * p.daysInMonth + 16;

    Widget cell(String text, {Color bg = Colors.white, Color fg = C.ink, double w = cellW, FontWeight fw = FontWeight.w400}) => Container(
          width: w,
          height: rowH,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: bg, border: Border.all(color: const Color(0xFFB9C2CD), width: 0.5)),
          child: Text(text, style: TextStyle(fontSize: 11, color: fg, fontWeight: fw)),
        );

    return Container(
      width: width,
      color: Colors.white,
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${d.store!.name}　${p.label} シフト表', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          if (p.publishedAt != null)
            Text('${p.publishedAt!.month}/${p.publishedAt!.day} 確定', style: const TextStyle(fontSize: 10, color: C.muted)),
          const SizedBox(height: 6),
          Row(children: [
            cell('名前', w: nameW, bg: C.soft, fw: FontWeight.w700),
            for (var day = 1; day <= p.daysInMonth; day++)
              cell('$day\n${weekdayLabels[p.date(day).weekday]}', bg: C.soft),
          ]),
          for (final s in staff)
            Row(children: [
              cell(s.name, w: nameW),
              for (var day = 1; day <= p.daysInMonth; day++)
                () {
                  if (isClosed(d, p, day)) return cell('', bg: C.soft);
                  final a = byKey['${s.id}_$day'];
                  if (a == null) return cell('');
                  final t = d.typeById(a.shiftTypeId);
                  final (bg, fg, _) = typeColors(t);
                  return cell(t?.name.characters.first ?? '', bg: bg, fg: fg, fw: FontWeight.w700);
                }(),
            ]),
          const SizedBox(height: 6),
          Wrap(spacing: 12, children: [
            for (final t in d.shiftTypes)
              Text('${t.name.characters.first}：${t.name} ${hhmm(t.startMin)}〜${hhmm(t.endMin)}', style: const TextStyle(fontSize: 10)),
            const Text('灰色：定休日', style: TextStyle(fontSize: 10)),
          ]),
        ],
      ),
    );
  }
}
