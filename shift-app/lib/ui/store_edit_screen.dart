import 'package:flutter/material.dart';

import '../models.dart';
import '../rules.dart';
import '../server_client.dart';
import 'common.dart';

/// お店の情報（名前・業種・営業時間）を、あとから直す。
class StoreEditScreen extends StatefulWidget {
  const StoreEditScreen({super.key});

  @override
  State<StoreEditScreen> createState() => _StoreEditScreenState();
}

class _StoreEditScreenState extends State<StoreEditScreen> {
  late final TextEditingController _name;
  late final TextEditingController _industry;
  late int _open;
  late int _close; // 開店より前の時刻にしたら、翌日の閉店として扱う（+1440）
  bool _init = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_init) return;
    _init = true;
    final s = AppScope.of(context).data.store!;
    _name = TextEditingController(text: s.name);
    _industry = TextEditingController(text: s.industry);
    _open = s.openMin;
    _close = s.closeMin;
  }

  @override
  void dispose() {
    _name.dispose();
    _industry.dispose();
    super.dispose();
  }

  String _label(int m, {bool next = false}) => '${next ? '翌' : ''}${hhmm(m)}';

  Future<void> _pick(bool open) async {
    final cur = (open ? _open : _close) % 1440;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null) return;
    setState(() {
      final m = t.hour * 60 + t.minute;
      if (open) _open = m;
      final c = open ? _close % 1440 : m;
      _close = c <= _open ? c + 1440 : c; // 開店以前の時刻は、翌日の閉店
    });
  }

  Future<void> _save() async {
    final state = AppScope.of(context);
    final name = cleanText(_name.text, max: 40);
    if (name.isEmpty) return;
    final nameChanged = name != state.data.store!.name;
    await state.update((d) {
      d.store!
        ..name = name
        ..industry = cleanText(_industry.text, max: 20).isEmpty ? d.store!.industry : cleanText(_industry.text, max: 20)
        ..openMin = _open
        ..closeMin = _close;
    });
    if (!mounted) return;
    var msg = '保存しました';
    if (nameChanged && state.sync.connected) {
      try {
        await state.sync.syncStoreName();
        msg = '保存しました。スタッフのページの名前も直しました';
      } on ServerException catch (e) {
        msg = '保存しました（スタッフのページの名前は直せませんでした：${e.message}）';
      }
    }
    if (!mounted) return;
    toast(context, msg);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final closeNext = _close >= 1440;
    return Scaffold(
      appBar: AppBar(title: const Text('お店の情報')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(controller: _name, maxLength: 40, decoration: const InputDecoration(labelText: 'お店の名前'), onChanged: (_) => setState(() {})),
            const SizedBox(height: 8),
            TextField(controller: _industry, maxLength: 20, decoration: const InputDecoration(labelText: '業種（表示だけに使います）')),
            const SizedBox(height: 16),
            const SectionLabel('営業時間'),
            Row(
              children: [
                Expanded(child: OutlinedButton(onPressed: () => _pick(true), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 54)), child: Text('開店  ${_label(_open)}', style: const TextStyle(fontSize: 16)))),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('〜')),
                Expanded(child: OutlinedButton(onPressed: () => _pick(false), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 54)), child: Text('閉店  ${_label(_close, next: closeNext)}', style: const TextStyle(fontSize: 16)))),
              ],
            ),
            const SizedBox(height: 8),
            const Text('閉店を開店より前の時刻にすると、翌日の閉店（深夜営業）になります。', style: TextStyle(fontSize: 12, color: C.muted, height: 1.5)),
            const SizedBox(height: 12),
            const Notice('営業時間は、確認のための表示です。すでに作った勤務区分（早番・遅番など）やシフトは、変わりません。勤務区分の時間は、設定の「勤務区分と休憩」で直します。', kind: NoticeKind.info),
            const SizedBox(height: 16),
            const Text('定休日と祝日は、設定の画面の「定休日」で、カレンダーを見ながら変えられます。', style: TextStyle(fontSize: 12, color: C.muted, height: 1.5)),
            const SizedBox(height: 24),
            FilledButton(onPressed: cleanText(_name.text).isEmpty ? null : _save, child: const Text('保存する')),
          ],
        ),
      ),
    );
  }
}
