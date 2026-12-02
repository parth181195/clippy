//! A desktop notification: a silent Windows toast, as Electron's `Notification` showed. Windows
//! shows toasts only for an app it knows, so the app's name and icon go under
//! `HKCU\Software\Classes\AppUserModelId` (the way for apps with no Start menu shortcut).

use std::path::Path;

use anyhow::Result;
use windows::Data::Xml::Dom::XmlDocument;
use windows::UI::Notifications::{ToastNotification, ToastNotificationManager};
use windows::Win32::System::Registry::{HKEY_CURRENT_USER, REG_SZ, RegSetKeyValueW};
use windows::core::{HSTRING, w};

fn set_value(key: &HSTRING, name: windows::core::PCWSTR, value: &str) -> Result<()> {
    let v: Vec<u16> = value.encode_utf16().chain([0]).collect();
    unsafe { RegSetKeyValueW(HKEY_CURRENT_USER, key, name, REG_SZ.0, Some(v.as_ptr().cast()), (v.len() * 2) as u32) }.ok()?;
    Ok(())
}

/// `text` as XML text: what XML can't hold at all (control characters) goes.
fn escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for c in text.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '\t' | '\n' | '\r' => out.push(c),
            c if (c as u32) < 0x20 || matches!(c as u32, 0xFFFE | 0xFFFF) => {}
            c => out.push(c),
        }
    }
    out
}

fn toast_xml(title: &str, body: &str) -> Result<XmlDocument> {
    let doc = XmlDocument::new()?;
    doc.LoadXml(&HSTRING::from(format!(
        "<toast><visual><binding template=\"ToastGeneric\"><text>{}</text><text>{}</text></binding></visual><audio silent=\"true\"/></toast>",
        escape(title),
        escape(body)
    )))?;
    Ok(doc)
}

/// Shows a toast from `name` (`app_id` to Windows). Can block: not for the UI thread.
pub fn notify(app_id: &str, name: &str, icon: Option<&Path>, title: &str, body: &str) -> Result<()> {
    let key = HSTRING::from(format!(r"Software\Classes\AppUserModelId\{app_id}"));
    set_value(&key, w!("DisplayName"), name)?;
    if let Some(icon) = icon {
        set_value(&key, w!("IconUri"), &icon.to_string_lossy())?;
    }
    let toast = ToastNotification::CreateToastNotification(&toast_xml(title, body)?)?;
    ToastNotificationManager::CreateToastNotifierWithId(&HSTRING::from(app_id))?.Show(&toast)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn any_text_makes_a_toast() {
        for body in ["plain", "<b>&amp; \"q\" ]]></b>", "a\0b\u{1b}[0m\u{ffff}", "línea 1\nline 2 🦀", ""] {
            let doc = toast_xml("Text captured", body).unwrap();
            let texts = doc.GetElementsByTagName(&HSTRING::from("text")).unwrap();
            assert_eq!(texts.Length().unwrap(), 2);
        }
        let doc = toast_xml("t", "<a> & b").unwrap();
        let body = doc.GetElementsByTagName(&HSTRING::from("text")).unwrap().Item(1).unwrap().InnerText().unwrap();
        assert_eq!(body.to_string(), "<a> & b");
    }
}
