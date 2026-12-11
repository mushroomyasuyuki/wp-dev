import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../models.dart';
import '../rules.dart';
import '../scheduler.dart';
import '../server_client.dart';
import 'avail_time_dialog.dart';
import 'common.dart';
import 'server_settings.dart';

/// 希望の入力（S09 の回収状況に相当）。
/// サーバーにつなぐと、スタッフが自分のスマホで希望を入れられる（専用リンク）。つながないときは、店長が代わりに入れる。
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
            _ServerPanel(period: p),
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
                    subtitle: Text(
                      '${_summary(p, s.id)}${p.notes[s.id] == null ? '' : '\nひとこと：${p.notes[s.id]}'}',
                      style: const TextStyle(fontSize: 12, color: C.muted, height: 1.5),
                    ),
                    isThreeLine: p.notes[s.id] != null,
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
    final t = p.availTimes[staffId]?.length ?? 0;
    return '○$ok日・△$maybe日・×$ng日${t > 0 ? '・時間指定$t日' : ''}';
  }
}

/// サーバーとの連携の部分：スタッフ用リンク、締切、希望の取り込み。
class _ServerPanel extends StatefulWidget {
  const _ServerPanel({required this.period});
  final Period period;

  @override
  State<_ServerPanel> createState() => _ServerPanelState();
}

