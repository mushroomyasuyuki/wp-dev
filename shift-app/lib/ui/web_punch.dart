import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../export.dart';
import '../export_files.dart';
import '../server_client.dart';
import 'common.dart';

const punchRadiusChoices = [50, 100, 200, 300, 500, 1000];

/// 設定画面の「スタッフのページでの打刻」。GPS（お店の近くだけ）と、お店に貼るQRコードの設定。
class WebPunchCard extends StatefulWidget {
  const WebPunchCard({super.key});

  @override
  State<WebPunchCard> createState() => _WebPunchCardState();
}

class _WebPunchCardState extends State<WebPunchCard> {
  bool busy = false;
  String? error;
  String? info;

  Future<void> _run(Future<void> Function() job, {String? done}) async {
    setState(() {
      busy = true;
      error = null;
      info = null;
    });
    try {
      await job();
      if (mounted && done != null) setState(() => info = done);
    } on ServerException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _setHere() async {
    final state = AppScope.of(context);
    final ok = await confirmDialog(
      context,
      'いまの場所を、お店の場所にしますか？',
      'お店の中（レジの近くなど）で押してください。スタッフは、この場所から、設定した距離の中にいるときだけ、スタッフのページで打刻できます。'
      'お店の場所は、サーバーに送られます。スタッフの位置は、保存されません（お店の近くかを調べるだけです）。',
      ok: 'この場所にする',
    );
    if (!ok || !mounted) return;
    await _run(() async {
      final p = await state.locate();
      await state.sync.setPunchLocation(p.lat, p.lng, state.data.store!.punchRadius);
    }, done: 'お店の場所を決めました。スタッフのページに、タイムカードが出ます。');
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final store = state.data.store!;
    final gpsOn = store.punchLat != null;
    final qrOn = state.data.qrToken != null;
    return CardBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'スタッフが、自分のスマホで、出勤・退勤を押せます。お店の近くにいるときだけ（GPS）、または、お店に貼ったQRコードを読み込んだとき（GPSなし）です。'
            '押された打刻は、このアプリに取り込まれて、打刻の記録になります。',
            style: TextStyle(fontSize: 12, color: C.muted, height: 1.6),
          ),
          const SizedBox(height: 12),
          const Text('GPSで打刻', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(gpsOn ? 'オン（お店の場所を決めてあります）' : 'オフ', style: const TextStyle(fontSize: 12, color: C.muted)),
          const SizedBox(height: 6),
          DropdownButtonFormField<int>(
            initialValue: punchRadiusChoices.contains(store.punchRadius) ? store.punchRadius : 200,
            decoration: const InputDecoration(labelText: '打刻できる距離（お店から）'),
            items: [for (final r in punchRadiusChoices) DropdownMenuItem(value: r, child: Text(r >= 1000 ? '${r ~/ 1000}km' : '${r}m'))],
            onChanged: busy
                ? null
                : (v) async {
                    if (v == null || v == store.punchRadius) return;
                    if (store.punchLat != null) {
                      await _run(() => state.sync.setPunchLocation(store.punchLat!, store.punchLng!, v), done: '距離を ${v}m にしました。');
                    } else {
                      await state.update((_) => store.punchRadius = v);
                    }
                  },
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: FilledButton.tonal(onPressed: busy ? null : _setHere, child: Text(gpsOn ? '場所を決め直す' : 'いまの場所を、お店の場所にする'))),
            ],
          ),
          if (gpsOn) ...[
            const SizedBox(height: 6),
            TextButton(onPressed: busy ? null : () => _run(state.sync.disablePunchLocation, done: 'GPSでの打刻をやめました。'), child: const Text('GPSでの打刻をやめる')),
          ],
          const Divider(height: 28),
          const Text('QRコードで打刻', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
            qrOn ? 'オン' : 'オフ',
            style: const TextStyle(fontSize: 12, color: C.muted),
          ),
          const SizedBox(height: 4),
          const Text(
            'お店に貼ったQRコードを、スタッフが読み込むと、スタッフの名前の一覧が出ます。自分の名前を押すだけで、GPSなしで打刻できます（リンクを先に開く必要は、ありません）。QRコードを知っている人は、だれの名前でも打刻できます。'
            'QRコードの写真が外に出たときは、作り直してください（古いQRは、すぐ使えなくなります）。',
            style: TextStyle(fontSize: 12, color: C.muted, height: 1.6),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonal(
                  onPressed: busy
                      ? null
                      : () async {
                          final nav = Navigator.of(context);
                          await _run(() async {
                            if (!qrOn) await state.sync.createQr();
                          });
                          if (mounted && state.data.qrToken != null) nav.push(MaterialPageRoute(builder: (_) => const QrPosterScreen()));
                        },
                  child: Text(qrOn ? 'QRコードを表示・印刷する' : 'QRコードを作る'),
                ),
              ),
            ],
          ),
          if (qrOn) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: busy
                        ? null
                        : () async {
                            final ok = await confirmDialog(context, 'QRコードを作り直しますか？', '古いQRコードは、すぐ使えなくなります。新しいQRコードを、お店に貼り直してください。', ok: '作り直す', danger: true);
                            if (ok) await _run(() async => state.sync.createQr(), done: '作り直しました。新しいQRコードを、貼り直してください。');
                          },
                    child: const Text('作り直す'),
                  ),
                ),
                Expanded(child: TextButton(onPressed: busy ? null : () => _run(state.sync.disableQr, done: 'QRでの打刻をやめました。'), child: const Text('QRでの打刻をやめる'))),
              ],
            ),
          ],
          if (error != null) ...[const SizedBox(height: 10), Notice(error!, kind: NoticeKind.bad)],
          if (info != null) ...[const SizedBox(height: 10), Notice(info!, kind: NoticeKind.ok)],
          const SizedBox(height: 10),
          const Text(
            'GPSは、偽装できることがあります。リンクやQRコードを、他の人に教えないでください。打刻は、「勤怠」の画面で、店長がいつでも直せます。',
            style: TextStyle(fontSize: 11, color: C.muted, height: 1.6),
          ),
        ],
      ),
    );
  }
}

