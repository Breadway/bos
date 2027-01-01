//! From empty partitions to a BOS that has a user. The boot menu comes after.

use serde::{Deserialize, Serialize};

use crate::{
    fail,
    layout::{Firmware, Layout},
    step::{Input, Secret, Step},
    Res,
};

pub const TARGET: &str = "/mnt/bos";
pub const MAPPER: &str = "bos-root";
const FINISH: &str = include_str!("finish.sh");
const QUIET: &str = "quiet splash loglevel=3 vt.global_cursor_default=0 systemd.show_status=false \
                     rd.systemd.show_status=false rd.udev.log_level=3";
const OPTIONS: &str = "noatime,compress=zstd,space_cache=v2";

/// Each is mounted by itself, so that going back to a snapshot of the system
/// leaves the rest alone.
const VOLUMES: [(&str, &str); 5] = [
    ("@", "/"),
    ("@home", "/home"),
    ("@snapshots", "/.snapshots"),
    ("@log", "/var/log"),
    ("@cache", "/var/cache"),
];

const GROUPS: &str = "wheel,users,lp,video,network,storage,audio,input,gamemode";

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Choices {
    pub firmware: Firmware,
    pub encrypt: bool,
    /// Such as `en_AU.UTF-8`.
    pub locale: String,
    /// For the desktop, such as `au`.
    pub layout: String,
    /// For the text console, which has fewer.
    pub keymap: String,
    pub zone: String,
    pub host: String,
    pub user: String,
    pub full_name: String,
    /// The packed system on the USB stick, and what goes over it.
    #[serde(default)]
    pub sources: Vec<String>,
}

/// Chosen beforehand, like the ids of the partitions.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FsIds {
    /// Eight hex digits.
    pub boot: String,
    pub root: String,
    pub luks: String,
}

fn only(text: &str, more: &str) -> bool {
    !text.is_empty()
        && text
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || more.contains(c))
}

/// Whether the names and settings are ones that work.
pub fn check(choices: &Choices) -> Res<()> {
    let user = choices.user.as_str();
    let starts_well = user.starts_with(|c: char| c.is_ascii_lowercase());
    if !starts_well || user.len() > 32 || !only(user, "_-") || user != user.to_lowercase() {
        return fail("A user name starts with a small letter, and has only small letters, digits, - and _");
    }
    if user == "root" {
        return fail("That user name is taken by the system");
    }
    let host = choices.host.as_str();
    if !only(host, "-") || host.len() > 63 || host.starts_with('-') || host.ends_with('-') {
        return fail("A computer name has only letters, digits and -");
    }
    if choices.full_name.contains([':', ',', '\n', '\0']) {
        return fail("A name cannot have a colon or a comma in it");
    }
    let locale = choices.locale.ends_with(".UTF-8") && only(&choices.locale, "_.-@");
    if !locale || !only(&choices.layout, "_-,") || !only(&choices.keymap, "_-.") {
        return fail("The language or keyboard is not one that is known");
    }
    if !only(&choices.zone, "_-+/") || choices.zone.starts_with('/') {
        return fail("The time zone is not one that is known");
    }
    Ok(())
}

fn file(title: &str, path: &str, text: String) -> Step {
    let path = format!("{TARGET}{path}");
    Step::new(title, &["install", "-Dm644", "/dev/stdin", &path]).with(Input::Text(text))
}

fn inside(title: &str, command: &[&str]) -> Step {
    Step::new(title, &[&["arch-chroot", TARGET], command].concat())
}

fn finish(title: &str, words: &[&str]) -> Step {
    inside(title, &[&["bash", "-s", "--"], words].concat()).with(Input::Text(FINISH.into()))
}

pub fn fstab(choices: &Choices, ids: &FsIds) -> String {
    let mut text = String::from("# Made by the BOS installer.\n");
    for (volume, at) in VOLUMES {
        text += &format!("UUID={} {at} btrfs subvol=/{volume},{OPTIONS} 0 0\n", ids.root);
    }
    if choices.firmware == Firmware::Uefi {
        let (a, b) = ids.boot.split_at(4);
        let id = format!("{a}-{b}").to_uppercase();
        text += &format!("UUID={id} /boot/efi vfat umask=0077 0 2\n");
    }
    text
}

