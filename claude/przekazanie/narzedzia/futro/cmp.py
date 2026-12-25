import sys
from PIL import Image
# cmp.py out.png x0 y0 x1 y1 skala plik...
out=sys.argv[1]; box=tuple(map(int,sys.argv[2:6])); s=float(sys.argv[6]); fs=sys.argv[7:]
ims=[Image.open(f).convert('RGB').crop(box) for f in fs]
ims=[i.resize((int(i.width*s),int(i.height*s)),Image.LANCZOS) for i in ims]
w,h=ims[0].size; r=(len(ims)+1)//2
o=Image.new('RGB',(w*2+6,(h+6)*r),(255,0,0))
for k,m in enumerate(ims): o.paste(m,((k%2)*(w+6),(k//2)*(h+6)))
o.save(out)
