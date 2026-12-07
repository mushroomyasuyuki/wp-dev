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

    days.forEach((b) => b.addEventListener('click', () => {
      setValue(b, (Number(b.dataset.v) + 1) % 4);
      say('', '');
    }));

    const allOk = section.querySelector('[data-action="all-ok"]');
    if (allOk) allOk.addEventListener('click', () => days.forEach((b) => setValue(b, 1)));

    const weekendNg = section.querySelector('[data-action="weekend-ng"]');
    if (weekendNg) weekendNg.addEventListener('click', () => days.forEach((b) => {
      const wd = Number(b.dataset.wd);
      if (wd === 0 || wd === 6) setValue(b, 3);
      else if (Number(b.dataset.v) === 0) setValue(b, 1);
    }));

    const submit = section.querySelector('[data-action="submit"]');
    submitBtn = submit;
    const noteEl = section.querySelector('#note');
    if (noteEl) noteEl.addEventListener('input', () => markDone(false));
    if (submit) submit.addEventListener('click', async () => {
      const payload = {};
      days.forEach((b) => {
        const v = Number(b.dataset.v);
        if (v > 0) payload[b.dataset.day] = v;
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
          body: JSON.stringify({ period: section.dataset.period, days: payload, note: note ? note.value : '' }),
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

  // お店のQRコードでの打刻
  const qr = document.getElementById('qr');
  if (qr) {
    const st = document.getElementById('qr-state');
    const btn = qr.querySelector('[data-action="qr-punch"]');
    let token = null;
    try { token = localStorage.getItem(STORE_KEY); } catch (e) { token = null; }
    let working = false;
    const paint = (name, since) => {
      st.textContent = name + 'さん：' + (working ? '出勤中です' + (since ? '（' + since + '〜）' : '') : 'いまは、退勤しています。');
      btn.textContent = working ? '退勤する' : '出勤する';
      btn.hidden = false;
    };
    const who = { name: '' };
    if (!token) {
      st.textContent = 'このスマホでは、まだ、自分専用のページを開いていません。お店からもらったリンクを、一度、開いてから、もう一度、QRコードを読み込んでください。';
    } else {
      fetch('/s/' + token + '/punch', { credentials: 'omit', referrerPolicy: 'no-referrer' }).then((r) => r.json()).then((d) => {
        if (!d.ok) { st.textContent = '自分専用のリンクが、使えなくなっています。お店の人に、新しいリンクをもらってください。'; return; }
        who.name = d.name; working = !!d.working; paint(d.name, d.since);
      }).catch(() => { st.textContent = '通信できませんでした。電波のよい所で、もう一度お試しください。'; });
      btn.addEventListener('click', async () => {
        btn.disabled = true;
        psay('送っています…', '');
        try {
          const r = await sendPunch(token, { kind: working ? 'out' : 'in', qr: qr.dataset.qr });
          if (r.ok) {
            working = r.data.kind === 'in';
            paint(who.name, r.data.time);
            psay((working ? '出勤' : '退勤') + 'を記録しました（' + r.data.time + '）。', 'good');
          } else {
            psay(r.data.message || '打刻できませんでした。', 'err');
          }
        } catch (e) {
          psay('通信できませんでした。電波のよい所で、もう一度お試しください。', 'err');
        } finally { btn.disabled = false; }
      });
    }
  }
})();
