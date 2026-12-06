import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../auto_kana.dart';
import '../db.dart';
import '../duplicates.dart';
import '../group_ui.dart';
import '../kana.dart';
import '../models.dart';

/// 読み取り結果の確認・修正。新規登録と編集の両方で使う。
class ConfirmScreen extends StatefulWidget {
  const ConfirmScreen({super.key, required this.card, this.initialGroupId});
  final BizCard card;
  final int? initialGroupId; // 一覧で選んでいたグループ
  @override
  State<ConfirmScreen> createState() => _ConfirmScreenState();
}

class _ConfirmScreenState extends State<ConfirmScreen> {
  late final Map<String, TextEditingController> _c;
  bool get _isNew => widget.card.id == null;
  Set<int> _groupIds = {}; // この名刺が入るグループ
  List<CardGroup> _allGroups = [];

  static const _fields = <(String, String, TextInputType, int)>[
    ('name', '氏名', TextInputType.name, 1),
    ('nameKana', 'よみがな', TextInputType.text, 1),
    ('company', '会社名', TextInputType.text, 1),
    ('companyKana', '会社名のよみがな', TextInputType.text, 1),
    ('department', '部署', TextInputType.text, 1),
    ('title', '役職', TextInputType.text, 1),
    ('phone', '電話', TextInputType.phone, 1),
    ('mobile', '携帯', TextInputType.phone, 1),
    ('fax', 'FAX', TextInputType.phone, 1),
    ('email', 'メール', TextInputType.emailAddress, 1),
    ('address', '住所', TextInputType.streetAddress, 2),
    ('url', 'Webサイト', TextInputType.url, 1),
    ('memo', 'メモ', TextInputType.multiline, 4),
  ];

  String _get(String k) {
    final c = widget.card;
    return switch (k) {
      'name' => c.name,
      'nameKana' => c.nameKana,
      'company' => c.company,
      'companyKana' => c.companyKana,
      'department' => c.department,
      'title' => c.title,
      'phone' => c.phone,
      'mobile' => c.mobile,
      'fax' => c.fax,
      'email' => c.email,
      'address' => c.address,
      'url' => c.url,
      _ => c.memo,
    };
  }

  @override
  void initState() {
    super.initState();
    _loadGroups();
    _c = {
      for (final f in _fields) f.$1: TextEditingController(text: _get(f.$1)),
    };
    // 撮影・読み取り直後の新しい名刺は、空のよみがな欄を、自動で埋める（手で入れた値は上書きしない）
    if (_isNew) _autoKana(onlyEmpty: true);
  }

  bool _kanaBusy = false;

