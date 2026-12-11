// データモデル（設計書 §6 のMVP部分）。端末内に保存するため、すべてJSONに変換できる。

/// 希望の値（○ / △ / ×）。
enum Avail { ok, maybe, ng }

extension AvailLabel on Avail {
  String get mark => switch (this) { Avail.ok => '○', Avail.maybe => '△', Avail.ng => '×' };
}

/// 未提出者の扱い（設計書 §18.2）。
enum UnsubmittedPolicy { exclude, maybe, ok }

extension UnsubmittedPolicyLabel on UnsubmittedPolicy {
  String get label => switch (this) {
        UnsubmittedPolicy.exclude => '入れない（候補には表示）',
        UnsubmittedPolicy.maybe => '△扱い',
        UnsubmittedPolicy.ok => '○扱い',
      };
}

enum PeriodStatus { collecting, draft, published }

/// 打刻の時刻の丸め方（丸め単位が1分のときは影響しない）。
/// employee：出勤は切り捨て・退勤は切り上げ（働いた分が多めに数えられる）
/// nearest：四捨五入
/// employer：出勤は切り上げ・退勤は切り捨て（1日ごとの切り捨ては、賃金の不足につながるおそれがある）
enum RoundMode { employee, nearest, employer }

extension RoundModeLabel on RoundMode {
  String get label => switch (this) {
        RoundMode.employee => '出勤は切り捨て・退勤は切り上げ（スタッフに有利）',
        RoundMode.nearest => '四捨五入',
        RoundMode.employer => '出勤は切り上げ・退勤は切り捨て（お店に有利）',
      };
}

/// 打刻の記録（出勤〜退勤）。退勤を打刻するまでは outAt が null。
class TimeRecord {
  TimeRecord({required this.id, required this.staffId, required this.inAt, this.outAt, this.edited = false});

  final String id;
  final String staffId;
  DateTime inAt;
  DateTime? outAt;
  bool edited; // 店長が直した記録

  Map<String, dynamic> toJson() => {
        'id': id,
        'staff': staffId,
        'in': inAt.toUtc().toIso8601String(),
        'out': outAt?.toUtc().toIso8601String(),
        'edited': edited,
      };

  factory TimeRecord.fromJson(Map<String, dynamic> j) => TimeRecord(
        id: j['id'] as String,
        staffId: j['staff'] as String,
        inAt: DateTime.parse(j['in'] as String).toLocal(),
        outAt: j['out'] == null ? null : DateTime.parse(j['out'] as String).toLocal(),
        edited: (j['edited'] as bool?) ?? false,
      );
}

/// 打刻の修正の履歴（誰の、いつ、何をどう直したか）。
class EditLogEntry {
  EditLogEntry({required this.at, required this.staffId, required this.text});

  final DateTime at;
  final String staffId;
  final String text;

  Map<String, dynamic> toJson() => {'at': at.toUtc().toIso8601String(), 'staff': staffId, 'text': text};

  factory EditLogEntry.fromJson(Map<String, dynamic> j) => EditLogEntry(
        at: DateTime.parse(j['at'] as String).toLocal(),
        staffId: j['staff'] as String,
        text: j['text'] as String,
      );
}

/// 日曜・祝日に働いた分の給与の扱い（設計書 §21.4、§20.3 の 6-24）。
/// none：通常どおり（割増なし）／extra：店独自の休日手当（率を指定）／legal：法定休日として35%。
enum HolidayPay { none, extra, legal, hourly, daily }

extension HolidayPayLabel on HolidayPay {
  String get label => switch (this) {
        HolidayPay.none => '通常どおり（割増なし）',
        HolidayPay.extra => '休日手当として割増する（率を決める）',
        HolidayPay.legal => '法定休日として扱う（35%）',
        HolidayPay.hourly => '金額で決める（1時間あたり）',
        HolidayPay.daily => '金額で決める（1日あたり）',
      };
}

/// 文字列の長さを制限して、前後の空白を取り除く（入力の検証）。
String cleanText(String s, {int max = 30}) {
  final t = s.replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), '').trim();
  return t.length > max ? t.substring(0, max) : t;
}

