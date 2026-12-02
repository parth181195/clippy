//! What kind of text a copy is. Port of `desktop/electron/detect.ts`.

use std::sync::LazyLock;

use regex::Regex;

use crate::model::ContentType;

static COLOR_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^\s*(#[0-9a-fA-F]{3,8}|rgba?\([^)]+\)|hsla?\([^)]+\))\s*$").unwrap()
});
static URL_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)^(https?|ftp|ftps)://\S+$").unwrap());
static EMOJI_ONLY_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^(\p{Emoji_Presentation}|\p{Extended_Pictographic}|\s)+$").unwrap());
static PICTOGRAPHIC_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\p{Extended_Pictographic}").unwrap());

const CODE_APPS: &[&str] = &[
    "code", "code-insiders", "vscode", "jetbrains-idea", "jetbrains-pycharm", "jetbrains-webstorm",
    "jetbrains-rustrover", "gnome-terminal", "kitty", "alacritty", "wezterm", "neovim", "nvim", "vim",
    "sublime_text", "zed",
];

const CODE_HINTS: &[&str] = &["{", "}", ";", "fn ", "def ", "function ", "import ", "class ", "<?", "</"];

/// JS `String.prototype.trim` also strips U+FEFF, which Rust's `trim` keeps.
fn js_trim(s: &str) -> &str {
    s.trim_matches(|c: char| c.is_whitespace() || c == '\u{FEFF}')
}

pub fn detect_text(text: &str, source_app: Option<&str>) -> ContentType {
    let trimmed = js_trim(text);
    if trimmed.is_empty() {
        return ContentType::Text;
    }
    if !trimmed.chars().any(char::is_whitespace) && URL_RE.is_match(trimmed) {
        return ContentType::Link;
    }
    if COLOR_RE.is_match(trimmed) {
        return ContentType::Color;
    }
    if EMOJI_ONLY_RE.is_match(trimmed) && PICTOGRAPHIC_RE.is_match(trimmed) {
        return ContentType::Emoji;
    }
    if let Some(app) = source_app {
        let app = app.to_lowercase();
        if CODE_APPS.contains(&app.as_str()) {
            return ContentType::Code;
        }
    }
    if trimmed.contains('\n') && CODE_HINTS.iter().any(|h| trimmed.contains(h)) {
        return ContentType::Code;
    }
    ContentType::Text
}

#[cfg(test)]
mod tests {
    use super::*;
    use ContentType::*;

    #[test]
    fn links() {
        assert_eq!(detect_text("https://example.com/a?b=c", None), Link);
        assert_eq!(detect_text("  FTP://files.example.org/x  ", None), Link);
        assert_eq!(detect_text("https://example.com and more", None), Text);
        assert_eq!(detect_text("example.com", None), Text);
    }

    #[test]
    fn colors() {
        for c in ["#fff", "#E95678", "#11223344", "rgb(1, 2, 3)", "rgba(1,2,3,.5)", "hsl(10 20% 30%)"] {
            assert_eq!(detect_text(c, None), Color, "{c}");
        }
        assert_eq!(detect_text("#ff", None), Text);
        assert_eq!(detect_text("#123456789", None), Text);
    }

    #[test]
    fn emoji() {
        assert_eq!(detect_text("😀", None), Emoji);
        assert_eq!(detect_text("😀 🎉", None), Emoji);
        assert_eq!(detect_text("hi 😀", None), Text);
        // Same as JS: ZWJ sequences aren't in the emoji-only classes, so they count as text.
        assert_eq!(detect_text("👩‍💻", None), Text);
    }

    #[test]
    fn code_by_app_and_by_shape() {
        assert_eq!(detect_text("anything", Some("Code")), Code);
        assert_eq!(detect_text("anything", Some("firefox")), Text);
        assert_eq!(detect_text("fn main() {\n}", None), Code);
        assert_eq!(detect_text("fn main() {}", None), Text); // one line: not code
        assert_eq!(detect_text("line one\nline two", None), Text);
    }

    #[test]
    fn empty_and_bom() {
        assert_eq!(detect_text("   ", None), Text);
        assert_eq!(detect_text("\u{FEFF}https://a.b/", None), Link);
    }
}
