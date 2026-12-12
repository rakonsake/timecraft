from PIL import Image, ImageDraw, ImageFilter
import numpy as np, math, os
S=2048
m=int(S*100/1024); r=int(S*185/1024); box=(m,m,S-m,S-m)
img=Image.new("RGBA",(S,S),(0,0,0,0))
sh=Image.new("RGBA",(S,S),(0,0,0,0))
ImageDraw.Draw(sh).rounded_rectangle((box[0],box[1]+int(S*.012),box[2],box[3]+int(S*.012)),r,fill=(0,0,0,110))
img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(S*.015)))
# diagonal gradient teal (top-left) -> indigo (bottom-right)
yy,xx=np.mgrid[0:S,0:S].astype(np.float32)
t=np.clip(((xx-m)+(yy-m))/(2*(S-2*m)),0,1)[...,None]
c1=np.array([20,184,166],np.float32); c2=np.array([79,70,229],np.float32)
rgb=(c1*(1-t)+c2*t).astype(np.uint8)
grad=Image.fromarray(np.dstack([rgb,np.full((S,S,1),255,np.uint8)]),"RGBA")
mask=Image.new("L",(S,S),0); ImageDraw.Draw(mask).rounded_rectangle(box,r,fill=255)
body=Image.new("RGBA",(S,S),(0,0,0,0)); body.paste(grad,(0,0),mask)
img.alpha_composite(body)
def layer(fn):
    L=Image.new("RGBA",(S,S),(0,0,0,0)); fn(ImageDraw.Draw(L)); img.alpha_composite(L)
cx=cy=S/2; R=S*0.29; w=int(S*0.05); amber=(251,191,36,255)
layer(lambda d: d.ellipse((cx-R,cy-R,cx+R,cy+R),outline=(255,255,255,60),width=w))
def arc(d):
    d.arc((cx-R,cy-R,cx+R,cy+R),start=-90,end=180,fill=amber,width=w)
    for ang in (-90,180):
        a=math.radians(ang); rad=R-w/2; x=cx+rad*math.cos(a); y=cy+rad*math.sin(a)
        d.ellipse((x-w/2,y-w/2,x+w/2,y+w/2),fill=amber)
layer(arc)
def hands(d):
    def hand(angle,length,width):
        a=math.radians(angle); x=cx+length*math.cos(a); y=cy+length*math.sin(a)
        d.line((cx,cy,x,y),fill=(255,255,255,255),width=width)
        d.ellipse((x-width/2,y-width/2,x+width/2,y+width/2),fill=(255,255,255,255))
    hand(-90,R*0.6,int(S*.042)); hand(-30,R*0.42,int(S*.042))
    k=S*.036; d.ellipse((cx-k,cy-k,cx+k,cy+k),fill=(255,255,255,255))
    k=S*.016; d.ellipse((cx-k,cy-k,cx+k,cy+k),fill=amber)
    sx,sy=cx+R*1.0,cy-R*1.0; k=S*.065
    pts=[(sx+(k if i%2==0 else k*.3)*math.cos(math.radians(i*45-90)),sy+(k if i%2==0 else k*.3)*math.sin(math.radians(i*45-90))) for i in range(8)]
    d.polygon(pts,fill=(255,255,255,240))
layer(hands)
out=img.resize((1024,1024),Image.LANCZOS); out.save("icon_1024.png")
os.makedirs("AppIcon.iconset",exist_ok=True)
for s in (16,32,128,256,512):
    for sc in (1,2):
        img.resize((s*sc,s*sc),Image.LANCZOS).save(f"AppIcon.iconset/icon_{s}x{s}{'@2x' if sc==2 else ''}.png")
out.save("AppIcon.icns")
