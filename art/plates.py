"""Sonata's landscape plates. Run from repo root with Python, Pillow and Inkscape."""
from pathlib import Path
from math import pi, sin, cos, sqrt
from random import Random
from subprocess import run
from PIL import Image, ImageDraw, ImageChops

out = Path('assets/plates')
out.mkdir(parents=True, exist_ok=True)
run(['inkscape','art/lyre.svg','-o',str(out/'lyre.png')],check=True)
for density, size in zip(['m','h','xh','xxh','xxxh'],[48,72,96,144,192]):
    Image.open(out/'lyre.png').resize((size,size),Image.Resampling.LANCZOS).save(
        f'android/app/src/main/res/mipmap-{density}dpi/ic_launcher.png')

def plate(name, colors, sun, seed):
    # Three inks over a tinted ground, cut with undulating contour lines.
    sky,light,mid,ink=colors
    rng=Random(seed)
    w,h=1800,1120
    im=Image.new('RGB',(w,h),sky)
    d=ImageDraw.Draw(im)
    x,y=sun
    for i in range(184):
        a=i*pi/92
        d.line((x,y,x+cos(a)*2100,y+sin(a)*2100),light,2)
    for i in range(240):
        cx,cy=rng.randrange(w),rng.randrange(600)
        d.line((cx,cy,cx+rng.randrange(10,180),cy),sky,6)
    d.ellipse((x-159,y-159,x+159,y+159),sky,outline=light,width=3)
    d.ellipse((x-146,y-146,x+146,y+146),light)
    for i in range(15):
        bx,by=rng.randrange(600,1430),rng.randrange(94,375)
        if (bx-x)**2+(by-y)**2>180**2:
            d.line((bx-14,by-2,bx,by+6,bx+16,by-7),ink,3)
    for j in range(3):
        col=[mid,mid,ink][j]
        base=410+j*128
        heights=[base+82*sin(i/173+j*2)+32*sin(i/61+j)+14*sin(i/22)+rng.randint(-7,7) for i in range(w)]
        for i,b in enumerate(heights):
            d.line((i,b,i,h),col)
        for a in range(0,500,9):
            d.line([(i,heights[i]+a) for i in range(0,w,7)],sky if j<2 else mid,2)
    d.rectangle((0,733,w,h),mid)
    for i in range(1300):
        px,py=rng.randrange(w),rng.randrange(734,h)
        col=light if abs(px-x)<rng.randrange(40,210) else rng.choice([ink,sky])
        d.line((px,py,px+rng.randrange(3,145),py),col,rng.randrange(1,5))
    # Aqueduct with five stone arches cut out over the water.
    bridge=Image.new('L',im.size)
    b=ImageDraw.Draw(bridge)
    b.rectangle((0,619,1132,850),255)
    for i in range(5):
        cx=i*220+110
        b.ellipse((cx-88,652,cx+88,828),0)
        b.rectangle((cx-88,740,cx+88,852),0)
    im.paste(ink,(0,0,w,h),bridge)
    for i in range(5):
        cx=i*220+110
        for r in [90,98]: d.arc((cx-r,740-r,cx+r,740+r),180,360,mid,width=3)
        for a in range(0,181,12):
            dx,dy=cos(a*pi/180),-sin(a*pi/180)
            d.line((cx+90*dx,740+90*dy,cx+99*dx,740+99*dy),mid,3)
    d.line((0,633,1130,633),sky,4)
    # Cypress silhouettes and scored foreground banks.
    for sign,start in [(1,0),(-1,w)]:
        for i in range(1100):
            v=start+sign*i
            t=510+0.55*i+46*sin(i/91)+rng.randint(-20,12)
            d.line((v,t,v,h),ink,3)
            if i%9==0: d.line((v,t+10,v+sign*22,t+45),mid,2)
    for cx,base,ht in [(63,657,625),(181,680,510),(274,706,329),(1466,720,280),(1620,671,454),(1724,645,587),(1554,690,369),(349,699,270)]:
        for i in range(ht):
            cy=base-ht+i
            radius=ht*.093*sqrt(sin(pi*i/ht))+rng.randrange(7)
            d.line((cx-radius,cy,cx+radius,cy),ink,5)
            if i%7==0:d.line((cx+radius*.33,cy+9,cx+radius*.91,cy-5),mid,2)
    grain=Image.frombytes('L',im.size,rng.randbytes(w*h)).point(lambda v:116+v//11)
    image=ImageChops.add(im,grain.convert('RGB'),offset=-127)
    image.resize((1200,747),Image.Resampling.LANCZOS).save(out/(name+'.jpg'),quality=92)

plate('nocturne',('#476573','#ffe7ae','#ab8561','#122c39'),(1160,308),61)
plate('pastoral',('#e1c698','#fff3cc','#789582','#213f3b'),(778,302),31)
plate('overture',('#ce7554','#ffe1ac','#884339','#351f30'),(982,360),73)
