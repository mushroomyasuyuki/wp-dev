import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auto_kana.dart';
import '../contacts.dart';
import '../delete_dialog.dart';
import '../group_ui.dart';
import '../main.dart';
import '../models.dart';
import 'confirm_screen.dart';
import 'plan_screen.dart';
import '../lang.dart';

class DetailScreen extends StatefulWidget {
  const DetailScreen({super.key, required this.id});
  final int id;
  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  BizCard? _c;
  List<String> _groupNames = [];
  Set<int> _groupIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await repo.get(widget.id);
    // よみがなが空の名刺は、開いたときに作って保存する（手で入れた値は変えない）
    if (c != null && await fillKana(c)) await repo.update(c);
    final ids = await repo.groupIdsOf(widget.id);
    final all = await repo.groups();
    if (mounted) {
      setState(() {
        _c = c;
        _groupIds = ids;
        _groupNames = [
          for (final g in all)
            if (ids.contains(g.id)) g.name,
        ];
      });
    }
  }

  Future<void> _open(String url) async {
    if (!await launchUrl(
          Uri.parse(url),
          mode: LaunchMode.externalApplication,
        ) &&
        mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('開けませんでした', 'Could not open'))));
    }
  }

  Future<void> _edit() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ConfirmScreen(card: _c!)),
    );
    _load();
  }

  Future<void> _delete() async {
    final r = await confirmDelete(
      context,
      title: tr('この名刺を削除しますか？', 'Delete this card?'),
    );
    if (r == null) return;
    await repo.delete(widget.id, removeLocalImage: r.removeImage);
    if (mounted) Navigator.pop(context);
  }

  /// 端末の連絡先アプリの登録画面を開く（連絡先の権限は不要）
  Future<void> _addToContacts() async {
    if (!plan.isPro) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PlanScreen(
            reason: tr(
              '連絡先への登録は有料プランの機能です。',
              'Adding to contacts is a Pro plan feature.',
            ),
          ),
        ),
      );
      return;
    }
    final c = _c!;
    if (await prepareKana(c)) {
      await repo.update(c);
      if (mounted) setState(() {});
    }
    // 端末の連絡先アプリの登録画面を開く（作成されたら登録済みの印を付ける）
    final id = await FlutterContacts.native.showCreator(
      contact: bizToContact(c, forIntent: true),
    );
    if (id != null) {
      c.contactRegistered = true;
      await repo.update(c);
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    Widget row(IconData icon, String label, String value, {String? url}) =>
        value.isEmpty
        ? const SizedBox.shrink()
        : ListTile(
            leading: Icon(icon),
            title: SelectableText(value),
            subtitle: Text(label),
            onTap: url == null ? null : () => _open(url),
            trailing: url == null
                ? null
                : const Icon(Icons.open_in_new, size: 18),
          );
    return Scaffold(
      appBar: AppBar(
        title: Text(c.name.isEmpty ? tr('名刺', 'Card') : c.name),
        actions: [
          TextButton.icon(
            onPressed: _edit,
            icon: const Icon(Icons.edit_outlined),
            label: Text(tr('編集', 'Edit')),
          ),
          TextButton.icon(
            onPressed: _delete,
            icon: const Icon(Icons.delete_outline),
            label: Text(tr('削除', 'Delete')),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        children: [
          if (c.thumbPath.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: InteractiveViewer(
                child: Image.file(
                  File(c.thumbPath),
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      tr(
                        '画像がありません（サムネイル画像が削除されています）',
                        'No image (the thumbnail was deleted)',
                      ),
                      style: const TextStyle(color: Colors.grey),
                    ),
                  ),
                ),
              ),
            ),
          if (isJa)
            row(Icons.badge_outlined, tr('よみがな', 'Name reading'), c.nameKana),
          row(Icons.business, tr('会社名', 'Company'), c.company),
          if (isJa)
            row(Icons.abc, tr('会社名のよみがな', 'Company reading'), c.companyKana),
          row(Icons.groups_outlined, tr('部署', 'Department'), c.department),
          row(Icons.work_outline, tr('役職', 'Title'), c.title),
          row(Icons.phone, tr('電話', 'Phone'), c.phone, url: 'tel:${c.phone}'),
          row(
            Icons.smartphone,
            tr('携帯', 'Mobile'),
            c.mobile,
            url: 'tel:${c.mobile}',
          ),
          row(Icons.print_outlined, 'FAX', c.fax),
          row(
            Icons.mail_outline,
            tr('メール', 'Email'),
            c.email,
            url: Uri(scheme: 'mailto', path: c.email).toString(),
          ),
          row(
            Icons.place_outlined,
            tr('住所', 'Address'),
            c.address,
            url: 'https://maps.google.com/?q=${Uri.encodeComponent(c.address)}',
          ),
          row(
            Icons.language,
            tr('Webサイト', 'Website'),
            c.url,
            url: c.url.startsWith('http') ? c.url : 'https://${c.url}',
          ),
          row(Icons.notes, tr('メモ', 'Notes'), c.memo),
          ListTile(
            leading: const Icon(Icons.folder_open_outlined),
            title: Text(
              _groupNames.isEmpty
                  ? tr('なし', 'None')
                  : _groupNames.join(tr('、', ', ')),
            ),
            subtitle: Text(tr('グループ（タップして変更）', 'Groups (tap to change)')),
            onTap: () async {
              final r = await pickGroups(context, _groupIds);
              if (r == null) return;
              await repo.setGroups(widget.id, r);
              _load();
            },
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: FilledButton.icon(
              onPressed: _addToContacts,
              icon: const Icon(Icons.person_add_alt),
              label: Text(
                c.contactRegistered
                    ? tr('連絡先に登録済み（もう一度登録）', 'Added to contacts (add again)')
                    : (plan.isPro
                          ? tr('連絡先に登録', 'Add to contacts')
                          : tr('連絡先に登録（有料）', 'Add to contacts (Pro)')),
              ),
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}
