import 'package:flutter_test/flutter_test.dart';
import 'package:meishi_app/group_mail.dart';
import 'package:meishi_app/models.dart';

BizCard card(String email) => BizCard(name: 'x', email: email);

void main() {
  test('形式の正しいアドレスだけ、重複を除いて集める', () {
    final out = collectEmails([
      card('a@example.com'),
      card('A@example.com'),
      card(''),
      card('bad-address'),
      card('b@example.co.jp'),
    ]);
    expect(out, ['a@example.com', 'b@example.co.jp']);
  });

  test('送れない名刺の件数を数える', () {
    final cards = [card('a@example.com'), card(''), card('x')];
    expect(countWithoutEmail(cards), 2);
  });

  test('50件ごとに分ける', () {
    final emails = List.generate(120, (i) => 'u$i@example.com');
    final b = batchEmails(emails);
    expect(b.length, 3);
    expect(b[0].length, 50);
    expect(b[2].length, 20);
  });

  test('BCCのURLは、アドレスを%エンコードし、宛先だけを入れる', () {
    final u = bccMailUri(['a@example.com', 'b@example.com']);
    expect(u.scheme, 'mailto');
    expect(u.toString(), 'mailto:?bcc=a%40example.com%2Cb%40example.com');
    expect(u.toString(), isNot(contains('+')));
  });

  test('宛先に入らない名刺と理由が分かる', () {
    final cards = [
      BizCard(name: '山田', email: 'a@example.com'),
      BizCard(name: '佐藤', email: ''),
      BizCard(name: '鈴木', email: 'suzuki@@example'),
      BizCard(name: '田中', email: 'A@example.com'),
    ];
    final ex = excludedCards(cards);
    expect(ex.map((e) => e.card.name), ['佐藤', '鈴木', '田中']);
    expect(ex[0].reason, contains('ありません'));
    expect(ex[1].reason, contains('形式'));
    expect(ex[2].reason, duplicateReason);
    expect(countWithoutEmail(cards), 2); // 重複はエラーに数えない
  });
}
