import 'package:flutter/material.dart';

import '../models.dart';
import '../rules.dart';
import 'common.dart';

/// 勤務区分（早番・遅番など）と休憩の編集。休憩が法定の目安に足りないと警告する（設計書 §20.5）。
class ShiftTypeEditor extends StatefulWidget {
  const ShiftTypeEditor({super.key, required this.types, required this.onChanged, required this.newId});
  final List<ShiftType> types;
  final VoidCallback onChanged;
  final String Function() newId;

  @override
  State<ShiftTypeEditor> createState() => _ShiftTypeEditorState();
}

class _ShiftTypeEditorState extends State<ShiftTypeEditor> {
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final t in widget.types) ...[
          _TypeCard(
            key: ValueKey(t.id),
            type: t,
            canDelete: widget.types.length > 1,
            onChanged: () {
              setState(() {});
              widget.onChanged();
            },
            onDelete: () {
              setState(() => widget.types.remove(t));
              widget.onChanged();
            },
          ),
          const SizedBox(height: 10),
        ],
        if (widget.types.length < 4)
          OutlinedButton(
            onPressed: () {
              setState(() {
                widget.types.add(ShiftType(
                  id: widget.newId(),
                  name: '区分${widget.types.length + 1}',
                  startMin: 9 * 60,
                  endMin: 15 * 60,
                  breakMin: 0,
                  colorIndex: widget.types.length,
                ));
              });
              widget.onChanged();
            },
            child: const Text('＋ 区分を追加'),
          ),
      ],
    );
  }
}

class _TypeCard extends StatefulWidget {
  const _TypeCard({super.key, required this.type, required this.onChanged, required this.onDelete, required this.canDelete});
  final ShiftType type;
  final VoidCallback onChanged;
  final VoidCallback onDelete;
  final bool canDelete;

  @override
  State<_TypeCard> createState() => _TypeCardState();
}

class _TypeCardState extends State<_TypeCard> {
  late final name = TextEditingController(text: widget.type.name);
  late final start = TextEditingController(text: hhmm(widget.type.startMin));
  late final end = TextEditingController(text: hhmm(widget.type.endMin));
  late final brk = TextEditingController(text: '${widget.type.breakMin}');
  String? timeError;

  @override
  void dispose() {
    name.dispose();
    start.dispose();
    end.dispose();
    brk.dispose();
    super.dispose();
  }

  void _apply() {
    final t = widget.type;
    final n = cleanText(name.text, max: 10);
    if (n.isNotEmpty) t.name = n;
    final s = parseHhmm(start.text);
    final e = parseHhmm(end.text);
    final b = int.tryParse(brk.text.trim());
    setState(() {
      timeError = (s == null || e == null) ? '時刻は「9:00」の形で入れてください' : null;
    });
    if (s != null) t.startMin = s;
    if (e != null) t.endMin = e;
    if (b != null && b >= 0 && b <= 600) t.breakMin = b;
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.type;
    final warn = breakWarning(t);
    final (_, fg, border) = typeColors(t);
    return CardBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(width: 10, height: 10, decoration: BoxDecoration(color: border, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: name,
                  maxLength: 10,
                  decoration: const InputDecoration(labelText: '区分の名前', counterText: ''),
                  style: TextStyle(fontWeight: FontWeight.w700, color: fg),
                  onChanged: (_) => _apply(),
                ),
              ),
              if (widget.canDelete)
                IconButton(
                  tooltip: 'この区分を消す',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: widget.onDelete,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _field(start, '開始')),
              const SizedBox(width: 8),
              Expanded(child: _field(end, '終了')),
              const SizedBox(width: 8),
              Expanded(child: _field(brk, '休憩（分）', number: true)),
            ],
          ),
          if (timeError != null) ...[
            const SizedBox(height: 6),
            Text(timeError!, style: const TextStyle(color: C.badText, fontSize: 12)),
          ],
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: warn == null ? C.bg : C.badBg, borderRadius: BorderRadius.circular(8)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('実働 ${durationLabel(t.workMin)}（拘束${durationLabel(t.spanMin)} − 休憩${t.breakMin}分）',
                    style: const TextStyle(fontSize: 13)),
                const SizedBox(height: 2),
                if (warn == null)
                  Text(
                    t.breakMin == 0 ? '6時間以内なので、休憩は法律上は不要です。' : '休憩は法定の目安を満たしています。',
                    style: const TextStyle(fontSize: 12, color: C.okText),
                  )
                else
                  Row(
                    children: [
                      Expanded(child: Text(warn, style: const TextStyle(fontSize: 12, color: C.badText))),
                      TextButton(
                        onPressed: () {
                          final b = suggestedBreakMin(t);
                          brk.text = '$b';
                          _apply();
                        },
                        child: Text('${suggestedBreakMin(t)}分にする'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(TextEditingController c, String label, {bool number = false}) => TextField(
        controller: c,
        maxLength: 5,
        keyboardType: number ? TextInputType.number : TextInputType.datetime,
        decoration: InputDecoration(labelText: label, counterText: ''),
        onChanged: (_) => _apply(),
      );
}
