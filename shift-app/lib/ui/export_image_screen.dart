import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../export.dart';
import '../export_files.dart';
import '../holidays.dart';
import '../models.dart';
import '../rules.dart';
import '../scheduler.dart';
import 'common.dart';

enum SheetMode { calendar, table }

/// 確定シフトの画像（PNG）。端末の共有機能で好きなアプリへ送る（設計書 §22.5）。
/// 既定はカレンダー形式（日〜土）。土曜は青、日曜は赤で示す。表の形式にも切り替えられる。
class ExportImageScreen extends StatefulWidget {
  const ExportImageScreen({super.key});

  @override
  State<ExportImageScreen> createState() => _ExportImageScreenState();
}

class _ExportImageScreenState extends State<ExportImageScreen> {
  final _key = GlobalKey();
  bool _busy = false;
  SheetMode _mode = SheetMode.calendar;

  Future<void> _share(AppData d, Period p) async {
    setState(() => _busy = true);
    try {
      final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: _mode == SheetMode.calendar ? 2.0 : 2.5);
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
    final sheet = _mode == SheetMode.calendar ? _CalendarSheet(d: d, p: p) : _TableSheet(d: d, p: p);
    return Scaffold(
      appBar: AppBar(title: const Text('画像で共有')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: SegmentedButton<SheetMode>(
                segments: const [
                  ButtonSegment(value: SheetMode.calendar, label: Text('カレンダー'), icon: Icon(Icons.calendar_month_outlined)),
                  ButtonSegment(value: SheetMode.table, label: Text('表'), icon: Icon(Icons.table_rows_outlined)),
                ],
                selected: {_mode},
                onSelectionChanged: (v) => setState(() => _mode = v.first),
              ),
            ),
            // 画面に全体が収まるように縮小して表示し、2本の指で拡大できる（共有する画像は元の大きさで作る）。
            Expanded(
              child: ClipRect(
                child: InteractiveViewer(
                  maxScale: 6,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: FittedBox(
                      fit: BoxFit.contain,
                      alignment: Alignment.topCenter,
                      child: RepaintBoundary(key: _key, child: sheet),
                    ),
                  ),
                ),
              ),
            ),
            const Text('2本の指で広げると拡大できます', style: TextStyle(fontSize: 12, color: C.muted)),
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

const _gridLine = Color(0xFFB9C2CD);

Widget _title(AppData d, Period p, {double size = 20}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${d.store!.name}　${p.label} シフト表', style: TextStyle(fontSize: size, fontWeight: FontWeight.w700, color: C.ink)),
        if (p.publishedAt != null)
          Text('${p.publishedAt!.month}/${p.publishedAt!.day} 確定', style: TextStyle(fontSize: size * 0.6, color: C.muted)),
      ],
    );

Widget _legend(AppData d, {double size = 13}) => Wrap(
      spacing: 16,
      runSpacing: 4,
      children: [
        for (final t in d.shiftTypes)
          Text('${t.name.characters.first}：${t.name} ${hhmm(t.startMin)}〜${hhmm(t.endMin)}', style: TextStyle(fontSize: size, color: C.ink)),
        Text('土曜：青', style: TextStyle(fontSize: size, color: satText, fontWeight: FontWeight.w700)),
        Text('日曜・祝日：赤', style: TextStyle(fontSize: size, color: sunText, fontWeight: FontWeight.w700)),
        Text('灰色：定休日', style: TextStyle(fontSize: size, color: C.muted)),
      ],
    );

/// カレンダー形式：日曜はじまりの月カレンダー。日ごとに「区分の頭文字＋名前」を並べる。
class _CalendarSheet extends StatelessWidget {
  const _CalendarSheet({required this.d, required this.p});
  final AppData d;
  final Period p;

  @override
  Widget build(BuildContext context) {
    const cellW = 150.0;
    final cells = monthCells(p);
    final typeOrder = {for (var i = 0; i < d.shiftTypes.length; i++) d.shiftTypes[i].id: i};
    final byDay = <int, List<Assignment>>{};
    for (final a in p.assignments) {
      byDay.putIfAbsent(a.day, () => []).add(a);
    }
    for (final list in byDay.values) {
      list.sort((a, b) {
        final c = (typeOrder[a.shiftTypeId] ?? 99).compareTo(typeOrder[b.shiftTypeId] ?? 99);
        return c != 0 ? c : (d.staffById(a.staffId)?.name ?? '').compareTo(d.staffById(b.staffId)?.name ?? '');
      });
    }

    Widget dayCell(int? day) {
      if (day == null) {
        return Container(width: cellW, decoration: BoxDecoration(color: const Color(0xFFF7F8FA), border: Border.all(color: _gridLine, width: 0.6)));
      }
      final date = p.date(day);
      final holiday = holidayName(date);
      final closed = isClosed(d, p, day);
      final bg = closed ? C.soft : (dateBg(date) ?? Colors.white);
      final list = byDay[day] ?? const <Assignment>[];
      return Container(
        width: cellW,
        constraints: const BoxConstraints(minHeight: 92),
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
        decoration: BoxDecoration(color: bg, border: Border.all(color: _gridLine, width: 0.6)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(p.dayText(day), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: dateTextColor(date))),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    [?holiday, if (closed) '定休日'].join('・'),
                    style: TextStyle(fontSize: 12, color: holiday != null ? sunText : C.muted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            for (final a in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: _entry(a),
              ),
          ],
        ),
      );
    }

