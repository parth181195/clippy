//! The panel, v2: header (search with tokens, All / Favourites / Codes, incognito, settings), the
//! Cards strip with the stage, the footer (sync caption, the selected clip's actions), the
//! multi-select footer, the incognito banner, empty states and toasts. Port of 0.5's
//! `panel_model.dart`, `panel_view.dart`, `header.dart`, `footer.dart`, `strip.dart`,
//! `empty_state.dart`, `incognito_banner.dart` and `keymap.dart`.

mod codes_import;
mod codes_manage;
mod codes_tab;
mod layouts;
mod overlays;
mod feedback;
mod picking;
mod settings;
mod previews;
mod shots;
mod sync_ui;
mod transfers_ui;
mod updates;
mod views;

use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use clippy_core::db::Db;
use clippy_core::incognito::Incognito;
use clippy_core::model::{ActionKind, ClipActionDto, ClipCounts, ClipDto, ContentType, DateToken, ListClipsArgs, now_ms};
use clippy_core::pipeline::{self, ClipboardEvent};
use clippy_core::secret::is_masked_clip;
use clippy_core::settings::Settings;
use clippy_platform::WatchControl;
use gpui_kit::component::input::{InputEvent, InputState};
use gpui_kit::prelude::*;
use gpui_kit::{
    AnyElement, App, ClickEvent, Context, Div, Entity, FocusHandle, Focusable, Image, ImageFormat, KeyDownEvent,
    ModifiersChangedEvent, ScrollHandle, ScrollEvent, Stateful, Window, div, point, px, relative,
};

use crate::card::{
    BodyInput, CARD_HEIGHT, BAND_HEIGHT, Density, LoadedImage, band, body, card_shell, chosen_ring, hover_bar_shell,
    order_badge,
};
use crate::menu::DashGuard;
use crate::stage::{StageInput, secondary_for, stage, stage_btn};
use crate::strip::{CARD_GAP, STRIP_PAD, StripLayout, near};
use crate::theme::{Theme, alpha};
use crate::ui::{
    Dot, SANS, W4, W5, W6, glyph, icon_btn, key_hint, primary_btn, sans, state_dot, text_btn, theme, tip, toast_view,
};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Tab {
    All,
    Favourites,
    Codes,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum View {
    List,
    Settings,
    Edit,
    Colour,
    Pair,
    CodesAdd,
    CodesImport,
    CodesManage,
}

struct Toast {
    id: u64,
    text: String,
    warn: bool,
    /// Offers Pair.
    pair: bool,
}

/// A type's name in a token and the type menu.
fn type_name(t: ContentType) -> &'static str {
    match t {
        ContentType::Text => "Text",
        ContentType::Image => "Image",
        ContentType::Link => "Link",
        ContentType::Code => "Code",
        ContentType::Color => "Colour",
        ContentType::Emoji => "Emoji",
        ContentType::File => "File",
    }
}

fn noun(t: ContentType, n: i64) -> &'static str {
    let one = n == 1;
    match t {
        ContentType::Text => if one { "text clip" } else { "text clips" },
        ContentType::Image => if one { "image" } else { "images" },
        ContentType::Link => if one { "link" } else { "links" },
        ContentType::Code => if one { "code clip" } else { "code clips" },
        ContentType::Color => if one { "colour" } else { "colours" },
        ContentType::Emoji => "emoji",
        ContentType::File => if one { "file" } else { "files" },
    }
}

fn plural(t: ContentType) -> String {
    match t {
        ContentType::Text => "text clips".into(),
        ContentType::Code => "code clips".into(),
        ContentType::Emoji => "emoji".into(),
        other => format!("{}s", type_name(other).to_lowercase()),
    }
}

/// What a paste or copy puts on the clipboard.
enum Payload {
    Text(String),
    /// PNG bytes.
    Image(Vec<u8>),
    Files(Vec<std::path::PathBuf>),
}

/// A file name Windows takes: the clip's own name without a path or characters Windows refuses.
fn safe_file_name(c: &ClipDto) -> String {
    let ext = match c.mime.as_str() {
        "image/png" => "png",
        "image/jpeg" => "jpg",
        "image/gif" => "gif",
        "image/webp" => "webp",
        "image/bmp" => "bmp",
        "application/pdf" => "pdf",
        _ => "bin",
    };
    if c.content_type == ContentType::Image {
        return format!("clip-{}.{ext}", c.id);
    }
    let bare = c.preview.rsplit(['/', '\\']).next().unwrap_or("").trim();
    let clean: String = bare.chars().map(|ch| if "<>:\"/\\|?*".contains(ch) || ch.is_control() { '_' } else { ch }).collect();
    let clean = clean.trim_end_matches(['.', ' ']).to_string();
    if clean.is_empty() { format!("file-{}.{ext}", c.id) } else { clean }
}

/// The person's own place for those files. On Linux /tmp is everyone's: the runtime folder is
/// theirs alone, and without one there's nowhere to put them.
fn files_dir() -> Option<std::path::PathBuf> {
    if cfg!(windows) {
        return Some(std::env::temp_dir().join("clippy"));
    }
    let run = std::env::var_os("XDG_RUNTIME_DIR").filter(|d| !d.is_empty())?;
    Some(std::path::PathBuf::from(run).join("clippy"))
}

/// What the last run left there.
pub fn empty_files_dir() {
    if cfg!(target_os = "linux")
        && let Some(dir) = files_dir()
    {
        for purpose in ["open", "paste"] {
            let _ = std::fs::remove_dir_all(dir.join(purpose));
        }
    }
}

/// Writes a clip's bytes to `%TEMP%\clippy\<purpose>\<id>\<name>` and returns the path: an image or
/// file pastes and opens as a real file.
fn materialize(c: &ClipDto, bytes: &[u8], purpose: &str) -> Option<std::path::PathBuf> {
    let dir = files_dir()?.join(purpose).join(c.id.to_string());
    std::fs::create_dir_all(&dir).ok()?;
    let path = dir.join(safe_file_name(c));
    #[cfg(unix)]
    {
        use std::io::Write as _;
        use std::os::unix::fs::PermissionsExt as _;
        std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o700)).ok()?;
        // A link planted at the path is replaced, never followed.
        if std::fs::symlink_metadata(&path).is_ok() {
            std::fs::remove_file(&path).ok()?;
        }
        std::fs::File::create_new(&path).ok()?.write_all(bytes).ok()?;
    }
    #[cfg(not(unix))]
    std::fs::write(&path, bytes).ok()?;
    Some(path)
}

/// The search field's own bindings run ahead of the panel's keys, and would keep these: the arrows
/// (they move the selection, query or not), Shift+arrow (several clips) and, with nothing after the
/// caret, Delete. `search_context` says when each is the panel's.
pub fn free_keys(cx: &mut App) {
    use gpui_kit::{KeyBinding, NoAction};
    let free = |keys: &'static str, when: &'static str| KeyBinding::new(keys, NoAction {}, Some(when));
    cx.bind_keys([
        free("left", "ClippySearch > Input"),
        free("right", "ClippySearch > Input"),
        free("shift-left", "ClippyClips > Input"),
        free("shift-right", "ClippyClips > Input"),
        free("delete", "ClippyClipsEnd > Input"),
        free("shift-delete", "ClippyClipsEnd > Input"),
    ]);
}

/// Opens a file with its usual app.
fn open_path(path: &std::path::Path) -> bool {
    let opener = if cfg!(windows) { "explorer.exe" } else { "xdg-open" };
    let Ok(mut child) = std::process::Command::new(opener).arg(path).env_remove(crate::TEXT_CONTRAST).spawn() else { return false };
    std::thread::spawn(move || child.wait());
    true
}

fn decode(bytes: Vec<u8>) -> Option<LoadedImage> {
    // Only what says its size is shown.
    clippy_core::db::image_dimensions(&bytes)?;
    let format = match image::guess_format(&bytes).ok()? {
        image::ImageFormat::Png => ImageFormat::Png,
        image::ImageFormat::Jpeg => ImageFormat::Jpeg,
        image::ImageFormat::Gif => ImageFormat::Gif,
        image::ImageFormat::WebP => ImageFormat::Webp,
        image::ImageFormat::Bmp => ImageFormat::Bmp,
        _ => return None,
    };
    Some(LoadedImage { image: Arc::new(Image::from_bytes(format, bytes)) })
}

pub struct Panel {
    focus: FocusHandle,
    search: Entity<InputState>,
    shown_placeholder: String,
    db: Arc<Mutex<Db>>,
    pub settings: Settings,
    query: String,
    type_token: Option<ContentType>,
    date_token: Option<DateToken>,
    date_count: i64,
    tab: Tab,
    clips: Vec<ClipDto>,
    counts: ClipCounts,
    selected: Option<i64>,
    /// The multi-selection in the order it was chosen: the numbers on the cards, the paste order.
    chosen: Vec<i64>,
    anchor: Option<i64>,
    view: View,
    revealed: HashSet<i64>,
    /// The screen is being shared.
    sharing: bool,
    secret_cache: HashMap<i64, bool>,
    incognito: Incognito,
    toast: Option<Toast>,
    next_toast: u64,
    scroll: ScrollHandle,
    revealed_for: Option<i64>,
    /// The card the pointer is on: its hint gives way to the hover bar.
    pointer_on: Option<i64>,
    thumbnails: HashMap<i64, Option<LoadedImage>>,
    favicons: HashMap<i64, Option<LoadedImage>>,
    /// Images whose clip is gone or whose icon changed, let go with the rest on the next hide.
    stale_images: Vec<LoadedImage>,
    window: gpui_kit::AnyWindowHandle,
    /// Alt pressed with nothing after it toggles Favourites.
    alt_alone: bool,
    /// The modifiers last seen held. On show they're read from the keyboard: the hotkey that
    /// opened the panel may still be down.
    held: gpui_kit::Modifiers,
    /// The panel had focus since it was last shown.
    was_active: bool,
    pub hwnd: isize,
    pub previous_window: isize,
    control: WatchControl,
    now: i64,
    overlay: Option<overlays::Overlay>,
    dash: DashGuard,
    tips_checked: bool,
    edit: Option<views::EditState>,
    settings_ui: settings::SettingsUi,
    codes_ui: codes_tab::CodesUi,
    /// Where the window was placed when last shown: a new position applies when it next opens.
    docked: Option<String>,
    list_scrolls: HashMap<String, ScrollHandle>,
    /// Sync with the phones; None where it isn't running.
    pub sync: Option<clippy_sync::service::SyncService>,
    pushed_theme: Option<(String, Option<String>)>,
    pair_had_phone: bool,
    qr_cache: Option<(String, Arc<sync_ui::Qr>)>,
    devices_ui: sync_ui::DevicesUi,
    /// Links whose preview is being fetched.
    previews_inflight: HashSet<i64>,
    /// The screenshot editor, while one is open, and a snip on its way.
    shot_window: Option<gpui_kit::AnyWindowHandle>,
    /// Held until it says it's finished: an event from an entity already gone reaches no one.
    shot_editor: Option<gpui_kit::Entity<crate::shot_view::ShotEditor>>,
    /// `--shot-probe` (tests).
    #[cfg(target_os = "linux")]
    pub shot_probe: Option<std::path::PathBuf>,
    shot_busy: bool,
    /// About's update check.
    updates: updates::Updates,
    /// The colour picker is up.
    pick_busy: bool,
    /// Electron's safeStorage: two-factor secrets. None where codes aren't available.
    pub cipher: Option<std::rc::Rc<dyn clippy_core::codes::Cipher>>,
    colour: Option<(i64, usize)>,
}

