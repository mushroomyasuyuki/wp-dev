<?php
declare(strict_types=1);

// 単体のサーバー（shift-server/）と同じ中心部分を、プラグインにコピーする。
//   php sync-core.php          コピーする
//   php sync-core.php --check  プラグインの中身が、元と同じかを確かめる（ちがえば失敗）
// 中心部分は、1か所（shift-server/）で直し、ここでコピーする。プラグイン側のコピーを直接直さない。

$root = dirname(__DIR__) . '/shift-server';
$dest = __DIR__ . '/shift-app-connect';
$files = [
    'app/lib.php' => 'core/lib.php',
    'app/manager_api.php' => 'core/manager_api.php',
    'app/staff_pages.php' => 'core/staff_pages.php',
    'app/dispatch.php' => 'core/dispatch.php',
    'app/schema.sql' => 'core/schema.sql',
    'public/assets/style.css' => 'assets/style.css',
    'public/assets/staff.js' => 'assets/staff.js',
];
$check = in_array('--check', $argv, true);
$bad = 0;
foreach ($files as $from => $to) {
    $src = file_get_contents("$root/$from");
    if ($src === false) {
        fwrite(STDERR, "元のファイルが読めません: $from\n");
        exit(2);
    }
    if ($check) {
        $cur = @file_get_contents("$dest/$to");
        if ($cur !== $src) {
            $bad++;
            echo "ちがいます: $to\n";
        }
    } else {
        @mkdir(dirname("$dest/$to"), 0755, true);
        file_put_contents("$dest/$to", $src);
        echo "コピー: $to\n";
    }
}
if ($check) {
    echo $bad === 0 ? "プラグインの中心部分は、元と同じです。\n" : "プラグインの中心部分が、元とちがいます。php sync-core.php を実行してください。\n";
    exit($bad === 0 ? 0 : 1);
}
