import 'models.dart';
import 'ocr_fix.dart';

/// OCRで読み取った1行（文字と、その行の高さ）。
class OcrLine {
  final String text;
  final double height;
  final double top; // 画像の上からの位置（会社名の推定に使う）
  final double left; // 画像の左からの位置（ふりがなの並びに使う）
  const OcrLine(this.text, this.height, [this.top = 0, this.left = 0]);
}

/// 読み取った行を、設計書の順番のルールで項目に振り分ける。
BizCard parseCard(List<OcrLine> lines) {
  final card = BizCard(rawText: lines.map((l) => l.text).join('\n'));
  final rest = <OcrLine>[];
  final addr = <String>[];
  var lastWasAddress = false;

  final reEmail = RegExp(
    r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)+',
  );
  final reUrl = RegExp(r'(?:https?://|www\.)[^\s]+', caseSensitive: false);
  // 日本の形式（市外局番0から）に加えて、国際形式（+1 (202) 555-0148、+81 3-1234-5678）と
  // 北米形式（(202) 555-0148、202-555-0148）を、電話番号として扱う
  final rePhone = RegExp(
    r'(?<!\d)0\d{1,4}-\d{1,4}-\d{3,4}(?!\d)|(?<!\d)0\d{9,10}(?!\d)'
    r'|\+\d{1,3}[\s.\-]?\(?\d{1,4}\)?(?:[\s.\-]?\d{2,5}){2,4}'
    r'|(?<![\d\-])\(\d{3}\)\s?\d{3}[\s.\-]\d{4}(?!\d)'
    r'|(?<![\d\-])\d{3}[\s.\-]\d{3}[\s.\-]\d{4}(?!\d)'
    // 英国・オーストラリアなど：020 7946 0958、0412 345 678、(02) 9876 5432
    r'|(?<![\d\-])0\d{2,4}\s\d{3,4}\s\d{3,4}(?!\d)'
    r'|(?<![\d\-])\(0\d{1,4}\)\s?\d{3,4}[\s\-]?\d{3,4}(?!\d)',
  );
  final reAddr = RegExp(
    r'〒|(?<!\d)\d{3}-\d{4}(?!\d)|北海道|東京都|京都府|大阪府|[^\s]{2,3}県',
  );
  // 英語の住所：「1600 Main Street」「Suite 200」「Washington, DC 20500」「P.O. Box 12」など
  final reAddrEn = RegExp(
    r'^\d{1,6}[A-Za-z]?\s+[A-Za-z0-9.\- ]+\s(?:Street|St|Avenue|Ave|Road|Rd|Boulevard|Blvd|Drive|Dr|Lane|Ln|Way|Place|Pl|Court|Ct|Plaza|Parkway|Pkwy|Highway|Hwy|Terrace|Tce|Circle|Cir|Square|Sq|Crescent|Cres|Close|Parade|Pde)\b'
    r'|\b[A-Z]{2}\s+\d{5}(?:-\d{4})?\b'
    // 英国の郵便番号（SW1A 1AA）、カナダ（M5V 3L9）、オーストラリア（NSW 2000）
    r'|\b[A-Z]{1,2}\d[A-Z\d]?\s\d[A-Z]{2}\b'
    r'|\b[A-Z]\d[A-Z]\s?\d[A-Z]\d\b'
    r'|\b(?:NSW|VIC|QLD|WA|SA|TAS|ACT|NT)\s+\d{4}\b'
    r'|\b(?:Suite|Ste|Floor|Fl|Unit|Room)\s*\.?\s*#?\d+'
    r'|^P\.?O\.?\s*Box\s+\d+',
    caseSensitive: false,
  );
  final reBuild = RegExp(r'ビル|タワー|階|\d+F|センター|マンション|\d丁目|号室');
  final reCompany = RegExp(
    r'株式会社|有限会社|合同会社|合資会社|一般社団法人|一般財団法人|公益社団法人|公益財団法人|社会福祉法人|医療法人|学校法人|特定非営利活動法人|NPO法人|\(株\)|（株）|㈱|㈲|事務所|法律事務所|組合|協会|銀行|信用金庫|病院|医院|クリニック|商店|製作所|研究所|大学',
    caseSensitive: false,
  );
  final reLegal = RegExp(
    r'株式会社|有限会社|合同会社|合資会社|一般社団法人|一般財団法人|公益社団法人|公益財団法人|社会福祉法人|医療法人|学校法人|特定非営利活動法人|NPO法人|\(株\)|㈱|㈲',
    caseSensitive: false,
  );
  // 英語の会社名：単語として現れたときだけ（「Vincent」「Principal」の inc を会社名と誤らない）
  final reLegalEn = RegExp(
    r'\b(?:Inc|Incorporated|Corp|Corporation|Co|Company|Ltd|Limited|LLC|L\.L\.C|LLP|PLC|Pty|GmbH|B\.V|N\.V|K\.K)\b\.?(?!-)',
    caseSensitive: false,
  );
  final reCompanyEn = RegExp(
    r'\b(?:Bank|University|College|Hospital|Clinic|Institute|Foundation|Association|Law Firm|Holdings)\b',
    caseSensitive: false,
  );
  // 会社名の候補（英語）：社名に多い語を含む行
  final reNameTailEn = RegExp(
    r'\b(?:Solutions|Technologies|Technology|Tech|Consulting|Group|Partners|Studios?|Design|Systems|Labs?|Media|Capital|Ventures|Industries|Enterprises|International|Services|Agency|Associates|Trading|Software|Logistics|Marketing|Realty|Properties)\b',
    caseSensitive: false,
  );
  // 住所の最後の行に書かれる国名
  final reCountry = RegExp(
    r'^(?:USA|U\.S\.A\.?|United States(?: of America)?|United Kingdom|UK|Canada|Australia|New Zealand|Singapore|Ireland|Japan)$',
    caseSensitive: false,
  );
  var companyStrong = false;
  final reNameTail = RegExp(
    r'(商事|商会|工業|産業|建設|電機|電気|製作所|製造|不動産|システムズ|ホールディングス|グループ|カンパニー|コーポレーション|ジャパン|エンタープライズ|テクノロジー(?:ズ)?|ソリューションズ?|デザイン|エンジニアリング|ラボ|スタジオ|ワークス|クリエイション|サービシーズ?|ハウス|フーズ)$',
  );
  final reDeptEn = RegExp(
    r'\b(?:Department|Dept|Division|Div)\b\.?',
    caseSensitive: false,
  );
  final reTitleEn = RegExp(
    r'\b(?:C[EOTFMI]O|COO|CHRO|CPO|Founder|Co-Founder|Owner|Partner|Principal|President|Vice President|VP|EVP|SVP|Chairman|Chairwoman|Chair|Director|Manager|Head of|Lead|Engineer|Developer|Designer|Consultant|Specialist|Analyst|Officer|Executive|Representative|Associate|Coordinator|Administrator|Architect|Attorney|Lawyer|Counsel|Accountant|Advisor|Adviser|Agent|Broker|Realtor|Professor|Supervisor|Assistant|Secretary|Treasurer|Editor|Producer|Scientist|Researcher|Technician|Strategist|Planner|Recruiter|Instructor|Teacher|Tutor|Pharmacist|Nurse|Esq)\b',
    caseSensitive: false,
  );
  final reDept = RegExp(
    r'(部|課|室|センター|事業部|グループ|チーム)$|Division|Dept',
    caseSensitive: false,
  );
  final reTitle = RegExp(
    r'弁護士|弁理士|税理士|司法書士|行政書士|社会保険労務士|公認会計士|土地家屋調査士|医師|歯科医師|教授|代表|所長|理事長|院長|取締役|社長|部長|次長|課長|係長|主任|マネージャー|リーダー|所長|店長|チーフ|ゼネラル|統括|本部長|執行役員|専務|常務|副社長|会長|支店長|支配人|室長|主幹|参事|顧問|相談役|ディレクター|プロデューサー|コンサルタント|スペシャリスト|アシスタント|エキスパート|アナリスト|ヘッド|サブ|CEO|CTO|CFO|Manager|Director|President|Engineer',
    caseSensitive: false,
  );

  String norm(String s) => s
      .replaceAll(RegExp(r'[‐‑‒–—―−－]'), '-')
      .replaceAll('＋', '+')
      .replaceAll('\u3000', ' ')
      // 長音符「ー」は、カタカナの後ろ（マネージャー等）では、そのまま残す
      .replaceAll(RegExp(r'(?<![ァ-ヶー])[ーｰ]'), '-')
      .replaceAll('（', '(')
      .replaceAll('）', ')')
      .replaceAllMapped(
        RegExp(r'[０-９]'),
        (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xFEE0),
      )
      .replaceAllMapped(
        RegExp(r'[Ａ-Ｚａ-ｚ]'),
        (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xFEE0),
      )
      .replaceAll('＠', '@')
      .replaceAll('：', ':');

  void put(String field, String raw) {
    final value = halfPhone(raw);
    switch (field) {
      case 'phone':
        if (card.phone.isEmpty) card.phone = value;
        break;
      case 'mobile':
        if (card.mobile.isEmpty) card.mobile = value;
        break;
      case 'fax':
        if (card.fax.isEmpty) card.fax = value;
        break;
    }
  }

  for (final l in lines) {
    final t = norm(l.text.trim());
    if (t.isEmpty) continue;

    // 1. メール
    final em = reEmail.firstMatch(t);
    if (em != null) {
      if (card.email.isEmpty) card.email = em[0]!;
      lastWasAddress = false;
      continue;
    }
    // メールの「@」が読み取れなかった場合でも、「E-mail」と書かれた行は、書かれた内容をそのまま入れる
    final mailLabel = RegExp(
      r'e-?mail|ｅ-?ｍａｉｌ|メール',
      caseSensitive: false,
    ).firstMatch(t);
    if (mailLabel != null) {
      final after = t
          .substring(mailLabel.end)
          .replaceAll(RegExp(r'[\s:]+'), '');
      if (after.contains('.') && after.length >= 6) {
        if (card.email.isEmpty) card.email = after;
        lastWasAddress = false;
        continue;
      }
    }
    // 2. URL
    final um = reUrl.firstMatch(t);
    if (um != null) {
      if (card.url.isEmpty) card.url = um[0]!;
      lastWasAddress = false;
      continue;
    }
    // 3〜5. 携帯・FAX・電話（1行に複数ある場合は番号の直前のラベルで判定）
    final phones = rePhone.allMatches(t).toList();
    if (phones.isNotEmpty) {
      for (final m in phones) {
        final before = t.substring(0, m.start);
        final near = before.length > 8
            ? before.substring(before.length - 8)
            : before;
        final number = m[0]!;
        final isMobileNo = RegExp(r'^0[789]0')
            .hasMatch(number.replaceAll('-', ''));
        if (RegExp(
          r'fax|ファックス|ファクス|(^|[^A-Za-z])F\s*[:.]?\s*$',
          caseSensitive: false,
        ).hasMatch(near)) {
          put('fax', number);
        } else if (isMobileNo ||
            RegExp(
              r'携帯|mobile|cell|M\s*[:.]?\s*$',
              caseSensitive: false,
            ).hasMatch(near)) {
          put('mobile', number);
        } else {
          put('phone', number);
        }
      }
      lastWasAddress = false;
      continue;
    }
    // 6. 住所（直後の建物名の行もつなげる）
    if (reAddr.hasMatch(t) || reAddrEn.hasMatch(t)) {
      addr.add(t);
      lastWasAddress = true;
      continue;
    }
    if (lastWasAddress &&
        ((reBuild.hasMatch(t) && !reCompany.hasMatch(t)) ||
            reCountry.hasMatch(t))) {
      addr.add(t);
      continue;
    }
    lastWasAddress = false;
    final tc = t.replaceAll(RegExp(r'[\s　]+'), ''); // 「弁 理 士」のような字間の空白を無視して判定する
    // 7. 会社名
    if (reCompany.hasMatch(tc) ||
        reLegalEn.hasMatch(t) ||
        reCompanyEn.hasMatch(t)) {
      final strong = reLegal.hasMatch(tc) || reLegalEn.hasMatch(t);
      if (card.company.isEmpty || (strong && !companyStrong)) {
        // 「株式会社」などの法人格がある行を、「協会」「研究所」だけの行より優先する
        if (card.company.isNotEmpty) {
          rest.add(OcrLine(card.company, l.height, l.top, l.left));
        }
        card.company = t;
        companyStrong = strong;
      } else {
        rest.add(OcrLine(t, l.height, l.top, l.left));
      }
      continue;
    }
    // 9. 役職を先に判定（「部長」が部署判定に取られないように）
    // 英語の部署（Sales Department など）は、役職の語を含んでいても部署にする
    if (reDeptEn.hasMatch(t) && t.length <= 50 && card.department.isEmpty) {
      card.department = t;
      continue;
    }
    // 役職と氏名が同じ行に読み取られたとき（「弁理士 若崎義和」「山田太郎 代表取締役」）は、
    // 役職と氏名に分け、氏名の部分は氏名の候補に回す
    final tn = splitTitleAndName(tc, reTitle, reDept, reCompany);
    if (tn != null) {
      if (card.title.isEmpty) {
        card.title = tn.title;
      } else if (!card.title.contains(tn.title)) {
        card.title = '${card.title} ${tn.title}';
      }
      rest.add(OcrLine(tn.name, l.height, l.top, l.left));
      continue;
    }
    if ((reTitle.hasMatch(tc) && tc.length <= 20) ||
        (reTitleEn.hasMatch(t) && t.length <= 45)) {
      if (card.title.isEmpty) {
        card.title = tc.length <= 6 ? tc : t;
      } else if (!card.title.contains(t) &&
          card.title.length + t.length <= 30) {
        card.title = '${card.title} $t'; // 役職が2行に分かれているとき（氏名・会社名に回さない）
      }
      continue;
    }
    // 8. 部署
    if (reDept.hasMatch(tc) && tc.length <= 20) {
      if (card.department.isEmpty) {
        card.department = t;
        continue;
      }
    }
    rest.add(OcrLine(t, l.height, l.top, l.left));
  }
  card.address = addr.join(' ');
  // 読み取りの誤りを直す: 郵便マーク「〒」が「T」「丁」と読まれる、メールの「.jp」などの点が抜ける、
  // 会社名の先頭にロゴが「の」と読まれて付く
  card.address = card.address.replaceAllMapped(
    RegExp(r'(?:^|(?<=\s))[TＴ丁]\s*(\d{3}-\d{4})'),
    (m) => '〒${m[1]}',
  );
  card.email = card.email.replaceAllMapped(
    RegExp(r'\.(ne|co|or|ac|go|ed|ad|gr)(jp)$', caseSensitive: false),
    (m) => '.${m[1]}.${m[2]}',
  );
  card.company = card.company.replaceFirstMapped(
    RegExp(r'^[のノ©®◎○●◇◆□■△▽☆★]\s*(?=[一-鿿]{3})'),
    (_) => '',
  );

  // 10. 氏名：残りのうち2〜8文字で数字・記号を含まない、いちばん大きい行
  OcrLine? best;
  for (final l in rest) {
    // 先頭・末尾の読点などは、判定の前に取り除く（「山田太郎、」を氏名として見つけるため）
    final compact = trimStrayMarks(l.text).replaceAll(RegExp(r'\s'), '');
    // 仮名だけの短い行（「わか」「ざき」のような、名刺に印刷されたふりがな）は氏名にしない
    final kanaOnlyShort =
        compact.length <= 4 && RegExp(r'^[ぁ-ゖァ-ヶー]+$').hasMatch(compact);
    final jaOk =
        !kanaOnlyShort &&
        compact.length >= 2 &&
        compact.length <= 8 &&
        !RegExp(r'[0-9@:/.,()\-]').hasMatch(compact) &&
        !reTitle.hasMatch(compact) &&
        !reDept.hasMatch(compact);
    // 英字の氏名：「John Smith」「Mary Ann Lee」「Dr. Taro Yamada」のような、頭が大文字の2〜4語
    // 「Jane Doe, PhD」の資格、「van」「de」などの小文字の語、「Jr.」「III」も氏名として認める
    final core = trimStrayMarks(l.text).replaceFirst(
      RegExp(r',\s*[A-Z][A-Za-z.]{1,6}(?:\s*,\s*[A-Z][A-Za-z.]{1,6})*$'),
      '',
    );
    final words = core.split(RegExp(r'\s+'));
    final capWords = words
        .where((w) => RegExp(r"^(?:[A-Z][A-Za-z'\-]+\.?|[A-Z]\.)$").hasMatch(w))
        .length;
    final enOk =
        words.length >= 2 &&
        words.length <= 5 &&
        capWords >= 2 &&
        words.every(
          (w) =>
              RegExp(r"^(?:[A-Z][A-Za-z'\-]+\.?|[A-Z]\.)$").hasMatch(w) ||
              RegExp(
                r'^(?:van|von|de|da|del|della|der|den|di|du|la|le|bin|binti|al|Jr\.?|Sr\.?|II|III|IV)$',
              ).hasMatch(w),
        ) &&
        !reCompany.hasMatch(l.text) &&
        !reLegalEn.hasMatch(l.text) &&
        !reCompanyEn.hasMatch(l.text) &&
        !reNameTailEn.hasMatch(l.text) &&
        !reDeptEn.hasMatch(l.text) &&
        !reTitleEn.hasMatch(l.text) &&
        !reTitle.hasMatch(l.text);
    final ok = jaOk || enOk;
    if (ok && (best == null || l.height > best.height)) best = l;
  }
  if (best != null) {
    card.name = best.text;
    rest.remove(best);
  }
  // 名刺に印刷されたふりがな（仮名だけで、氏名より小さい文字の行）を、よみがなにする。
  // 「わか」「ざき」のように行が分かれていることがあるので、氏名の近くにあるものを左から順に合わせる。
  if (best != null) {
    final found = <OcrLine>[];
    for (final l in rest) {
      final c = l.text.replaceAll(RegExp(r'[\s　]+'), '');
      final near =
          l.top >= best.top - best.height * 1.8 &&
          l.top <= best.top + best.height * 0.5;
      if (c.length >= 2 &&
          c.length <= 14 &&
          RegExp(r'^[ぁ-ゖァ-ヶー]+$').hasMatch(c) &&
          l.height < best.height &&
          near) {
        found.add(l);
      }
    }
    if (found.isNotEmpty) {
      found.sort((a, b) => a.left.compareTo(b.left));
      card.nameKana = found
          .map((l) => l.text.replaceAll(RegExp(r'[\s　]+'), ''))
          .join()
          .replaceAllMapped(
            RegExp(r'[ァ-ヶ]'),
            (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0x60),
          );
      rest.removeWhere(found.contains);
    }
  }
  // 会社名の記号が見つからなかったときは、残りの行のうち最も上にある3文字以上の行を会社名の候補にする
  if (card.company.isEmpty) {
    OcrLine? top;
    for (final l in rest) {
      final c = l.text.replaceAll(RegExp(r'\s'), '');
      if (c.length >= 3 &&
          RegExp(r'[぀-ヿ一-鿿]').hasMatch(c) &&
          !RegExp(r'[0-9@]').hasMatch(c) &&
          !reTitle.hasMatch(c) &&
          !reDept.hasMatch(c) &&
          // キャッチコピー（「未来サービス創造企業」等）を会社名にしないため、社名らしい語尾のある行だけ
          reNameTail.hasMatch(c) &&
          (top == null || l.top < top.top))
        top = l;
    }
    if (top != null) {
      card.company = top.text;
      rest.remove(top);
    }
  }
  // 英語の名刺：社名に多い語（Solutions、Consulting など）を含む、いちばん上の行を会社名の候補にする
  if (card.company.isEmpty) {
    OcrLine? top;
    for (final l in rest) {
      final t = l.text.trim();
      if (t.length >= 3 &&
          reNameTailEn.hasMatch(t) &&
          !RegExp(r'[0-9@]').hasMatch(t) &&
          !reTitleEn.hasMatch(t) &&
          !reDeptEn.hasMatch(t) &&
          (top == null || l.top < top.top)) {
        top = l;
      }
    }
    if (top != null) {
      card.company = top.text;
      rest.remove(top);
    }
  }
  // OCRの誤読の補正（保存する文字に対して）
  card.name = fixName(card.name);
  card.company = fixCompany(card.company);
  card.department = fixText(card.department);
  card.title = fixText(card.title);
  card.address = fixAddress(card.address);
  // 判定できなかった行はメモ欄へ（情報が消えない）
  card.memo = rest.map((l) => l.text).join('\n');
  return card;
}

