import 'package:image_picker/image_picker.dart';

/// アプリ内のカメラ画面から戻ってきた値を、次の動作に分ける。
///   写真(XFile)  → 撮影した            → [CameraNext.process]
///   false        → ×・戻るで、撮影せずに閉じた → [CameraNext.cancel]（何もしない）
///   null         → アプリ内のカメラが使えない  → [CameraNext.useSystemCamera]（標準のカメラへ）
enum CameraNext { process, cancel, useSystemCamera }

CameraNext cameraNext(Object? result) {
  if (result is XFile) return CameraNext.process;
  if (result == false) return CameraNext.cancel;
  return CameraNext.useSystemCamera;
}
