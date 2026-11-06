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
  });

  final int id;
  final ContentType type;
  final String preview;
  final String? sourceApp;
  final bool isFavorite;
  final bool isPinned;
  final int createdAt;
  final String? sourceDeviceName;
  final bool hasThumbnail;
}
