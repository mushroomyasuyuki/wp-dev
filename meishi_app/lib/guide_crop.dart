import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

/// 画面上の枠(guide)に対応する、写真上の範囲を求める。
/// プレビューは BoxFit.cover（画面いっぱいに拡大し、はみ出しを切る）で表示されている前提。
/// margin: 枠ぎりぎりの文字が欠けないよう、枠の外側へ足す余白（枠の短辺に対する割合）。
Rect guideToImageRect(
  Rect guide,
  Size screen,
  int imgW,
  int imgH, {
  double margin = 0.04,
}) {
  final s = (screen.width / imgW) > (screen.height / imgH)
      ? screen.width / imgW
      : screen.height / imgH;
  final shownW = imgW * s, shownH = imgH * s;
  final offX = (shownW - screen.width) / 2, offY = (shownH - screen.height) / 2;
  final m = (guide.width < guide.height ? guide.width : guide.height) * margin;
  double toX(double x) => ((x + offX) / s).clamp(0, imgW.toDouble());
  double toY(double y) => ((y + offY) / s).clamp(0, imgH.toDouble());
  return Rect.fromLTRB(
    toX(guide.left - m),
    toY(guide.top - m),
    toX(guide.right + m),
    toY(guide.bottom + m),
  );
}

@visibleForTesting
Uint8List? cropBytes(Uint8List jpg, Rect guide, Size screen) {
  final src = img.decodeImage(jpg);
  if (src == null) return null;
  final im = img.bakeOrientation(src);
  final r = guideToImageRect(guide, screen, im.width, im.height);
  final w = r.width.round(), h = r.height.round();
  if (w < 200 || h < 100) return null; // 小さすぎるときは切り抜かない
  final out = img.copyCrop(
    im,
    x: r.left.round(),
    y: r.top.round(),
    width: w,
    height: h,
  );
  return Uint8List.fromList(img.encodeJpg(out, quality: 95));
}

/// 撮影した写真を枠で切り抜いて、新しいファイルに保存し、そのパスを返す。失敗したら null。
Future<String?> cropToGuide(String path, Rect guide, Size screen) async {
  try {
    final bytes = await File(path).readAsBytes();
    final out = await compute(
      _cropIsolate,
      _CropArgs(
        bytes,
        guide.left,
        guide.top,
        guide.right,
        guide.bottom,
        screen.width,
        screen.height,
      ),
    );
    if (out == null) return null;
    final dir = await getTemporaryDirectory();
    final f = File(
      '${dir.path}/crop_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    await f.writeAsBytes(out);
    return f.path;
  } catch (_) {
    return null;
  }
}

class _CropArgs {
  final Uint8List bytes;
  final double l, t, r, b, w, h;
  _CropArgs(this.bytes, this.l, this.t, this.r, this.b, this.w, this.h);
}

Uint8List? _cropIsolate(_CropArgs a) =>
    cropBytes(a.bytes, Rect.fromLTRB(a.l, a.t, a.r, a.b), Size(a.w, a.h));