    final weeks = <List<int?>>[for (var i = 0; i < cells.length; i += 7) cells.sublist(i, i + 7)];
    return Container(
      width: cellW * 7 + 32,
      color: Colors.white,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _title(d, p, size: 24),
          const SizedBox(height: 12),
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Container(
                  width: cellW,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == 0 ? sunBg : (i == 6 ? satBg : C.soft),
                    border: Border.all(color: _gridLine, width: 0.6),
                  ),
                  child: Text(
                    sundayFirstLabels[i],
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: i == 0 ? sunText : (i == 6 ? satText : C.ink),
                    ),
                  ),
                ),
            ],
          ),
          for (final w in weeks)
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final day in w) dayCell(day)]),
            ),
          const SizedBox(height: 10),
          _legend(d, size: 14),
        ],
      ),
    );
  }

  Widget _entry(Assignment a) {
    final t = d.typeById(a.shiftTypeId);
    final (bg, fg, border) = typeColors(t);
    final name = d.staffById(a.staffId)?.name ?? '';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(5), border: Border.all(color: border, width: 0.8)),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: '${t?.name.characters.first ?? ''} ', style: TextStyle(fontWeight: FontWeight.w700, color: fg)),
          TextSpan(text: name, style: const TextStyle(color: C.ink)),
        ]),
        style: const TextStyle(fontSize: 14),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// 表の形式：スタッフ×日。土日の列に色をつける。
class _TableSheet extends StatelessWidget {
  const _TableSheet({required this.d, required this.p});
  final AppData d;
  final Period p;

  @override
  Widget build(BuildContext context) {
    const nameW = 64.0;
    const cellW = 28.0;
    const rowH = 28.0;
    const headH = 38.0;
    final staff = d.staff.where((s) => s.active || p.assignments.any((a) => a.staffId == s.id)).toList();
    final byKey = {for (final a in p.assignments) '${a.staffId}_${a.day}': a};
    final width = nameW + cellW * p.length + 16;

    Widget box(Widget child, {Color bg = Colors.white, double w = cellW, double h = rowH}) => Container(
          width: w,
          height: h,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: bg, border: Border.all(color: _gridLine, width: 0.5)),
          child: child,
        );

    return Container(
      width: width,
      color: Colors.white,
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _title(d, p, size: 16),
          const SizedBox(height: 6),
          Row(children: [
            box(const Text('名前', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)), w: nameW, h: headH, bg: C.soft),
            for (var day = 1; day <= p.length; day++)
              () {
                final date = p.date(day);
                final wd = date.weekday;
                final color = dateTextColor(date);
                return box(
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(p.dayText(day), style: TextStyle(fontSize: 11, height: 1.2, color: color)),
                      Text(weekdayLabels[wd]!, style: TextStyle(fontSize: 10, height: 1.2, color: color, fontWeight: color != C.ink ? FontWeight.w700 : FontWeight.w400)),
                    ],
                  ),
                  h: headH,
                  bg: dateBg(date) ?? C.soft,
                );
              }(),
          ]),
          for (final s in staff)
            Row(children: [
              box(Text(s.name, style: const TextStyle(fontSize: 11), overflow: TextOverflow.ellipsis), w: nameW),
              for (var day = 1; day <= p.length; day++)
                () {
                  if (isClosed(d, p, day)) return box(const SizedBox.shrink(), bg: C.soft);
                  final a = byKey['${s.id}_$day'];
                  if (a == null) return box(const SizedBox.shrink(), bg: dateBg(p.date(day)) ?? Colors.white);
                  final t = d.typeById(a.shiftTypeId);
                  final (bg, fg, _) = typeColors(t);
                  return box(Text(t?.name.characters.first ?? '', style: TextStyle(fontSize: 11, color: fg, fontWeight: FontWeight.w700)), bg: bg);
                }(),
            ]),
          const SizedBox(height: 6),
          _legend(d, size: 10),
        ],
      ),
    );
  }
}
