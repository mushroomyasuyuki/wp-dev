import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auto_kana.dart';
import '../camera_result.dart';
import '../db.dart';
import '../group_mail.dart';
import '../delete_dialog.dart';
import '../main.dart';
import '../group_ui.dart';
import '../kana.dart';
import '../models.dart';
import '../ocr.dart';
import '../plan.dart';
import '../storage.dart';
import 'camera_screen.dart';
import 'confirm_screen.dart';
import 'detail_screen.dart';
import 'duplicates_screen.dart';
import 'plan_screen.dart';
import 'settings_screen.dart';

class ListScreen extends StatefulWidget {
  const ListScreen({super.key});
  @override
  State<ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends State<ListScreen> {
  List<BizCard> _cards = [];
  String _q = '';
  final _searchCtl = TextEditingController();
  String _period = 'all'; // all / today / week / month / custom
  DateTimeRange? _custom;
  bool _byCompany = false; // 50音の対象：false=氏名、true=会社名
  String? _row; // 50音の行（null=すべて）
  bool _sort50 = false; // 50音順に並べる
  String? _busy; // 処理中の表示（nullなら非表示）
  List<CardGroup> _groups = [];
  int? _groupId; // 選んでいるグループ（nullなら「すべて」）
  final Set<int> _picked = {}; // 長押しで選んだ名刺（まとめて操作）
  bool get _selecting => _picked.isNotEmpty;
  static const _kCapturing = 'capturing';

  @override
  void initState() {
    super.initState();
    _reload();
    _recoverLost();
  }

  Future<void> _setCapturing(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kCapturing, v);
  }

  /// 撮影中にアプリが終了させられた場合、撮った写真をここで受け取って続きを行う。
  Future<void> _recoverLost() async {
    if (!Platform.isAndroid) return;
    final prefs = await SharedPreferences.getInstance();
    // 撮影中にアプリが終了していた場合は、起動した瞬間から「読み込み中」を出す
    if (prefs.getBool(_kCapturing) ?? false) {
      if (mounted) setState(() => _busy = '撮影した名刺を読み込み中…');
    }
    try {
      final r = await ImagePicker().retrieveLostData();
      final f = r.isEmpty
          ? null
          : (r.file ?? (r.files?.isNotEmpty == true ? r.files!.first : null));
      if (f != null && mounted) {
        await _process(f);
        return;
      }
    } catch (_) {}
    await _setCapturing(false);
    if (mounted) setState(() => _busy = null);
  }

