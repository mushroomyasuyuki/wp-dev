"""採用案A（時計）：アイコン512と、フィーチャーグラフィック1024x500を作る。"""
from PIL import Image, ImageDraw, ImageFont
import glob
FP=glob.glob("/usr/share/fonts/**/ipag*.ttf",recursive=True)[0]
BLUE=(37,99,235); DARK=(29,78,190); W=(255,255,255)
def clock(S, bg=None):
    im=Image.new("RGBA",(S,S),bg or (0,0,0,0)); d=ImageDraw.Draw(im); u=S/512
    d.ellipse([86*u,86*u,426*u,426*u],fill=W)
    d.ellipse([126*u,126*u,386*u,386*u],outline=BLUE,width=int(28*u))
    d.line([256*u,256*u,256*u,176*u],fill=BLUE,width=int(28*u))
    d.line([256*u,256*u,316*u,286*u],fill=BLUE,width=int(28*u))
    d.ellipse([242*u,242*u,270*u,270*u],fill=BLUE)
    return im
ic=Image.new("RGB",(512,512),BLUE); c=clock(512); ic.paste(c,(0,0),c); ic.save("icon-512.png")
Wd,H=1024,500
fg=Image.new("RGB",(Wd,H),BLUE); d=ImageDraw.Draw(fg)
for i in range(H):
    t=i/H; d.line([(0,i),(Wd,i)],fill=tuple(int(BLUE[k]*(1-t)+DARK[k]*t) for k in range(3)))
c=clock(340); fg.paste(c,(70,80),c)
f1=ImageFont.truetype(FP,84); f2=ImageFont.truetype(FP,38)
d.text((440,150),"シフトまるっと",font=f1,fill=W)
d.text((444,270),"小さなお店のシフト作成を",font=f2,fill=W)
d.text((444,322),"スマホ1台で。",font=f2,fill=W)
fg.save("feature-1024x500.png")
