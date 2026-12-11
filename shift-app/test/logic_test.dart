import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shift_app/export.dart';
import 'package:shift_app/holidays.dart';
import 'package:shift_app/models.dart';
import 'package:shift_app/rules.dart';
import 'package:shift_app/scheduler.dart';
import 'package:shift_app/templates.dart';

/// 2027年1月（1日は金曜）、水曜定休の飲食店。早番・遅番は平日2人ずつ、土日3人ずつ。
(AppData, Period) sample({int staffCount = 8}) {
  final d = AppData();
  applyTemplate(d, templates.first, 'テスト食堂');
  for (var i = 0; i < staffCount; i++) {
    d.staff.add(Staff(id: d.newId('s'), name: 'スタッフ$i', maxConsecutive: 5));
  }
  final p = Period(id: d.newId('p'), year: 2027, month: 1);
  for (final s in d.staff) {
    p.submitted.add(s.id);
    p.availability[s.id] = {for (var day = 1; day <= 31; day++) day: Avail.ok};
  }
  d.periods.add(p);
  return (d, p);
}

void checkHardConstraints(AppData d, Period p, List<Assignment> list) {
  final perDay = <String, int>{};
  for (final a in list) {
    // 休業日に入っていない
    expect(isClosed(d, p, a.day), isFalse, reason: '休業日 ${a.day}');
    // 1人1日1区分
    final k = '${a.staffId}_${a.day}';
    perDay[k] = (perDay[k] ?? 0) + 1;
    expect(perDay[k], 1, reason: '同じ日に2回 $k');
    // ×の日に入っていない
    expect(p.availability[a.staffId]?[a.day], isNot(Avail.ng), reason: '×の日 $k');
    // 入れる区分
    expect(d.staffById(a.staffId)!.canWorkType(a.shiftTypeId), isTrue);
  }
  // 必要人数を超えない
  for (var day = 1; day <= p.length; day++) {
    for (final t in d.shiftTypes) {
      final n = list.where((a) => a.day == day && a.shiftTypeId == t.id).length;
      expect(n, lessThanOrEqualTo(d.need(p.date(day).weekday, t.id)));
    }
  }
  // 連勤・週の上限
  for (final s in d.staff) {
    final days = list.where((a) => a.staffId == s.id).map((a) => a.day).toSet();
    var run = 0;
    for (var day = 1; day <= p.length; day++) {
      run = days.contains(day) ? run + 1 : 0;
      expect(run, lessThanOrEqualTo(s.maxConsecutive), reason: '${s.name} 連勤');
    }
    if (s.maxPerWeek != null) {
      for (var day = 1; day <= p.length; day++) {
        if (p.date(day).weekday != DateTime.monday && day != 1) continue;
        final monday = day - (p.date(day).weekday - 1);
        final n = days.where((x) => x >= monday && x < monday + 7).length;
        expect(n, lessThanOrEqualTo(s.maxPerWeek!), reason: '${s.name} 週');
      }
    }
  }
}

