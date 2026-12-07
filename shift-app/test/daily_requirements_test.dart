import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shift_app/models.dart';
import 'package:shift_app/scheduler.dart';
import 'package:shift_app/templates.dart';

/// 2027年1月（1日は金曜）、水曜定休の飲食店。
(AppData, Period) sample() {
  final d = AppData();
  applyTemplate(d, templates.first, 'テスト食堂');
  for (var i = 0; i < 12; i++) {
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

void main() {
  test('日ごとの設定がなければ、曜日ごとの標準になる', () {
    final (d, p) = sample();
    final t = d.shiftTypes.first;
    final fri = p.date(1); // 金曜
    expect(d.needOn(fri, t.id), d.need(DateTime.friday, t.id));
    expect(d.hasDayOverride(fri), isFalse);
  });

  test('日ごとの設定は、その日だけ曜日の標準を上書きする（ほかの日は変わらない）', () {
    final (d, p) = sample();
    final t = d.shiftTypes.first;
    final base = d.need(DateTime.friday, t.id);
    d.dayRequirements[AppData.dayKey(p.date(1))] = {for (final x in d.shiftTypes) x.id: 5};
    expect(d.needOn(p.date(1), t.id), 5);
    expect(d.needOn(p.date(8), t.id), base, reason: '次の金曜は標準のまま');
    expect(d.need(DateTime.friday, t.id), base, reason: '曜日の標準そのものは変わらない');
  });

  test('日ごとに0人にすると、その日は必要なし。自動作成も、その日は誰も入れない', () {
    final (d, p) = sample();
    d.dayRequirements[AppData.dayKey(p.date(1))] = {for (final x in d.shiftTypes) x.id: 0};
    final r = generateSchedule(d, p);
    expect(r.assignments.where((a) => a.day == 1), isEmpty);
    expect(r.assignments.where((a) => a.day == 8), isNotEmpty, reason: '標準の日には入る');
  });

  test('日ごとに増やすと、自動作成が、その人数の枠を作る', () {
    final (d, p) = sample();
    final t = d.shiftTypes.first;
    d.dayRequirements[AppData.dayKey(p.date(1))] = {t.id: 6, for (final x in d.shiftTypes.skip(1)) x.id: 0};
    final r = generateSchedule(d, p);
    expect(r.assignments.where((a) => a.day == 1 && a.shiftTypeId == t.id).length, 6);
  });

  test('不足の判定（evaluateSchedule）も、日ごとの人数で数える', () {
    final (d, p) = sample();
    final t = d.shiftTypes.first;
    p.assignments = [];
    d.dayRequirements[AppData.dayKey(p.date(1))] = {for (final x in d.shiftTypes) x.id: 0};
    final r = evaluateSchedule(d, p);
    expect(r.shortages.where((s) => s.day == 1), isEmpty, reason: '0人の日は、不足にならない');
    expect(r.shortages.where((s) => s.day == 8 && s.typeId == t.id), isNotEmpty, reason: '標準の日は不足');
  });

  test('保存して読み込んでも、日ごとの人数が残る。古いデータ（項目なし）も読める', () {
    final (d, p) = sample();
    final t = d.shiftTypes.first;
    d.dayRequirements[AppData.dayKey(p.date(15))] = {t.id: 4};
    final j = jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>;
    final back = AppData.fromJson(j);
    expect(back.needOn(p.date(15), t.id), 4);
    j.remove('dayRequirements');
    expect(AppData.fromJson(j).dayRequirements, isEmpty);
  });

  test('日ごとのメモは、保存して読み込んでも残る。古いデータ（項目なし）も読める', () {
    final (d, p) = sample();
    d.dayNotes[AppData.dayKey(p.date(15))] = '棚卸し';
    final j = jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>;
    expect(AppData.fromJson(j).noteOn(p.date(15)), '棚卸し');
    expect(AppData.fromJson(j).noteOn(p.date(16)), '');
    j.remove('dayNotes');
    expect(AppData.fromJson(j).dayNotes, isEmpty);
  });

  test('日付のキーは、月・日が1桁でも、桁をそろえる', () {
    expect(AppData.dayKey(DateTime(2027, 1, 5)), '2027-01-05');
  });
}
