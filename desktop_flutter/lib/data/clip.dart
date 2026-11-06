/// Clip types, as stored in `clips.content_type`.
enum ContentType {
  text,
  image,
  link,
  code,
  color,
  emoji,
  file;

  String get dbName => name;

  static ContentType fromDb(String value) =>
      ContentType.values.firstWhere((t) => t.name == value, orElse: () => ContentType.text);
}

typedef InsertResult = ({int id, bool wasNew});

/// What the panel needs to draw a clip, without its content.
class ClipSummary {
  const ClipSummary({
    required this.id,
    required this.type,
    required this.preview,
    required this.sourceApp,
    required this.isFavorite,
    required this.isPinned,
    required this.createdAt,
    required this.sourceDeviceName,
    required this.hasThumbnail,
    this.mime = 'text/plain',
    this.byteSize = 0,
    this.thumbWidth,
    this.thumbHeight,
    this.previewTitle,
    this.hasFavicon = false,
  });

  final int id;
  final ContentType type;
  final String preview;

  /// A link's fetched page title, while link previews are on (P08-08).
  final String? previewTitle;

  /// Its preview has an icon (read on its own, never in a list).
  final bool hasFavicon;
  final String? sourceApp;
  final bool isFavorite;
  final bool isPinned;
  final int createdAt;
  final String? sourceDeviceName;
  final bool hasThumbnail;
  final String mime;

  /// The stored content's length in bytes.
  final int byteSize;

  /// The thumbnail's size, read from its PNG header (null without one).
  final int? thumbWidth, thumbHeight;

  /// Text-shaped: stored as text (v0.4.2's `mime.startsWith('text/')`).
  bool get isTextShaped => mime.startsWith('text/');
}

/// What the panel lists: a search, a type token and the Favourites tab.
class ClipQuery {
  const ClipQuery({this.text = '', this.type, this.favouritesOnly = false, this.previews = false});
  final String text;
  final ContentType? type;
  final bool favouritesOnly;

  /// Link previews are on: summaries carry the fetched title (P08-08).
  final bool previews;
}

/// A custom action from `clip_actions` (PX-32): `open_url`, or `run_command`
/// with `params_json` `{command, args}`.
class ClipAction {
  const ClipAction(
      {required this.id, required this.label, required this.kind, this.command, this.args = const [], this.isDefault = false});
  final int id;

  /// The type's default action (the seeded "Open in browser"): Ctrl+O runs it.
  final bool isDefault;
  final String label;
  final String kind;
  final String? command;
  final List<String> args;
}
