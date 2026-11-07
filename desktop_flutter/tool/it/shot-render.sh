#!/usr/bin/env bash
# Run inside tool/it/session.sh: the screenshot editor's native preview and
# render (plan 6 Task 4, Review Focus 3) on PIL fixtures, through the
# release build's test-only --shot-render (no window), checked pixel by pixel.
set -u
D="$T/shots"
mkdir -p "$D"
python3 -I - "$D" <<'PY'
import json, sys
from PIL import Image
d = sys.argv[1]
Image.new('RGB', (2560, 1440), (40, 60, 80)).save(f'{d}/big.png')
Image.new('RGB', (400, 300), (40, 60, 80)).save(f'{d}/small.png')
Image.new('RGB', (1, 1), (40, 60, 80)).save(f'{d}/one.png')
Image.new('RGB', (300, 4000), (40, 60, 80)).save(f'{d}/tall.png')
Image.new('RGB', (5120, 1440), (40, 60, 80)).save(f'{d}/wide.png')
Image.new('RGB', (32768, 2), (40, 60, 80)).save(f'{d}/huge.png')
pen = {'tool': 0, 'argb': 0xFFFF453A, 'width': 9.0, 'points': [100, 100, 600, 100]}
# The highlighter crosses itself at (1300, 700).
hl = {'tool': 1, 'argb': 0xFFFFD60A, 'width': 48.0, 'points': [1000, 700, 1600, 700, 1300, 400, 1300, 1000]}
jobs = [
  {'in': 'big.png', 'out': 'big-out.png', 'strokes': [pen, hl]},
  {'in': 'big.png', 'out': 'big-prev.png', 'preview': [1176, 662]},
  {'in': 'small.png', 'out': 'small-prev.png', 'preview': [1176, 662]},
  {'in': 'one.png', 'out': 'one-out.png', 'strokes': [{'tool': 0, 'argb': 0xFFFF453A, 'width': 4.0, 'points': [0, 0]}]},
  {'in': 'tall.png', 'out': 'tall-out.png', 'strokes': [pen]},
  {'in': 'wide.png', 'out': 'wide-out.png', 'strokes': [hl]},
  {'in': 'huge.png', 'out': 'huge-out.png', 'strokes': []},
]
json.dump(jobs, open(f'{d}/jobs.json', 'w'))
PY
timeout 120 "$APP" --shot-render "$D" >"$T/shot.log" 2>&1
python3 -I - "$D" <<'PY'
import json, sys
from PIL import Image
d = sys.argv[1]
res = {r['out']: r for r in json.load(open(f'{d}/results.json'))}
fail = 0
def check(ok, what):
    global fail
    print(('OK   ' if ok else 'FAIL ') + what)
    fail |= not ok
def near(a, b, tol=2): return all(abs(x - y) <= tol for x, y in zip(a, b))
big = Image.open(f'{d}/big-out.png').convert('RGB')
check(big.size == (2560, 1440), f'a 2560x1440 render keeps its size {big.size}')
check(near(big.getpixel((350, 100)), (0xFF, 0x45, 0x3A)), f"the pen's centre is #FF453A {big.getpixel((350, 100))}")
want = tuple(round(b * 0.62 + y * 0.38) for b, y in zip((40, 60, 80), (0xFF, 0xD6, 0x0A)))
check(near(big.getpixel((1100, 700)), want), f"the highlighter's centre is base x 0.62 + yellow x 0.38 {big.getpixel((1100, 700))} ~ {want}")
check(near(big.getpixel((1300, 700)), want), f'the same where it crosses itself {big.getpixel((1300, 700))}')
check(big.getpixel((350, 160)) == (40, 60, 80), 'a pixel 40 px from any mark is unchanged')
thumb = Image.open(f'{d}/big-out.png.thumb.png')
check(max(thumb.size) == 320, f'the thumbnail longest side is 320 {thumb.size}')
prev = Image.open(f'{d}/big-prev.png')
check(prev.size[0] <= 1176 and prev.size[1] <= 662 and res['big-prev.png']['width'] == 2560, f'preview(1176, 662) fits {prev.size}, source 2560')
check(Image.open(f'{d}/small-prev.png').size == (400, 300), 'a 400x300 preview stays 400x300')
for name, size in [('one-out.png', (1, 1)), ('tall-out.png', (300, 4000)), ('wide-out.png', (5120, 1440))]:
    got = Image.open(f'{d}/{name}').size if 'error' not in res[name] else None
    check(got == size, f'{name} renders at its own size {got}')
check(res['huge-out.png'].get('error') == 'This screenshot is too large to edit', '32768 px wide is refused')
print('shot-render.sh: ' + ('FAIL' if fail else 'PASS'))
sys.exit(fail)
PY
