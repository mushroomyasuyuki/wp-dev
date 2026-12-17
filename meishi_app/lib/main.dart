import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'lang.dart';
import 'plan.dart';
import 'screens/list_screen.dart';
import 'storage.dart';

late CardRepo repo;
final plan = PlanService();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 画面は縦向きに固定する（横にすると一覧が操作しづらいため）
  await SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.portraitUp,
  ]);
  // 文字の読み(ふりがな)の辞書(Kuromoji / IPA辞書)の著作権表示を、アプリのライセンス画面に載せる
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      ['Kuromoji / mecab-ipadic（ふりがなの辞書）'],
      await rootBundle.loadString('assets/licenses/kuromoji-ipadic-NOTICE.txt'),
    );
    yield LicenseEntryWithLineBreaks(
      ['Kuromoji（Apache License 2.0）'],
      await rootBundle.loadString(
        'assets/licenses/kuromoji-LICENSE-Apache-2.0.txt',
      ),
    );
  });
  await appLang.load();
  repo = await CardRepo.open();
  runApp(const MeishiApp());
  // 起動後に、未移動の画像の移動と契約状態の確認を行う
  ExternalStore.flushPending(repo);
  plan.init();
}

class MeishiApp extends StatelessWidget {
  const MeishiApp({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: appLang,
    builder: (context, _) => MaterialApp(
      // 言語を切り替えたら、画面を作り直す（一覧画面に戻る）
      key: ValueKey(appLang.isJa),
      title: appName,
      debugShowCheckedModeBanner: false,
      // 日付選択などの標準の部品も、表示中の言語にそろえる
      locale: appLang.isJa
          ? const Locale('ja', 'JP')
          : const Locale('en', 'US'),
      supportedLocales: const [Locale('ja', 'JP'), Locale('en', 'US')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF1565C0),
        useMaterial3: true,
      ),
      home: const ListScreen(),
    ),
  );
}
