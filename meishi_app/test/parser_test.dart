import 'package:flutter_test/flutter_test.dart';
import 'package:meishi_app/parser.dart';

void main() {
  test('典型的な名刺を振り分ける', () {
    final c = parseCard(const [
      OcrLine('株式会社サンプル商事', 40),
      OcrLine('営業部', 30),
      OcrLine('部長', 28),
      OcrLine('山田 太郎', 80),
      OcrLine('〒100-0001', 20),
      OcrLine('東京都千代田区千代田1-1-1', 22),
      OcrLine('サンプルビル 3F', 22),
      OcrLine('TEL 03-1234-5678 FAX 03-1234-5679', 20),
      OcrLine('携帯 090-1111-2222', 20),
      OcrLine('E-mail: taro.yamada@example.co.jp', 20),
      OcrLine('https://www.example.co.jp', 20),
    ]);
    expect(c.company, '株式会社サンプル商事');
    expect(c.department, '営業部');
    expect(c.title, '部長');
    expect(c.name, '山田 太郎');
    expect(c.phone, '03-1234-5678');
    expect(c.fax, '03-1234-5679');
    expect(c.mobile, '090-1111-2222');
    expect(c.email, 'taro.yamada@example.co.jp');
    expect(c.url, 'https://www.example.co.jp');
    expect(c.address, contains('東京都千代田区'));
    expect(c.address, contains('サンプルビル'));
  });

  test('判定できない行はメモに残る', () {
    final c = parseCard(const [
      OcrLine('Creating the future', 20),
      OcrLine('佐藤', 60),
    ]);
    expect(c.name, '佐藤');
    expect(c.memo, 'Creating the future');
  });

  test('士業の名刺（実機で外れた例）', () {
    final c = parseCard(const [
      OcrLine('若崎特許商標事務所', 30, 10),
      OcrLine('弁 理 士', 20, 60),
      OcrLine('わか ざき', 10, 50),
      OcrLine('若崎 義和', 60, 70),
      OcrLine('〒329-0434', 18, 150),
      OcrLine('栃木県下野市祇園五丁目12番地11', 18, 170),
      OcrLine('TEL 0285-36-1366 FAX 0285-44-4054', 18, 190),
      OcrLine('URL https://www.waka-ip.com', 18, 210),
      OcrLine('E-mail wakapat@kuf.biglobe.ne.jp', 18, 230),
    ]);
    expect(c.company, '若崎特許商標事務所');
    expect(c.title, '弁理士');
    expect(c.name, '若崎 義和');
    expect(c.email, 'wakapat@kuf.biglobe.ne.jp');
    expect(c.url, 'https://www.waka-ip.com');
    expect(c.address, contains('栃木県下野市'));
    expect(c.phone, '0285-36-1366');
    expect(c.fax, '0285-44-4054');
  });

  test('@が読めなかったメールもメール欄に入る', () {
    final c = parseCard(const [
      OcrLine('E-mail wakapatakuf.biglobe.ne.jp', 18, 230),
    ]);
    expect(c.email, 'wakapatakuf.biglobe.ne.jp');
  });

  test('読み取りの誤り（T/点抜け/ロゴ）を直す', () {
    final c = parseCard(const [
      OcrLine('の若崎特許商標事務所', 30, 10),
      OcrLine('T329-0434 栃木県下野市祇園五丁目12番地11', 18, 170),
      OcrLine('E-mail wakapat@kuf.biglobe.nejp', 18, 230),
    ]);
    expect(c.company, '若崎特許商標事務所');
    expect(c.address, startsWith('〒329-0434'));
    expect(c.email, 'wakapat@kuf.biglobe.ne.jp');
  });

  test('キャッチコピーを会社名にしない。会社名の記号がなければ空のまま', () {
    final c = parseCard(const [
      OcrLine('未来サービス創造企業', 40, 10),
      OcrLine('山田 太郎', 80, 100),
      OcrLine('TEL 03-1234-5678', 20, 200),
    ]);
    expect(c.company, '');
    expect(c.name, '山田 太郎');
    expect(c.memo, contains('未来サービス創造企業'));
  });

  test('法人格のある行を、キャッチコピー風の行より優先する', () {
    final c = parseCard(const [
      OcrLine('日本名刺協会', 40, 10),
      OcrLine('株式会社サンプル商事', 40, 50),
      OcrLine('山田 太郎', 80, 100),
    ]);
    expect(c.company, '株式会社サンプル商事');
  });

  test('役職が2行でも、氏名・会社名に入らない', () {
    final c = parseCard(const [
      OcrLine('株式会社サンプル商事', 40, 10),
      OcrLine('営業部', 30, 40),
      OcrLine('部長', 28, 60),
      OcrLine('チーフマネージャー', 30, 80),
      OcrLine('山田 太郎', 80, 100),
    ]);
    expect(c.title, contains('チーフマネージャー'));
    expect(c.name, '山田 太郎');
    expect(c.company, '株式会社サンプル商事');
  });

  test('役職だけの行は氏名にしない', () {
    final c = parseCard(const [
      OcrLine('株式会社サンプル商事', 40, 10),
      OcrLine('チーフマネージャー', 60, 80),
      OcrLine('山田 太郎', 50, 100),
    ]);
    expect(c.name, '山田 太郎');
    expect(c.title, 'チーフマネージャー');
  });

  test('ふりがなの行を氏名にしない。役職と同じ行の氏名を取り出す（実機で外れた例）', () {
    final c = parseCard(const [
      OcrLine('若崎特許商標事務所', 30, 10, 0),
      OcrLine('わか', 12, 60, 100),
      OcrLine('ざき', 12, 60, 140),
      OcrLine('弁 理 士  若 崎 義 和', 40, 75, 0),
    ]);
    expect(c.name, '若崎義和');
    expect(c.title, '弁理士');
    expect(c.company, '若崎特許商標事務所');
    expect(c.nameKana, 'わかざき');
  });

  test('役職が前でも後ろでも、氏名と分ける', () {
    final a = parseCard(const [OcrLine('代表取締役社長 山田 太郎', 40, 10, 0)]);
    expect(a.title, '代表取締役社長');
    expect(a.name, '山田太郎');
    final b = parseCard(const [OcrLine('佐藤花子 部長', 40, 10, 0)]);
    expect(b.title, '部長');
    expect(b.name, '佐藤花子');
  });
}
