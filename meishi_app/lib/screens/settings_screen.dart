import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../csv_export.dart';
import '../csv_import.dart';
import '../duplicates.dart';
import '../main.dart';
import '../models.dart';
import '../plan.dart';
import '../storage.dart';
import 'contacts_register_screen.dart';
import 'plan_screen.dart';
import '../lang.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String? _folder;
  String _version = '';
  int _thumbCount = 0;
  int _thumbBytes = 0;
  int _pending = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final f = await ExternalStore.folderUri();
    final p = (await repo.pendingImages()).length;
    final info = await PackageInfo.fromPlatform();
    final t = await repo.thumbsInfo();
    if (!mounted) return;
    setState(() {
      _folder = f;
      _pending = p;
      _thumbCount = t.count;
      _thumbBytes = t.bytes;
      _version = '${info.version} (${info.buildNumber})';
    });
  }

  Future<void> _deleteThumbs() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('サムネイル画像をすべて削除しますか？', 'Delete all thumbnail images?')),
        content: Text(
          tr(
            '一覧や詳細に出る、サムネイル画像を削除します。名刺の文字の情報と、SDカードなどに保存した画像は消えません。',
            'Deletes the thumbnail images shown in the list and details. Card text data and images saved to an SD card or other folder are not deleted.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('残す', 'Keep')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('削除する', 'Delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await repo.deleteAllThumbs();
    _toast(tr('サムネイル画像を削除しました', 'Thumbnail images deleted'));
    _refresh();
  }

  void _toast(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _pick() async {
    if (await ExternalStore.pickFolder(repo))
      _toast(tr('保存先を設定しました', 'Save folder set'));
    _refresh();
  }

  Future<void> _flush() async {
    final n = await ExternalStore.flushPending(repo);
    _toast(
      n > 0
          ? tr('$n枚を移しました', 'Moved $n images')
          : tr(
              '移せませんでした。保存先を確認してください',
              'Could not move. Please check the save folder.',
            ),
    );
    _refresh();
  }

  String _csvCell(String s) => csvCell(s);

  /// CSVから名刺を一括で取り込む。
  Future<void> _importCsv() async {
    // 無料プランは30枚まで。取り込みでも超えないようにする
    var room = 1 << 30;
    if (!plan.isPro) {
      room = freeLimit - await repo.count();
      if (room <= 0) {
        if (!mounted) return;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PlanScreen(
              reason: tr(
                '無料版で登録できるのは$freeLimit枚までです。',
                'The free plan allows up to $freeLimit cards.',
              ),
            ),
          ),
        );
        return;
      }
    }
    final picked = await FilePicker.pickFiles(type: FileType.any);
    if (picked.isEmpty) return;
    List<BizCard> cards;
    List<List<String>> csvGroups = [];
    try {
      final text = await decodeCsvBytes(await picked.first.readAsBytes());
      final res = cardsFromRows(parseCsv(text));
      cards = res.cards;
      csvGroups = res.groups;
    } catch (e) {
      _toast(
        tr(
          'ファイルを読めませんでした（CSVファイルを選んでください）',
          'Could not read the file (please choose a CSV file)',
        ),
      );
      return;
    }
    if (cards.isEmpty) {
      _toast(
        tr(
          '取り込める名刺が見つかりませんでした。1行目に「氏名」「会社名」などの項目名があるCSVを選んでください',
          'No cards found to import. Choose a CSV whose first row has column names such as "Name" and "Company".',
        ),
      );
      return;
    }
    // 登録済み、またはファイル内で先に出てきた名刺と重複しているものを調べる
    final seen = await repo.all();
    final dupIdx = <int>{};
    for (var i = 0; i < cards.length; i++) {
      if (duplicatesOf(cards[i], seen).isNotEmpty) dupIdx.add(i);
      seen.add(cards[i]);
    }
    if (!mounted) return;
    var skipDup = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(
            tr('${cards.length}件の名刺が見つかりました', 'Found ${cards.length} cards'),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  '重複の可能性があるもの：${dupIdx.length}件\n（メール・電話番号、または氏名と会社名が、登録済みの名刺またはファイル内の先の名刺と同じ）',
                  'Possible duplicates: ${dupIdx.length}\n(same email, phone number, or name and company as a saved card or an earlier card in the file)',
                ),
              ),
              if (!plan.isPro && cards.length > room)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    tr(
                      '無料版は$freeLimit枚までのため、残り$room枚分だけ取り込みます。',
                      'The free plan allows up to $freeLimit cards, so only $room more will be imported.',
                    ),
                    style: const TextStyle(color: Colors.orange),
                  ),
                ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: skipDup,
                onChanged: (v) => setState(() => skipDup = v ?? true),
                title: Text(tr('重複するものは取り込まない', 'Skip duplicates')),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('やめる', 'Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('取り込む', 'Import')),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    var added = 0, skipped = 0;
    for (var i = 0; i < cards.length; i++) {
      if (skipDup && dupIdx.contains(i)) {
        skipped++;
        continue;
      }
      if (added >= room) break;
      final newId = await repo.insert(cards[i]);
      // CSVの「グループ」列があれば、そのグループ（なければ作る）に入れる
      if (i < csvGroups.length) {
        for (final name in csvGroups[i]) {
          await repo.addCardsToGroup([newId], await repo.groupIdByName(name));
        }
      }
      added++;
    }
    _toast(
      tr(
        '$added件を取り込みました${skipped > 0 ? '（重複$skipped件は取り込まず）' : ''}',
        'Imported $added cards${skipped > 0 ? ' ($skipped duplicates skipped)' : ''}',
      ),
    );
    _refresh();
  }

  Future<void> _exportCsv() async {
    if (!plan.isPro) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PlanScreen(
            reason: tr(
              'CSV書き出しは有料プランの機能です。',
              'CSV export is a Pro plan feature.',
            ),
          ),
        ),
      );
      return;
    }
    final cards = await repo.all();
    final groupNames = await repo.groupNamesByCard();
    final head = isJa
        ? [
            '氏名',
            'よみがな',
            '会社名',
            '部署',
            '役職',
            '電話',
            '携帯',
            'FAX',
            'メール',
            '住所',
            'Webサイト',
            'メモ',
            '登録日時',
            '会社名よみがな',
            'グループ',
          ]
        : [
            'Name',
            'Name Kana',
            'Company',
            'Department',
            'Title',
            'Phone',
            'Mobile',
            'FAX',
            'Email',
            'Address',
            'Website',
            'Notes',
            'Created',
            'Company Kana',
            'Groups',
          ];
    final buf = StringBuffer('﻿${head.map(_csvCell).join(',')}\r\n');
    for (final c in cards) {
      buf.write(
        [
          c.name,
          c.nameKana,
          c.company,
          c.department,
          c.title,
          c.phone,
          c.mobile,
          c.fax,
          c.email,
          c.address,
          c.url,
          c.memo,
          c.createdAt.toIso8601String(),
          c.companyKana,
          (groupNames[c.id] ?? const <String>[]).join('／'),
        ].map(_csvCell).join(','),
      );
      buf.write('\r\n');
    }
    final d = DateTime.now();
    final name =
        'meishi_${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}.csv';
    final r = await ExternalStore.save(
      Uint8List.fromList(utf8.encode(buf.toString())),
      name,
      mime: 'text/csv',
    );
    _toast(
      r.pending
          ? tr(
              '保存先が使えないため、アプリ内に保存しました',
              'The save folder is unavailable, so the file was saved in the app',
            )
          : tr(
              '${cards.length}件をCSVで書き出しました',
              'Exported ${cards.length} cards to CSV',
            ),
    );
  }

  static String _langLabel(LangSetting s) => switch (s) {
    LangSetting.auto => tr('自動（端末の言語）', 'Automatic (device language)'),
    LangSetting.ja => '日本語',
    LangSetting.en => 'English',
  };

  Future<void> _pickLang() async {
    final r = await showDialog<LangSetting>(
      context: context,
      builder: (_) => SimpleDialog(
        title: const Text('言語 / Language'),
        children: [
          for (final v in LangSetting.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, v),
              child: Row(
                children: [
                  Icon(
                    v == appLang.setting
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Text(_langLabel(v)),
                ],
              ),
            ),
        ],
      ),
    );
    if (r == null) return;
    // 言語が変わると、アプリは一覧画面から作り直される
    await appLang.set(r);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('設定', 'Settings'))),
    body: ListenableBuilder(
      listenable: plan,
      builder: (_, _) => ListView(
        children: [
          if (Platform.isAndroid)
            ListTile(
              leading: const Icon(Icons.sd_storage_outlined),
              title: Text(tr('画像の保存先フォルダ', 'Image save folder')),
              subtitle: Text(
                _folder == null
                    ? tr(
                        '未設定（SDカードなどのフォルダを選んでください）',
                        'Not set (choose a folder, e.g. on an SD card)',
                      )
                    : Uri.decodeFull(_folder!.split('/tree/').last),
              ),
              onTap: _pick,
            )
          else
            ListTile(
              leading: Icon(Icons.folder_outlined),
              title: Text(tr('画像の保存先', 'Image save location')),
              subtitle: Text(
                tr(
                  '「ファイル」アプリ ＞ このiPhone内 ＞ 名刺',
                  'Files app > On My iPhone > 名刺',
                ),
              ),
            ),
          if (_pending > 0)
            ListTile(
              leading: const Icon(Icons.warning_amber, color: Colors.orange),
              title: Text(
                tr('未移動の画像が$_pending枚あります', '$_pending images not yet moved'),
              ),
              subtitle: Text(
                tr('タップして保存先へ移す', 'Tap to move them to the save folder'),
              ),
              onTap: _flush,
            ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.image_outlined),
            title: Text(tr('サムネイル画像', 'Thumbnail images')),
            subtitle: Text(
              tr(
                '$_thumbCount枚・${(_thumbBytes / 1048576).toStringAsFixed(1)}MB\n削除しても、名刺の文字の情報は残ります',
                '$_thumbCount images · ${(_thumbBytes / 1048576).toStringAsFixed(1)} MB\nCard text data is kept even if you delete them',
              ),
            ),
            isThreeLine: true,
            trailing: OutlinedButton(
              onPressed: _thumbCount == 0 ? null : _deleteThumbs,
              child: Text(tr('すべて削除', 'Delete all')),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.contacts_outlined),
            title: Text(
              plan.isPro
                  ? tr('電話帳に登録', 'Add to contacts')
                  : tr('電話帳に登録（有料）', 'Add to contacts (Pro)'),
            ),
            subtitle: Text(
              tr('全件まとめて、または選んで登録します', 'Add all cards, or choose which ones'),
            ),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ContactsRegisterScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.upload_file_outlined),
            title: Text(tr('CSVから取り込む', 'Import from CSV')),
            subtitle: Text(
              tr(
                '書き出したCSVと同じ形式。1行目に「氏名」「会社名」などの項目名を入れます。Excelで作ったCSVも読めます',
                'Same format as exported CSV. Put column names such as "Name" and "Company" in the first row. CSV files made in Excel also work.',
              ),
            ),
            isThreeLine: true,
            onTap: _importCsv,
          ),
          ListTile(
            leading: const Icon(Icons.table_view_outlined),
            title: Text(
              plan.isPro
                  ? tr('CSVで書き出す', 'Export to CSV')
                  : tr('CSVで書き出す（有料）', 'Export to CSV (Pro)'),
            ),
            subtitle: Text(
              tr(
                '全件を、画像と同じ保存先に保存します',
                'Saves all cards to the same folder as images',
              ),
            ),
            onTap: _exportCsv,
          ),
          ListTile(
            leading: const Icon(Icons.translate),
            title: const Text('言語 / Language'),
            subtitle: Text(_langLabel(appLang.setting)),
            onTap: _pickLang,
          ),
          ListTile(
            leading: const Icon(Icons.workspace_premium_outlined),
            title: Text(tr('プラン', 'Plan')),
            subtitle: Text(
              plan.isPro
                  ? tr('有料プラン（無制限）', 'Pro plan (unlimited)')
                  : tr(
                      '無料プラン（$freeLimit枚まで）',
                      'Free plan (up to $freeLimit cards)',
                    ),
            ),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PlanScreen()),
            ),
          ),
          const Divider(),
          Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              tr(
                '名刺のデータと画像は、この端末と選んだ保存先にだけ保存されます。文字の読み取りも端末内で行い、名刺の情報を外部へ送信しません。',
                'Card data and images are stored only on this device and in the folder you choose. Text recognition also runs on the device, and card information is never sent outside.',
              ),
              style: TextStyle(color: Colors.grey),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(
              tr('ライセンス（使っている部品の著作権表示）', 'Licenses (open-source notices)'),
            ),
            onTap: () => showLicensePage(
              context: context,
              applicationName: appName,
              applicationVersion: _version,
            ),
          ),
          ListTile(
            title: Text(tr('バージョン', 'Version')),
            subtitle: Text(_version),
          ),
        ],
      ),
    ),
  );
}
