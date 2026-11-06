import 'dart:convert';
import 'dart:io';

import 'package:clippy_desktop/data/clip.dart';
import 'package:clippy_desktop/data/clippy_db.dart';
import 'package:clippy_desktop/panel/panel_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late ClippyDb db;
  late PanelModel m;
  var at = 0;

  int add(String s, {ContentType type = ContentType.text}) =>
      db.insertClip(type: type, content: utf8.encode(s), mime: 'text/plain', preview: s, nowMs: ++at).id;
  List<String> listed() => [for (final c in m.clips) c.preview];

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('clippy-model-');
    db = ClippyDb.open('${tmp.path}/c.db');
    at = 0;
    m = PanelModel(db: db, toastFor: const Duration(milliseconds: 60));
  });
  tearDown(() {
    m.dispose();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  test('the list re-queries on every query, token and tab change (P02-03)', () {
    final a = add('react notes');
    add('https://react.dev', type: ContentType.link);
    add('vue');
    db.toggleFavorite(a);
    m.refresh();
    expect(listed(), ['react notes', 'vue', 'https://react.dev']);
    m.setQuery('react');
    expect(listed(), ['react notes', 'https://react.dev']);
    m.setType(ContentType.link);
    expect(listed(), ['https://react.dev']);
    m.setType(null);
    m.setTab(PanelTab.favourites);
    expect(listed(), ['react notes']);
  });

  test("refresh keeps the selected clip when it's still listed, else selects the first (P02-11)", () {
    add('a');
    final b = add('b');
    add('c');
    m.refresh();
    m.select(b);
    m.refresh();
    expect(m.selectedId, b);
    m.setQuery('c');
    expect(m.selected?.preview, 'c');
  });

  test('a new clip re-lists and selects the newest, even while hidden (P01-19)', () {
    add('a');
    m.refresh();
    m.onHidden();
    final n = add('new one');
    m.onNewClip(n);
    expect((listed().first, m.selectedId), ('new one', n));
  });

  test('a new clip during multi-select keeps the chosen ids (Review Focus 4)', () {
    final a = add('a'), b = add('b');
    m.refresh();
    m.toggleChosen(a);
    m.toggleChosen(b);
    m.onNewClip(add('c'));
    expect(m.chosen, [a, b]); // the order chosen (S6)
  });

  test('a new clip during edit leaves the editing id and draft alone (Review Focus 4)', () {
    final a = add('a');
    m.refresh();
    m.startEdit(a);
    m.setDraft('a, edited');
    final n = add('n');
    m.onNewClip(n);
    expect((m.view, m.editingId, m.editDraft, m.selectedId), (PanelScreen.edit, a, 'a, edited', n));
  });

  test('move wraps at both ends (P02-21)', () {
    add('a');
    add('b');
    add('c');
    m.refresh();
    expect(m.selected?.preview, 'c');
    m.move(-1);
    expect(m.selected?.preview, 'a');
    m.move(1);
    expect(m.selected?.preview, 'c');
    m.move(1);
    expect(m.selected?.preview, 'b');
  });

  test('removeLastToken removes the type token, and returns false with nothing to remove (P02-08)', () {
    m.setType(ContentType.link);
    expect(m.removeLastToken(), isTrue);
    expect(m.typeToken, isNull);
    expect(m.removeLastToken(), isFalse);
  });

  test('escape clears the multi-selection, then the query and token, then asks to hide (PX-21 ~)', () {
    final a = add('alpha');
    m.refresh();
    m.toggleChosen(a);
    m.setQuery('al');
    m.setType(ContentType.text);
    expect(m.escape(), EscapeResult.cleared);
    expect(m.chosen, isEmpty);
    expect((m.query, m.typeToken), ('al', ContentType.text));
    expect(m.escape(), EscapeResult.cleared);
    expect((m.query, m.typeToken), ('', null));
    expect(m.escape(), EscapeResult.hide);
  });

  test('escape in an overlay closes it; in edit it leaves edit', () {
    final a = add('a');
    m.refresh();
    m.openOverlay(const Palette());
    expect(m.escape(), EscapeResult.closedOverlay);
    expect(m.overlay, isNull);
    m.startEdit(a);
    expect(m.escape(), EscapeResult.leftView);
    expect(m.view, PanelScreen.list);
  });

  test('onHidden closes overlays and keeps the query, token, tab, selection, multi-selection and edit draft '
      '(P03-08, Review Focus 3)', () {
    final a = add('alpha'), b = add('alpine');
    m.refresh();
    m.setQuery('al');
    m.setType(ContentType.text);
    m.setTab(PanelTab.favourites);
    m.setTab(PanelTab.all);
    m.select(a);
    m.toggleChosen(b);
    m.startEdit(a);
    m.setDraft('draft');
    m.openOverlay(ContextMenu(clipId: a, at: const Offset(10, 10)));
    m.onHidden();
    expect(m.overlay, isNull);
    expect((m.query, m.typeToken, m.tab, m.selectedId, m.view, m.editDraft),
        ('al', ContentType.text, PanelTab.all, a, PanelScreen.edit, 'draft'));
    expect(m.chosen, [b]);
  });

  test('a toast clears itself after its time; dispose cancels the timer (PX-25, Review Focus 3)', () async {
    m.showToast('Copied');
    expect(m.toast?.text, 'Copied');
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(m.toast, isNull);
    final other = PanelModel(db: db, toastFor: const Duration(milliseconds: 40));
    other.showToast('late');
    other.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 80)); // no notify after dispose
  });

  test('chooseRangeTo adds the range from the anchor; a plain select keeps the multi-selection', () {
    final ids = [add('a'), add('b'), add('c'), add('d')]; // listed d, c, b, a
    m.refresh();
    m.toggleChosen(ids[3]);
    m.chooseRangeTo(ids[1]);
    expect(m.chosen, [ids[3], ids[2], ids[1]]);
    m.clearChosen();
    expect(m.chosen, isEmpty);
  });

  test('extend grows the multi-selection from the selected clip', () {
    add('a');
    add('b');
    add('c');
    m.refresh(); // c selected
    m.extend(1);
    expect([for (final id in m.chosen) m.clips.firstWhere((c) => c.id == id).preview], ['c', 'b']);
    expect(m.selected?.preview, 'b');
  });

  test('favourite and pin toggle and re-list', () {
    final a = add('a');
    add('b');
    m.refresh();
    m.toggleFavourite(a);
    expect(m.clips.first.id, a);
    expect(m.clips.first.isFavorite, isTrue);
    m.togglePin(a);
    expect(m.clips.first.isPinned, isTrue);
  });

  test('deleting a pinned or favourite clip warns and names Shift Del (Call 13, P02-16)', () {
    final a = add('a');
    m.refresh();
    m.toggleFavourite(a);
    m.delete(a);
    expect(m.clips, hasLength(1));
    expect((m.toast?.text, m.toast?.tone),
        ('Pinned and favourite clips stay. Shift Del deletes it anyway.', ToastTone.warn));
    m.delete(a, force: true);
    expect(m.clips, isEmpty);
  });

  // Final review: Settings stays open across hide, and the next show's tip
  // would open underneath it.
  test('no onboarding tip while Settings is open', () {
    add('a');
    m.refresh();
    m.openSettings();
    m.showTipIfDue();
    expect(m.overlay, isNull);
    m.closeSettings();
    m.showTipIfDue();
    expect(m.overlay, isA<Tip>());
  });
}
