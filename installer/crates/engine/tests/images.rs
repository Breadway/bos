//! Runs the partition steps for real, on image files that are made here.

use std::{
    fs::{self, File, OpenOptions},
    io::Write,
    os::unix::fs::FileExt,
    path::PathBuf,
    process::{Command, Stdio},
};

use bos_install::{
    disk::{Disk, GIB, MIB, Region, Table, read_table},
    layout::{Firmware, Ids, LEAST, Layout, Place, plan},
    step::Input,
};

const SIZE: u64 = 64 * GIB;

struct Image(PathBuf);

impl Drop for Image {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

fn sfdisk(command: &[&str], input: &str) -> String {
    let mut child = Command::new("sfdisk")
        .args(command)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    child.stdin.take().unwrap().write_all(input.as_bytes()).unwrap();
    let done = child.wait_with_output().unwrap();
    assert!(
        done.status.success(),
        "{command:?}: {}",
        String::from_utf8_lossy(&done.stderr)
    );
    String::from_utf8(done.stdout).unwrap()
}

impl Image {
    fn new(name: &str, table: &str) -> Self {
        let path = std::env::temp_dir().join(format!("bos-install-{}-{name}.img", std::process::id()));
        File::create(&path).unwrap().set_len(SIZE).unwrap();
        let image = Self(path);
        if !table.is_empty() {
            sfdisk(&[image.path()], table);
        }
        image
    }

    fn path(&self) -> &str {
        self.0.to_str().unwrap()
    }

    fn disk(&self) -> Disk {
        let said = Command::new("sfdisk")
            .args(["--json", self.path()])
            .output()
            .unwrap();
        let table = if said.status.success() {
            read_table(self.path(), 512, &String::from_utf8(said.stdout).unwrap()).unwrap()
        } else {
            Table::None
        };
        Disk {
            path: self.path().into(),
            size: SIZE,
            sector: 512,
            in_use: false,
            table,
        }
    }

    fn follow(&self, layout: &Layout) {
        for step in layout.steps.iter().filter(|s| s.command[0] == "sfdisk") {
            let words: Vec<&str> = step.command[1..].iter().map(String::as_str).collect();
            let Input::Text(text) = &step.input else {
                sfdisk(&words, "");
                continue;
            };
            sfdisk(&words, text);
        }
    }

    /// The start, middle and end of a region.
    fn samples(&self, region: Region) -> [Vec<u8>; 3] {
        let file = File::open(&self.0).unwrap();
        [region.start, region.start + region.size / 2, region.end() - MIB].map(|at| {
            let mut bytes = vec![0; MIB as usize];
            file.read_exact_at(&mut bytes, at).unwrap();
            bytes
        })
    }