/// 役職と氏名が1行になっているとき、役職と氏名に分ける（分けられなければ null）。
/// 例：「弁理士若崎義和」→（弁理士, 若崎義和）、「山田太郎代表取締役」→（代表取締役, 山田太郎）。
/// 空白を取り除いた文字（tc）で判定する。
({String title, String name})? splitTitleAndName(
  String tc,
  RegExp reTitle,
  RegExp reDept,
  RegExp reCompany,
) {
  if (tc.length > 20) return null;
  bool nameLike(String s) =>
      RegExp(r'^[一-鿿々ぁ-ゖァ-ヶー]{2,6}$').hasMatch(s) &&
      !reTitle.hasMatch(s) &&
      !reDept.hasMatch(s) &&
      !reCompany.hasMatch(s);
  final ms = reTitle.allMatches(tc).toList();
  if (ms.isEmpty) return null;
  // 先頭から続く役職（「代表取締役社長」のように、いくつかの語が続くことがある）
  var end = 0;
  for (final m in ms) {
    if (m.start != end) break;
    end = m.end;
  }
  if (end > 0 && nameLike(tc.substring(end))) {
    return (title: tc.substring(0, end), name: tc.substring(end));
  }
  // 末尾まで続く役職
  var start = tc.length;
  for (final m in ms.reversed) {
    if (m.end != start) break;
    start = m.start;
  }
  if (start < tc.length && nameLike(tc.substring(0, start))) {
    return (title: tc.substring(start), name: tc.substring(0, start));
  }
  return null;
}
