#!/bin/sh
# Builds the liquid engine and the font cuts the film uses.
set -e
cd "$(dirname "$0")"
pip install numpy scipy opencv-python skia-python uharfbuzz fonttools
if [ "$(uname)" = Darwin ]; then cc -O3 -ffast-math -shared -fPIC liquid.c -o liquid.so; else cc -O3 -march=native -ffast-math -shared -fPIC liquid.c -o liquid.so -lm; fi
python3 - <<'P'
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont as cut
for src, name, axes in [('serif','display',dict(opsz=60,wght=380)),('serif','text',dict(opsz=16,wght=480)),('serif','textb',dict(opsz=16,wght=640)),
                        ('serifi','italic',dict(opsz=60,wght=380)),('sans','sans',dict(wght=400)),('sans','sansm',dict(wght=520)),('sans','sansb',dict(wght=640))]:
    f = cut(TTFont(f'../fonts/{src}.ttf'), axes); f.save(f'{name}.ttf')
P