impl Panel {
    pub fn new(db: Arc<Mutex<Db>>, settings: Settings, control: WatchControl, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let search = cx.new(|cx| InputState::new(window, cx));
        cx.subscribe_in(&search, window, |this: &mut Panel, state, ev: &InputEvent, _window, cx| {
            if let InputEvent::Change = ev {
                let q = state.read(cx).value().to_string();
                if q != this.query {
                    this.query = q;
                    this.refresh(cx);
                }
            }
        })
        .detach();
        let incognito = Incognito::new(settings.incognito_auto_disable_secs);
        let updates = updates::Updates::load(&db.lock().unwrap());
        let mut panel = Panel {
            focus: cx.focus_handle(),
            shown_placeholder: String::new(),
            search,
            db,
            settings,
            query: String::new(),
            type_token: None,
            date_token: None,
            date_count: 0,
            tab: Tab::All,
            clips: Vec::new(),
            counts: ClipCounts::default(),
            selected: None,
            chosen: Vec::new(),
            anchor: None,
            view: View::List,
            revealed: HashSet::new(),
            sharing: false,
            secret_cache: HashMap::new(),
            incognito,
            toast: None,
            next_toast: 0,
            scroll: ScrollHandle::new(),
            revealed_for: None,
            pointer_on: None,
            thumbnails: HashMap::new(),
            favicons: HashMap::new(),
            stale_images: Vec::new(),
            window: window.window_handle(),
            alt_alone: false,
            held: gpui_kit::Modifiers::default(),
            was_active: false,
            hwnd: 0,
            previous_window: 0,
            control,
            now: now_ms(),
            overlay: None,
            dash: DashGuard::default(),
            tips_checked: false,
            edit: None,
            settings_ui: settings::SettingsUi::default(),
            codes_ui: codes_tab::CodesUi::default(),
            docked: None,
            list_scrolls: HashMap::new(),
            sync: None,
            pushed_theme: None,
            pair_had_phone: false,
            qr_cache: None,
            devices_ui: sync_ui::DevicesUi::default(),
            previews_inflight: HashSet::new(),
            shot_window: None,
            shot_editor: None,
            #[cfg(target_os = "linux")]
            shot_probe: None,
            shot_busy: false,
            updates,
            pick_busy: false,
            cipher: None,
            colour: None,
        };
        panel.refresh(cx);
        panel.sync_placeholder(window, cx);
        // Clicking another app hides the panel; only once it has had focus, so a show that
        // Windows didn't let take the foreground doesn't hide again at once.
        // GPUI's root binds Tab to its own focus order, ahead of key listeners.
        let (weak, own) = (cx.weak_entity(), window.window_handle());
        cx.intercept_keystrokes(move |ev, w, cx| {
            let k = &ev.keystroke;
            if k.key != "tab" || k.modifiers.control || k.modifiers.alt || k.modifiers.platform || w.window_handle() != own {
                return;
            }
            let back = k.modifiers.shift;
            if weak.update(cx, |p, cx| p.settings_tab(back, w, cx)).unwrap_or(false) {
                cx.stop_propagation();
            }
        })
        .detach();
        // The window manager's close (Alt F4) hides the panel; it never quits Clippy.
        let weak = cx.weak_entity();
        window.on_window_should_close(cx, move |_, cx| {
            let _ = weak.update(cx, |p, cx| p.hide(true, cx));
            false
        });
        cx.observe_window_activation(window, |this: &mut Panel, window, cx| {
            if window.is_window_active() {
                this.was_active = true;
            } else if this.was_active && crate::profile::dev_var("CLIPPY_DEV_KEEP_OPEN").is_none() {
                this.was_active = false;
                this.hide(false, cx);
            }
        })
        .detach();
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor().timer(Duration::from_secs(1)).await;
                let Ok(()) = this.update(cx, |p, cx| p.tick(cx)) else { break };
            }
        })
        .detach();
        panel
    }

    fn tick(&mut self, cx: &mut Context<Self>) {
        let now = now_ms();
        self.tick_updates(cx);
        let resumed = self.incognito.tick(now);
        #[cfg(target_os = "linux")]
        if resumed {
            clippy_platform::pause_capture(false);
        }
        let minute = now / 60_000 != self.now / 60_000;
        self.now = now;
        // Codes turn over with the clock.
        let codes = self.tab == Tab::Codes && self.view == View::List;
        if resumed || self.incognito.is_active() || minute || codes {
            cx.notify();
        }
    }

    // ── Data (panel_model.dart) ──

    fn args(&self) -> ListClipsArgs {
        ListClipsArgs {
            search: Some(self.query.clone()).filter(|q| !q.is_empty()),
            content_type: self.type_token,
            favorites_only: self.tab == Tab::Favourites,
            date: self.date_token,
            previews: self.settings.link_previews_enabled,
            now: Some(now_ms()),
            limit: None,
        }
    }

    /// Lists again. The selection stays on its clip while it's listed, else moves to the first.
    pub fn refresh(&mut self, cx: &mut Context<Self>) {
        let args = self.args();
        {
            let db = self.db.lock().unwrap();
            self.clips = db.list_clips(&args).unwrap_or_default();
            self.counts = db.counts().unwrap_or_default();
            self.date_count = if self.date_token.is_some() {
                db.count_clips(&ListClipsArgs { search: None, favorites_only: false, previews: false, ..args })
                    .unwrap_or(0)
            } else {
                0
            };
        }
        if self.secret_cache.len() > self.clips.len() * 2 {
            self.secret_cache.clear();
        }
        if !self.selected.is_some_and(|id| self.clips.iter().any(|c| c.id == id)) {
            self.selected = self.clips.first().map(|c| c.id);
        }
        cx.notify();
    }

    fn token_count(&self) -> i64 {
        if self.date_token.is_some() {
            self.date_count
        } else if let Some(t) = self.type_token {
            self.counts.of(t)
        } else {
            self.counts.all
        }
    }

    /// The search placeholder carries the count.
    fn placeholder(&self) -> String {
        match self.tab {
            Tab::Favourites => return "Search favourites…".into(),
            Tab::Codes => return "Search codes…".into(),
            Tab::All => {}
        }
        let n = self.token_count();
        if let Some(t) = self.type_token {
            return format!("Search {n} {}…", noun(t, n));
        }
        if self.date_token.is_none() && n == 0 {
            return "Search clips…".into();
        }
        format!("Search {n} {}…", if n == 1 { "clip" } else { "clips" })
    }

    fn sync_placeholder(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let p = self.placeholder();
        if self.shown_placeholder != p {
            self.shown_placeholder = p.clone();
            self.search.update(cx, |s, cx| s.set_placeholder(p, window, cx));
        }
    }

    fn index_of(&self, id: i64) -> Option<usize> {
        self.clips.iter().position(|c| c.id == id)
    }

    fn selected_clip(&self) -> Option<&ClipDto> {
        self.selected.and_then(|id| self.index_of(id)).map(|i| &self.clips[i])
    }

    /// The multi-selection, only clips listed now, in the order chosen.
    fn chosen(&self) -> Vec<i64> {
        self.chosen.iter().copied().filter(|id| self.index_of(*id).is_some()).collect()
    }

    fn multi(&self) -> bool {
        !self.chosen().is_empty()
    }

    fn is_secret(&mut self, c: &ClipDto) -> bool {
        *self.secret_cache.entry(c.id).or_insert_with(|| is_masked_clip(c))
    }

    fn is_masked(&mut self, c: &ClipDto) -> bool {
        self.is_secret(c) && !self.revealed.contains(&c.id)
    }

    /// What a screen reader says for a clip: nothing of a masked one.
    fn spoken(&self, id: i64) -> String {
        let Some(c) = self.index_of(id).map(|i| &self.clips[i]) else { return String::new() };
        if self.secret_cache.get(&id).copied().unwrap_or_else(|| is_masked_clip(c)) && !self.revealed.contains(&id) {
            return "Hidden clip".into();
        }
        c.preview.chars().take(200).collect()
    }

    fn select(&mut self, id: i64, cx: &mut Context<Self>) {
        self.selected = Some(id);
        self.anchor = Some(id);
        cx.notify();
    }

    /// Moves the selection, wrapping at both ends.
    fn move_by(&mut self, delta: isize, cx: &mut Context<Self>) {
        if self.clips.is_empty() {
            return;
        }
        let n = self.clips.len() as isize;
        let i = self.selected.and_then(|id| self.index_of(id)).unwrap_or(0) as isize;
        let id = self.clips[((i + delta) % n + n) as usize % n as usize].id;
        self.select(id, cx);
    }

    /// Shift+arrows: the selected clip joins, the selection moves, the one it lands on joins.
    fn extend(&mut self, delta: isize, cx: &mut Context<Self>) {
        let Some(i) = self.selected.and_then(|id| self.index_of(id)) else { return };
        let here = self.clips[i].id;
        if !self.chosen.contains(&here) {
            self.chosen.push(here);
        }
        let j = (i as isize + delta).clamp(0, self.clips.len() as isize - 1) as usize;
        let to = self.clips[j].id;
        self.selected = Some(to);
        if !self.chosen.contains(&to) {
            self.chosen.push(to);
        }
        cx.notify();
    }

    fn toggle_chosen(&mut self, id: i64, cx: &mut Context<Self>) {
        if let Some(p) = self.chosen.iter().position(|&c| c == id) {
            self.chosen.remove(p);
        } else {
            self.chosen.push(id);
        }
        self.anchor = Some(id);
        cx.notify();
    }

    fn choose_range_to(&mut self, id: i64, cx: &mut Context<Self>) {
        let Some(to) = self.index_of(id) else { return };
        let from = self.anchor.or(self.selected).and_then(|a| self.index_of(a)).unwrap_or(to);
        let (a, b) = if from < to { (from, to) } else { (to, from) };
        for i in a..=b {
            let c = self.clips[i].id;
            if !self.chosen.contains(&c) {
                self.chosen.push(c);
            }
        }
        cx.notify();
    }

    fn click_clip(&mut self, id: i64, ctrl: bool, shift: bool, cx: &mut Context<Self>) {
        if shift {
            self.choose_range_to(id, cx);
        } else if ctrl {
            self.toggle_chosen(id, cx);
        } else {
            self.chosen.clear();
            self.select(id, cx);
        }
    }

    fn set_tab(&mut self, t: Tab, window: &mut Window, cx: &mut Context<Self>) {
        self.tab = t;
        self.refresh(cx);
        self.sync_placeholder(window, cx);
    }

    fn set_type(&mut self, t: Option<ContentType>, window: &mut Window, cx: &mut Context<Self>) {
        self.type_token = t;
        self.refresh(cx);
        self.sync_placeholder(window, cx);
    }

    fn set_date(&mut self, d: Option<DateToken>, window: &mut Window, cx: &mut Context<Self>) {
        self.date_token = d;
        self.refresh(cx);
        self.sync_placeholder(window, cx);
    }

    fn set_query(&mut self, q: &str, window: &mut Window, cx: &mut Context<Self>) {
        // Setting the field's text tells no one.
        self.query = q.to_string();
        let q = self.query.clone();
        self.search.update(cx, |s, cx| s.set_value(q, window, cx));
        self.refresh(cx);
    }

    fn toggle_favourite(&mut self, id: i64, cx: &mut Context<Self>) {
        let _ = self.db.lock().unwrap().toggle_favorite(id);
        self.refresh(cx);
    }

    fn toggle_pin(&mut self, id: i64, cx: &mut Context<Self>) {
        let _ = self.db.lock().unwrap().toggle_pin(id);
        self.refresh(cx);
    }

    /// Del; Shift+Del forces. A pinned or favourite clip stays, and the toast says how.
    fn delete(&mut self, id: i64, force: bool, cx: &mut Context<Self>) {
        if self.db.lock().unwrap().delete_clip(id, force).is_err() {
            self.show_toast("Pinned and favourite clips stay. Shift Del deletes it anyway.", true, cx);
            return;
        }
        self.chosen.retain(|&c| c != id);
        self.stale_images.extend(self.thumbnails.remove(&id).flatten());
        self.refresh(cx);
    }

    fn delete_chosen(&mut self, cx: &mut Context<Self>) {
        let ids = self.chosen();
        let mut deleted = 0;
        for id in &ids {
            if self.db.lock().unwrap().delete_clip(*id, false).is_ok() {
                deleted += 1;
            }
        }
        let kept = ids.len() - deleted;
        self.chosen.clear();
        self.refresh(cx);
        if kept > 0 {
            self.show_toast(&format!("Deleted {deleted} · kept {kept} pinned or favourite"), true, cx);
        } else {
            self.show_toast(&format!("Deleted {deleted} {}", if deleted == 1 { "clip" } else { "clips" }), false, cx);
        }
    }

    fn merge_chosen(&mut self, cx: &mut Context<Self>) {
        let ids = self.chosen();
        let texts = ids.iter().filter(|id| self.clips.iter().any(|c| c.id == **id && c.is_text_shaped())).count();
        let merged = self.db.lock().unwrap().merge_clips(&ids).ok().flatten();
        let Some(new_id) = merged else {
            self.show_toast("Merge needs two or more text clips", true, cx);
            return;
        };
        self.chosen.clear();
        self.refresh(cx);
        self.select(new_id, cx);
        self.show_toast(&format!("Merged {texts} clips into one"), false, cx);
    }

    fn toggle_reveal(&mut self, id: i64, cx: &mut Context<Self>) {
        if !self.revealed.remove(&id) {
            if self.sharing {
                return self.show_toast("Can’t reveal while your screen is shared", true, cx);
            }
            self.revealed.insert(id);
        }
        cx.notify();
    }

    /// The GNOME extension's SetScreenSharing: secrets and codes are masked while it's on.
    #[cfg(target_os = "linux")]
    pub fn set_sharing(&mut self, on: bool, cx: &mut Context<Self>) {
        self.sharing = on;
        if on {
            self.revealed.clear();
        }
        clippy_platform::log(&format!("[screen] sharing {on}"));
        cx.notify();
    }

    pub fn toggle_incognito(&mut self, cx: &mut Context<Self>) {
        self.incognito.set_auto_disable_secs(self.settings.incognito_auto_disable_secs);
        self.incognito.toggle(now_ms());
        self.now = now_ms();
        #[cfg(target_os = "linux")]
        clippy_platform::pause_capture(self.incognito.is_active());
        cx.notify();
    }

    fn show_toast(&mut self, text: &str, warn: bool, cx: &mut Context<Self>) {
        self.next_toast += 1;
        let id = self.next_toast;
        self.toast = Some(Toast { id, text: text.into(), warn, pair: false });
        cx.notify();
        cx.spawn(async move |this, cx| {
            cx.background_executor().timer(Duration::from_millis(2400)).await;
            let _ = this.update(cx, |p, cx| {
                if p.toast.as_ref().is_some_and(|t| t.id == id) {
                    p.toast = None;
                    cx.notify();
                }
            });
        })
        .detach();
    }

    // ── Capture ──

    pub fn on_clipboard_event(&mut self, ev: ClipboardEvent, focused_app: Option<String>, cx: &mut Context<Self>) {
        if self.incognito.is_active() {
            return;
        }
        let new = {
            let db = self.db.lock().unwrap();
            let excluded = db.excluded_apps().unwrap_or_default();
            pipeline::handle(&db, &ev, focused_app.as_deref(), &excluded, self.settings.history_size)
        };
        if let Ok(Some(clip)) = new {
            self.added(clip.id, clip.content_type, cx);
        }
    }

    /// A new local clip: v0.4.2's order is sound, notification, panel, phone, then the preview.
    fn added(&mut self, id: i64, content_type: ContentType, cx: &mut Context<Self>) {
        let preview = self.db.lock().unwrap().summary_of(id).ok().flatten().map(|c| c.preview);
        self.captured(content_type, preview.as_deref().unwrap_or(""));
        self.refresh(cx);
        if self.index_of(id).is_some() {
            self.selected = Some(id);
            #[cfg(target_os = "linux")]
            clippy_platform::log(&format!("[panel] selected {id}"));
            cx.notify();
        }
        self.sync_local_clip(id, cx);
        self.ensure_preview(id, cx);
    }

    // ── Window ──

    pub fn is_visible(&self) -> bool {
        clippy_platform::is_window_visible(self.hwnd)
    }

    pub fn show(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        // While editing, the panel's chord and Show bring the editor forward.
        #[cfg(target_os = "linux")]
        if self.shot_window.is_some() {
            return self.focus_editor(cx);
        }
        #[cfg(windows)]
        {
            let fg = clippy_platform::foreground_window();
            if fg != self.hwnd {
                self.previous_window = fg;
            }
        }
        let position = crate::profile::dev_var("CLIPPY_DEV_POSITION").unwrap_or_else(|| self.settings.panel_position.clone());
        #[cfg(windows)]
        clippy_platform::show_panel(self.hwnd, &position);
        #[cfg(target_os = "linux")]
        {
            // What draws the panel, for tool/it/mem.sh: software rendering keeps its buffers in our memory.
            if std::env::var_os("CLIPPY_ISOLATED").is_some()
                && let Some(g) = window.gpu_specs()
            {
                clippy_platform::log(&format!("[gpu] {} ({} {}) software={}", g.device_name, g.driver_name, g.driver_info, g.is_software_emulated));
            }
            // At a cold start the shell can be busy: it gets 1 s to answer.
            let wait = if self.docked.is_none() { 1000 } else { 150 };
            clippy_platform::show_panel(self.hwnd, &position, window.scale_factor(), Duration::from_millis(wait));
        }
        self.now = now_ms();
        self.docked = Some(self.settings.panel_position.clone());
        self.revealed_for = None;
        self.alt_alone = false;
        let (alt, control, shift, platform) = clippy_platform::modifiers_held();
        self.held = gpui_kit::Modifiers { alt, control, shift, platform, ..Default::default() };
        self.refresh(cx);
        self.sync_placeholder(window, cx);
        self.search.update(cx, |s, cx| s.focus(window, cx));
        if !self.tips_checked {
            self.tips_checked = true;
            self.show_tip_if_due(cx);
        }
        // Screenshots without sending keys to the desktop: CLIPPY_DEV_OVERLAY opens one overlay.
        // The first show only, so using the panel afterwards is as usual.
        static SHOWN: std::sync::Once = std::sync::Once::new();
        let mut first = false;
        SHOWN.call_once(|| first = true);
        let v = if first { crate::profile::dev_var("CLIPPY_DEV_OVERLAY").ok_or(std::env::VarError::NotPresent) } else { Err(std::env::VarError::NotPresent) };
        match v.as_deref() {
            Ok("type") => self.open_type_menu(cx),
            Ok("palette") => self.open_palette(window, cx),
            Ok("context") => {
                if let Some(id) = self.selected {
                    self.open_context(id, (700.0, 120.0), cx);
                }
            }
            Ok("query") => self.set_query("capture", window, cx),
            Ok("pair") => self.open_pair(window, cx),
            Ok("pick") => self.pick_from_panel(window, cx),
            Ok("shot") => self.take_screenshot(true, window, cx),
            Ok("codes") | Ok("codes-add") | Ok("codes-import") | Ok("codes-manage") => {
                // Test codes for the dev profile: RFC 6238's published secret.
                if let Some(c) = self.cipher.clone() {
                    let db = self.db.lock().unwrap();
                    if clippy_core::codes::count(&db).unwrap_or(0) == 0 {
                        for uri in [
                            "otpauth://totp/GitHub:dev@example.com?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=GitHub",
                            "otpauth://totp/Example:test?secret=JBSWY3DPEHPK3PXP&issuer=Example&digits=8",
                            "otpauth://hotp/Bank:me?secret=JBSWY3DPEHPK3PXQ&issuer=Bank&counter=3",
                        ] {
                            let _ = clippy_core::codes::add_uri(&db, c.as_ref(), uri, now_ms());
                        }
                    }
                }
                self.tab = Tab::Codes;
                match v.as_deref() {
                    Ok("codes-add") => self.open_codes_screen(View::CodesAdd, false, window, cx),
                    Ok("codes-import") => self.open_codes_screen(View::CodesImport, false, window, cx),
                    Ok("codes-manage") => self.open_codes_screen(View::CodesManage, false, window, cx),
                    _ => {}
                }
            }
            Ok(v) if v.starts_with("settings") => {
                self.open_settings(window, cx);
                if let Some(section) = v.strip_prefix("settings:") {
                    let section = section.to_string();
                    self.update_settings(move |s| s.ui_settings_section = section.clone(), cx);
                }
            }
            Ok("edit") => {
                if let Some(c) = self.clips.iter().find(|c| c.content_type == ContentType::Text).cloned() {
                    self.open_edit(c.id, cx);
                }
            }
            Ok("colour") => {
                if !self.clips.iter().any(|c| c.content_type == ContentType::Color) {
                    let _ = self.db.lock().unwrap().insert_clip(ContentType::Color, b"#E95678", "text/plain", "#E95678", Some("Figma"), now_ms(), None, None);
                    self.refresh(cx);
                }
                if let Some(c) = self.clips.iter().find(|c| c.content_type == ContentType::Color).cloned() {
                    self.open_colour(c.id, cx);
                }
            }
            _ => {}
        }
    }

    /// Hides; overlays close and secrets mask again. `restore_focus` hands focus back.
    pub fn hide(&mut self, restore_focus: bool, cx: &mut Context<Self>) {
        self.revealed.clear();
        self.overlay = None;
        // State survives a hide; read by tool/it/panel.sh.
        #[cfg(target_os = "linux")]
        if self.is_visible() {
            let sel = self.selected.map(|s| s.to_string()).unwrap_or_default();
            clippy_platform::log(&format!("[panel] state q={} sel={sel}", self.search.read(cx).value()));
        }
        clippy_platform::hide_panel(self.hwnd, restore_focus.then_some(self.previous_window));
        self.release_images(cx);
        cx.notify();
    }

    /// Lets go of every decoded image and its texture, as 0.5 does on a hide: GPUI keeps both until
    /// it's told, even for a clip that is gone. The next show decodes what it draws.
    fn release_images(&mut self, cx: &mut Context<Self>) {
        let mut images = std::mem::take(&mut self.stale_images);
        images.extend(self.thumbnails.drain().filter_map(|(_, i)| i));
        images.extend(self.favicons.drain().filter_map(|(_, i)| i));
        if images.is_empty() {
            return;
        }
        let window = self.window;
        // After this update: a window being updated isn't among the app's.
        cx.defer(move |cx| {
            let _ = window.update(cx, |_, window, cx| {
                for i in images {
                    if let Some(drawn) = i.image.clone().get_render_image(window, cx) {
                        cx.drop_image(drawn, Some(window));
                    }
                    i.image.remove_asset(cx);
                }
            });
        });
    }

    pub fn toggle(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.is_visible() && window.is_window_active() {
            self.hide(true, cx);
        } else {
            self.show(window, cx);
        }
    }

    // ── Paste ──

    fn paste_text(&mut self, text: String, force_shift: bool, cx: &mut Context<Self>) {
        self.hide(true, cx);
        let control = self.control.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(80));
            let shift = force_shift || clippy_platform::should_force_shifted_paste(clippy_platform::focused_app().as_deref());
            let _ = clippy_platform::paste_text(&text, shift, &control);
        });
    }

    fn paste(&mut self, id: i64, cx: &mut Context<Self>) {
        self.paste_with(id, false, cx)
    }

    /// Pastes a clip; `force_shift` sends Ctrl+Shift+V whatever app has focus.
    fn paste_with(&mut self, id: i64, force_shift: bool, cx: &mut Context<Self>) {
        match self.payload_of(id) {
            Some(Payload::Text(text)) => self.paste_text(text, force_shift, cx),
            Some(p) => {
                self.hide(true, cx);
                self.deliver(p, force_shift);
            }
            None => self.show_toast("Couldn't paste it", true, cx),
        }
    }

    /// What a clip puts on the clipboard: its text, its image as PNG, or its file, written to a
    /// private folder so it pastes as a file (0.5 pasted a file's bytes as text, v0.4.2's quirk).
    fn payload_of(&self, id: i64) -> Option<Payload> {
        let (content, mime) = self.db.lock().unwrap().clip_payload(id).ok().flatten()?;
        if mime.starts_with("text/") {
            return Some(Payload::Text(String::from_utf8_lossy(&content).into_owned()));
        }
        let summary = self.db.lock().unwrap().summary_of(id).ok().flatten()?;
        if summary.content_type == ContentType::Image {
            return clippy_platform::to_png(&content).map(Payload::Image);
        }
        materialize(&summary, &content, "paste").map(|p| Payload::Files(vec![p]))
    }

    /// Off the UI thread: write the clipboard and press the chord in the app that has focus.
    fn deliver(&self, payload: Payload, force_shift: bool) {
        let control = self.control.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(80));
            let shift = force_shift || clippy_platform::should_force_shifted_paste(clippy_platform::focused_app().as_deref());
            let _ = match payload {
                Payload::Text(t) => clippy_platform::paste_text(&t, shift, &control),
                Payload::Image(png) => clippy_platform::paste_image(&png, shift, &control),
                Payload::Files(paths) => clippy_platform::paste_files(&paths, shift),
            };
        });
    }

    /// The paste-last hotkey: the newest clip, whatever it is, into the app in front.
    pub fn paste_last(&mut self, cx: &mut Context<Self>) {
        // Not while the editor is up: it would rewrite the clipboard under it.
        if self.shot_window.is_some() {
            return;
        }
        // From an open panel: hidden first, so the chord lands in the app behind it.
        if self.is_visible() {
            self.hide(true, cx);
        }
        let latest = self.db.lock().unwrap().latest_clip_id().ok().flatten();
        if let Some(p) = latest.and_then(|id| self.payload_of(id)) {
            self.deliver(p, false);
        }
    }

    fn paste_all(&mut self, cx: &mut Context<Self>) {
        let ids = self.chosen();
        let parts = self.db.lock().unwrap().texts_of(&ids).unwrap_or_default();
        if parts.is_empty() {
            self.show_toast("Nothing to paste: images and files can't be joined", true, cx);
            return;
        }
        self.chosen.clear();
        self.paste_text(parts.join("\n"), false, cx);
    }

    /// Ctrl Enter: onto the clipboard, nothing pressed, the panel left open. An image or file is
    /// Clippy's own write and never captured again.
    fn copy_only(&mut self, id: i64, cx: &mut Context<Self>) {
        let Some(payload) = self.payload_of(id) else { return self.show_toast("Couldn't copy it", true, cx) };
        let ok = match payload {
            Payload::Text(t) => clippy_platform::write_text(&t).is_ok(),
            Payload::Image(png) => {
                self.control.ignore_image(&png);
                clippy_platform::write_image(&png).is_ok()
            }
            Payload::Files(paths) => clippy_platform::write_files(&paths).is_ok(),
        };
        if ok {
            self.show_toast("Copied", false, cx);
        } else {
            self.show_toast("Couldn't copy it", true, cx);
        }
    }

    fn open(&mut self, id: i64, cx: &mut Context<Self>) {
        let Some(c) = self.clips.iter().find(|c| c.id == id).cloned() else { return };
        if c.content_type == ContentType::Link {
            // The whole link: a preview stops at 280 characters.
            let Some((content, _)) = self.db.lock().unwrap().clip_payload(id).ok().flatten() else { return };
            let url = String::from_utf8_lossy(&content).trim().to_string();
            let lower = url.to_ascii_lowercase();
            if lower.starts_with("http://") || lower.starts_with("https://") {
                cx.open_url(&url);
                self.hide(false, cx);
            } else {
                self.show_toast("Not a web link", true, cx);
            }
        } else if matches!(c.content_type, ContentType::Image | ContentType::File) {
            // Written to a private folder, then opened with its usual app.
            let content = self.db.lock().unwrap().clip_payload(id).ok().flatten().map(|(b, _)| b);
            let opened = content
                .and_then(|b| materialize(&c, &b, "open"))
                .is_some_and(|path| open_path(&path));
            if opened {
                self.hide(false, cx);
            } else {
                self.show_toast("Couldn't open it", true, cx);
            }
        }
    }

    fn start_edit(&mut self, id: i64, cx: &mut Context<Self>) {
        let Some(c) = self.clips.iter().find(|c| c.id == id).cloned() else { return };
        if c.content_type == ContentType::Color {
            return self.open_colour(id, cx);
        }
        if self.is_masked(&c) {
            return self.show_toast("Reveal it first with Ctrl U", true, cx);
        }
        if matches!(c.content_type, ContentType::Image | ContentType::File) {
            let name = if c.content_type == ContentType::Image { "image" } else { "file" };
            return self.show_toast(&format!("Edit isn't available for {name} clips"), true, cx);
        }
        self.open_edit(id, cx);
    }

    // ── Keys (keymap.dart): typing always searches; these act on the list ──

    fn on_modifiers(&mut self, ev: &ModifiersChangedEvent, window: &mut Window, cx: &mut Context<Self>) {
        if self.view == View::Settings {
            self.held = ev.modifiers;
            self.alt_alone = false;
            self.settings_modifiers(ev.modifiers, cx);
            return;
        }
        let m = ev.modifiers;
        let only_alt = m.alt && !m.control && !m.shift && !m.platform;
        let was_none = !self.held.alt && !self.held.control && !self.held.shift && !self.held.platform;
        self.held = m;
        if only_alt {
            // A tap counts only when Alt went down with nothing else held. Releasing an open
            // hotkey like Ctrl+Alt+V leaves Alt alone for a moment; that mustn't switch tabs.
            self.alt_alone = was_none;
        } else if !m.alt && self.alt_alone {
            self.alt_alone = false;
            let next = match self.tab {
                Tab::All => Tab::Favourites,
                Tab::Favourites => Tab::All,
                Tab::Codes => Tab::All,
            };
            self.set_tab(next, window, cx);
        } else {
            self.alt_alone = false;
        }
    }

    fn on_key(&mut self, ev: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) {
        self.alt_alone = false;
        if let Some(handled) = self.overlay_key(ev, window, cx) {
            if handled {
                cx.stop_propagation();
                window.prevent_default();
            }
            return;
        }
        if self.view == View::Settings {
            if self.settings_key(ev, window, cx) {
                cx.stop_propagation();
                window.prevent_default();
            }
            return;
        }
        if self.view == View::Pair {
            if self.pair_key(ev, window, cx) {
                cx.stop_propagation();
                window.prevent_default();
            }
            return;
        }
        if matches!(self.view, View::CodesAdd | View::CodesImport | View::CodesManage) {
            let handled = match self.view {
                View::CodesImport => self.import_key(ev, window, cx),
                View::CodesManage => self.manage_key(ev, window, cx),
                _ => self.codes_screen_key(ev, window, cx),
            };
            if handled {
                cx.stop_propagation();
                window.prevent_default();
            }
            return;
        }
        if self.tab == Tab::Codes && self.view == View::List {
            match self.codes_key(ev, window, cx) {
                Some(handled) => {
                    if handled {
                        cx.stop_propagation();
                        window.prevent_default();
                    }
                    return;
                }
                // Esc and Backspace act as on clips; the rest type into the search field.
                None if !matches!(ev.keystroke.key.as_str(), "escape") => return,
                None => {}
            }
        }
        let ks = &ev.keystroke;
        let m = ks.modifiers;
        let key = ks.key.as_str();
        let (ctrl, shift) = (m.control, m.shift);
        let target = self.key_target(cx);
        let mut handled = true;
        match key {
            "escape" => {
                if self.view == View::Edit {
                    self.end_edit(window, cx);
                } else if self.view == View::Colour {
                    self.close_colour(cx);
                } else if self.view != View::List {
                    self.view = View::List;
                    cx.notify();
                } else if self.multi() {
                    self.chosen.clear();
                    cx.notify();
                } else if !self.query.is_empty() || self.type_token.is_some() || self.date_token.is_some() {
                    self.type_token = None;
                    self.date_token = None;
                    self.set_query("", window, cx);
                    self.refresh(cx);
                    self.sync_placeholder(window, cx);
                } else if self.tab == Tab::Codes {
                    self.set_tab(Tab::All, window, cx);
                } else {
                    self.hide(true, cx);
                }
            }
            _ if self.view == View::Edit => handled = self.edit_key(key, ctrl, ev.is_held, window, cx),
            _ if self.view == View::Colour => handled = self.colour_key(ev, window, cx),
            _ if self.view != View::List => handled = false,
            "left" | "up" if shift && !ctrl && !m.alt => self.extend(-1, cx),
            "right" | "down" if shift && !ctrl && !m.alt => self.extend(1, cx),
            "left" | "up" if !ctrl && !m.alt => self.move_by(-1, cx),
            "right" | "down" if !ctrl && !m.alt => self.move_by(1, cx),
            "enter" if ev.is_held => {}
            "enter" if ctrl => {
                if let Some(c) = target {
                    self.copy_only(c.id, cx);
                }
            }
            "enter" => {
                if self.multi() {
                    self.paste_all(cx);
                } else if let Some(c) = target
                    && !(shift && !c.is_text_shaped())
                {
                    self.paste(c.id, cx);
                }
            }
            k if ctrl && !shift && k.len() == 1 && ('1'..='9').contains(&k.chars().next().unwrap()) => {
                let n = k.parse::<usize>().unwrap();
                if let Some(c) = self.clips.get(n - 1).cloned() {
                    self.paste(c.id, cx);
                }
            }
            "s" if ctrl && shift => {
                if self.multi() {
                    self.send_chosen(cx);
                } else if let Some(c) = target {
                    self.send_to_phone(c.id, None, cx);
                }
            }
            "s" if ctrl => {
                if let Some(c) = target {
                    self.toggle_favourite(c.id, cx);
                }
            }
            "p" if ctrl && shift => {
                if let Some(c) = target {
                    self.toggle_pin(c.id, cx);
                }
            }
            "p" if ctrl => self.open_type_menu(cx),
            "e" if ctrl && !shift => {
                if let Some(c) = target {
                    self.start_edit(c.id, cx);
                }
            }
            "o" if ctrl && !shift => {
                if let Some(c) = target.filter(|c| matches!(c.content_type, ContentType::Link | ContentType::Image | ContentType::File)) {
                    self.open(c.id, cx);
                }
            }
            "m" if ctrl && self.multi() => self.merge_chosen(cx),
            "k" if ctrl => self.open_palette(window, cx),
            "," if ctrl => self.open_settings(window, cx),
            "u" if ctrl => {
                if let Some(c) = target
                    && self.is_secret(&c)
                {
                    self.toggle_reveal(c.id, cx);
                }
            }
            "i" if ctrl && shift => self.toggle_incognito(cx),
            "delete" if ev.is_held => {}
            "delete" if self.search.read(cx).cursor() >= self.query.len() => {
                if self.multi() {
                    self.delete_chosen(cx);
                } else if let Some(c) = target {
                    self.delete(c.id, shift, cx);
                }
            }
            "backspace" if self.query.is_empty() && (self.type_token.is_some() || self.date_token.is_some()) => {
                if self.date_token.is_some() {
                    self.set_date(None, window, cx);
                } else {
                    self.set_type(None, window, cx);
                }
            }
            "space" if !ctrl && self.query.is_empty() && self.type_token.is_none() && target.as_ref().is_some_and(|c| c.content_type == ContentType::Color) => {
                if let Some(c) = target {
                    self.open_colour(c.id, cx)
                }
            }
            "space" if ctrl && target.as_ref().is_some_and(|c| c.content_type == ContentType::Color) => {
                if let Some(c) = target {
                    self.open_colour(c.id, cx)
                }
            }
            _ if ks.key_char.as_deref() == Some("?") && self.query.is_empty() && self.type_token.is_none() => {
                self.open_sheet(cx)
            }
            _ => handled = false,
        }
        if handled {
            cx.stop_propagation();
            window.prevent_default();
        }
    }

    /// Which keys the search field leaves to the panel (see `free_keys`): in Codes, and while the
    /// filter menu is open, only the arrows.
    fn search_context(&self, cx: &App) -> &'static str {
        let clips = self.tab != Tab::Codes && !matches!(self.overlay, Some(overlays::Overlay::TypeMenu { .. }));
        match clips {
            true if self.search.read(cx).cursor() >= self.query.len() => "ClippySearch ClippyClips ClippyClipsEnd",
            true => "ClippySearch ClippyClips",
            false => "ClippySearch",
        }
    }

    // ── Rendering ──

    fn render_header(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let _ = window;
        let token = |label: &str, value: &str, id: &'static str, on_remove: Box<dyn Fn(&ClickEvent, &mut Window, &mut App)>, t: &Theme| {
            let (fg, t3) = (t.fg, t.ink(t.t3));
            div()
                .h(px(28.0))
                .flex()
                .flex_none()
                .items_center()
                .gap(px(6.0))
                .pl(px(9.0))
                .pr(px(6.0))
                .rounded(px(4.0))
                .bg(t.ink(0.12))
                .child(sans(14.0, W4, t3).child(label.to_string()))
                .child(sans(14.0, W5, fg).child(value.to_string()))
                .child(
                    div()
                        .id(id)
                        .group(id)
                        .cursor_pointer()
                        .on_click(on_remove)
                        .child(glyph("x", 12.0, t3).group_hover(id, move |s| s.text_color(fg))),
                )
        };
        let mut search_row: Vec<AnyElement> = vec![glyph("search", 20.0, t.ink(t.t3)).into_any_element(), div().w(px(14.0)).into_any_element()];
        if let Some(tt) = self.type_token {
            search_row.push(
                token("type", type_name(tt), "token-type", Box::new(cx.listener(|p, _: &ClickEvent, w, cx| p.set_type(None, w, cx))), &t)
                    .into_any_element(),
            );
            search_row.push(div().w(px(12.0)).into_any_element());
        }
        if let Some(d) = self.date_token {
            search_row.push(
                token("date", d.label(), "token-date", Box::new(cx.listener(|p, _: &ClickEvent, w, cx| p.set_date(None, w, cx))), &t)
                    .into_any_element(),
            );
            search_row.push(div().w(px(12.0)).into_any_element());
        }
        search_row.push(
            div()
                .flex_1()
                .min_w_0()
                .font_family(SANS)
                .text_size(px(20.0))
                .text_color(t.fg)
                .key_context(self.search_context(cx))
                .child(crate::ui::field(&self.search, 20.0))
                .into_any_element(),
        );

        let vertical = self.layout() == layouts::Layout::Vertical;
        let tab_h = if vertical { 44.0 } else { 56.0 };
        let tab = |label: &'static str, which: Tab, p: &Panel, cx: &mut Context<Self>| {
            let sel = p.tab == which;
            let (fg, t2, ring) = (t.fg, t.ink(t.t2), t.ring);
            div()
                .id(label)
                .role(gpui_kit::Role::Tab)
                .aria_label(label)
                .aria_selected(sel)
                .h(px(tab_h))
                .relative()
                .flex()
                .items_center()
                .cursor_pointer()
                .on_click(cx.listener(move |p, _: &ClickEvent, w, cx| p.set_tab(which, w, cx)))
                .child(sans(14.0, if sel { W5 } else { W4 }, if sel { fg } else { t2 }).hover(move |s| s.text_color(fg)).child(label))
                .when(sel, |d| d.child(div().absolute().left_0().right_0().bottom_0().h(px(2.0)).bg(ring)))
        };
        let incognito_el: AnyElement = if self.incognito.is_active() {
            let warn = t.warn;
            div()
                .id("incognito-pill")
                .h(px(32.0))
                .px(px(10.0))
                .flex()
                .items_center()
                .gap(px(6.0))
                .rounded(px(4.0))
                .bg(alpha(warn, 0.16))
                .hover(move |s| s.bg(alpha(warn, 0.24)))
                .cursor_pointer()
                .on_click(cx.listener(|p, _: &ClickEvent, _, cx| p.toggle_incognito(cx)))
                .tooltip(tip("Resume capture", "Ctrl Shift I"))
                .child(glyph("incog", 16.0, t.warnt))
                .child(sans(13.0, W4, t.warnt).child("Incognito"))
                .into_any_element()
        } else {
            icon_btn("btn-incognito", "incog", false, 32.0, 32.0, 4.0, 16.0, cx.listener(|p, _: &ClickEvent, _, cx| p.toggle_incognito(cx)), cx)
                .aria_label("Incognito")
                .tooltip(tip("Incognito", "Ctrl Shift I"))
                .into_any_element()
        };
        let settings_el = icon_btn(
            "btn-settings",
            "settings",
            false,
            32.0,
            32.0,
            4.0,
            16.0,
            cx.listener(|p, _: &ClickEvent, w, cx| {
                if p.view == View::Settings {
                    p.close_settings(w, cx)
                } else {
                    p.open_settings(w, cx)
                }
            }),
            cx,
        )
        .aria_label("Settings")
        .tooltip(tip("Settings", "Ctrl ,"));
        if vertical {
            // Docked: the search on one 44 h row, the tabs and icons on the next.
            return div()
                .flex_none()
                .pt(px(10.0))
                .pl(px(16.0))
                .pr(px(12.0))
                .flex()
                .flex_col()
                .child(div().h(px(44.0)).flex().items_center().children(search_row))
                .child(
                    div()
                        .h(px(44.0))
                        .flex()
                        .items_center()
                        .child(tab("All", Tab::All, self, cx))
                        .child(div().w(px(22.0)))
                        .child(tab("Favourites", Tab::Favourites, self, cx))
                        .when(self.cipher.is_some(), |d| d.child(div().w(px(22.0))).child(tab("Codes", Tab::Codes, self, cx)))
                        .child(div().flex_1())
                        .child(incognito_el)
                        .child(settings_el),
                )
                .into_any_element();
        }
        div()
            .h(px(56.0))
            .flex_none()
            .flex()
            .items_center()
            .pl(px(20.0))
            .pr(px(12.0))
            .children(search_row)
            .child(div().w(px(12.0)))
            .child(tab("All", Tab::All, self, cx))
            .child(div().w(px(22.0)))
            .child(tab("Favourites", Tab::Favourites, self, cx))
            .when(self.cipher.is_some(), |d| d.child(div().w(px(22.0))).child(tab("Codes", Tab::Codes, self, cx)))
            .child(div().w(px(1.0)).h(px(20.0)).mx(px(18.0)).bg(t.ink(t.hl)))
            .child(incognito_el)
            .child(settings_el)
            .into_any_element()
    }

    fn render_banner(&self, cx: &mut Context<Self>) -> Option<AnyElement> {
        let state = self.incognito.state();
        if !state.on || self.view == View::Edit {
            return None;
        }
        let t = theme(cx).clone();
        let left = state.ends_at.map(|end| ((end - self.now) as f64 / 1000.0).round().max(0.0) as i64);
        let resume_bg = (t.ink(0.08), t.ink(0.12));
        let resume = div()
            .id("resume-capture")
            .flex_none()
            .h(px(28.0))
            .px(px(10.0))
            .flex()
            .items_center()
            .gap(px(6.0))
            .rounded(px(4.0))
            .bg(resume_bg.0)
            .hover(move |s| s.bg(resume_bg.1))
            .cursor_pointer()
            .on_click(cx.listener(|p, _: &ClickEvent, _, cx| p.toggle_incognito(cx)))
            .child(sans(13.0, W4, t.fg).child("Resume capture"))
            .child(sans(12.0, W4, t.ink(t.t3)).child("Ctrl Shift I"));
        let incognito = sans(13.0, W5, t.warnt).child("Incognito");
        let message = sans(13.0, W4, t.ink(t.t2)).child("Clippy isn’t saving or syncing new copies.");
        let left = left.map(|s| sans(13.0, W4, t.ink(t.t3)).flex_none().child(format!("Resumes in {}:{:02}", s / 60, s % 60)));
        if self.layout() == layouts::Layout::Vertical {
            return Some(
                div()
                    .flex_none()
                    .flex()
                    .flex_col()
                    .gap(px(8.0))
                    .pl(px(16.0))
                    .pr(px(12.0))
                    .py(px(10.0))
                    .border_b_1()
                    .border_color(t.ink(t.hl))
                    .child(div().flex().items_center().gap(px(10.0)).child(state_dot(Dot::Warn, cx)).child(incognito).child(div().flex_1()).children(left))
                    .child(div().flex().items_center().gap(px(12.0)).child(message.flex_1().min_w_0().line_clamp(2)).child(resume))
                    .into_any_element(),
            );
        }
        Some(
            div()
                .h(px(40.0))
                .flex_none()
                .flex()
                .items_center()
                .px(px(16.0))
                .border_b_1()
                .border_color(t.ink(t.hl))
                .child(state_dot(Dot::Warn, cx))
                .child(div().w(px(10.0)))
                .child(incognito)
                .child(div().w(px(10.0)))
                .child(
                    div()
                        .flex_1()
                        .min_w_0()
                        .flex()
                        .items_center()
                        .child(message.truncate())
                        .when_some(left, |d, left| d.child(div().w(px(10.0))).child(left)),
                )
                .child(div().w(px(12.0)))
                .child(resume)
                .into_any_element(),
        )
    }

    fn thumbnail(&mut self, c: &ClipDto) -> Option<LoadedImage> {
        if c.content_type != ContentType::Image {
            return None;
        }
        let db = self.db.clone();
        self.thumbnails
            .entry(c.id)
            .or_insert_with(|| decode(db.lock().unwrap().thumbnail(c.id).ok().flatten()?))
            .clone()
    }

    fn favicon(&mut self, c: &ClipDto) -> Option<LoadedImage> {
        if c.content_type != ContentType::Link || !c.has_favicon {
            return None;
        }
        let db = self.db.clone();
        self.favicons.entry(c.id).or_insert_with(|| decode(db.lock().unwrap().favicon(c.id).ok().flatten()?)).clone()
    }

    fn hover_bar(&mut self, c: &ClipDto, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let id = c.id;
        let btn = |name: &str, key: &str, label: String, keys: &'static str, active: bool, f: Box<dyn Fn(&ClickEvent, &mut Window, &mut App)>, cx: &App| {
            icon_btn(gpui_kit::ElementId::Name(format!("hb-{key}-{id}").into()), name, active, 24.0, 22.0, 3.0, 12.0, move |e, w, a| f(e, w, a), cx)
                .aria_label(label.clone())
                .tooltip(tip(label, keys))
                .into_any_element()
        };
        let secret = self.is_secret(c);
        let mut items = Vec::new();
        if !secret {
            items.push(btn("phone", "send", self.send_label(c), "Ctrl Shift S", false, Box::new(cx.listener(move |p, _: &ClickEvent, _, cx| {
                cx.stop_propagation();
                p.send_to_phone(id, None, cx)
            })), cx));
        }
        items.push(btn("star", "fav", if c.is_favorite { "Remove from favourites" } else { "Favourite" }.into(), "Ctrl S", c.is_favorite, Box::new(cx.listener(move |p, _: &ClickEvent, _, cx| {
            cx.stop_propagation();
            p.toggle_favourite(id, cx)
        })), cx));
        items.push(btn("pin", "pin", if c.is_pinned { "Unpin" } else { "Pin to front" }.into(), "Ctrl Shift P", c.is_pinned, Box::new(cx.listener(move |p, _: &ClickEvent, _, cx| {
            cx.stop_propagation();
            p.toggle_pin(id, cx)
        })), cx));
        if matches!(c.content_type, ContentType::Text | ContentType::Code | ContentType::Link) {
            items.push(btn("edit", "edit", "Edit".into(), "Ctrl E", false, Box::new(cx.listener(move |p, _: &ClickEvent, _, cx| {
                cx.stop_propagation();
                p.start_edit(id, cx)
            })), cx));
        }
        items.push(btn("trash", "del", "Delete".into(), "Del", false, Box::new(cx.listener(move |p, _: &ClickEvent, _, cx| {
            cx.stop_propagation();
            p.delete(id, false, cx)
        })), cx));
        hover_bar_shell(&t).children(items).into_any_element()
    }

    fn strip_hairline(height: f32, t: &Theme) -> AnyElement {
        div().w(px(1.0)).h(px(height - 56.0)).mx(px(4.0)).my(px(28.0)).flex_none().bg(t.ink(t.hl)).into_any_element()
    }

    fn render_strip(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let panel_width = f32::from(window.viewport_size().width);
        let density = Density::parse(&self.settings.density);
        let multi = self.multi();
        let stage_index = if multi { None } else { self.selected.and_then(|id| self.index_of(id)) };
        let paused = self.incognito.is_active();
        let height = if paused { 232.0 } else { CARD_HEIGHT };
        let layout = StripLayout::compute(&self.clips, stage_index, panel_width, density);
        // Keep the selection in view, scrolling as little as possible.
        if self.revealed_for != self.selected
            && let Some(i) = self.selected.and_then(|id| self.index_of(id))
        {
            let offset = -f32::from(self.scroll.offset().x);
            let to = layout.reveal(i, panel_width, offset);
            if (to - offset).abs() > 0.5 {
                self.scroll.set_offset(point(px(-to), px(0.0)));
            }
            self.revealed_for = self.selected;
        }
        let extent = layout.extent;
        let offset = -f32::from(self.scroll.offset().x);
        let max = (extent - panel_width).max(0.0);
        let view = offset.clamp(0.0, max);
        if self.pointer_on.and_then(|id| self.index_of(id)).is_some_and(|i| !near(layout.lefts[i], layout.widths[i], view, panel_width)) {
            self.pointer_on = None;
        }
        let chosen = self.chosen();
        let clips = self.clips.clone();
        let query = self.query.clone();
        let mut items: Vec<AnyElement> = Vec::with_capacity(clips.len() * 2);
        for (i, c) in clips.iter().enumerate() {
            let width = layout.widths[i];
            if !near(layout.lefts[i], width, view, panel_width) {
                items.push(div().w(px(width)).flex_none().into_any_element());
                if Some(i) == layout.hairline_after {
                    items.push(Self::strip_hairline(height, &t));
                }
                continue;
            }
            let masked = self.is_masked(c);
            let order = chosen.iter().position(|&x| x == c.id).map(|p| p + 1);
            let thumb = self.thumbnail(c);
            let item: AnyElement = if Some(i) == stage_index {
                let image_size = if c.content_type == ContentType::Image { self.db.lock().unwrap().image_size(c.id) } else { None };
                let s = StageInput { clip: c, query: &query, height, now: self.now, masked, thumbnail: thumb, image_size };
                let actions = self.stage_actions(c, cx);
                let bar = self.hover_bar(c, cx);
                div()
                    .relative()
                    .flex_none()
                    .group("stage")
                    .child(stage(&s, width, actions, &t))
                    .when(t.stagering.a > 0.0, |d| d.child(chosen_ring(t.stagering, 8.0)))
                    .child(div().absolute().right(px(8.0)).bottom(px(8.0)).invisible().group_hover("stage", |s| s.visible()).child(bar))
                    .into_any_element()
            } else {
                let favicon = self.favicon(c);
                let b = BodyInput { clip: c, query: &query, width, height: height - BAND_HEIGHT, emoji_size: 72.0, masked, thumbnail: thumb, favicon };
                let hint = (i < 9 && self.pointer_on != Some(c.id)).then_some(i + 1);
                let group: gpui_kit::SharedString = format!("card-{}", c.id).into();
                let show_bar = !multi && order.is_none();
                let bar = if show_bar { Some(self.hover_bar(c, cx)) } else { None };
                let band_el = band(c, hint, self.now, BAND_HEIGHT, None, &t);
                div()
                    .relative()
                    .flex_none()
                    .w(px(width))
                    .h(px(height))
                    .group(group.clone())
                    .child(card_shell(group.clone(), band_el, body(&b, &t), &t))
                    .when(order.is_some(), |d| d.child(chosen_ring(t.ring, 8.0)))
                    .when_some(bar, |d, bar| {
                        d.child(div().absolute().right(px(8.0)).bottom(px(8.0)).invisible().group_hover(group.clone(), |s| s.visible()).child(bar))
                    })
                    .when_some(order, |d, n| d.child(order_badge(n, &t)))
                    .into_any_element()
            };
            let id = c.id;
            items.push(
                div()
                    .id(("clip", id as usize))
                    .role(gpui_kit::Role::ListItem)
                    .aria_label(self.spoken(id))
                    .aria_selected(self.selected == Some(id))
                    .flex_none()
                    .on_hover(cx.listener(move |p, over: &bool, _, cx| p.pointer(id, *over, cx)))
                    .on_click(cx.listener(move |p, ev: &ClickEvent, _, cx| {
                        let m = ev.modifiers();
                        p.click_clip(id, m.control || m.platform, m.shift, cx);
                    }))
                    .on_mouse_down(
                        gpui_kit::MouseButton::Right,
                        cx.listener(move |p, ev: &gpui_kit::MouseDownEvent, _, cx| {
                            cx.stop_propagation();
                            p.open_context(id, (f32::from(ev.position.x), f32::from(ev.position.y)), cx);
                        }),
                    )
                    .child(item)
                    .into_any_element(),
            );
            if Some(i) == layout.hairline_after {
                items.push(Self::strip_hairline(height, &t));
            }
        }
        let thumb_el = Self::strip_thumb(offset, max, panel_width, &t);
        let scroll = self.scroll.clone();
        div()
            .relative()
            .size_full()
            .child(
                div()
                    .id("strip")
                    .size_full()
                    .flex()
                    .items_start()
                    .gap(px(CARD_GAP))
                    .pl(px(STRIP_PAD))
                    .pr(px(STRIP_PAD))
                    .pt(px(4.0))
                    .pb(px(12.0))
                    .overflow_x_scroll()
                    .track_scroll(&self.scroll)
                    // The vertical wheel scrolls sideways at 2×.
                    .on_scroll(cx.listener(move |_p, ev: &ScrollEvent, window, cx| {
                        let d = ev.delta.pixel_delta(window.line_height());
                        if f32::from(d.x) == 0.0 && f32::from(d.y) != 0.0 {
                            let cur = scroll.offset();
                            let next = (f32::from(cur.x) + f32::from(d.y) * 2.0).clamp(-max, 0.0);
                            scroll.set_offset(point(px(next), cur.y));
                            cx.notify();
                        }
                    }))
                    .children(items),
            )
            .children(thumb_el)
            .into_any_element()
    }

    fn pointer(&mut self, id: i64, over: bool, cx: &mut Context<Self>) {
        let now = if over { Some(id) } else { self.pointer_on.filter(|&at| at != id) };
        if self.pointer_on != now {
            self.pointer_on = now;
            cx.notify();
        }
    }

    /// The 3 px thumb under cards that scroll sideways, while they overflow the panel by `max`.
    fn strip_thumb(offset: f32, max: f32, panel_width: f32, t: &Theme) -> Option<Div> {
        let width = (panel_width * 0.24).round();
        let track = (panel_width - 24.0 - width).max(0.0);
        (max > 0.0).then(|| {
            div()
                .absolute()
                .bottom(px(3.0))
                .left(px(12.0 + track * (offset / max).clamp(0.0, 1.0)))
                .w(px(width))
                .h(px(3.0))
                .rounded(px(2.0))
                .bg(t.ink(0.28))
        })
    }

    fn stage_actions(&mut self, c: &ClipDto, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let id = c.id;
        let secret = self.is_secret(c);
        let (label, keys) = if secret {
            (if self.revealed.contains(&id) { "Hide" } else { "Reveal" }, "Ctrl U")
        } else {
            secondary_for(c.content_type)
        };
        let ink = t.stagefg;
        let hover = alpha(ink, 0.06);
        let ctype = c.content_type;
        let paste = primary_btn(
            ("stage-paste", id as usize),
            "Paste",
            "↵",
            30.0,
            Some((t.stagebtn, t.stagebtnfg)),
            cx.listener(move |p, _: &ClickEvent, _, cx| {
                cx.stop_propagation();
                p.paste(id, cx)
            }),
            cx,
        );
        let secondary = div()
            .id(("stage-secondary", id as usize))
            .cursor_pointer()
            .rounded(px(4.0))
            .hover(move |s| s.bg(hover))
            .on_click(cx.listener(move |p, _: &ClickEvent, _, cx| {
                cx.stop_propagation();
                if secret {
                    return p.toggle_reveal(id, cx);
                }
                match ctype {
                    ContentType::Link | ContentType::Image | ContentType::File => p.open(id, cx),
                    ContentType::Text | ContentType::Code => p.start_edit(id, cx),
                    ContentType::Color => p.open_colour(id, cx),
                    ContentType::Emoji => p.copy_only(id, cx),
                }
            }))
            .child(stage_btn(label, keys, &t));
        let send_label = self.send_label(c);
        let send = (!secret).then(|| {
            div()
                .id(("stage-send", id as usize))
                .cursor_pointer()
                .rounded(px(4.0))
                .hover(move |s| s.bg(hover))
                .on_click(cx.listener(move |p, _: &ClickEvent, _, cx| {
                    cx.stop_propagation();
                    p.send_to_phone(id, None, cx)
                }))
                .child(stage_btn(&send_label, "Ctrl Shift S", &t))
        });
        // Paste keeps its width; the secondary and Send share what's left (2:3) and truncate.
        div()
            .flex()
            .flex_none()
            .items_center()
            .gap(px(4.0))
            .min_w_0()
            .overflow_hidden()
            .child(paste)
            .child(
                // Flutter's Flexible 2 and 3: each takes at most its share of what Paste leaves
                // and ellipsizes its label, keeping its keys.
                div()
                    .flex_1()
                    .min_w_0()
                    .flex()
                    .items_center()
                    .gap(px(4.0))
                    .child(secondary.flex().min_w_0().max_w(relative(0.4)))
                    .children(send.map(|s| s.flex().min_w_0().max_w(relative(0.6)))),
            )
            .into_any_element()
    }

    fn render_empty(&mut self, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let (title, text, button): (String, String, Option<(&str, &str, u8)>) = if !self.query.is_empty() {
            let body = match (self.type_token, self.date_token) {
                (None, None) => "Try a shorter word.".to_string(),
                (Some(tt), None) => format!("Try a shorter word, or remove the {} filter.", type_name(tt)),
                (None, Some(_)) => "Try a shorter word, or remove the date filter.".into(),
                _ => "Try a shorter word, or remove a filter.".into(),
            };
            (format!("No matches for “{}”", self.query), body, Some(("Clear search", "Esc", 0)))
        } else if self.tab == Tab::Favourites {
            ("No favourites yet".into(), "Select a clip and press Ctrl S to keep it here.".into(), Some(("Show all clips", "Alt", 1)))
        } else if let Some(d) = self.date_token {
            let when = match d {
                DateToken::Today => "from today",
                DateToken::Yesterday => "from yesterday",
                DateToken::Week => "in the last 7 days",
                DateToken::Month => "in the last 30 days",
            };
            let what = self.type_token.map_or("Nothing".to_string(), |tt| format!("No {}", plural(tt)));
            (format!("{what} {when}"), "Try a longer stretch of time, or remove the date filter.".into(), Some(("Remove the date filter", "Backspace", 2)))
        } else if let Some(tt) = self.type_token {
            (format!("No {} yet", plural(tt)), "Copy one and it appears here.".into(), Some(("Remove the filter", "Backspace", 3)))
        } else {
            (
                "Nothing copied yet".into(),
                format!(
                    "Copy anything, whether text, a link or a screenshot, and it appears here. Open Clippy any time with {}.",
                    self.settings.hotkey_panel.replace('+', " ")
                ),
                Some(("Pair a phone", "to sync clips both ways", 4)),
            )
        };
        let (bg, hover) = (t.ink(0.08), t.ink(0.12));
        let button_el = button.map(|(label, keys, which)| {
            let label = if which == 3 { format!("Remove the {} filter", self.type_token.map(type_name).unwrap_or("")) } else { label.to_string() };
            div()
                .id("empty-action")
                .mt(px(16.0))
                .h(px(28.0))
                .px(px(12.0))
                .flex()
                .items_center()
                .gap(px(8.0))
                .rounded(px(4.0))
                .bg(bg)
                .hover(move |s| s.bg(hover))
                .cursor_pointer()
                .on_click(cx.listener(move |p, _: &ClickEvent, w, cx| match which {
                    0 => p.set_query("", w, cx),
                    1 => p.set_tab(Tab::All, w, cx),
                    2 => p.set_date(None, w, cx),
                    3 => p.set_type(None, w, cx),
                    _ => p.open_pair(w, cx),
                }))
                .child(sans(13.0, W4, t.fg).child(label))
                .child(sans(12.0, W4, t.ink(t.t3)).child(keys.to_string()))
        });
        div()
            .size_full()
            .flex()
            .flex_col()
            .items_center()
            .justify_center()
            .px(px(24.0))
            .child(sans(18.0, W6, t.fg).text_center().child(title))
            .child(div().h(px(8.0)))
            .child(sans(14.0, W4, t.ink(t.t2)).line_height(px(21.0)).max_w(px(520.0)).text_center().child(text))
            .children(button_el)
            .into_any_element()
    }

    fn render_footer(&mut self, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        // Only Cards has the stage; elsewhere the footer carries the selected clip's actions.
        let vertical = self.layout() == layouts::Layout::Vertical;
        let colour = self.view == View::Colour;
        let stage_showing = self.layout() == layouts::Layout::Cards && !self.multi() && self.selected_clip().is_some();
        let selected = if self.multi() { None } else { self.selected_clip().cloned() };
        let caption = self.render_caption(cx);
        let actions: Vec<(&str, &str)> = if self.view == View::Edit {
            // The editor carries its own buttons.
            vec![]
        } else if colour {
            vec![("Paste", "↵"), ("Copy HEX", "1"), ("Actions", "Ctrl K")]
        } else if stage_showing {
            vec![("Actions", "Ctrl K"), ("Shortcuts", "?")]
        } else if let Some(c) = selected {
            let second = if self.is_secret(&c) {
                (if self.revealed.contains(&c.id) { "Hide" } else { "Reveal" }, "Ctrl U")
            } else {
                secondary_for(c.content_type)
            };
            vec![("Paste", "↵"), second, ("Actions", "Ctrl K")]
        } else {
            vec![]
        };
        if vertical {
            // The column's footer: 64 h, the caption over the actions.
            return div()
                .h(px(64.0))
                .flex_none()
                .flex()
                .flex_col()
                .justify_center()
                .px(px(16.0))
                .border_t_1()
                .border_color(t.ink(t.hl))
                .child(caption)
                .child(div().h(px(8.0)))
                .child(div().flex().children(actions.into_iter().enumerate().map(|(i, (l, k))| {
                    div().when(i > 0, |d| d.ml(px(18.0))).child(key_hint(l, k, (!stage_showing || colour) && i == 0, cx))
                })))
                .into_any_element();
        }
        div()
            .h(px(36.0))
            .flex_none()
            .flex()
            .items_center()
            .px(px(16.0))
            .border_t_1()
            .border_color(t.ink(t.hl))
            .child(caption)
            .child(div().flex_1())
            .children(actions.into_iter().enumerate().map(|(i, (l, k))| {
                div().when(i > 0, |d| d.ml(px(20.0))).child(key_hint(l, k, (!stage_showing || colour) && i == 0, cx))
            }))
            .into_any_element()
    }

    fn render_multi_footer(&mut self, cx: &mut Context<Self>) -> AnyElement {
        let t = theme(cx).clone();
        let n = self.chosen().len();
        let vertical = self.layout() == layouts::Layout::Vertical;
        let action = |id: &'static str, label: &'static str, keys: &str, f: Box<dyn Fn(&ClickEvent, &mut Window, &mut App)>| {
            let (fg, t2, t3) = (t.fg, t.ink(t.t2), t.ink(t.t3));
            div()
                .id(id)
                .group(id)
                .flex()
                .items_baseline()
                .gap(px(6.0))
                .cursor_pointer()
                .on_click(f)
                .child(sans(12.0, W4, t2).group_hover(id, move |s| s.text_color(fg)).child(label))
                .child(sans(12.0, W4, t3).child(keys.to_string()))
        };
        let send = action("multi-send", "Send to phone", "Ctrl Shift S", Box::new(cx.listener(|p, _: &ClickEvent, _, cx| p.send_chosen(cx))));
        let merge_label = if vertical { "Merge" } else { "Merge into a new clip" };
        let merge = action("multi-merge", merge_label, "Ctrl M", Box::new(cx.listener(|p, _: &ClickEvent, _, cx| p.merge_chosen(cx))));
        let delete = action("multi-delete", "Delete", "Del · keeps pinned and favourites", Box::new(cx.listener(|p, _: &ClickEvent, _, cx| p.delete_chosen(cx))));
        let clear = action("multi-clear", "Clear", "Esc", Box::new(cx.listener(|p, _: &ClickEvent, _, cx| {
            p.chosen.clear();
            cx.notify();
        })));
        let paste = primary_btn("multi-paste", "Paste all in order", "↵", 26.0, None, cx.listener(|p, _: &ClickEvent, _, cx| p.paste_all(cx)), cx);
        let count = sans(13.0, W5, t.fg).flex_none().child(format!("{n} selected"));
        let order = sans(12.0, W4, t.ink(t.t3)).min_w_0().truncate().child("Pasted in the order shown");
        if vertical {
            return div()
                .flex_none()
                .flex()
                .flex_col()
                .pl(px(16.0))
                .pt(px(10.0))
                .pr(px(12.0))
                .pb(px(12.0))
                .gap(px(8.0))
                .bg(t.ink(0.04))
                .border_t_1()
                .border_color(t.ink(t.hl))
                .child(div().flex().items_center().gap(px(10.0)).child(count).child(order.flex_1()).child(paste))
                .child(div().flex().flex_wrap().gap_x(px(16.0)).gap_y(px(6.0)).child(send).child(merge).child(delete).child(clear))
                .into_any_element();
        }
        div()
            .h(px(36.0))
            .flex_none()
            .flex()
            .items_center()
            .pl(px(16.0))
            .pr(px(6.0))
            .bg(t.ink(0.04))
            .border_t_1()
            .border_color(t.ink(t.hl))
            .child(count)
            .child(div().w(px(16.0)))
            .child(order)
            .child(div().flex_1())
            .child(send)
            .child(div().w(px(16.0)))
            .child(merge)
            .child(div().w(px(16.0)))
            .child(delete)
            .child(div().w(px(16.0)))
            .child(clear)
            .child(div().w(px(16.0)))
            .child(paste)
            .into_any_element()
    }
}

