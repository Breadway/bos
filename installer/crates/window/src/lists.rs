//! Languages, keyboards and time zones, as this system knows them.

use std::{fs, path::Path};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Entry {
    /// What the system calls it.
    pub id: String,
    pub title: String,
}

/// The text between quotes behind `key`, in a locale's own file.
fn about(text: &str, key: &str) -> Option<String> {
    let line = text.lines().find(|l| l.split_whitespace().next() == Some(key))?;
    let value = line.split('"').nth(1)?.trim();
    (!value.is_empty()).then(|| value.to_owned())
}

pub fn languages() -> Vec<Entry> {
    let folder = Path::new("/usr/share/i18n");
    let known = fs::read_to_string(folder.join("SUPPORTED")).unwrap_or_default();
    let mut all = Vec::new();
    for line in known.lines() {
        let Some((id, "UTF-8")) = line.split_once(' ') else {
            continue;
        };
        // Some are only listed without the ending that the rest have.
        if !id.contains(".UTF-8") || id.starts_with("C.") {
            continue;
        }
        let file = id.replace(".UTF-8", "");
        let text = fs::read(folder.join("locales").join(&file)).unwrap_or_default();
        let text = String::from_utf8_lossy(&text);
        let title = match (about(&text, "language"), about(&text, "territory")) {
            (Some(language), Some(place)) => format!("{language} ({place})"),
            (Some(language), None) => language,
            _ => file,
        };
        all.push(Entry { id: id.into(), title });
    }
    all.sort_by(|a, b| a.title.cmp(&b.title));
    all
}

pub fn read_keyboards(text: &str) -> Vec<Entry> {
    let layouts = text
        .lines()
        .skip_while(|l| *l != "! layout")
        .skip(1)
        .take_while(|l| !l.starts_with('!'));
    let mut all: Vec<Entry> = layouts
        .filter_map(|line| line.trim().split_once(char::is_whitespace))
        .filter(|(id, _)| *id != "custom")
        .map(|(id, title)| Entry {
            id: id.into(),
            title: title.trim().into(),
        })
        .collect();
    all.sort_by(|a, b| a.title.cmp(&b.title));
    all
}

pub fn keyboards() -> Vec<Entry> {
    read_keyboards(&fs::read_to_string("/usr/share/X11/xkb/rules/base.lst").unwrap_or_default())
}

/// The keyboard of the text console for one of the desktop. There is no `au`,
/// for one, so what has no own is `us`.
pub fn read_keymap(text: &str, layout: &str) -> String {
    let lines = text.lines().filter(|l| !l.starts_with('#'));
    let rows = lines.map(|l| l.split_whitespace().collect::<Vec<_>>());
    let mut fits: Vec<_> = rows.filter(|r| r.len() > 3 && r[1] == layout).collect();
    fits.sort_by_key(|r| r[3] != "-");
    fits.first().map_or("us", |r| r[0]).to_owned()
}

pub fn keymap(layout: &str) -> String {
    read_keymap(
        &fs::read_to_string("/usr/share/systemd/kbd-model-map").unwrap_or_default(),
        layout,
    )
}

/// Zones with the countries they are used in.
pub fn read_zones(text: &str) -> Vec<(Entry, String)> {
    let rows = text.lines().filter(|l| !l.starts_with('#'));
    let mut all: Vec<_> = rows
        .filter_map(|row| {
            let mut cells = row.split('\t');
            let (countries, id) = (cells.next()?, cells.nth(1)?);
            let mut parts = id.split('/').rev();
            let city = parts.next()?.replace('_', " ");
            let rest: Vec<_> = parts.collect();
            let rest = rest.join(", ").replace('_', " ");
            let title = format!("{city}, {rest}");
            Some((Entry { id: id.into(), title }, countries.to_owned()))
        })
        .collect();
    all.sort_by(|a, b| a.0.title.cmp(&b.0.title));
    all
}

pub fn zones() -> Vec<(Entry, String)> {
    read_zones(&fs::read_to_string("/usr/share/zoneinfo/zone1970.tab").unwrap_or_default())
}

/// `AU` in `en_AU.UTF-8`.
pub fn country(locale: &str) -> Option<&str> {
    let rest = locale.split_once('_')?.1;
    rest.get(..2)
        .filter(|c| c.chars().all(|c| c.is_ascii_uppercase()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keyboards_come_from_their_part_of_the_list() {
        let text = "! model\n  pc105 Generic\n\n! layout\n  us              English (US)\n  au              English (Australia)\n  custom          A user-defined custom Layout\n\n! variant\n  dvorak us: x\n";
        let ids: Vec<_> = read_keyboards(text).into_iter().map(|e| e.id).collect();
        assert_eq!(ids, ["au", "us"]);
    }

    #[test]
    fn every_keyboard_has_one_for_the_console() {
        let text = "# x\nfr_CH ch pc105 fr -\nsg ch pc105 de -\nfr fr pc105 - -\n";
        assert_eq!(read_keymap(text, "fr"), "fr");
        assert_eq!(read_keymap(text, "ch"), "fr_CH");
        assert_eq!(read_keymap(text, "au"), "us");
    }

    #[test]
    fn zones_are_named_by_their_city() {
        let zones =
            read_zones("# c\nAU\t-3157+11551\tAustralia/Perth\tWA\nUS\t+0\tAmerica/Indiana/Tell_City\n");
        assert_eq!(zones[0].0.title, "Perth, Australia");
        assert_eq!(zones[1].0.title, "Tell City, Indiana, America");
        assert_eq!(country("en_AU.UTF-8"), Some("AU"));
        assert_eq!(country("eo.UTF-8"), None);
    }
}