    fn mark(&self, region: Region, with: u8) {
        let file = OpenOptions::new().write(true).open(&self.0).unwrap();
        for at in [region.start, region.start + region.size / 2, region.end() - MIB] {
            file.write_all_at(&vec![with; MIB as usize], at).unwrap();
        }
    }
}

fn ids() -> Ids {
    Ids {
        boot: "11111111-2222-4333-8444-555555555555".into(),
        root: "66666666-7777-4888-8999-AAAAAAAAAAAA".into(),
    }
}

fn parts(disk: &Disk) -> Vec<(u32, Region)> {
    let Table::Gpt { partitions, .. } = &disk.table else {
        panic!("not GPT")
    };
    partitions.iter().map(|p| (p.number, p.region)).collect()
}

/// Like a laptop with Windows: a small boot partition, a reserved one,
/// Windows, a gap, and the recovery partition at the end.
const WINDOWS: &str = "label: gpt
start=2048, size=204800, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B
start=206848, size=32768, type=E3C9E316-0B5C-4DB8-817D-F92DF00215AE
start=239616, size=62914560, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7
start=132120576, size=1048576, type=DE94BBA4-06D1-4D40-A16A-BFD50179D6AC
";

#[test]
fn beside_windows_nothing_else_changes() {
    let image = Image::new("beside", WINDOWS);
    let before = image.disk();
    for (n, region) in parts(&before) {
        image.mark(region, n as u8);
    }
    let samples: Vec<_> = parts(&before).iter().map(|(_, r)| image.samples(*r)).collect();
    let gap = *before.free(None).iter().max_by_key(|r| r.size).unwrap();
    let layout = plan(&before, Place::Free(gap), Firmware::Uefi, &ids()).unwrap();
    assert!(layout.erased.is_empty());
    image.follow(&layout);

    let after = image.disk();
    let new: Vec<_> = parts(&after)
        .into_iter()
        .filter(|p| !parts(&before).contains(p))
        .collect();
    assert_eq!(parts(&after).len(), 6);
    assert_eq!(new.len(), 2);
    assert!(new.iter().all(|(_, r)| gap.holds(*r) && r.start % MIB == 0));
    assert_eq!(new[0].1.size, GIB);
    for ((_, region), old) in parts(&before).iter().zip(&samples) {
        assert!(image.samples(*region) == *old, "a partition of Windows changed");
    }
}

#[test]
fn a_partition_can_be_replaced() {
    let image = Image::new("instead", WINDOWS);
    let before = image.disk();
    for (n, region) in parts(&before) {
        image.mark(region, n as u8);
    }
    let kept: Vec<_> = parts(&before).into_iter().filter(|(n, _)| *n != 3).collect();
    let samples: Vec<_> = kept.iter().map(|(_, r)| image.samples(*r)).collect();
    let layout = plan(&before, Place::Instead(3), Firmware::Uefi, &ids()).unwrap();
    assert_eq!(layout.erased, [format!("Partition 3 of {}", image.path())]);
    image.follow(&layout);
    let after = parts(&image.disk());
    assert!(kept.iter().all(|p| after.contains(p)));
    assert_eq!(after.len(), 5);
    for ((_, region), old) in kept.iter().zip(&samples) {
        assert!(image.samples(*region) == *old, "another partition changed");
    }
}

#[test]
fn a_whole_disk_is_used_to_the_end() {
    for (name, table, firmware, first) in [
        ("empty", "", Firmware::Uefi, GIB),
        ("over-windows", WINDOWS, Firmware::Uefi, GIB),
        (
            "bios",
            "label: dos\nstart=2048, size=204800, type=7\n",
            Firmware::Bios,
            MIB,
        ),
    ] {
        let image = Image::new(name, table);
        let layout = plan(&image.disk(), Place::Whole, firmware, &ids()).unwrap();
        image.follow(&layout);
        let after = parts(&image.disk());
        assert_eq!(after.len(), 2, "{name}");
        assert_eq!(
            after[0].1,
            Region {
                start: MIB,
                size: first
            },
            "{name}"
        );
        assert!(after[1].1.end() >= SIZE - 2 * MIB, "{name}");
        let said = sfdisk(&["--json", image.path()], "");
        assert!(said.contains(&ids().boot) && said.contains(&ids().root), "{name}");
        assert!(layout.root.ends_with("/66666666-7777-4888-8999-aaaaaaaaaaaa"));
    }
}

#[test]
fn what_is_not_safe_is_refused() {
    let image = Image::new("refused", WINDOWS);
    let disk = image.disk();
    let windows = parts(&disk)[2].1;
    let no = |disk: &Disk, place, firmware| plan(disk, place, firmware, &ids()).unwrap_err();
    assert!(no(&disk, Place::Free(windows), Firmware::Uefi).contains("not free"));
    let gap = *disk.free(None).iter().max_by_key(|r| r.size).unwrap();
    let over = Region {
        start: gap.start - MIB,
        ..gap
    };
    assert!(no(&disk, Place::Free(over), Firmware::Uefi).contains("not free"));
    let small = Region {
        size: LEAST - MIB,
        ..gap
    };
    assert!(no(&disk, Place::Free(small), Firmware::Uefi).contains("at least"));
    assert!(no(&disk, Place::Instead(1), Firmware::Uefi).contains("at least"));
    assert!(no(&disk, Place::Instead(9), Firmware::Uefi).contains("not there"));
    assert!(no(&disk, Place::Free(gap), Firmware::Bios).contains("whole disk"));
    let busy = Disk {
        in_use: true,
        ..disk.clone()
    };
    assert!(no(&busy, Place::Whole, Firmware::Uefi).contains("in use"));
    let old = Disk {
        table: Table::Other("dos".into()),
        ..disk
    };
    assert!(no(&old, Place::Free(gap), Firmware::Uefi).contains("old kind"));
}
