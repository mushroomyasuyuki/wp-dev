"""Play 掲載用の画像を作る（アイコン 512x512、フィーチャー グラフィック 1024x500）。"""
from PIL import Image, ImageDraw, ImageFont
import sys
GREEN=(31,122,92); DARK=(20,84,62); LIGHT=(232,245,239); WHITE=(255,255,255); AMBER=(245,166,35)
FONT=[p for p in ["/usr/share/fonts/opentype/ipafont-gothic/ipag.ttf","/usr/share/fonts/truetype/fonts-japanese-gothic.ttf"] ]
import glob
cand=glob.glob("/usr/share/fonts/**/ipag*.ttf",recursive=True)+glob.glob("/usr/share/fonts/**/IPAGothic*",recursive=True)
FP=cand[0]
def icon(size=512, bg=True):
    S=size; im=Image.new("RGBA",(S,S),(0,0,0,0)); d=ImageDraw.Draw(im)
    if bg: d.rectangle([0,0,S,S],fill=GREEN)
    u=S/512
    # カレンダー本体
    x0,y0,x1,y1=96*u,120*u,416*u,416*u
    d.rounded_rectangle([x0,y0,x1,y1],radius=36*u,fill=WHITE)
    d.rounded_rectangle([x0,y0,x1,y0+80*u],radius=36*u,fill=DARK)
    d.rectangle([x0,y0+50*u,x1,y0+80*u],fill=DARK)
    for cx in (176,336):
        d.rounded_rectangle([(cx-14)*u,84*u,(cx+14)*u,148*u],radius=14*u,fill=AMBER)
    # マス目（○を3つ＋塗り）
    cols=[176,256,336]; rows=[262,342]
    for r in rows:
        for c in cols:
            d.rounded_rectangle([(c-26)*u,(r-26)*u,(c+26)*u,(r+26)*u],radius=12*u,fill=LIGHT)
    # 勤務マーク
    for (r,c) in [(0,0),(0,2),(1,1)]:
        cx,cy=cols[c]*u,rows[r]*u
        d.ellipse([cx-17*u,cy-17*u,cx+17*u,cy+17*u],fill=GREEN)
    return im
def feature():
    W,H=1024,500
    im=Image.new("RGB",(W,H),GREEN); d=ImageDraw.Draw(im)
    for i in range(H):
        t=i/H; col=tuple(int(GREEN[k]*(1-t)+DARK[k]*t) for k in range(3)); d.line([(0,i),(W,i)],fill=col)
    ic=icon(300,bg=False)
    # 白い丸の上にアイコン
    d.rounded_rectangle([90,100,390,400],radius=60,fill=GREEN)
    im.paste(ic,(90,100),ic)
    f1=ImageFont.truetype(FP,84); f2=ImageFont.truetype(FP,38)
    d.text((440,150),"シフトまるっと",font=f1,fill=WHITE)
    d.text((444,270),"小さなお店のシフト作成を",font=f2,fill=WHITE)
    d.text((444,322),"スマホ1台で。",font=f2,fill=WHITE)
    return im
if __name__=="__main__":
    ic=icon(512); bg=Image.new("RGB",(512,512),GREEN); bg.paste(ic,(0,0),ic); bg.save("icon-512.png")
    feature().save("feature-1024x500.png")
    print("ok")
