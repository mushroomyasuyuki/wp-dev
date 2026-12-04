#!/usr/bin/env python3
"""プライバシーポリシーの HTML を作る。
  python3 build.py shift            # apps/shift.md + common.md → dist/privacy-shift.html
  python3 build.py shift --draft    # 【　】が残っていても作る（確認用。公開しない）
  python3 build.py shift --fragment # 本文だけ（WordPress の「カスタム HTML」ブロックなどに貼る用）
【　】（未記入の印）が残っていると、公開用の HTML は、作らない。
"""
import html, json, re, sys
from pathlib import Path

here = Path(__file__).parent
args = [a for a in sys.argv[1:] if not a.startswith('--')]
draft = '--draft' in sys.argv
fragment = '--fragment' in sys.argv
if len(args) != 1 or args[0].startswith('_'):
    sys.exit(__doc__)
app = args[0]
src = here / 'apps' / f'{app}.md'
if not src.exists():
    sys.exit(f'{src} がありません')

def strip_comments(t): return re.sub(r'<!--.*?-->', '', t, flags=re.S)

app_md = strip_comments(src.read_text(encoding='utf-8')).strip()
common_md = strip_comments((here / 'common.md').read_text(encoding='utf-8')).strip()
op = json.loads((here / 'operator.json').read_text(encoding='utf-8'))
def fill(t):
    return (t.replace('{{運営者名}}', op['name']).replace('{{代表者}}', op['representative'])
             .replace('{{所在地}}', op['address']).replace('{{メール}}', op['email']))
app_md, common_md = fill(app_md), fill(common_md)
title_m = re.match(r'# (.+)', app_md)
title = title_m.group(1) if title_m else app
body_md = app_md[title_m.end():].strip() if title_m else app_md

# 見出しに、通し番号を付ける（アプリごとの項 → 共通の項の順）
n = 0
def number(md):
    global n
    out = []
    for line in md.split('\n'):
        m = re.match(r'## (.+)', line)
        if m:
            n += 1
            line = f'## {n}. {re.sub(r"^\d+\.\s*", "", m.group(1))}'
        out.append(line)
    return '\n'.join(out)
full = number(body_md) + '\n\n' + number(common_md)

placeholders = re.findall(r'【[^】]*】', full)
if placeholders and not draft:
    sys.exit('未記入の印（【　】）が、残っています。公開用は、作りません：\n  ' + '\n  '.join(sorted(set(placeholders))))

def inline(t):
    t = html.escape(t)
    return re.sub(r'\*\*(.+?)\*\*', r'<strong>\1</strong>', t)

def to_html(md):
    out, lines, i = [], md.split('\n'), 0
    while i < len(lines):
        l = lines[i]
        if not l.strip(): i += 1; continue
        if l.startswith('## '): out.append(f'<h2>{inline(l[3:])}</h2>'); i += 1; continue
        if l.startswith('|'):
            rows = []
            while i < len(lines) and lines[i].startswith('|'):
                cells = [c.strip() for c in lines[i].strip().strip('|').split('|')]
                if not all(re.fullmatch(r'-+', c) for c in cells): rows.append(cells)
                i += 1
            t = '<div class="tw"><table><thead><tr>' + ''.join(f'<th>{inline(c)}</th>' for c in rows[0]) + '</tr></thead><tbody>'
            for r in rows[1:]: t += '<tr>' + ''.join(f'<td>{inline(c)}</td>' for c in r) + '</tr>'
            out.append(t + '</tbody></table></div>'); continue
        if l.startswith('- '):
            items = []
            while i < len(lines) and lines[i].startswith('- '): items.append(f'<li>{inline(lines[i][2:])}</li>'); i += 1
            out.append('<ul>' + ''.join(items) + '</ul>'); continue
        para = []
        while i < len(lines) and lines[i].strip() and not lines[i].startswith(('## ', '|', '- ')):
            para.append(inline(lines[i])); i += 1
        out.append('<p>' + '<br>'.join(para) + '</p>')
    return '\n'.join(out)

page = f'''<!doctype html>
<html lang="ja"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>{html.escape(title)}</title>
<style>
:root{{--ink:#1b2430;--muted:#5b6675;--bg:#f4f6f8;--card:#fff;--line:#d9dee5;--accent:#0e5e6f}}
@media (prefers-color-scheme:dark){{:root{{--ink:#e8edf2;--muted:#a3adba;--bg:#12171d;--card:#1b222b;--line:#34404d;--accent:#5fc0d3}}}}
body{{margin:0;background:var(--bg);color:var(--ink);font:16px/1.8 "Noto Sans JP","Hiragino Sans","Yu Gothic",system-ui,sans-serif}}
main{{max-width:760px;margin:0 auto;padding:16px 16px 48px}}
h1{{font-size:22px;margin:16px 0}}h2{{font-size:18px;margin:28px 0 8px;border-bottom:2px solid var(--accent);padding-bottom:4px}}
.tw{{overflow-x:auto}}table{{border-collapse:collapse;width:100%;font-size:14px}}th,td{{border:1px solid var(--line);padding:6px 8px;text-align:left;vertical-align:top}}th{{background:var(--card)}}
ul{{padding-left:1.4em}}.draft{{background:#fff2d6;color:#6b4500;padding:8px 12px;border-radius:8px}}
</style></head><body><main>
<h1>{html.escape(title)}</h1>
{'<p class="draft">下書きです（未記入の箇所があります）。公開しないでください。</p>' if placeholders else ''}
{to_html(full)}
</main></body></html>
'''
if fragment:
    css = """<style>
.pp{line-height:1.8}.pp h2{font-size:1.2em;margin:1.8em 0 .5em;border-bottom:2px solid #0e5e6f;padding-bottom:.2em}
.pp .tw{overflow-x:auto}.pp table{border-collapse:collapse;width:100%;font-size:.9em}
.pp th,.pp td{border:1px solid #d9dee5;padding:6px 8px;text-align:left;vertical-align:top}.pp th{background:#f4f6f8;color:#1b2430}
.pp td{color:inherit}.pp ul{padding-left:1.4em}
</style>"""
    page = css + '\n<div class="pp">\n' + ('<p><strong>【下書きです。公開しないでください】</strong></p>\n' if placeholders else '') + to_html(full) + '\n</div>\n'
out = here / 'dist'
out.mkdir(exist_ok=True)
suffix = '-body' if fragment else ''
dest = out / (f'privacy-{app}{suffix}.html' if not placeholders else f'privacy-{app}{suffix}.DRAFT.html')
dest.write_text(page, encoding='utf-8')
print(f'作りました：{dest}（未記入の印：{len(set(placeholders))} 種類）')