pub fn plan(choices: &Choices, disk: &str, layout: &Layout, ids: &FsIds) -> Res<Vec<Step>> {
    check(choices)?;
    if ids.boot.len() != 8 || !ids.boot.chars().all(|c| c.is_ascii_hexdigit()) {
        return fail("The boot partition needs an id of eight hex digits");
    }
    let uefi = choices.firmware == Firmware::Uefi;
    let mut steps = layout.steps.clone();
    let mut add = |step: Step| steps.push(step);

    let title = "Preparing the disk";
    if uefi {
        add(Step::new(
            title,
            &[
                "mkfs.fat",
                "-F",
                "32",
                "-n",
                "BOSBOOT",
                "-i",
                &ids.boot,
                &layout.boot,
            ],
        ));
    }
    let mapped = format!("/dev/mapper/{MAPPER}");
    let root = if choices.encrypt {
        let title = "Encrypting the disk";
        // GRUB, which opens it on old computers, only knows the first kind well.
        let kind = if uefi { "luks2" } else { "luks1" };
        let format = [
            "cryptsetup",
            "luksFormat",
            "--batch-mode",
            "--type",
            kind,
            "--uuid",
            &ids.luks,
        ];
        let key = ["--key-file", "-", &layout.root];
        add(Step::new(title, &[&format[..], &key[..]].concat()).with(Input::Secret(Secret::Disk)));
        let open = ["cryptsetup", "open", "--key-file", "-", &layout.root, MAPPER];
        add(Step::new(title, &open).with(Input::Secret(Secret::Disk)));
        mapped.as_str()
    } else {
        layout.root.as_str()
    };
    add(Step::new(
        title,
        &["mkfs.btrfs", "-f", "-L", "BOS", "-U", &ids.root, root],
    ));
    add(Step::new(title, &["mkdir", "-p", TARGET]));
    add(Step::new(title, &["mount", "-o", "subvolid=5", root, TARGET]));
    for (volume, _) in VOLUMES {
        add(Step::new(
            title,
            &["btrfs", "subvolume", "create", &format!("{TARGET}/{volume}")],
        ));
    }
    add(Step::new(title, &["umount", TARGET]));
    for (volume, at) in VOLUMES {
        let options = format!("subvol=/{volume},{OPTIONS}");
        let at = format!("{TARGET}{}", at.trim_end_matches('/'));
        add(Step::new(title, &["mount", "--mkdir", "-o", &options, root, &at]));
    }
    if uefi {
        let at = format!("{TARGET}/boot/efi");
        add(Step::new(
            title,
            &["mount", "--mkdir", "-o", "umask=0077", &layout.boot, &at],
        ));
    }

    for source in &choices.sources {
        add(Step::new(
            "Copying BOS",
            &["unsquashfs", "-force", "-percentage", "-dest", TARGET, source],
        ));
    }

    let title = "Setting up the language and clock";
    add(file(title, "/etc/fstab", fstab(choices, ids)));
    let mut locales = format!("{} UTF-8\n", choices.locale);
    if choices.locale != "en_US.UTF-8" {
        locales += "en_US.UTF-8 UTF-8\n";
    }
    add(file(title, "/etc/locale.gen", locales));
    add(inside(title, &["locale-gen"]));
    add(file(
        title,
        "/etc/locale.conf",
        format!("LANG={}\n", choices.locale),
    ));
    let console = format!("KEYMAP={}\nXKBLAYOUT={}\n", choices.keymap, choices.layout);
    add(file(title, "/etc/vconsole.conf", console));
    let zone = format!("/usr/share/zoneinfo/{}", choices.zone);
    add(inside(title, &["test", "-f", &zone]));
    add(inside(title, &["ln", "-sf", &zone, "/etc/localtime"]));
    add(file(title, "/etc/hostname", format!("{}\n", choices.host)));
    // Empty, so that the first start makes one and no two computers share it.
    add(file(title, "/etc/machine-id", String::new()));
    // Wi-Fi that was joined from the USB stick.
    let networks = "/etc/NetworkManager/system-connections";
    let copy = format!("[ ! -d {networks} ] || cp -a {networks}/. {TARGET}{networks}/");
    add(Step::new(title, &["sh", "-c", &copy]));

    let title = "Making your account";
    // The live user goes first, with everything it had.
    add(inside(
        title,
        &["sh", "-c", "! id liveuser >/dev/null 2>&1 || userdel -r liveuser"],
    ));
    let user = choices.user.as_str();
    let make = [
        "useradd",
        "-m",
        "-u",
        "1000",
        "-s",
        "/usr/bin/zsh",
        "-G",
        GROUPS,
        "-c",
        &choices.full_name,
        user,
    ];
    add(inside(title, &make));
    add(inside(title, &["chpasswd"]).with(Input::Login(user.into())));
    add(inside(title, &["passwd", "-l", "root"]));
    let rule = format!("{TARGET}/etc/sudoers.d/10-installer");
    let rule = Step::new(title, &["install", "-Dm440", "/dev/stdin", &rule]);
    add(rule.with(Input::Text("%wheel ALL=(ALL:ALL) ALL\n".into())));
    add(finish(title, &["desktop", user, &choices.layout]));

    add(finish("Removing what only the USB stick needs", &["clean"]));
    add(finish("Setting up updates", &["trust"]));

    let title = "Making BOS start";
    if choices.encrypt {
        let key = if uefi { "none" } else { "/crypto_keyfile.bin" };
        if !uefi {
            // GRUB has asked for the password by then. The key saves asking again.
            let path = format!("{TARGET}{key}");
            let of = format!("of={path}");
            add(Step::new(title, &["install", "-m600", "/dev/null", &path]));
            add(Step::new(
                title,
                &["dd", "if=/dev/urandom", &of, "bs=512", "count=4", "status=none"],
            ));
            let add_key = ["cryptsetup", "luksAddKey", "--key-file", "-", &layout.root, &path];
            add(Step::new(title, &add_key).with(Input::Secret(Secret::Disk)));
        }
        let line = format!("{MAPPER} UUID={} {key} luks\n", ids.luks);
        add(file(title, "/etc/crypttab.initramfs", line));
    }
    add(file(title, "/etc/bos/kernel-options", format!("{QUIET}\n")));
    let encrypted = if choices.encrypt { "encrypted" } else { "" };
    add(finish(title, &["kernel", encrypted]));
    if uefi {
        add(finish(title, &["refind"]));
    } else {
        add(finish(title, &["grub", disk, encrypted]));
    }
    let title = "Finishing";
    add(finish(title, &["snapshots", user]));
    add(finish(title, &["services"]));
    add(finish(title, &["firewall"]));
    Ok(steps)
}
