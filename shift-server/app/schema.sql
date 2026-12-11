-- シフト作成アプリ サーバー側のテーブル（MySQL 5.7 以上 / MariaDB 10.3 以上、文字コードは utf8mb4）
-- 保存する個人情報は、スタッフの表示名・希望・確定シフトだけ（時給・PIN・打刻・連絡先は預からない）。

CREATE TABLE IF NOT EXISTS stores (
  id              INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name            VARCHAR(60)  NOT NULL,
  key_hash        CHAR(64)     NOT NULL,          -- 店長の接続キーのハッシュ（キーそのものは保存しない）
  created_at      DATETIME     NOT NULL,
  last_seen_at    DATETIME     NULL,              -- 店長のアプリが最後に接続した日時（90日つながらないと、自動で消える）
  punch_lat       DOUBLE       NULL,              -- お店の場所（スタッフのページでの打刻の、GPSの判定に使う）
  punch_lng       DOUBLE       NULL,
  punch_radius    SMALLINT UNSIGNED NULL,         -- この距離（m）以内で打刻できる。NULL なら、GPSでの打刻は使わない
  qr_hash         CHAR(64)     NULL,              -- お店に貼るQRコードの秘密の文字列のハッシュ（NULL なら、QRでの打刻は使わない）
  UNIQUE KEY uq_stores_key (key_hash)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS staff (
  id              INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  store_id        INT UNSIGNED NOT NULL,
  ext_id          VARCHAR(40)  NOT NULL,          -- アプリ側のスタッフID
  name            VARCHAR(40)  NOT NULL,
  token_hash      CHAR(64)     NOT NULL,          -- 専用リンクのトークンのハッシュ
  active          TINYINT(1)   NOT NULL DEFAULT 1,
  created_at      DATETIME     NOT NULL,
  revoked_at      DATETIME     NULL,
  UNIQUE KEY uq_staff_ext (store_id, ext_id),
  UNIQUE KEY uq_staff_token (token_hash),
  CONSTRAINT fk_staff_store FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS periods (
  id              INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  store_id        INT UNSIGNED NOT NULL,
  ext_id          VARCHAR(40)  NOT NULL,
  year            SMALLINT     NOT NULL,
  month           TINYINT      NOT NULL,          -- 期間の「終わる月」（締め日が末日なら、その月）
  start_date      DATE         NULL,              -- 月をまたぐ期間の、最初の日（NULL なら、year/month の1日から末日まで）
  end_date        DATE         NULL,              -- 月をまたぐ期間の、最後の日
  status          ENUM('collecting','draft','published') NOT NULL,
  deadline        DATE         NULL,              -- この日の終わりまで希望を出せる（日本時間）
  label           VARCHAR(30)  NULL,              -- 月ごと以外の期間の呼び名（「1/4〜1/10」）。NULL なら「○月」
  open_min        SMALLINT UNSIGNED NULL,         -- お店の営業時間（希望の時間を選ぶ範囲）
  close_min       SMALLINT UNSIGNED NULL,
  days_json       MEDIUMTEXT   NOT NULL,          -- 日ごとの休業・祝日名（アプリが決めた内容）
  schedule_json   MEDIUMTEXT   NULL,              -- 確定したシフト（published のときだけ）
  allow_view_all  TINYINT(1)   NOT NULL DEFAULT 1,
  published_at    DATETIME     NULL,
  updated_at      DATETIME     NOT NULL,
  UNIQUE KEY uq_periods_ext (store_id, ext_id),
  KEY ix_periods_ym (store_id, year, month),
  CONSTRAINT fk_periods_store FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS availability (
  period_id       INT UNSIGNED NOT NULL,
  staff_id        INT UNSIGNED NOT NULL,
  day             TINYINT UNSIGNED NOT NULL,
  value           TINYINT UNSIGNED NOT NULL,      -- 1=○ 2=△ 3=×
  from_min        SMALLINT UNSIGNED NULL,         -- 出られる時間帯の開始（0時からの分。NULL=終日）
  to_min          SMALLINT UNSIGNED NULL,         -- 出られる時間帯の終了（翌日にまたがる場合は 1440 超え）
  PRIMARY KEY (period_id, staff_id, day),
  CONSTRAINT fk_av_period FOREIGN KEY (period_id) REFERENCES periods(id) ON DELETE CASCADE,
  CONSTRAINT fk_av_staff  FOREIGN KEY (staff_id)  REFERENCES staff(id)   ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS submissions (
  period_id       INT UNSIGNED NOT NULL,
  staff_id        INT UNSIGNED NOT NULL,
  note            VARCHAR(200) NOT NULL DEFAULT '',
  submitted_at    DATETIME     NOT NULL,
  PRIMARY KEY (period_id, staff_id),
  CONSTRAINT fk_sub_period FOREIGN KEY (period_id) REFERENCES periods(id) ON DELETE CASCADE,
  CONSTRAINT fk_sub_staff  FOREIGN KEY (staff_id)  REFERENCES staff(id)   ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- 総当たり・連打を防ぐための、アクセス回数の記録（古いものは自動で消す）
CREATE TABLE IF NOT EXISTS rate_limits (
  bucket          CHAR(64)     NOT NULL,          -- 回数を数える相手（IPやトークンのハッシュ）と用途
  window_start    INT UNSIGNED NOT NULL,          -- 区切りの開始（UNIX秒）
  hits            INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (bucket, window_start)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- スタッフのページでの打刻（店長のアプリが取り込んだら、印をつけ、数日で消える）。位置情報は、保存しない。
CREATE TABLE IF NOT EXISTS punches (
  id              INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  staff_id        INT UNSIGNED NOT NULL,
  kind            VARCHAR(3)   NOT NULL,          -- in / out
  via             VARCHAR(3)   NOT NULL DEFAULT 'gps',  -- gps / qr
  at              DATETIME     NOT NULL,          -- サーバーの時計（日本時間）
  pulled_at       DATETIME     NULL,
  KEY ix_punches_staff (staff_id, id),
  CONSTRAINT fk_punches_staff FOREIGN KEY (staff_id) REFERENCES staff(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- スタッフが自分で見る、勤怠の実績（店長のアプリが送る。日付・出勤・退勤・実働時間だけ。時給は、含まない）
CREATE TABLE IF NOT EXISTS attendance (
  id              INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  staff_id        INT UNSIGNED NOT NULL,
  rec_id          VARCHAR(40)  NOT NULL,          -- アプリ側の記録ID
  work_date       DATE         NOT NULL,          -- 出勤した日
  in_at           DATETIME     NOT NULL,          -- 日本時間
  out_at          DATETIME     NULL,
  work_min        SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  state           VARCHAR(8)   NOT NULL DEFAULT 'ok',  -- ok / forgot（退勤の打刻忘れ）/ working（出勤中）
  UNIQUE KEY uq_att (staff_id, rec_id),
  KEY ix_att_date (staff_id, work_date),
  CONSTRAINT fk_att_staff FOREIGN KEY (staff_id) REFERENCES staff(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
