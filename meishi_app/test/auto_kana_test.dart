import 'package:flutter_test/flutter_test.dart';
import 'package:meishi_app/auto_kana.dart';

/// 端末の辞書の代わりの偽物。決まった読みだけを返す（辞書そのものの精度は、ここでは測らない）。
Future<String> fake(String t) async {
  const dict = {
    '山田': 'ヤマダ', '太郎': 'タロウ', '若崎': 'ワカザキ', '義和': 'ヨシカズ',
    'サンプル商事': 'サンプルショウジ', 'ルームズカンパニー': 'ルームズカンパニー',
    '日本名刺協会': 'ニホンメイシキョウカイ', '山田商店': 'ヤマダショウテン',
    'Sample': 'Sample', // 英字は読みにならない
  };
  return dict[t] ?? t; // 辞書にないものは、そのまま返る（読めなかった扱い）
}

void main() {
  group('読みの整形', () {
    test('カタカナをひらがなに。漢字・英数字・記号・空白は読みに入れない', () {
      expect(cleanReading('ヤマダ'), 'やまだ');
      expect(cleanReading('ヤマダ 太郎1-2'), 'やまだ');
      expect(cleanReading('ルーム'), 'るーむ'); // 長音符は残す
      expect(cleanReading('Sample'), '');
    });
  });

  group('氏名', () {
    test('姓と名を、つなげて読む', () async {
      expect(await readingOfName('山田 太郎', convert: fake), 'やまだ たろう');
      expect(await readingOfName('山田　太郎', convert: fake), 'やまだ たろう'); // 全角空白
      expect(await readingOfName('若崎 義和', convert: fake), 'わかざき よしかず');
    });
    test('空白がなくても、渡された文字をそのまま読む', () async {
      expect(await readingOfName('山田', convert: fake), 'やまだ');
    });
    test('一部だけ読めたとき（推測して入れる）: 読めた部分は使い、読めない漢字は落とす', () async {
      expect(await readingOfName('山田 謎斗', convert: fake), 'やまだ');
    });
    test('空・読めないだけなら、空', () async {
      expect(await readingOfName('', convert: fake), '');
      expect(await readingOfName('   ', convert: fake), '');
      expect(await readingOfName('謎斗', convert: fake), '');
    });
  });

  group('会社名', () {
    test('法人格（株式会社など）は、読みに入れない', () async {
      expect(await readingOfCompany('株式会社サンプル商事', convert: fake), 'さんぷるしょうじ');
      expect(await readingOfCompany('サンプル商事株式会社', convert: fake), 'さんぷるしょうじ');
      expect(await readingOfCompany('(株)山田商店', convert: fake), 'やまだしょうてん');
      expect(
        await readingOfCompany('株式会社ルームズカンパニー', convert: fake),
        'るーむずかんぱにー',
      );
      expect(
        await readingOfCompany('一般社団法人日本名刺協会', convert: fake),
        'にほんめいしきょうかい',
      );
    });
    test('法人格だけ・空は、空', () async {
      expect(await readingOfCompany('株式会社', convert: fake), '');
      expect(await readingOfCompany('', convert: fake), '');
    });
    test('英字の会社名は、読みにならない（空）', () async {
      expect(await readingOfCompany('Sample Inc.', convert: fake), '');
    });
  });

  test('変換が失敗して空を返しても、止まらない', () async {
    Future<String> broken(String t) async => '';
    expect(await readingOfName('山田 太郎', convert: broken), '');
    expect(await readingOfCompany('株式会社サンプル商事', convert: broken), '');
  });

  test('異体字（髙橋）は、読める字に直してから変換する', () async {
    expect(
      await readingOfName(
        '髙橋 祐輔',
        convert: (s) async => s == '高橋' ? 'たかはし' : (s == '祐輔' ? 'ゆうすけ' : ''),
      ),
      'たかはし ゆうすけ',
    );
  });

  test('「太郎」「次郎」などは、辞書の1字ずつの誤読を避けて読む', () async {
    final kana = RegExp(r'^[ぁ-ゖー]+$');
    Future<String> fake(String t) async {
      if (kana.hasMatch(t)) return t;
      return {'山田': 'やまだ', '太': 'ふとし', '郎': 'ろう', '次': 'つぎ'}[t] ?? '';
    }

    expect(await readingOfName('山田 太郎', convert: fake), 'やまだ たろう');
    expect(await readingOfName('山田 次郎', convert: fake), 'やまだ じろう');
  });
}
