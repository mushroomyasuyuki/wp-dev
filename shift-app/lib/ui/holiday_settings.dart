import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

/// 休日に働いた分を、給与でどう扱うか（休日出勤の扱い）。対象にする日と、割増率または金額を決める。
class HolidayPayEditor extends StatefulWidget {
  const HolidayPayEditor({super.key, required this.store, required this.onChanged});
  final Store store;
  final VoidCallback onChanged;

  @override
  State<HolidayPayEditor> createState() => _HolidayPayEditorState();
}

class _HolidayPayEditorState extends State<HolidayPayEditor> {
  late final TextEditingController _yen = TextEditingController(text: widget.store.holidayAmountYen == 0 ? '' : '${widget.store.holidayAmountYen}');

  @override
  void dispose() {
    _yen.dispose();
    super.dispose();
  }

  static const _dayLabels = {'sun': '日曜', 'sat': '土曜', 'hol': '祝日', 'closed': 'お店の休みの日'};

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final onChanged = widget.onChanged;
    return CardBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('休日出勤にする日（複数選べます）', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final e in _dayLabels.entries)
                FilterChip(
                  label: Text(e.value),
                  selected: store.holidayDays.contains(e.key),
                  onSelected: (v) {
                    v ? store.holidayDays.add(e.key) : store.holidayDays.remove(e.key);
                    onChanged();
                  },
                ),
            ],
          ),
          const SizedBox(height: 4),
          const Text('選んだ日に働いた分が、出力するCSVの「休日出勤」「休日割増率」「休日手当」に反映されます。「お店の休みの日」は、定休日と臨時休業の日です（臨時営業の日は含みません）。',
              style: TextStyle(fontSize: 12, color: C.muted, height: 1.5)),
          const Divider(height: 24),
          const Text('休日に働いた分の給与', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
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
          if (store.holidayPay == HolidayPay.hourly || store.holidayPay == HolidayPay.daily)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: TextField(
                controller: _yen,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(7)],
                decoration: InputDecoration(
                  labelText: store.holidayPay == HolidayPay.hourly ? '1時間あたりの休日手当（円）' : '1日あたりの休日手当（円）',
                  suffixText: '円',
                  border: const OutlineInputBorder(),
                ),
                onChanged: (v) {
                  store.holidayAmountYen = int.tryParse(v) ?? 0;
                  onChanged();
                },
              ),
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
