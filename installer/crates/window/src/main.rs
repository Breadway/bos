//! Asks what to install, and shows how it goes. The work is done by
//! `bos-install`, the only part with administrator rights.

mod lists;
mod look;
mod net;

use std::{
    cell::RefCell,
    io::{BufRead, BufReader, Write},
    process::{Command, Stdio},
    rc::Rc,
    thread,
};

use bos_install::{
    disk::{GIB, Region, Table},
    job::{Answers, News},
    layout::{Firmware, LEAST, Place},
    probe::{self, Found},
    system::{Choices, check},
};
use slint::{ComponentHandle, Model, ModelRc, SharedString, VecModel};

use lists::Entry;

slint::include_modules!();

/// So many lines of the log are kept on the screen.
const LINES: usize = 400;

struct App {
    languages: Vec<Entry>,
    keyboards: Vec<Entry>,
    zones: Vec<(Entry, String)>,
    language: usize,
    keyboard: usize,
    zone: usize,
    /// What the lines of the open list stand for.
    shown: Vec<usize>,
    networks: Vec<net::Network>,
    disks: Vec<Found>,
    /// The disk and place of every line on that page.
    spots: Vec<(usize, Place)>,
    firmware: Firmware,
    /// The user name made from the real one. Another one was typed by hand.
    suggested: String,
}

type Shared = Rc<RefCell<App>>;

fn model<T: Clone + 'static>(all: Vec<T>) -> ModelRc<T> {
    ModelRc::new(VecModel::from(all))
}

fn pick(title: &str, note: &str, end: &str) -> Pick {
    Pick {
        title: title.into(),
        note: note.into(),
        end: end.into(),
    }
}

fn size(bytes: u64) -> String {
    format!("{} GiB", bytes / GIB)
}

/// The helper, as root. A test names its own.
fn helper(part: &str) -> Command {
    if let Some(own) = std::env::var_os("BOS_INSTALL_HELPER") {
        let mut command = Command::new(own);
        command.arg(part);
        return command;
    }
    let mut command = Command::new("sudo");
    command.args(["-n", "bos-install", part]);
    command
}

fn find_disks() -> Result<Vec<Found>, String> {
    let said = helper("disks")
        .output()
        .map_err(|e| format!("The disks cannot be read: {e}"))?;
    if !said.status.success() {
        return Err(String::from_utf8_lossy(&said.stderr).trim().to_owned());
    }
    serde_json::from_slice(&said.stdout).map_err(|e| format!("The disks cannot be read: {e}"))
}

/// The maker's name for a disk, if it has one, and the system's.
fn called(found: &Found) -> String {
    let path = &found.disk.path;
    if found.model.is_empty() {
        path.clone()
    } else {
        format!("{}, {path}", found.model)
    }
}

/// The disk as it will be with BOS in this place.
fn slices(found: &Found, place: Place) -> Vec<Slice> {
    let whole = found.disk.size.max(1) as f64;
    let slice = |region: Region, kind: i32, name: String| Slice {
        start: (region.start as f64 / whole) as f32,
        size: (region.size as f64 / whole) as f32,
        kind,
        name: format!("{name}, {}", size(region.size)).into(),
    };
    let everything = Region {
        start: 0,
        size: found.disk.size,
    };
    let mut all = Vec::new();
    for part in found.parts.iter().filter(|_| place != Place::Whole) {
        if place == Place::Instead(part.number) {
            all.push(slice(part.region, 1, "BOS".into()));
            continue;
        }
        // A sliver of a few MiB is only in the way.
        if part.region.size < GIB / 2 {
            continue;
        }
        let name = if part.label.is_empty() {
            format!("Partition {}", part.number)
        } else {
            part.label.clone()
        };
        all.push(slice(part.region, 0, name));
    }
    match place {
        Place::Whole => all.push(slice(everything, 1, "BOS".into())),
        Place::Free(room) => all.push(slice(room, 1, "BOS".into())),
        Place::Instead(_) => {}
    }
    let free = found
        .disk
        .free(None)
        .into_iter()
        .filter(|r| r.size >= GIB && place != Place::Whole);
    all.extend(
        free.filter(|r| place != Place::Free(*r))
            .map(|r| slice(r, 2, "Free".into())),
    );
    all.sort_by(|a, b| a.start.total_cmp(&b.start));
    all
}

