"""Make feathered artistic depth layers from ESA/Webb NIRCam image weic2207b.
Download https://cdn.esawebb.org/archives/images/publicationjpg/weic2207b.jpg
and pass its path as the first argument. Requires Pillow and NumPy.
"""
from pathlib import Path
import json, sys
import numpy as np
from PIL import Image, ImageFilter

assets = Path(__file__).resolve().parents[1] / 'RestSpaceLab' / 'Assets.xcassets'
im = Image.open(sys.argv[1]).convert('RGB')
im.thumbnail((2048, 2048), Image.Resampling.LANCZOS)
w, h = im.size
x = np.arange(w)[None, :] / (w - 1)
y = np.arange(h)[:, None] / (h - 1)
def smooth(a, b, v):
    t = np.clip((v - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)
edge = smooth(0, .08, x) * smooth(0, .08, 1-x) * smooth(0, .08, y) * smooth(0, .08, 1-y)
radius = np.sqrt(((x-.5)/.41)**2 + ((y-.48)/.43)**2)
outer = (1-smooth(.72, 1.12, radius)) * smooth(.37, .70, radius)
inner = 1-smooth(.31, .68, radius)
# Blurring the moved layers suppresses duplicated stars and retains diffuse gas.
cloud = im.filter(ImageFilter.GaussianBlur(14))
for name, rgb, alpha in [('SouthernRingBackdrop', im, edge), ('SouthernRingShell', cloud, edge*outer*.35), ('SouthernRingGlow', cloud, edge*inner*.20)]:
    folder = assets / (name + '.imageset')
    folder.mkdir(exist_ok=True)
    out = rgb.convert('RGBA')
    out.putalpha(Image.fromarray(np.uint8(np.clip(alpha*255, 0, 255))))
    out.save(folder / (name + '.png'), optimize=True)
    (folder/'Contents.json').write_text(json.dumps({'images':[{'filename':name+'.png','idiom':'universal'}], 'info':{'author':'xcode','version':1}}, indent=2)+'\n')
