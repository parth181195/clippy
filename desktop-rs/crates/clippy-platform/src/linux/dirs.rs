//! The person's folders.

use std::path::{Path, PathBuf};

/// `XDG_PICTURES_DIR` from user-dirs.dirs, else `~/Pictures`. Port of 0.5's `save_path.dart`.
pub fn pictures_dir() -> PathBuf {
    let set = |k| std::env::var_os(k).filter(|v| !v.is_empty()).map(PathBuf::from);
    let home = set("HOME").unwrap_or_else(|| "/".into());
    let config = set("XDG_CONFIG_HOME").unwrap_or_else(|| home.join(".config"));
    let dirs = std::fs::read_to_string(config.join("user-dirs.dirs")).unwrap_or_default();
    pictures_in(&dirs, &home)
}

fn pictures_in(user_dirs: &str, home: &Path) -> PathBuf {
    user_dirs
        .lines()
        .find_map(|l| {
            let value = l.trim().strip_prefix("XDG_PICTURES_DIR")?.trim_start().strip_prefix('=')?.trim();
            let value = value.strip_prefix('"')?.strip_suffix('"')?;
            Some(PathBuf::from(value.replace("$HOME", &home.to_string_lossy())))
        })
        .unwrap_or_else(|| home.join("Pictures"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pictures_from_user_dirs() {
        let home = Path::new("/home/a");
        assert_eq!(pictures_in("", home), Path::new("/home/a/Pictures"));
        assert_eq!(pictures_in("# x\nXDG_MUSIC_DIR=\"$HOME/M\"\nXDG_PICTURES_DIR=\"$HOME/Bilder\"\n", home), Path::new("/home/a/Bilder"));
        assert_eq!(pictures_in("XDG_PICTURES_DIR = \"/mnt/p\"", home), Path::new("/mnt/p"));
    }
}
