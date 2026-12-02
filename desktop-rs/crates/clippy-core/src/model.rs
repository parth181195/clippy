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

/// One history row as the panel shows it (no content bytes).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClipDto {
    pub id: i64,
    pub content_type: ContentType,
    pub mime: String,
    pub hash: String,
    pub preview: String,
    pub source_app: Option<String>,
    pub is_favorite: bool,
    pub is_pinned: bool,
    pub created_at: i64,
    /// Stored content size in bytes (files and images show it on the card).
    pub byte_size: i64,
    /// Fetched page title for link clips (only when link previews are on).
    pub link_title: Option<String>,
    pub has_favicon: bool,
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

#[derive(Clone, Debug, Default)]
pub struct ListClipsArgs {
    pub search: Option<String>,
    pub content_type: Option<ContentType>,
    pub favorites_only: bool,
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
