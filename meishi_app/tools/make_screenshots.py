#!/usr/bin/env python3
"""ストア用スクリーンショット(1080x2520)を、架空のサンプル名刺で描く。実在の個人情報は使わない。"""
import os
from PIL import Image, ImageDraw, ImageFont, ImageFilter

W, H = 1080, 2520
F = "/usr/share/fonts/opentype/ipafont-gothic/ipag.ttf"
def font(s): return ImageFont.truetype(F, s)
BG=(250,250,255); INK=(28,27,31); SUB=(110,110,120); LINE=(121,116,126)
PRIMARY=(21,101,192); CHIP=(218,227,247); BAR=(231,232,238)

def base():
    return Image.new("RGB",(W,H),BG)

def text(d,xy,s,f,fill=INK,anchor="la"): d.text(xy,s,font=f,fill=fill,anchor=anchor)

def sample_card(w=620, h=380):
    """架空の名刺の絵（サンプル商事 山田太郎）"""
    im = Image.new("RGB",(w,h),(255,255,255)); d = ImageDraw.Draw(im)
    d.rectangle([0,0,w,16],fill=(240,138,36))
    text(d,(32,44),"株式会社サンプル商事",font(34),PRIMARY)
    text(d,(32,96),"営業部　部長",font(22),SUB)
    text(d,(32,150),"山田 太郎",font(52),INK)
    text(d,(32,214),"やまだ たろう",font(20),SUB)
    for i,t in enumerate(["〒100-0001 東京都千代田区千代田1-1-1","TEL 03-0000-0000　FAX 03-0000-0001","taro.yamada@example.com","https://www.example.com"]):
        text(d,(32,262+i*28),t,font(20),(70,70,80))
    return im

