import 'package:flutter/material.dart';

import '../rules.dart';
import 'common.dart';

/// 出られる時間（0時からの分）の見せ方。「終日」「10:00〜15:00」「17:00〜翌2:00」。
String availTimeText((int, int)? t) {
  if (t == null) return '終日';
  String f(int m) => '${m >= 1440 ? '翌' : ''}${(m ~/ 60) % 24}:${(m % 60).toString().padLeft(2, '0')}';
  return '${f(t.$1)}〜${f(t.$2)}';
}

/// 1日分の「出られる時間」を選ぶ。キャンセルは null。「終日」は、結果の all が true。
Future<({bool all, int from, int to})?> editAvailTime(
  BuildContext context, {
  required String title,
  required int openMin,
  required int closeMin,
  (int, int)? current,
}) {
  return showDialog<({bool all, int from, int to})>(
    context: context,
    builder: (c) {
      String mode = current == null
          ? 'all'
          : (current.$1 == openMin && current.$2 == 720 && openMin < 720)
              ? 'am'
              : (current.$1 == 720 && current.$2 == closeMin && closeMin > 720)
                  ? 'pm'
                  : 'custom';
      var from = current?.$1 ?? openMin;
      var to = current?.$2 ?? closeMin;
      return StatefulBuilder(builder: (c, set) {
        Future<void> pickTime(bool start) async {
          final base = start ? from : to;
          final t = await showTimePicker(context: c, initialTime: TimeOfDay(hour: (base ~/ 60) % 24, minute: base % 60));
          if (t == null) return;
          final m = t.hour * 60 + t.minute;
          set(() {
            if (start) {
              from = m;
              if (to <= from) to += 1440;
              if (to > 2880) to = 2880;
            } else {
              to = m <= from ? m + 1440 : m; // 始まりより前なら、翌日の時刻
            }
          });
        }

        Widget radio(String v, String label) => ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              onTap: () => set(() => mode = v),
              leading: Icon(mode == v ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: mode == v ? C.accent : C.muted),
              title: Text(label),
            );

        return AlertDialog(
          title: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                radio('all', '終日'),
                if (openMin < 720) radio('am', '午前だけ（${hhmm(openMin)}〜12:00）'),
                if (closeMin > 720) radio('pm', '午後だけ（12:00〜${hhmm(closeMin)}）'),
                radio('custom', '時間を指定'),
                if (mode == 'custom')
                  Row(
                    children: [
                      OutlinedButton(onPressed: () => pickTime(true), child: Text(availTimeText((from, from + 1)).split('〜').first)),
                      const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('〜')),
                      OutlinedButton(onPressed: () => pickTime(false), child: Text(availTimeText((to - 1, to)).split('〜').last)),
                    ],
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('やめる')),
            FilledButton(
              onPressed: () => Navigator.pop(
                c,
                switch (mode) {
                  'am' => (all: false, from: openMin, to: 720),
                  'pm' => (all: false, from: 720, to: closeMin),
                  'custom' => (all: false, from: from, to: to),
                  _ => (all: true, from: 0, to: 0),
                },
              ),
              child: const Text('決める'),
            ),
          ],
        );
      });
    },
  );
}
