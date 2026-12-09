import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shift_app/app_state.dart';
import 'package:shift_app/main.dart';
import 'package:shift_app/models.dart';
import 'package:shift_app/server_sync.dart';
import 'package:shift_app/templates.dart';
import 'package:shift_app/ui/attendance_screen.dart';
import 'package:shift_app/ui/common.dart';

void main() {
  testWidgets('打刻：PINなしで 出勤 → 退勤 → 店長が終える → 開き直すと打刻の画面に戻る', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    var now = DateTime(2027, 1, 4, 9, 2, 30);
    final state = AppState()
      ..keyStore = MemoryKeyStore()
      ..clock = () => now;
    await state.load();
    applyTemplate(state.data, templates.first, 'みどり食堂');
    state.data.staff.add(Staff(id: state.data.newId('s'), name: 'やす'));
    state.data.staff.add(Staff(id: state.data.newId('s'), name: 'ゆき'));
    await state.save();

    await tester.pumpWidget(AppScope(state: state, child: const ShiftApp()));
    await tester.pumpAndSettle();

    // ホーム → 打刻の画面にする（PINも引き継ぎコードも出ない）
    expect(find.text('打刻の画面にする（スタッフが使う）'), findsOneWidget);
    await tester.tap(find.text('打刻の画面にする（スタッフが使う）'));
    await tester.pumpAndSettle();
    expect(find.textContaining('PIN'), findsNothing);
    expect(find.text('引き継ぎコード'), findsNothing);
    expect(state.data.punchMode, isTrue);
    expect(find.text('自分の名前を押してください'), findsOneWidget);

    // 戻る操作では、打刻の画面を終えられない
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('自分の名前を押してください'), findsOneWidget);

    // スタッフ「やす」が、名前を押すだけで出勤する（PINは聞かれない）
    await tester.tap(find.text('やす'));
    await tester.pumpAndSettle();
    expect(find.textContaining('PIN'), findsNothing);
    expect(find.text('出勤する'), findsOneWidget);
    await tester.tap(find.text('出勤する'));
    await tester.pumpAndSettle();
    expect(find.textContaining('やすさん'), findsWidgets);
    expect(find.textContaining('出勤しました'), findsOneWidget);
    expect(state.data.records.length, 1);
    expect(state.data.records.single.outAt, isNull);

    // バナーが消えるまで待つ
    now = now.add(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    // 出勤中のスタッフには「退勤する」が出る
    await tester.tap(find.text('やす'));
    await tester.pumpAndSettle();
    expect(find.text('退勤する'), findsOneWidget);
    now = DateTime(2027, 1, 4, 15, 6, 10);
    await tester.tap(find.text('退勤する'));
    await tester.pumpAndSettle();
    final r = state.data.records.single;
    expect(r.outAt, DateTime(2027, 1, 4, 15, 6, 10));
    expect(find.textContaining('退勤しました'), findsOneWidget);

    // 打刻の画面のまま、アプリを開き直す（再起動）と、また打刻の画面になる
    await tester.pumpWidget(const SizedBox());
    final state2 = AppState()
      ..keyStore = MemoryKeyStore()
      ..clock = () => now;
    await state2.load();
    expect(state2.data.punchMode, isTrue);
    expect(state2.data.records.single.outAt, isNotNull);
    await tester.pumpWidget(AppScope(state: state2, child: const ShiftApp()));
    await tester.pumpAndSettle();
    expect(find.text('自分の名前を押してください'), findsOneWidget);

    // 確認の画面で終える（やめるを押すと、打刻の画面のまま）
    await tester.tap(find.text('店長が終える'));
    await tester.pumpAndSettle();
    expect(find.text('打刻の画面を終えますか？'), findsOneWidget);
    await tester.tap(find.text('やめる'));
    await tester.pumpAndSettle();
    expect(state2.data.punchMode, isTrue);
    await tester.tap(find.text('店長が終える'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('終える'));
    await tester.pumpAndSettle();
    expect(state2.data.punchMode, isFalse);
    expect(find.text('みどり食堂'), findsOneWidget);

    // 勤怠の画面で、今日の記録（実働）が見える
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute(builder: (_) => const AttendanceScreen()));
    await tester.pumpAndSettle();
    expect(find.text('打刻の記録'), findsOneWidget);
    // 9:02〜15:06＝拘束6時間4分。予定のない日なので、休憩は法律の目安（6時間超で45分）→ 実働 5:19
    expect(find.text('5:19'), findsWidgets);
    expect(find.textContaining('9:02'), findsWidgets);
  });
}
