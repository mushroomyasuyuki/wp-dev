import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:meishi_app/camera_result.dart';

void main() {
  test('撮影した写真が返ったら、処理へ進む', () {
    expect(cameraNext(XFile('/tmp/a.jpg')), CameraNext.process);
  });

  test('×・戻るで閉じた(false)ときは、何もしない（標準のカメラを開かない）', () {
    expect(cameraNext(false), CameraNext.cancel);
  });

  test('アプリ内のカメラが使えない(null)ときだけ、標準のカメラに切り替える', () {
    expect(cameraNext(null), CameraNext.useSystemCamera);
  });
}
