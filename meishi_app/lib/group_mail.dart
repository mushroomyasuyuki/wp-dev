import 'models.dart';
import 'lang.dart';

/// 1通のBCCに入れる最大件数（30件ずつ）。多すぎると、メールアプリが開けない・迷惑メール扱いされることがあるため分ける。
const mailBatchSize = 30;

final _reMail = RegExp(
  r'^[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)+$',
);

/// 名刺から、送れるメールアドレスを集める。形式が正しいものだけ、重複を除いて、登録順のまま。
/// 読み取りの誤りで形式がおかしいものは入れない（確認画面で直してから送る）。
List<String> collectEmails(List<BizCard> cards) {
  final seen = <String>{};
  final out = <String>[];
  for (final c in cards) {
    final e = c.email.trim();
    if (e.isEmpty || !_reMail.hasMatch(e)) continue;
    if (seen.add(e.toLowerCase())) out.add(e);
  }
  return out;
}

/// 送れなかった（アドレスがない・形式が違う）名刺の件数。
int countWithoutEmail(List<BizCard> cards) =>
    excludedCards(cards).where((e) => e.reason != duplicateReason).length;

String get duplicateReason =>
    tr('ほかの名刺と同じアドレス（1通にまとめます）', 'Same address as another card (sent once)');

/// 宛先に入らない名刺と、その理由。画面で「誰が、なぜ入らないか」を見せるため。
List<({BizCard card, String reason})> excludedCards(List<BizCard> cards) {
  final seen = <String>{};
  final out = <({BizCard card, String reason})>[];
  for (final c in cards) {
    final e = c.email.trim();
    if (e.isEmpty) {
      out.add((card: c, reason: tr('メールアドレスがありません', 'No email address')));
    } else if (!_reMail.hasMatch(e)) {
      out.add((
        card: c,
        reason: tr('アドレスの形式が正しくありません（$e）', 'Invalid email address ($e)'),
      ));
    } else if (!seen.add(e.toLowerCase())) {
      out.add((card: c, reason: duplicateReason));
    }
  }
  return out;
}

/// 宛先を分ける。1通あたり [size] 件まで。
List<List<String>> batchEmails(
  List<String> emails, {
  int size = mailBatchSize,
}) {
  return [
    for (var i = 0; i < emails.length; i += size)
      emails.sublist(i, i + size > emails.length ? emails.length : i + size),
  ];
}

/// BCC（非表示の宛先）に入れたメールを作るURL。件名・本文は、メールアプリで書く。
/// 空白や日本語を正しく渡すため、すべて%エンコードする。
Uri bccMailUri(List<String> bcc) {
  return Uri.parse('mailto:?bcc=${Uri.encodeComponent(bcc.join(','))}');
}
