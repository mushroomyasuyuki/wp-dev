<?php
/**
 * 管理画面：設定 →「シフトアプリ連携」。接続キーを作る、状態を見る、データを消す。
 * 操作できるのは、管理者（manage_options）だけ。すべての操作に、WordPress の nonce（なりすまし防止）を使う。
 */

namespace ShiftAppConnect;

if (!defined('ABSPATH')) {
    exit;
}

final class Admin
{
    public static function register(): void
    {
        add_action('admin_menu', [self::class, 'menu']);
    }

    public static function menu(): void
    {
        add_options_page('シフト作成アプリ連携', 'シフトアプリ連携', 'manage_options', 'shiftapp', [self::class, 'page']);
    }

    public static function apiUrl(): string
    {
        return home_url('/' . SHIFTAPP_ROUTE);
    }

    /** 接続キーを作る（すでにあれば、作り直す。古いキーは、すぐに使えなくなる）。作ったキーを返す。 */
    public static function makeKey(): string
    {
        Installer::boot();
        Installer::createTables();
        $key = \ShiftServer\newToken();
        $hash = \ShiftServer\hashToken($key);
        $name = mb_substr(wp_strip_all_tags((string) get_bloginfo('name')), 0, 60) ?: 'お店';
        $db = \ShiftServer\db();
        $st = $db->prepare('SELECT id FROM stores ORDER BY id LIMIT 1');
        $st->execute();
        $id = $st->fetchColumn();
        if ($id) {
            $db->prepare('UPDATE stores SET key_hash = ?, name = ? WHERE id = ?')->execute([$hash, $name, (int) $id]);
        } else {
            $db->prepare('INSERT INTO stores (name, key_hash, created_at) VALUES (?, ?, ?)')->execute([$name, $hash, \ShiftServer\nowSql()]);
        }
        return $key;
    }

    /** @return array{store:bool,staff:int,periods:int,created:?string} */
    public static function status(): array
    {
        Installer::boot();
        $db = \ShiftServer\db();
        $one = static function (string $sql) use ($db) {
            $st = $db->prepare($sql);
            $st->execute();
            return $st->fetchColumn();
        };
        try {
            return [
                'store' => (int) $one('SELECT COUNT(*) FROM stores') > 0,
                'staff' => (int) $one('SELECT COUNT(*) FROM staff'),
                'periods' => (int) $one('SELECT COUNT(*) FROM periods'),
                'created' => ($c = $one('SELECT created_at FROM stores ORDER BY id LIMIT 1')) ? (string) $c : null,
            ];
        } catch (\Throwable) {
            return ['store' => false, 'staff' => 0, 'periods' => 0, 'created' => null];
        }
    }

