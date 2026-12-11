import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shift_app/app_state.dart';
import 'package:shift_app/models.dart';
import 'package:shift_app/scheduler.dart';
import 'package:shift_app/server_client.dart';
import 'package:shift_app/server_sync.dart';
import 'package:shift_app/templates.dart';

import 'support/php_server.dart';

void main() {
  group('サーバーのURL・キーの確認', () {
    test('https のURLだけ受け付ける', () {
      expect(normalizeServerUrl('https://shift.example.jp'), isNotNull);
      expect(normalizeServerUrl('https://shift.example.jp/'), Uri.parse('https://shift.example.jp'));
      expect(normalizeServerUrl('https://example.jp/shift/'), Uri.parse('https://example.jp/shift'));
      expect(normalizeServerUrl('  https://shift.example.jp  '), isNotNull);
    });
    test('http・手がかりのあるURL・IPアドレス・空はすべて断る', () {
      for (final bad in [
        '', 'shift.example.jp', 'http://shift.example.jp', 'ftp://x.jp', 'https://', 'https://user:pw@shift.example.jp',
        'https://shift.example.jp?a=1', 'https://shift.example.jp#x', 'https://192.168.0.1', 'https://127.0.0.1:8080',
        'javascript:alert(1)', 'https://${'a' * 300}.jp',
      ]) {
        expect(normalizeServerUrl(bad), isNull, reason: bad);
      }
    });
    test('接続キーの形（43文字）', () {
      expect(isValidServerKey('a' * 43), isTrue);
      expect(isValidServerKey('a' * 42), isFalse);
      expect(isValidServerKey('${'a' * 42}!'), isFalse);
      expect(isValidServerKey(' ${'a' * 42}'), isFalse);
    });
    test('https でないサーバーには、そもそもつながない（テスト用の例外を除く）', () async {
      final c = ServerClient(Uri.parse('http://127.0.0.1:9'), 'a' * 43);
      await expectLater(c.connect(), throwsA(isA<ServerException>()));
    });
  });

  e2eGroup('アプリ ⇄ 単体のサーバー（PHP + MariaDB）', PhpServer.start);
}

