"""Regenerate the original Atlas compass icon. Build-time artwork tool; requires Pillow."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter
import math, json
base=Path(__file__).resolve().parents[1]/'Atlas/Assets.xcassets'
out=base/'AppIcon.appiconset'
S=1024
tile=Image.new('RGBA',(S,S))
shadow=Image.new('RGBA',(S,S))
d=ImageDraw.Draw(shadow)
d.rounded_rectangle((77,91,947,961),radius=205,fill=(7,17,28,68))
tile=Image.alpha_composite(tile,shadow.filter(ImageFilter.GaussianBlur(20)))
mask=Image.new('L',(S,S)); ImageDraw.Draw(mask).rounded_rectangle((71,59,953,941),radius=202,fill=255)
ocean=Image.new('RGBA',(S,S)); pix=ocean.load()
for y in range(S):
 for x in range(S):
  t=(x*.30+y*.70)/S
  pix[x,y]=(int(41-22*t),int(76-37*t),int(90-36*t),255)
tile.paste(ocean,(0,0),mask); d=ImageDraw.Draw(tile)
cx,cy,r=510,495,318
for ratio,w,col in [(1.07,3,'#8fadaf'),(1,6,'#c6d1c8'),(.96,2,'#71959e')]:
 rr=r*ratio; d.ellipse((cx-rr,cy-rr,cx+rr,cy+rr),outline=col,width=w)
tilt=math.radians(-19)
def point(lon,lat):
 a,b=map(math.radians,(lon,lat));x=r*math.cos(b)*math.sin(a); y=-r*math.sin(b)
 return cx+x*math.cos(tilt)-y*math.sin(tilt),cy+x*math.sin(tilt)+y*math.cos(tilt)
for lon in range(-60,90,30):d.line([point(lon,lat) for lat in range(-90,91)],fill='#6d9199',width=3)
for lat in range(-60,90,30):d.line([point(lon,lat) for lon in range(-90,91)],fill='#6d9199',width=3)
for i in range(72):
 a=i*math.pi/36;rad=r*1.07
 w=17 if i%6==0 else 6
 d.line((cx+math.cos(a)*rad,cy+math.sin(a)*rad,cx+math.cos(a)*(rad-w),cy+math.sin(a)*(rad-w)),fill='#d2c89f',width=4 if i%6==0 else 2)
north=(674,228);east=(560,533);south=(347,761);west=(466,461)
d.polygon([north,west,south,east],fill='#0e2b39',outline='#152c38',width=10)
d.polygon([north,west,(509,495)],fill='#f9e5a9');d.polygon([north,(509,495),east],fill='#c19756')
d.polygon([south,east,(509,495)],fill='#e6e7d6');d.polygon([south,(509,495),west],fill='#9bb2ae')
d.ellipse((490,476,528,514),fill='#243e49',outline='#ffe7b2',width=6)
entries=[]
for n in [16,32,128,256,512]:
 for k in [1,2]:
  name=f'compass-{n}@{k}x.png'
  tile.resize((n*k,n*k),Image.Resampling.LANCZOS).save(out/name,optimize=True)
  entries.append(dict(size=f'{n}x{n}',idiom='mac',scale=f'{k}x',filename=name))
(out/'Contents.json').write_text(json.dumps(dict(images=entries,info=dict(version=1,author='Atlas')),indent=2))
(base/'Contents.json').write_text('{"info":{"version":1,"author":"Atlas"}}')