class ShiftType {
  ShiftType({
    required this.id,
    required this.name,
    required this.startMin,
    required this.endMin,
    required this.breakMin,
    this.colorIndex = 0,
  });

  final String id;
  String name;
  int startMin; // 0:00からの分
  int endMin; // 0:00からの分（開始以下なら翌日扱い）
  int breakMin;
  int colorIndex;

  /// 拘束時間（分）。終了が開始以下なら日をまたぐ勤務とみなす。
  int get spanMin => endMin > startMin ? endMin - startMin : endMin + 24 * 60 - startMin;

  /// 実働（分）。
  int get workMin => (spanMin - breakMin).clamp(0, 24 * 60);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'start': startMin,
        'end': endMin,
        'break': breakMin,
        'color': colorIndex,
      };

  factory ShiftType.fromJson(Map<String, dynamic> j) => ShiftType(
        id: j['id'] as String,
        name: j['name'] as String,
        startMin: j['start'] as int,
        endMin: j['end'] as int,
        breakMin: j['break'] as int,
        colorIndex: (j['color'] as int?) ?? 0,
      );
}

/// シフトの期間（締め日にあわせる）。closingDay: 0=末日（月ごと）、1〜28=毎月その日が締め日。
/// 期間は「終わる月」の名前で呼ぶ。year・month は、その終わる月。
/// 例：20日締めの 2027年1月分 = 2026/12/21〜2027/1/20。
(DateTime start, DateTime end) periodRange(int closingDay, int year, int month) {
  if (closingDay < 1 || closingDay > 28) {
    return (DateTime(year, month, 1), DateTime(year, month + 1, 0));
  }
  return (DateTime(year, month - 1, closingDay + 1), DateTime(year, month, closingDay));
}

/// その日を含む期間の、終わる月（year, month）。
(int, int) periodLabelOf(int closingDay, DateTime date) {
  if (closingDay < 1 || closingDay > 28 || date.day <= closingDay) {
    final d = DateTime(date.year, date.month, 1);
    return (d.year, d.month);
  }
  final d = DateTime(date.year, date.month + 1, 1);
  return (d.year, d.month);
}

