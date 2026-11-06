import '../data/clip.dart';

// A port of v0.4.2 desktop/electron/detect.ts: same rules, same order.

final _color = RegExp(r'^\s*(#[0-9a-fA-F]{3,8}|rgba?\([^)]+\)|hsla?\([^)]+\))\s*$');
final _url = RegExp(r'^(https?|ftp|ftps):\/\/\S+$', caseSensitive: false);
final _space = RegExp(r'\s');
final _emojiOnly = RegExp(r'^(\p{Emoji_Presentation}|\p{Extended_Pictographic}|\s)+$', unicode: true);
final _pictographic = RegExp(r'\p{Extended_Pictographic}', unicode: true);

const _codeApps = {
  'code', 'code-insiders', 'vscode',
  'jetbrains-idea', 'jetbrains-pycharm', 'jetbrains-webstorm', 'jetbrains-rustrover',
  'gnome-terminal', 'kitty', 'alacritty', 'wezterm',
  'neovim', 'nvim', 'vim', 'sublime_text', 'zed',
};

const _codeHints = ['{', '}', ';', 'fn ', 'def ', 'function ', 'import ', 'class ', '<?', '</'];

ContentType detectText(String text, String? sourceApp) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return ContentType.text;
  if (!_space.hasMatch(trimmed) && _url.hasMatch(trimmed)) return ContentType.link;
  if (_color.hasMatch(trimmed)) return ContentType.color;
  if (_emojiOnly.hasMatch(trimmed) && _pictographic.hasMatch(trimmed)) return ContentType.emoji;
  if (sourceApp != null && _codeApps.contains(sourceApp.toLowerCase())) return ContentType.code;
  if (trimmed.contains('\n') && _codeHints.any(trimmed.contains)) return ContentType.code;
  return ContentType.text;
}
