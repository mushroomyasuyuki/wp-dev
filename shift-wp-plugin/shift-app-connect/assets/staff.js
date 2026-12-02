// スタッフのページの動き（希望のタップ切り替えと、提出）。外部のライブラリは使わない。
(() => {
  'use strict';
  const MARKS = ['–', '○', '△', '×'];
  const LABELS = ['未入力', '出られる', '迷う', '出られない'];

  function setValue(btn, v) {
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
})();