/// Every place on every disk, with the ones that lose nothing first.
fn spots(disks: &[Found], firmware: Firmware) -> Vec<(usize, Place, Spot)> {
    let mut all = Vec::new();
    let mut add = |disk: usize, place: Place, title: String, note: String, loses: String, refused: &str| {
        let spot = Spot {
            title: title.into(),
            note: note.into(),
            loses: loses.into(),
            refused: refused.into(),
            slices: model(if refused.is_empty() {
                slices(&disks[disk], place)
            } else {
                Vec::new()
            }),
        };
        all.push((disk, place, spot));
    };
    for (n, found) in disks.iter().enumerate() {
        let disk = &found.disk;
        let on = called(found);
        let beside = firmware == Firmware::Uefi && !disk.in_use;
        for room in found.room().into_iter().filter(|_| beside) {
            let title = format!("Free space, {}", size(room.size));
            add(
                n,
                Place::Free(room),
                title,
                format!("On {on}. Keeps everything else."),
                String::new(),
                "",
            );
        }
        for part in found.parts.iter().filter(|p| beside && p.region.size >= LEAST) {
            let label = [&part.label, &part.kind].into_iter().find(|t| !t.is_empty());
            let label = label.map_or(String::new(), |t| format!(" ({t})"));
            let title = format!(
                "In place of partition {}{label}, {}",
                part.number,
                size(part.region.size)
            );
            let loses = "Erases this partition. The rest is kept.".into();
            add(
                n,
                Place::Instead(part.number),
                title,
                format!("On {on}"),
                loses,
                "",
            );
        }
        let refused = if disk.in_use {
            "This disk is in use. BOS may have been started from it."
        } else if disk.size < LEAST + GIB {
            "This disk is too small."
        } else {
            ""
        };
        let empty = matches!(&disk.table, Table::None);
        let loses = if empty {
            "Erases whatever is on this disk."
        } else {
            "Erases everything on this disk."
        };
        let title = format!("The whole disk, {}", size(disk.size));
        let on = if found.removable {
            format!("{on}, can be unplugged")
        } else {
            on
        };
        add(n, Place::Whole, title, on, loses.into(), refused);
    }
    let rank = |place: &Place| match place {
        Place::Free(_) => 0,
        Place::Whole => 1,
        Place::Instead(_) => 2,
    };
    all.sort_by_key(|(disk, place, spot)| (!spot.refused.is_empty(), rank(place), *disk));
    all
}

/// `Alice Example` as `alice`.
fn user_from(name: &str) -> String {
    let first = name.split_whitespace().next().unwrap_or_default().to_lowercase();
    let mut user: String = first
        .chars()
        .filter(|c| c.is_ascii_lowercase() || c.is_ascii_digit())
        .collect();
    user.truncate(32);
    user.trim_start_matches(|c: char| c.is_ascii_digit()).to_owned()
}

fn password_problem(password: &str, again: &str) -> String {
    if password.is_empty() {
        return String::new();
    }
    if password.chars().count() < 8 {
        return "A password needs at least 8 characters.".into();
    }
    if !again.is_empty() && password != again {
        return "The two passwords are not the same yet.".into();
    }
    String::new()
}

fn choices(window: &Installer, app: &App) -> Choices {
    let layout = app.keyboards.get(app.keyboard).map_or("us", |k| &k.id).to_owned();
    Choices {
        firmware: app.firmware,
        encrypt: window.get_encrypt(),
        locale: app
            .languages
            .get(app.language)
            .map_or("en_US.UTF-8", |l| &l.id)
            .to_owned(),
        keymap: lists::keymap(&layout),
        layout,
        zone: app.zones.get(app.zone).map_or("Etc/UTC", |z| &z.0.id).to_owned(),
        host: window.get_host().trim().into(),
        user: window.get_user().trim().into(),
        full_name: window.get_full_name().trim().into(),
        sources: Vec::new(),
    }
}

