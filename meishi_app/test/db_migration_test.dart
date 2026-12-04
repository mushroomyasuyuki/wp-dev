import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meishi_app/db.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('旧バージョン(3)のDBを開いても、名刺が消えず、グループが使える', () async {
    final dir = await Directory.systemTemp.createTemp('mig');
    final path = '${dir.path}/old.db';
    // v3の形（グループのテーブルが無い）を、そのまま作る
    final old = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 3,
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
        },
      ),
    );
    await old.insert('cards', {
      'name': '既存の名刺',
      'created_at': 1,
      'updated_at': 1,
      'image_pending': 0,
    });
    await old.close();

    final repo = await CardRepo.open(path: path); // 新しい版で開く → 4へ移行
    expect((await repo.search('')).single.name, '既存の名刺'); // 既存の名刺は、そのまま
    final g = await repo.addGroup('取引先'); // グループも使える
    final id = (await repo.search('')).single.id!;
    await repo.addCardsToGroup([id], g);
    expect((await repo.search('', groupId: g)).length, 1);
    await repo.close();
    await dir.delete(recursive: true);
  });
}
