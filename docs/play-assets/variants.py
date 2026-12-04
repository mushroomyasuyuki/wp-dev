from PIL import Image, ImageDraw, ImageFont
import glob
FP=glob.glob("/usr/share/fonts/**/ipag*.ttf",recursive=True)[0]
S=512
def base(bg):
    im=Image.new("RGB",(S,S),bg); return im,ImageDraw.Draw(im)
def A():  # 時計+丸 : 「まるっと」= 丸
    im,d=base((37,99,235))
    d.ellipse([86,86,426,426],fill=(255,255,255))
    d.ellipse([126,126,386,386],outline=(37,99,235),width=28)
    d.line([256,256,256,176],fill=(37,99,235),width=28)
    d.line([256,256,316,286],fill=(37,99,235),width=28)
    d.ellipse([242,242,270,270],fill=(37,99,235))
    return im
def B():  # 文字アイコン「シ」＋丸
    im,d=base((234,88,12))
    f=ImageFont.truetype(FP,330)
    d.text((256,256),"シ",font=f,fill=(255,255,255),anchor="mm")
    d.ellipse([336,66,446,176],fill=(255,255,255))
    d.ellipse([360,90,422,152],fill=(234,88,12))
    return im
def C():  # 週のバー（シフト表）
    im,d=base((124,58,237))
    cols=[(255,255,255),(255,255,255),(255,255,255)]
    ys=[130,226,322]; 
    import random
    spans=[[(80,230),(270,432)],[(80,170),(210,432)],[(150,340),(380,432)]]
    for y,ss in zip(ys,spans):
        for a,b in ss:
            d.rounded_rectangle([a,y,b,y+60],radius=30,fill=(255,255,255) if (a,b)!=(270,432) else (253,224,71))
    return im
def D():  # チェックマークの丸
    im,d=base((13,148,136))
    d.ellipse([76,76,436,436],fill=(255,255,255))
    d.line([160,266,230,336],fill=(13,148,136),width=44,joint="curve")
    d.line([230,336,356,190],fill=(13,148,136),width=44,joint="curve")
    d.ellipse([138,244,182,288],fill=(13,148,136)); d.ellipse([208,314,252,358],fill=(13,148,136)); d.ellipse([334,168,378,212],fill=(13,148,136))
    return im
vs=[A(),B(),C(),D()]
names=["A","B","C","D"]
for n,v in zip(names,vs): v.save(f"icon-{n}.png")
sheet=Image.new("RGB",(4*300+50,340),(240,240,240)); d=ImageDraw.Draw(sheet)
f=ImageFont.truetype(FP,28)
for i,(n,v) in enumerate(zip(names,vs)):
    sheet.paste(v.resize((260,260)),(10+i*300,10)); d.text((140+i*300,300),n,font=f,fill=(0,0,0),anchor="mm")
sheet.save("icons-compare.png")
