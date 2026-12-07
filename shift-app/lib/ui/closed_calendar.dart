import 'package:flutter/material.dart';

import '../app_state.dart';
import '../holidays.dart';
import '../models.dart';
import '../scheduler.dart';
import 'common.dart';

/// 休みの日を、カレンダーを見ながら決める。日付をタップすると、その日だけ休み／営業が切り替わる。
class ClosedCalendarCard extends StatefulWidget {
  const ClosedCalendarCard({super.key});

  @override
  State<ClosedCalendarCard> createState() => _ClosedCalendarCardState();
}

class _ClosedCalendarCardState extends State<ClosedCalendarCard> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  void _move(int delta) => setState(() => _month = DateTime(_month.year, _month.month + delta));

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final d = state.data;
    final store = d.store!;
    final first = DateTime(_month.year, _month.month);
    final length = DateTime(_month.year, _month.month + 1, 0).day;
    final lead = first.weekday % 7; // 日曜=0
    final cells = <DateTime?>[
      for (var i = 0; i < lead; i++) null,
      for (var day = 1; day <= length; day++) DateTime(_month.year, _month.month, day),
    ];
    while (cells.length % 7 != 0) {
      cells.add(null);
    }
    final extraClosed = store.closedDates.where((k) => k.startsWith('${_month.year}-${_month.month.toString().padLeft(2, '0')}-')).length;
    final extraOpen = store.openDates.where((k) => k.startsWith('${_month.year}-${_month.month.toString().padLeft(2, '0')}-')).length;

    return CardBox(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(tooltip: '前の月', onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left)),
              Expanded(child: Center(child: Text('${_month.year}年${_month.month}月', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)))),
              IconButton(tooltip: '次の月', onPressed: () => _move(1), icon: const Icon(Icons.chevron_right)),
            ],
          ),
          weekdayHeader(),
          const SizedBox(height: 4),
          GridView.count(
            crossAxisCount: 7,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            childAspectRatio: 1,
            children: [for (final date in cells) _cell(state, store, date)],
          ),
          const SizedBox(height: 8),
          const Text('日付をタップすると、その日だけ「休み」と「営業」が切り替わります。灰色が休みの日、「臨」は曜日の定休とちがう日です。',
              style: TextStyle(fontSize: 12, color: C.muted, height: 1.5)),
          if (extraClosed + extraOpen > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('この月の臨時：休み$extraClosed日・営業$extraOpen日', style: const TextStyle(fontSize: 12, color: C.muted)),
            ),
        ],
      ),
    );
  }

  Widget _cell(AppState state, Store store, DateTime? date) {
    if (date == null) return const SizedBox.shrink();
    final closed = isClosedDate(state.data, date);
    final special = closed != isClosedByRule(store, date);
    final holiday = holidayName(date);
    return Semantics(
      button: true,
      label: '${date.month}月${date.day}日${holiday == null ? '' : ' $holiday'} ${closed ? '休み' : '営業'}${special ? '（臨時）' : ''}。タップで切り替え',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => state.update((d) {
          setClosedOn(store, date, !closed);
          pruneClosedDayAssignments(d);
        }),
        child: Container(
          decoration: BoxDecoration(
            color: closed ? C.soft : Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: special ? C.accent : C.line, width: special ? 2 : 1),
          ),
          alignment: Alignment.center,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('${date.day}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: closed ? C.muted : dateTextColor(date))),
              Text(closed ? (special ? '臨休' : '休') : (special ? '臨営' : ''), style: const TextStyle(fontSize: 9, color: C.muted)),
            ],
          ),
        ),
      ),
    );
  }
}