class _ServerPanelState extends State<_ServerPanel> {
  bool busy = false;
  String? error;
  String? info;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final sync = AppScope.of(context).sync;
    if (sync.connected && widget.period.status != PeriodStatus.published) {
      // 画面を開いたら、スタッフと月の情報を、そっと最新にしておく（失敗しても、画面は使える）。
      WidgetsBinding.instance.addPostFrameCallback((_) => _run(() async {
            await sync.syncStaff();
            await sync.syncPeriod(widget.period);
          }));
    }
  }

  Future<void> _run(Future<void> Function() job, {bool quiet = false, String? done}) async {
    if (!mounted) return;
    setState(() {
      busy = true;
      if (!quiet) {
        error = null;
        info = null;
      }
    });
    try {
      await job();
      if (mounted && done != null) setState(() => info = done);
    } on ServerException catch (e) {
      if (mounted && !quiet) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _pickDeadline() async {
    final state = AppScope.of(context);
    final p = widget.period;
    final today = state.clock();
    final initial = p.deadline ?? DateTime(today.year, today.month, today.day).add(const Duration(days: 7));
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(today) ? today : initial,
      firstDate: DateTime(today.year, today.month, today.day),
      lastDate: DateTime(today.year + 1, 12, 31),
      helpText: '希望を出せる最後の日',
    );
    if (picked == null || !mounted) return;
    await state.update((_) {
      p.deadline = picked;
      p.deadlineAuto = false;
    });
    await _run(() => state.sync.syncPeriod(p), done: '締切を ${picked.month}/${picked.day} にしました。');
  }

  Future<void> _clearDeadline() async {
    final state = AppScope.of(context);
    await state.update((_) {
      widget.period.deadline = null;
      widget.period.deadlineAuto = false;
    });
    await _run(() => state.sync.syncPeriod(widget.period), done: '締切をなくしました。');
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final sync = state.sync;
    final p = widget.period;
    if (!sync.connected) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: CardBox(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('スタッフにリンクを送る', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              const Text('スタッフが、自分のスマホ（アプリなし）で、シフト希望を入れたり、確定したシフトを見たりできるようになります。はじめに、サーバーへの保存に同意していただきます。',
                  style: TextStyle(fontSize: 12, color: C.muted, height: 1.6)),
              const SizedBox(height: 10),
              FilledButton.icon(
                icon: const Icon(Icons.send_outlined),
                label: Text(busy ? '準備しています…' : 'スタッフにリンクを送る'),
                onPressed: busy
                    ? null
                    : () => _run(() async {
                          final ok = await connectWithConsent(context);
                          if (ok) await state.sync.syncPeriod(p);
                        }, done: 'サーバーにつながりました。スタッフごとのリンクを送れます。'),
              ),
              if (error != null) ...[const SizedBox(height: 8), Notice(error!, kind: NoticeKind.bad)],
              if (info != null) ...[const SizedBox(height: 8), Notice(info!, kind: NoticeKind.ok)],
            ],
          ),
        ),
      );
    }
    final links = [
      for (final s in state.data.activeStaff)
        if (sync.linkFor(s.id) != null) s,
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: CardBox(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('スタッフのページ', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text('スタッフごとの専用リンクを、1人ずつ送ってください（メッセージ、メールなど、好きなアプリで）。グループにまとめて貼ると、他の人のリンクが見えてしまいます。',
                style: TextStyle(fontSize: 12, color: C.muted, height: 1.6)),
            const SizedBox(height: 10),
            if (p.status != PeriodStatus.published) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('提出期限（シフト希望を出す最後の日）', style: TextStyle(fontSize: 14)),
                subtitle: Text(
                    p.deadline == null
                        ? 'なし'
                        : '${p.deadline!.month}/${p.deadline!.day} の終わりまで${p.deadlineAuto ? '（締め日から自動で入りました）' : ''}',
                    style: const TextStyle(fontSize: 12)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (p.deadline != null) IconButton(tooltip: '期限をなくす', icon: const Icon(Icons.close), onPressed: busy ? null : _clearDeadline),
                    TextButton.icon(
                      icon: const Icon(Icons.edit_calendar_outlined, size: 18),
                      label: const Text('期限を決める'),
                      onPressed: busy ? null : _pickDeadline,
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                onPressed: busy
                    ? null
                    : () => _run(() async {
                          await sync.syncStaff();
                          await sync.syncPeriod(p);
                          final n = await sync.pullAvailability(p);
                          if (mounted) setState(() => info = n == 0 ? 'まだ、サーバーに出された希望はありません。' : '$n人分の希望を取り込みました。');
                        }),
                icon: const Icon(Icons.cloud_download_outlined),
                label: Text(busy ? '通信しています…' : 'サーバーから希望を取り込む'),
              ),
              const SizedBox(height: 4),
              const Text('取り込むと、その人の希望は、サーバーの内容に置き換わります。', style: TextStyle(fontSize: 11, color: C.muted)),
            ],
            const SizedBox(height: 8),
            const SectionLabel('専用リンクを送る'),
            const Notice('リンクは、本人にだけ届くアプリ（メッセージ、メール、LINE など）で送ってください。送る先を選ぶ画面で、宛先を確かめてから送ります。検索やブラウザのアプリは、選ばないでください。', kind: NoticeKind.warn),
            const SizedBox(height: 6),
            if (links.isEmpty)
              Text(busy ? 'リンクを準備しています…' : 'リンクがまだありません。スタッフを登録してください。', style: const TextStyle(fontSize: 12, color: C.muted))
            else
              for (final s in links)
                Row(
                    children: [
                      Expanded(child: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14))),
                      FilledButton.tonalIcon(
                        // アプリ共通のボタンは、横いっぱいに広がる設定なので、横に並べるときは、幅を決め直す。
                        style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                        icon: const Icon(Icons.send, size: 18),
                        label: const Text('リンクを送る'),
                        onPressed: () {
                          final url = sync.linkFor(s.id);
                          if (url == null) return;
                          SharePlus.instance.share(ShareParams(
                            text: '${state.data.store!.name}の${p.shortLabel}のシフトです。${s.name}さん専用のリンクです。希望の入力や、確定したシフトの確認は、ここからできます。'
                                '他の人には教えないでください。\n$url',
                          ));
                        },
                      ),
                      IconButton(
                        tooltip: '${s.name}さんのリンクを作り直す',
                        icon: const Icon(Icons.autorenew),
                        onPressed: busy
                            ? null
                            : () async {
                                final ok = await confirmDialog(context, '${s.name}さんのリンクを作り直しますか？', '古いリンクは、すぐに使えなくなります。新しいリンクを、もう一度送ってください。', ok: '作り直す', danger: true);
                                if (!ok) return;
                                await _run(() => sync.regenerateLink(s.id), done: '${s.name}さんのリンクを作り直しました。');
                              },
                      ),
                    ],
                  ),
            if (error != null) ...[const SizedBox(height: 8), Notice(error!, kind: NoticeKind.bad)],
            if (info != null) ...[const SizedBox(height: 8), Notice(info!, kind: NoticeKind.ok)],
          ],
        ),
      ),
    );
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
  late Map<int, (int, int)> times; // 日 → 出られる時間帯（なければ終日）
  late Period period;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return; // 入力途中の内容を、画面の更新で消さない
    _initialized = true;
    period = AppScope.of(context).currentPeriod();
    values = {...?period.availability[widget.staff.id]};
    times = {...?period.availTimes[widget.staff.id]};
  }

  Future<void> _editTime(int day) async {
    final st = AppScope.of(context).data.store!;
    final r = await editAvailTime(
      context,
      title: '${period.date(day).month}/${period.date(day).day}（${weekdayLabels[period.date(day).weekday]}）に出られる時間',
      openMin: st.openMin,
      closeMin: st.closeMin,
      current: times[day],
    );
    if (r == null) return;
    setState(() {
      if (r.all) {
        times.remove(day);
      } else {
        times[day] = (r.from, r.to);
      }
    });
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
      if (values[day] != Avail.ok && values[day] != Avail.maybe) times.remove(day);
    });
  }

  Future<void> _save() async {
    final state = AppScope.of(context);
    await state.update((_) {
      period.availability[widget.staff.id] = {...values};
      // 出られない日・未入力の日の時間帯は、消す
      period.availTimes[widget.staff.id] = {for (final e in times.entries) if (values[e.key] == Avail.ok || values[e.key] == Avail.maybe) e.key: e.value};
      period.submitted.add(widget.staff.id);
    });
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context).data;
    final openDays = [for (var day = 1; day <= period.length; day++) if (!isClosed(d, period, day)) day];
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
            if (values.entries.any((e) => e.value != Avail.ng)) ...[
              const SizedBox(height: 12),
              const SectionLabel('出られる時間（任意）'),
              CardBox(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final day in openDays)
                      if (values[day] == Avail.ok || values[day] == Avail.maybe)
                        ListTile(
                          dense: true,
                          onTap: () => _editTime(day),
                          title: Text('${period.date(day).month}/${period.date(day).day}（${weekdayLabels[period.date(day).weekday]}）　${values[day]!.mark}'),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            Text(availTimeText(times[day]), style: TextStyle(fontSize: 13, color: times[day] == null ? C.muted : C.ink, fontWeight: FontWeight.w700)),
                            const Icon(Icons.chevron_right, color: C.muted),
                          ]),
                        ),
                  ],
                ),
              ),
            ],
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
        child: Text('${period.dayText(day)}\n休', textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: C.muted)),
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
      label: '${period.date(day).month}月${period.date(day).day}日 ${v?.mark ?? '未入力'}',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _cycle(day),
        child: Container(
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8), border: Border.all(color: border, width: 1.5)),
          alignment: Alignment.center,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FittedBox(fit: BoxFit.scaleDown, child: Text(period.dayText(day), style: TextStyle(fontSize: 11, color: dateTextColor(period.date(day))))),
              Text(v?.mark ?? '–', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: fg)),
              if (v != Avail.ng && period.availTimes[widget.staff.id]?[day] != null) Icon(Icons.schedule, size: 10, color: fg),
            ],
          ),
        ),
      ),
    );
  }
}
