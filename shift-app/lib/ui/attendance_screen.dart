import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../attendance.dart';
import '../export.dart';
import '../export_files.dart';
import '../models.dart';
import '../rules.dart';
import 'common.dart';
import 'pin_flows.dart';

/// 勤怠一覧（店長が見る）。月ごとに、打刻の実績と、予定とのずれを一覧にする。
class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key});

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  late int year;
  late int month;
  String? staffId; // 絞り込み
  bool _init = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_init) return;
    _init = true;
    final now = AppScope.of(context).clock();
    final label = periodLabelOf(AppScope.of(context).data.store?.closingDay ?? 0, now);
    year = label.$1;
    month = label.$2;
    // スタッフのページで押された打刻を、そっと取り込む（失敗しても、画面は使える）。
    final sync = AppScope.of(context).sync;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await sync.pullPunches();
      } catch (_) {}
    });
  }

  void _shift(int delta) {
    final d = DateTime(year, month + delta, 1);
    setState(() {
      year = d.year;
      month = d.month;
    });
  }

  Future<void> _shareCsv() async {
    final state = AppScope.of(context);
    await cleanupExportFiles();
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/shift_attendance_$year${month.toString().padLeft(2, '0')}_${safeFileName(state.data.store!.name)}.csv');
    await file.writeAsString(buildAttendanceCsv(state.data, year, month, state.clock()), flush: true);
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'text/csv')], subject: '$year年$month月の勤怠'));
  }

  Future<void> _add() async {
    final state = AppScope.of(context);
    if (!await requireManager(context, state)) return;
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => RecordEditScreen(year: year, month: month, closingDay: state.data.store?.closingDay ?? 0)));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final d = state.data;
    final now = state.clock();
    final list = monthAttendance(d, year, month, now, staffId: staffId);
    final totals = totalsByStaff(d, list);
    final all = monthAttendance(d, year, month, now);
    final forgot = all.where((a) => a.forgotOut).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('勤怠'),
        actions: [
          IconButton(tooltip: 'CSVで共有', icon: const Icon(Icons.ios_share), onPressed: all.isEmpty ? null : _shareCsv),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: const Text('打刻を足す')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(tooltip: '前の月', onPressed: () => _shift(-1), icon: const Icon(Icons.chevron_left)),
                Column(children: [
                  Text('$year年$month月', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  if ((state.data.store?.closingDay ?? 0) != 0)
                    Text(() {
                      final (s, e) = periodRange(state.data.store!.closingDay, year, month);
                      return '${s.month}/${s.day}〜${e.month}/${e.day}';
                    }(), style: const TextStyle(fontSize: 12, color: C.muted)),
                ]),
                IconButton(tooltip: '次の月', onPressed: () => _shift(1), icon: const Icon(Icons.chevron_right)),
              ],
            ),
            if (forgot > 0) ...[
              Notice('退勤の打刻忘れが$forgot件あります。該当の行を押して、退勤の時刻を入れてください。', kind: NoticeKind.bad),
              const SizedBox(height: 8),
            ],
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(label: const Text('全員'), selected: staffId == null, onSelected: (_) => setState(() => staffId = null)),
                  ),
                  for (final s in d.staff)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(label: Text(s.name), selected: staffId == s.id, onSelected: (_) => setState(() => staffId = s.id)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (totals.isNotEmpty) ...[
              const SectionLabel('月の合計'),
              CardBox(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final e in totals.entries)
                      ListTile(
                        dense: true,
                        title: Text(d.staffById(e.key)?.name ?? '（削除済み）', style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(
                          '${e.value.days}日・実働 ${minutesLabel(e.value.workMin)}・深夜 ${minutesLabel(e.value.nightMin)}'
                          '${e.value.lateCount > 0 ? '・遅刻${e.value.lateCount}回' : ''}'
                          '${e.value.earlyLeaveCount > 0 ? '・早退${e.value.earlyLeaveCount}回' : ''}'
                          '${e.value.holidayWorkDays > 0 ? '・休日出勤${e.value.holidayWorkDays}日' : ''}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            const SectionLabel('打刻の記録'),
            if (list.isEmpty)
              const CardBox(child: Text('この月の打刻はありません。', style: TextStyle(color: C.muted)))
            else
              CardBox(
                padding: EdgeInsets.zero,
                child: Column(children: [for (final a in list) _row(a)]),
              ),
            const SizedBox(height: 12),
            const Text('時間は、設定の丸めを反映した「記録」の時刻で計算します。深夜は22時〜翌5時の目安です（休憩は引いていません）。',
                style: TextStyle(fontSize: 11, color: C.muted, height: 1.6)),
            if (d.editLog.isNotEmpty) ...[
              const SizedBox(height: 16),
              const SectionLabel('直した履歴（新しい順）'),
              CardBox(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final e in d.editLog.reversed.take(10))
                      ListTile(
                        dense: true,
                        title: Text('${d.staffById(e.staffId)?.name ?? '（削除済み）'}さん', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                        subtitle: Text('${e.at.month}/${e.at.day} ${clockLabel(e.at)}　${e.text}', style: const TextStyle(fontSize: 12)),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _row(DayAttendance a) {
    final date = a.date;
    final badges = <Widget>[
      if (a.forgotOut) const Pill('退勤の打刻忘れ', bg: C.badBg, fg: C.badText),
      if (a.stillWorking) const Pill('出勤中', bg: C.okBg, fg: C.okText),
      if (a.lateMin > 0) Pill('遅刻${a.lateMin}分', bg: C.warnBg, fg: C.warnText),
      if (a.earlyLeaveMin > 0) Pill('早退${a.earlyLeaveMin}分', bg: C.warnBg, fg: C.warnText),
      if (a.record.edited) const Pill('修正あり'),
    ];
    return InkWell(
      onTap: () async {
        final state = AppScope.of(context);
        if (!await requireManager(context, state)) return;
        if (!mounted) return;
        await Navigator.push(context, MaterialPageRoute(builder: (_) => RecordEditScreen(record: a.record, year: year, month: month, closingDay: state.data.store?.closingDay ?? 0)));
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.soft))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 52,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${date.month}/${date.day}', style: TextStyle(fontWeight: FontWeight.w700, color: dateTextColor(date))),
                  Text(weekdayLabels[date.weekday]!, style: TextStyle(fontSize: 12, color: dateTextColor(date, normal: C.muted))),
                ],
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(a.staff?.name ?? '（削除済み）', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    '${clockLabel(a.record.inAt)}〜${a.record.outAt == null ? '' : clockLabel(a.record.outAt!)}'
                    '${a.scheduledStart == null ? '　予定なし' : '　予定 ${clockLabel(a.scheduledStart!)}〜${clockLabel(a.scheduledEnd!)}'}',
                    style: const TextStyle(fontSize: 12, color: C.sub),
                  ),
                  if (badges.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Wrap(spacing: 4, runSpacing: 4, children: badges)),
                ],
              ),
            ),
            Text(a.roundedOut == null ? '—' : minutesLabel(a.workMin), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}

/// 打刻を直す・足す・消す。直した内容と理由は、履歴に残る。
class RecordEditScreen extends StatefulWidget {
  const RecordEditScreen({super.key, this.record, required this.year, required this.month, this.closingDay = 0});
  final TimeRecord? record; // null なら足す
  final int year;
  final int month;
  final int closingDay;

  @override
  State<RecordEditScreen> createState() => _RecordEditScreenState();
}

class _RecordEditScreenState extends State<RecordEditScreen> {
  late DateTime inAt;
  DateTime? outAt;
  String? staffId;
  final reason = TextEditingController();
  String? error;

  @override
  void initState() {
    super.initState();
    final r = widget.record;
    if (r != null) {
      inAt = r.inAt;
      outAt = r.outAt;
      staffId = r.staffId;
    } else {
      final today = DateTime.now();
      final (s, e) = periodRange(widget.closingDay, widget.year, widget.month);
      final base = (!today.isBefore(s) && !today.isAfter(DateTime(e.year, e.month, e.day, 23, 59))) ? today : s;
      inAt = DateTime(base.year, base.month, base.day, 9, 0);
      outAt = DateTime(base.year, base.month, base.day, 15, 0);
    }
  }

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  Future<DateTime?> _pickDateTime(DateTime initial) async {
    final date = await showDatePicker(context: context, initialDate: initial, firstDate: DateTime(2020), lastDate: DateTime(2100));
    if (date == null || !mounted) return null;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  Future<void> _save() async {
    final state = AppScope.of(context);
    if (staffId == null) {
      setState(() => error = 'スタッフを選んでください。');
      return;
    }
    if (outAt != null && !outAt!.isAfter(inAt)) {
      setState(() => error = '退勤は、出勤より後の時刻にしてください。');
      return;
    }
    if (outAt != null && outAt!.difference(inAt) > const Duration(hours: 24)) {
      setState(() => error = '出勤から退勤まで24時間を超えています。時刻を確かめてください。');
      return;
    }
    if (cleanText(reason.text).isEmpty) {
      setState(() => error = '直した理由を入れてください（履歴に残ります）。');
      return;
    }
    if (widget.record == null) {
      await state.addRecord(staffId!, inAt: inAt, outAt: outAt, reason: reason.text);
    } else {
      await state.editRecord(widget.record!, inAt: inAt, outAt: outAt, reason: reason.text);
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    if (cleanText(reason.text).isEmpty) {
      setState(() => error = '消す理由を入れてください（履歴に残ります）。');
      return;
    }
    final ok = await confirmDialog(context, 'この打刻を消しますか？', '消した記録は元に戻せません（消したことは履歴に残ります）。', ok: '消す', danger: true);
    if (!ok || !mounted) return;
    await AppScope.of(context).deleteRecord(widget.record!, reason: reason.text);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context).data;
    final isNew = widget.record == null;
    String fmt(DateTime t) => '${t.month}/${t.day}（${weekdayLabels[t.weekday]}） ${clockLabel(t)}';
    return Scaffold(
      appBar: AppBar(title: Text(isNew ? '打刻を足す' : '打刻を直す')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (isNew) ...[
              DropdownButtonFormField<String>(
                initialValue: staffId,
                decoration: const InputDecoration(labelText: 'スタッフ'),
                items: [for (final s in d.activeStaff) DropdownMenuItem(value: s.id, child: Text(s.name))],
                onChanged: (v) => setState(() => staffId = v),
              ),
            ] else
              Text('${d.staffById(widget.record!.staffId)?.name ?? '（削除済み）'}さん', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            CardBox(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    title: const Text('出勤'),
                    trailing: Text(fmt(inAt), style: const TextStyle(fontWeight: FontWeight.w700)),
                    onTap: () async {
                      final t = await _pickDateTime(inAt);
                      if (t != null) setState(() => inAt = t);
                    },
                  ),
                  const Divider(height: 1),
                  ListTile(
                    title: const Text('退勤'),
                    trailing: Text(outAt == null ? 'まだ' : fmt(outAt!), style: const TextStyle(fontWeight: FontWeight.w700)),
                    onTap: () async {
                      final t = await _pickDateTime(outAt ?? inAt.add(const Duration(hours: 6)));
                      if (t != null) setState(() => outAt = t);
                    },
                  ),
                ],
              ),
            ),
            if (outAt != null) TextButton(onPressed: () => setState(() => outAt = null), child: const Text('退勤を「まだ」に戻す')),
            const SizedBox(height: 8),
            TextField(
              controller: reason,
              maxLength: 40,
              decoration: const InputDecoration(labelText: '理由（履歴に残ります）', hintText: '例：退勤の打刻を忘れた'),
            ),
            if (error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(error!, style: const TextStyle(color: C.badText))),
            const SizedBox(height: 8),
            FilledButton(onPressed: _save, child: const Text('保存する')),
            if (!isNew) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: C.bad, side: const BorderSide(color: C.bad)),
                onPressed: _delete,
                child: const Text('この打刻を消す'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
