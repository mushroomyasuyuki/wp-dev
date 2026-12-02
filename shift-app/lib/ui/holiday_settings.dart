import 'package:flutter/material.dart';

import '../models.dart';
import 'common.dart';

/// 「祝日は休む」の切り替え。
class HolidayClosedSwitch extends StatelessWidget {
  const HolidayClosedSwitch({super.key, required this.store, required this.onChanged});
  final Store store;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => CardBox(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('祝日は休む', style: TextStyle(fontSize: 15)),
          subtitle: const Text('オンにすると、祝日がシフトの枠から外れます（振替休日を含む）', style: TextStyle(fontSize: 12)),
          value: store.closedOnHolidays,
          onChanged: (v) {
            store.closedOnHolidays = v;
            onChanged();
          },
        ),
      );
}

/// 日曜・祝日に働いた分を、給与でどう扱うか（休日出勤の扱い）。
class HolidayPayEditor extends StatelessWidget {
  const HolidayPayEditor({super.key, required this.store, required this.onChanged});
  final Store store;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return CardBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('日曜・祝日に働いた分の給与', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          const Text('出力するCSVの「休日出勤」「休日割増率」に反映されます。土曜は対象外です。', style: TextStyle(fontSize: 12, color: C.muted, height: 1.5)),
          RadioGroup<HolidayPay>(
            groupValue: store.holidayPay,
            onChanged: (v) {
              if (v == null) return;
              store.holidayPay = v;
              onChanged();
            },
            child: Column(
              children: [
                for (final m in HolidayPay.values)
                  RadioListTile<HolidayPay>(
                    contentPadding: EdgeInsets.zero,
                    value: m,
                    title: Text(m.label, style: const TextStyle(fontSize: 14)),
                  ),
              ],
            ),
          ),
          if (store.holidayPay == HolidayPay.extra)
            Row(
              children: [
                const Expanded(child: Text('休日手当の割増率', style: TextStyle(fontSize: 14))),
                IconButton(
                  tooltip: '減らす',
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: () {
                    store.holidayExtraPercent = (store.holidayExtraPercent - 5).clamp(0, 100);
                    onChanged();
                  },
                ),
                SizedBox(width: 56, child: Text('${store.holidayExtraPercent}%', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
                IconButton(
                  tooltip: '増やす',
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: () {
                    store.holidayExtraPercent = (store.holidayExtraPercent + 5).clamp(0, 100);
                    onChanged();
                  },
                ),
              ],
            ),
          const SizedBox(height: 6),
          const Notice(
            '法律で35%以上の割増が必要なのは「法定休日」（週に1日の休み）に働いた分だけです。日曜や祝日が法定休日かどうかは、お店の決まり（就業規則）で決まります。迷うときは社会保険労務士などに確認してください。',
            kind: NoticeKind.info,
          ),
        ],
      ),
    );
  }
}
