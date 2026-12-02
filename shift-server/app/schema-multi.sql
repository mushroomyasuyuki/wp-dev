-- 複数の組織を預かるモード（VPS用）の追加テーブル。bin/admin.php migrate が使う。WordPress のプラグインには入れない。
CREATE TABLE IF NOT EXISTS organizations (
  id              INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name            VARCHAR(60)  NOT NULL,
  status          VARCHAR(12)  NOT NULL DEFAULT 'active',   -- active / suspended
  plan            VARCHAR(20)  NOT NULL DEFAULT 'standard',
  max_stores      SMALLINT UNSIGNED NOT NULL DEFAULT 1,
  max_staff       SMALLINT UNSIGNED NOT NULL DEFAULT 100,    -- 1店あたり
  valid_until     DATE         NULL,                         -- この日まで有効（NULL は期限なし）
  created_at      DATETIME     NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
