// スタッフのページの動き（希望のタップ切り替えと、提出）。外部のライブラリは使わない。
(() => {
  'use strict';
  const MARKS = ['–', '○', '△', '×'];
  const LABELS = ['未入力', '出られる', '迷う', '出られない'];

  // 提出ボタンの見た目：提出前は青緑「この内容で提出する」、提出後は緑「✓ 提出済み」。内容を変えたら、提出前に戻る。
  const LABEL_TODO = 'この内容で提出する';
  const LABEL_DONE = '✓ 提出済み';
  let submitBtn = null;
  function markDone(done) {
    if (!submitBtn) return;
    submitBtn.classList.toggle('done', done);
    submitBtn.textContent = done ? LABEL_DONE : LABEL_TODO;
  }

  function setValue(btn, v) {
    if (Number(btn.dataset.v) !== v) markDone(false);
    btn.dataset.v = String(v);
    btn.className = btn.className.replace(/\bv[0-3]\b/, 'v' + v);
    const mk = btn.querySelector('.mk');
    if (mk) mk.textContent = MARKS[v];
    btn.setAttribute('aria-label', btn.dataset.day + '日 ' + LABELS[v]);
  }

  document.querySelectorAll('section[data-period]').forEach((section) => {
    const days = Array.from(section.querySelectorAll('button.day'));
    const msg = section.querySelector('#msg');
    const say = (text, kind) => {
      if (!msg) return;
      msg.textContent = text;
      msg.className = 'msg' + (kind ? ' ' + kind : '');
    };

    // ---- 出られる時間（○・△の日だけ）
    const OPEN = section.dataset.open ? Number(section.dataset.open) : 480;
    const CLOSE = section.dataset.close ? Number(section.dataset.close) : 1320;
    const timesBox = section.querySelector('#times');
    const timeRows = section.querySelector('#time-rows');
    const hhmm = (m) => String(Math.floor((m % 1440) / 60)).padStart(2, '0') + ':' + String(m % 60).padStart(2, '0');
    const toMin = (t) => { const [h, mm] = t.split(':').map(Number); return h * 60 + mm; };
    const modeOf = (b) => {
      if (b.dataset.from === undefined || b.dataset.to === undefined) return 'all';
      const f = Number(b.dataset.from), t = Number(b.dataset.to);
      if (f === OPEN && t === 720 && OPEN < 720) return 'am';
      if (f === 720 && t === CLOSE && CLOSE > 720) return 'pm';
      return 'custom';
    };
    function renderTimes() {
      if (!timesBox || !timeRows) return;
      timeRows.textContent = '';
      let n = 0;
      days.forEach((b) => {
        const v = Number(b.dataset.v);
        if (v !== 1 && v !== 2) return;
        n++;
        const row = document.createElement('div');
        row.className = 'time-row';
        const name = document.createElement('span');
        name.className = 'time-day';
        name.textContent = (b.dataset.label || b.dataset.day + '日') + ' ' + MARKS[v];
        const sel = document.createElement('select');
        sel.setAttribute('aria-label', name.textContent + ' 出られる時間');
        const opts = [['all', '終日']];
        if (OPEN < 720) opts.push(['am', '午前だけ']);
        if (CLOSE > 720) opts.push(['pm', '午後だけ']);
        opts.push(['custom', '時間を指定']);
        opts.forEach(([val, text]) => { const o = document.createElement('option'); o.value = val; o.textContent = text; sel.appendChild(o); });
        sel.value = modeOf(b);
        const range = document.createElement('span');
        range.className = 'time-range';
        const f = document.createElement('input');
        f.type = 'time'; f.step = '900';
        const t = document.createElement('input');
        t.type = 'time'; t.step = '900';
        const fill = () => {
          f.value = hhmm(b.dataset.from !== undefined ? Number(b.dataset.from) : OPEN);
          t.value = hhmm(b.dataset.to !== undefined ? Number(b.dataset.to) : CLOSE);
        };
        const apply = () => {
          const mode = sel.value;
          range.hidden = mode !== 'custom';
          if (mode === 'all') { delete b.dataset.from; delete b.dataset.to; }
          else if (mode === 'am') { b.dataset.from = String(OPEN); b.dataset.to = '720'; }
          else if (mode === 'pm') { b.dataset.from = '720'; b.dataset.to = String(CLOSE); }
          else {
            if (b.dataset.from === undefined) { b.dataset.from = String(OPEN); b.dataset.to = String(CLOSE); }
            fill();
          }
          markDone(false);
        };
        sel.addEventListener('change', apply);
        const edit = () => {
          if (!f.value || !t.value) return;
          const a = toMin(f.value);
          let z = toMin(t.value);
          if (z <= a) z += 1440; // 終わりが始まりより前なら、翌日の時刻
          b.dataset.from = String(a);
          b.dataset.to = String(z);
          markDone(false);
        };
        f.addEventListener('change', edit);
        t.addEventListener('change', edit);
        fill();
        range.hidden = sel.value !== 'custom';
        range.append(f, document.createTextNode(' 〜 '), t);
        row.append(name, sel, range);
        timeRows.appendChild(row);
      });
      timesBox.hidden = n === 0;
    }

    days.forEach((b) => b.addEventListener('click', () => {
      setValue(b, (Number(b.dataset.v) + 1) % 4);
      if (Number(b.dataset.v) === 3 || Number(b.dataset.v) === 0) { delete b.dataset.from; delete b.dataset.to; }
      renderTimes();
      say('', '');
    }));

    const allOk = section.querySelector('[data-action="all-ok"]');
    if (allOk) allOk.addEventListener('click', () => { days.forEach((b) => setValue(b, 1)); renderTimes(); });

    const weekendNg = section.querySelector('[data-action="weekend-ng"]');
    if (weekendNg) weekendNg.addEventListener('click', () => days.forEach((b) => {
      const wd = Number(b.dataset.wd);
      if (wd === 0 || wd === 6) setValue(b, 3);
      else if (Number(b.dataset.v) === 0) setValue(b, 1);
      if (Number(b.dataset.v) === 3) { delete b.dataset.from; delete b.dataset.to; }
    }));
    if (weekendNg) weekendNg.addEventListener('click', renderTimes);

    renderTimes();

    const submit = section.querySelector('[data-action="submit"]');
    submitBtn = submit;
    const noteEl = section.querySelector('#note');
    if (noteEl) noteEl.addEventListener('input', () => markDone(false));
    if (submit) submit.addEventListener('click', async () => {
      const payload = {};
      const times = {};
      days.forEach((b) => {
        const v = Number(b.dataset.v);
        if (v > 0) payload[b.dataset.day] = v;
        if ((v === 1 || v === 2) && b.dataset.from !== undefined && b.dataset.to !== undefined) times[b.dataset.day] = [Number(b.dataset.from), Number(b.dataset.to)];
      });
      const note = section.querySelector('#note');
      submit.disabled = true;
      say('送っています…', '');
      try {
        const res = await fetch(location.pathname.replace(/\/+$/, '') + '/availability', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          credentials: 'omit',
          referrerPolicy: 'no-referrer',
          body: JSON.stringify({ period: section.dataset.period, days: payload, times, note: note ? note.value : '' }),
        });
        const data = await res.json().catch(() => ({}));
        if (res.ok && data.ok) {
          say('提出しました。締切までは、何度でも直せます。', 'good');
          markDone(true);
        } else {
          say(data.message || '送れませんでした。もう一度お試しください。', 'err');
        }
      } catch (e) {
        say('通信できませんでした。電波のよい所で、もう一度お試しください。', 'err');
      } finally {
        submit.disabled = false;
      }
    });
  });

  // ---- タイムカード（GPS・QRコード）
  const STORE_KEY = 'shiftStaffToken';
  // 自分専用のページを開いたら、そのスマホに、リンクを覚えさせる（お店のQRコードを読んだときに、本人と分かるように）。
  const mine = location.pathname.match(/\/s\/([A-Za-z0-9_-]{43})\/?$/);
  if (mine) { try { localStorage.setItem(STORE_KEY, mine[1]); } catch (e) { /* 保存できなくても、ページは使える */ } }

  const pmsg = document.getElementById('punch-msg');
  const psay = (text, kind) => { if (pmsg) { pmsg.textContent = text; pmsg.className = 'msg' + (kind ? ' ' + kind : ''); } };

  async function sendPunch(token, body) {
    const res = await fetch('/s/' + token + '/punch', {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'omit', referrerPolicy: 'no-referrer', body: JSON.stringify(body),
    });
    const data = await res.json().catch(() => ({}));
    return { ok: res.ok && data.ok, data };
  }

  // GPSでの打刻（自分専用のページ）
  const gps = document.getElementById('punch');
  if (gps && mine) {
    const btn = gps.querySelector('[data-action="punch"]');
    const state = document.getElementById('punch-state');
    let working = gps.dataset.working === '1';
    const paint = (since) => {
      btn.textContent = working ? '退勤する' : '出勤する';
      if (state) state.textContent = working ? '出勤中です' + (since ? '（' + since + '〜）' : '') : 'いまは、退勤しています。';
    };
    btn.addEventListener('click', () => {
      if (!navigator.geolocation) { psay('このブラウザでは、位置情報が使えません。', 'err'); return; }
      btn.disabled = true;
      psay('位置を確かめています…', '');
      navigator.geolocation.getCurrentPosition(async (pos) => {
        try {
          const r = await sendPunch(mine[1], { kind: working ? 'out' : 'in', lat: pos.coords.latitude, lng: pos.coords.longitude, accuracy: pos.coords.accuracy });
          if (r.ok) {
            working = r.data.kind === 'in';
            paint(r.data.time);
            psay((working ? '出勤' : '退勤') + 'を記録しました（' + r.data.time + '）。', 'good');
          } else {
            psay(r.data.message || '打刻できませんでした。', 'err');
          }
        } catch (e) {
          psay('通信できませんでした。電波のよい所で、もう一度お試しください。', 'err');
        } finally { btn.disabled = false; }
      }, (err) => {
        btn.disabled = false;
        psay(err && err.code === 1 ? '位置情報が許可されていません。ブラウザの設定で、許可してください。' : '位置を取得できませんでした。もう一度お試しください。', 'err');
      }, { enableHighAccuracy: true, timeout: 15000, maximumAge: 0 });
    });
  }

  // お店のQRコードでの打刻（名前の一覧から、自分の名前を押す）
  const qr = document.getElementById('qr');
  if (qr) {
    qr.querySelectorAll('.qr-row').forEach((row) => {
      const btn = row.querySelector('[data-action="qr-punch"]');
      const status = row.querySelector('.qr-status');
      const name = row.querySelector('strong').textContent;
      btn.addEventListener('click', async () => {
        const working = row.dataset.working === '1';
        btn.disabled = true;
        psay('送っています…', '');
        try {
          const res = await fetch('/q/' + qr.dataset.qr + '/punch', {
            method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'omit', referrerPolicy: 'no-referrer',
            body: JSON.stringify({ kind: working ? 'out' : 'in', staffId: Number(row.dataset.staff) }),
          });
          const d = await res.json().catch(() => ({}));
          if (res.ok && d.ok) {
            const nowWorking = d.kind === 'in';
            row.dataset.working = nowWorking ? '1' : '0';
            status.textContent = nowWorking ? '出勤中です（' + d.time + '〜）' : 'いまは、退勤しています。';
            btn.textContent = nowWorking ? '退勤する' : '出勤する';
            psay(name + 'さん：' + (nowWorking ? '出勤' : '退勤') + 'を記録しました（' + d.time + '）。', 'good');
          } else {
            psay(d.message || '打刻できませんでした。', 'err');
          }
        } catch (e) {
          psay('通信できませんでした。電波のよい所で、もう一度お試しください。', 'err');
        } finally { btn.disabled = false; }
      });
    });
  }
})();