  /// 選んだ期間を「以上・未満」の日時にする。
  (DateTime?, DateTime?) _range() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    switch (_period) {
      case 'today':
        return (today, tomorrow);
      case 'week':
        return (today.subtract(const Duration(days: 6)), tomorrow);
      case 'month':
        return (DateTime(now.year, now.month - 1, now.day), tomorrow);
      case 'custom':
        final c = _custom;
        if (c == null) return (null, null);
        return (
          c.start,
          DateTime(
            c.end.year,
            c.end.month,
            c.end.day,
          ).add(const Duration(days: 1)),
        );
      default:
        return (null, null);
    }
  }

  Future<void> _reload() async {
    final (from, to) = _range();
    final groups = await repo.groups();
    if (_groupId != null && !groups.any((g) => g.id == _groupId))
      _groupId = null; // 削除されたグループを選んだままにしない
    var r = await repo.search(_q, from: from, to: to, groupId: _groupId);
    // 50音の行で絞り込み、行を選んでいるとき・50音順のときは読みの順に並べる
    if (_row != null) {
      r = r.where((c) => gojuonRow(c, company: _byCompany) == _row).toList();
    }
    if (_row != null || _sort50) {
      r.sort((a, b) => compareByReading(a, b, company: _byCompany));
    }
    if (mounted) {
      setState(() {
        _cards = r;
        _groups = groups;
        _picked.removeWhere((id) => !r.any((c) => c.id == id));
      });
    }
  }

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: now,
      initialDateRange: _custom,
      helpText: '下へスライドでカレンダー選択',
      saveText: '決定',
    );
    if (r == null) return;
    _custom = r;
    _period = 'custom';
    _reload();
  }

  String _md(DateTime d) => '${d.month}/${d.day}';

  /// 文字つきの操作ボタン（マークだけだと分かりにくいため）
  Widget _actionRow() {
    Widget item(IconData icon, String label, VoidCallback onTap) => Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 24),
              const SizedBox(height: 2),
              Text(
                label,
                style: const TextStyle(fontSize: 12),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Row(
        children: [
          item(
            Icons.photo_library_outlined,
            '写真から読込\n（複数可）',
            () => _capture(ImageSource.gallery),
          ),
          item(
            Icons.content_copy_outlined,
            '重複を探す',
            () => _go(const DuplicatesScreen()),
          ),
          item(
            Icons.settings_outlined,
            '設定',
            () => _go(const SettingsScreen()),
          ),
        ],
      ),
    );
  }

  /// 50音で探す：氏名・会社名のどちらの読みで探すかと、行（あ・か・さ…）を選ぶ。
  Widget _gojuonBar() {
    final labels = [
      'すべて',
      ...gojuonRows.map((e) => e.$1),
      rowAlnum,
      rowUnknown,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
          child: Row(
            children: [
              const Padding(
                padding: EdgeInsets.only(right: 8),
                child: Text(
                  '50音',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: const Text('氏名'),
                  selected: !_byCompany,
                  onSelected: (_) {
                    _byCompany = false;
                    _reload();
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: const Text('会社名'),
                  selected: _byCompany,
                  onSelected: (_) {
                    _byCompany = true;
                    _reload();
                  },
                ),
              ),
              FilterChip(
                label: const Text('50音順に並べる'),
                selected: _sort50,
                onSelected: (v) {
                  _sort50 = v;
                  _reload();
                },
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
          child: Row(
            children: [
              for (final l in labels)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(l),
                    tooltip: l == rowUnknown
                        ? '読みが分からない名刺（よみがなを入れると50音で探せます）'
                        : null,
                    selected: l == 'すべて' ? _row == null : _row == l,
                    onSelected: (_) {
                      _row = l == 'すべて' ? null : l;
                      _reload();
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// グループのタブ（すべて｜取引先｜友人…｜＋）。タブの長押しで、名前の変更・削除。
  Widget _groupTabs() {
    return SizedBox(
      height: 56,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: const Text('すべて'),
              selected: _groupId == null,
              onSelected: (_) {
                _groupId = null;
                _reload();
              },
            ),
          ),
          for (final g in _groups)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                onLongPress: () async {
                  if (await groupMenu(context, g)) _reload();
                },
                child: ChoiceChip(
                  label: Text('${g.name} ${g.count}'),
                  selected: _groupId == g.id,
                  onSelected: (_) {
                    _groupId = g.id;
                    _reload();
                  },
                ),
              ),
            ),
          ActionChip(
            avatar: const Icon(Icons.add, size: 18),
            label: const Text('グループ'),
            onPressed: () async {
              final n = await askGroupName(context);
              if (n == null) return;
              _groupId = await repo.addGroup(n);
              _reload();
            },
          ),
        ],
      ),
    );
  }

  /// 長押しで選んだ名刺を、まとめてグループに入れる／外す。
  Future<void> _bulkAdd() async {
    final gid = await pickOneGroup(context);
    if (gid == null) return;
    await repo.addCardsToGroup(_picked, gid);
    final n = _picked.length;
    _picked.clear();
    await _reload();
    if (mounted)
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$n枚をグループに入れました')));
  }

  /// 今のグループの名刺のアドレスに、BCC（非表示の宛先）でメールを作る。有料機能。
  Future<void> _mailGroup() async {
    if (!plan.isPro) {
      _go(const PlanScreen(reason: 'グループへの一括メールは有料プランの機能です。'));
      return;
    }
    // 送るグループを選ぶ（今開いているグループがあれば、それを先頭に）
    final groups = await repo.groups();
    if (!mounted) return;
    if (groups.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('グループがありません'),
          content: const Text(
            '一括メールは、グループごとに送ります。先に「＋ グループ」でグループを作り、名刺を入れてください。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    final counts = <int, int>{};
    for (final g in groups) {
      counts[g.id] = collectEmails(await repo.search('', groupId: g.id)).length;
    }
    if (!mounted) return;
    final ordered = [
      ...groups.where((g) => g.id == _groupId),
      ...groups.where((g) => g.id != _groupId),
    ];
    final gid = await showDialog<int>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('どのグループにメールしますか？'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final g in ordered)
                ListTile(
                  leading: const Icon(Icons.folder_open_outlined),
                  title: Text(g.name),
                  subtitle: Text('送れるアドレス ${counts[g.id]}件'),
                  onTap: () => Navigator.pop(context, g.id),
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
    );
    if (gid == null || !mounted) return;
    final name =
        groups.where((g) => g.id == gid).map((g) => g.name).firstOrNull ?? '';
    final cards = await repo.search('', groupId: gid);
    final emails = collectEmails(cards);
    final excluded = excludedCards(cards);
    final errors = excluded.where((e) => e.reason != duplicateReason).length;
    if (!mounted) return;
    if (emails.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('送れるメールアドレスがありません'),
          content: SingleChildScrollView(
            child: Text(
              [
                '「$name」には、正しい形式のメールアドレスが登録されていません。',
                '',
                '宛先に入らない名刺：${excluded.length}件',
                for (final e in excluded)
                  '・${e.card.name.isEmpty ? (e.card.company.isEmpty ? '（名前なし）' : e.card.company) : e.card.name}：${e.reason}',
              ].join('\n'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    final batches = batchEmails(emails);
    final go = await showDialog<List<String>?>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('「$name」にメール'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${emails.length}件のアドレスを、BCC（非表示の宛先）に入れてメールを作ります。'),
              if (excluded.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  errors > 0
                      ? '宛先に入らない名刺：$errors件'
                      : '同じアドレスをまとめた名刺：${excluded.length}件',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: errors > 0 ? Colors.red : null,
                  ),
                ),
                for (final e in excluded)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '・${e.card.name.isEmpty ? (e.card.company.isEmpty ? '（名前なし）' : e.card.company) : e.card.name}：${e.reason}',
                    ),
                  ),
                if (errors > 0)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text('送りたい場合は、名刺を開いて「編集」でアドレスを直してください。'),
                  ),
              ],
              const SizedBox(height: 12),
              const Text(
                '注意：読み取りの誤りが残っているアドレスも送られます。送る前に、名刺の内容を確認してください。広告・宣伝のメールは、相手の同意が必要な場合があります（特定電子メール法）。',
                style: TextStyle(color: Colors.orange),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < batches.length; i++)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.mail_outline),
                  title: Text(
                    batches.length == 1
                        ? 'メールを作成（${batches[i].length}件）'
                        : '${i + 1}通目（${i * mailBatchSize + 1}〜${i * mailBatchSize + batches[i].length}件目）',
                  ),
                  onTap: () => Navigator.pop(context, batches[i]),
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
    );
    if (go == null) return;
    final ok = await launchUrl(bccMailUri(go));
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('メールアプリを開けませんでした')));
    }
  }

  /// 選んだ名刺を、まとめて削除する。
  Future<void> _bulkDelete() async {
    final n = _picked.length;
    final r = await confirmDelete(context, title: '選んだ$n枚の名刺を削除しますか？');
    if (r == null) return;
    for (final id in _picked.toList()) {
      await repo.delete(id, removeLocalImage: r.removeImage);
    }
    _picked.clear();
    await _reload();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$n枚を削除しました')));
    }
  }

  Future<void> _bulkRemove() async {
    final gid = _groupId;
    if (gid == null) return;
    await repo.removeCardsFromGroup(_picked, gid);
    _picked.clear();
    await _reload();
  }

  Widget _chips() {
    Widget chip(String key, String label) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: _period == key,
        onSelected: (_) {
          _period = key;
          _reload();
        },
      ),
    );
    final c = _custom;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
      child: Row(
        children: [
          chip('all', 'すべて'),
          chip('today', '今日'),
          chip('week', '過去1週間'),
          chip('month', '過去1か月'),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              avatar: const Icon(Icons.date_range, size: 18),
              label: Text(
                _period == 'custom' && c != null
                    ? '${_md(c.start)}〜${_md(c.end)}'
                    : '日付を指定',
              ),
              selected: _period == 'custom',
              onSelected: (_) => _pickRange(),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _go(Widget w) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => w));
    _reload();
  }

  String _stamp(DateTime d) {
    String t(int n, [int w = 2]) => n.toString().padLeft(w, '0');
    return '${t(d.year, 4)}${t(d.month)}${t(d.day)}_${t(d.hour)}${t(d.minute)}${t(d.second)}';
  }

  /// 撮影（または写真の選択）→ 圧縮して外部に自動保存 → 文字認識 → 確認画面へ
  Future<void> _capture(ImageSource source) async {
    if (!plan.isPro && await repo.count() >= freeLimit) {
      if (mounted) _go(const PlanScreen(reason: '無料版で登録できるのは$freeLimit枚までです。'));
      return;
    }
    if (!mounted) return;
    XFile? picked;
    if (source == ImageSource.camera) {
      // 名刺サイズの枠つきカメラ。使えない場合は、標準のカメラに切り替える
      final r = await Navigator.push<Object?>(
        context,
        MaterialPageRoute(builder: (_) => const CameraScreen()),
      );
      switch (cameraNext(r)) {
        case CameraNext.process:
          picked = r as XFile; // 撮影した
        case CameraNext.cancel:
          return; // ×・戻るで、撮影せずに閉じた → 何もしない
        case CameraNext.useSystemCamera:
          break; // アプリ内のカメラが使えないときだけ、標準のカメラへ
      }
      if (!mounted) return;
      // r が null のときだけ「アプリ内のカメラが使えない」ので、標準のカメラに切り替える
    }
    if (picked != null) {
      await _process(picked);
      return;
    }
    await _setCapturing(true);
    try {
      if (source == ImageSource.gallery) {
        // 写真は、複数枚をまとめて選べる
        final many = await ImagePicker().pickMultiImage();
        if (many.isEmpty || !mounted) {
          await _setCapturing(false);
          return;
        }
        if (many.length > 1) {
          await _importMany(many);
          return;
        }
        picked = many.first;
      } else {
        picked = await ImagePicker().pickImage(source: source);
      }
    } catch (_) {
      await _setCapturing(false);
      rethrow;
    }
    if (picked == null || !mounted) {
      await _setCapturing(false);
      return;
    }
    await _process(picked);
  }

  Future<void> _process(XFile picked) async {
    final (card, problem) = await _build(picked);
    await _setCapturing(false);
    if (mounted) setState(() => _busy = null);
    if (!mounted) return;
    if (problem != null) {
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('読み取りの結果'),
          content: SingleChildScrollView(child: SelectableText(problem)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
    if (card != null && mounted) {
      _go(ConfirmScreen(card: card, initialGroupId: _groupId));
    }
  }

  /// 写真1枚を、圧縮して保存し、文字を認識して、名刺の下書き（未保存）を作る。
  /// 問題があれば、その説明を一緒に返す。
  Future<(BizCard?, String?)> _build(XFile picked) async {
    setState(() => _busy = '画像を保存中…');
    BizCard? card;
    String? problem;
    try {
      // 同じ秒に続けて取り込んでも名前が重ならないよう、ミリ秒まで付ける
      final now = DateTime.now();
      final name =
          '${_stamp(now)}_${now.millisecond.toString().padLeft(3, '0')}.jpg';
      final original = await File(picked.path).readAsBytes();
      Uint8List big = original;
      try {
        big =
            await FlutterImageCompress.compressWithFile(
              picked.path,
              minWidth: 1600,
              minHeight: 1600,
              quality: 85,
            ) ??
            original;
      } catch (e) {
        problem = '画像の圧縮に失敗: $e';
      }
      final saved = await ExternalStore.save(big, name);
      if (mounted) setState(() => _busy = '文字を認識中…');
      var thumbPath = '';
      try {
        final dir = Directory(
          '${(await getApplicationSupportDirectory()).path}/thumbs',
        );
        await dir.create(recursive: true);
        final thumb = File('${dir.path}/$name');
        await thumb.writeAsBytes(
          await FlutterImageCompress.compressWithFile(
                picked.path,
                minWidth: 800,
                minHeight: 800,
                quality: 70,
              ) ??
              big,
        );
        thumbPath = thumb.path;
      } catch (e) {
        problem ??= '表示用画像の作成に失敗: $e';
      }
      BizCard parsed = BizCard();
      try {
        // 圧縮前の画像から、整えた画像も含めて読み取る
        parsed = await recognizeBestCard(
          picked.path,
          onStage: (m) {
            if (mounted) setState(() => _busy = m);
          },
        );
        if (parsed.rawText.isEmpty)
          problem ??= '文字が見つかりませんでした（明るい場所で、名刺だけが大きく写るように撮ってください）';
      } catch (e) {
        problem ??= '文字認識に失敗: $e';
      }
      card = parsed
        ..imageUri = saved.uri
        ..imagePending = saved.pending
        ..thumbPath = thumbPath;
    } catch (e) {
      problem = '処理に失敗: $e';
    }
    return (card, problem);
  }

  /// 保存しなかった名刺の、表示用画像と一時保存の画像を消す。
  /// 外部フォルダ(SDカード等)に保存できた画像は、元の写真として残す。
  Future<void> _discardFiles(BizCard c) async {
    for (final path in [c.thumbPath, if (c.imagePending) c.imageUri]) {
      if (path.isEmpty) continue;
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  /// 複数の写真を、確認なしで、続けて取り込む（読み取れなかったものは保存しない）。
  Future<void> _importMany(List<XFile> files) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('${files.length}枚をまとめて登録します'),
        content: const Text(
          'まとめて登録すると、誤認識した場合もそのまま一括登録されるのでご注意下さい。\n\n取り込み後に、一覧から開いて内容を確認・修正してください。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('やめる'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('登録する'),
          ),
        ],
      ),
    );
    if (go != true) {
      await _setCapturing(false);
      return;
    }
    var limit = files.length;
    if (!plan.isPro) {
      final room = freeLimit - await repo.count();
      if (room <= 0) {
        if (mounted) {
          _go(PlanScreen(reason: '無料版で登録できるのは$freeLimit枚までです。'));
        }
        return;
      }
      if (room < limit) limit = room;
    }
    var ok = 0;
    final failed = <String>[];
    for (var i = 0; i < limit; i++) {
      if (!mounted) return;
      final (card, problem) = await _build(files[i]);
      if (card != null && card.rawText.isNotEmpty) {
        try {
          await fillKana(card);
          final id = await repo.insert(card);
          if (_groupId != null) await repo.setGroups(id, {_groupId!});
          ok++;
        } catch (e) {
          failed.add('${i + 1}枚目: 保存に失敗');
          await _discardFiles(card);
        }
      } else {
        failed.add('${i + 1}枚目: ${problem ?? '文字が見つかりませんでした'}');
        if (card != null) await _discardFiles(card);
      }
      if (mounted) setState(() => _busy = '取り込み中…（${i + 1}/$limit枚）');
    }
    await _setCapturing(false);
    if (mounted) setState(() => _busy = null);
    await _reload();
    if (!mounted) return;
    final skipped = files.length - limit;
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('取り込みが終わりました'),
        content: SingleChildScrollView(
          child: Text(
            [
              '$ok枚を取り込みました。内容は、一覧から開いて確認・修正できます。',
              if (failed.isNotEmpty) '\n読み取れなかった写真：\n${failed.join('\n')}',
              if (skipped > 0)
                '\n無料版の上限（$freeLimit枚）のため、残り$skipped枚は取り込んでいません。',
            ].join('\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: _selecting
          ? IconButton(
              tooltip: '選択をやめる',
              icon: const Icon(Icons.close),
              onPressed: () => setState(_picked.clear),
            )
          : null,
      title: Text(_selecting ? '${_picked.length}枚を選択中' : '名刺まるっと'),
      actions: [
        if (!_selecting)
          TextButton.icon(
            onPressed: _mailGroup,
            icon: const Icon(Icons.mail_outline),
            label: const Text('メール'),
          ),
        if (_selecting) ...[
          TextButton.icon(
            onPressed: _bulkAdd,
            icon: const Icon(Icons.folder_open_outlined),
            label: const Text('グループに入れる'),
          ),
          TextButton.icon(
            onPressed: _bulkDelete,
            icon: const Icon(Icons.delete_outline),
            label: const Text('削除'),
          ),
          if (_groupId != null)
            TextButton(onPressed: _bulkRemove, child: const Text('このグループから外す')),
        ],
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(60),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: SearchBar(
            controller: _searchCtl,
            hintText: '氏名・会社名・メモで検索',
            leading: const Icon(Icons.search),
            // 文字があるときだけ✖を出し、押すと検索をクリアして全件に戻す
            trailing: [
              if (_q.isNotEmpty)
                IconButton(
                  tooltip: '検索をクリア',
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    _searchCtl.clear();
                    setState(() => _q = '');
                    _reload();
                  },
                ),
            ],
            onChanged: (v) {
              setState(() => _q = v);
              _reload();
            },
          ),
        ),
      ),
    ),
    body: Stack(
      children: [
        Column(
          children: [
            _actionRow(),
            _groupTabs(),
            _chips(),
            _gojuonBar(),
            Expanded(
              child: _cards.isEmpty
                  ? Center(
                      child: Text(
                        _q.isEmpty && _period == 'all'
                            ? '右下のボタンで名刺を撮影しましょう'
                            : '条件に合う名刺がありません',
                      ),
                    )
                  : ListView.separated(
                      itemCount: _cards.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final c = _cards[i];
                        final picked = _picked.contains(c.id);
                        return ListTile(
                          selected: picked,
                          selectedTileColor: Theme.of(context)
                              .colorScheme
                              .primaryContainer
                              .withValues(alpha: 0.4),
                          leading: picked
                              ? const SizedBox(
                                  width: 64,
                                  height: 44,
                                  child: Icon(Icons.check_circle),
                                )
                              : _Thumb(c.thumbPath),
                          title: Text(c.name.isEmpty ? '(氏名なし)' : c.name),
                          subtitle: Text(
                            [
                              c.company,
                              c.title,
                            ].where((s) => s.isNotEmpty).join('  '),
                          ),
                          trailing: Text(
                            '${c.createdAt.month}/${c.createdAt.day}',
                            style: const TextStyle(color: Colors.grey),
                          ),
                          onLongPress: () => setState(
                            () => picked
                                ? _picked.remove(c.id)
                                : _picked.add(c.id!),
                          ),
                          onTap: () {
                            if (_selecting) {
                              setState(
                                () => picked
                                    ? _picked.remove(c.id)
                                    : _picked.add(c.id!),
                              );
                            } else {
                              _go(DetailScreen(id: c.id!));
                            }
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
        if (_busy != null)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black54,
              child: Center(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 28,
                      vertical: 24,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 16),
                        Text(
                          _busy!,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: () => _capture(ImageSource.camera),
      icon: const Icon(Icons.photo_camera),
      label: const Text('撮影'),
    ),
  );
}

class _Thumb extends StatelessWidget {
  const _Thumb(this.path);
  final String path;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: SizedBox(
      width: 64,
      height: 44,
      child: path.isEmpty
          ? const ColoredBox(
              color: Color(0x11000000),
              child: Icon(Icons.badge_outlined),
            )
          : Image.file(
              File(path),
              fit: BoxFit.cover,
              cacheWidth: 160,
              errorBuilder: (_, _, _) => const Icon(Icons.badge_outlined),
            ),
    ),
  );
}
