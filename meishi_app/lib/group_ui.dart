import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'main.dart';

/// グループ名の入力ダイアログ。入力された名前、またはnull。
Future<String?> askGroupName(
  BuildContext context, {
  String title = 'グループを作る',
  String initial = '',
}) {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        maxLength: 20,
        decoration: const InputDecoration(
          labelText: 'グループ名',
          hintText: '例：取引先、友人、セミナー',
        ),
        onSubmitted: (v) =>
            Navigator.pop(context, v.trim().isEmpty ? null : v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(
            context,
            ctrl.text.trim().isEmpty ? null : ctrl.text.trim(),
          ),
          child: const Text('決定'),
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
        title: const Text('グループを選ぶ'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              if (groups.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('グループがありません。下の「＋新しいグループ」で作ります。'),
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
                label: const Text('新しいグループ'),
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
            child: const Text('やめる'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, sel),
            child: const Text('決定'),
          ),
        ],
      ),
    ),
  );
}

/// 1つのグループを選ぶダイアログ（まとめて追加するときに使う）。
Future<int?> pickOneGroup(
  BuildContext context, {
  String title = 'どのグループに追加しますか？',
}) async {
  var groups = await repo.groups();
  if (!context.mounted) return null;
  return showDialog<int>(
    context: context,
    builder: (_) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(title),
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
                label: const Text('新しいグループ'),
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
            child: const Text('やめる'),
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
          ListTile(title: Text('「${g.name}」（${g.count}枚）')),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('名前を変える'),
            onTap: () => Navigator.pop(context, 'rename'),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('このグループを削除'),
            subtitle: const Text('入っている名刺は消えません'),
            onTap: () => Navigator.pop(context, 'delete'),
          ),
        ],
      ),
    ),
  );
  if (act == null || !context.mounted) return false;
  if (act == 'rename') {
    final n = await askGroupName(context, title: '名前を変える', initial: g.name);
    if (n == null) return false;
    await repo.renameGroup(g.id, n);
    return true;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text('「${g.name}」を削除しますか？'),
      content: const Text('グループだけが消えます。入っている名刺は、「すべて」に残ります。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('やめる'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('削除'),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  await repo.deleteGroup(g.id);
  return true;
}
