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

  group('英語の名刺（追加）', () {
    test('「Vincent」「Principal」の inc を会社名にしない', () {
      final c = parseCard(const [
        OcrLine('Vincent Lee', 80, 10, 0),
        OcrLine('Principal Engineer', 30, 60, 0),
        OcrLine('Northwind Corporation', 40, 100, 0),
      ]);
      expect(c.name, 'Vincent Lee');
      expect(c.title, 'Principal Engineer');
      expect(c.company, 'Northwind Corporation');
    });
    test('Co-Founder は役職。Co., Ltd. は会社名', () {
      final c = parseCard(const [
        OcrLine('ABC Trading Co., Ltd.', 40, 10, 0),
        OcrLine('Emily Clark', 80, 50, 0),
        OcrLine('Co-Founder & CEO', 30, 120, 0),
      ]);
      expect(c.company, 'ABC Trading Co., Ltd.');
      expect(c.name, 'Emily Clark');
      expect(c.title, 'Co-Founder & CEO');
    });
    test('部署（Department）と役職（Vice President）', () {
      final c = parseCard(const [
        OcrLine('Robert Brown', 80, 10, 0),
        OcrLine('Vice President', 30, 60, 0),
        OcrLine('Marketing Department', 25, 90, 0),
      ]);
      expect(c.title, 'Vice President');
      expect(c.department, 'Marketing Department');
    });
    test('英国の名刺：郵便番号・国名・電話', () {
      final c = parseCard(const [
        OcrLine('Oliver Taylor', 80, 10, 0),
        OcrLine('Account Manager', 30, 60, 0),
        OcrLine('Bright Path Consulting', 40, 100, 0),
        OcrLine('10 Downing Street', 20, 150, 0),
        OcrLine('London SW1A 2AA', 20, 175, 0),
        OcrLine('United Kingdom', 20, 200, 0),
        OcrLine('T: 020 7946 0958', 20, 230, 0),
        OcrLine('M: +44 7700 900123', 20, 255, 0),
      ]);
      expect(c.name, 'Oliver Taylor');
      expect(c.title, 'Account Manager');
      expect(c.company, 'Bright Path Consulting');
      expect(c.address, '10 Downing Street London SW1A 2AA United Kingdom');
      expect(c.phone, '020 7946 0958');
      expect(c.mobile, '+44 7700 900123');
      expect(c.memo, isEmpty);
    });
    test('オーストラリアの名刺：州と郵便番号・(02) の電話', () {
      final c = parseCard(const [
        OcrLine('Chloe Wilson', 80, 10, 0),
        OcrLine('Level 5, 100 George Street', 20, 100, 0),
        OcrLine('Sydney NSW 2000', 20, 125, 0),
        OcrLine('Ph (02) 9876 5432', 20, 150, 0),
      ]);
      expect(c.address, contains('Sydney NSW 2000'));
      expect(c.phone, '(02) 9876 5432');
    });
    test('資格つき・小文字の語を含む氏名', () {
      expect(
        parseCard(const [OcrLine('Jane Doe, PhD', 80, 10, 0)]).name,
        'Jane Doe, PhD',
      );
      expect(
        parseCard(const [OcrLine('Anna van der Berg', 80, 10, 0)]).name,
        'Anna van der Berg',
      );
    });
  });
}
