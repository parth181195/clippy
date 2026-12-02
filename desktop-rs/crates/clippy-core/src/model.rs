//! Types shared by the core and the UI. Mirrors `desktop/electron/ipc-types.ts`.

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ContentType {
    Text,
    Link,
    Code,
    Color,
    Emoji,
    File,
    Image,
}

impl ContentType {
    /// The filter chips' order in the panel header.
    pub const CHIP_ORDER: [ContentType; 7] = [
        ContentType::Text,
        ContentType::Image,
        ContentType::Link,
        ContentType::Code,
        ContentType::Color,
        ContentType::Emoji,
        ContentType::File,
    ];

    pub fn as_str(self) -> &'static str {
        match self {
            ContentType::Text => "text",
            ContentType::Link => "link",
            ContentType::Code => "code",
            ContentType::Color => "color",
            ContentType::Emoji => "emoji",
            ContentType::File => "file",
            ContentType::Image => "image",
        }
    }

    pub fn parse(s: &str) -> Option<ContentType> {
        Some(match s {
            "text" => ContentType::Text,
            "link" => ContentType::Link,
            "code" => ContentType::Code,
            "color" => ContentType::Color,
            "emoji" => ContentType::Emoji,
            "file" => ContentType::File,
            "image" => ContentType::Image,
            _ => return None,
        })
    }

    /// Text-like clips: these auto-sync to phones and can be edited, merged and pasted as text.
    pub fn is_text_shaped(self) -> bool {
        matches!(
            self,
            ContentType::Text | ContentType::Link | ContentType::Code | ContentType::Color | ContentType::Emoji
        )
    }
}

/// What the panel needs to draw a clip, without its content (0.5 `ClipSummary`).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClipDto {
    pub id: i64,
    pub content_type: ContentType,
    pub mime: String,
    pub preview: String,
    pub source_app: Option<String>,
    /// The phone it came from, for clips received over sync.
    pub source_device_name: Option<String>,
    pub is_favorite: bool,
    pub is_pinned: bool,
    pub created_at: i64,
    /// Stored content size in bytes.
    pub byte_size: i64,
    pub has_thumbnail: bool,
    /// An image's size: from its "Image W×H" preview, or its thumbnail's PNG header.
    pub thumb_width: Option<u32>,
    pub thumb_height: Option<u32>,
    /// A link's fetched page title, only while link previews are on.
    pub preview_title: Option<String>,
    /// Its preview has an icon (read on its own), only while link previews are on.
    pub has_favicon: bool,
}

impl ClipDto {
    /// Stored as text (v0.4.2's `mime.startsWith('text/')`).
    pub fn is_text_shaped(&self) -> bool {
        self.mime.starts_with("text/")
    }
}

/// The search's date token (0.5 plan 8 Call 4): when a clip was first copied, in local time.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum DateToken {
    Today,
    Yesterday,
    Week,
    Month,
}

impl DateToken {
    pub const ALL: [DateToken; 4] = [DateToken::Today, DateToken::Yesterday, DateToken::Week, DateToken::Month];

    pub fn label(self) -> &'static str {
        match self {
            DateToken::Today => "Today",
            DateToken::Yesterday => "Yesterday",
            DateToken::Week => "Last 7 days",
            DateToken::Month => "Last 30 days",
        }
    }

    /// The range in ms since the epoch, from local midnight; the end is open except Yesterday.
    pub fn range_ms(self, now_ms: i64) -> (i64, Option<i64>) {
        use chrono::{Duration, Local, TimeZone};
        let now = Local.timestamp_millis_opt(now_ms).single().unwrap_or_else(Local::now);
        let midnight = |days_back: i64| -> i64 {
            let day = now.date_naive() - Duration::days(days_back);
            let naive = day.and_hms_opt(0, 0, 0).expect("midnight exists");
            Local.from_local_datetime(&naive).earliest().map_or(now_ms, |d| d.timestamp_millis())
        };
        match self {
            DateToken::Today => (midnight(0), None),
            DateToken::Yesterday => (midnight(1), Some(midnight(0))),
            DateToken::Week => (midnight(6), None),
            DateToken::Month => (midnight(29), None),
        }
    }
}

/// Whole-history counts for the header chips, independent of the active filter.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClipCounts {
    pub all: i64,
    pub favorites: i64,
    pub by_type: Vec<(ContentType, i64)>,
}

impl ClipCounts {
    pub fn of(&self, t: ContentType) -> i64 {
        self.by_type.iter().find(|(k, _)| *k == t).map_or(0, |(_, n)| *n)
    }
}

/// What the panel lists: a search, a type token, a date token and the Favourites tab.
#[derive(Clone, Debug, Default)]
pub struct ListClipsArgs {
    pub search: Option<String>,
    pub content_type: Option<ContentType>,
    pub favorites_only: bool,
    pub date: Option<DateToken>,
    /// Link previews are on: rows carry the fetched title.
    pub previews: bool,
    /// The clock for the date token (ms); `now_ms()` when `None`.
    pub now: Option<i64>,
    pub limit: Option<i64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ActionKind {
    OpenUrl,
    RunCommand,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClipActionDto {
    pub id: i64,
    pub content_type: String,
    pub label: String,
    pub kind: ActionKind,
    pub command: Option<String>,
    pub args: Vec<String>,
    pub is_default: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IncognitoState {
    pub on: bool,
    /// When auto-resume fires (ms epoch), `None` when off.
    pub ends_at: Option<i64>,
}

pub fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}
