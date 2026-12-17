import 'package:flutter/foundation.dart';
import 'package:jp_transliterate/jp_transliterate.dart';

import 'kana.dart';
import 'models.dart';
import 'lang.dart';

/// 漢字をひらがなに変換する関数。テストでは、端末の辞書の代わりの偽物に差し替える。
typedef ToHiragana = Future<String> Function(String text);

/// 端末内の辞書（Android: Kuromoji、iPhone: OS標準）で読みを求める。通信はしない。
/// 失敗したら空文字を返す（アプリは止めない）。
/// 画面は、この変数経由で呼ぶ。テストでは、偽の辞書に差し替える。
ToHiragana kanaConverter = deviceToHiragana;
Future<String> deviceToHiragana(String text) async {
  try {
    final r = await JpTransliterate.transliterate(kanji: text);
    return r.hiragana;
  } catch (e) {
    debugPrint('読みの変換に失敗: $e');
    return '';
  }
}

/// 会社名の、読みに入れない定型語（法人格）。50音の並びで「かぶしきがいしゃ」が頭に来ないようにする。
final _corpWords = RegExp(
  r'株式会社|有限会社|合同会社|合資会社|合名会社|一般社団法人|一般財団法人|公益社団法人|公益財団法人|社会福祉法人|医療法人社団|医療法人財団|医療法人|学校法人|特定非営利活動法人|NPO法人|\(株\)|（株）|㈱|㈲',
);

/// 辞書にない異体字を、読める字に直す（「髙橋」→「高橋」など。読みだけに使い、氏名は変えない）。
const _variants = {
  '髙': '高',
  '﨑': '崎',
  '德': '徳',
  '邉': '辺',
  '邊': '辺',
  '濱': '浜',
  '齋': '斎',
  '齊': '斉',
  '澤': '沢',
  '國': '国',
  '櫻': '桜',
  '嶋': '島',
  '渕': '淵',
  '冨': '富',
  '桒': '桑',
  '條': '条',
  '廣': '広',
  '龍': '竜',
  '惠': '恵',
  '關': '関',
  '眞': '真',
  '﨏': '迫',
};
String normalizeVariants(String s) =>
    s.split('').map((ch) => _variants[ch] ?? ch).join();

/// 辞書が1字ずつ別々に読んで誤るよく使う名前（例：「太郎」を「ふとし ろう」と読む）。
/// 辞書にかける前に、読みを決めておく。
const _nameWords = {
  '太郎': 'たろう',
  '次郎': 'じろう',
  '三郎': 'さぶろう',
  '四郎': 'しろう',
  '五郎': 'ごろう',
  '一郎': 'いちろう',
  '二郎': 'じろう',
  '十郎': 'じゅうろう',
  '健太郎': 'けんたろう',
};

/// 読みとして使える文字だけにそろえる。
/// 変換結果に、変換できなかった漢字や、記号・空白が混ざることがあるため。
String cleanReading(String s) {
  final h = toHiragana(s);
  // ひらがな・長音符だけを残す（漢字・英数字・記号・空白は、読みには入れない）
  return h.replaceAll(RegExp(r'[^ぁ-ゖー]'), '');
}

/// 氏名の読み。「山田 太郎」→「やまだたろう」。
/// 全体が読めなかった（漢字が残った）ときも、読めた部分は使う（推測して入れる）。
Future<String> readingOfName(String name, {ToHiragana? convert}) async {
  convert ??= kanaConverter;
  final src = name.replaceAll(RegExp(r'[\s　]+'), ' ').trim();
  if (src.isEmpty) return '';
  // 姓と名が空白で分かれているときは、別々に読む（辞書が、人名として誤って区切るのを避ける）
  final parts = src.split(' ');
  final out = <String>[];
  for (final p in parts) {
    if (p.isEmpty) continue;
    var q = normalizeVariants(p);
    final keys = _nameWords.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final k in keys) {
      q = q.replaceAll(k, _nameWords[k]!);
    }
    final r = cleanReading(await convert(q));
    if (r.isNotEmpty) out.add(r);
  }
  // 姓と名の間は空白で区切る（電話帳の姓・名のよみがなに分けるため）
  return out.join(' ');
}

/// 会社名の読み。法人格（株式会社など）は、読みに入れない。
/// 例：「株式会社サンプル商事」→「さんぷるしょうじ」
Future<String> readingOfCompany(String company, {ToHiragana? convert}) async {
  convert ??= kanaConverter;
  final src = company
      .replaceAll(_corpWords, ' ')
      .replaceAll(RegExp(r'[\s　]+'), ' ')
      .trim();
  if (src.isEmpty) return '';
  final out = StringBuffer();
  for (final p in src.split(' ')) {
    if (p.isEmpty) continue;
    out.write(cleanReading(await convert(normalizeVariants(p))));
  }
  return out.toString();
}

/// 名刺のよみがなが空なら、氏名・会社名から作って入れる。変更したら true。
/// 手で入れた値は変えない。
/// 漢字・かなが入っているか（英字だけの名前には、よみがなを付けない）。
bool hasJapanese(String s) => RegExp(r'[぀-ヿ一-鿿々〆]').hasMatch(s);

Future<bool> fillKana(BizCard c) async {
  var changed = false;
  // 英語の表示では、よみがなを使わないので自動で付けない
  if (!isJa) return false;
  if (c.nameKana.trim().isEmpty && hasJapanese(c.name)) {
    final r = await readingOfName(c.name);
    if (r.isNotEmpty) {
      c.nameKana = r;
      changed = true;
    }
  }
  if (c.companyKana.trim().isEmpty && hasJapanese(c.company)) {
    final r = await readingOfCompany(c.company);
    if (r.isNotEmpty) {
      c.companyKana = r;
      changed = true;
    }
  }
  return changed;
}
