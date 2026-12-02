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

/// 日曜・祝日に働いた分の給与の扱い（設計書 §21.4、§20.3 の 6-24）。
/// none：通常どおり（割増なし）／extra：店独自の休日手当（率を指定）／legal：法定休日として35%。
enum HolidayPay { none, extra, legal }

extension HolidayPayLabel on HolidayPay {
  String get label => switch (this) {
        HolidayPay.none => '通常どおり（割増なし）',
        HolidayPay.extra => '休日手当として割増する（率を決める）',
        HolidayPay.legal => '法定休日として扱う（35%）',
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
  });

  String name;
  String industry;
  Set<int> closedWeekdays; // DateTime.weekday（1=月 … 7=日）
  int openMin;
  int closeMin;
  bool closedOnHolidays; // 祝日は休む（シフトの枠を作らない）
  HolidayPay holidayPay; // 日曜・祝日に働いた分の給与の扱い
  int holidayExtraPercent; // holidayPay が extra のときの割増率（%）

  Map<String, dynamic> toJson() => {
        'name': name,
        'industry': industry,
        'closed': closedWeekdays.toList()..sort(),
        'open': openMin,
        'close': closeMin,
        'closedOnHolidays': closedOnHolidays,
        'holidayPay': holidayPay.name,
        'holidayExtraPercent': holidayExtraPercent,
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
  })  : allowedShiftTypeIds = allowedShiftTypeIds ?? <String>{},
        fixedOffWeekdays = fixedOffWeekdays ?? <int>{};

  final String id;
  String name;
  int maxConsecutive;
  int? maxPerWeek;
  Set<String> allowedShiftTypeIds; // 空なら全区分
  Set<int> fixedOffWeekdays;
  bool active;

  bool canWorkType(String typeId) => allowedShiftTypeIds.isEmpty || allowedShiftTypeIds.contains(typeId);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'maxConsecutive': maxConsecutive,
        'maxPerWeek': maxPerWeek,
        'allowed': allowedShiftTypeIds.toList(),
        'fixedOff': fixedOffWeekdays.toList(),
        'active': active,
      };

  factory Staff.fromJson(Map<String, dynamic> j) => Staff(
        id: j['id'] as String,
        name: j['name'] as String,
        maxConsecutive: (j['maxConsecutive'] as int?) ?? 5,
        maxPerWeek: j['maxPerWeek'] as int?,
        allowedShiftTypeIds: ((j['allowed'] as List?) ?? const []).cast<String>().toSet(),
        fixedOffWeekdays: ((j['fixedOff'] as List?) ?? const []).cast<int>().toSet(),
        active: (j['active'] as bool?) ?? true,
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
    Set<String>? submitted,
    List<Assignment>? assignments,
    this.publishedAt,
  })  : availability = availability ?? {},
        submitted = submitted ?? <String>{},
        assignments = assignments ?? [];

  final String id;
  final int year;
  final int month;
  PeriodStatus status;
  UnsubmittedPolicy policy;
  Map<String, Map<int, Avail>> availability; // staffId -> day -> 希望
  Set<String> submitted;
  List<Assignment> assignments;
  DateTime? publishedAt;

  int get daysInMonth => DateTime(year, month + 1, 0).day;
  DateTime date(int day) => DateTime(year, month, day);
  String get label => '$year年$month月';

  Map<String, dynamic> toJson() => {
        'id': id,
        'year': year,
        'month': month,
        'status': status.name,
        'policy': policy.name,
        'availability': availability.map(
          (k, v) => MapEntry(k, v.map((d, a) => MapEntry(d.toString(), a.name))),
        ),
        'submitted': submitted.toList(),
        'assignments': assignments.map((a) => a.toJson()).toList(),
        'publishedAt': publishedAt?.toIso8601String(),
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
        submitted: ((j['submitted'] as List?) ?? const []).cast<String>().toSet(),
        assignments: ((j['assignments'] as List?) ?? const [])
            .map((e) => Assignment.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        publishedAt: j['publishedAt'] == null ? null : DateTime.tryParse(j['publishedAt'] as String),
      );
}

/// アプリ全体のデータ。端末内に1つのJSONとして保存する。
class AppData {
  AppData({
    this.store,
    List<ShiftType>? shiftTypes,
    List<Staff>? staff,
    Map<int, Map<String, int>>? requirements,
    List<Period>? periods,
    this.nextId = 1,
  })  : shiftTypes = shiftTypes ?? [],
        staff = staff ?? [],
        requirements = requirements ?? {},
        periods = periods ?? [];

  static const schemaVersion = 1;

  Store? store;
  List<ShiftType> shiftTypes;
  List<Staff> staff;
  Map<int, Map<String, int>> requirements; // 曜日(1-7) -> 区分ID -> 必要人数
  List<Period> periods;
  int nextId;

  String newId(String prefix) => '$prefix${nextId++}';

  int need(int weekday, String typeId) => requirements[weekday]?[typeId] ?? 0;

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
        'periods': periods.map((e) => e.toJson()).toList(),
        'nextId': nextId,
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
      periods: ((j['periods'] as List?) ?? const [])
          .map((e) => Period.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      nextId: (j['nextId'] as int?) ?? 1,
    );
  }
}
