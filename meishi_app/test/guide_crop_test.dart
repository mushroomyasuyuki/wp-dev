import 'dart:ui' show Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:meishi_app/guide_crop.dart';

void main() {
  test('画面と写真の縦横比が同じなら、枠の比率どおりに写真上へ対応する', () {
    // 画面1000x2000、写真2000x4000（同じ比率）。枠は画面の中央 (100,500)-(900,1000)
    final r = guideToImageRect(
      const Rect.fromLTRB(100, 500, 900, 1000),
      const Size(1000, 2000),
      2000,
      4000,
      margin: 0,
    );
    expect(r.left, closeTo(200, 0.5));
    expect(r.top, closeTo(1000, 0.5));
    expect(r.right, closeTo(1800, 0.5));
    expect(r.bottom, closeTo(2000, 0.5));
  });

  test('写真のほうが縦に長いとき（coverで上下が切れて見える）、切れた分のずれを補正する', () {
    // 画面1000x1800、写真1000x2000。拡大率1、上下に100ずつ切れて表示される
    final r = guideToImageRect(
      const Rect.fromLTRB(0, 0, 1000, 100),
      const Size(1000, 1800),
      1000,
      2000,
      margin: 0,
    );
    expect(r.top, closeTo(100, 0.5)); // 画面の一番上＝写真の100行目
    expect(r.bottom, closeTo(200, 0.5));
  });

  test('余白は写真の外にはみ出さない', () {
    final r = guideToImageRect(
      const Rect.fromLTRB(0, 0, 1000, 500),
      const Size(1000, 2000),
      1000,
      2000,
    );
    expect(r.left, 0);
    expect(r.top, 0);
  });

  test('枠の外にある文字（黒い帯）は、切り抜きから外れる', () {
    final im = img.Image(width: 1000, height: 2000);
    img.fill(im, color: img.ColorRgb8(255, 255, 255));
    img.fillRect(
      im,
      x1: 0,
      y1: 0,
      x2: 1000,
      y2: 300,
      color: img.ColorRgb8(0, 0, 0),
    ); // 枠の上の余計な物
    final jpg = img.encodeJpg(im, quality: 95);
    final out = cropBytes(
      jpg,
      const Rect.fromLTRB(50, 600, 950, 1200),
      const Size(1000, 2000),
    )!;
    final c = img.decodeImage(out)!;
    // 切り抜きの中に黒い帯が残っていない（上端の画素が白）
    expect(img.getLuminance(c.getPixel(c.width ~/ 2, 2)), greaterThan(200));
    expect(c.height, lessThan(800));
  });
}