/// Whether this page can be left, and why not if that is worth saying.
fn judge(window: &Installer, app: &App) {
    let (mut problem, mut ready) = (String::new(), true);
    match window.get_page() {
        2 => {
            ready = window.get_spot() >= 0;
            if window.get_encrypt() {
                let (password, again) = (window.get_disk_password(), window.get_disk_again());
                problem = password_problem(&password, &again);
                ready &= problem.is_empty() && !password.is_empty() && password == again;
            }
        }
        3 => {
            let (password, again) = (window.get_password(), window.get_again());
            let named = !window.get_user().is_empty() && !window.get_host().is_empty();
            if named {
                problem = check(&choices(window, app)).err().unwrap_or_default();
            }
            ready = named && problem.is_empty();
            if problem.is_empty() {
                problem = password_problem(&password, &again);
            }
            ready &= problem.is_empty() && !password.is_empty() && password == again;
        }
        _ => {}
    }
    window.set_problem(problem.into());
    window.set_ready(ready);
}

fn draw(window: &Installer, app: &App) {
    let title = |entry: Option<&Entry>| SharedString::from(entry.map_or("", |e| &e.title));
    window.set_language(title(app.languages.get(app.language)));
    window.set_keyboard(title(app.keyboards.get(app.keyboard)));
    window.set_zone(title(app.zones.get(app.zone).map(|z| &z.0)));
    let network = |n: &net::Network| {
        let end = if n.joined {
            "Connected".into()
        } else {
            format!("{}%", n.signal)
        };
        pick(
            &n.name,
            if n.open {
                "Open to everybody"
            } else {
                "Needs a password"
            },
            &end,
        )
    };
    window.set_networks(model(app.networks.iter().map(network).collect()));
}

fn draw_summary(window: &Installer, app: &App) {
    let Some((disk, place)) = usize::try_from(window.get_spot())
        .ok()
        .and_then(|n| app.spots.get(n))
    else {
        return;
    };
    let found = &app.disks[*disk];
    let path = &found.disk.path;
    let spot = window
        .get_spots()
        .row_data(window.get_spot() as usize)
        .unwrap_or_default();
    let mut erased = Vec::new();
    match place {
        Place::Whole => {
            erased.push(format!(
                "Everything on {}, {}",
                called(found),
                size(found.disk.size)
            ));
            for part in &found.parts {
                let about = [part.label.as_str(), part.kind.as_str()].join(" ");
                erased.push(format!(
                    "Partition {}: {} {}",
                    part.number,
                    size(part.region.size),
                    about.trim()
                ));
            }
        }
        Place::Instead(_) => {
            erased.push(format!("{} on {path}", spot.title.replace("In place of p", "P")));
        }
        Place::Free(_) => {}
    }
    window.set_erased(model(erased.into_iter().map(Into::into).collect()));
    let name = if found.model.is_empty() {
        path
    } else {
        &found.model
    };
    window.set_disk_name(name.into());
}

fn look_for_disks(window: &Installer, app: &Shared) {
    let mut app = app.borrow_mut();
    match find_disks() {
        Ok(disks) => {
            let chosen = usize::try_from(window.get_spot())
                .ok()
                .and_then(|n| app.spots.get(n).cloned());
            let all = spots(&disks, app.firmware);
            app.disks = disks;
            app.spots = all.iter().map(|(disk, place, _)| (*disk, *place)).collect();
            window.set_spots(model(all.into_iter().map(|(_, _, spot)| spot).collect()));
            let still = chosen.and_then(|c| app.spots.iter().position(|s| *s == c));
            window.set_spot(still.map_or(-1, |n| n as i32));
        }
        Err(why) => window.set_problem(why.into()),
    }
}

