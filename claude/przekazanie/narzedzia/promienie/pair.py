import sys
from PIL import Image,ImageDraw
rows=[]
for n in sys.argv[2:]:
    a=Image.open(f'out/{n}_przed.png').convert('RGB'); b=Image.open(f'out/{n}_po.png').convert('RGB')
    r=Image.new('RGB',(1920,540)); r.paste(a.resize((960,540)),(0,0)); r.paste(b.resize((960,540)),(960,0))
    d=ImageDraw.Draw(r); d.rectangle([0,0,70,18],fill=(0,0,0)); d.text((5,3),'bez',fill=(255,255,255)); d.rectangle([960,0,1030,18],fill=(0,0,0)); d.text((965,3),'z efektem',fill=(255,255,255))
    rows.append(r)
s=Image.new('RGB',(1920,544*len(rows)-4),(0,0,0))
for i,r in enumerate(rows): s.paste(r,(0,544*i))
s.save(sys.argv[1])
