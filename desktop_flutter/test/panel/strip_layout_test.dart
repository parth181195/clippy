import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/panel/strip_layout.dart';
import 'package:flutter_test/flutter_test.dart';

ClipSummary clip(int id, ContentType type, {bool pinned = false, int? tw, int? th}) => ClipSummary(
      id: id,
      type: type,
      preview: '',
      sourceApp: null,
      isFavorite: false,
      isPinned: pinned,
      createdAt: id,
      sourceDeviceName: null,
      hasThumbnail: tw != null,
      thumbWidth: tw,
      thumbHeight: th,
    );

void main() {
  test('card widths per type (design extract §3.2.1)', () {
    expect(
      [for (final t in ContentType.values) if (t != ContentType.image) cardWidth(clip(1, t))],
      [248, 248, 280, 180, 180, 220], // text, link, code, color, emoji, file
    );
  });

  test("image widths follow the aspect, clamped 150–460 (the extract's own examples)", () {
    expect(cardWidth(clip(1, ContentType.image, tw: 144, th: 320)), 150); // a 1080×2400 phone shot
    expect(cardWidth(clip(1, ContentType.image, tw: 320, th: 100)), 460); // 1280×400 wide shot
    expect(cardWidth(clip(1, ContentType.image, tw: 320, th: 240)), 299); // round(4/3 × 224)
    expect(cardWidth(clip(1, ContentType.image, tw: 1, th: 320)), 150); // 1×10000 (Review Focus 5)
    expect(cardWidth(clip(1, ContentType.image)), 248); // no thumbnail yet
  });

  test('the stage is 620 wide from 1920 up, else 520', () {
    expect(stageWidth(2560), 620);
    expect(stageWidth(1920), 620);
    expect(stageWidth(1440), 520);
  });

  test("the stage replaces its card's width; lefts include the padding and gaps", () {
    final l = StripLayout.compute([clip(1, ContentType.text), clip(2, ContentType.code)], stageIndex: 1, panelWidth: 1920);
    expect(l.widths, [248, 620]);
    expect(l.lefts, [16, 16 + 248 + 12]);
    expect(l.extent, 16 + 248 + 12 + 620 + 16);
  });

  test('the hairline follows the last pinned clip and takes its own slot', () {
    final l = StripLayout.compute(
        [clip(1, ContentType.text, pinned: true), clip(2, ContentType.text, pinned: true), clip(3, ContentType.text)],
        panelWidth: 1920);
    expect(l.hairlineAfter, 1);
    expect(l.lefts[2], 16 + 248 + 12 + 248 + 12 + hairlineSlot);
    expect(StripLayout.compute([clip(1, ContentType.text)], panelWidth: 1920).hairlineAfter, isNull);
    expect(
        StripLayout.compute([clip(1, ContentType.text, pinned: true)], panelWidth: 1920).hairlineAfter, isNull); // nothing after
  });

  test('reveal scrolls the minimum distance to show an item', () {
    final l = StripLayout.compute([for (var i = 0; i < 10; i++) clip(i, ContentType.text)], panelWidth: 1000);
    expect(l.reveal(0, viewport: 1000, offset: 0), 0);
    // item 5 spans 16 + 5×260 = 1316 → 1564; it needs offset 1564 + 16 − 1000
    expect(l.reveal(5, viewport: 1000, offset: 0), 580);
    expect(l.reveal(1, viewport: 1000, offset: 580), 260); // back left: item 1 at 276, minus 16
    expect(l.reveal(3, viewport: 1000, offset: 580), 580); // already in view
  });
}