fn look_for_networks(window: &Installer) {
    let window = window.as_weak();
    thread::spawn(move || {
        let (networks, online) = (net::networks(), net::online());
        let _ = window.upgrade_in_event_loop(move |window| {
            window.set_online(online);
            FOUND.set(networks);
            window.invoke_go(window.get_page());
        });
    });
}

thread_local! {
    /// Networks on their way from the thread that looked for them.
    static FOUND: RefCell<Vec<net::Network>> = const { RefCell::new(Vec::new()) };
}

fn go(window: &Installer, app: &Shared, page: i32) {
    let new = window.get_page() != page;
    let networks = FOUND.take();
    if !networks.is_empty() {
        app.borrow_mut().networks = networks;
    }
    window.set_page(page);
    draw(window, &app.borrow());
    match page {
        1 if new => look_for_networks(window),
        2 if new => look_for_disks(window, app),
        4 => draw_summary(window, &app.borrow()),
        _ => {}
    }
    judge(window, &app.borrow());
}

fn fill_list(window: &Installer, app: &Shared) {
    let words = window.get_search().to_lowercase();
    let mut app = app.borrow_mut();
    let all: Vec<Entry> = match window.get_list().as_str() {
        "language" => app.languages.clone(),
        "keyboard" => app.keyboards.clone(),
        _ => app.zones.iter().map(|z| z.0.clone()).collect(),
    };
    let fits = |e: &Entry| {
        let text = format!("{} {}", e.title, e.id).to_lowercase();
        words.split_whitespace().all(|w| text.contains(w))
    };
    app.shown = (0..all.len()).filter(|n| fits(&all[*n])).collect();
    let lines = app.shown.iter().map(|n| pick(&all[*n].title, "", &all[*n].id));
    window.set_picks(model(lines.collect()));
    window.set_picked(0);
}

fn choose(window: &Installer, app: &Shared, line: i32) {
    let mut state = app.borrow_mut();
    let Some(&n) = usize::try_from(line).ok().and_then(|l| state.shown.get(l)) else {
        return;
    };
    match window.get_list().as_str() {
        "language" => {
            state.language = n;
            let id = state.languages[n].id.clone();
            // A guess for the rest. Both can still be changed.
            if let Some(country) = lists::country(&id) {
                let home = |z: &(Entry, String)| z.1.split(',').any(|c| c == country);
                state.zone = state.zones.iter().position(home).unwrap_or(state.zone);
                let layout = country.to_lowercase();
                state.keyboard = state
                    .keyboards
                    .iter()
                    .position(|k| k.id == layout)
                    .unwrap_or(state.keyboard);
            }
        }
        "keyboard" => state.keyboard = n,
        _ => state.zone = n,
    }
    window.set_list("".into());
    draw(window, &state);
    let layout = state
        .keyboards
        .get(state.keyboard)
        .map(|k| k.id.clone())
        .unwrap_or_default();
    drop(state);
    // So that passwords are typed with the keyboard that was chosen.
    let set = serde_json::json!({"request": "set", "values": {"kb_layout": layout}});
    if std::env::var_os("KNEAD_SOCKET").is_some() {
        let _ = Command::new("knead")
            .args(["msg", &set.to_string()])
            .stdout(Stdio::null())
            .spawn();
    }
}

fn install(window: &Installer, app: &Shared) {
    let state = app.borrow();
    let Some((disk, place)) = usize::try_from(window.get_spot())
        .ok()
        .and_then(|n| state.spots.get(n))
    else {
        return;
    };
    let answers = Answers {
        disk: state.disks[*disk].disk.path.clone(),
        place: *place,
        choices: choices(window, &state),
        login: window.get_password().into(),
        disk_password: window.get_disk_password().into(),
    };
    let text = serde_json::to_string(&answers).unwrap_or_default();
    window.set_percent(0);
    window.set_doing("Starting".into());
    window.set_log(model(Vec::new()));
    window.set_page(5);
    let window = window.as_weak();
    thread::spawn(move || {
        let failed = work(&text, &window).err();
        let _ = window.upgrade_in_event_loop(move |window| {
            let page = if failed.is_some() { 7 } else { 6 };
            window.set_failure(failed.unwrap_or_default().into());
            window.set_page(page);
        });
    });
}

