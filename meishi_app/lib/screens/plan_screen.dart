import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../plan.dart';
import '../lang.dart';

class PlanScreen extends StatelessWidget {
  const PlanScreen({super.key, this.reason});
  final String? reason;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('プラン', 'Plan'))),
    body: ListenableBuilder(
      listenable: plan,
      builder: (_, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (reason != null)
            Card(
              color: Theme.of(context).colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(reason!),
              ),
            ),
          const SizedBox(height: 8),
          Text(
            plan.isPro
                ? tr('現在：有料プラン', 'Current: Pro plan')
                : tr('現在：無料プラン', 'Current: Free plan'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          Table(
            border: TableBorder.all(color: Colors.black12),
            children: [
              _row('', tr('無料', 'Free'), tr('有料', 'Pro'), head: true),
              _row(
                tr('登録枚数', 'Cards'),
                tr('$freeLimit枚まで', 'Up to $freeLimit'),
                tr('無制限', 'Unlimited'),
              ),
              _row(
                tr('撮影・文字認識・検索', 'Scan, text recognition, search'),
                '○',
                '○',
              ),
              _row(tr('画像の自動保存', 'Auto-save images'), '○', '○'),
              _row(tr('CSV書き出し', 'CSV export'), '—', '○'),
              _row(tr('連絡先への登録', 'Add to contacts'), '—', '○'),
              _row(tr('グループへの一括メール', 'Group email'), '—', '○'),
            ],
          ),
          const SizedBox(height: 16),
          if (!plan.isPro) ...[
            if (!plan.storeAvailable)
              Text(
                tr(
                  'ストアに接続できません。通信状況を確認してください。',
                  'Cannot connect to the store. Please check your connection.',
                ),
              )
            else if (plan.products.isEmpty)
              Text(
                tr('購入できる商品が見つかりません。', 'No products available for purchase.'),
              )
            else
              for (final p in plan.products)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: FilledButton(
                    onPressed: () => plan.buy(p),
                    child: Text(
                      '${p.title.split('(').first.trim()}  ${p.price}',
                    ),
                  ),
                ),
          ],
          OutlinedButton(
            onPressed: plan.restore,
            child: Text(tr('購入を復元', 'Restore purchases')),
          ),
          if (plan.message != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(plan.message!),
            ),
          const SizedBox(height: 20),
          Text(
            tr(
              '・有料プランは自動更新のサブスクリプションです。解約しない限り、期間ごとに自動で更新され料金が請求されます。\n'
                  '・解約は各ストアのアカウント設定（Google Play の「定期購入」／iPhone の「サブスクリプション」）から、いつでもできます。\n'
                  '・契約が終了しても、登録済みの名刺はそのまま見られます。新しく登録できるのは$freeLimit枚までになります。',
              '• The Pro plan is an auto-renewing subscription. Unless you cancel, it renews automatically and you are charged each period.\n'
                  '• You can cancel at any time in your store account settings (Google Play "Subscriptions" / iPhone "Subscriptions").\n'
                  '• After your subscription ends, you can still view all saved cards. You can add up to $freeLimit cards.',
            ),
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
    ),
  );

  TableRow _row(String a, String b, String c, {bool head = false}) {
    Widget cell(String s, {bool left = false}) => Padding(
      padding: const EdgeInsets.all(10),
      child: Text(
        s,
        textAlign: left ? TextAlign.left : TextAlign.center,
        style: TextStyle(
          fontWeight: head ? FontWeight.bold : FontWeight.normal,
        ),
      ),
    );
    return TableRow(children: [cell(a, left: true), cell(b), cell(c)]);
  }
}
