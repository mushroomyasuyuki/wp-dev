<?php
declare(strict_types=1);

// 入口。すべてのアクセスは、ここから app/ の中の処理に渡される。
// app/ は、公開ディレクトリの外に置くのが安全（さくらのレンタルサーバーでは ~/shift-app/app など）。
// 置き場所を変えたときは、次の1行だけを書き換える。
$appDir = getenv('SHIFT_APP_DIR') ?: dirname(__DIR__) . '/app';

require $appDir . '/bootstrap.php';
\ShiftServer\run($appDir);
