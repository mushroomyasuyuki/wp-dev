import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../delete_dialog.dart';
import '../duplicates.dart';
import '../main.dart';
import '../models.dart';
import '../lang.dart';

/// 重複している名刺を一覧し、選んだものを削除する。
class DuplicatesScreen extends StatefulWidget {
  const DuplicatesScreen({super.key});
  @override
  State<DuplicatesScreen> createState() => _DuplicatesScreenState();
}

class _DuplicatesScreenState extends State<DuplicatesScreen> {
  List<DupGroup>? _groups;
  final Set<int> _selected = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final g = findDuplicates(await repo.all());
    if (!mounted) return;
    setState(() {
      _groups = g;
      _selected.clear();
      // 初期状態では、各グループの「最初に登録した1枚」だけ残し、あとを削除の候補にする
      for (final grp in g) {
        for (final c in grp.cards.skip(1)) {
          _selected.add(c.id!);
        }
      }
    });
  }

  Future<void> _deleteSelected() async {
    final n = _selected.length;
    final r = await confirmDelete(
      context,
      title: tr('$n件を削除しますか？', 'Delete $n cards?'),
    );
    if (r == null) return;
    for (final id in _selected.toList()) {
      await repo.delete(id, removeLocalImage: r.removeImage);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('$n件を削除しました', 'Deleted $n cards'))),
    );
    _load();
  }

  String _date(DateTime d) => '${d.year}/${d.month}/${d.day}';

  Widget _tile(DupGroup g, BizCard c, bool oldest) => CheckboxListTile(
    value: _selected.contains(c.id),
    onChanged: (v) => setState(
      () => v == true ? _selected.add(c.id!) : _selected.remove(c.id),
    ),
    controlAffinity: ListTileControlAffinity.leading,
    secondary: SizedBox(
      width: 64,
      height: 44,
      child: c.thumbPath.isEmpty
          ? const Icon(Icons.badge_outlined)
          : Image.file(
              File(c.thumbPath),
              fit: BoxFit.cover,
              cacheWidth: 160,
              errorBuilder: (_, _, _) => const Icon(Icons.badge_outlined),
            ),
    ),
    title: Text(
      '${c.name.isEmpty ? tr('(氏名なし)', '(No name)') : c.name}${oldest ? tr('  ・最初に登録', '  · first added') : ''}',
    ),
    subtitle: Text(
      [
        c.company,
        c.email,
        c.phone,
        _date(c.createdAt),
      ].where((s) => s.isNotEmpty).join('\n'),
    ),
    isThreeLine: true,
  );

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    return Scaffold(
      appBar: AppBar(title: Text(tr('重複した名刺', 'Duplicate cards'))),
      body: groups == null
          ? const Center(child: CircularProgressIndicator())
          : groups.isEmpty
          ? Center(child: Text(tr('重複している名刺はありません', 'No duplicate cards')))
          : ListView(
              children: [
                Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    tr(
                      'メール・電話番号、または氏名と会社名が同じ名刺を表示しています。チェックを入れたものが削除されます（初期状態は、最初に登録した1枚を残す選択です）。',
                      'Showing cards with the same email, phone number, or name and company. Checked cards will be deleted (by default, the first card added is kept).',
                    ),
                  ),
                ),
                for (var i = 0; i < groups.length; i++) ...[
                  Container(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Text(
                      tr(
                        '${i + 1}組目  ${groups[i].reasons.join('・')}（${groups[i].cards.length}枚）',
                        'Set ${i + 1}  ${groups[i].reasons.join(' · ')} (${groups[i].cards.length} cards)',
                      ),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  for (var j = 0; j < groups[i].cards.length; j++)
                    _tile(groups[i], groups[i].cards[j], j == 0),
                ],
                const SizedBox(height: 90),
              ],
            ),
      bottomNavigationBar: (groups == null || groups.isEmpty)
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton.icon(
                  onPressed: _selected.isEmpty ? null : _deleteSelected,
                  icon: const Icon(Icons.delete_outline),
                  label: Text(
                    tr(
                      '選んだ${_selected.length}件を削除',
                      'Delete ${_selected.length} selected',
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
