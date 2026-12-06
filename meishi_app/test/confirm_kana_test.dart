import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meishi_app/auto_kana.dart';
import 'package:meishi_app/db.dart';
import 'package:meishi_app/main.dart' as app;
import 'package:meishi_app/models.dart';
import 'package:meishi_app/screens/confirm_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<String> fake(String t) async {
  const d = {'山田': 'ヤマダ', '太郎': 'タロウ', 'サンプル商事': 'サンプルショウジ'};
  return d[t] ?? t;
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUp(() async {
    kanaConverter = fake;
    app.repo = await CardRepo.open(path: inMemoryDatabasePath);
  });
  tearDown(() async => app.repo.close());

  Widget host(BizCard c) => MaterialApp(home: ConfirmScreen(card: c));

  String text(WidgetTester t, String label) => t
      .widget<TextField>(find.widgetWithText(TextField, label))
      .controller!
      .text;

  testWidgets('新しい名刺は、開いた直後に、空のよみがなが自動で入る', (t) async {
    await t.pumpWidget(host(BizCard(name: '山田 太郎', company: '株式会社サンプル商事')));
    await t.pumpAndSettle();
    expect(text(t, 'よみがな'), 'やまだたろう');
    expect(text(t, '会社名のよみがな'), 'さんぷるしょうじ');
  });

  testWidgets('名刺に印刷されたふりがな（すでに入っている読み）は、上書きしない', (t) async {
    await t.pumpWidget(
      host(
        BizCard(
          name: '山田 太郎',
          nameKana: 'やまだたろう',
          company: '株式会社サンプル商事',
          companyKana: 'さんぷる',
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(text(t, 'よみがな'), 'やまだたろう');
    expect(text(t, '会社名のよみがな'), 'さんぷる'); // 入っていた値のまま
  });

  testWidgets('保存済みの名刺の編集では、勝手に埋めない。ボタンを押したときだけ入る', (t) async {
    await t.pumpWidget(
      host(BizCard(id: 1, name: '山田 太郎', company: '株式会社サンプル商事')),
    );
    await t.pumpAndSettle();
    expect(text(t, 'よみがな'), '');
    await t.tap(find.textContaining('よみがなを自動で入力'));
    await t.pumpAndSettle();
    expect(text(t, 'よみがな'), 'やまだたろう');
    expect(text(t, '会社名のよみがな'), 'さんぷるしょうじ');
  });

  testWidgets('読めなかったときは、空のまま（エラーにならない）', (t) async {
    kanaConverter = (s) async => '';
    await t.pumpWidget(host(BizCard(name: '謎斗', company: '謎商事')));
    await t.pumpAndSettle();
    expect(text(t, 'よみがな'), '');
    expect(t.takeException(), isNull);
  });
}
