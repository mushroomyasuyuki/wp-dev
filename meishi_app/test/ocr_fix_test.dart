import 'package:flutter_test/flutter_test.dart';
import 'package:meishi_app/ocr_fix.dart';
import 'package:meishi_app/parser.dart';

void main() {
  group('長音符', () {
    test('カタカナの間のハイフンを長音符に戻す', () {
      expect(fixLongVowel('ル-ムズカンパニ-'), 'ルームズカンパニー');
      expect(fixLongVowel('スーパ-マーケット'), 'スーパーマーケット');
      expect(fixLongVowel('メ-ル'), 'メール');
    });
    test('電話番号や住所の数字のハイフンは触らない', () {
      expect(fixLongVowel('03-1234-5678'), '03-1234-5678');
      expect(fixLongVowel('千代田1-1-1'), '千代田1-1-1');
    });
    test('英字のハイフンは触らない', () {
      expect(fixLongVowel('Smith-Jones'), 'Smith-Jones');
    });
  });

  group('漢数字の一', () {
    test('漢字に挟まれた矢印・句点を「一」に直す', () {
      expect(fixKanjiOne('第→営業部'), '第一営業部');
      expect(fixKanjiOne('山田太。郎'), '山田太一郎');
      expect(fixKanjiOne('→郎'), '一郎');
      expect(fixKanjiOne('。郎'), '一郎');
    });
    test('住所の「一丁目」の矢印を直す', () {
      expect(fixKanjiOne('千代田→丁目'), '千代田一丁目');
      expect(fixKanjiOne('二十→'), '二十一');
    });
    test('普通の文は変えない', () {
      expect(fixKanjiOne('東京都千代田区'), '東京都千代田区');
      expect(fixKanjiOne('株式会社サンプル商事'), '株式会社サンプル商事');
    });
  });

  group('末尾・先頭の記号', () {
    test('氏名の末尾の読点などを取り除く', () {
      expect(fixName('山田 太郎、'), '山田 太郎');
      expect(fixName('山田太郎。'), '山田太郎');
      expect(fixName('・山田太郎,'), '山田太郎');
      expect(fixName('佐藤 一郎 .'), '佐藤 一郎');
    });
    test('会社名の Inc. Ltd. の末尾の点は残す', () {
      expect(fixCompany('Sample Co., Ltd.'), 'Sample Co., Ltd.');
      expect(fixCompany('Sample Inc.'), 'Sample Inc.');
      expect(fixCompany('株式会社サンプル商事、'), '株式会社サンプル商事');
    });
  });

  test('名刺全体: 長音符・一・読点の誤読が、保存される欄で直る', () {
    final c = parseCard(const [
      OcrLine('株式会社ル-ムズカンパニ-', 40, 10, 100),
      OcrLine('山田 →郎、', 80, 120, 100),
      OcrLine('〒100-0001', 20, 200, 100),
      OcrLine('東京都千代田区千代田→丁目1-1', 22, 230, 100),
      OcrLine('TEL 03-1234-5678', 20, 260, 100),
    ]);
    expect(c.company, '株式会社ルームズカンパニー');
    expect(c.name, '山田 一郎');
    expect(c.address, contains('千代田一丁目1-1'));
    expect(c.address, contains('〒100-0001'));
    expect(c.phone, '03-1234-5678'); // 電話番号のハイフンは、そのまま
  });
}
