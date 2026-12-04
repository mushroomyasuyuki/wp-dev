import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'kana.dart';
import 'models.dart';

/// 名刺テーブル（cards）1つだけのデータベース。
class CardRepo {
  CardRepo._(this._db);
  final Database _db;

  /// グループ（タブ）と、名刺との対応（1枚の名刺は、複数のグループに入れられる）。
  static Future<void> _createGroupTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS groups(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER
      )''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS card_groups(
        card_id INTEGER NOT NULL,
        group_id INTEGER NOT NULL,
        PRIMARY KEY(card_id, group_id)
      )''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_cg_group ON card_groups(group_id)',
    );
  }

  /// path を省略すると、端末の標準の場所に開く。テストでは ':memory:' などを渡せる。
  static Future<CardRepo> open({String? path}) async {
    path ??= p.join(await getDatabasesPath(), 'meishi.db');
    final db = await openDatabase(
      path,
      version: 4,
      onCreate: (db, _) async {
        await db.execute('''
        CREATE TABLE cards(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT, name_kana TEXT, company TEXT, company_kana TEXT DEFAULT '', department TEXT, title TEXT,
          phone TEXT, mobile TEXT, fax TEXT, email TEXT, address TEXT, url TEXT,
          memo TEXT, raw_text TEXT, image_uri TEXT, thumb_path TEXT,
          image_pending INTEGER, contact_registered INTEGER DEFAULT 0,
          created_at INTEGER, updated_at INTEGER
        )''');
        await _createGroupTables(db);
      },
      onUpgrade: (db, oldVersion, _) async {
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE cards ADD COLUMN contact_registered INTEGER DEFAULT 0',
          );
        }
        if (oldVersion < 3) {
          await db.execute(
            "ALTER TABLE cards ADD COLUMN company_kana TEXT DEFAULT ''",
          );
        }
        if (oldVersion < 4) {
          await _createGroupTables(db);
        }
      },
    );
    return CardRepo._(db);
  }

  Future<void> close() => _db.close();

  Future<int> count() async =>
      Sqflite.firstIntValue(await _db.rawQuery('SELECT COUNT(*) FROM cards')) ??
      0;

  /// 氏名・よみ・会社名・メモ・読み取った全文の部分一致で検索。
  /// from以上・to未満の登録日時で絞り込める。
  Future<List<BizCard>> search(
    String q, {
    DateTime? from,
    DateTime? to,
    int? groupId,
  }) async {
    q = q.trim();
    final where = <String>[];
    final args = <Object?>[];
    if (q.isNotEmpty) {
      // ?2 はひらがなにそろえた検索語。「ヤマダ」で「やまだ」を、「やまだ」で「ヤマダ」を見つけられる
      where.add(
        '(name LIKE ?1 OR name_kana LIKE ?1 OR name_kana LIKE ?2 OR company LIKE ?1 OR company_kana LIKE ?1 OR company_kana LIKE ?2 OR memo LIKE ?1 OR raw_text LIKE ?1)',
      );
      args.add('%$q%');
      args.add('%${toHiragana(q)}%');
    }
    if (from != null) {
      where.add('created_at >= ?${args.length + 1}');
      args.add(from.millisecondsSinceEpoch);
    }
    if (to != null) {
      where.add('created_at < ?${args.length + 1}');
      args.add(to.millisecondsSinceEpoch);
    }
    if (groupId != null) {
      where.add(
        'id IN (SELECT card_id FROM card_groups WHERE group_id = ?${args.length + 1})',
      );
      args.add(groupId);
    }
    final rows = await _db.query(
      'cards',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'created_at DESC',
    );
    return rows.map(BizCard.fromMap).toList();
  }

  Future<BizCard?> get(int id) async {
    final r = await _db.query('cards', where: 'id=?', whereArgs: [id]);
    return r.isEmpty ? null : BizCard.fromMap(r.first);
  }

  Future<int> insert(BizCard c) => _db.insert('cards', c.toMap());

  Future<void> update(BizCard c) async {
    c.updatedAt = DateTime.now();
    await _db.update('cards', c.toMap(), where: 'id=?', whereArgs: [c.id]);
  }

  /// 名刺を削除する。アプリ内の表示用画像は、removeLocalImage が true のときだけ消す。
  /// 外部ストレージに保存済みの画像ファイルは消さない。
  Future<void> delete(int id, {bool removeLocalImage = false}) async {
    final c = await get(id);
    await _db.delete('card_groups', where: 'card_id=?', whereArgs: [id]);
    await _db.delete('cards', where: 'id=?', whereArgs: [id]);
    if (c == null) return;
    if (removeLocalImage) await _removeFile(c.thumbPath);
    // 外部に移せていない一時保存の画像は、名刺と一緒に消す（他に使い道がないため）
    if (c.imagePending) await _removeFile(c.imageUri);
  }

  Future<void> _removeFile(String path) async {
    if (path.isEmpty) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  Directory? _thumbDirCache;
  Future<Directory> _thumbDir() async => _thumbDirCache ??= Directory(
    '${(await getApplicationSupportDirectory()).path}/thumbs',
  );

  /// アプリ内の画像の枚数と合計サイズ（バイト）。
  Future<({int count, int bytes})> thumbsInfo() async {
    final dir = await _thumbDir();
    if (!await dir.exists()) return (count: 0, bytes: 0);
    var n = 0, bytes = 0;
    await for (final e in dir.list()) {
      if (e is File) {
        n++;
        bytes += await e.length();
      }
    }
    return (count: n, bytes: bytes);
  }

  /// アプリ内の画像をすべて削除する。名刺の文字の情報は消えない。
  Future<void> deleteAllThumbs() async {
    final dir = await _thumbDir();
    if (await dir.exists()) await dir.delete(recursive: true);
    await _db.update('cards', {'thumb_path': ''});
  }

  Future<List<BizCard>> pendingImages() async => (await _db.query(
    'cards',
    where: 'image_pending=1',
  )).map(BizCard.fromMap).toList();

  Future<List<BizCard>> all() async => (await _db.query(
    'cards',
    orderBy: 'created_at DESC',
  )).map(BizCard.fromMap).toList();

  // ---- グループ（タブ） ----
  Future<List<CardGroup>> groups() async {
    final rows = await _db.rawQuery('''
      SELECT g.id, g.name, g.sort_order,
             (SELECT COUNT(*) FROM card_groups cg WHERE cg.group_id = g.id) AS n
      FROM groups g ORDER BY g.sort_order, g.id''');
    return [
      for (final r in rows)
        CardGroup(r['id'] as int, r['name'] as String, r['n'] as int),
    ];
  }

  Future<int> addGroup(String name) async {
    final n = name.trim();
    final order =
        (Sqflite.firstIntValue(
              await _db.rawQuery('SELECT MAX(sort_order) FROM groups'),
            ) ??
            0) +
        1;
    return _db.insert('groups', {
      'name': n,
      'sort_order': order,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> renameGroup(int id, String name) => _db.update(
    'groups',
    {'name': name.trim()},
    where: 'id=?',
    whereArgs: [id],
  );

  /// グループを消す。入っていた名刺は消さない（対応だけ消す）。
  Future<void> deleteGroup(int id) async {
    await _db.delete('card_groups', where: 'group_id=?', whereArgs: [id]);
    await _db.delete('groups', where: 'id=?', whereArgs: [id]);
  }

  Future<Set<int>> groupIdsOf(int cardId) async => {
    for (final r in await _db.query(
      'card_groups',
      where: 'card_id=?',
      whereArgs: [cardId],
    ))
      r['group_id'] as int,
  };

  /// 名刺のグループを、ids にそろえる（複数可）。
  Future<void> setGroups(int cardId, Set<int> ids) async {
    await _db.transaction((t) async {
      await t.delete('card_groups', where: 'card_id=?', whereArgs: [cardId]);
      for (final g in ids) {
        await t.insert('card_groups', {'card_id': cardId, 'group_id': g});
      }
    });
  }

  /// 選んだ複数の名刺に、グループを足す／外す（まとめて操作）。
  Future<void> addCardsToGroup(Iterable<int> cardIds, int groupId) async {
    await _db.transaction((t) async {
      for (final c in cardIds) {
        await t.insert('card_groups', {
          'card_id': c,
          'group_id': groupId,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
  }

  Future<void> removeCardsFromGroup(Iterable<int> cardIds, int groupId) async {
    await _db.transaction((t) async {
      for (final c in cardIds) {
        await t.delete(
          'card_groups',
          where: 'card_id=? AND group_id=?',
          whereArgs: [c, groupId],
        );
      }
    });
  }

  /// 名刺ごとのグループ名（CSV書き出し用）。
  Future<Map<int, List<String>>> groupNamesByCard() async {
    final rows = await _db.rawQuery('''
      SELECT cg.card_id AS cid, g.name AS name
      FROM card_groups cg JOIN groups g ON g.id = cg.group_id
      ORDER BY g.sort_order, g.id''');
    final out = <int, List<String>>{};
    for (final r in rows) {
      (out[r['cid'] as int] ??= []).add(r['name'] as String);
    }
    return out;
  }

  /// 名前でグループを探し、なければ作る（CSV取り込み用）。
  Future<int> groupIdByName(String name) async {
    final n = name.trim();
    final r = await _db.query(
      'groups',
      where: 'name=?',
      whereArgs: [n],
      limit: 1,
    );
    if (r.isNotEmpty) return r.first['id'] as int;
    return addGroup(n);
  }
}

class CardGroup {
  final int id;
  final String name;
  final int count;
  const CardGroup(this.id, this.name, this.count);
}