String _ymdText(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// お店の設定にしたがって、その日を含む期間（最初の日, 最後の日）を出す。
/// 月ごと：締め日にあわせる。日数ごと：anchor から日数ずつ区切る。10日ごと：1〜10日、11〜20日、21日〜末日。
(DateTime start, DateTime end) rangeContaining(Store? store, DateTime date) {
  final d = DateTime(date.year, date.month, date.day);
  final mode = store?.periodMode ?? 'month';
  if (mode == 'days') {
    final n = store!.periodDays.clamp(7, 31);
    final a = store.periodAnchor ?? DateTime(2024, 1, 1);
    final anchor = DateTime(a.year, a.month, a.day);
    final k = (d.difference(anchor).inDays / n).floor();
    final s = DateTime(anchor.year, anchor.month, anchor.day + k * n);
    return (s, DateTime(s.year, s.month, s.day + n - 1));
  }
  if (mode == 'jun') {
    if (d.day <= 10) return (DateTime(d.year, d.month, 1), DateTime(d.year, d.month, 10));
    if (d.day <= 20) return (DateTime(d.year, d.month, 11), DateTime(d.year, d.month, 20));
    return (DateTime(d.year, d.month, 21), DateTime(d.year, d.month + 1, 0));
  }
  final (y, m) = periodLabelOf(store?.closingDay ?? 0, d);
  return periodRange(store?.closingDay ?? 0, y, m);
}

/// 休日出勤の対象にできる日の種類。
const holidayDayKeys = {'sun', 'sat', 'hol', 'closed'};
const defaultHolidayDays = {'sun', 'hol'};

class Store {
  Store({
    required this.name,
    required this.industry,
    required this.closedWeekdays,
    required this.openMin,
    required this.closeMin,
    this.closedOnHolidays = false,
    this.holidayPay = HolidayPay.none,
    this.holidayExtraPercent = 25,
    this.punchRoundMin = 1,
    this.roundMode = RoundMode.employee,
    this.autoBreak = true,
    this.closingDay = 0,
    this.periodMode = 'month',
    this.periodDays = 7,
    this.periodAnchor,
    this.deadlineDaysBefore,
    this.punchLat,
    this.punchLng,
    this.punchRadius = 200,
    Set<String>? holidayDays,
    this.holidayAmountYen = 0,
    Set<String>? closedDates,
    Set<String>? openDates,
  })  : holidayDays = holidayDays ?? {...defaultHolidayDays},
        closedDates = closedDates ?? <String>{},
        openDates = openDates ?? <String>{};

  String name;
  String industry;
  Set<int> closedWeekdays; // DateTime.weekday（1=月 … 7=日）
  int openMin;
  int closeMin;
  bool closedOnHolidays; // 祝日は休む（シフトの枠を作らない）
  HolidayPay holidayPay; // 日曜・祝日に働いた分の給与の扱い
  int holidayExtraPercent; // holidayPay が extra のときの割増率（%）
  int punchRoundMin; // 打刻の丸め単位（分）。1・5・10・15・30
  RoundMode roundMode;
  bool autoBreak; // 実働から休憩を自動で差し引く
  int closingDay; // 締め日。0=末日、1〜28=毎月その日。シフトの期間は、締め日にあわせる
  String periodMode; // シフトの期間の種類：'month'=月ごと（締め日あり）、'days'=日数で区切る（1週間・15日など）、'jun'=10日ごと（1〜10日・11〜20日・21日〜末日）
  int periodDays; // periodMode が 'days' のときの、1期間の日数（7〜31）
  DateTime? periodAnchor; // periodMode が 'days' のとき、どれかの期間の最初の日（ここから日数ごとに区切る）
  double? punchLat; // お店の場所。スタッフのページでの、GPSの打刻に使う（null=GPSでの打刻は、使わない）
  double? punchLng;
  int punchRadius; // 打刻できる距離（m）
  Set<String> holidayDays; // 休日出勤の対象にする日：'sun' 日曜、'sat' 土曜、'hol' 祝日、'closed' 会社の休み
  int holidayAmountYen; // 休日手当が金額のとき（1時間あたり／1日あたり）の円
  Set<String> closedDates; // 臨時休業の日（yyyy-MM-dd）。曜日の定休に、足して休みにする
  Set<String> openDates; // 臨時営業の日（yyyy-MM-dd）。定休日・祝日でも、この日は営業する
  int? deadlineDaysBefore; // 次の期間の希望の提出期限を、今の期間の締め日の何日前にするか（null=自動で決めない）

  Map<String, dynamic> toJson() => {
        'name': name,
        'industry': industry,
        'closed': closedWeekdays.toList()..sort(),
        'open': openMin,
        'close': closeMin,
        'closedOnHolidays': closedOnHolidays,
        'holidayPay': holidayPay.name,
        'holidayExtraPercent': holidayExtraPercent,
        'punchRoundMin': punchRoundMin,
        'roundMode': roundMode.name,
        'autoBreak': autoBreak,
        'closingDay': closingDay,
        'periodMode': periodMode,
        'periodDays': periodDays,
        'periodAnchor': periodAnchor == null ? null : '${periodAnchor!.year}-${periodAnchor!.month.toString().padLeft(2, '0')}-${periodAnchor!.day.toString().padLeft(2, '0')}',
        'deadlineDaysBefore': deadlineDaysBefore,
        'punchLat': punchLat,
        'punchLng': punchLng,
        'punchRadius': punchRadius,
        'holidayDays': holidayDays.toList()..sort(),
        'holidayAmountYen': holidayAmountYen,
        'closedDates': closedDates.toList()..sort(),
        'openDates': openDates.toList()..sort(),
      };

  factory Store.fromJson(Map<String, dynamic> j) => Store(
        name: j['name'] as String,
        industry: j['industry'] as String,
        closedWeekdays: ((j['closed'] as List?) ?? const []).cast<int>().toSet(),
        openMin: j['open'] as int,
        closeMin: j['close'] as int,
        // 古い版のデータにはない項目は、既定値で補う。
        closedOnHolidays: (j['closedOnHolidays'] as bool?) ?? false,
        holidayPay: HolidayPay.values.asNameMap()[j['holidayPay']] ?? HolidayPay.none,
        holidayExtraPercent: ((j['holidayExtraPercent'] as int?) ?? 25).clamp(0, 100),
        punchRoundMin: const {1, 5, 10, 15, 30}.contains(j['punchRoundMin']) ? j['punchRoundMin'] as int : 1,
        roundMode: RoundMode.values.asNameMap()[j['roundMode']] ?? RoundMode.employee,
        autoBreak: (j['autoBreak'] as bool?) ?? true,
        closingDay: (j['closingDay'] as int?) != null && (j['closingDay'] as int) >= 1 && (j['closingDay'] as int) <= 28 ? j['closingDay'] as int : 0,
        periodMode: const {'month', 'days', 'jun'}.contains(j['periodMode']) ? j['periodMode'] as String : 'month',
        periodDays: ((j['periodDays'] as int?) ?? 7).clamp(7, 31),
        periodAnchor: j['periodAnchor'] == null ? null : DateTime.tryParse(j['periodAnchor'] as String),
        deadlineDaysBefore: (j['deadlineDaysBefore'] as int?)?.clamp(0, 60),
        punchLat: (j['punchLat'] as num?)?.toDouble(),
        punchLng: (j['punchLng'] as num?)?.toDouble(),
        punchRadius: ((j['punchRadius'] as int?) ?? 200).clamp(20, 2000),
        holidayDays: j['holidayDays'] == null ? null : ((j['holidayDays'] as List).map((e) => '$e').where(holidayDayKeys.contains).toSet()),
        holidayAmountYen: ((j['holidayAmountYen'] as int?) ?? 0).clamp(0, 1000000),
        closedDates: ((j['closedDates'] as List?) ?? const []).map((e) => '$e').toSet(),
        openDates: ((j['openDates'] as List?) ?? const []).map((e) => '$e').toSet(),
      );
}

class Staff {
  Staff({
    required this.id,
    required this.name,
    this.maxConsecutive = 5,
    this.maxPerWeek,
    Set<String>? allowedShiftTypeIds,
    Set<int>? fixedOffWeekdays,
    this.active = true,
    this.pinHash,
    this.pinSalt,
    this.pinFails = 0,
    this.pinLockedUntil,
  })  : allowedShiftTypeIds = allowedShiftTypeIds ?? <String>{},
        fixedOffWeekdays = fixedOffWeekdays ?? <int>{};

  final String id;
  String name;
  int maxConsecutive;
  int? maxPerWeek;
  Set<String> allowedShiftTypeIds; // 空なら全区分
  Set<int> fixedOffWeekdays;
  bool active;
  String? pinHash; // 打刻用のPIN（ハッシュ化して保存）。未設定なら null
  String? pinSalt;
  int pinFails;
  DateTime? pinLockedUntil;

  bool get hasPin => pinHash != null && pinSalt != null;

  bool canWorkType(String typeId) => allowedShiftTypeIds.isEmpty || allowedShiftTypeIds.contains(typeId);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'maxConsecutive': maxConsecutive,
        'maxPerWeek': maxPerWeek,
        'allowed': allowedShiftTypeIds.toList(),
        'fixedOff': fixedOffWeekdays.toList(),
        'active': active,
        'pinHash': pinHash,
        'pinSalt': pinSalt,
        'pinFails': pinFails,
        'pinLockedUntil': pinLockedUntil?.toUtc().toIso8601String(),
      };

  factory Staff.fromJson(Map<String, dynamic> j) => Staff(
        id: j['id'] as String,
        name: j['name'] as String,
        maxConsecutive: (j['maxConsecutive'] as int?) ?? 5,
        maxPerWeek: j['maxPerWeek'] as int?,
        allowedShiftTypeIds: ((j['allowed'] as List?) ?? const []).cast<String>().toSet(),
        fixedOffWeekdays: ((j['fixedOff'] as List?) ?? const []).cast<int>().toSet(),
        active: (j['active'] as bool?) ?? true,
        pinHash: j['pinHash'] as String?,
        pinSalt: j['pinSalt'] as String?,
        pinFails: (j['pinFails'] as int?) ?? 0,
        pinLockedUntil: j['pinLockedUntil'] == null ? null : DateTime.tryParse(j['pinLockedUntil'] as String)?.toLocal(),
      );
}

