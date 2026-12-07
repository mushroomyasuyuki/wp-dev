import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../attendance.dart';
import '../models.dart';
import '../rules.dart';
import 'common.dart';
import 'pin_flows.dart';

/// 打刻の画面（スタッフが使う）。店長のスマホをこの画面にして、スタッフが自分で出勤・退勤を押す。
/// 戻る操作では終えられない。終えるには店長のPINが要る。アプリを開き直しても、この画面に戻る。
class PunchScreen extends StatefulWidget {
  const PunchScreen({super.key});

  @override
  State<PunchScreen> createState() => _PunchScreenState();
}

class _PunchScreenState extends State<PunchScreen> {
  Timer? _tick;
  Timer? _resultTimer;
  _PunchResult? _result;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _resultTimer?.cancel();
    super.dispose();
  }

  Future<void> _onTapStaff(Staff s) async {
    final state = AppScope.of(context);
    // 初めてのときは、本人がPINを決める。
    if (!s.hasPin) {
      final ok = await setStaffPinFlow(context, state, s);
      if (!ok || !mounted) return;
    } else {
      final ok = await verifyStaffPin(context, state, s);
      if (!ok || !mounted) return;
    }
    final open = state.openRecordOf(s.id);
    final working = open != null;
    final choice = await showModalBottomSheet<bool>(
      context: context,
      isDismissible: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${s.name}さん', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(working ? '出勤中です（${clockLabel(open.inAt)}から）' : 'いまは退勤しています', style: const TextStyle(color: C.muted)),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 72,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: working ? const Color(0xFF3E3270) : C.accent,
                    minimumSize: const Size.fromHeight(72),
                    textStyle: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
                  ),
                  onPressed: () => Navigator.pop(c, !working),
                  child: Text(working ? '退勤する' : '出勤する'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    final store = state.data.store!;
    if (choice) {
      final r = await state.punchIn(s.id);
      if (r == null) return;
      _showResult(_PunchResult(s.name, true, r.inAt, roundIn(r.inAt, store), store.punchRoundMin > 1));
    } else {
      final r = await state.punchOut(s.id);
      if (r == null || r.outAt == null) return;
      _showResult(_PunchResult(s.name, false, r.outAt!, roundOut(r.outAt!, store), store.punchRoundMin > 1));
    }
  }

  void _showResult(_PunchResult r) {
    _resultTimer?.cancel();
    setState(() => _result = r);
    _resultTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _result = null);
    });
  }

  Future<void> _exit() async {
    final state = AppScope.of(context);
    final ok = await verifyManager(context, state, title: '打刻の画面を終えます。店長のPINを入れてください');
    if (!ok || !mounted) return;
    await state.update((d) => d.punchMode = false);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final d = state.data;
    final now = state.clock();
    final staff = d.activeStaff;
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Column(
                  children: [
                    Text('${now.month}月${now.day}日（${weekdayLabels[now.weekday]}）', style: TextStyle(fontSize: 16, color: dateTextColor(now))),
                    Text(
                      '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}',
                      style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                    Text(d.store!.name, style: const TextStyle(fontSize: 13, color: C.muted)),
                  ],
                ),
              ),
              if (storeClosedOn(d.store!, now))
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Notice(
                    '今日は、お店の休みの日です。出勤の打刻もできます。${isHolidayWorkDay(d.store!, now) ? '（休日出勤として記録されます）' : ''}',
                    kind: NoticeKind.info,
                  ),
                ),
              if (_result != null) _ResultBanner(_result!),
              Expanded(
                child: staff.isEmpty
                    ? const Center(child: Text('スタッフが登録されていません。'))
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(bottom: 8),
                            child: Text('自分の名前を押してください', style: TextStyle(fontSize: 14, color: C.muted)),
                          ),
                          for (final s in staff) _staffTile(state, s),
                        ],
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: TextButton.icon(
                  onPressed: _exit,
                  icon: const Icon(Icons.lock_outline, size: 18),
                  label: const Text('店長が終える'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _staffTile(AppState state, Staff s) {
    final open = state.openRecordOf(s.id);
    final working = open != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: CardBox(
        padding: EdgeInsets.zero,
        child: ListTile(
          minVerticalPadding: 14,
          title: Text(s.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          subtitle: Text(working ? '出勤中（${clockLabel(open.inAt)}から）' : 'タップして打刻', style: TextStyle(color: working ? C.okText : C.muted)),
          trailing: working ? const Pill('出勤中', bg: C.okBg, fg: C.okText) : const Icon(Icons.chevron_right),
          onTap: () => _onTapStaff(s),
        ),
      ),
    );
  }
}

class _PunchResult {
  _PunchResult(this.name, this.isIn, this.at, this.rounded, this.showRounded);
  final String name;
  final bool isIn;
  final DateTime at;
  final DateTime rounded;
  final bool showRounded;
}

class _ResultBanner extends StatelessWidget {
  const _ResultBanner(this.r);
  final _PunchResult r;

  @override
  Widget build(BuildContext context) {
    final color = r.isIn ? C.okText : const Color(0xFF3E3270);
    final bg = r.isIn ? C.okBg : const Color(0xFFE9E4F5);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
      child: Column(
        children: [
          Text('${r.name}さん　${r.isIn ? '出勤' : '退勤'}しました', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: color)),
          const SizedBox(height: 2),
          Text(
            '${clockLabel(r.at)}${r.showRounded ? '（記録は ${clockLabel(r.rounded)}）' : ''}',
            style: TextStyle(fontSize: 18, color: color),
          ),
          Text(r.isIn ? 'きょうも、よろしくお願いします。' : 'おつかれさまでした。', style: TextStyle(fontSize: 13, color: color)),
        ],
      ),
    );
  }
}
