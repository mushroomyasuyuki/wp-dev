import 'package:flutter/material.dart';

import '../server_client.dart';
import 'common.dart';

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
    final host = state.data.serverUrl == null ? '' : (Uri.tryParse(state.data.serverUrl!)?.host ?? '');
    return CardBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (connected) ...[
            Row(
              children: [
                const Icon(Icons.cloud_done_outlined, color: C.okText),
                const SizedBox(width: 8),
                Expanded(child: Text('つながっています\n$host', style: const TextStyle(fontSize: 14, height: 1.5))),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('スタッフが全員のシフトを見られる', style: TextStyle(fontSize: 14)),
              subtitle: const Text('オフにすると、スタッフには自分のシフトだけが見えます（次に確定・公開するときから）', style: TextStyle(fontSize: 12)),
              value: state.data.allowStaffViewAll,
              onChanged: (v) => state.update((d) => d.allowStaffViewAll = v),
            ),
            Row(
              children: [
                Expanded(child: OutlinedButton(onPressed: busy ? null : _check, child: const Text('接続を確かめる'))),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(foregroundColor: C.bad, side: const BorderSide(color: C.bad)),
                    onPressed: busy ? null : _disconnect,
                    child: const Text('接続をやめる'),
                  ),
                ),
              ],
            ),
          ] else ...[
            const Text(
              'さくらのレンタルサーバーにスタッフ用のページを置くと、スタッフが自分のスマホ（アプリなし）で、希望を入れたり、確定シフトを見たりできます。'
              'WordPress のプラグインを入れた場合は、URL は「https://サイト/shift-app」の形で、WordPress の「設定 → シフトアプリ連携」に出ます。'
              '準備のしかたは、README を見てください。',
              style: TextStyle(fontSize: 12, color: C.muted, height: 1.6),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: url,
              enabled: !busy,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'サーバーのURL', hintText: 'https://shift.example.jp'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: key,
              enabled: !busy,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: '接続キー（初期設定で出た、43文字）'),
            ),
            const SizedBox(height: 12),
            FilledButton(onPressed: busy ? null : _connect, child: Text(busy ? '確かめています…' : 'つなぐ')),
          ],
          if (error != null) ...[const SizedBox(height: 10), Notice(error!, kind: NoticeKind.bad)],
          if (info != null) ...[const SizedBox(height: 10), Notice(info!, kind: NoticeKind.ok)],
          const SizedBox(height: 10),
          const Text(
            'サーバーに送るのは、スタッフの表示名、希望、確定シフトだけです。時給、PIN、打刻の記録、連絡先は送りません。通信は https だけです。',
            style: TextStyle(fontSize: 11, color: C.muted, height: 1.6),
          ),
        ],
      ),
    );
  }
}
