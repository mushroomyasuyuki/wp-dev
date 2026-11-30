#!/usr/bin/env python3
"""Google Play掲載用: アイコン512x512 とフィーチャーグラフィック1024x500 を作る。"""
import os, sys
from PIL import Image, ImageDraw, ImageFont
sys.path.insert(0, os.path.dirname(__file__))
root = os.path.join(os.path.dirname(__file__), "..")
out = os.path.join(root, "assets/store"); os.makedirs(out, exist_ok=True)
FONT = "/usr/share/fonts/opentype/ipafont-gothic/ipag.ttf"
BLUE=(21,101,192); NAVY=(16,48,96); LIGHT=(232,241,252)

# アイコン: 既存の1024の元画像を512に縮小（透明部分は白で埋めてRGBにする）
src = Image.open(os.path.join(root, "assets/icon/icon_1024.png")).convert("RGBA")
bg = Image.new("RGBA", src.size, (255,255,255,255)); bg.alpha_composite(src)
bg.convert("RGB").resize((512,512), Image.LANCZOS).save(os.path.join(out,"icon_512.png"), optimize=True)

# フィーチャーグラフィック
W,H = 1024,500
img = Image.new("RGB",(W,H),LIGHT); d = ImageDraw.Draw(img)
d.rectangle([0,0,W,H],fill=LIGHT)
d.ellipse([-120,300,260,680],fill=(210,226,246))
d.ellipse([780,-160,1160,220],fill=(210,226,246))
icon = bg.convert("RGB").resize((300,300), Image.LANCZOS)
mask = Image.new("L",(300,300),0); ImageDraw.Draw(mask).ellipse([0,0,299,299],fill=255)
img.paste(icon,(90,100),mask)
f1=ImageFont.truetype(FONT,84); f2=ImageFont.truetype(FONT,36); f3=ImageFont.truetype(FONT,28)
d.text((430,130),"名刺まるっと",font=f1,fill=NAVY)
d.rectangle([432,238,612,246],fill=(240,138,36))
d.text((432,268),"撮るだけで、名刺をまるっと整理",font=f2,fill=BLUE)
d.text((432,332),"読み取りはスマホの中だけで完結",font=f3,fill=(80,95,115))
img.save(os.path.join(out,"feature_1024x500.png"), optimize=True)
print("ok")
