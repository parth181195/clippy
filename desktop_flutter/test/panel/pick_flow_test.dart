import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:clippy_desktop/shell/colour_picker.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel model;
  late List<String> log;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-pick-');
    db = ClippyDb.open('${tmp.path}/c.db');
    model = PanelModel(db: db, toastFor: const Duration(milliseconds: 5));
    log = [];
  });
  tearDown(() {
    model.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  PickFlow flow(Color? picked) => PickFlow(
        db: db,
        model: model,
        pick: () async {
          log.add('pick');
          return picked;
        },
        hide: () async => log.add('hide'),
        show: () async => log.add('show'),
        sound: () => log.add('sound'),
      );

  test('from the panel: toast, hide, pick, store, show, "Picked #e95678", selected (P07-09, P07-10)', () async {
    await flow(const Color(0xFFE95678)).fromPanel();
    expect(log, ['hide', 'pick', 'sound', 'show']);
    final c = model.clips.single;
    expect((c.preview, c.sourceApp, model.selectedId), ('#e95678', 'color picker', c.id));
    expect(model.toast?.text, 'Picked #e95678');
  });

  test('a cancel shows the panel again, silently, and stores nothing', () async {
    await flow(null).fromPanel();
    expect(log, ['hide', 'pick', 'show']);
    expect(db.queryClips(const ClipQuery()), isEmpty);
    expect(model.toast?.text, isNot(startsWith('Picked')));
  });

  test('a colour already in history is bumped to the top, not duplicated', () async {
    await flow(const Color(0xFFE95678)).fromShortcut();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final first = db.queryClips(const ClipQuery()).single;
    await flow(const Color(0xFF7C7CFF)).fromShortcut();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await flow(const Color(0xFFE95678)).fromShortcut();
    final all = db.queryClips(const ClipQuery());
    expect(all.map((c) => c.preview), ['#e95678', '#7c7cff']);
    expect(all.first.id, first.id);
  });

  test("by shortcut or D-Bus the panel isn't opened (P07-10)", () async {
    await flow(const Color(0xFFE95678)).fromShortcut();
    expect(log, ['pick', 'sound']);
  });

  test('"Pick another" in colour detail comes back on the new colour (P07-07)', () async {
    final first = flow(const Color(0xFF7C7CFF)).store(const Color(0xFF7C7CFF));
    model.refresh();
    model.openColour(first);
    await flow(const Color(0xFFE95678)).fromPanel();
    expect(model.view, PanelScreen.colour);
    expect(db.summaryOf(model.colourId!)?.preview, '#e95678');
  });
}