    public static function page(): void
    {
        if (!current_user_can('manage_options')) {
            wp_die('この画面を開く権限がありません。');
        }
        nocache_headers();
        $newKey = null;
        $message = '';
        if ('POST' === ($_SERVER['REQUEST_METHOD'] ?? '')) {
            check_admin_referer('shiftapp_admin', 'shiftapp_nonce');
            $action = isset($_POST['shiftapp_action']) ? sanitize_key(wp_unslash($_POST['shiftapp_action'])) : '';
            if ($action === 'make_key') {
                $newKey = self::makeKey();
            } elseif ($action === 'delete_all') {
                Installer::dropAll();
                Installer::createTables();
                $message = 'スタッフ・希望・確定シフトのデータを、すべて消しました。接続キーも、無効になりました。';
            }
        }
        $s = self::status();
        $api = self::apiUrl();
        $plain = get_option('permalink_structure') === '';
        $cache = defined('WP_CACHE') && WP_CACHE;
        ?>
        <div class="wrap">
            <h1>シフト作成アプリ連携</h1>
            <p>シフト作成アプリ（Android）とつなぐと、スタッフが<strong>自分のスマホ（アプリなし）</strong>で、希望を入れたり、確定シフトを見たりできます。</p>

            <?php if ($message) : ?>
                <div class="notice notice-success"><p><?php echo esc_html($message); ?></p></div>
            <?php endif; ?>
            <?php if ($plain) : ?>
                <div class="notice notice-error"><p><strong>パーマリンクが「基本」になっています。</strong>このままでは、スタッフのページが開きません。「設定 → パーマリンク」で、「投稿名」などに変えてください。</p></div>
            <?php endif; ?>
            <?php if ($cache) : ?>
                <div class="notice notice-warning"><p>キャッシュ機能が有効です。<strong><code>/<?php echo esc_html(SHIFTAPP_ROUTE); ?>/</code> で始まるURLを、キャッシュの対象から外してください</strong>（スタッフのページが、他の人に見えてしまうのを防ぐため）。このプラグインも、保存しないよう指示を出していますが、キャッシュの設定でも、除外しておくと確実です。</p></div>
            <?php endif; ?>

            <h2>1. アプリに入れるURL</h2>
            <p><input type="text" class="large-text code" readonly value="<?php echo esc_attr($api); ?>" onclick="this.select()"></p>
            <p class="description">アプリの「設定 → サーバーとの連携」の、「サーバーのURL」に入れます。https:// で始まっている必要があります（この画面のURLが http:// なら、WordPress のSSL設定を先に済ませてください）。</p>
            <?php if (strpos($api, 'https://') !== 0) : ?>
                <div class="notice notice-warning inline"><p>このサイトのURLは、https ではありません。アプリは、https のサーバーにしかつながりません。</p></div>
            <?php endif; ?>

            <h2>2. 接続キー</h2>
            <?php if ($newKey !== null) : ?>
                <div class="notice notice-success inline">
                    <p><strong>接続キーを作りました。この画面でしか見られません。</strong>コピーして、アプリの「接続キー」に貼り付けてください。</p>
                    <p><input type="text" class="large-text code" readonly value="<?php echo esc_attr($newKey); ?>" onclick="this.select()" style="font-size:15px"></p>
                    <p>このキーを知っている人は、お店のデータを操作できます。他の人には見せないでください。このページを閉じたら、もう表示されません。</p>
                </div>
            <?php else : ?>
                <p>状態：<?php echo $s['store'] ? '<strong>作成済み</strong>（' . esc_html((string) $s['created']) . '）' : '<strong>まだ作っていません</strong>'; ?></p>
            <?php endif; ?>
            <form method="post" onsubmit="return confirm('<?php echo $s['store'] ? '接続キーを作り直します。古いキーは、すぐに使えなくなります。アプリで、新しいキーを入れ直してください。よろしいですか？' : '接続キーを作ります。'; ?>');">
                <?php wp_nonce_field('shiftapp_admin', 'shiftapp_nonce'); ?>
                <input type="hidden" name="shiftapp_action" value="make_key">
                <?php submit_button($s['store'] ? '接続キーを作り直す' : '接続キーを作る', $s['store'] ? 'secondary' : 'primary', 'submit', false); ?>
            </form>

            <h2>3. 預かっているデータ</h2>
            <p>スタッフ：<strong><?php echo (int) $s['staff']; ?>人</strong>　月：<strong><?php echo (int) $s['periods']; ?></strong>　<span class="description">（預かるのは、スタッフの表示名・希望・確定シフトだけです。時給・PIN・打刻・連絡先は預かりません）</span></p>
            <form method="post" onsubmit="return confirm('スタッフ・希望・確定シフトのデータを、すべて消します。接続キーも無効になります。元に戻せません。よろしいですか？');">
                <?php wp_nonce_field('shiftapp_admin', 'shiftapp_nonce'); ?>
                <input type="hidden" name="shiftapp_action" value="delete_all">
                <?php submit_button('預かっているデータを、すべて消す', 'delete', 'submit', false); ?>
            </form>

            <h2>運用のメモ</h2>
            <ul style="list-style:disc;margin-left:1.5em">
                <li>スタッフの専用リンクは、アプリから、<strong>1人ずつ</strong>送ってください。</li>
                <li>WordPress本体とプラグインを、最新に保ってください。管理者のログインには、2段階認証や回数制限のプラグインをおすすめします。</li>
                <li>wp-config.php の「認証用ユニークキー（AUTH_KEY など）」を変えると、接続キーとスタッフのリンクが、すべて作り直しになります。</li>
                <li>このプラグインを削除すると、預かっているデータも、すべて消えます（アプリ側のデータは、そのまま残ります）。</li>
            </ul>
        </div>
        <?php
    }
}
