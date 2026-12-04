import 'package:flutter_test/flutter_test.dart';
import 'package:meishi_app/db.dart';
import 'package:meishi_app/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late CardRepo repo;
  // :memory: は、閉じるまで同じDBを共有するので、テストごとに閉じて、新しいDBにする
  setUp(() async => repo = await CardRepo.open(path: inMemoryDatabasePath));
  tearDown(() async => repo.close());

  Future<int> add(String name, {String company = ''}) =>
      repo.insert(BizCard(name: name, company: company));

  test('グループを作って、名刺を入れて、そのグループだけに絞り込める', () async {
    final a = await add('山田'), b = await add('佐藤'), c = await add('鈴木');
    final work = await repo.addGroup('取引先');
    await repo.addCardsToGroup([a, b], work);
    final r = await repo.search('', groupId: work);
    expect(r.map((e) => e.name).toSet(), {'山田', '佐藤'});
    expect((await repo.search('')).length, 3); // 「すべて」には3枚
    expect(c, isNonZero);
  });

  test('1枚の名刺を、複数のグループに入れられる', () async {
    final a = await add('山田');
    final g1 = await repo.addGroup('取引先'), g2 = await repo.addGroup('友人');
    await repo.setGroups(a, {g1, g2});
    expect(await repo.groupIdsOf(a), {g1, g2});
    expect((await repo.search('', groupId: g1)).length, 1);
    expect((await repo.search('', groupId: g2)).length, 1);
    final gs = await repo.groups();
    expect(gs.map((g) => g.count).toList(), [1, 1]);
  });

  test('検索語・グループを重ねて絞り込める', () async {
    final a = await add('山田太郎'), b = await add('山田花子'), c = await add('佐藤');
    final g = await repo.addGroup('友人');
    await repo.addCardsToGroup([a, c], g);
    final r = await repo.search('山田', groupId: g);
    expect(r.single.name, '山田太郎');
    expect(b, isNonZero);
  });

  test('グループを消しても、名刺は消えない', () async {
    final a = await add('山田');
    final g = await repo.addGroup('取引先');
    await repo.addCardsToGroup([a], g);
    await repo.deleteGroup(g);
    expect((await repo.search('')).length, 1);
    expect(await repo.groups(), isEmpty);
    expect(await repo.groupIdsOf(a), isEmpty);
  });

  test('名刺を消すと、グループとの対応も消える（グループは残る）', () async {
    final a = await add('山田');
    final g = await repo.addGroup('取引先');
    await repo.addCardsToGroup([a], g);
    await repo.delete(a);
    final gs = await repo.groups();
    expect(gs.single.count, 0);
    expect((await repo.search('', groupId: g)), isEmpty);
  });

  test('グループから外す／まとめて追加／同じ名刺を二重に入れない', () async {
    final a = await add('山田'), b = await add('佐藤');
    final g = await repo.addGroup('友人');
    await repo.addCardsToGroup([a, b], g);
    await repo.addCardsToGroup([a], g); // 二重に入れても1件のまま
    expect((await repo.groups()).single.count, 2);
    await repo.removeCardsFromGroup([a], g);
    expect((await repo.search('', groupId: g)).single.name, '佐藤');
  });

  test('名前の変更・CSV用のグループ名・名前で探して作る', () async {
    final a = await add('山田');
    final g = await repo.addGroup('取引先');
    await repo.renameGroup(g, '顧客');
    await repo.addCardsToGroup([a], g);
    expect((await repo.groupNamesByCard())[a], ['顧客']);
    expect(await repo.groupIdByName('顧客'), g); // 既存
    final n = await repo.groupIdByName('新規'); // なければ作る
    expect(n, isNot(g));
    expect((await repo.groups()).length, 2);
  });
}