def card_photo(w=440,h=760):
    """机の上に置いた名刺風の写真（縦長）"""
    im = Image.new("RGB",(w,h),(120,128,136)); d = ImageDraw.Draw(im)
    for y in range(0,h,6): d.line([0,y,w,y],fill=(118+(y%12),126,134),width=2)
    c = sample_card().resize((250,152))
    im.paste(c,((w-250)//2,(h-152)//2))
    return im.filter(ImageFilter.GaussianBlur(0.6))

def thumb(img,x,y,w=170,h=110):
    c=sample_card().resize((w,h)); bg=Image.new("RGB",(w+16,h+16),(150,156,162)); bg.paste(c,(8,8)); img.paste(bg,(x,y))

def header(d, title):
    text(d,(60,150),title,font(84),INK)

def search_bar(d):
    d.rounded_rectangle([60,300,1020,400],radius=50,fill=BAR)
    text(d,(190,350),"氏名・会社名・メモで検索",font(46),SUB,"lm")
    d.ellipse([112,328,142,358],outline=INK,width=6); d.line([138,354,158,376],fill=INK,width=7)

def actions(d):
    for cx,label in [(210,"写真から読み込む"),(540,"重複を探す"),(870,"設定")]:
        if cx<300: d.rounded_rectangle([cx-30,470,cx+30,520],radius=6,outline=INK,width=6); d.polygon([(cx-20,512),(cx-4,490),(cx+6,502),(cx+14,494),(cx+24,512)],fill=INK)
        elif cx<700: d.rounded_rectangle([cx-20,465,cx+30,525],radius=6,outline=INK,width=6); d.rounded_rectangle([cx-34,480,cx+16,535],radius=6,outline=INK,width=6,fill=BG)
        else: d.ellipse([cx-30,465,cx+30,525],outline=INK,width=8); d.ellipse([cx-10,485,cx+10,505],outline=INK,width=6)
        text(d,(cx,590),label,font(38),INK,"mm")

def chips(d, y, labels, sel=0, x0=60):
    x=x0
    for i,l in enumerate(labels):
        f=font(42); w=int(d.textlength(l,font=f))+80+(50 if i==sel else 0)
        if i==sel: d.rounded_rectangle([x,y,x+w,y+100],radius=18,fill=CHIP)
        else: d.rounded_rectangle([x,y,x+w,y+100],radius=18,outline=LINE,width=3)
        tx=x+40+(50 if i==sel else 0)
        if i==sel:
            d.line([x+30,y+52,x+46,y+68],fill=INK,width=6); d.line([x+46,y+68,x+72,y+36],fill=INK,width=6)
        text(d,(tx,y+50),l,f,INK,"lm"); x+=w+22
    return x

def fab(d):
    d.rounded_rectangle([760,2200,1020,2320],radius=36,fill=CHIP)
    text(d,(940,2260),"撮影",font(52),(30,50,90),"mm")
    d.ellipse([800,2236,850,2284],fill=(30,50,90)); d.ellipse([817,2250,833,2266],fill=CHIP)

PEOPLE=[("山田太郎","サンプル商事 部長","11/30"),("佐藤花子","テスト工業 課長","11/29"),
        ("鈴木一郎","デモ商会","11/28"),("高田美咲","サンプル物産 主任","11/27"),("中村健","テスト工業","11/26")]

def list_screen(items=PEOPLE, sel_row=0, hl=None, empty=False, fab_on=True):
    img=base(); d=ImageDraw.Draw(img)
    header(d,"名刺まるっと"); search_bar(d); actions(d)
    chips(d,680,["すべて","今日","過去1週間","過去1か月","日付を指定"],0)
    text(d,(60,850),"50音",font(44),INK,"lm")
    x=chips(d,800,["氏名","会社名","50音順に並べる"],0,x0=190)
    chips(d,930,["すべて","あ","か","さ","た","な","は","ま"],0)
    y=1110
    for n,c,dt in items:
        thumb(img,60,y); text(d,(250,y+10),n,font(58),INK); text(d,(250,y+80),c,font(42),SUB)
        text(d,(1020,y+50),dt,font(38),SUB,"rm"); y+=190
    if fab_on: fab(d)
    return img

def edit_screen():
    img=base(); d=ImageDraw.Draw(img)
    d.line([60,220,100,220],fill=INK,width=7); d.line([60,220,82,198],fill=INK,width=7); d.line([60,220,82,242],fill=INK,width=7)
    text(d,(190,215),"編集",font(70),INK,"lm"); text(d,(1020,215),"保存",font(48),PRIMARY,"rm")
    ph=card_photo(); img.paste(ph.resize((330,560)),((W-330)//2,330))
    fields=[("氏名","山田太郎"),("よみがな","やまだたろう"),("会社名","株式会社サンプル商事"),("会社名のよみがな","さんぷるしょうじ"),
            ("部署","営業部"),("役職","部長"),("電話","03-0000-0000"),("携帯","090-0000-0000")]
    y=950
    for lab,val in fields:
        d.rounded_rectangle([60,y,1020,y+135],radius=14,outline=LINE,width=3)
        d.rectangle([84,y-16,84+int(d.textlength(lab,font=font(32)))+24,y+12],fill=BG)
        text(d,(96,y),lab,font(32),SUB,"lm"); text(d,(96,y+78),val,font(50),INK,"lm"); y+=178
    return img

def detail_screen():
    img=base(); d=ImageDraw.Draw(img)
    d.line([60,200,100,200],fill=INK,width=7); d.line([60,200,82,178],fill=INK,width=7); d.line([60,200,82,222],fill=INK,width=7)
    text(d,(190,195),"山田太郎",font(70),INK,"lm"); text(d,(880,195),"編集　削除",font(42),PRIMARY,"rm")
    c=sample_card(); c=c.resize((900,int(900*c.height/c.width))); img.paste(c,(90,320))
    y=320+c.height+70
    for icon,v,l in [("▣","株式会社サンプル商事","会社名"),("◎","営業部","部署"),("◇","部長","役職"),("☎","03-0000-0000","電話"),
                     ("✉","taro.yamada@example.com","メール"),("⌂","〒100-0001 東京都千代田区1-1-1","住所")]:
        cx,cy=110,y+34
        if icon=="▣": d.rectangle([cx-22,cy-24,cx+22,cy+24],outline=INK,width=6); d.rectangle([cx-10,cy-10,cx-2,cy+24],fill=INK)
        elif icon=="◎": d.ellipse([cx-12,cy-26,cx+12,cy-2],outline=INK,width=6); d.pieslice([cx-26,cy,cx+26,cy+52],180,360,outline=INK,width=6)
        elif icon=="◇": d.rectangle([cx-24,cy-14,cx+24,cy+22],outline=INK,width=6); d.rectangle([cx-10,cy-26,cx+10,cy-14],outline=INK,width=6)
        elif icon=="☎": d.polygon([(cx-22,cy-20),(cx-8,cy-26),(cx,cy-6),(cx-10,cy+2),(cx+8,cy+20),(cx+16,cy+10),(cx+26,cy+22),(cx+10,cy+30)],outline=INK,width=5)
        elif icon=="✉": d.rectangle([cx-26,cy-18,cx+26,cy+18],outline=INK,width=6); d.line([cx-26,cy-18,cx,cy+4,cx+26,cy-18],fill=INK,width=6)
        else: d.polygon([(cx,cy-28),(cx-24,cy+22),(cx+24,cy+22)],outline=INK,width=6); d.ellipse([cx-6,cy-2,cx+6,cy+10],fill=INK)
        text(d,(190,y),v,font(50 if len(v)<24 else 40),INK); text(d,(190,y+66),l,font(36),SUB); y+=170
    d.rounded_rectangle([60,2230,1020,2340],radius=55,fill=PRIMARY)
    text(d,(540,2285),"連絡先に登録",font(52),(255,255,255),"mm")
    return img

def search_screen():
    items=[("安藤優","あんどう商事 課長","11/25"),("岡田誠","おかだ工業 部長","11/24"),("加藤愛","カトウ商会","11/23")]
    img=list_screen(items, fab_on=False)
    d=ImageDraw.Draw(img)
    # 「あ」行を選択した状態に描き直す
    d.rectangle([0,920,W,1040],fill=BG); chips(d,930,["すべて","あ","か","さ","た","な","は","ま"],1)
    return img

def camera_screen():
    img=Image.new("RGB",(W,H),(40,44,48)); d=ImageDraw.Draw(img)
    rx0,ry0,rx1,ry1=70,720,1010,1330
    over=Image.new("RGBA",(W,H),(0,0,0,150)); od=ImageDraw.Draw(over); od.rounded_rectangle([rx0,ry0,rx1,ry1],radius=24,fill=(0,0,0,0))
    # 机風の背景に架空の名刺
    for y in range(0,H,8): d.line([0,y,W,y],fill=(60+(y%16),66,72),width=3)
    c=sample_card().resize((880,540)); img.paste(c,(100,755))
    img=Image.alpha_composite(img.convert("RGBA"),over).convert("RGB"); d=ImageDraw.Draw(img)
    d.rounded_rectangle([rx0,ry0,rx1,ry1],radius=24,outline=(255,255,255),width=4)
    text(d,(540,640),"名刺を枠に合わせて撮影",font(50),(255,255,255),"mm")
    for i,l in enumerate(["閉じる","縦向き名刺","ライト切"]):
        x=[110,720,920][i]; W_=(255,255,255)
        if i==0: d.line([x-22,148,x+22,192],fill=W_,width=8); d.line([x-22,192,x+22,148],fill=W_,width=8)
        elif i==1: d.rounded_rectangle([x-18,140,x+18,200],radius=4,outline=W_,width=7)
        else: d.polygon([(x+6,138),(x-16,174),(x,174),(x-6,204),(x+18,164),(x+2,164)],fill=W_)
        text(d,(x,250),l,font(34),W_,"mm")
    d.ellipse([440,2130,640,2330],outline=(255,255,255),width=10); d.ellipse([462,2152,618,2308],fill=(255,255,255))
    text(d,(540,2380),"撮影",font(44),(255,255,255),"mm")
    return img

out="assets/store/screens"; os.makedirs(out,exist_ok=True)
for name,fn in [("1_list",list_screen),("2_edit",edit_screen),("3_detail",detail_screen),("4_search50",search_screen),("5_camera",camera_screen)]:
    fn().save(f"{out}/{name}.png",optimize=True); print(name)