class Assignment {
  Assignment({required this.day, required this.shiftTypeId, required this.staffId, this.locked = false});

  final int day; // 月の何日
  final String shiftTypeId;
  final String staffId;
  bool locked; // 手動で入れた割当。作り直しても残る

  Map<String, dynamic> toJson() => {'day': day, 'type': shiftTypeId, 'staff': staffId, 'locked': locked};

  factory Assignment.fromJson(Map<String, dynamic> j) => Assignment(
        day: j['day'] as int,
        shiftTypeId: j['type'] as String,
        staffId: j['staff'] as String,
        locked: (j['locked'] as bool?) ?? false,
      );
}

class Period {
  Period({
    required this.id,
    required this.year,
    required this.month,
    this.status = PeriodStatus.collecting,
    this.policy = UnsubmittedPolicy.exclude,
    Map<String, Map<int, Avail>>? availability,
    Map<String, Map<int, (int, int)>>? availTimes,
    Set<String>? submitted,
    List<Assignment>? assignments,
    this.publishedAt,
    this.deadline,
    Map<String, String>? notes,
    this.closingDay = 0,
    this.deadlineAuto = false,
    this.serverSynced = false,
    Map<String, String>? pulledAt,
    this.startDate,
    this.endDate,
  })  : notes = notes ?? {},
        pulledAt = pulledAt ?? {},
        availability = availability ?? {},
        availTimes = availTimes ?? {},
        submitted = submitted ?? <String>{},
        assignments = assignments ?? [];

