// 法令に関わる目安のチェックと、表示用の小さな関数（設計書 §20.5）。

import 'holidays.dart';
import 'models.dart';

/// 労働基準法の休憩の目安：6時間を超えると45分以上、8時間を超えると60分以上。
/// 休憩を除いた労働時間（実働）で判定する。
int requiredBreakMin(int spanMin, int breakMin) {
  final work = spanMin - breakMin;
  if (work > 8 * 60) return 60;
  if (work > 6 * 60) return 45;
  return 0;
}

/// 休憩が足りないときの説明。足りていれば null。
String? breakWarning(ShiftType t) {
  final need = requiredBreakMin(t.spanMin, t.breakMin);
  if (t.breakMin >= need) return null;
  final hours = need == 60 ? '8時間' : '6時間';
  return '働く時間が$hoursを超えるので、$need分以上の休憩が必要です。';
}

/// 休憩を法定の目安に合わせたときの分。
int suggestedBreakMin(ShiftType t) {
  // 休憩を増やすと実働が減り、必要な休憩が変わることがあるため、
  // 今の値以上で、条件を満たす最小の値（今の値・45分・60分のいずれか）を選ぶ。
  for (final b in [t.breakMin, 45, 60]) {
    if (b >= t.breakMin && b >= requiredBreakMin(t.spanMin, b)) return b;
  }
  return 60;
}

String hhmm(int minutes) {
  final m = minutes % (24 * 60);
  return '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}';
}

/// "9:00" や "21:30" を分に変換する。不正なら null。
int? parseHhmm(String s) {
  final m = RegExp(r'^\s*(\d{1,2})[:：](\d{2})\s*$').firstMatch(s);
  if (m == null) return null;
  final h = int.parse(m.group(1)!);
  final mi = int.parse(m.group(2)!);
  if (h > 23 || mi > 59) return null;
  return h * 60 + mi;
}

String durationLabel(int minutes) {
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h時間' : '$h時間$m分';
}

/// 給与のための日の区分（祝日は曜日より優先する）。
enum DayKind { weekday, saturday, sunday, holiday }

DayKind dayKind(DateTime date) {
  if (isHoliday(date)) return DayKind.holiday;
  return switch (date.weekday) {
    DateTime.saturday => DayKind.saturday,
    DateTime.sunday => DayKind.sunday,
    _ => DayKind.weekday,
  };
}

String dayKindLabel(DayKind k) => switch (k) {
      DayKind.weekday => '平日',
      DayKind.saturday => '土曜',
      DayKind.sunday => '日曜',
      DayKind.holiday => '祝日',
    };

/// 日曜と祝日は「休日出勤」の対象になりうる日（土曜は含まない）。
bool isHolidayWorkDay(DateTime date) => date.weekday == DateTime.sunday || isHoliday(date);

/// その日に働いたときの休日割増率（%）。日曜・祝日以外は 0。
/// 法定休日の割増は最低35%。店独自の休日手当は、設定した率を使う。
int holidayPremiumPercent(Store store, DateTime date) {
  if (!isHolidayWorkDay(date)) return 0;
  return switch (store.holidayPay) {
    HolidayPay.none => 0,
    HolidayPay.extra => store.holidayExtraPercent,
    HolidayPay.legal => 35,
  };
}

const weekdayLabels = {1: '月', 2: '火', 3: '水', 4: '木', 5: '金', 6: '土', 7: '日'};
