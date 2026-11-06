#!/usr/bin/env python3
"""Converts an xwd dump (ZPixmap, 24/32 bpp TrueColor) to PNG, for the panel's
real-window screenshot (tool/it/panel.sh). ImageMagick isn't assumed."""
import struct
import sys

from PIL import Image

src, dst = sys.argv[1], sys.argv[2]
data = open(src, 'rb').read()
h = struct.unpack('>25I', data[:100])
header_size, fmt, depth, width, height = h[0], h[2], h[3], h[4], h[5]
byte_order, bpp, bpl, ncolors = h[7], h[11], h[12], h[19]
if fmt != 2 or bpp not in (24, 32):
    sys.exit(f'unsupported xwd: format {fmt}, {bpp} bpp')
pixels = data[header_size + ncolors * 12:]
mode = 'BGRX' if bpp == 32 else 'BGR'
if byte_order == 1:  # MSBFirst
    mode = 'XRGB' if bpp == 32 else 'RGB'
img = Image.frombuffer('RGB', (width, height), pixels, 'raw', mode, bpl, 1)
img.save(dst)
print(f'{dst}: {width}x{height}')
