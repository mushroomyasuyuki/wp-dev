import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shift_app/app_state.dart';
import 'package:shift_app/attendance.dart';
import 'package:shift_app/main.dart';
import 'package:shift_app/models.dart';
import 'package:shift_app/scheduler.dart';
import 'package:shift_app/server_sync.dart';
import 'package:shift_app/templates.dart';
import 'package:shift_app/ui/attendance_screen.dart';
import 'package:shift_app/ui/availability_screen.dart';
import 'package:shift_app/ui/common.dart';
import 'package:shift_app/ui/daily_requirements_screen.dart';
import 'package:shift_app/ui/day_edit_screen.dart';
import 'package:shift_app/ui/export_image_screen.dart';
import 'package:shift_app/ui/result_screen.dart';
import 'package:shift_app/ui/settings_screen.dart';

Future<AppState> newState(DateTime now, {int closing = 0, int? before}) async {
  SharedPreferences.setMockInitialValues({});
  final st = AppState()..keyStore = MemoryKeyStore();
  st.clock = () => now;
  await st.load();
  applyTemplate(st.data, templates.first, 'テスト食堂');
  st.data.store!.closingDay = closing;
  st.data.store!.deadlineDaysBefore = before;
  for (var i = 0; i < 10; i++) {
    st.data.staff.add(Staff(id: st.data.newId('s'), name: 'スタッフ$i', maxConsecutive: 5));
  }
  return st;
}

String ymd(DateTime d) => '${d.year}-${d.month}-${d.day}';

