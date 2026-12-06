import 'package:flutter/foundation.dart';
import 'package:jp_transliterate/jp_transliterate.dart';

import 'kana.dart';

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
  final out = StringBuffer();
  for (final p in parts) {
    if (p.isEmpty) continue;
    out.write(cleanReading(await convert(p)));
  }
  return out.toString();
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
    out.write(cleanReading(await convert(p)));
  }
  return out.toString();
}
