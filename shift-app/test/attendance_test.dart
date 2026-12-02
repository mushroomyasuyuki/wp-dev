import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shift_app/attendance.dart';
import 'package:shift_app/export.dart';
import 'package:shift_app/models.dart';
import 'package:shift_app/security.dart';
import 'package:shift_app/templates.dart';

/// 飲食店（早番 9:00〜15:00 休憩0分／遅番 15:00〜22:00 休憩45分）、スタッフ2人、2027年1月。
(AppData, Staff, Staff) sample() {
  final d = AppData();
  applyTemplate(d, templates.first, 'テスト食堂');
  final a = Staff(id: d.newId('s'), name: 'やす');
  final b = Staff(id: d.newId('s'), name: 'ゆき');
  d.staff.addAll([a, b]);
  d.periods.add(Period(id: d.newId('p'), year: 2027, month: 1));
  return (d, a, b);
}

TimeRecord rec(AppData d, Staff s, DateTime inAt, DateTime? outAt) {
  final r = TimeRecord(id: d.newId('r'), staffId: s.id, inAt: inAt, outAt: outAt);
  d.records.add(r);
  return r;
}

void main() {
  group('丸め', () {
    Store store(int unit, RoundMode m) => Store(name: 'x', industry: 'x', closedWeekdays: {}, openMin: 0, closeMin: 0, punchRoundMin: unit, roundMode: m);
    final t = DateTime(2027, 1, 4, 9, 7, 45);
    test('1分単位は、秒を切り捨てるだけ', () {
      expect(roundIn(t, store(1, RoundMode.employee)), DateTime(2027, 1, 4, 9, 7));
      expect(roundOut(t, store(1, RoundMode.employer)), DateTime(2027, 1, 4, 9, 7));
    });
    test('15分：スタッフに有利なら、出勤は切り捨て・退勤は切り上げ', () {
      final s = store(15, RoundMode.employee);
      expect(roundIn(t, s), DateTime(2027, 1, 4, 9, 0));
      expect(roundOut(t, s), DateTime(2027, 1, 4, 9, 15));
    });
    test('15分：お店に有利なら、出勤は切り上げ・退勤は切り捨て', () {
      final s = store(15, RoundMode.employer);
      expect(roundIn(t, s), DateTime(2027, 1, 4, 9, 15));
      expect(roundOut(t, s), DateTime(2027, 1, 4, 9, 0));
    });
    test('四捨五入（15分で、7分は切り捨て、8分は切り上げ）', () {
      final s = store(15, RoundMode.nearest);
      expect(roundIn(DateTime(2027, 1, 4, 9, 7), s), DateTime(2027, 1, 4, 9, 0));
      expect(roundIn(DateTime(2027, 1, 4, 9, 8), s), DateTime(2027, 1, 4, 9, 15));
    });
    test('ちょうどの時刻は変わらない。日をまたぐ切り上げも正しい', () {
      final s = store(30, RoundMode.employee);
      expect(roundOut(DateTime(2027, 1, 4, 9, 30), s), DateTime(2027, 1, 4, 9, 30));
      expect(roundOut(DateTime(2027, 1, 4, 23, 45), s), DateTime(2027, 1, 5, 0, 0));
    });
  });

  group('深夜・休憩', () {
    test('22時〜翌5時の分を数える', () {
      expect(nightMinutes(DateTime(2027, 1, 4, 20, 0), DateTime(2027, 1, 4, 23, 0)), 60);
      expect(nightMinutes(DateTime(2027, 1, 4, 22, 0), DateTime(2027, 1, 5, 5, 0)), 7 * 60);
      expect(nightMinutes(DateTime(2027, 1, 4, 9, 0), DateTime(2027, 1, 4, 17, 0)), 0);
      expect(nightMinutes(DateTime(2027, 1, 5, 4, 0), DateTime(2027, 1, 5, 6, 0)), 60);
      expect(nightMinutes(DateTime(2027, 1, 4, 10, 0), DateTime(2027, 1, 4, 9, 0)), 0);
    });
    test('休憩：区分の設定と法定の目安の大きいほう', () {
      final (d, _, _) = sample();
      final s = d.store!;
      expect(breakFor(s, null, 5 * 60), 0);
      expect(breakFor(s, null, 7 * 60), 45);
      expect(breakFor(s, null, 9 * 60), 60);
      final late = d.shiftTypes.last; // 休憩45分
      expect(breakFor(s, late, 5 * 60), 45);
      s.autoBreak = false;
      expect(breakFor(s, late, 9 * 60), 0);
    });
  });

  group('予定との突き合わせ', () {
    test('遅刻・早退・予定より長く働いた分を出す', () {
      final (d, a, _) = sample();
      final p = d.periods.single;
      final early = d.shiftTypes.first; // 9:00〜15:00
      p.status = PeriodStatus.published;
      p.assignments = [Assignment(day: 4, shiftTypeId: early.id, staffId: a.id)];
      final late = evaluateRecord(d, rec(d, a, DateTime(2027, 1, 4, 9, 10), DateTime(2027, 1, 4, 14, 40)), DateTime(2027, 1, 5));
      expect(late.lateMin, 10);
      expect(late.earlyLeaveMin, 20);
      expect(late.overtimeMin, 0);
      expect(late.workMin, 5 * 60 + 30);
      expect(late.type?.name, early.name);
      final over = evaluateRecord(d, rec(d, a, DateTime(2027, 1, 4, 8, 55), DateTime(2027, 1, 4, 15, 20)), DateTime(2027, 1, 5));
      expect(over.lateMin, 0);
      expect(over.overtimeMin, 20);
    });
    test('予定がない日は、遅刻などを出さない', () {
      final (d, a, _) = sample();
      final r = evaluateRecord(d, rec(d, a, DateTime(2027, 1, 4, 9, 30), DateTime(2027, 1, 4, 16, 0)), DateTime(2027, 1, 5));
      expect(r.type, isNull);
      expect(r.lateMin, 0);
      expect(r.workMin, 6 * 60 + 30 - 45); // 6時間半の拘束 → 45分の休憩
    });
    test('下書きの予定は使い、募集中の予定は使わない', () {
      final (d, a, _) = sample();
      final p = d.periods.single;
      p.assignments = [Assignment(day: 4, shiftTypeId: d.shiftTypes.first.id, staffId: a.id)];
      p.status = PeriodStatus.collecting;
      expect(scheduledFor(d, a.id, DateTime(2027, 1, 4)), isNull);
      p.status = PeriodStatus.draft;
      expect(scheduledFor(d, a.id, DateTime(2027, 1, 4)), isNotNull);
    });
    test('退勤がないまま20時間を超えたら、打刻忘れ', () {
      final (d, a, _) = sample();
      final r = rec(d, a, DateTime(2027, 1, 4, 9, 0), null);
      expect(evaluateRecord(d, r, DateTime(2027, 1, 4, 12, 0)).stillWorking, isTrue);
      expect(evaluateRecord(d, r, DateTime(2027, 1, 4, 12, 0)).forgotOut, isFalse);
      expect(evaluateRecord(d, r, DateTime(2027, 1, 5, 6, 0)).forgotOut, isTrue);
      expect(evaluateRecord(d, r, DateTime(2027, 1, 5, 6, 0)).workMin, 0);
    });
    test('日をまたぐ勤務は、出勤した日の記録になる', () {
      final (d, a, _) = sample();
      final r = evaluateRecord(d, rec(d, a, DateTime(2027, 1, 4, 18, 0), DateTime(2027, 1, 5, 2, 0)), DateTime(2027, 1, 6));
      expect(r.date, DateTime(2027, 1, 4));
      expect(r.nightMin, 4 * 60);
      expect(monthAttendance(d, 2027, 1, DateTime(2027, 1, 6)).length, 1);
      expect(monthAttendance(d, 2027, 2, DateTime(2027, 1, 6)), isEmpty);
    });
  });

  group('月の集計と日曜・祝日', () {
    test('実働・深夜・遅刻の回数・日曜祝日の日数を集計する', () {
      final (d, a, _) = sample();
      d.store!.holidayPay = HolidayPay.legal;
      rec(d, a, DateTime(2027, 1, 3, 9, 0), DateTime(2027, 1, 3, 15, 0)); // 日曜
      rec(d, a, DateTime(2027, 1, 11, 9, 0), DateTime(2027, 1, 11, 15, 0)); // 祝日（成人の日）
      rec(d, a, DateTime(2027, 1, 4, 9, 0), DateTime(2027, 1, 4, 15, 0)); // 平日
      final list = monthAttendance(d, 2027, 1, DateTime(2027, 2, 1));
      final t = totalsByStaff(d, list)[a.id]!;
      expect(t.days, 3);
      expect(t.workMin, 3 * 6 * 60);
      expect(t.holidayWorkDays, 2);
    });
    test('勤怠CSV：休日出勤と割増率、修正あり、数式の無害化', () {
      final (d, a, _) = sample();
      a.name = '=cmd';
      d.store!.holidayPay = HolidayPay.legal;
      final r = rec(d, a, DateTime(2027, 1, 3, 9, 0), DateTime(2027, 1, 3, 15, 0));
      r.edited = true;
      final csv = buildAttendanceCsv(d, 2027, 1, DateTime(2027, 2, 1));
      expect(csv.startsWith('﻿"スタッフ"'), isTrue);
      expect(csv, contains('"\'=cmd"'));
      expect(csv, contains('"日曜"'));
      expect(csv, contains('"修正あり"'));
      expect(csv, contains('"対象"'));
      expect(csv, contains('"35"'));
      expect(csv, contains('"6.00"'));
    });
  });

  group('PIN', () {
    test('ハッシュ化して保存し、同じPINなら一致、ちがえば不一致', () {
      final salt = newSalt();
      final h = hashSecret('4831', salt);
      expect(h, isNot(contains('4831')));
      expect(verifySecret('4831', salt, h), isTrue);
      expect(verifySecret('4832', salt, h), isFalse);
      expect(hashSecret('4831', newSalt()), isNot(h)); // 塩がちがえば、結果もちがう
    });
    test('推測されやすいPINを断る', () {
      for (final p in ['0000', '1111', '1234', '4321', '2580', '2027', '12', 'abcd', '12345']) {
        expect(isWeakPin(p), isTrue, reason: p);
      }
      for (final p in ['4831', '7092', '3518']) {
        expect(isWeakPin(p), isFalse, reason: p);
      }
    });
    test('スタッフのPIN：5回まちがえると5分ロックされ、時間がたつと戻る', () {
      final (_, a, _) = sample();
      setStaffPin(a, '4831');
      final t0 = DateTime(2027, 1, 4, 9, 0);
      for (var i = 0; i < 4; i++) {
        expect(checkStaffPin(a, '0001', t0), PinResult.wrong);
      }
      expect(checkStaffPin(a, '0001', t0), PinResult.locked);
      expect(checkStaffPin(a, '4831', t0.add(const Duration(minutes: 1))), PinResult.locked); // ロック中は正しくても通らない
      expect(checkStaffPin(a, '4831', t0.add(const Duration(minutes: 6))), PinResult.ok);
      expect(a.pinFails, 0);
    });
    test('正しく入れると、まちがいの回数が戻る', () {
      final (_, a, _) = sample();
      setStaffPin(a, '4831');
      final t = DateTime(2027, 1, 4, 9, 0);
      checkStaffPin(a, '0001', t);
      checkStaffPin(a, '0001', t);
      expect(checkStaffPin(a, '4831', t), PinResult.ok);
      expect(a.pinFails, 0);
    });
    test('PINを決めていないスタッフは通らない', () {
      final (_, a, _) = sample();
      expect(checkStaffPin(a, '4831', DateTime(2027, 1, 4)), PinResult.wrong);
    });
    test('店長のPINと引き継ぎコード', () {
      final (d, _, _) = sample();
      final code = setManagerPin(d, '7392');
      expect(d.hasManagerPin, isTrue);
      expect(code, matches(RegExp(r'^[A-Z2-9]{5}-[A-Z2-9]{5}-[A-Z2-9]{5}$')));
      final t = DateTime(2027, 1, 4, 9, 0);
      expect(checkManagerPin(d, '7392', t), PinResult.ok);
      expect(checkManagerPin(d, '1111', t), PinResult.wrong);
      // 引き継ぎコードは、大文字小文字や区切りがちがっても通る。
      expect(checkRecoveryCode(d, code.toLowerCase().replaceAll('-', ' '), t), PinResult.ok);
      expect(checkRecoveryCode(d, 'AAAAA-AAAAA-AAAAA', t), PinResult.wrong);
      // 保存データに、PINやコードそのものは入らない。
      final json = jsonEncode(d.toJson());
      expect(json.contains('7392'), isFalse);
      expect(json.contains(code), isFalse);
    });
    test('店長のPINも、まちがいが続くとロックされる', () {
      final (d, _, _) = sample();
      setManagerPin(d, '7392');
      final t = DateTime(2027, 1, 4, 9, 0);
      for (var i = 0; i < 4; i++) {
        checkManagerPin(d, '0001', t);
      }
      expect(checkManagerPin(d, '0001', t), PinResult.locked);
      expect(checkManagerPin(d, '7392', t), PinResult.locked);
      expect(checkManagerPin(d, '7392', t.add(const Duration(minutes: 6))), PinResult.ok);
    });
  });

  group('保存データ（打刻）', () {
    test('打刻・履歴・PINの情報を保存して戻せる。古いデータも読める', () {
      final (d, a, _) = sample();
      setStaffPin(a, '4831');
      setManagerPin(d, '7392');
      rec(d, a, DateTime(2027, 1, 4, 9, 0), DateTime(2027, 1, 4, 15, 0));
      d.editLog.add(EditLogEntry(at: DateTime(2027, 1, 5), staffId: a.id, text: 'テスト'));
      d.punchMode = true;
      d.store!.punchRoundMin = 15;
      d.store!.roundMode = RoundMode.nearest;
      final back = AppData.fromJson(jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>);
      expect(back.records.single.outAt, DateTime(2027, 1, 4, 15, 0));
      expect(back.staff.first.hasPin, isTrue);
      expect(back.hasManagerPin, isTrue);
      expect(back.punchMode, isTrue);
      expect(back.store!.punchRoundMin, 15);
      expect(back.store!.roundMode, RoundMode.nearest);
      expect(back.editLog.single.text, 'テスト');
      final old = AppData.fromJson({'schema': 1, 'store': {'name': 'x', 'industry': 'x', 'closed': [], 'open': 0, 'close': 0}, 'staff': [], 'shiftTypes': [], 'periods': []});
      expect(old.records, isEmpty);
      expect(old.hasManagerPin, isFalse);
      expect(old.store!.punchRoundMin, 1);
      expect(old.store!.autoBreak, isTrue);
      // 不正な丸め単位は1分に戻る。
      final j = d.toJson();
      (j['store'] as Map<String, dynamic>)['punchRoundMin'] = 7;
      expect(AppData.fromJson(jsonDecode(jsonEncode(j)) as Map<String, dynamic>).store!.punchRoundMin, 1);
    });
  });
}
