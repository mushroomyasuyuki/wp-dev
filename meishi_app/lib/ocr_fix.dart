/// OCRの誤読を、読み取り後に補正する。氏名・会社名・住所など、文字として保存する欄に使う。
/// （電話番号やメールの判定は、補正前の文字で行う）

final _kata = r'ァ-ヶ'; // 長音符「ー」を含まないカタカナ
final _kanjiOrDigit = r'一-鿿0-9０-９';

/// 長音符。判定用の変換で「-」になった文字を、カタカナの間では「ー」に戻す。
String fixLongVowel(String s) {
  var t = s;
  // カタカナ＋ハイフン類＋（カタカナまたは行末/空白） → 長音符
  t = t.replaceAllMapped(
    RegExp('([$_kata])[-‐‑‒–—―−ｰ](?=[$_kata]|\\s|\$|[）)・、。])'),
    (m) => '${m[1]}ー',
  );
  // 連続（「ルー-ム」のような誤読）は1つの長音符に
  t = t.replaceAll(RegExp('ー[-‐‑‒–—―−ｰ]+'), 'ー');
  return t;
}

/// 漢数字の「一」が、「→」「。」「ー」「-」などに読み違えられたものを直す。
/// 漢字・数字の間（または漢字の直後の「丁目」などの前）に、孤立して現れた場合に限る。
String fixKanjiOne(String s) {
  var t = s;
  // 「第→」「→郎」のように、漢字に挟まれた矢印・句点・長音符
  t = t.replaceAllMapped(
    RegExp('([一-鿿])[→➔➝⇒。ー‐‑‒–—―−](?=[一-鿿])'),
    (m) => '${m[1]}一',
  );
  // 先頭、または空白の後ろの「→郎」「。郎」（氏名の「山田 一郎」など）
  t = t.replaceAllMapped(RegExp('(^|\\s)[→➔➝⇒。](?=[一-鿿])'), (m) => '${m[1]}一');
  // 数字＋「丁目」の前や、数字の間の「→」
  t = t.replaceAllMapped(
    RegExp('([$_kanjiOrDigit])[→➔➝⇒](?=丁目|番|号)'),
    (m) => '${m[1]}一',
  );
  // 末尾の「→」「。」が漢字の直後で、前が「十」「二」「三」など数を表す字のとき（例: 二十→）
  t = t.replaceAllMapped(RegExp('([二三四五六七八九十])[→➔➝⇒]\$'), (m) => '${m[1]}一');
  return t;
}

/// 先頭・末尾の、名前に不要な記号を取り除く（読点・句点・カンマ・ピリオド・中黒・矢印など）。
String trimStrayMarks(String s) {
  var t = s.trim();
  t = t.replaceAll(RegExp(r'^[、。,.，．・\-‐→➔·:：;；|｜\s]+'), '');
  t = t.replaceAll(RegExp(r'[、。,.，．・\-‐→➔·:：;；|｜\s]+$'), '');
  // 会社名の末尾の「.」は、Inc. / Co. / Ltd. のときは残す
  return t;
}

/// 氏名の補正。末尾・先頭の記号を除き、「一」の誤読と長音符を直す。
String fixName(String s) => trimStrayMarks(fixKanjiOne(fixLongVowel(s)));

/// 会社名の補正。英字の略称（Inc. Co. Ltd.）の末尾の「.」は残す。
String fixCompany(String s) {
  var t = fixKanjiOne(fixLongVowel(s));
  final keepDot = RegExp(
    r'(Inc|Co|Ltd|Corp|Co\.,\s?Ltd)\.$',
    caseSensitive: false,
  ).hasMatch(t.trim());
  t = trimStrayMarks(t);
  return keepDot && !t.endsWith('.') ? '$t.' : t;
}

/// 住所の補正。数字のハイフンはそのままにして、カタカナの長音符と「一」を直す。
String fixAddress(String s) => fixKanjiOne(fixLongVowel(s)).trim();

/// 役職・部署のような短い文字列用。
String fixText(String s) => trimStrayMarks(fixKanjiOne(fixLongVowel(s)));