void main() {
  group('自動作成', () {
    test('十分な人数なら不足なく、制約をすべて守る', () {
      final (d, p) = sample(staffCount: 10);
      final r = generateSchedule(d, p);
      checkHardConstraints(d, p, r.assignments);
      expect(r.shortageSlots, 0);
      expect(r.okRate, 100);
    });

    test('×の日、固定休、区分の制限、週の上限を守る', () {
      final (d, p) = sample(staffCount: 9);
      final early = d.shiftTypes.first.id;
      d.staff[0].allowedShiftTypeIds = {early};
      d.staff[1].fixedOffWeekdays = {6, 7};
      d.staff[2].maxPerWeek = 2;
      d.staff[3].maxConsecutive = 2;
      for (var day = 1; day <= 31; day += 2) {
        p.availability[d.staff[4].id]![day] = Avail.ng;
      }
      final r = generateSchedule(d, p);
      checkHardConstraints(d, p, r.assignments);
      for (final a in r.assignments.where((a) => a.staffId == d.staff[1].id)) {
        expect(p.date(a.day).weekday, lessThan(6));
      }
    });

    test('人が足りないときは不足と理由を返す', () {
      final (d, p) = sample(staffCount: 3);
      final r = generateSchedule(d, p);
      checkHardConstraints(d, p, r.assignments);
      expect(r.shortageSlots, greaterThan(0));
      expect(r.shortages.first.reason, isNotEmpty);
    });

    test('全員が×の日は、その日が不足になり理由に×が入る', () {
      final (d, p) = sample(staffCount: 10);
      for (final s in d.staff) {
        p.availability[s.id]![4] = Avail.ng;
      }
      final r = generateSchedule(d, p);
      final s4 = r.shortages.where((s) => s.day == 4).toList();
      expect(s4, isNotEmpty);
      expect(s4.first.reason, contains('×'));
      expect(r.assignments.where((a) => a.day == 4), isEmpty);
    });

    test('未提出の人は「入れない」設定なら自動では入らない', () {
      final (d, p) = sample(staffCount: 10);
      final lazy = d.staff.last.id;
      p.submitted.remove(lazy);
      p.policy = UnsubmittedPolicy.exclude;
      final r = generateSchedule(d, p);
      expect(r.assignments.where((a) => a.staffId == lazy), isEmpty);
      p.policy = UnsubmittedPolicy.ok;
      final r2 = generateSchedule(d, p);
      expect(r2.assignments.where((a) => a.staffId == lazy), isNotEmpty);
    });

    test('ロックした割当は作り直しても残る', () {
      final (d, p) = sample(staffCount: 10);
      final locked = Assignment(day: 5, shiftTypeId: d.shiftTypes.last.id, staffId: d.staff.first.id, locked: true);
      p.assignments = [locked];
      final r = generateSchedule(d, p, seed: 7);
      expect(r.assignments.any((a) => a.day == 5 && a.staffId == locked.staffId && a.shiftTypeId == locked.shiftTypeId && a.locked), isTrue);
      checkHardConstraints(d, p, r.assignments);
    });

    test('同じ seed なら同じ結果になる', () {
      final (d, p) = sample(staffCount: 7);
      final a = generateSchedule(d, p, seed: 3).assignments.map((e) => '${e.day}${e.shiftTypeId}${e.staffId}').join();
      final b = generateSchedule(d, p, seed: 3).assignments.map((e) => '${e.day}${e.shiftTypeId}${e.staffId}').join();
      expect(a, b);
    });

    test('候補の並びは ○ → △ → 未提出 → ×', () {
      final (d, p) = sample(staffCount: 4);
      p.availability[d.staff[0].id]![4] = Avail.ng;
      p.availability[d.staff[1].id]![4] = Avail.maybe;
      p.submitted.remove(d.staff[2].id);
      final c = candidatesFor(d, p, 4, d.shiftTypes.first.id);
      expect(c.map((e) => e.avail).toList(), [Avail.ok, Avail.maybe, null, Avail.ng]);
      expect(c.last.block, '×');
    });
  });

  group('休憩の目安', () {
    ShiftType t(int span, int brk) => ShiftType(id: 'x', name: 'x', startMin: 9 * 60, endMin: 9 * 60 + span, breakMin: brk);
    test('6時間ちょうどなら休憩不要', () => expect(breakWarning(t(360, 0)), isNull));
    test('7時間で休憩なしは45分が必要', () {
      expect(breakWarning(t(420, 0)), isNotNull);
      expect(suggestedBreakMin(t(420, 0)), 45);
    });
    test('8時間45分なら45分で足りる（実働8時間）', () => expect(suggestedBreakMin(t(525, 0)), 45));
    test('9時間30分なら60分が必要', () => expect(suggestedBreakMin(t(570, 0)), 60));
    test('日をまたぐ勤務の拘束時間', () {
      final n = ShiftType(id: 'n', name: '夜', startMin: 22 * 60, endMin: 5 * 60, breakMin: 60);
      expect(n.spanMin, 7 * 60);
    });
    test('時刻の読み取り', () {
      expect(parseHhmm('9:00'), 540);
      expect(parseHhmm('21：30'), 1290);
      expect(parseHhmm('24:00'), isNull);
      expect(parseHhmm('abc'), isNull);
    });
  });

  group('CSV出力', () {
    test('計算式として動く値を無害化する', () {
      expect(csvCell('=HYPERLINK("http://x")'), '"\'=HYPERLINK(""http://x"")"');
      expect(csvCell('+1'), '"\'+1"');
      expect(csvCell('-1'), '"\'-1"');
      expect(csvCell('@SUM'), '"\'@SUM"');
      expect(csvCell('山田'), '"山田"');
      expect(csvCell('a\nb'), '"a b"');
    });
    test('BOM付きで、見出しと行がそろう', () {
      final (d, p) = sample(staffCount: 10);
      d.staff.first.name = '=危険な名前';
      p.assignments = generateSchedule(d, p).assignments;
      final csv = buildCsv(d, p);
      expect(csv.startsWith('﻿"スタッフ"'), isTrue);
      expect(csv, contains('"\'=危険な名前"'));
      expect(csv.split('\r\n').where((l) => l.isNotEmpty).length, p.assignments.length + 1);
    });
  });

  group('保存データ', () {
    test('JSONに変換して元に戻せる', () {
      final (d, p) = sample(staffCount: 5);
      p.assignments = generateSchedule(d, p).assignments;
      final back = AppData.fromJson(jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>);
      expect(back.staff.length, 5);
      expect(back.periods.single.assignments.length, p.assignments.length);
      expect(back.store!.closedWeekdays, {3});
    });
    test('新しい版のデータは読み込まない', () {
      expect(() => AppData.fromJson({'schema': 99}), throwsFormatException);
    });
    test('入力文字の整形（制御文字を除き、長さを制限）', () {
      expect(cleanText('  山田\u0000太郎  '), '山田太郎');
      expect(cleanText('あ' * 50, max: 20).length, 20);
    });
  });

  group('祝日', () {
    String? h(int y, int m, int d) => holidayName(DateTime(y, m, d));
    test('2027年1月：元日と成人の日（第2月曜）', () {
      expect(h(2027, 1, 1), '元日');
      expect(h(2027, 1, 11), '成人の日');
      expect(h(2027, 1, 4), isNull);
    });
    test('春分の日が日曜なら、翌日が振替休日（2027年）', () {
      expect(h(2027, 3, 21), '春分の日');
      expect(h(2027, 3, 22), '振替休日');
    });
    test('憲法記念日が日曜なら、5/6が振替休日（2026年）', () {
      expect(h(2026, 5, 3), '憲法記念日');
      expect(h(2026, 5, 6), '振替休日');
    });
    test('敬老の日と秋分の日にはさまれた日は国民の休日（2026年9月）', () {
      expect(h(2026, 9, 21), '敬老の日');
      expect(h(2026, 9, 22), '国民の休日');
      expect(h(2026, 9, 23), '秋分の日');
    });
    test('勤労感謝の日が日曜なら翌日が振替休日（2025年）', () {
      expect(h(2025, 11, 23), '勤労感謝の日');
      expect(h(2025, 11, 24), '振替休日');
    });
    test('ハッピーマンデーと固定の祝日（2027年）', () {
      expect(h(2027, 7, 19), '海の日');
      expect(h(2027, 8, 11), '山の日');
      expect(h(2027, 9, 20), '敬老の日');
      expect(h(2027, 10, 11), 'スポーツの日');
      expect(h(2027, 2, 23), '天皇誕生日');
      expect(h(2027, 11, 3), '文化の日');
    });
    test('2021年の五輪特例', () {
      expect(h(2021, 7, 22), '海の日');
      expect(h(2021, 7, 23), 'スポーツの日');
      expect(h(2021, 8, 8), '山の日');
      expect(h(2021, 8, 9), '振替休日');
      expect(h(2021, 10, 11), isNull);
    });
    test('祝日の数は年16日前後（2027年）', () {
      var n = 0;
      for (var d = DateTime(2027, 1, 1); d.year == 2027; d = DateTime(2027, d.month, d.day + 1)) {
        if (isHoliday(d)) n++;
      }
      expect(n, inInclusiveRange(16, 18));
    });
  });

  group('祝日休み', () {
    test('祝日は休むを入れると、祝日が休業日になり、枠も割当もできない', () {
      final (d, p) = sample(staffCount: 10);
      // 2027年1月：1/1（元日）と1/11（成人の日）は金曜・月曜。
      expect(isClosed(d, p, 1), isFalse);
      expect(isClosed(d, p, 11), isFalse);
      d.store!.closedOnHolidays = true;
      expect(isClosed(d, p, 1), isTrue);
      expect(isClosed(d, p, 11), isTrue);
      expect(isClosed(d, p, 4), isFalse); // 平日
      final r = generateSchedule(d, p);
      expect(r.assignments.where((a) => a.day == 1 || a.day == 11), isEmpty);
      expect(r.shortages.where((s) => s.day == 1 || s.day == 11), isEmpty);
      checkHardConstraints(d, p, r.assignments);
    });

    test('日曜を定休日にすると、日曜に割当ができない', () {
      final (d, p) = sample(staffCount: 10);
      d.store!.closedWeekdays = {7};
      final r = generateSchedule(d, p);
      expect(r.assignments.where((a) => p.date(a.day).weekday == 7), isEmpty);
    });

    test('設定を変えると、確定前の月の割当だけ取り除かれる', () {
      final (d, p) = sample(staffCount: 10);
      p.assignments = generateSchedule(d, p).assignments;
      expect(p.assignments.any((a) => a.day == 11), isTrue);
      d.store!.closedOnHolidays = true;
      pruneClosedDayAssignments(d);
      expect(p.assignments.any((a) => a.day == 11), isFalse);

      // 確定済みの月は変えない。
      final (d2, p2) = sample(staffCount: 10);
      p2.assignments = generateSchedule(d2, p2).assignments;
      p2.status = PeriodStatus.published;
      final before = p2.assignments.length;
      d2.store!.closedOnHolidays = true;
      pruneClosedDayAssignments(d2);
      expect(p2.assignments.length, before);
    });
  });

  group('給与：日曜・祝日の休日出勤の扱い', () {
    Store store(HolidayPay m, {int extra = 25}) => Store(
          name: 'x', industry: '飲食', closedWeekdays: {}, openMin: 0, closeMin: 0, holidayPay: m, holidayExtraPercent: extra);
    final sat = DateTime(2027, 1, 2); // 土曜
    final sun = DateTime(2027, 1, 3); // 日曜
    final hol = DateTime(2027, 1, 11); // 成人の日（月曜）
    final wkd = DateTime(2027, 1, 4); // 平日

    test('通常どおり：どの日も割増なし', () {
      for (final d in [sat, sun, hol, wkd]) {
        expect(holidayPremiumPercent(store(HolidayPay.none), d), 0);
      }
    });
    test('休日手当：日曜と祝日だけ、設定した率（土曜・平日は0）', () {
      final s = store(HolidayPay.extra, extra: 30);
      expect(holidayPremiumPercent(s, sun), 30);
      expect(holidayPremiumPercent(s, hol), 30);
      expect(holidayPremiumPercent(s, sat), 0);
      expect(holidayPremiumPercent(s, wkd), 0);
    });
    test('法定休日として扱う：日曜と祝日は35%', () {
      final s = store(HolidayPay.legal);
      expect(holidayPremiumPercent(s, sun), 35);
      expect(holidayPremiumPercent(s, hol), 35);
      expect(holidayPremiumPercent(s, sat), 0);
    });
    test('日の区分：祝日は曜日より優先する', () {
      expect(dayKind(hol), DayKind.holiday);
      expect(dayKind(sun), DayKind.sunday);
      expect(dayKind(sat), DayKind.saturday);
      expect(dayKind(wkd), DayKind.weekday);
      expect(dayKindLabel(dayKind(hol)), '祝日');
    });
    test('CSVに、日の区分・祝日名・休日出勤・割増率が出る', () {
      final (d, p) = sample(staffCount: 10);
      d.store!.holidayPay = HolidayPay.legal;
      p.assignments = [
        Assignment(day: 3, shiftTypeId: d.shiftTypes.first.id, staffId: d.staff[0].id), // 日曜
        Assignment(day: 11, shiftTypeId: d.shiftTypes.first.id, staffId: d.staff[0].id), // 祝日
        Assignment(day: 4, shiftTypeId: d.shiftTypes.first.id, staffId: d.staff[0].id), // 平日
      ];
      final lines = buildCsv(d, p).split('\r\n').where((l) => l.isNotEmpty).toList();
      expect(lines.first, contains('休日出勤'));
      expect(lines.first, contains('休日割増率（%）'));
      // 同じスタッフの中は日付順：1/3（日曜）→ 1/4（平日）→ 1/11（祝日）
      expect(lines[1], contains('"2027/01/03"'));
      expect(lines[1], contains('"日曜"'));
      expect(lines[1], contains('"対象"'));
      expect(lines[1], contains('"35"'));
      expect(lines[2], contains('"2027/01/04"'));
      expect(lines[2], contains('"平日"'));
      expect(lines[2], contains('"対象外"'));
      expect(lines[2], contains('"0"'));
      expect(lines[3], contains('"2027/01/11"'));
      expect(lines[3], contains('"祝日"'));
      expect(lines[3], contains('"成人の日"'));
      expect(lines[3], contains('"対象"'));
      expect(lines[3], contains('"35"'));
      d.store!.holidayPay = HolidayPay.none;
      final none = buildCsv(d, p);
      expect(none.contains('"対象"'), isFalse);
    });
  });

  group('古い保存データの読み込み', () {
    test('祝日・休日出勤の項目がないデータは、既定値で読める', () {
      final old = {
        'schema': 1,
        'store': {'name': '古い店', 'industry': '飲食', 'closed': [3], 'open': 540, 'close': 1320},
        'shiftTypes': [],
        'staff': [],
        'requirements': {},
        'periods': [],
        'nextId': 1,
      };
      final d = AppData.fromJson(old);
      expect(d.store!.closedOnHolidays, isFalse);
      expect(d.store!.holidayPay, HolidayPay.none);
      expect(d.store!.holidayExtraPercent, 25);
    });
    test('新しい項目も保存して戻せる。不正な値は既定に戻る', () {
      final (d, _) = sample(staffCount: 2);
      d.store!.closedOnHolidays = true;
      d.store!.holidayPay = HolidayPay.extra;
      d.store!.holidayExtraPercent = 40;
      final back = AppData.fromJson(jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>);
      expect(back.store!.closedOnHolidays, isTrue);
      expect(back.store!.holidayPay, HolidayPay.extra);
      expect(back.store!.holidayExtraPercent, 40);
      final j = d.toJson();
      (j['store'] as Map<String, dynamic>)['holidayPay'] = 'bogus';
      (j['store'] as Map<String, dynamic>)['holidayExtraPercent'] = 9999;
      final bad = AppData.fromJson(jsonDecode(jsonEncode(j)) as Map<String, dynamic>);
      expect(bad.store!.holidayPay, HolidayPay.none);
      expect(bad.store!.holidayExtraPercent, 100);
    });
  });

  group('休日出勤の対象と手当', () {
    Store store0({HolidayPay pay = HolidayPay.none}) => Store(name: 'x', industry: 'x', closedWeekdays: {3}, openMin: 0, closeMin: 0, holidayPay: pay);
    final sun = DateTime(2027, 1, 10), sat = DateTime(2027, 1, 9), wed = DateTime(2027, 1, 6), thu = DateTime(2027, 1, 7);

    test('対象の日を選べる（初期値は日曜と祝日）。土曜も、お店の休みの日も選べる', () {
      final s = store0(pay: HolidayPay.extra)..holidayExtraPercent = 30;
      expect(isHolidayWorkDay(s, sun), isTrue);
      expect(isHolidayWorkDay(s, sat), isFalse);
      expect(isHolidayWorkDay(s, wed), isFalse);
      s.holidayDays.add('sat');
      expect(holidayPremiumPercent(s, sat), 30);
      s.holidayDays.add('closed');
      expect(isHolidayWorkDay(s, wed), isTrue, reason: '定休日（水曜）');
      setClosedOn(s, thu, true);
      expect(isHolidayWorkDay(s, thu), isTrue, reason: '臨時休業');
      setClosedOn(s, wed, false);
      expect(isHolidayWorkDay(s, wed), isFalse, reason: '臨時営業の日は、休みではない');
      s.holidayDays.clear();
      expect(isHolidayWorkDay(s, sun), isFalse);
    });

    test('金額で決める：1時間あたり／1日あたり。実働が0なら0円。率の方は0%', () {
      final h = store0(pay: HolidayPay.hourly)..holidayAmountYen = 200;
      expect(holidayAllowanceYen(h, sun, 8 * 60), 1600);
      expect(holidayAllowanceYen(h, sun, 90), 300);
      expect(holidayAllowanceYen(h, sun, 0), 0);
      expect(holidayAllowanceYen(h, DateTime(2027, 1, 5), 480), 0, reason: '対象の日ではない');
      expect(holidayPremiumPercent(h, sun), 0);
      final dly = store0(pay: HolidayPay.daily)..holidayAmountYen = 1500;
      expect(holidayAllowanceYen(dly, sun, 60), 1500);
      expect(holidayAllowanceYen(dly, sun, 600), 1500, reason: '1日あたりは、時間によらず同じ');
      expect(holidayAllowanceYen(store0(), sun, 480), 0);
      expect(isHolidayPaid(store0(), sun), isFalse, reason: '割増なしなら、対象外');
    });

    test('保存して読み込んでも、選んだ日と金額が残る。古いデータは、日曜と祝日で補う', () {
      final s = store0(pay: HolidayPay.hourly)..holidayAmountYen = 250..holidayDays.addAll({'sat', 'closed'});
      final back = Store.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(back.holidayDays, {'sun', 'hol', 'sat', 'closed'});
      expect(back.holidayAmountYen, 250);
      expect(back.holidayPay, HolidayPay.hourly);
      final old = Store.fromJson({'name': 'x', 'industry': 'x', 'closed': [], 'open': 0, 'close': 0});
      expect(old.holidayDays, {'sun', 'hol'});
    });
  });

  group('希望の時間帯', () {
    test('時間帯に収まらない勤務区分には、入れない。収まる区分には入れる', () {
      final (d, p) = sample(staffCount: 1);
      final s = d.staff.first;
      final early = d.shiftTypes.first; // 早番
      final late = d.shiftTypes[1]; // 遅番
      // 5日（火）は、早番の時間の中だけ出られる
      p.availTimes[s.id] = {5: (early.startMin, early.endMin)};
      final board = candidatesFor(d, p, 5, early.id).first;
      expect(board.block, isNull, reason: '早番は収まる');
      expect(candidatesFor(d, p, 5, late.id).first.block, '時間が合わない');
      // 時間帯のない日は、どちらも入れる
      expect(candidatesFor(d, p, 6, late.id).first.block, isNull);
      // 自動作成でも、5日の遅番には入らない
      final r = generateSchedule(d, p);
      expect(r.assignments.where((a) => a.day == 5 && a.shiftTypeId == late.id), isEmpty);
      // 未提出の人には、時間帯を見ない（未提出の扱いに従う）
      p.submitted.clear();
      expect(candidatesFor(d, p, 5, late.id).first.block, isNot('時間が合わない'));
    });

    test('時間帯は、保存して読み戻せる', () {
      final (d, p) = sample(staffCount: 1);
      p.availTimes[d.staff.first.id] = {5: (600, 900), 6: (720, 1500)};
      final back = Period.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>);
      expect(back.availTimes[d.staff.first.id], {5: (600, 900), 6: (720, 1500)});
      // 古いデータ（時間帯なし）も読める
      final j = p.toJson()..remove('availTimes');
      expect(Period.fromJson(j).availTimes, isEmpty);
    });
  });
}
