import 'package:flutter_test/flutter_test.dart';
import 'package:shift_app/models.dart';
import 'package:shift_app/scheduler.dart';

import 'closing_day_test.dart' show newState;

String d(DateTime x) => '${x.year}-${x.month}-${x.day}';

void main() {
  group('シフトの区切り', () {
    test('旬：1〜10 / 11〜20 / 21〜末日', () async {
      final st = await newState(DateTime(2027, 2, 15));
      st.data.store!.periodMode = 'jun';
      final s = st.data.store;
      expect(rangeContaining(s, DateTime(2027, 2, 3)).map(d), ('2027-2-1', '2027-2-10'));
      expect(rangeContaining(s, DateTime(2027, 2, 10)).map(d), ('2027-2-1', '2027-2-10'));
      expect(rangeContaining(s, DateTime(2027, 2, 11)).map(d), ('2027-2-11', '2027-2-20'));
      expect(rangeContaining(s, DateTime(2027, 2, 28)).map(d), ('2027-2-21', '2027-2-28'));
      expect(rangeContaining(s, DateTime(2028, 2, 29)).map(d), ('2028-2-21', '2028-2-29'));
    });

    test('日数指定：基準日から N 日ずつ（前にも後ろにも続く）', () async {
      final st = await newState(DateTime(2027, 1, 6));
      st.data.store!
        ..periodMode = 'days'
        ..periodDays = 15
        ..periodAnchor = DateTime(2027, 1, 4);
      final s = st.data.store;
      expect(rangeContaining(s, DateTime(2027, 1, 4)).map(d), ('2027-1-4', '2027-1-18'));
      expect(rangeContaining(s, DateTime(2027, 1, 18)).map(d), ('2027-1-4', '2027-1-18'));
      expect(rangeContaining(s, DateTime(2027, 1, 19)).map(d), ('2027-1-19', '2027-2-2'));
      expect(rangeContaining(s, DateTime(2027, 1, 3)).map(d), ('2026-12-20', '2027-1-3'));
    });

    test('1週間：基準日の曜日ではじまる', () async {
      final st = await newState(DateTime(2027, 1, 6));
      st.data.store!
        ..periodMode = 'days'
        ..periodDays = 7
        ..periodAnchor = DateTime(2027, 1, 4);
      expect(rangeContaining(st.data.store, DateTime(2027, 1, 10)).map(d), ('2027-1-4', '2027-1-10'));
      expect(rangeContaining(st.data.store, DateTime(2027, 1, 11)).map(d), ('2027-1-11', '2027-1-17'));
    });

    test('保存して読み込んでも設定が残る', () async {
      final st = await newState(DateTime(2027, 1, 6));
      st.data.store!
        ..periodMode = 'days'
        ..periodDays = 10
        ..periodAnchor = DateTime(2027, 1, 4);
      final s2 = Store.fromJson(st.data.store!.toJson());
      expect((s2.periodMode, s2.periodDays, d(s2.periodAnchor!)), ('days', 10, '2027-1-4'));
    });

    test('currentPeriod：週の期間ができる（日付・名前・日数）', () async {
      final st = await newState(DateTime(2027, 1, 6));
      st.data.store!
        ..periodMode = 'days'
        ..periodDays = 7
        ..periodAnchor = DateTime(2027, 1, 4);
      final p = st.currentPeriod();
      expect(p.isCustom, isTrue);
      expect((d(p.start), d(p.end), p.length), ('2027-1-11', '2027-1-17', 7)); // 今の週の「次」が作る対象
      expect(p.label, '1/11〜1/17');
      expect(p.supportsServer, isFalse);
    });

    test('月ごとのままなら、今までどおり', () async {
      final st = await newState(DateTime(2027, 1, 6));
      final p = st.currentPeriod();
      expect(p.isCustom, isFalse);
      expect((p.year, p.month), (2027, 2));
    });

    test('移動：週ごとでも、先へ・前へ動ける', () async {
      final st = await newState(DateTime(2027, 1, 6));
      st.data.store!
        ..periodMode = 'days'
        ..periodDays = 7
        ..periodAnchor = DateTime(2027, 1, 4);
      final first = d(st.currentPeriod().start);
      expect(st.canMoveView(1), isTrue);
      st.moveView(1);
      expect(d(st.currentPeriod().start), isNot(first));
      st.moveView(-1);
      expect(d(st.currentPeriod().start), first);
    });

    test('自動作成：前の期間の最後の連勤を、またいで数える', () async {
      final st = await newState(DateTime(2027, 1, 6));
      st.data.store!
        ..periodMode = 'days'
        ..periodDays = 7
        ..periodAnchor = DateTime(2027, 1, 4);
      final a = st.currentPeriod(); // 1/11〜1/17
      final staff = st.data.staff.first;
      st.data.staff.removeWhere((x) => x.id != staff.id); // この1人だけ
      staff.maxConsecutive = 3;
      // 前の週（1/4〜1/10）の最後の3日（1/8,9,10）に働いている
      final prevStart = DateTime(2027, 1, 4);
      st.showPeriodStart(prevStart);
      final prev = st.currentPeriod();
      for (final day in [5, 6, 7]) {
        prev.assignments.add(Assignment(day: day, staffId: staff.id, shiftTypeId: st.data.shiftTypes.first.id));
      }
      st.showPeriodStart(a.start);
      final cur = st.currentPeriod();
      cur.submitted.add(staff.id);
      cur.availability[staff.id] = {for (var day = 1; day <= cur.length; day++) day: Avail.ok};
      final r = generateSchedule(st.data, cur);
      final worked = r.assignments.where((x) => x.staffId == staff.id).map((x) => x.day).toSet();
      // 1日目に入ると 8,9,10,11 で4連勤になる → 入らない
      expect(worked.contains(1), isFalse);
      // 対照：前の週に働いていなければ、同じ人が1日目から入りうる（テストが空振りでない確認）
      prev.assignments.clear();
      final r2 = generateSchedule(st.data, cur);
      expect(r2.assignments.any((x) => x.staffId == staff.id && x.day <= 3), isTrue);
    });
  });
}

extension on (DateTime, DateTime) {
  (String, String) map(String Function(DateTime) f) => (f($1), f($2));
}