impl Focusable for Panel {
    fn focus_handle(&self, _: &App) -> FocusHandle {
        self.focus.clone()
    }
}

impl Render for Panel {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        // Typing always searches: a click on anything in the list leaves the field its focus.
        if self.view == View::List && self.focus.is_focused(window) {
            let search = self.search.clone();
            window.defer(cx, move |window, cx| search.update(cx, |s, cx| s.focus(window, cx)));
        }
        // The colour detail takes no typing: no caret in the field.
        if self.view == View::Colour && self.overlay.is_none() && self.search.focus_handle(cx).is_focused(window) {
            let focus = self.focus.clone();
            window.defer(cx, move |window, cx| window.focus(&focus, cx));
        }
        // Its count follows the history while the panel is open.
        self.sync_placeholder(window, cx);
        let t = theme(cx).clone();
        let root = div()
            .key_context("Panel")
            .track_focus(&self.focus)
            .capture_key_down(cx.listener(Self::on_key))
            .on_modifiers_changed(cx.listener(Self::on_modifiers))
            .size_full()
            .relative()
            .flex()
            .flex_col()
            .overflow_hidden()
            .bg(alpha(t.bg, t.opacity))
            .font_family(SANS)
            .line_height(crate::ui::line())
            .text_color(t.fg);
        // Settings has its own header, and no footer.
        if self.view == View::Settings {
            let settings = self.render_settings(window, cx);
            let toast = self.toast.as_ref().map(|ts| div().absolute().right(px(16.0)).bottom(px(16.0)).child(toast_view(&ts.text, ts.warn, None, cx)));
            return root.child(settings).children(toast);
        }
        let header = self.render_header(window, cx);
        let banner = self.render_banner(cx);
        let codes = self.view == View::List && self.tab == Tab::Codes;
        if codes && !self.codes_ui.open && let Some(c) = &self.cipher {
            c.unlock();
        }
        self.codes_ui.open = codes;
        let main = match self.view {
            View::List if self.tab == Tab::Codes => self.render_codes(window, cx),
            View::List if self.clips.is_empty() => self.render_empty(cx),
            View::List => match self.layout() {
                layouts::Layout::Cards => self.render_strip(window, cx),
                layouts::Layout::Mosaic => self.render_mosaic(window, cx),
                layouts::Layout::Sectioned => self.render_sectioned(window, cx),
                layouts::Layout::Spotlight => self.render_spotlight(window, cx),
                layouts::Layout::Vertical => self.render_vertical(window, cx),
            },
            View::Settings => div().into_any_element(),
            View::CodesAdd => self.render_add_code(window, cx),
            View::CodesImport => self.render_import(window, cx),
            View::CodesManage => self.render_manage(window, cx),
            View::Edit => self.render_edit(window, cx),
            View::Colour => self.render_colour(cx),
            View::Pair => self.render_pair(cx),
        };
        let footer = if self.tab == Tab::Codes && self.view != View::Edit {
            self.render_codes_footer(cx)
        } else if self.multi() && self.view != View::Edit {
            self.render_multi_footer(cx)
        } else {
            self.render_footer(cx)
        };
        // The transfers pane beside the list (or above the footer, docked) while any shows.
        let vertical = self.layout() == layouts::Layout::Vertical;
        let pane = if self.view == View::List && self.tab != Tab::Codes { self.render_transfers(vertical, cx) } else { None };
        let main: AnyElement = match pane {
            Some(pane) if vertical => div().size_full().flex().flex_col().child(div().flex_1().min_h_0().child(main)).child(pane).into_any_element(),
            Some(pane) => div().size_full().flex().child(pane).child(div().flex_1().min_w_0().h_full().child(main)).into_any_element(),
            None => main,
        };
        let overlay = self.render_overlay(window, cx);
        // Docked, the column is narrower than a toast can be: above the footer and the transfers.
        let rows = if vertical { self.sync.as_ref().map(|s| s.transfer_rows().len()).unwrap_or(0).min(4) } else { 0 };
        let toast = self.toast.as_ref().map(|ts| {
            let action = ts.pair.then(|| {
                let press = cx.listener(|p, _: &ClickEvent, w, cx| {
                    cx.stop_propagation();
                    p.toast = None;
                    p.open_pair(w, cx);
                });
                text_btn("toast-pair", "Pair", "", 26.0, Some(Box::new(press)), cx).into_any_element()
            });
            let view = div().min_w_0().occlude().child(toast_view(&ts.text, ts.warn, action, cx));
            let at = div().absolute();
            if vertical {
                at.left(px(16.0)).right(px(16.0)).bottom(px(76.0 + 46.0 * rows as f32)).flex().justify_center().child(view)
            } else {
                at.right(px(16.0)).bottom(px(46.0)).child(view)
            }
        });
        root.child(header)
            .children(banner)
            .child(div().flex_1().min_h_0().relative().child(main))
            .child(footer)
            .children(overlay)
            .children(toast)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn clip(t: ContentType, mime: &str, preview: &str) -> ClipDto {
        ClipDto {
            id: 7,
            content_type: t,
            mime: mime.into(),
            preview: preview.into(),
            source_app: None,
            source_device_name: None,
            is_favorite: false,
            is_pinned: false,
            created_at: 0,
            byte_size: 0,
            has_thumbnail: false,
            thumb_width: None,
            thumb_height: None,
            preview_title: None,
            has_favicon: false,
        }
    }

    #[test]
    fn file_names_windows_takes() {
        assert_eq!(safe_file_name(&clip(ContentType::Image, "image/jpeg", "Image 4×3")), "clip-7.jpg");
        assert_eq!(safe_file_name(&clip(ContentType::File, "application/pdf", "C:/docs/report.pdf")), "report.pdf");
        assert_eq!(safe_file_name(&clip(ContentType::File, "text/csv", "a<b>:c?.csv")), "a_b__c_.csv");
        assert_eq!(safe_file_name(&clip(ContentType::File, "application/pdf", "  ")), "file-7.pdf");
        assert_eq!(safe_file_name(&clip(ContentType::File, "text/plain", "notes. ")), "notes");
    }
}
