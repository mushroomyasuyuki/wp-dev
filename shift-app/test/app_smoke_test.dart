import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shift_app/app_state.dart';
import 'package:shift_app/main.dart';
import 'package:shift_app/models.dart';
import 'package:shift_app/server_sync.dart';
import 'package:shift_app/ui/common.dart';
import 'package:shift_app/ui/day_edit_screen.dart';
import 'package:shift_app/ui/export_image_screen.dart';
import 'package:shift_app/ui/result_screen.dart';
import 'package:shift_app/ui/settings_screen.dart';
import 'package:shift_app/ui/staff_screen.dart';
import 'package:shift_app/ui/availability_screen.dart';
import 'package:shift_app/ui/requirements_screen.dart';
import 'package:shift_app/ui/daily_requirements_screen.dart';

void main() {
  testWidgets('初期設定から主要な画面まで、エラーなく表示できる', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    final state = AppState()..keyStore = MemoryKeyStore();
    await state.load();
    await tester.pumpWidget(AppScope(state: state, child: const ShiftApp()));
    await tester.pumpAndSettle();

    // 初期設定アンケート
    expect(find.text('お店について教えてください'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'みどり食堂');
    await tester.pump();
    await tester.tap(find.text('次へ'));
    await tester.pumpAndSettle();
    expect(find.text('営業時間と休みを教えてください'), findsOneWidget);
    expect(find.text('祝日は休む'), findsOneWidget);
    await tester.tap(find.text('次へ'));
    await tester.pumpAndSettle();
    expect(find.text('勤務の時間帯と休憩'), findsOneWidget);
    await tester.tap(find.text('はじめる'));
    await tester.pumpAndSettle();

    // ホーム
    expect(find.text('みどり食堂'), findsOneWidget);
    expect(find.text('スタッフを登録する'), findsOneWidget);

    // スタッフと希望をまとめて用意する
    await state.update((d) {
      for (var i = 0; i < 8; i++) {
        d.staff.add(Staff(id: d.newId('s'), name: 'スタッフ$i'));
      }
    });
    final p = state.currentPeriod();
    await state.update((d) {
      for (final s in d.staff.take(7)) {
        p.submitted.add(s.id);
        p.availability[s.id] = {for (var day = 1; day <= p.length; day++) day: Avail.ok};
      }
    });
    await tester.pumpAndSettle();

    Future<void> open(Widget w) async {
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.push(MaterialPageRoute(builder: (_) => w));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    Future<void> back() async {
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
    }

    await open(const StaffScreen());
    await back();
    await open(const StaffEditScreen());
    await back();
    await open(const RequirementsScreen());
    await back();
    // 日ごとの必要人数：日を押して、人数を1人増やして決める → 「変えた日」として残る。
    await open(const DailyRequirementsScreen());
    await tester.tap(find.text('15'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add_circle_outline).first);
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, '団体予約');
    await tester.tap(find.text('保存する'));
    await tester.pumpAndSettle();
    expect(state.data.dayRequirements.length, 1);
    expect(state.data.dayNotes.values, ['団体予約']);
    expect(find.text('団体予約'), findsOneWidget, reason: 'カレンダーにメモが出る');
    await back();
    await open(const AvailabilityScreen());
    await back();
    await open(AvailabilityEditScreen(staff: state.data.staff.first));
    await back();

    // 自動作成 → 結果 → 日別編集 → 確定 → 画像
    await open(const ResultScreen(autoGenerate: true));
    expect(p.status, PeriodStatus.draft);
    expect(p.assignments, isNotEmpty);
    expect(find.textContaining('シフト作成'), findsOneWidget);
    await open(const DayEditScreen(day: 4));
    await back();
    await state.update((_) => p.status = PeriodStatus.published);
    await tester.pumpAndSettle();
    await open(const ExportImageScreen());
    await back();
    await back();
    await open(const SettingsScreen());
    // 「祝日は休む」と、休日出勤の扱いを切り替えても、エラーにならない。
    final listFinder = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('祝日は休む'), 200, scrollable: listFinder);
    await tester.ensureVisible(find.text('祝日は休む'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('祝日は休む'));
    await tester.pumpAndSettle();
    expect(state.data.store!.closedOnHolidays, isTrue);
    for (final (label, expected) in [
      ('法定休日として扱う（35%）', HolidayPay.legal),
      ('休日手当として割増する（率を決める）', HolidayPay.extra),
    ]) {
      await tester.scrollUntilVisible(find.text(label), 200, scrollable: listFinder);
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(state.data.store!.holidayPay, expected);
    }
    expect(find.text('25%'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await back();
  });
}
