import 'package:flutter/material.dart';

import '../server_client.dart';
import 'common.dart';

/// はじめてスタッフにリンクを送るときの、確認と、自動の連携。同意されなければ false（何も送らない）。
/// 同意されたら、サーバーにお店を作ってつなぎ、スタッフの一覧を送って、リンクを用意する。
Future<bool> connectWithConsent(BuildContext context) async {
  final state = AppScope.of(context);
  final ok = await confirmDialog(
    context,
    'サーバーに保存します。いいですか？',
    'スタッフにリンクを送るために、次の内容を、サーバー（開発元が管理）に保存します。\n\n'
        '・お店の名前\n・スタッフの表示名\n・シフトの希望\n・確定したシフト\n\n'
        '・勤怠の実績（日付・出勤・退勤・実働時間。直近1年分）。スタッフ本人が、自分のページで見るためです\n\n'
        '時給、PIN、連絡先は、送りません。\n'
        'アプリを使わなくなった（最後の接続から$serverRetentionDays日つながらない）ときは、サーバーのデータは、自動で消えます。\n'
        '同意しないときは、何も送られません。アプリだけで、これまでどおり使えます。',
    ok: '同意して送る',
  );
  if (!ok || !context.mounted) return false;
  await state.sync.autoConnect();
  return true;
}

/// 設定画面の「サーバーとの連携」。さくらのレンタルサーバーのURLと、接続キーを入れる。
class ServerCard extends StatefulWidget {
  const ServerCard({super.key});

  @override
  State<ServerCard> createState() => _ServerCardState();
}

class _ServerCardState extends State<ServerCard> {
  final url = TextEditingController();
  final key = TextEditingController();
  bool busy = false;
  String? error;
  String? info;

  @override
  void dispose() {
    url.dispose();
    key.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final state = AppScope.of(context);
    setState(() {
      busy = true;
      error = null;
      info = null;
    });
    try {
      final name = await state.sync.connect(url.text, key.text);
      key.clear();
      // つながったら、スタッフの一覧を送って、専用リンクを用意する。
      await state.sync.syncStaff();
      if (mounted) setState(() => info = 'つながりました（お店：$name）。スタッフ用のリンクを用意しました。');
    } on ServerException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _auto() async {
    setState(() {
      busy = true;
      error = null;
      info = null;
    });
    try {
      final ok = await connectWithConsent(context);
      if (mounted && ok) {
        setState(() => info = 'サーバーにつながりました。スタッフ用のリンクを用意しました。');
      }
    } on ServerException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _check() async {
    final state = AppScope.of(context);
    final c = state.sync.client;
    if (c == null) return;
    setState(() {
      busy = true;
      error = null;
      info = null;
    });
    try {
      final name = await c.connect();
      if (mounted) setState(() => info = 'つながっています（お店：$name）。');
    } on ServerException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _disconnect() async {
    final ok = await confirmDialog(
      context,
      'サーバーとの接続をやめますか？',
      'この端末にある接続キーと、スタッフ用リンクの記録を消します。サーバーにあるデータは、そのまま残ります。つなぎ直すときは、接続キーが必要です。',
      ok: 'やめる',
      danger: true,
    );
    if (!ok || !mounted) return;
    await AppScope.of(context).sync.disconnect();
    if (mounted) setState(() => info = '接続をやめました。');
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final connected = state.sync.connected;
    final host = state.data.serverUrl == null
        ? ''
        : (Uri.tryParse(state.data.serverUrl!)?.host ?? '');
    return CardBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (connected) ...[
            Row(
              children: [
                const Icon(Icons.cloud_done_outlined, color: C.okText),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'つながっています\n$host',
                    style: const TextStyle(fontSize: 14, height: 1.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'スタッフが全員のシフトを見られる',
                style: TextStyle(fontSize: 14),
              ),
              subtitle: const Text(
                'オフにすると、スタッフには自分のシフトだけが見えます（次に確定・公開するときから）',
                style: TextStyle(fontSize: 12),
              ),
              value: state.data.allowStaffViewAll,
              onChanged: (v) => state.update((d) => d.allowStaffViewAll = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('スタッフのページに勤怠の実績を出す', style: TextStyle(fontSize: 14)),
              subtitle: const Text(
                'オンにすると、日付・出勤・退勤・実働時間（直近1年分）を、サーバーに自動で送ります。スタッフは、自分の分だけ見られます。オフにすると、サーバーの実績は消えます（時給は送りません）',
                style: TextStyle(fontSize: 12),
              ),
              value: state.data.sendAttendance,
              onChanged: (v) async {
                try {
                  await state.sync.setSendAttendance(v);
                } on ServerException catch (e) {
                  if (context.mounted) toast(context, e.message);
                }
              },
            ),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: busy ? null : _check,
                    child: const Text('接続を確かめる'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: C.bad,
                      side: const BorderSide(color: C.bad),
                    ),
                    onPressed: busy ? null : _disconnect,
                    child: const Text('接続をやめる'),
                  ),
                ),
              ],
            ),
          ] else ...[
            if (state.sync.expired) ...[
              const Notice(
                '最後の接続から$serverRetentionDays日つながらなかったため、サーバーのデータは、自動で消えました。もう一度、連携できます（スタッフのリンクは、新しくなります）。',
                kind: NoticeKind.warn,
              ),
              const SizedBox(height: 10),
            ],
            const Text(
              'スタッフが、自分のスマホ（アプリなし）で、希望を入れたり、確定シフトを見たりできるようになります。'
              '「スタッフにリンクを送る」を押したときに、同意のうえ、自動でつながります。ここから、先に連携することもできます。',
              style: TextStyle(fontSize: 12, color: C.muted, height: 1.6),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: busy ? null : _auto,
              child: Text(busy ? '準備しています…' : 'サーバーに自動で連携する'),
            ),
            const SizedBox(height: 8),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text(
                '自分のサーバーにつなぐ（上級者向け）',
                style: TextStyle(fontSize: 13),
              ),
              children: [
                const Text(
                  '自分で用意したサーバー（さくらのレンタルサーバーなど）につなぐときは、そのURLと接続キーを入れます。',
                  style: TextStyle(fontSize: 12, color: C.muted, height: 1.6),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: url,
                  enabled: !busy,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'サーバーのURL',
                    hintText: 'https://shift.example.jp',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: key,
                  enabled: !busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: '接続キー（初期設定で出た、43文字）',
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: busy ? null : _connect,
                  child: Text(busy ? '確かめています…' : 'つなぐ'),
                ),
              ],
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 10),
            Notice(error!, kind: NoticeKind.bad),
          ],
          if (info != null) ...[
            const SizedBox(height: 10),
            Notice(info!, kind: NoticeKind.ok),
          ],
          const SizedBox(height: 10),
          const Text(
            'サーバーに送るのは、スタッフの表示名、希望、確定シフト、勤怠の実績（日付・出勤・退勤・実働時間）です。時給、PIN、連絡先は送りません。通信は https だけです。',
            style: TextStyle(fontSize: 11, color: C.muted, height: 1.6),
          ),
        ],
      ),
    );
  }
}
