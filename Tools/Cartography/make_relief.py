"""Reproject Natural Earth SR_50M.tif into Atlas's Patterson cylindrical map.

Usage: python3 make_relief.py SR_50M.zip K200.zip H3000.zip AtlasRelief.png (Pillow + NumPy)
Download https://naturalearth.s3.amazonaws.com/50m_raster/SR_50M.zip
"""
import argparse
import hashlib
import io
import struct
import zipfile

import numpy as np
from PIL import Image, ImageDraw, ImageChops, ImageFilter

parser = argparse.ArgumentParser()
parser.add_argument("archive")
parser.add_argument("shelf")
parser.add_argument("abyss")
parser.add_argument("output")
args = parser.parse_args()
with open(args.archive, "rb") as source:
    digest = hashlib.file_digest(source, "sha256").hexdigest()
if digest != "ff810f5f2747463fd8ffa612b23e5f5e5d593a345218976872b6749610976ab7":
    raise ValueError("Unexpected source archive. Review the data version before regenerating.")
with zipfile.ZipFile(args.archive) as archive:
    source = Image.open(io.BytesIO(archive.read("SR_50M.tif"))).convert("L")
width = 3200
lat = np.linspace(90, -90, 20001)
phi = np.deg2rad(lat)
y = np.rad2deg(phi * (1.0148 + 0.23185 * phi**4 - 0.14499 * phi**6 + 0.02406 * phi**8))
height = round(width * (y[0] - y[-1]) / 360)
positions = y[0] - (np.arange(height) + 0.5) * (y[0] - y[-1]) / height
rows = np.interp(positions, y[::-1], lat[::-1])
downsample = np.asarray(source.resize((width, height), Image.Resampling.LANCZOS))
indices = np.clip((90 - rows) * height / 180 - 0.5, 0, height - 1)
low = indices.astype(int)
fraction = (indices - low)[:, None]
tone = downsample[low] * (1 - fraction) + downsample[np.minimum(low + 1, height - 1)] * fraction
# Ocean in the source raster is exactly 206. Encode relief as transparent ink and chalk.
values = np.uint8(np.clip((tone - 206) * 1.6 + 128, 0, 255))
# Two SRTM-derived isobaths add quiet navigational context in open water.
ink = Image.new("L", (width, height))
for filename, expected, strength in [
    (args.shelf, "68fe55b9ac57bd8255696d83259f5856594a60c582dd395de9c1772179337887", 26),
    (args.abyss, "5f0d480ffbd7a1dc39c48a9c29164b1a92094225d1d0399ab67ea61581add98a", 19)
]:
    with open(filename, "rb") as f:
        if hashlib.file_digest(f, "sha256").hexdigest() != expected:
            raise ValueError("Unexpected isobath source: " + filename)
    with zipfile.ZipFile(filename) as archive:
        shp = archive.read(next(name for name in archive.namelist() if name.endswith(".shp")))
    depth = Image.new("L", (width, height))
    paint = ImageDraw.Draw(depth)
    offset = 100
    while offset < len(shp):
        size = struct.unpack_from(">i", shp, offset + 4)[0] * 2
        record = memoryview(shp)[offset + 8:offset + 8 + size]
        offset += size + 8
        kind, = struct.unpack_from("<i", record)
        if kind != 5:
            continue
        parts, count = struct.unpack_from("<ii", record, 36)
        starts = list(struct.unpack_from("<" + str(parts) + "i", record, 44)) + [count]
        points = np.frombuffer(record, "<f8", count=count*2, offset=44 + 4*parts).reshape((-1, 2))
        xx = (points[:,0] + 180) * width / 360
        yy = (y[0] - np.interp(points[:,1], lat[::-1], y[::-1])) * height / (y[0] - y[-1])
        pixels = np.column_stack((xx, yy))
        for begin, end in zip(starts, starts[1:]):
            ring = points[begin:end]
            area = np.sum(ring[:-1,0]*ring[1:,1]-ring[1:,0]*ring[:-1,1])
            paint.polygon(list(map(tuple, pixels[begin:end])), fill=255 if area < 0 else 0)
    # Dissolve source tiling before outlining. Adjacent bathymetric polygons share cuts.
    joined = depth.filter(ImageFilter.MaxFilter(3)).filter(ImageFilter.MinFilter(3))
    edge = ImageChops.subtract(joined.filter(ImageFilter.MaxFilter(3)), joined)
    edge = edge.point(lambda value: strength if value else 0)
    # Exclude the artificial north/south frame and date-line crop.
    ImageDraw.Draw(edge).rectangle((0, 0, width-1, height-1), outline=0, width=2)
    ink = ImageChops.lighter(ink, edge)
values = np.where(np.asarray(ink) > 0, np.minimum(255, 128 + np.asarray(ink, dtype=np.int16)), values).astype(np.uint8)
image = Image.fromarray(values).convert("P")
image.putpalette([c for i in range(256) for c in ([0, 0, 0] if i < 128 else [255, 255, 255])])
image.info["transparency"] = bytes(abs(i - 128) for i in range(256))
image.save(args.output, optimize=True)
