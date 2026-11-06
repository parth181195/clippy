import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/clip.dart';
import '../data/clippy_db.dart';
import '../ui/tokens.dart';

/// A clip's thumbnail, read from the database only when it is decoded. Keyed
/// by clip id, so the image cache holds one decoded copy per clip (spec §5.5).
class ClipThumbnail extends ImageProvider<ClipThumbnail> {
  const ClipThumbnail(this.db, this.id);
  final ClippyDb db;
  final int id;

  @override
  Future<ClipThumbnail> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(ClipThumbnail key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _codec(decode), scale: 1.0);

  Future<ui.Codec> _codec(ImageDecoderCallback decode) async {
    final bytes = db.thumbnailFor(id);
    if (bytes == null) throw StateError('clip $id has no thumbnail');
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is ClipThumbnail && identical(other.db, db) && other.id == id;
  @override
  int get hashCode => Object.hash(identityHashCode(db), id);
}

/// The bare cards strip (plan 1): a lazy horizontal list of clips. The real
/// look comes from the approved Claude Design mockups (roadmap M2).
class CardsStrip extends StatefulWidget {
  const CardsStrip({super.key, required this.db, required this.onPaste, this.onEscape, this.controller});

  final ClippyDb db;
  final void Function(int id, {bool shift}) onPaste;
  final VoidCallback? onEscape;
  final ScrollController? controller;

  @override
  State<CardsStrip> createState() => _CardsStripState();
}

class _CardsStripState extends State<CardsStrip> {
  static const _page = 50;
  static const _extent = 252.0;
  static const _cardWidth = 240.0;
  // No card is taller than the strip's list area; a decode never needs more.
  static const _cardMaxHeight = 340.0;

  final _clips = <ClipSummary>[];
  bool _more = true;
  int _selected = 0;
  late final ScrollController _scroll = widget.controller ?? ScrollController();

  @override
  void initState() {
    super.initState();
    _loadMore();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    if (widget.controller == null) _scroll.dispose();
    super.dispose();
  }

  void _loadMore() {
    if (!_more) return;
    final page = widget.db.listClips(limit: _page, offset: _clips.length);
    setState(() {
      _clips.addAll(page);
      _more = page.length == _page;
    });
  }

  void _onScroll() {
    final p = _scroll.position;
    if (p.pixels >= p.maxScrollExtent - 2 * _extent) _loadMore();
  }

  void _select(int i) {
    if (_clips.isEmpty) return;
    setState(() => _selected = i.clamp(0, _clips.length - 1));
    if (_selected >= _clips.length - 2) _loadMore();
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final left = _selected * _extent;
    if (left < p.pixels) {
      _scroll.jumpTo(left);
    } else if (left + _extent > p.pixels + p.viewportDimension) {
      _scroll.jumpTo(left + _extent - p.viewportDimension);
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowRight:
        _select(_selected + 1);
      case LogicalKeyboardKey.arrowLeft:
        _select(_selected - 1);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (_clips.isNotEmpty) widget.onPaste(_clips[_selected].id, shift: false);
      case LogicalKeyboardKey.escape:
        widget.onEscape?.call();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: ListView.builder(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
        itemExtent: _extent,
        itemCount: _clips.length,
        itemBuilder: (context, i) => Padding(
          padding: const EdgeInsets.only(right: _extent - _cardWidth),
          child: _card(_clips[i], i == _selected, dpr),
        ),
      ),
    );
  }

  Widget _card(ClipSummary c, bool selected, double dpr) {
    final body = c.type == ContentType.image && c.hasThumbnail
        ? Image(
            // Decoded to fit the card, whatever size the stored thumbnail is
            // (a legacy full-page screenshot too: width alone isn't enough).
            image: ResizeImage(
              ClipThumbnail(widget.db, c.id),
              width: (_cardWidth * dpr).round(),
              height: (_cardMaxHeight * dpr).round(),
              policy: ResizeImagePolicy.fit,
            ),
            fit: BoxFit.contain,
            gaplessPlayback: true,
          )
        : Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              c.preview,
              maxLines: 10,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: bone(selected ? Bone.primary : Bone.content), fontSize: 13, height: 1.4),
            ),
          );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: selected ? bone(Bone.selected) : null,
        border: selected ? Border.all(color: bone(Bone.selectedOutline)) : null,
        borderRadius: BorderRadius.circular(4),
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(4), child: body),
    );
  }
}