void main() {
  group('期間の日付', () {
    test('末日締め（今まで通り）：月の1日〜末日', () {
      expect(periodRange(0, 2027, 2), (DateTime(2027, 2, 1), DateTime(2027, 2, 28)));
      expect(periodRange(0, 2028, 2).$2, DateTime(2028, 2, 29), reason: 'うるう年');
    });

    test('20日締め：前月21日〜当月20日。終わる月の名前で呼ぶ', () {
      final r = periodRange(20, 2027, 1);
      expect(r, (DateTime(2026, 12, 21), DateTime(2027, 1, 20)));
    });

    test('28日締めの2月：1/29〜2/28', () {
      expect(periodRange(28, 2027, 2), (DateTime(2027, 1, 29), DateTime(2027, 2, 28)));
    });

    test('今日を含む期間の、終わる月', () {
      expect(periodLabelOf(20, DateTime(2026, 12, 20)), (2026, 12));
      expect(periodLabelOf(20, DateTime(2026, 12, 21)), (2027, 1));
      expect(periodLabelOf(20, DateTime(2026, 12, 31)), (2027, 1));
      expect(periodLabelOf(20, DateTime(2027, 1, 20)), (2027, 1));
      expect(periodLabelOf(0, DateTime(2026, 12, 31)), (2026, 12));
      expect(periodLabelOf(0, DateTime(2027, 1, 1)), (2027, 1));
    });

    test('Period：日数、day日目の日付、日付から何日目か、表示', () {
      final p = Period(id: 'p', year: 2027, month: 1, closingDay: 20);
      expect(p.length, 31);
      expect(ymd(p.date(1)), '2026-12-21');
      expect(ymd(p.date(11)), '2026-12-31');
      expect(ymd(p.date(12)), '2027-1-1');
      expect(ymd(p.date(31)), '2027-1-20');
      expect(p.indexOf(DateTime(2027, 1, 1)), 12);
      expect(p.indexOf(DateTime(2026, 12, 21)), 1);
      expect(p.indexOf(DateTime(2026, 12, 20)), isNull);
      expect(p.indexOf(DateTime(2027, 1, 21)), isNull);
      expect(p.dayText(1), '12/21');
      expect(p.dayText(2), '22');
      expect(p.dayText(12), '1/1');
      expect(p.dayText(13), '2');
      expect(p.shortLabel, '1月分（12/21〜1/20）');
      expect(p.supportsServer, isFalse);
      final m = Period(id: 'q', year: 2027, month: 1);
      expect(m.length, 31);
      expect(m.dayText(5), '5');
      expect(m.shortLabel, '1月');
      expect(m.supportsServer, isTrue);
    });

    test('保存して読み込んでも残る。古いデータ（項目なし）は、末日締めになる', () {
      final st = Store(name: 'a', industry: 'b', closedWeekdays: {3}, openMin: 540, closeMin: 1320, closingDay: 15, deadlineDaysBefore: 3);
      final back = Store.fromJson(jsonDecode(jsonEncode(st.toJson())) as Map<String, dynamic>);
      expect(back.closingDay, 15);
      expect(back.deadlineDaysBefore, 3);
      final old = st.toJson()..remove('closingDay')..remove('deadlineDaysBefore');
      final o = Store.fromJson(old);
      expect(o.closingDay, 0);
      expect(o.deadlineDaysBefore, isNull);
      final p = Period(id: 'p', year: 2027, month: 1, closingDay: 20)..deadlineAuto = true;
      final pb = Period.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>);
      expect((pb.closingDay, pb.deadlineAuto), (20, true));
      final oldP = p.toJson()..remove('closingDay')..remove('deadlineAuto');
      expect(Period.fromJson(oldP).closingDay, 0);
    });
  });

  group('次の期間と、提出期限の自動入力', () {
    test('末日締め：今まで通り、来月', () async {
      final st = await newState(DateTime(2026, 12, 7));
      final p = st.currentPeriod();
      expect((p.year, p.month, p.closingDay), (2027, 1, 0));
      expect(p.deadline, isNull, reason: '設定がなければ、自動では入れない');
    });

    test('20日締め：12/7 なら 12/21〜1/20（1月分）、12/25 なら 1/21〜2/20（2月分）', () async {
      var st = await newState(DateTime(2026, 12, 7), closing: 20);
      var p = st.currentPeriod();
      expect((p.year, p.month, p.closingDay), (2027, 1, 20));
      expect(ymd(p.start), '2026-12-21');
      st = await newState(DateTime(2026, 12, 25), closing: 20);
      p = st.currentPeriod();
      expect((p.year, p.month), (2027, 2));
      expect(ymd(p.start), '2027-1-21');
    });

    test('提出期限：20日締めの5日前 → 12/15。もう過ぎていれば入れない', () async {
      var st = await newState(DateTime(2026, 12, 7), closing: 20, before: 5);
      var p = st.currentPeriod();
      expect(ymd(p.deadline!), '2026-12-15');
      expect(p.deadlineAuto, isTrue);
      st = await newState(DateTime(2026, 12, 18), closing: 20, before: 5);
      expect(st.currentPeriod().deadline, isNull);
      st = await newState(DateTime(2026, 12, 15), closing: 20, before: 5);
      expect(ymd(st.currentPeriod().deadline!), '2026-12-15', reason: '当日は、まだ出せる');
    });

    test('提出期限：末日締めの5日前 → 12/26、当日は 0日前', () async {
      var st = await newState(DateTime(2026, 12, 7), before: 5);
      expect(ymd(st.currentPeriod().deadline!), '2026-12-26');
      st = await newState(DateTime(2026, 12, 7), before: 0);
      expect(ymd(st.currentPeriod().deadline!), '2026-12-31');
    });

    test('設定を変えると、何も入っていない期間は作り直され、希望が入った期間は残る', () async {
      final st = await newState(DateTime(2026, 12, 7));
      final first = st.currentPeriod();
      expect(first.closingDay, 0);
      st.data.store!.closingDay = 20;
      await st.applyPeriodSettings();
      expect(st.data.periods, isEmpty);
      final again = st.currentPeriod();
      expect(again.closingDay, 20);
      // 希望が入ったら、設定を変えても、その期間は変わらない
      again.availability['s1'] = {1: Avail.ok};
      st.data.store!.closingDay = 10;
      await st.applyPeriodSettings();
      expect(st.data.periods.single, same(again));
      expect(again.closingDay, 20);
    });
  });

  group('月をまたぐ期間で動く', () {
    (AppData, Period) cross() {
      final d = AppData();
      applyTemplate(d, templates.first, 'テスト食堂');
      d.store!.closingDay = 20;
      for (var i = 0; i < 10; i++) {
        d.staff.add(Staff(id: d.newId('s'), name: 'スタッフ$i', maxConsecutive: 5));
      }
      final p = Period(id: d.newId('p'), year: 2027, month: 1, closingDay: 20);
      for (final s in d.staff) {
        p.submitted.add(s.id);
        p.availability[s.id] = {for (var day = 1; day <= p.length; day++) day: Avail.ok};
      }
      d.periods.add(p);
      return (d, p);
    }

    test('自動作成：定休日（水曜）は、月をまたいでも、日付で判定される', () {
      final (d, p) = cross();
      final r = generateSchedule(d, p);
      expect(r.assignments, isNotEmpty);
      for (final a in r.assignments) {
        expect(p.date(a.day).weekday, isNot(DateTime.wednesday), reason: '${ymd(p.date(a.day))} は定休日');
        expect(a.day, inInclusiveRange(1, p.length));
      }
      // 12/21（月）・1/1（金）に、人が入っている
      expect(r.assignments.any((a) => ymd(p.date(a.day)) == '2026-12-21'), isTrue);
      expect(r.assignments.any((a) => ymd(p.date(a.day)) == '2027-1-1'), isTrue);
    });

    test('日ごとの必要人数は、日付で効く（12/31 だけ 0 人）', () {
      final (d, p) = cross();
      d.dayRequirements[AppData.dayKey(DateTime(2026, 12, 31))] = {for (final t in d.shiftTypes) t.id: 0};
      final r = generateSchedule(d, p);
      expect(r.assignments.where((a) => ymd(p.date(a.day)) == '2026-12-31'), isEmpty);
      expect(r.assignments.where((a) => ymd(p.date(a.day)) == '2027-1-4'), isNotEmpty);
    });

    test('勤怠：締め日の期間（12/21〜1/20）の打刻だけを集める', () {
      final (d, p) = cross();
      final s = d.staff.first.id;
      for (final t in [DateTime(2026, 12, 20), DateTime(2026, 12, 21), DateTime(2027, 1, 20), DateTime(2027, 1, 21)]) {
        d.records.add(TimeRecord(id: 'r${t.day}${t.month}', staffId: s, inAt: DateTime(t.year, t.month, t.day, 9), outAt: DateTime(t.year, t.month, t.day, 15)));
      }
      final list = monthAttendance(d, 2027, 1, DateTime(2027, 2, 1));
      expect(list.map((e) => ymd(e.record.inAt)).toList(), ['2026-12-21', '2027-1-20']);
      // 末日締めなら、暦の月
      d.store!.closingDay = 0;
      final m = monthAttendance(d, 2027, 1, DateTime(2027, 2, 1));
      expect(m.map((e) => ymd(e.record.inAt)).toList(), ['2027-1-20', '2027-1-21']);
    });

    test('勤怠：その日の予定は、期間の何日目かで探す', () {
      final (d, p) = cross();
      final s = d.staff.first.id;
      final t = d.shiftTypes.first;
      p.status = PeriodStatus.draft;
      p.assignments = [Assignment(day: 12, shiftTypeId: t.id, staffId: s)]; // 1/1
      expect(scheduledFor(d, s, DateTime(2027, 1, 1))?.day, 12);
      expect(scheduledFor(d, s, DateTime(2026, 12, 12)), isNull, reason: '12/12 は、期間の外（日の数字が同じでも別）');
    });
  });

  testWidgets('月をまたぐ期間でも、主要な画面がエラーなく表示できる', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final st = await newState(DateTime(2026, 12, 7), closing: 20, before: 5);
    st.data.punchMode = false;
    await tester.pumpWidget(AppScope(state: st, child: const ShiftApp()));
    await tester.pumpAndSettle();
    final p = st.currentPeriod();
    expect(p.closingDay, 20);
    await st.update((d) {
      for (final s in d.staff) {
        p.submitted.add(s.id);
        p.availability[s.id] = {for (var day = 1; day <= p.length; day++) day: Avail.ok};
      }
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('1月分'), findsWidgets);

    Future<void> open(Widget w) async {
      tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => w));
      await tester.pumpAndSettle();
      final ex = tester.takeException();
      expect(ex, isNull);
    }

    Future<void> back() async {
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
    }

    await open(const AvailabilityScreen());
    await back();
    await open(const ResultScreen(autoGenerate: true));
    expect(p.assignments, isNotEmpty);
    await open(const DayEditScreen(day: 12));
    await back();
    await st.update((_) => p.status = PeriodStatus.published);
    await tester.pumpAndSettle();
    await open(const ExportImageScreen());
    await back();
    await back();
    await open(const DailyRequirementsScreen());
    expect(find.text('2026年12月'), findsOneWidget, reason: '期間の最初の月から始まる');
    await back();
    await open(const AttendanceScreen());
    expect(find.text('11/21〜12/20'), findsOneWidget);
    await back();
    await open(const SettingsScreen());
    expect(find.text('締め日とシフトの期間'), findsOneWidget);
  });

  testWidgets('スタッフにリンクを送る：同意の確認が出て、「やめる」なら、何も送らず、つながらない', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final st = await newState(DateTime(2026, 12, 7), closing: 0, before: null);
    st.data.punchMode = false;
    await tester.pumpWidget(AppScope(state: st, child: const ShiftApp()));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => const AvailabilityScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('スタッフにリンクを送る').last);
    await tester.pumpAndSettle();
    expect(find.text('サーバーに保存します。いいですか？'), findsOneWidget);
    expect(find.textContaining('90日'), findsOneWidget);
    expect(find.textContaining('時給、PIN、連絡先は、送りません'), findsOneWidget);
    await tester.tap(find.text('やめる'));
    await tester.pumpAndSettle();
    expect(st.sync.connected, isFalse);
    expect(st.serverKey, isNull);
  });

  testWidgets('つながっているとき：スタッフごとの「リンクを送る」ボタンが、名前の横に、はっきり出る（幅の狭いスマホでも）', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625; // 幅 約411dp
    addTearDown(tester.view.reset);
    final st = await newState(DateTime(2026, 12, 7), closing: 20, before: 5);
    st.data.punchMode = false;
    st.data.serverUrl = 'https://shift.example.jp';
    st.serverKey = 'k' * 43;
    for (final s in st.data.staff) {
      st.data.staffTokens[s.id] = 't' * 43;
    }
    final p = st.currentPeriod();
    p.status = PeriodStatus.published; // 画面を開いても、通信しない
    await tester.pumpWidget(AppScope(state: st, child: const ShiftApp()));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => const AvailabilityScreen()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('リンクを送る'), findsNWidgets(st.data.activeStaff.length));
    final name = find.text(st.data.activeStaff.first.name).first;
    expect(tester.getSize(name).width, greaterThan(30), reason: '名前が縦に潰れない');
    final btn = find.text('リンクを送る').first;
    expect(tester.getRect(btn).right, lessThanOrEqualTo(411));
  });

  test('臨時の休み・営業：定休日や祝日とは別に、日付ごとに決められる。保存しても残る', () async {
    final st = await newState(DateTime(2026, 12, 7));
    final store = st.data.store!;
    final wed = DateTime(2027, 1, 6); // 水曜（定休）
    final thu = DateTime(2027, 1, 7); // 木曜（営業）
    expect(isClosedDate(st.data, wed), isTrue);
    expect(isClosedDate(st.data, thu), isFalse);
    setClosedOn(store, thu, true); // 臨時休業
    setClosedOn(store, wed, false); // 臨時営業
    expect(isClosedDate(st.data, thu), isTrue);
    expect(isClosedDate(st.data, wed), isFalse);
    expect(store.closedDates, {'2027-01-07'});
    expect(store.openDates, {'2027-01-06'});
    final back = AppData.fromJson(jsonDecode(jsonEncode(st.data.toJson())) as Map<String, dynamic>);
    expect(isClosedDate(back, thu), isTrue);
    expect(isClosedDate(back, wed), isFalse);
    // ふだんと同じに戻すと、例外の記録は消える
    setClosedOn(store, thu, false);
    setClosedOn(store, wed, true);
    expect(store.closedDates, isEmpty);
    expect(store.openDates, isEmpty);
  });

  testWidgets('設定のカレンダー：日付をタップすると、その日だけ休み／営業が切り替わる', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final st = await newState(DateTime(2026, 12, 7));
    st.data.punchMode = false;
    await tester.pumpWidget(AppScope(state: st, child: const ShiftApp()));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
    await tester.pumpAndSettle();
    final cal = find.text('2026年12月');
    await tester.scrollUntilVisible(cal, 300, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    // 12/9（水・定休）を営業に、12/10（木）を休みに。
    await tester.tap(find.bySemanticsLabel(RegExp('^12月10日 営業')));
    await tester.pumpAndSettle();
    expect(st.data.store!.closedDates, {'2026-12-10'});
    await tester.tap(find.bySemanticsLabel(RegExp('^12月9日 休み')));
    await tester.pumpAndSettle();
    expect(st.data.store!.openDates, {'2026-12-09'});
    await tester.tap(find.byTooltip('次の月'));
    await tester.pumpAndSettle();
    expect(find.text('2027年1月'), findsOneWidget);
  });

  testWidgets('ホーム：確定済みのとき、上のボタンは「シフト作成（確定済み）」。一覧の「シフト作成」の行はない', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final st = await newState(DateTime(2026, 12, 7));
    st.data.punchMode = false;
    await tester.pumpWidget(AppScope(state: st, child: const ShiftApp()));
    await tester.pumpAndSettle();
    expect(find.text('シフト作成（確定済み）'), findsNothing);
    await st.update((_) => st.currentPeriod().status = PeriodStatus.published);
    await tester.pumpAndSettle();
    expect(find.text('シフト作成（確定済み）'), findsOneWidget);
    expect(find.text('出力・共有する'), findsNothing);
    expect(find.text('シフト作成'), findsNothing, reason: '一覧の行は、なくなった');
    await tester.tap(find.text('シフト作成（確定済み）'));
    await tester.pumpAndSettle();
    expect(find.textContaining('シフト作成'), findsWidgets);
    expect(find.textContaining('確定済みです'), findsOneWidget);
  });

  testWidgets('月の切り替え：3か月先まで進める。過去のシフトは見るだけで、直せない', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final st = await newState(DateTime(2026, 12, 7));
    st.data.punchMode = false;
    // 過去（10月）に、確定したシフトがある
    final old = Period(id: 'pold', year: 2026, month: 10)..status = PeriodStatus.published;
    st.data.periods.add(old);
    await tester.pumpWidget(AppScope(state: st, child: const ShiftApp()));
    await tester.pumpAndSettle();
    expect(find.text('2027年1月分のシフト'), findsOneWidget);
    // 先へ：2月、3月まで（今日12月の期間から数えて3か月先）
    for (final m in ['2027年2月', '2027年3月']) {
      await tester.tap(find.byTooltip('次の月'));
      await tester.pumpAndSettle();
      expect(find.text('$m分のシフト'), findsOneWidget);
    }
    expect(st.canMoveView(1), isFalse, reason: '3か月先まで');
    // 戻って、過去へ（11月は何もないので飛ばして、10月）
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byTooltip('前の月'));
      await tester.pumpAndSettle();
    }
    expect(find.text('2026年12月分のシフト'), findsOneWidget);
    await tester.tap(find.byTooltip('前の月'));
    await tester.pumpAndSettle();
    expect(find.text('2026年10月分のシフト'), findsOneWidget);
    expect(find.text('過去のシフトです（見るだけ）'), findsOneWidget);
    expect(st.canMoveView(-1), isFalse);
    await tester.tap(find.text('シフトを見る'));
    await tester.pumpAndSettle();
    expect(find.textContaining('過去のシフトです。見るだけで'), findsOneWidget);
    expect(find.text('確定を取り消す'), findsNothing);
    expect(find.text('作り直す'), findsNothing);
    expect(find.text('自動作成'), findsNothing);
    // 自動作成も、過去の月には効かない
    expect(old.status, PeriodStatus.published);
  });

  testWidgets('設定の「過去のシフト」から、過去の月をホームに出せる', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final st = await newState(DateTime(2026, 12, 7));
    st.data.punchMode = false;
    st.data.periods.add(Period(id: 'pold', year: 2026, month: 10)..status = PeriodStatus.published);
    await tester.pumpWidget(AppScope(state: st, child: const ShiftApp()));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('過去のシフト'));
    await tester.pumpAndSettle();
    expect(find.text('2026年10月分のシフト'), findsOneWidget);
    await tester.tap(find.text('2026年10月分のシフト'));
    await tester.pumpAndSettle();
    expect(find.text('過去のシフトです（見るだけ）'), findsOneWidget);
  });

  testWidgets('店長が、スタッフの代わりに、出られる時間を入れられる（希望の入力画面）。日ごとの調整から、時間を直せる', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final st = await newState(DateTime(2026, 12, 7));
    st.data.punchMode = false;
    final staff = st.data.staff.first;
    await tester.pumpWidget(AppScope(state: st, child: const ShiftApp()));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => AvailabilityEditScreen(staff: staff)));
    await tester.pumpAndSettle();
    expect(find.text('出られる時間（任意）'), findsNothing, reason: '○や△がまだない');
    await tester.tap(find.text('全部 ○'));
    await tester.pumpAndSettle();
    expect(find.text('出られる時間（任意）'), findsOneWidget);
    // 最初の行（終日）を、午前だけにする
    await tester.tap(find.text('終日').first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('午前だけ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('決める'));
    await tester.pumpAndSettle();
    expect(find.textContaining('〜12:00'), findsWidgets);
    final scroll = find.text('この内容で保存する');
    await tester.scrollUntilVisible(scroll, 400, scrollable: find.descendant(of: find.byType(AvailabilityEditScreen), matching: find.byType(Scrollable)).first);
    await tester.tap(scroll);
    await tester.pumpAndSettle();
    final p = st.currentPeriod();
    final times = p.availTimes[staff.id]!;
    expect(times.length, 1);
    expect(times.values.first.$2, 720, reason: '午前だけ → 12:00 まで');
    // 日ごとの調整：遅番に、午前だけの人を入れようとすると、注意が出る
    final day = times.keys.first;
    final late = st.data.shiftTypes[1];
    expect(candidatesFor(st.data, p, day, late.id).firstWhere((c) => c.staff.id == staff.id).block, '時間が合わない');
  });

  testWidgets('設定のサーバー連携：つながっているときは小さくまとまり、「詳しく」を開くと、接続をやめられる', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final st = await newState(DateTime(2026, 12, 7));
    st.data.punchMode = false;
    st.sync.autoPushEnabled = false;
    await st.setServerKey('a' * 43);
    await st.update((d) => d.serverUrl = 'https://shift.example.jp');
    await tester.pumpWidget(AppScope(state: st, child: const ShiftApp()));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
    await tester.pumpAndSettle();
    final list = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.textContaining('つながっています'), 400, scrollable: list);
    expect(find.text('スタッフのページ（サーバー）'), findsOneWidget);
    expect(find.text('スタッフが全員のシフトを見られる'), findsOneWidget);
    expect(find.text('接続をやめる'), findsNothing, reason: '「詳しく」を開くまで、隠れている');
    await tester.drag(list, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.textContaining('詳しく'), findsOneWidget);
    await tester.tap(find.textContaining('詳しく'));
    await tester.pumpAndSettle();
    await tester.drag(list, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('接続をやめる'), findsOneWidget);
    expect(find.text('接続を確かめる'), findsOneWidget);
    expect(find.textContaining('時給、PIN、連絡先は送りません'), findsOneWidget);
  });

  testWidgets('お店の情報：名前・業種・営業時間をあとから直せる（深夜の閉店は「翌」）', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final st = await newState(DateTime(2026, 12, 7));
    st.data.punchMode = false;
    await tester.pumpWidget(AppScope(state: st, child: const ShiftApp()));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('変える'));
    await tester.pumpAndSettle();
    expect(find.text('お店の情報'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'お店の名前'), 'みどり亭');
    await tester.enterText(find.widgetWithText(TextField, '業種（表示だけに使います）'), '居酒屋');
    await tester.pump();
    await tester.tap(find.text('保存する'));
    await tester.pumpAndSettle();
    expect(st.data.store!.name, 'みどり亭');
    expect(st.data.store!.industry, '居酒屋');
    expect(find.textContaining('みどり亭'), findsWidgets);
  });

  testWidgets('日付・時刻の選択画面が、日本語で出る。勤怠の右上に「CSV出力」がある', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final st = await newState(DateTime(2026, 12, 7));
    st.data.punchMode = false;
    await tester.pumpWidget(AppScope(state: st, child: const ShiftApp()));
    await tester.pumpAndSettle();
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute(builder: (_) => const AttendanceScreen()));
    await tester.pumpAndSettle();
    expect(find.text('CSV出力'), findsOneWidget);
    nav.push(MaterialPageRoute(
      builder: (c) => Scaffold(
        body: Center(
          child: Column(children: [
            ElevatedButton(onPressed: () => showDatePicker(context: c, initialDate: DateTime(2026, 12, 8), firstDate: DateTime(2026), lastDate: DateTime(2028)), child: const Text('日付')),
            ElevatedButton(onPressed: () => showTimePicker(context: c, initialTime: const TimeOfDay(hour: 9, minute: 0)), child: const Text('時刻')),
          ]),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('日付'));
    await tester.pumpAndSettle();
    expect(find.text('キャンセル'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
    await tester.tap(find.text('キャンセル'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('時刻'));
    await tester.pumpAndSettle();
    expect(find.text('キャンセル'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
  });
}
