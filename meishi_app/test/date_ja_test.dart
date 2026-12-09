import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('日付範囲の選択が日本語で表示される', (t) async {
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('ja', 'JP'),
        supportedLocales: const [Locale('ja', 'JP')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => showDateRangePicker(
              context: c,
              firstDate: DateTime(2000),
              lastDate: DateTime(2026, 12, 8),
              saveText: '決定',
            ),
            child: const Text('開く'),
          ),
        ),
      ),
    );
    await t.tap(find.text('開く'));
    await t.pumpAndSettle();
    expect(find.textContaining('開始日'), findsWidgets);
    expect(find.text('Start Date'), findsNothing);
    // 曜日は日本語（日・月…）で出る。月の見出しは遅延読み込みのため、ここでは確認しない
    expect(find.text('日'), findsWidgets);
  });
}
