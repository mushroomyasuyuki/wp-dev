<?php
declare(strict_types=1);

// 共通の部品：設定の読み込み、DB接続、乱数・ハッシュ、入力の検証、回数制限、応答の出力。
// 外部のライブラリは使わない（PHP標準だけ）。さくらのレンタルサーバーにそのまま置ける。

namespace ShiftServer;

use PDO;

const MAX_BODY_BYTES = 262144; // 受け付ける本文の最大（256KB）
const TZ = 'Asia/Tokyo';
const RETENTION_DAYS = 90; // 店長のアプリが、これだけの日数つながらないと、そのお店のデータは自動で消える

final class Config
{
    /** @var array<string,mixed> */
    private static array $values = [];

    /** @param array<string,mixed> $values */
    public static function set(array $values): void
    {
        self::$values = $values;
    }

    public static function get(string $key, mixed $default = null): mixed
    {
        return self::$values[$key] ?? $default;
    }
}

/** 複数の組織を預かるモード（VPS用）。config.php の multi_tenant が true のときだけ有効。WordPress のプラグインでは使わない。 */
function multiTenant(): bool
{
    return Config::get('multi_tenant', false) === true;
}

/**
 * 組織の契約状態を確かめる（複数組織モードのみ）。使えるときは true。
 * 組織に属さないお店、停止中の組織、期限切れの組織は、使えない。
 *
 * @param array<string,mixed> $row org_id / org_status / valid_until を含む行
 */
function orgIsActive(array $row): bool
{
    if ($row['org_id'] === null || (string) ($row['org_status'] ?? '') !== 'active') {
        return false;
    }
    $until = $row['valid_until'] ?? null;
    return $until === null || (string) $until >= now()->format('Y-m-d');
}

/**
 * データベース。単体のPHPでは PDO、WordPress のプラグインでは、WordPress の $wpdb を包んだ
 * 同じ形の部品（db_factory）を使う。呼び出し側は、どちらかを意識しない。
 *
 * @return PDO|object
 */
function db(): object
{
    static $pdo = null;
    if (is_object($pdo)) {
        return $pdo;
    }
    $factory = Config::get('db_factory');
    if (is_callable($factory)) {
        $pdo = $factory();
        return $pdo;
    }
    $dsn = (string) Config::get('db_dsn');
    $pdo = new PDO($dsn, (string) Config::get('db_user', ''), (string) Config::get('db_pass', ''), [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        PDO::ATTR_EMULATE_PREPARES => false, // 値はSQLに埋め込まず、必ず別に渡す
    ]);
    return $pdo;
}

function now(): \DateTimeImmutable
{
    return new \DateTimeImmutable('now', new \DateTimeZone(TZ));
}

function nowSql(): string
{
    return now()->format('Y-m-d H:i:s');
}

/** 推測できない長いトークンを作る（256ビット）。 */
function newToken(): string
{
    return rtrim(strtr(base64_encode(random_bytes(32)), '+/', '-_'), '=');
}

/** トークンや接続キーを、サーバーの秘密の値（pepper）と組み合わせてハッシュ化する。 */
function hashToken(string $token): string
{
    return hash_hmac('sha256', $token, (string) Config::get('pepper'));
}

function isValidToken(string $t): bool
{
    return (bool) preg_match('/^[A-Za-z0-9_-]{43}$/', $t);
}

