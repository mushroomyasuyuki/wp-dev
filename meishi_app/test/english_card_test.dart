import 'package:flutter_test/flutter_test.dart';
import 'package:meishi_app/parser.dart';

void main() {
  group('電話番号の形式', () {
    test('米国の国際形式 +1 (202) 555-0148 は電話に入り、住所に入らない', () {
      final c = parseCard(const [OcrLine('+1 (202) 555-0148', 20, 10, 0)]);
      expect(c.phone, '+1 (202) 555-0148');
      expect(c.address, isEmpty);
    });
    test('ラベルつき: Tel / Mobile / Fax', () {
      final c = parseCard(const [
        OcrLine('Tel: +1 (202) 555-0148', 20, 10, 0),
        OcrLine('Mobile: +1 202 555 0199', 20, 40, 0),
        OcrLine('Fax: +1 (202) 555-0150', 20, 70, 0),
      ]);
      expect(c.phone, '+1 (202) 555-0148');
      expect(c.mobile, '+1 202 555 0199');
      expect(c.fax, '+1 (202) 555-0150');
    });
    test('日本の国際形式 +81 3-1234-5678', () {
      final c = parseCard(const [OcrLine('TEL +81 3-1234-5678', 20, 10, 0)]);
      expect(c.phone, '+81 3-1234-5678');
    });
    test('括弧なし 202-555-0148 や (202) 555-0148', () {
      expect(
        parseCard(const [OcrLine('202-555-0148', 20, 10, 0)]).phone,
        '202-555-0148',
      );
      expect(
        parseCard(const [OcrLine('(202) 555-0148', 20, 10, 0)]).phone,
        '(202) 555-0148',
      );
    });
  });

  group('日本の名刺が壊れていない', () {
    test('日本の電話・携帯・FAXと郵便番号は、これまでどおり', () {
      final c = parseCard(const [
        OcrLine('〒100-0001', 20, 10, 0),
        OcrLine('東京都千代田区千代田1-1-1', 22, 40, 0),
        OcrLine('TEL 03-1234-5678 FAX 03-1234-5679', 20, 70, 0),
        OcrLine('携帯 090-1111-2222', 20, 100, 0),
      ]);
      expect(c.phone, '03-1234-5678');
      expect(c.fax, '03-1234-5679');
      expect(c.mobile, '090-1111-2222');
      expect(c.address, contains('〒100-0001'));
      expect(c.address, contains('東京都千代田区'));
    });
    test('日本の郵便番号 329-0434 は、電話に取られない', () {
      final c = parseCard(const [
        OcrLine('〒329-0434 栃木県下野市祇園5-12-11', 20, 10, 0),
      ]);
      expect(c.phone, isEmpty);
      expect(c.address, contains('329-0434'));
    });
  });

  group('英語の名刺', () {
    test('英語の住所・氏名・会社名・役職・メール', () {
      final c = parseCard(const [
        OcrLine('Sample Trading Inc.', 40, 10, 0),
        OcrLine('John Smith', 80, 60, 0),
        OcrLine('Director', 30, 140, 0),
        OcrLine('1600 Main Street, Washington, DC 20500', 22, 200, 0),
        OcrLine('Tel: +1 (202) 555-0148', 20, 230, 0),
        OcrLine('john.smith@example.com', 20, 260, 0),
        OcrLine('www.example.com', 20, 290, 0),
      ]);
      expect(c.name, 'John Smith');
      expect(c.company, 'Sample Trading Inc.');
      expect(c.title, 'Director');
      expect(c.address, '1600 Main Street, Washington, DC 20500');
      expect(c.phone, '+1 (202) 555-0148');
      expect(c.email, 'john.smith@example.com');
      expect(c.url, 'www.example.com');
      expect(c.memo, isEmpty);
    });
    test('敬称つき・ミドルネームの氏名', () {
      expect(
        parseCard(const [OcrLine('Dr. Taro Yamada', 80, 10, 0)]).name,
        'Dr. Taro Yamada',
      );
      expect(
        parseCard(const [OcrLine('Mary Ann Lee', 80, 10, 0)]).name,
        'Mary Ann Lee',
      );
    });
    test('会社名や役職の行は、氏名にならない', () {
      final c = parseCard(const [
        OcrLine('Sales Manager', 80, 10, 0),
        OcrLine('Global Corp', 60, 50, 0),
      ]);
      expect(c.name, isEmpty);
    });
  });
}