/// Run the helper to its end, showing what it says.
fn work(answers: &str, window: &slint::Weak<Installer>) -> Result<(), String> {
    let gone = |e: std::io::Error| format!("The installer could not be started: {e}");
    let mut child = helper("run")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(gone)?;
    child
        .stdin
        .take()
        .map_or(Ok(()), |mut to| to.write_all(answers.as_bytes()))
        .map_err(gone)?;
    let mut end = Err("The installer stopped without saying why.".to_owned());
    for line in child
        .stdout
        .take()
        .into_iter()
        .flat_map(|out| BufReader::new(out).lines())
    {
        let Ok(line) = line else { break };
        match serde_json::from_str::<News>(&line) {
            Ok(News::Progress(percent, doing)) => {
                let _ = window.upgrade_in_event_loop(move |w| {
                    w.set_percent(percent as i32);
                    w.set_doing(doing.into());
                });
            }
            Ok(News::Said(line)) => {
                let _ = window.upgrade_in_event_loop(move |w| {
                    let log = w.get_log();
                    if let Some(log) = log.as_any().downcast_ref::<VecModel<SharedString>>() {
                        if log.row_count() >= LINES {
                            log.remove(0);
                        }
                        log.push(line.into());
                    }
                });
            }
            Ok(News::Failed(why)) => end = Err(why),
            Ok(News::Done) => end = Ok(()),
            Err(_) => {}
        }
    }
    let _ = child.wait();
    end
}

fn join(window: &Installer, name: String, password: String) {
    window.set_problem("Connecting".into());
    let window = window.as_weak();
    thread::spawn(move || {
        let done = net::join(&name, &password);
        let _ = window.upgrade_in_event_loop(move |window| {
            match done {
                Ok(()) => {
                    window.set_joining("".into());
                    window.set_problem("".into());
                    look_for_networks(&window);
                }
                Err(why) => window.set_problem(why.into()),
            }
            window.set_network_password("".into());
        });
    });
}

fn connect(window: &Installer, app: &Shared) {
    macro_rules! on {
        ($set:ident, |$window:ident, $app:ident $(, $arg:ident)*| $body:expr) => {{
            let (weak, app) = (window.as_weak(), app.clone());
            window.$set(move |$($arg),*| {
                let Some($window) = weak.upgrade() else { return };
                let ($window, $app) = (&$window, &app);
                $body
            });
        }};
    }
    on!(on_go, |window, app, page| go(window, app, page));
    on!(on_changed, |window, app| judge(window, &app.borrow()));
    on!(on_named, |window, app| {
        // Follows the real name until it is changed by hand.
        let mut app = app.borrow_mut();
        if window.get_user() == app.suggested.as_str() {
            app.suggested = user_from(&window.get_full_name());
            window.set_user(app.suggested.as_str().into());
        }
    });
    on!(on_open_list, |window, app, list| {
        window.set_search("".into());
        window.set_list(list);
        fill_list(window, app);
        window.invoke_begin_list();
    });
    on!(on_filter, |window, app| fill_list(window, app));
    on!(on_pick, |window, app, line| choose(window, app, line));
    on!(on_refresh, |window, _app| look_for_networks(window));
    on!(on_join, |window, app, n| {
        let network = app.borrow().networks.get(n as usize).cloned();
        match network {
            Some(n) if n.joined => {}
            Some(n) if n.open => join(window, n.name, String::new()),
            Some(n) => window.set_joining(n.name.into()),
            None => {}
        }
    });
    on!(on_join_with_key, |window, _app| {
        join(
            window,
            window.get_joining().into(),
            window.get_network_password().into(),
        );
    });
    on!(on_install, |window, app| install(window, app));
    on!(on_restart, |_window, _app| drop(
        Command::new("systemctl").arg("reboot").spawn()
    ));
    on!(on_leave, |_window, _app| drop(slint::quit_event_loop()));
    // Closing the window must not leave half a system behind.
    let weak = window.as_weak();
    window.window().on_close_requested(move || match weak.upgrade() {
        Some(window) if window.get_page() == 5 => slint::CloseRequestResponse::KeepWindowShown,
        _ => slint::CloseRequestResponse::HideWindow,
    });
}

