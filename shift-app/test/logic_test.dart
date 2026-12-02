import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shift_app/export.dart';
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
  for (var day = 1; day <= p.daysInMonth; day++) {
    for (final t in d.shiftTypes) {
      final n = list.where((a) => a.day == day && a.shiftTypeId == t.id).length;
      expect(n, lessThanOrEqualTo(d.need(p.date(day).weekday, t.id)));
    }
  }
  // 連勤・週の上限
  for (final s in d.staff) {
    final days = list.where((a) => a.staffId == s.id).map((a) => a.day).toSet();
    var run = 0;
    for (var day = 1; day <= p.daysInMonth; day++) {
      run = days.contains(day) ? run + 1 : 0;
      expect(run, lessThanOrEqualTo(s.maxConsecutive), reason: '${s.name} 連勤');
    }
    if (s.maxPerWeek != null) {
      for (var day = 1; day <= p.daysInMonth; day++) {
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
}
