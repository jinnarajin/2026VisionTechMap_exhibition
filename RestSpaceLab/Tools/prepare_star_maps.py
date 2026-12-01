"""Convert NASA SVS Deep Star Maps 2020 4K celestial EXRs to display assets.

Download milkyway_2020_4k.exr and hiptyc_2020_4k.exr from
https://svs.gsfc.nasa.gov/4851/ into the directory supplied as argv[1].
Requires NumPy, Pillow and an OpenCV build with OpenEXR enabled.
"""
import json
import os
import sys
from pathlib import Path
os.environ['OPENCV_IO_ENABLE_OPENEXR'] = '1'
import cv2
import numpy as np
from PIL import Image

source = Path(sys.argv[1])
assets = Path(__file__).resolve().parents[1] / 'RestSpaceLab' / 'Assets.xcassets'
def srgb(linear):
    return np.where(linear <= 0.0031308, linear * 12.92, 1.055 * np.maximum(linear, 0) ** (1 / 2.4) - 0.055)
def save(name, pixels):
    folder = assets / (name + '.imageset')
    folder.mkdir(exist_ok=True)
    Image.fromarray(np.uint8(np.clip(pixels * 255 + 0.5, 0, 255))).save(folder / (name + '.png'), optimize=True)
    (folder / 'Contents.json').write_text(json.dumps({'images': [{'filename': name + '.png', 'idiom': 'universal'}], 'info': {'author': 'xcode', 'version': 1}}, indent=2) + '\n')
def load(name):
    image = cv2.imread(str(source / name), cv2.IMREAD_UNCHANGED)
    if image is None:
        raise RuntimeError('Could not read ' + name)
    return np.maximum(image[:, :, ::-1], 0)

# Input files are linear-light EXR. Convert to sRGB for standard color textures.
galaxy = load('milkyway_2020_4k.exr')
save('DeepStarGalaxy', np.clip(srgb(galaxy * 1.15), 0, 1))
stars = np.clip(srgb(load('hiptyc_2020_4k.exr')), 0, 1)
# Preserve the source stars as transparent foreground points over the galaxy.
strength = stars.max(axis=2)
alpha = np.clip((strength - 0.025) / 0.975, 0, 1)
color = np.clip(stars / np.maximum(strength[:, :, None], 0.00001), 0, 1)
save('DeepStarForeground', np.dstack((color, alpha)))