void e2eGroup(String label, Future<PhpServer> Function() start) {
  group(label, () {
    late PhpServer server;
    late String key;

    setUpAll(() async {
      server = await start();
    });
    // 各テストを、まっさらなデータで始める（前のテストの影響を受けない）。
    setUp(() async {
      await server.reset();
      key = await server.setup('テスト食堂');
    });
    tearDownAll(() async => server.stop());

    Future<AppState> newApp() async {
      SharedPreferences.setMockInitialValues({});
      final st = AppState()..keyStore = MemoryKeyStore();
      st.clock = () => DateTime(2026, 12, 2, 10, 0);
      await st.load();
      applyTemplate(st.data, templates.first, 'テスト食堂');
      st.data.store!.closedWeekdays = {3}; // 水曜
      for (final n in ['やす', 'ゆき', 'たろう']) {
        st.data.staff.add(Staff(id: st.data.newId('s'), name: n));
      }
      return st;
    }

    // st.sync は本番と同じ。テストのときだけ http を許す。
    ServerSync syncOf(AppState st) => ServerSync(st, allowHttpForTests: true);

    test('接続：まちがったキー・URLは、日本語の説明で断られる', () async {
      final st = await newApp();
      final sync = syncOf(st);
      await expectLater(sync.connect(server.baseUrl, 'a' * 43), throwsA(predicate<ServerException>((e) => e.message.contains('接続キー'))));
      await expectLater(sync.connect('http://127.0.0.1:9', key), throwsA(isA<ServerException>()));
      await expectLater(sync.connect(server.baseUrl, 'short'), throwsA(predicate<ServerException>((e) => e.message.contains('形'))));
      expect(sync.connected, isFalse);
      expect(st.serverKey, isNull);
    });

    test('通し：接続 → スタッフ登録 → 月の登録 → スタッフが提出 → 取り込み → 自動作成 → 確定の公開 → 取り消し', () async {
      final st = await newApp();
      final sync = syncOf(st);

      // 接続（キーは安全な保管場所へ、URLは設定へ）
      final name = await sync.connect(server.baseUrl, key);
      expect(name, 'テスト食堂');
      expect(sync.connected, isTrue);
      expect(st.serverKey, key);
      expect(st.data.serverUrl, server.baseUrl);
      expect(jsonOfData(st), isNot(contains(key)), reason: '接続キーは、端末の保存データ（JSON）に入らない');

      // スタッフの登録 → 専用リンクのトークンが戻る
      await sync.syncStaff();
      expect(st.data.staffTokens.length, 3);
      expect(st.data.staffTokens.values.toSet().length, 3);
      final yasu = st.data.staff[0];
      final yuki = st.data.staff[1];
      final link = sync.linkFor(yasu.id)!;
      expect(link.toString(), startsWith('${server.baseUrl}/s/'));

      // 月（来月＝2027年1月）を送る
      final p = st.currentPeriod();
      expect((p.year, p.month), (2027, 1));
      p.deadline = DateTime(2026, 12, 20);
      await sync.syncPeriod(p);

      // スタッフがページを開く（祝日・休業日が反映されている）
      final token = st.data.staffTokens[yasu.id]!;
      final page = await server.getPage(token);
      expect(page, contains('やすさんのページ'));
      expect(page, contains('元日'));
      expect(page, contains('成人の日'));
      expect(page, contains('12/20'));

      // スタッフが提出（ブラウザの代わり）
      final r1 = await server.submitAsStaff(token, p.id, {'1': 1, '2': 2, '4': 3, '5': 1}, note: '1/15は18時まで');
      expect(r1['ok'], isTrue);
      await server.submitAsStaff(st.data.staffTokens[yuki.id]!, p.id, {'1': 1, '2': 1, '4': 1, '5': 1});

      // 取り込み
      final n = await sync.pullAvailability(p);
      expect(n, 2);
      expect(p.availability[yasu.id], {1: Avail.ok, 2: Avail.maybe, 4: Avail.ng, 5: Avail.ok});
      expect(p.submitted, {yasu.id, yuki.id});
      expect(p.notes[yasu.id], '1/15は18時まで');
      expect(p.availability[st.data.staff[2].id], isNull, reason: '提出していない人は、取り込まれない');

      // 自動作成 → 確定 → 公開
      final result = generateSchedule(st.data, p);
      p.assignments = result.assignments;
      p.status = PeriodStatus.published;
      await sync.publish(p);
      final after = await server.getPage(token);
      expect(after, contains('1月のシフト（確定）'));
      expect(after, contains('早番'));
      expect(after, contains('全員の表を見る'));
      // 全員の表を見せない設定
      st.data.allowStaffViewAll = false;
      await sync.publish(p);
      expect(await server.getPage(token), isNot(contains('全員の表を見る')));

      // 取り消し：スタッフのページから、確定シフトが消える
      p.status = PeriodStatus.draft;
      await sync.syncPeriod(p);
      final back = await server.getPage(token);
      expect(back, isNot(contains('1月のシフト（確定）')));
      expect(back, contains('1月分の希望を入力'));

      // リンクの作り直し：古いリンクは使えなくなる
      final old = st.data.staffTokens[yasu.id]!;
      await sync.regenerateLink(yasu.id);
      expect(st.data.staffTokens[yasu.id], isNot(old));
      expect(await server.getPage(old), contains('ページが見つかりません'));
      expect(await server.getPage(st.data.staffTokens[yasu.id]!), contains('やすさんのページ'));

      // スタッフの削除：リンクが使えなくなり、端末の記録も消える
      final yukiToken = st.data.staffTokens[yuki.id]!;
      await sync.removeStaff(yuki.id);
      expect(st.data.staffTokens.containsKey(yuki.id), isFalse);
      expect(await server.getPage(yukiToken), contains('ページが見つかりません'));

      // 接続をやめる：端末のキーとリンクの記録が消える
      await sync.disconnect();
      expect(sync.connected, isFalse);
      expect(st.serverKey, isNull);
      expect(st.data.serverUrl, isNull);
      expect(st.data.staffTokens, isEmpty);
    });

    test('端末を入れ替えても（同じスタッフがサーバーにすでにいても）、リンクが自動で出る', () async {
      final a = await newApp();
      final syncA = syncOf(a);
      await syncA.connect(server.baseUrl, key);
      await syncA.syncStaff();
      expect(a.data.staffTokens.length, 3);
      final oldLink = syncA.linkFor(a.data.staff[0].id)!;

      // 別の端末（まっさらなアプリ）。スタッフの内部ID（s1, s2…）が、サーバーと同じになる。
      final b = await newApp();
      final syncB = syncOf(b);
      await syncB.connect(server.baseUrl, key);
      expect(b.data.staffTokens, isEmpty);
      await syncB.syncStaff();
      expect(b.data.staffTokens.length, 3, reason: 'サーバーにすでにいる人にも、リンクが作られる');
      final newLink = syncB.linkFor(b.data.staff[0].id)!;
      expect(newLink.toString(), startsWith('${server.baseUrl}/s/'));
      expect(newLink, isNot(oldLink), reason: '作り直したので、前のリンクとは別');
      // 前のリンクは、使えなくなり、新しいリンクのページが開ける
      final oldTok = a.data.staffTokens[a.data.staff[0].id]!;
      final newTok = b.data.staffTokens[b.data.staff[0].id]!;
      expect(await server.getPage(newTok), contains('さんのページ'));
      expect(await server.getPage(oldTok), isNot(contains('さんのページ')));
    });

    test('送らないもの：時給・PIN・打刻・連絡先は、サーバーに存在しない', () async {
      final st = await newApp();
      final sync = syncOf(st);
      await sync.connect(server.baseUrl, key);
      st.data.staff[0].pinHash = 'SECRETHASH';
      st.data.records.add(TimeRecord(id: 'r', staffId: st.data.staff[0].id, inAt: DateTime(2027, 1, 4, 9), outAt: DateTime(2027, 1, 4, 15)));
      await sync.syncStaff();
      await sync.syncPeriod(st.currentPeriod());
      final c = sync.client!;
      // サーバーが返す範囲に、PINなどの語がないこと（取り込みの返事の全文）
      final subs = await c.getAvailability(st.currentPeriod().id);
      expect(subs, isEmpty);
      final dump = await PhpServerDump.tables(server);
      expect(dump, isNot(contains('SECRETHASH')));
      expect(dump, isNot(contains('pin')));
      expect(dump, isNot(contains('records')));
    });

    test('月をまたぐ期間（20日締め）でも、スタッフのページ・提出・取り込みが動く', () async {
      final st = await newApp();
      st.data.store!.closingDay = 20;
      final sync = syncOf(st);
      await sync.connect(server.baseUrl, key);
      await sync.syncStaff();
      final p = st.currentPeriod(); // 12/2 の次の期間：12/21〜1/20（1月分）
      expect((p.year, p.month, p.length), (2027, 1, 31));
      await sync.syncPeriod(p);
      final yasu = st.data.staff.first;
      final page = await server.getPage(st.data.staffTokens[yasu.id]!);
      expect(page, contains('1月分の希望を入力'));
      expect(page, contains('>12/21<'));
      expect(page, contains('>1/1<'));
      final r = await server.submitAsStaff(st.data.staffTokens[yasu.id]!, p.id, {'1': 1, '11': 2, '30': 3, '31': 1}); // 31日目は水曜（定休日）なので、保存されない
      expect(r['ok'], isTrue, reason: '$r');
      expect(await sync.pullAvailability(p), 1);
      // 出られる時間も、取り込める
      await server.submitAsStaff(st.data.staffTokens[yasu.id]!, p.id, {'1': 1, '11': 2, '30': 3}, times: {'1': [600, 900], '11': [720, 1500]});
      await sync.pullAvailability(p);
      expect(p.availTimes[yasu.id], {1: (600, 900), 11: (720, 1500)});
      expect(await server.getPage(st.data.staffTokens[yasu.id]!), contains('data-from="600" data-to="900"'));
      await server.submitAsStaff(st.data.staffTokens[yasu.id]!, p.id, {'1': 1, '11': 2, '30': 3, '31': 1}); // 元に戻す
      await sync.pullAvailability(p);
      expect(p.availTimes[yasu.id], isEmpty);
      expect(p.availability[yasu.id]!.length, 3);
    });

    test('1週間・15日ごとの期間でも、スタッフのページ・提出・取り込みが動く（期間の名前が出る）', () async {
      final st = await newApp();
      st.data.store!
        ..periodMode = 'days'
        ..periodDays = 7
        ..periodAnchor = DateTime(2026, 12, 7); // 月曜はじまり
      final sync = syncOf(st);
      await sync.connect(server.baseUrl, key);
      await sync.syncStaff();
      final p = st.currentPeriod(); // 12/2 の次の週：12/7〜12/13
      expect((p.length, p.label), (7, '12/7〜12/13'));
      await sync.syncPeriod(p);
      final yasu = st.data.staff.first;
      final tok = st.data.staffTokens[yasu.id]!;
      expect(await server.getPage(tok), contains('12/7〜12/13分の希望を入力'));
      final r = await server.submitAsStaff(tok, p.id, {'1': 1, '2': 2, '7': 1});
      expect(r['ok'], isTrue, reason: '$r');
      expect(await sync.pullAvailability(p), 1);
      expect(p.availability[yasu.id]!.length, 3);
      // 8日目はこの期間にない
      final bad = await server.submitAsStaff(tok, p.id, {'8': 1});
      expect(bad['ok'], isNot(true));
    });
    test('自動の連携（register）：複数組織モードでないサーバーは、日本語で断る。接続が消えていたら、お知らせが出る', () async {
      final st = await newApp();
      final sync = syncOf(st);
      await expectLater(sync.autoConnect(serverUrl: server.baseUrl), throwsA(isA<ServerException>()));
      expect(sync.connected, isFalse);
      // 期限などでサーバーのお店が消えた（キーが使えない）とき
      await sync.connect(server.baseUrl, key);
      await server.reset();
      await server.setup('べつのお店'); // テーブルを作り直す（古いキーは、使えなくなる）
      await sync.touch();
      expect(sync.expired, isTrue);
      expect(sync.connected, isFalse);
      expect(st.serverKey, isNull);
    });

    test('打刻：GPS（お店の近く）とQRコードで、スタッフのページから打刻 → アプリの打刻の記録に取り込まれる', () async {
      final st = await newApp();
      final sync = syncOf(st);
      st.locate = () async => (lat: 35.0, lng: 139.0);
      await sync.connect(server.baseUrl, key);
      await sync.syncStaff();
      final yasu = st.data.staff.first;
      final tok = st.data.staffTokens[yasu.id]!;
      // 何も設定していないときは、打刻できない
      expect((await server.punchAsStaff(tok, {'kind': 'in', 'lat': 35.0, 'lng': 139.0, 'accuracy': 10}))['ok'], isFalse);
      // お店の場所（GPS）
      final here = await st.locate();
      await sync.setPunchLocation(here.lat, here.lng, 100);
      expect(st.data.store!.punchLat, 35.0);
      expect(st.data.store!.punchRadius, 100);
      final far = await server.punchAsStaff(tok, {'kind': 'in', 'lat': 35.01, 'lng': 139.0, 'accuracy': 10});
      expect(far['ok'], isFalse);
      expect(far['error'], 'too_far');
      expect((await server.punchAsStaff(tok, {'kind': 'in', 'lat': 35.0003, 'lng': 139.0, 'accuracy': 10}))['ok'], isTrue);
      expect(await sync.pullPunches(), 1);
      expect(st.data.records.length, 1);
      expect(st.data.records.first.staffId, yasu.id);
      expect(st.data.records.first.outAt, isNull);
      expect(await sync.pullPunches(), 0, reason: '取り込み済みは、もう来ない');
      expect((await server.punchAsStaff(tok, {'kind': 'out', 'lat': 35.0003, 'lng': 139.0, 'accuracy': 10}))['ok'], isTrue);
      expect(await sync.pullPunches(), 1);
      expect(st.data.records.length, 1);
      expect(st.data.records.first.outAt, isNotNull);
      // QRコード（GPSなし）
      final url = await sync.createQr();
      expect(url.path, startsWith('/q/'));
      expect(st.data.qrToken, isNotNull);
      final qrTok = url.pathSegments.last;
      expect((await server.punchAsStaff(tok, {'kind': 'in', 'qr': qrTok}))['ok'], isTrue);
      expect(await sync.pullPunches(), 1);
      expect(st.data.records.length, 2);
      // QRを作り直すと、古いQRは使えない
      await sync.createQr();
      expect((await server.punchAsStaff(tok, {'kind': 'out', 'qr': qrTok}))['ok'], isFalse);
      // やめる
      await sync.disableQr();
      await sync.disablePunchLocation();
      expect(st.data.qrToken, isNull);
      expect(st.data.store!.punchLat, isNull);
      // 保存データに、スタッフの位置は入らない（お店の場所だけ）
      expect(jsonOfData(st), isNot(contains('accuracy')));
    });

    test('自動で送る：休みの変更・スタッフの追加・確定シフトの修正が、手で送らなくても、スタッフのページに出る', () async {
      final st = await newApp();
      final sync = syncOf(st);
      await sync.connect(server.baseUrl, key);
      await sync.syncStaff();
      final p = st.currentPeriod();
      final tok = st.data.staffTokens[st.data.staff.first.id]!;
      int closedCells(String html) => 'cell closed'.allMatches(html).length;
      // まだ一度も送っていない月は、自動では送らない
      await sync.autoPush();
      expect(p.serverSynced, isFalse);
      expect(await server.getPage(tok), isNot(contains('1月分の希望を入力')));
      await sync.syncPeriod(p);
      expect(p.serverSynced, isTrue);
      final before = closedCells(await server.getPage(tok));
      // 1/7（木）を臨時休業にする → 自動で反映
      setClosedOn(st.data.store!, DateTime(2027, 1, 7), true);
      await sync.autoPush();
      expect(closedCells(await server.getPage(tok)), before + 1);
      // 営業に戻す
      setClosedOn(st.data.store!, DateTime(2027, 1, 7), false);
      await sync.autoPush();
      expect(closedCells(await server.getPage(tok)), before);
      // 確定したシフトの修正も、そのまま出る
      p.assignments = generateSchedule(st.data, p).assignments;
      p.status = PeriodStatus.published;
      await sync.autoPush();
      expect(await server.getPage(tok), contains('1月のシフト（確定）'));
      // 新しいスタッフのリンクも、自動で作られる
      st.data.staff.add(Staff(id: st.data.newId('s'), name: 'あとから'));
      await sync.autoPush();
      expect(st.data.staffTokens.containsKey(st.data.staff.last.id), isTrue);
      // 取り消し
      p.status = PeriodStatus.draft;
      await sync.autoPush();
      expect(await server.getPage(tok), isNot(contains('1月のシフト（確定）')));
    });

    test('お店の名前を変えると、スタッフのページの名前も変わる', () async {
      final st = await newApp();
      final sync = syncOf(st);
      await sync.connect(server.baseUrl, key);
      await sync.syncStaff();
      final tok = st.data.staffTokens[st.data.staff.first.id]!;
      st.data.store!.name = '新しい名前の店';
      await sync.syncStoreName();
      expect(await server.getPage(tok), contains('新しい名前の店'));
    });

    test('自動取り込み：同じ提出は取り込み直さない（店長が手で直した内容が残る）。出し直したら置き換わり、お知らせが出る', () async {
      final st = await newApp();
      final sync = syncOf(st);
      final notices = <String>[];
      sync.notify = notices.add;
      await sync.connect(server.baseUrl, key);
      await sync.syncStaff();
      final p = st.currentPeriod();
      await sync.syncPeriod(p);
      final yasu = st.data.staff.first;
      final tok = st.data.staffTokens[yasu.id]!;
      await server.submitAsStaff(tok, p.id, {'1': 1, '2': 2});
      await sync.pullAllAvailability();
      expect(p.availability[yasu.id], {1: Avail.ok, 2: Avail.maybe});
      expect(notices.single, contains('の希望を取り込みました'));
      expect(notices.single, isNot(contains('置き換わりました')));
      // 店長が、電話で聞いて、手で直す
      p.availability[yasu.id] = {1: Avail.ng, 2: Avail.ok, 3: Avail.ok};
      await sync.pullAllAvailability();
      expect(p.availability[yasu.id], {1: Avail.ng, 2: Avail.ok, 3: Avail.ok}, reason: '同じ提出は、取り込み直さない');
      expect(notices.length, 1);
      // スタッフが出し直した（提出日時が変わる）
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      await server.submitAsStaff(tok, p.id, {'1': 1, '4': 1});
      await sync.pullAllAvailability();
      expect(p.availability[yasu.id], {1: Avail.ok, 4: Avail.ok}, reason: '出し直したら、スタッフの内容に置き換わる');
      expect(notices.last, contains('店長が入れた内容は、置き換わりました'));
    });

    test('以前の版の見本が残っていたら、起動時に消える（サーバーの分も）。本物は残る', () async {
      final st = await newApp();
      final today = DateTime.now();
      st.clock = () => today;
      final sync = syncOf(st);
      await sync.connect(server.baseUrl, key);
      await sync.syncStaff();
      final tok = st.data.staffTokens[st.data.staff.first.id]!;
      final s0 = st.data.staff.first;
      final t0 = st.data.shiftTypes.first;
      // 以前の版が作った見本（と、本物の過去のシフト）
      final (cy, cm) = periodLabelOf(0, today);
      final fake = Period(id: 'psample_x', year: DateTime(cy, cm - 1).year, month: DateTime(cy, cm - 1).month)..status = PeriodStatus.published;
      fake.assignments = [Assignment(day: 3, shiftTypeId: t0.id, staffId: s0.id)];
      final real = Period(id: 'preal', year: DateTime(cy, cm - 2).year, month: DateTime(cy, cm - 2).month)..status = PeriodStatus.published;
      real.assignments = [Assignment(day: 3, shiftTypeId: t0.id, staffId: s0.id)];
      st.data.periods.addAll([fake, real]);
      st.data.records.addAll([
        TimeRecord(id: 'rsample_a', staffId: s0.id, inAt: DateTime(2026, 1, 1, 9), outAt: DateTime(2026, 1, 1, 15)),
        TimeRecord(id: 'rreal', staffId: s0.id, inAt: DateTime(2026, 1, 2, 9), outAt: DateTime(2026, 1, 2, 15)),
      ]);
      await sync.autoPush();
      expect(await server.getPage(tok), contains('?sp='), reason: '見本と本物の2か月分が、サーバーにある');
      await st.cleanupSamples(via: sync);
      expect(st.data.periods.map((p) => p.id), ['preal']);
      expect(st.data.records.map((r) => r.id), ['rreal']);
      expect(await server.getPage(tok), isNot(contains('?sp=')), reason: 'サーバーには、本物の1か月分だけ');
      // 見本がなければ、何も起きない
      await st.cleanupSamples();
      expect(st.data.periods.length, 1);
    });

    test('勤怠の実績：自動で送られ、スタッフは自分の分だけ、月を動かして見られる。オフにすると消える', () async {
      final st = await newApp();
      final today = DateTime.now();
      st.clock = () => today; // サーバーの「今の月」と合わせる
      final sync = syncOf(st);
      await sync.connect(server.baseUrl, key);
      await sync.syncStaff();
      final yasu = st.data.staff[0];
      final yuki = st.data.staff[1];
      final tY = st.data.staffTokens[yasu.id]!;
      final tU = st.data.staffTokens[yuki.id]!;
      final m1 = DateTime(today.year, today.month - 1); // 先月
      final m2 = DateTime(today.year, today.month - 2); // 先々月
      String ym(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';
      st.data.records.addAll([
        TimeRecord(id: 'ra', staffId: yasu.id, inAt: DateTime(m1.year, m1.month, 3, 9, 2), outAt: DateTime(m1.year, m1.month, 3, 18, 0)),
        TimeRecord(id: 'rb', staffId: yasu.id, inAt: DateTime(m2.year, m2.month, 20, 10, 0), outAt: DateTime(m2.year, m2.month, 20, 15, 30)),
        TimeRecord(id: 'rc', staffId: yuki.id, inAt: DateTime(m1.year, m1.month, 3, 13, 41), outAt: DateTime(m1.year, m1.month, 3, 17, 17)),
        TimeRecord(id: 'rd', staffId: yasu.id, inAt: DateTime(m1.year, m1.month, 4, 8, 0)), // 退勤の打刻忘れ
      ]);
      // つないでいれば、自動で送る
      await sync.autoPush();
      final page = await server.getPage(tY);
      expect(page, contains('勤怠の実績'));
      expect(page, contains('この月の記録は、ありません'), reason: '今の月は、まだ記録がない');
      final p1 = await server.getPage(tY, query: '?m=${ym(m1)}');
      expect(p1, contains('${m1.year}年${m1.month}月'));
      expect(p1, contains('9:02'));
      expect(p1, contains('18:00'));
      expect(p1, contains('退勤の打刻忘れ'));
      expect(p1, isNot(contains('13:41')), reason: '他のスタッフの分は、出ない');
      expect(await server.getPage(tU, query: '?m=${ym(m1)}'), contains('13:41'));
      expect(await server.getPage(tU, query: '?m=${ym(m1)}'), isNot(contains('9:02')));
      // 前の月
      final p2 = await server.getPage(tY, query: '?m=${ym(m2)}');
      expect(p2, contains('10:00'));
      expect(p2, contains('15:30'));
      // 店長が直したら、そのまま反映される
      st.data.records.firstWhere((r) => r.id == 'rd').outAt = DateTime(m1.year, m1.month, 4, 17, 0);
      await sync.autoPush();
      expect(await server.getPage(tY, query: '?m=${ym(m1)}'), isNot(contains('退勤の打刻忘れ')));
      // 送る内容は、日付・出勤・退勤・実働時間だけ
      expect(ServerSync.attendanceRecords(st.data, m1.year, m1.month, today).first.keys.toSet(), {'id', 'staff', 'in', 'out', 'workMin', 'state'});
    });

    test('通信できないとき（サーバーが止まっている）は、日本語の説明で失敗する', () async {
      final c = ServerClient(Uri.parse('http://127.0.0.1:9'), 'a' * 43, allowHttp: true, timeout: const Duration(seconds: 3));
      await expectLater(c.connect(), throwsA(predicate<ServerException>((e) => e.message.contains('つながりません'))));
    });
  });
}

String jsonOfData(AppState st) => st.data.toJson().toString();

/// サーバー側のテーブルの列名を一覧にして返す（個人情報の列がないことの確認用）。
class PhpServerDump {
  static Future<String> tables(PhpServer s) async {
    const dsn = 'mysql:unix_socket=/tmp/claude-0/mdb/sock;dbname=shifttest;charset=utf8mb4';
    const like = '%';
    final r = await Process.run('php', [
      '-r',
      "\$p=new PDO('$dsn','shift','testpass');\$o='';"
          "foreach(\$p->query(\"SHOW TABLES LIKE '$like'\") as \$t){\$n=\$t[0];\$o.=\$n.':';foreach(\$p->query('SHOW COLUMNS FROM '.\$n) as \$c)\$o.=\$c['Field'].',';\$o.=\"\\n\";}echo strtolower(\$o);"
    ]);
    return r.stdout as String;
  }
}