  final String id;
  final int year; // 期間の終わる月（締め日が末日なら、その月）
  final int month;
  final DateTime? startDate; // 月ごと以外の期間（1週間・15日など）の、最初の日。月ごとの期間は null（年・月・締め日で決まる）
  final DateTime? endDate; // 同じく、最後の日
  final int closingDay; // この期間を作ったときの締め日（0=末日）。あとで設定を変えても、作成済みの期間は変わらない
  Map<String, String> pulledAt; // staffId -> 最後に取り込んだ、サーバーでの提出日時（同じ提出は、取り込み直さない）
  bool serverSynced; // スタッフのページ用に、サーバーへ送ったことがあるか（あれば、変更を自動で送る）
  bool deadlineAuto; // 提出期限を、設定から自動で入れたか（手で決めたら false）
  PeriodStatus status;
  UnsubmittedPolicy policy;
  Map<String, Map<int, Avail>> availability; // staffId -> day -> 希望
  Map<String, Map<int, (int, int)>> availTimes; // staffId -> day -> 出られる時間帯（0時からの分。開始, 終了）。なければ終日
  Set<String> submitted;
  List<Assignment> assignments;
  DateTime? publishedAt;
  DateTime? deadline; // 希望を出せる最後の日（日本時間）。サーバーへ送る
  Map<String, String> notes; // スタッフがサーバーで書いた「ひとこと」

  /// 月ごと以外の期間（日数で区切る・10日ごと）か。
  bool get isCustom => startDate != null && endDate != null;

  DateTime get start => isCustom ? startDate! : periodRange(closingDay, year, month).$1;
  DateTime get end => isCustom ? endDate! : periodRange(closingDay, year, month).$2;

  /// ある日付が、期間の何日目か（期間の外でも、数える。前は 0 以下、後ろは length より大きい）。
  int dayNumberOf(DateTime d) => DateTime(d.year, d.month, d.day).difference(start).inDays + 1;

