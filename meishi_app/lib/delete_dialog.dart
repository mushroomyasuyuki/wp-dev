import 'package:material_ui/material_ui.dart';

import 'lang.dart';

/// 削除の確認。サムネイル画像も消すかどうかを選べる（初期値は「消す」）。
/// 外部ストレージ(SDカード等)に保存した画像は、どちらを選んでも消えない。
Future<({bool removeImage})?> confirmDelete(
  BuildContext context, {
  required String title,
}) {
  var removeImage = true;
  return showDialog<({bool removeImage})>(
    context: context,
    builder: (_) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                '名刺の文字の情報を削除します。この操作は元に戻せません。\nSDカードなどに保存した画像ファイルは消えません。',
                'The card\'s text data will be deleted. This cannot be undone.\nImage files saved to an SD card or other folder are not deleted.',
              ),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: removeImage,
              onChanged: (v) => setState(() => removeImage = v ?? false),
              title: Text(tr('サムネイル画像も削除する', 'Also delete thumbnail images')),
              subtitle: Text(
                tr(
                  'チェックを外すと、サムネイル画像は残ります',
                  'If unchecked, thumbnail images are kept',
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('やめる', 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, (removeImage: removeImage)),
            child: Text(tr('削除する', 'Delete')),
          ),
        ],
      ),
    ),
  );
}
