<?php
/**
 * WordPress の $wpdb を、サーバーの中心部分（core/）が使う「PDOに似た形」で包む部品。
 * 中心部分は、単体のPHPでも使うため、PDOと同じ使い方（prepare → execute → fetch）にそろえてある。
 *
 * 安全のしくみ：
 *  - 値は、必ず $wpdb->prepare に渡す（SQLの文字列に直接入れない）。NULLだけは、SQLの NULL にする。
 *  - テーブル名は、FROM / JOIN / INTO / UPDATE / TABLE の直後にあるものだけ、WordPress の接頭辞つきに置き換える。
 *  - エラーは、画面に出さず、例外にする（SQLの内容を、利用者に見せない）。
 */

namespace ShiftAppConnect;

if (!defined('ABSPATH')) {
    exit;
}

final class WpDb
{
    public const TABLES = ['stores', 'staff', 'periods', 'availability', 'submissions', 'rate_limits'];

    private bool $inTransaction = false;

    public function __construct(private \wpdb $wpdb)
    {
    }

    public static function tableName(\wpdb $wpdb, string $name): string
    {
        return $wpdb->prefix . 'shiftapp_' . $name;
    }

    /** SQLの中の、決まったテーブル名を、接頭辞つきの名前に置き換える。 */
    public function rewrite(string $sql): string
    {
        $names = implode('|', self::TABLES);
        $sql = (string) preg_replace_callback(
            '/\bCONSTRAINT(\s+)(\w+)/i',
            fn (array $m) => 'CONSTRAINT' . $m[1] . '`' . $this->wpdb->prefix . 'shiftapp_' . $m[2] . '`',
            $sql
        );
        return (string) preg_replace_callback(
            '/\b(FROM|JOIN|INTO|UPDATE|REFERENCES|TABLE(?:\s+IF\s+NOT\s+EXISTS|\s+IF\s+EXISTS)?)(\s+)(' . $names . ')\b/i',
            fn (array $m) => $m[1] . $m[2] . '`' . self::tableName($this->wpdb, $m[3]) . '`',
            $sql
        );
    }

    public function prepare(string $sql): WpStmt
    {
        return new WpStmt($this, $this->rewrite($sql));
    }

    public function exec(string $sql): int
    {
        return $this->run($this->rewrite($sql));
    }

    public function beginTransaction(): bool
    {
        $this->run('START TRANSACTION');
        $this->inTransaction = true;
        return true;
    }

    public function commit(): bool
    {
        $this->run('COMMIT');
        $this->inTransaction = false;
        return true;
    }

    public function rollBack(): bool
    {
        if ($this->inTransaction) {
            $this->wpdb->query('ROLLBACK');
            $this->inTransaction = false;
        }
        return true;
    }

    /** 変更のSQLを実行して、影響を受けた行数を返す。 */
    public function run(string $sql): int
    {
        $prev = $this->quiet();
        try {
            $r = $this->wpdb->query($sql);
            $this->check();
            return is_int($r) ? $r : 0;
        } finally {
            $this->restore($prev);
        }
    }

    /** @return list<array<string,mixed>> */
    public function select(string $sql): array
    {
        $prev = $this->quiet();
        try {
            $rows = $this->wpdb->get_results($sql, ARRAY_A);
            $this->check();
            return is_array($rows) ? $rows : [];
        } finally {
            $this->restore($prev);
        }
    }

    /** 値（args）を安全に埋め込んだSQLを作る。?を、%d / %s / NULL に置き換えて、$wpdb->prepare に渡す。 */
    public function bind(string $sql, array $args): string
    {
        if ($args === []) {
            return $sql;
        }
        $parts = explode('?', $sql);
        if (count($parts) - 1 !== count($args)) {
            throw new \RuntimeException('SQLの?の数と、値の数が合いません');
        }
        $format = $parts[0];
        $values = [];
        foreach (array_values($args) as $i => $v) {
            if ($v === null) {
                $format .= 'NULL';
            } elseif (is_int($v) || is_bool($v)) {
                $format .= '%d';
                $values[] = (int) $v;
            } else {
                $format .= '%s';
                $values[] = (string) $v;
            }
            $format .= $parts[$i + 1];
        }
        // SQLの中にもともとある % は、prepare に誤解されないよう、重ねておく。
        // （このコードのSQLには % は含まれないが、将来の変更で事故にならないようにする）
        $format = $this->protectPercent($format);
        return $values === [] ? $format : (string) $this->wpdb->prepare($format, ...$values);
    }

    private function protectPercent(string $format): string
    {
        // 自分で入れた %d / %s 以外の % を、%% にする。
        return (string) preg_replace('/%(?![ds])/', '%%', $format);
    }

    private function quiet(): array
    {
        $prev = ['show' => $this->wpdb->show_errors, 'suppress' => $this->wpdb->suppress_errors];
        $this->wpdb->show_errors = false;
        $this->wpdb->suppress_errors(true);
        $this->wpdb->last_error = '';
        return $prev;
    }

    private function restore(array $prev): void
    {
        $this->wpdb->show_errors = $prev['show'];
        $this->wpdb->suppress_errors((bool) $prev['suppress']);
    }

    private function check(): void
    {
        if ($this->wpdb->last_error !== '') {
            // SQLの詳細は、利用者には見せない。サーバーのエラーログに残すため、例外のメッセージには入れる。
            throw new \RuntimeException('database error: ' . $this->wpdb->last_error);
        }
    }
}

final class WpStmt
{
    /** @var list<array<string,mixed>> */
    private array $rows = [];
    private int $pos = 0;
    private int $affected = 0;

    public function __construct(private WpDb $db, private string $sql)
    {
    }

    public function execute(array $args = []): bool
    {
        $sql = $this->db->bind($this->sql, $args);
        $this->rows = [];
        $this->pos = 0;
        if (preg_match('/^\s*(SELECT|SHOW)\b/i', $sql)) {
            $this->rows = $this->db->select($sql);
            $this->affected = count($this->rows);
        } else {
            $this->affected = $this->db->run($sql);
        }
        return true;
    }

    /** @return array<string,mixed>|false */
    public function fetch(): array|false
    {
        return $this->rows[$this->pos++] ?? false;
    }

    /** @return list<array<string,mixed>> */
    public function fetchAll(int $mode = 0, mixed ...$args): array
    {
        $rest = array_slice($this->rows, $this->pos);
        $this->pos = count($this->rows);
        return $rest;
    }

    public function fetchColumn(int $column = 0): mixed
    {
        $row = $this->fetch();
        if ($row === false) {
            return false;
        }
        $vals = array_values($row);
        return $vals[$column] ?? false;
    }

    public function rowCount(): int
    {
        return $this->affected;
    }
}
