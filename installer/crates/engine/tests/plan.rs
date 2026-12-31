use bos_install::{
    disk::{Disk, Table, GIB},
    layout::{self, Firmware, Ids, Place},
    step::{Input, Secret, Step},
    system::{fstab, plan, Choices, FsIds, TARGET},
};

fn choices() -> Choices {
    Choices {
        firmware: Firmware::Uefi,
        encrypt: false,
        locale: "en_AU.UTF-8".into(),
        layout: "au".into(),
        keymap: "us".into(),
        zone: "Australia/Perth".into(),
        host: "toaster".into(),
        user: "alice".into(),
        full_name: "Alice Example".into(),
        sources: vec!["/run/airootfs.sfs".into()],
    }
}

fn ids() -> FsIds {
    FsIds {
        boot: "1a2b3c4d".into(),
        root: "aaaaaaaa-1111-4222-8333-444444444444".into(),
        luks: "bbbbbbbb-1111-4222-8333-444444444444".into(),
    }
}

fn steps(choices: &Choices) -> Vec<Step> {
    let disk = Disk {
        path: "/dev/sdz".into(),
        size: 100 * GIB,
        sector: 512,
        in_use: false,
        table: Table::None,
    };
    let parts = Ids {
        boot: "boot".into(),
        root: "root".into(),
    };
    let layout = layout::plan(&disk, Place::Whole, choices.firmware, &parts).unwrap();
    plan(choices, "/dev/sdz", &layout, &ids()).unwrap()
}

fn at(steps: &[Step], words: &[&str]) -> usize {
    let found = steps
        .iter()
        .position(|s| words.iter().all(|w| s.command.iter().any(|c| c == w)));
    found.unwrap_or_else(|| panic!("no step has {words:?}"))
}

#[test]
fn user_belongs_to_gamemode_group() {
    let steps = steps(&choices());
    let step = &steps[at(&steps, &["useradd", "alice"])];
    assert!(
        step.command
            .iter()
            .any(|arg| arg.split(',').any(|group| group == "gamemode")),
        "{:?}",
        step.command
    );
}

#[test]
fn everything_comes_in_order() {
    let steps = steps(&choices());
    let order = [
        at(&steps, &["sfdisk"]),
        at(&steps, &["mkfs.btrfs"]),
        at(&steps, &["umount", TARGET]),
        at(&steps, &["mount", "/mnt/bos/boot/efi"]),
        at(&steps, &["unsquashfs"]),
        at(&steps, &["locale-gen"]),
        at(&steps, &["useradd", "alice"]),
        at(&steps, &["chpasswd"]),
    ];
    assert!(order.is_sorted(), "{order:?}");
}

#[test]
fn the_chosen_language_is_generated() {
    let steps = steps(&choices());
    let written = &steps[at(&steps, &["/mnt/bos/etc/locale.gen"])].input;
    assert_eq!(
        *written,
        Input::Text("en_AU.UTF-8 UTF-8\nen_US.UTF-8 UTF-8\n".into())
    );
}

#[test]
fn passwords_are_only_named() {
    let secret = Choices {
        encrypt: true,
        ..choices()
    };
    let steps = steps(&secret);
    assert_eq!(
        steps[at(&steps, &["luksFormat", "luks2"])].input,
        Input::Secret(Secret::Disk)
    );
    assert_eq!(
        steps[at(&steps, &["chpasswd"])].input,
        Input::Login("alice".into())
    );
    assert!(at(&steps, &["open"]) < at(&steps, &["mkfs.btrfs", "/dev/mapper/bos-root"]));
    let bios = Choices {
        firmware: Firmware::Bios,
        ..secret
    };
    let steps = self::steps(&bios);
    at(&steps, &["luksFormat", "luks1"]);
    assert!(!steps.iter().any(|s| s.command[0] == "mkfs.fat"));
}

#[test]
fn the_table_of_filesystems_names_every_volume() {
    let text = fstab(&choices(), &ids());
    for at in [" / ", " /home ", " /.snapshots ", " /var/log ", " /var/cache "] {
        assert_eq!(text.matches(at).count(), 1, "{at}");
    }
    assert!(text.contains("UUID=1A2B-3C4D /boot/efi vfat"));
}

#[test]
fn odd_answers_are_refused() {
    let base = choices();
    let layout = layout::Layout {
        steps: vec![],
        boot: "b".into(),
        root: "r".into(),
        erased: vec![],
    };
    let bad = [
        Choices {
            user: "root".into(),
            ..base.clone()
        },
        Choices {
            user: "Alice".into(),
            ..base.clone()
        },
        Choices {
            user: "-x".into(),
            ..base.clone()
        },
        Choices {
            user: "a b".into(),
            ..base.clone()
        },
        Choices {
            host: "a.b".into(),
            ..base.clone()
        },
        Choices {
            full_name: "a:b".into(),
            ..base.clone()
        },
        Choices {
            zone: "../../etc/shadow".into(),
            ..base.clone()
        },
        Choices {
            locale: "en_AU".into(),
            ..base.clone()
        },
    ];
    for choices in bad {
        assert!(
            plan(&choices, "/dev/sdz", &layout, &ids()).is_err(),
            "{choices:?}"
        );
    }
    assert!(plan(&base, "/dev/sdz", &layout, &ids()).is_ok());
}