  /// 期間の日数。日は 1 から数える（1 = 期間の最初の日）。
  int get length => end.difference(start).inDays + 1;

  /// 期間の day 日目の日付。
  DateTime date(int day) => DateTime(start.year, start.month, start.day + day - 1);

  /// その日付が、期間の何日目か。期間の外なら null。
  int? indexOf(DateTime d) {
    final x = DateTime(d.year, d.month, d.day);
    if (x.isBefore(start) || x.isAfter(end)) return null;
    return DateTime(x.year, x.month, x.day).difference(start).inDays + 1;
  }

  /// 締め日が末日なら 1日・2日…。月をまたぐ期間では、期間の最初の日と、月の1日だけ「月/日」。
  String dayText(int day) {
    final d = date(day);
    if (closingDay == 0 && !isCustom) return '${d.day}';
    return (day == 1 || d.day == 1) ? '${d.month}/${d.day}' : '${d.day}';
  }

  /// ふつうの月（締め日が末日）か。月をまたぐ期間のときは、サーバーに、最初の日と最後の日も送る。
  bool get supportsServer => closingDay == 0 && !isCustom;

  String get label => isCustom ? '${start.month}/${start.day}〜${end.month}/${end.day}' : '$year年$month月';

  /// ファイル名・識別に使う短い印。月ごとは「202701」、それ以外は最初の日「20270104」。
  String get fileKey => isCustom ? '${start.year}${start.month.toString().padLeft(2, '0')}${start.day.toString().padLeft(2, '0')}' : '$year${month.toString().padLeft(2, '0')}';

  /// 「1月」、月をまたぐときは「1月分（12/21〜1/20）」。
  String get shortLabel => isCustom ? label : closingDay == 0 ? '$month月' : '$month月分（${start.month}/${start.day}〜${end.month}/${end.day}）';

  Map<String, dynamic> toJson() => {
        'id': id,
        'year': year,
        'month': month,
        'status': status.name,
        'policy': policy.name,
        'availability': availability.map(
          (k, v) => MapEntry(k, v.map((d, a) => MapEntry(d.toString(), a.name))),
        ),
        'availTimes': availTimes.map((k, v) => MapEntry(k, v.map((d, t) => MapEntry(d.toString(), [t.$1, t.$2])))),
        'submitted': submitted.toList(),
        'assignments': assignments.map((a) => a.toJson()).toList(),
        'publishedAt': publishedAt?.toIso8601String(),
        'serverSynced': serverSynced,
        'deadline': deadline == null ? null : '${deadline!.year}-${deadline!.month.toString().padLeft(2, '0')}-${deadline!.day.toString().padLeft(2, '0')}',
        'notes': notes,
        'closingDay': closingDay,
        'startDate': startDate == null ? null : _ymdText(startDate!),
        'endDate': endDate == null ? null : _ymdText(endDate!),
        'deadlineAuto': deadlineAuto,
        'pulledAt': pulledAt,
      };