/** 回数制限。上限を超えたら true を返す（アクセスを断る）。 */
function rateLimited(string $bucketKey, int $limit, int $windowSec): bool
{
    $window = intdiv(time(), $windowSec) * $windowSec;
    $bucket = hash('sha256', $bucketKey);
    $pdo = db();
    $pdo->prepare('INSERT INTO rate_limits (bucket, window_start, hits) VALUES (?, ?, 1)
                   ON DUPLICATE KEY UPDATE hits = hits + 1')->execute([$bucket, $window]);
    $st = $pdo->prepare('SELECT hits FROM rate_limits WHERE bucket = ? AND window_start = ?');
    $st->execute([$bucket, $window]);
    $hits = (int) ($st->fetchColumn() ?: 0);
    if (random_int(1, 200) === 1) { // ときどき、古い記録を消す
        $pdo->prepare('DELETE FROM rate_limits WHERE window_start < ?')->execute([time() - 86400]);
    }
    return $hits > $limit;
}

function clientIp(): string
{
    // 信頼できるのは、サーバーが付ける REMOTE_ADDR だけ（X-Forwarded-For は偽装できるため使わない）。
    return (string) ($_SERVER['REMOTE_ADDR'] ?? '0.0.0.0');
}

final class HttpError extends \RuntimeException
{
    public function __construct(public readonly int $status, string $message, public readonly string $errorCode = 'error')
    {
        parent::__construct($message);
    }
}

function securityHeaders(bool $html): void
{
    header_remove('X-Powered-By'); // PHPの版を、外に知らせない
    header('X-Content-Type-Options: nosniff');
    header('Referrer-Policy: no-referrer'); // URLに入っているトークンを、他のサイトへ漏らさない
    header('X-Frame-Options: DENY');
    header('Cache-Control: no-store');
    header('X-Robots-Tag: noindex, nofollow');
    header('Cross-Origin-Resource-Policy: same-origin');
    if (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off') {
        header('Strict-Transport-Security: max-age=31536000');
    }
    if ($html) {
        header("Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'");
    }
}

/** @param array<string,mixed> $data */
function json(int $status, array $data): never
{
    http_response_code($status);
    securityHeaders(false);
    header('Content-Type: application/json; charset=utf-8');
    echo json_encode($data, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR);
    exit;
}

/** @return array<string,mixed> */
function readJsonBody(): array
{
    $len = (int) ($_SERVER['CONTENT_LENGTH'] ?? 0);
    if ($len > MAX_BODY_BYTES) {
        throw new HttpError(413, '送るデータが大きすぎます。', 'too_large');
    }
    $raw = file_get_contents('php://input', false, null, 0, MAX_BODY_BYTES + 1);
    if ($raw === false || strlen($raw) > MAX_BODY_BYTES) {
        throw new HttpError(413, '送るデータが大きすぎます。', 'too_large');
    }
    $ctype = strtolower((string) ($_SERVER['CONTENT_TYPE'] ?? ''));
    if (!str_starts_with($ctype, 'application/json')) {
        throw new HttpError(415, 'JSON形式で送ってください。', 'bad_content_type');
    }
    try {
        $data = json_decode($raw, true, 16, JSON_THROW_ON_ERROR);
    } catch (\JsonException) {
        throw new HttpError(400, 'データの形式が正しくありません。', 'bad_json');
    }
    if (!is_array($data)) {
        throw new HttpError(400, 'データの形式が正しくありません。', 'bad_json');
    }
    return $data;
}

/** 制御文字を取り除き、長さを制限した文字列にする。 */
function cleanString(mixed $v, int $maxChars): string
{
    if (!is_string($v)) {
        return '';
    }
    $v = preg_replace('/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/u', '', $v) ?? '';
    $v = trim($v);
    return mb_substr($v, 0, $maxChars, 'UTF-8');
}

function isValidExtId(mixed $v): bool
{
    return is_string($v) && (bool) preg_match('/^[A-Za-z0-9_-]{1,40}$/', $v);
}

/** CSS・JS の置き場所（URLの先頭）。単体のPHPは /assets、WordPress では、プラグインのフォルダのURL。 */
/** CSS の URL に付ける。サーバーを更新したら、スマホに残った古い CSS を、すぐ使わなくする */
const SERVER_VERSION = '0.5.2';

function assetBase(): string
{
    return rtrim((string) Config::get('asset_base', '/assets'), '/');
}

function h(string $s): string
{
    return htmlspecialchars($s, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8');
}

/** 期間の最初の日。月をまたぐ期間は start_date、ふつうの月は、その月の1日。 */
function periodStart(array $p): \DateTimeImmutable
{
    $sd = (string) ($p['start_date'] ?? '');
    if ($sd !== '') {
        return new \DateTimeImmutable($sd);
    }
    return new \DateTimeImmutable(sprintf('%04d-%02d-01', (int) $p['year'], (int) $p['month']));
}

/** 期間の日数。 */
function periodLength(array $p): int
{
    $ed = (string) ($p['end_date'] ?? '');
    if ($ed !== '' && (string) ($p['start_date'] ?? '') !== '') {
        return (int) periodStart($p)->diff(new \DateTimeImmutable($ed))->days + 1;
    }
    return daysInMonth((int) $p['year'], (int) $p['month']);
}

/** 期間の d 日目（1始まり）の、本当の日付。 */
function periodDate(array $p, int $d): \DateTimeImmutable
{
    return periodStart($p)->modify('+' . ($d - 1) . ' days');
}

function daysInMonth(int $year, int $month): int
{
    return (int) (new \DateTimeImmutable(sprintf('%04d-%02d-01', $year, $month)))->format('t');
}

/**
 * 長くつながっていないお店のデータを、まとめて消す（スタッフ・希望・シフトも一緒に消える）。
 * ①最後の接続から RETENTION_DAYS 日たったお店　②スタッフが1人もいないまま14日たったお店。
 * 1日1回、cron から `php bin/admin.php cleanup` で呼ぶ。消したお店の数を返す。
 */
function purgeInactiveStores(?\DateTimeImmutable $at = null): int
{
    $at ??= now();
    $limit = $at->modify('-' . RETENTION_DAYS . ' days')->format('Y-m-d H:i:s');
    $emptyLimit = $at->modify('-14 days')->format('Y-m-d H:i:s');
    $st = db()->prepare('DELETE FROM stores WHERE COALESCE(last_seen_at, created_at) < ?
                         OR (COALESCE(last_seen_at, created_at) < ? AND NOT EXISTS (SELECT 1 FROM staff WHERE staff.store_id = stores.id))');
    $st->execute([$limit, $emptyLimit]);
    return $st->rowCount();
}

/** 2点（緯度・経度）の距離（メートル）。 */
function distanceMeters(float $lat1, float $lng1, float $lat2, float $lng2): float
{
    $r = 6371000.0;
    $p1 = deg2rad($lat1);
    $p2 = deg2rad($lat2);
    $dp = $p2 - $p1;
    $dl = deg2rad($lng2 - $lng1);
    $a = sin($dp / 2) ** 2 + cos($p1) * cos($p2) * sin($dl / 2) ** 2;
    return 2 * $r * asin(min(1.0, sqrt($a)));
}

/** 勤怠の実績は、1年（366日）たったら消す（cleanup と、アプリからの送信のときに呼ぶ）。 */
function purgeOldAttendance(?\DateTimeImmutable $at = null): int
{
    $at ??= now();
    $st = db()->prepare('DELETE FROM attendance WHERE work_date < ?');
    $st->execute([$at->modify('-366 days')->format('Y-m-d')]);
    return $st->rowCount();
}

/** 取り込み済みの打刻を、数日たったら消す（cleanup から呼ぶ）。 */
function purgePulledPunches(?\DateTimeImmutable $at = null): int
{
    $at ??= now();
    $st = db()->prepare('DELETE FROM punches WHERE pulled_at IS NOT NULL AND pulled_at < ?');
    $st->execute([$at->modify('-3 days')->format('Y-m-d H:i:s')]);
    return $st->rowCount();
}
