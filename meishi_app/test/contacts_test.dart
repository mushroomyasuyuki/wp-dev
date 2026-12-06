import 'package:flutter_test/flutter_test.dart';
import 'package:meishi_app/contacts.dart';
import 'package:meishi_app/auto_kana.dart';
import 'package:meishi_app/models.dart';

void main() {
  test('氏名を姓と名に分ける', () {
    expect(splitName('若崎 義和'), (family: '若崎', given: '義和'));
    expect(splitName('若崎　義和'), (family: '若崎', given: '義和'));
    expect(splitName('若崎義和'), (family: '若崎', given: '義和')); // 4文字は2+2
    expect(splitName('山田太郎'), (family: '山田', given: '太郎'));
    expect(splitName('佐藤花'), (family: '佐藤', given: '花')); // 3文字は2+1
    expect(splitName('Taro Yamada'), (family: 'Yamada', given: 'Taro'));
    expect(splitName('鈴木'), (family: '鈴', given: '木'));
  });

  test('電話帳に、姓・名と会社名のよみがなを渡す', () {
    final c = bizToContact(
      BizCard(
        name: '山田 太郎',
        nameKana: 'やまだ たろう',
        company: '株式会社サンプル',
        companyKana: 'さんぷる',
      ),
    );
    expect(c.name?.phoneticLast, 'やまだ');
    expect(c.name?.phoneticFirst, 'たろう');
    expect(c.organizations.first.phoneticName, 'さんぷる');
    final i = bizToContact(
      BizCard(name: '山田 太郎', nameKana: 'やまだ たろう'),
      forIntent: true,
    );
    expect(i.name?.phoneticLast, 'やまだ');
    expect(i.name?.phoneticFirst, 'たろう');
  });

  test('空白のないよみがな(古い版)は、姓と名に区切り直す', () async {
    kanaConverter = (t) async => {'髙': '', '高橋': 'たかはし', '祐輔': 'ゆうすけ'}[t] ?? '';
    final c = BizCard(name: '髙橋 祐輔', nameKana: 'たかはしゆうすけ');
    expect(await prepareKana(c), isTrue);
    expect(c.nameKana, 'たかはし ゆうすけ');
    // 手で直した値は崩さない
    final d = BizCard(name: '髙橋 祐輔', nameKana: 'たかばし ゆうすけ');
    await prepareKana(d);
    expect(d.nameKana, 'たかばし ゆうすけ');
  });
}