/// お店に貼るQRコード（画像で共有・印刷できる）。
class QrPosterScreen extends StatefulWidget {
  const QrPosterScreen({super.key});

  @override
  State<QrPosterScreen> createState() => _QrPosterScreenState();
}

class _QrPosterScreenState extends State<QrPosterScreen> {
  final _key = GlobalKey();
  bool _busy = false;

  Future<void> _share(String shopName) async {
    setState(() => _busy = true);
    try {
      final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await cleanupExportFiles();
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/timecard_qr_${safeFileName(shopName)}.png');
      await file.writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'image/png')], subject: 'タイムカードのQRコード'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final url = state.sync.qrUrl;
    final name = state.data.store?.name ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('タイムカードのQRコード')),
      body: SafeArea(
        child: url == null
            ? const Center(child: Text('QRコードがありません。'))
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text('印刷して、お店の、スタッフが読み込みやすい場所に貼ってください。', style: TextStyle(fontSize: 13, color: C.muted)),
                  const SizedBox(height: 12),
                  Center(
                    child: RepaintBoundary(
                      key: _key,
                      child: Container(
                        color: Colors.white,
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.black)),
                            const SizedBox(height: 4),
                            const Text('タイムカード（出勤・退勤）', style: TextStyle(fontSize: 14, color: Colors.black87)),
                            const SizedBox(height: 12),
                            QrImageView(data: url.toString(), size: 240, backgroundColor: Colors.white),
                            const SizedBox(height: 8),
                            const Text('スマホで読み込んで、出勤・退勤を押します', style: TextStyle(fontSize: 12, color: Colors.black87)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: _busy ? null : () => _share(name), child: Text(_busy ? '準備しています…' : '画像で共有・印刷する')),
                ],
              ),
      ),
    );
  }
}
