import 'package:flutter_test/flutter_test.dart';
import 'package:meishi_app/auto_kana.dart';
import 'package:meishi_app/csv_export.dart';
import 'package:meishi_app/csv_import.dart';

void main() {
  group('CSV書き出し：数式として実行されない', () {
    test('=・@ で始まる値は、頭に「\'」を付ける', () {
      expect(
        csvCell('=HYPERLINK("http://x","a")'),
        '"\'=HYPERLINK(""http://x"",""a"")"',
      );
      expect(csvCell('@SUM(A1)'), '"\'@SUM(A1)"');
    });
    test('+・- で始まっても、電話番号はそのまま', () {
      expect(csvCell('+81 3-1234-5678'), '"+81 3-1234-5678"');
      expect(csvCell('+1 (202) 555-0148'), '"+1 (202) 555-0148"');
    });
    test('+・- で始まる数式は、頭に「\'」を付ける', () {
      expect(csvCell('+cmd|calc'), '"\'+cmd|calc"');
      expect(csvCell('-1+SUM(A1)'), '"\'-1+SUM(A1)"');
    });
    test('普通の値は変えない', () {
      expect(csvCell('山田 太郎'), '"山田 太郎"');
      expect(csvCell('a@example.com'), '"a@example.com"');
    });
    test('取り込み直すと、付けた「\'」は外れる', () {
      expect(unescapeFormula("'=1+1"), '=1+1');
      expect(unescapeFormula("'山田"), "'山田");
    });
  });

  test('詳細画面のメールリンク：アドレスに?や&があっても、件名などが入らない', () {
    final u = Uri(scheme: 'mailto', path: 'a@example.com?subject=x&body=y');
    expect(Uri.parse(u.toString()).queryParameters, isEmpty);
  });

  test('「健太郎」は、「太郎」より先に置き換える', () async {
    final kana = RegExp(r'^[ぁ-ゖー]+$');
    Future<String> fake(String t) async => kana.hasMatch(t) ? t : '';
    expect(await readingOfName('健太郎', convert: fake), 'けんたろう');
  });
}
