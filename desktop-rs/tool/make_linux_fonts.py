#!/usr/bin/env python3
"""Cuts the Linux app's fonts from the variable ones: GPUI's text on Linux draws a variable font at
its default weight only. The licence (clause 2c) has a modified version keep the original's name and
add "derivative X".   python3 -I tool/make_linux_fonts.py   (needs fonttools)"""
import pathlib

from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

FONTS = pathlib.Path(__file__).resolve().parent.parent / 'assets' / 'fonts'
WEIGHTS = {400: 'Regular', 500: 'Medium', 600: 'SemiBold'}
for source, family in [('UbuntuSans', 'Ubuntu Sans'), ('UbuntuSansMono', 'Ubuntu Sans Mono')]:
    for weight, style in WEIGHTS.items():
        font = TTFont(FONTS / f'{source}-Variable.ttf', recalcTimestamp=False)
        axes = {a.axisTag: a.defaultValue for a in font['fvar'].axes}
        font = instantiateVariableFont(font, {**axes, 'wght': weight})
        name = f'{family} derivative Clippy'
        names = {1: name, 2: 'Regular', 3: f'{source}Clippy-{style}', 4: f'{name} {style}', 6: f'{source}Clippy-{style}', 16: name, 17: style}
        table = font['name']
        for i in (*names, 21, 22, 25):
            table.removeNames(nameID=i)
        for i, value in names.items():
            table.setName(value, i, 3, 1, 0x409)
        font['OS/2'].usWeightClass = weight
        font.save(FONTS / f'{source}Clippy-{style}.ttf')
