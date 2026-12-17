import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'main.dart';
import 'lang.dart';

/// グループ名の入力ダイアログ。入力された名前、またはnull。
Future<String?> askGroupName(
  BuildContext context, {
  String? title,
  String initial = '',
}) {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(title ?? tr('グループを作る', 'Create a group')),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        maxLength: 20,
        decoration: InputDecoration(
          labelText: tr('グループ名', 'Group name'),
          hintText: tr('例：取引先、友人、セミナー', 'e.g. Clients, Friends, Seminar'),
        ),
        onSubmitted: (v) =>
            Navigator.pop(context, v.trim().isEmpty ? null : v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('やめる', 'Cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(
            context,
            ctrl.text.trim().isEmpty ? null : ctrl.text.trim(),
          ),
          child: Text(tr('決定', 'OK')),
        ),
      ],
    ),
  );
}

/// 名刺のグループを選ぶダイアログ（複数可。その場で新しいグループも作れる）。
/// 決定したら、選ばれたグループのid一覧を返す。やめたらnull。
Future<Set<int>?> pickGroups(BuildContext context, Set<int> initial) async {
  var groups = await repo.groups();
  final sel = {...initial};
  if (!context.mounted) return null;
  return showDialog<Set<int>>(
    context: context,
    builder: (_) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(tr('グループを選ぶ', 'Choose a group')),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              if (groups.isEmpty)
                Padding(
                  padding: EdgeInsets.all(8),
                  child: Text(
                    tr(
                      'グループがありません。下の「＋新しいグループ」で作ります。',
                      'No groups yet. Create one with "+ New group" below.',
                    ),
                  ),
                ),
              for (final g in groups)
                CheckboxListTile(
                  value: sel.contains(g.id),
                  onChanged: (v) => setState(
                    () => v == true ? sel.add(g.id) : sel.remove(g.id),
                  ),
                  title: Text(g.name),
                  controlAffinity: ListTileControlAffinity.leading,
                  dense: true,
                ),
              TextButton.icon(
                icon: const Icon(Icons.add),
                label: Text(tr('新しいグループ', 'New group')),
                onPressed: () async {
                  final n = await askGroupName(context);
                  if (n == null) return;
                  final id = await repo.addGroup(n);
                  groups = await repo.groups();
                  setState(() => sel.add(id));
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('やめる', 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, sel),
            child: Text(tr('決定', 'OK')),
          ),
        ],
      ),
    ),
  );
}

/// 1つのグループを選ぶダイアログ（まとめて追加するときに使う）。
Future<int?> pickOneGroup(BuildContext context, {String? title}) async {
  var groups = await repo.groups();
  if (!context.mounted) return null;
  return showDialog<int>(
    context: context,
    builder: (_) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(title ?? tr('どのグループに追加しますか？', 'Add to which group?')),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final g in groups)
                ListTile(
                  dense: true,
                  title: Text(g.name),
                  onTap: () => Navigator.pop(context, g.id),
                ),
              TextButton.icon(
                icon: const Icon(Icons.add),
                label: Text(tr('新しいグループ', 'New group')),
                onPressed: () async {
                  final n = await askGroupName(context);
                  if (n == null) return;
                  final id = await repo.addGroup(n);
                  if (context.mounted) Navigator.pop(context, id);
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('やめる', 'Cancel')),
          ),
        ],
      ),
    ),
  );
}

/// グループのタブの操作メニュー（名前の変更・削除）。変更したらtrue。
Future<bool> groupMenu(BuildContext context, CardGroup g) async {
  final act = await showModalBottomSheet<String>(
    context: context,
    builder: (_) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(
              tr('「${g.name}」（${g.count}枚）', '"${g.name}" (${g.count} cards)'),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: Text(tr('名前を変える', 'Rename')),
            onTap: () => Navigator.pop(context, 'rename'),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: Text(tr('このグループを削除', 'Delete this group')),
            subtitle: Text(tr('入っている名刺は消えません', 'Cards in it are not deleted')),
            onTap: () => Navigator.pop(context, 'delete'),
          ),
        ],
      ),
    ),
  );
  if (act == null || !context.mounted) return false;
  if (act == 'rename') {
    final n = await askGroupName(
      context,
      title: tr('名前を変える', 'Rename'),
      initial: g.name,
    );
    if (n == null) return false;
    await repo.renameGroup(g.id, n);
    return true;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(tr('「${g.name}」を削除しますか？', 'Delete "${g.name}"?')),
      content: Text(
        tr(
          'グループだけが消えます。入っている名刺は、「すべて」に残ります。',
          'Only the group is deleted. Its cards stay in "All".',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr('やめる', 'Cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr('削除', 'Delete')),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  await repo.deleteGroup(g.id);
  return true;
}
