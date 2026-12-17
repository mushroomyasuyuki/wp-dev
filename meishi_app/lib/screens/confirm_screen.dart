import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../auto_kana.dart';
import '../db.dart';
import '../duplicates.dart';
import '../group_ui.dart';
import '../kana.dart';
import '../models.dart';
import '../lang.dart';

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

  static List<(String, String, TextInputType, int)> get _fields => [
    ('name', tr('氏名', 'Name'), TextInputType.name, 1),
    ('nameKana', tr('よみがな', 'Name reading (kana)'), TextInputType.text, 1),
    ('company', tr('会社名', 'Company'), TextInputType.text, 1),
    (
      'companyKana',
      tr('会社名のよみがな', 'Company reading (kana)'),
      TextInputType.text,
      1,
    ),
    ('department', tr('部署', 'Department'), TextInputType.text, 1),
    ('title', tr('役職', 'Title'), TextInputType.text, 1),
    ('phone', tr('電話', 'Phone'), TextInputType.phone, 1),
    ('mobile', tr('携帯', 'Mobile'), TextInputType.phone, 1),
    ('fax', 'FAX', TextInputType.phone, 1),
    ('email', tr('メール', 'Email'), TextInputType.emailAddress, 1),
    ('address', tr('住所', 'Address'), TextInputType.streetAddress, 2),
    ('url', tr('Webサイト', 'Website'), TextInputType.url, 1),
    ('memo', tr('メモ', 'Notes'), TextInputType.multiline, 4),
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
      // 英語の表示のときと、英字だけの名前には、よみがなを付けない
      final needName =
          isJa &&
          hasJapanese(name) &&
          (!onlyEmpty || _c['nameKana']!.text.trim().isEmpty);
      final needCompany =
          isJa &&
          hasJapanese(company) &&
          (!onlyEmpty || _c['companyKana']!.text.trim().isEmpty);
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
            title: Text(tr('同じ名刺が登録済みです', 'This card is already saved')),
            content: Text(
              tr(
                '「${first.name.isEmpty ? '(氏名なし)' : first.name}」${first.company.isEmpty ? '' : '（${first.company}）'}と、メール・電話番号または氏名と会社名が同じです。それでも保存しますか？',
                '"${first.name.isEmpty ? '(No name)' : first.name}"${first.company.isEmpty ? '' : ' (${first.company})'} has the same email, phone number, or name and company. Save anyway?',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tr('保存しない', 'Don\'t save')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(tr('それでも保存', 'Save anyway')),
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
        title: Text(_isNew ? tr('確認・修正', 'Review') : tr('編集', 'Edit')),
        actions: [TextButton(onPressed: _save, child: Text(tr('保存', 'Save')))],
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
            Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                tr(
                  '保存先フォルダが使えないため、画像はアプリ内に一時保存しました。設定でフォルダを選ぶと自動で移動します。',
                  'The save folder is unavailable, so the image was stored in the app for now. It will be moved automatically once you choose a folder in Settings.',
                ),
                style: TextStyle(color: Colors.orange),
              ),
            ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: InkWell(
              onTap: _editGroups,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: tr('グループ', 'Groups'),
                  border: OutlineInputBorder(),
                  suffixIcon: Icon(Icons.arrow_drop_down),
                ),
                child: Text(
                  _groupIds.isEmpty
                      ? tr('なし（タップして選ぶ）', 'None (tap to choose)')
                      : _allGroups
                            .where((g) => _groupIds.contains(g.id))
                            .map((g) => g.name)
                            .join(tr('、', ', ')),
                  style: TextStyle(
                    color: _groupIds.isEmpty ? Colors.grey : null,
                  ),
                ),
              ),
            ),
          ),
          // よみがなの欄は、日本語の表示のときだけ出す
          for (final f in _fields)
            if (isJa || !f.$1.endsWith('Kana')) ...[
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
              title: Text(tr('読み取った全文', 'Full recognized text')),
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
