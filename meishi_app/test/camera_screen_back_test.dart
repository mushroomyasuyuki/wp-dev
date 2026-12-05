import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meishi_app/screens/camera_screen.dart';

/// 「カメラが1台もない端末」の偽物。撮影画面は、エラー画面（標準のカメラで撮る／閉じる）になる。
class _NoCameraPlatform extends CameraPlatform {
  @override
  Future<List<CameraDescription>> availableCameras() async => [];
}

/// 「開く」ボタンでカメラ画面を開き、戻ってきた値を画面に表示する小さなアプリ。
class _Host extends StatefulWidget {
  const _Host();
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  String result = '未実行';
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        Text('結果:$result'),
        ElevatedButton(
          onPressed: () async {
            final r = await Navigator.push<Object?>(
              context,
              MaterialPageRoute(builder: (_) => const CameraScreen()),
            );
            setState(() => result = r == null ? 'null' : r.toString());
          },
          child: const Text('開く'),
        ),
      ],
    ),
  );
}

void main() {
  setUp(() => CameraPlatform.instance = _NoCameraPlatform());

  Future<void> openCamera(WidgetTester t) async {
    await t.pumpWidget(const MaterialApp(home: _Host()));
    await t.tap(find.text('開く'));
    await t.pumpAndSettle(); // テスト環境ではカメラが無く、エラー画面になる
  }

  testWidgets('エラー画面の「閉じる」は false（キャンセル）を返す', (t) async {
    await openCamera(t);
    expect(find.text('標準のカメラで撮る'), findsOneWidget); // エラー画面になっている
    await t.tap(find.text('閉じる'));
    await t.pumpAndSettle();
    expect(find.text('結果:false'), findsOneWidget);
  });

  testWidgets('「標準のカメラで撮る」は null（カメラが使えない）を返す', (t) async {
    await openCamera(t);
    await t.tap(find.text('標準のカメラで撮る'));
    await t.pumpAndSettle();
    expect(find.text('結果:null'), findsOneWidget);
  });

  testWidgets('システムの戻る操作も false（キャンセル）を返し、標準のカメラは開かない', (t) async {
    await openCamera(t);
    // Androidのシステムの戻る（戻るボタン／戻るジェスチャー）と同じ通知を、アプリに送る
    final message = const JSONMethodCodec().encodeMethodCall(
      const MethodCall('popRoute'),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage('flutter/navigation', message, (_) {});
    await t.pumpAndSettle();
    expect(find.text('結果:false'), findsOneWidget);
    expect(find.text('結果:null'), findsNothing);
  });
}