fn main() -> Result<(), slint::PlatformError> {
    slint::BackendSelector::new().select()?;
    slint::set_xdg_app_id("com.breadway.installer")?;
    let window = Installer::new()?;
    let (languages, keyboards, zones) = (lists::languages(), lists::keyboards(), lists::zones());
    let at = |all: &[Entry], id: &str| all.iter().position(|e| e.id == id).unwrap_or(0);
    let app = Rc::new(RefCell::new(App {
        language: at(&languages, "en_US.UTF-8"),
        keyboard: at(&keyboards, "us"),
        zone: zones
            .iter()
            .position(|z| z.0.id == "America/New_York")
            .unwrap_or(0),
        languages,
        keyboards,
        zones,
        shown: Vec::new(),
        networks: Vec::new(),
        disks: Vec::new(),
        spots: Vec::new(),
        firmware: probe::firmware(),
        suggested: String::new(),
    }));
    window.set_host("bos".into());
    connect(&window, &app);
    let _look = look::follow(&window);
    go(&window, &app, 0);
    window.run()
}

#[cfg(test)]
mod tests {
    use bos_install::disk::{Disk, Partition};
    use bos_install::probe::Shown;

    use super::*;

    fn found(in_use: bool, removable: bool) -> Found {
        let windows = Region {
            start: GIB,
            size: 100 * GIB,
        };
        Found {
            disk: Disk {
                path: "/dev/sda".into(),
                size: 200 * GIB,
                sector: 512,
                in_use,
                table: Table::Gpt {
                    usable: Region {
                        start: 0,
                        size: 200 * GIB,
                    },
                    partitions: vec![Partition {
                        number: 3,
                        region: windows,
                    }],
                },
            },
            model: "Disk".into(),
            removable,
            parts: vec![Shown {
                number: 3,
                region: windows,
                kind: "ntfs".into(),
                label: "Windows".into(),
            }],
        }
    }

    #[test]
    fn free_space_comes_first_and_says_it_keeps_the_rest() {
        let all = spots(&[found(false, false)], Firmware::Uefi);
        assert!(matches!(all[0].1, Place::Free(_)) && all[0].2.loses.is_empty());
        let kinds: Vec<_> = all[0].2.slices.iter().map(|s| s.kind).collect();
        assert_eq!(kinds, [2, 0, 1]);
        assert!(all[1..].iter().all(|(_, _, s)| s.loses.contains("Erases")));
        assert!(
            all.iter()
                .any(|(_, p, s)| *p == Place::Instead(3) && s.title.contains("Windows"))
        );
    }

    #[test]
    fn a_disk_in_use_can_only_be_looked_at() {
        let all = spots(&[found(true, true)], Firmware::Uefi);
        assert!(all.len() == 1 && !all[0].2.refused.is_empty());
        let bios = spots(&[found(false, false)], Firmware::Bios);
        assert!(bios.len() == 1 && bios[0].1 == Place::Whole);
    }

    #[test]
    fn names_and_passwords() {
        assert_eq!(user_from("Alice Example"), "alice");
        assert_eq!(user_from("3André B"), "andr");
        assert!(password_problem("short", "").contains("8"));
        assert!(password_problem("long enough", "other").contains("same"));
        assert!(password_problem("long enough", "long enough").is_empty());
    }
}
