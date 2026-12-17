import 'package:flutter_test/flutter_test.dart';
import 'package:meishi_app/models.dart';
import 'package:meishi_app/parser.dart';

BizCard _parse(String line) => parseCard([
  const OcrLine('株式会社テスト', 30),
  const OcrLine('山田 太郎', 40),
  OcrLine(line, 20),
]);

void main() {
  test('halfPhone は全角や似た記号を半角にそろえる', () {
    expect(halfPhone('０３－１２３４－５６７８'), '03-1234-5678');
    expect(halfPhone('０３ー１２３４ー５６７８'), '03-1234-5678');
    expect(halfPhone('＋８１　３（１２３４）５６７８'), '+81 3(1234)5678');
    expect(halfPhone('03‐1234−5678'), '03-1234-5678');
    expect(halfPhone(' 090-1234-5678 '), '090-1234-5678');
  });

  test('全角の電話番号を読み取っても半角で入る', () {
    expect(_parse('ＴＥＬ　０３－１２３４－５６７８').phone, '03-1234-5678');
    expect(_parse('携帯 ０９０－１２３４－５６７８').mobile, '090-1234-5678');
    final c = _parse('TEL ０３－１２３４－５６７８ FAX ０３－１２３４－５６７９');
    expect(c.phone, '03-1234-5678');
    expect(c.fax, '03-1234-5679');
  });

  test('保存と読み込みで半角にそろう（手入力・古いデータ）', () {
    final c = BizCard(
      phone: '０３－１２３４－５６７８',
      mobile: '０９０ー１１１１ー２２２２',
      fax: '０３（１２３４）５６７９',
    );
    final m = c.toMap();
    expect(m['phone'], '03-1234-5678');
    expect(m['mobile'], '090-1111-2222');
    expect(m['fax'], '03(1234)5679');
    final back = BizCard.fromMap({...m, 'phone': '０６－１１１１－２２２２'});
    expect(back.phone, '06-1111-2222');
  });
}
