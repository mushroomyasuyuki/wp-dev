import 'package:flutter_test/flutter_test.dart';
import 'package:meishi_app/auto_kana.dart';
import 'package:meishi_app/contacts.dart';
import 'package:meishi_app/kana.dart';
import 'package:meishi_app/lang.dart';
import 'package:meishi_app/models.dart';

void main() {
  tearDown(() => appLang.debugSetJa(true));

  test('tr は表示中の言語の文字を返す', () {
    appLang.debugSetJa(true);
    expect(tr('保存', 'Save'), '保存');
    expect(appName, '名刺まるっと');
    appLang.debugSetJa(false);
    expect(tr('保存', 'Save'), 'Save');
    expect(appName, 'Marutto');
  });

  test('端末の言語が日本語のときだけ日本語にする', () {
    expect(AppLang.deviceIsJa(['ja']), isTrue);
    expect(AppLang.deviceIsJa(['en', 'ja']), isFalse);
    expect(AppLang.deviceIsJa(['fr']), isFalse);
    expect(AppLang.deviceIsJa([]), isFalse);
  });

  test('英字だけの名前には、よみがなを付けない', () async {
    appLang.debugSetJa(true);
    final c = BizCard(name: 'John Smith', company: 'Acme Inc.');
    expect(await fillKana(c), isFalse);
    expect(c.nameKana, '');
    expect(c.companyKana, '');
  });

  test('英語の表示では、よみがなを自動で付けない', () async {
    appLang.debugSetJa(false);
    final c = BizCard(name: '山田 太郎');
    expect(await fillKana(c), isFalse);
    expect(c.nameKana, '');
  });

  test('英字の名前は「名 姓」の順で電話帳に渡す', () {
    final c = BizCard(name: 'John Smith');
    expect(bizToContact(c, forIntent: true).name!.first, 'John Smith');
    final j = BizCard(name: '山田 太郎', nameKana: 'やまだ たろう');
    expect(bizToContact(j, forIntent: true).name!.first, '山田 太郎');
  });

  test('英語の表示では、よみがなを電話帳に入れない', () {
    appLang.debugSetJa(false);
    final j = BizCard(
      name: '山田 太郎',
      nameKana: 'やまだ たろう',
      company: 'A社',
      companyKana: 'えーしゃ',
    );
    final ct = bizToContact(j);
    expect(ct.name!.phoneticLast, isNull);
    expect(ct.organizations.first.phoneticName, isNull);
  });

  test('英語の索引（A〜Z）と並べ替え', () {
    expect(alphaRow(BizCard(name: 'john smith')), 'J');
    expect(alphaRow(BizCard(name: '山田')), rowOther);
    expect(alphaRow(BizCard(company: 'Ａｃｍｅ'), company: true), 'A');
    final list = [
      BizCard(name: 'bob'),
      BizCard(name: ''),
      BizCard(name: 'Alice'),
    ];
    list.sort(compareAlpha);
    expect(list.map((c) => c.name).toList(), ['Alice', 'bob', '']);
  });
}