  factory Period.fromJson(Map<String, dynamic> j) => Period(
        id: j['id'] as String,
        year: j['year'] as int,
        month: j['month'] as int,
        status: PeriodStatus.values.byName(j['status'] as String),
        policy: UnsubmittedPolicy.values.byName(j['policy'] as String),
        availability: ((j['availability'] as Map?) ?? const {}).map(
          (k, v) => MapEntry(
            k as String,
            (v as Map).map((d, a) => MapEntry(int.parse(d as String), Avail.values.byName(a as String))),
          ),
        ),
        availTimes: ((j['availTimes'] as Map?) ?? const {}).map(
          (k, v) => MapEntry(k as String, (v as Map).map((d, t) => MapEntry(int.parse(d as String), ((t as List)[0] as int, t[1] as int)))),
        ),
        submitted: ((j['submitted'] as List?) ?? const []).cast<String>().toSet(),
        assignments: ((j['assignments'] as List?) ?? const [])
            .map((e) => Assignment.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        serverSynced: (j['serverSynced'] as bool?) ?? false,
        publishedAt: j['publishedAt'] == null ? null : DateTime.tryParse(j['publishedAt'] as String),
        deadline: j['deadline'] == null ? null : DateTime.tryParse(j['deadline'] as String),
        notes: ((j['notes'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, '$v')),
        closingDay: (j['closingDay'] as int?) ?? 0,
        startDate: j['startDate'] == null ? null : DateTime.tryParse(j['startDate'] as String),
        endDate: j['endDate'] == null ? null : DateTime.tryParse(j['endDate'] as String),
        deadlineAuto: (j['deadlineAuto'] as bool?) ?? false,
        pulledAt: ((j['pulledAt'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, v as String)),
      );
}

/// アプリ全体のデータ。端末内に1つのJSONとして保存する。
class AppData {
  AppData({
    this.store,
    List<ShiftType>? shiftTypes,
    List<Staff>? staff,
    Map<int, Map<String, int>>? requirements,
    Map<String, Map<String, int>>? dayRequirements,
    Map<String, String>? dayNotes,
    List<Period>? periods,
    this.nextId = 1,
    List<TimeRecord>? records,
    List<EditLogEntry>? editLog,
    this.mgrPinHash,
    this.mgrPinSalt,
    this.mgrRecoveryHash,
    this.mgrRecoverySalt,
    this.mgrFails = 0,
    this.mgrLockedUntil,
    this.punchMode = false,
    this.serverUrl,
    this.qrToken,
    Map<String, String>? staffTokens,
    this.allowStaffViewAll = true,
  })  : staffTokens = staffTokens ?? {},
        records = records ?? [],
        editLog = editLog ?? [],
        shiftTypes = shiftTypes ?? [],
        staff = staff ?? [],
        requirements = requirements ?? {},
        dayRequirements = dayRequirements ?? {},
        dayNotes = dayNotes ?? {},
        periods = periods ?? [];

  static const schemaVersion = 1;

  Store? store;
  List<ShiftType> shiftTypes;
  List<Staff> staff;
  Map<int, Map<String, int>> requirements; // 曜日(1-7) -> 区分ID -> 必要人数
  Map<String, Map<String, int>> dayRequirements; // 日付（yyyy-MM-dd）-> 区分ID -> 必要人数。曜日ごとの標準を、その日だけ上書きする
  Map<String, String> dayNotes; // 日付（yyyy-MM-dd）-> メモ（端末の中だけ。サーバーには送らない）
  List<Period> periods;
  int nextId;
  List<TimeRecord> records; // 打刻の記録
  List<EditLogEntry> editLog; // 打刻の修正の履歴
  String? mgrPinHash; // 店長のPIN（ハッシュ化）。打刻の画面を終えるときなどに使う
  String? mgrPinSalt;
  String? mgrRecoveryHash; // 店長のPINを忘れたときの引き継ぎコード（ハッシュ化）
  String? mgrRecoverySalt;
  int mgrFails;
  DateTime? mgrLockedUntil;
  bool punchMode; // 打刻の画面を開いたまま（アプリを開き直しても、打刻の画面に戻る）
  String? qrToken; // お店に貼るQRコードの秘密の文字列（null=QRでの打刻は、使わない）
  String? serverUrl; // つなぐサーバーのURL（接続キーは、ここではなく安全な保管場所に入れる）
  Map<String, String> staffTokens; // スタッフID → 専用リンクのトークン（サーバーが作ったもの）
  bool allowStaffViewAll; // スタッフが、全員の確定シフトを見られる

  bool get hasManagerPin => mgrPinHash != null && mgrPinSalt != null;

  String newId(String prefix) => '$prefix${nextId++}';

  int need(int weekday, String typeId) => requirements[weekday]?[typeId] ?? 0;

  static String dayKey(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  /// その日の必要人数。日ごとの設定があればそれ、なければ曜日ごとの標準。
  int needOn(DateTime date, String typeId) {
    final o = dayRequirements[dayKey(date)];
    if (o != null && o.containsKey(typeId)) return o[typeId]!;
    return need(date.weekday, typeId);
  }

  String noteOn(DateTime date) => dayNotes[dayKey(date)] ?? '';

  bool hasDayOverride(DateTime date) => dayRequirements.containsKey(dayKey(date));

  ShiftType? typeById(String id) {
    for (final t in shiftTypes) {
      if (t.id == id) return t;
    }
    return null;
  }

  Staff? staffById(String id) {
    for (final s in staff) {
      if (s.id == id) return s;
    }
    return null;
  }

  List<Staff> get activeStaff => staff.where((s) => s.active).toList();

  Map<String, dynamic> toJson() => {
        'schema': schemaVersion,
        'store': store?.toJson(),
        'shiftTypes': shiftTypes.map((e) => e.toJson()).toList(),
        'staff': staff.map((e) => e.toJson()).toList(),
        'requirements': requirements.map((k, v) => MapEntry(k.toString(), v)),
        'dayRequirements': dayRequirements,
        'dayNotes': dayNotes,
        'periods': periods.map((e) => e.toJson()).toList(),
        'nextId': nextId,
        'records': records.map((e) => e.toJson()).toList(),
        'editLog': editLog.map((e) => e.toJson()).toList(),
        'mgrPinHash': mgrPinHash,
        'mgrPinSalt': mgrPinSalt,
        'mgrRecoveryHash': mgrRecoveryHash,
        'mgrRecoverySalt': mgrRecoverySalt,
        'mgrFails': mgrFails,
        'mgrLockedUntil': mgrLockedUntil?.toUtc().toIso8601String(),
        'punchMode': punchMode,
        'serverUrl': serverUrl,
        'qrToken': qrToken,
        'staffTokens': staffTokens,
        'allowStaffViewAll': allowStaffViewAll,
      };

  factory AppData.fromJson(Map<String, dynamic> j) {
    final schema = j['schema'] as int? ?? 0;
    if (schema > schemaVersion) {
      throw const FormatException('新しい版のアプリで保存されたデータです');
    }
    return AppData(
      store: j['store'] == null ? null : Store.fromJson((j['store'] as Map).cast<String, dynamic>()),
      shiftTypes: ((j['shiftTypes'] as List?) ?? const [])
          .map((e) => ShiftType.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      staff: ((j['staff'] as List?) ?? const []).map((e) => Staff.fromJson((e as Map).cast<String, dynamic>())).toList(),
      requirements: ((j['requirements'] as Map?) ?? const {}).map(
        (k, v) => MapEntry(int.parse(k as String), (v as Map).map((t, n) => MapEntry(t as String, n as int))),
      ),
      dayRequirements: ((j['dayRequirements'] as Map?) ?? const {}).map(
        (k, v) => MapEntry(k as String, (v as Map).map((t, n) => MapEntry(t as String, n as int))),
      ),
      dayNotes: ((j['dayNotes'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, '$v')),
      periods: ((j['periods'] as List?) ?? const [])
          .map((e) => Period.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      nextId: (j['nextId'] as int?) ?? 1,
      records: ((j['records'] as List?) ?? const [])
          .map((e) => TimeRecord.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      editLog: ((j['editLog'] as List?) ?? const [])
          .map((e) => EditLogEntry.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      mgrPinHash: j['mgrPinHash'] as String?,
      mgrPinSalt: j['mgrPinSalt'] as String?,
      mgrRecoveryHash: j['mgrRecoveryHash'] as String?,
      mgrRecoverySalt: j['mgrRecoverySalt'] as String?,
      mgrFails: (j['mgrFails'] as int?) ?? 0,
      mgrLockedUntil: j['mgrLockedUntil'] == null ? null : DateTime.tryParse(j['mgrLockedUntil'] as String)?.toLocal(),
      punchMode: (j['punchMode'] as bool?) ?? false,
      serverUrl: j['serverUrl'] as String?,
      qrToken: j['qrToken'] as String?,
      staffTokens: ((j['staffTokens'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, '$v')),
      allowStaffViewAll: (j['allowStaffViewAll'] as bool?) ?? true,
    );
  }
}
