import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';

import 'app_state.dart';
import 'export_files.dart';
import 'ui/common.dart';
import 'ui/home_screen.dart';
import 'ui/punch_screen.dart';
import 'ui/setup_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState();
  state.sync.notify = (t) => rootMessengerKey.currentState?.showSnackBar(SnackBar(content: Text(t), behavior: SnackBarBehavior.floating));
  runApp(AppScope(state: state, child: const ShiftApp()));
  state.load();
  cleanupExportFiles();
}

class ShiftApp extends StatelessWidget {
  const ShiftApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'シフト作成',
      scaffoldMessengerKey: rootMessengerKey,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      locale: const Locale('ja'),
      supportedLocales: const [Locale('ja')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const _Root(),
    );
  }
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (!state.loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    if (state.data.store == null) return const SetupScreen();
    // 打刻の画面を開いたまま閉じた場合は、開き直しても打刻の画面に戻る（確認の画面で終える）。
    if (state.data.punchMode) return const PunchScreen();
    return const HomeScreen();
  }
}
