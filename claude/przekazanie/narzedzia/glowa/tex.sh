cd /tmp/claude-1000/-home-bartevsz-echoes-of-astoria/b0166c66-c83b-46f9-90b3-bf1843d34197/scratchpad/glowa; mkdir -p $1; bash mem.sh || exit 1; timeout 300 nice -n 15 blender -b /tmp/claude-1000/-home-bartevsz-echoes-of-astoria/b0166c66-c83b-46f9-90b3-bf1843d34197/scratchpad/waz2/preview.blend --python-exit-code 1 --python tex.py -- $PWD/$1 > $1.log 2>&1; grep -E 'rror:|Trace|line [0-9]' $1.log; python3 -I -c "
from PIL import Image
r=Image.open('/home/bartevsz/echoes-archiwum-2026-12-25/wezoludz_glowa/referencja_glowy.png').convert('RGB').resize((1043,960))
s=Image.new('RGB',(3129,1920),(255,255,255))
s.paste(r,(0,0))
for i,n in enumerate(['skos','przod','profil','gora']):
    s.paste(Image.open('$1/%s.png'%n).convert('RGB'),(((i+1)%3)*1043,((i+1)//3)*960))
s.resize((1565,960)).save('$1.png')
"
