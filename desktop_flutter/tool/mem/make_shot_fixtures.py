"""The --shots workload's screenshots (plan 6 Task 9): ui.png, a 2560x1440
UI-like shot of about 0.3 MB (panels, text lines, a few images), and
wide.png, the same across two 2560 monitors (5120x1440). Deterministic."""
import random
import sys

from PIL import Image, ImageDraw, ImageFilter

out = sys.argv[1]
rnd = random.Random(6)


def ui(w, h):
    im = Image.new('RGB', (w, h), (246, 246, 248))
    d = ImageDraw.Draw(im)
    d.rectangle([0, 0, w, 44], fill=(32, 34, 40))  # a top bar
    for x0 in range(0, w, 2560):
        d.rectangle([x0 + 0, 44, x0 + 300, h], fill=(236, 237, 241))  # a sidebar
        for y in range(70, h - 40, 34):
            d.rectangle([x0 + 24, y, x0 + 24 + rnd.randint(90, 240), y + 12], fill=(120, 124, 135))
        for col in range(2):
            cx = x0 + 340 + col * 1100
            d.rectangle([cx, 80, cx + 1040, h - 60], fill=(255, 255, 255), outline=(220, 222, 228))
            y = 110
            while y < h - 120:
                if rnd.random() < 0.08:  # an image block
                    ih = rnd.randint(120, 220)
                    for k in range(0, 960, 16):
                        c = tuple(rnd.randint(60, 200) for _ in range(3))
                        d.rectangle([cx + 40 + k, y, cx + 56 + k, y + ih], fill=c)
                    y += ih + 24
                    continue
                words = ' '.join(''.join(rnd.choice('abcdefghijklmnopqrstuvwxyz') for _ in range(rnd.randint(2, 9)))
                                 for _ in range(rnd.randint(12, 22)))
                d.text((cx + 40, y), words, fill=(40, 42, 48) if rnd.random() < 0.9 else (10, 100, 220))
                y += 22
        # Two photos, as a page or a chat shows them.
        for k in range(2):
            photo = Image.effect_noise((360, 230), 50).convert('RGB').filter(ImageFilter.GaussianBlur(1.2))
            im.paste(photo, (x0 + 1500 + k * 460, 160 + k * 520))
    return im


ui(2560, 1440).save(f'{out}/ui.png', optimize=True)
ui(5120, 1440).save(f'{out}/wide.png', optimize=True)