  /// 氏名・会社名から、よみがなを作って入れる。
  /// onlyEmpty=true: 空の欄だけ埋める（自動）。false: 押したとき、入っている読みも置き換える。
  Future<void> _autoKana({required bool onlyEmpty}) async {
    if (_kanaBusy) return;
    setState(() => _kanaBusy = true);
    try {
      final name = _c['name']!.text.trim();
      final company = _c['company']!.text.trim();
      final needName = !onlyEmpty || _c['nameKana']!.text.trim().isEmpty;
      final needCompany = !onlyEmpty || _c['companyKana']!.text.trim().isEmpty;
      final nk = needName ? await readingOfName(name) : null;
      final ck = needCompany ? await readingOfCompany(company) : null;
      if (!mounted) return;
      // 読みを作っている間に、手で入力されていたら、その値を優先する
      if (nk != null &&
          nk.isNotEmpty &&
          (!onlyEmpty || _c['nameKana']!.text.trim().isEmpty)) {
        _c['nameKana']!.text = nk;
      }
      if (ck != null &&
          ck.isNotEmpty &&
          (!onlyEmpty || _c['companyKana']!.text.trim().isEmpty)) {
        _c['companyKana']!.text = ck;
      }
    } finally {
      if (mounted) setState(() => _kanaBusy = false);
    }
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadGroups() async {
    final all = await repo.groups();
    final mine = widget.card.id == null
        ? <int>{}
        : await repo.groupIdsOf(widget.card.id!);
    // 新しい名刺は、一覧で選んでいたグループに、最初から入れておく
    if (widget.card.id == null && widget.initialGroupId != null)
      mine.add(widget.initialGroupId!);
    if (mounted) {
      setState(() {
        _allGroups = all;
        _groupIds = mine;
      });
    }
  }

  Future<void> _editGroups() async {
    final r = await pickGroups(context, _groupIds);
    if (r == null) return;
    final all = await repo.groups();
    if (mounted) {
      setState(() {
        _groupIds = r;
        _allGroups = all;
      });
    }
  }

  Future<void> _save() async {
    final c = widget.card;
    String v(String k) => _c[k]!.text.trim();
    c
      ..name = v('name')
      ..nameKana = toHiragana(v('nameKana'))
      ..company = v('company')
      ..companyKana = toHiragana(v('companyKana'))
      ..department = v('department')
      ..title = v('title')
      ..phone = v('phone')
      ..mobile = v('mobile')
      ..fax = v('fax')
      ..email = v('email')
      ..address = v('address')
      ..url = v('url')
      ..memo = v('memo');
    if (_isNew) {
      // 同じ名刺がすでに登録されていれば、保存する前に知らせる
      final dups = duplicatesOf(c, await repo.all());
      if (dups.isNotEmpty && mounted) {
        final first = dups.first;
        final go = await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('同じ名刺が登録済みです'),
            content: Text(
              '「${first.name.isEmpty ? '(氏名なし)' : first.name}」${first.company.isEmpty ? '' : '（${first.company}）'}と、メール・電話番号または氏名と会社名が同じです。それでも保存しますか？',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('保存しない'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('それでも保存'),
              ),
            ],
          ),
        );
        if (go != true) return;
      }
      final id = await repo.insert(c);
      await repo.setGroups(id, _groupIds);
    } else {
      await repo.update(c);
      await repo.setGroups(c.id!, _groupIds);
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.card;
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? '確認・修正' : '編集'),
        actions: [TextButton(onPressed: _save, child: const Text('保存'))],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (c.thumbPath.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(
                File(c.thumbPath),
                height: 180,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
            ),
          if (_isNew && c.imagePending)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                '保存先フォルダが使えないため、画像はアプリ内に一時保存しました。設定でフォルダを選ぶと自動で移動します。',
                style: TextStyle(color: Colors.orange),
              ),
            ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: InkWell(
              onTap: _editGroups,
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'グループ',
                  border: OutlineInputBorder(),
                  suffixIcon: Icon(Icons.arrow_drop_down),
                ),
                child: Text(
                  _groupIds.isEmpty
                      ? 'なし（タップして選ぶ）'
                      : _allGroups
                            .where((g) => _groupIds.contains(g.id))
                            .map((g) => g.name)
                            .join('、'),
                  style: TextStyle(
                    color: _groupIds.isEmpty ? Colors.grey : null,
                  ),
                ),
              ),
            ),
          ),
          for (final f in _fields) ...[
            if (f.$1 == 'nameKana')
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: _kanaBusy
                        ? null
                        : () => _autoKana(onlyEmpty: false),
                    icon: _kanaBusy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_fix_high),
                    label: const Text('氏名・会社名から、よみがなを自動で入力'),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                controller: _c[f.$1],
                keyboardType: f.$3,
                minLines: f.$4 == 1 ? 1 : f.$4,
                maxLines: f.$4 == 1 ? 1 : f.$4 + 2,
                decoration: InputDecoration(
                  labelText: f.$2,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
          ],
          if (c.rawText.isNotEmpty)
            ExpansionTile(
              title: const Text('読み取った全文'),
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(c.rawText),
                ),
              ],
            ),
          const SizedBox(height: 60),
        ],
      ),
    );
  }
}
