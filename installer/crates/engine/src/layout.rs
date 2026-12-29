//! Where BOS goes on a disk. It always gets a boot partition of its own, as the
//! one Windows makes is too small for our kernels. No other partition is
//! written to.

use serde::{Deserialize, Serialize};

use crate::{
    Res,
    disk::{Disk, GIB, MIB, Region, Table, aligned},
    fail,
    step::{Input, Step},
};

const BOOT: u64 = GIB;
const LEAST_ROOT: u64 = 20 * GIB;
/// The least room BOS can be put in.
pub const LEAST: u64 = BOOT + LEAST_ROOT;

const TYPE_EFI: &str = "C12A7328-F81F-11D2-BA4B-00A0C93EC93B";
const TYPE_BIOS: &str = "21686148-6449-6E6F-744E-656564454649";
const TYPE_ROOT: &str = "4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Firmware {
    Uefi,
    Bios,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Place {
    /// Everything on the disk goes.
    Whole,
    /// Room that nothing uses.
    Free(Region),
    /// This partition goes, and BOS takes its room.
    Instead(u32),
}

/// Chosen beforehand, so that the plan already says what will be where.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Ids {
    pub boot: String,
    pub root: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Layout {
    pub steps: Vec<Step>,
    /// Where to find the new partitions.
    pub boot: String,
    pub root: String,
    /// Said to the user before anything starts.
    pub erased: Vec<String>,
}

fn line(sector: u64, region: Region, kind: &str, uuid: &str, name: &str) -> String {
    let (start, size) = (region.start / sector, region.size / sector);
    format!("start={start}, size={size}, type={kind}, uuid={uuid}, name=\"{name}\"\n")
}

pub fn plan(disk: &Disk, place: Place, firmware: Firmware, ids: &Ids) -> Res<Layout> {
    let path = disk.path.as_str();
    if disk.in_use {
        return fail(format!("{path} is in use, so BOS cannot go there"));
    }
    if firmware == Firmware::Bios && place != Place::Whole {
        return fail("This computer starts in the old BIOS way. There, BOS can only have a whole disk.");
    }
    if ids.boot == ids.root {
        return fail("Two partitions cannot have the same id");
    }
    let mut steps = Vec::new();
    let mut erased = Vec::new();
    let room = match place {
        Place::Whole => {
            erased.push(format!("Everything on {path}"));
            // A new table keeps 1 MiB at both ends.
            aligned(Region {
                start: MIB,
                size: disk.size.saturating_sub(2 * MIB),
            })
        }
        Place::Free(region) => {
            if !matches!(disk.table, Table::Gpt { .. }) {
                return fail(format!(
                    "{path} has an old kind of partition table, so BOS can only have all of it"
                ));
            }
            if !disk.free(None).iter().any(|free| free.holds(region)) {
                return fail(format!("That part of {path} is not free any more"));
            }
            aligned(region)
        }
        Place::Instead(number) => {
            let Table::Gpt { partitions, .. } = &disk.table else {
                return fail(format!(
                    "{path} has an old kind of partition table, so BOS can only have all of it"
                ));
            };
            let Some(old) = partitions.iter().find(|p| p.number == number) else {
                return fail(format!("Partition {number} of {path} is not there any more"));
            };
            erased.push(format!("Partition {number} of {path}"));
            let remove = ["sfdisk", "--no-reread", "--delete", path, &number.to_string()];
            steps.push(Step::new("Removing the old partition", &remove));
            aligned(old.region)
        }
    };
    let room = room.filter(|room| room.size >= LEAST);
    let Some(room) = room else {
        return fail(format!("BOS needs at least {} GiB", LEAST / GIB));
    };
    let first = if firmware == Firmware::Uefi { BOOT } else { MIB };
    let boot = Region {
        start: room.start,
        size: first,
    };
    let root = Region {
        start: boot.end(),
        size: room.size - first,
    };
    let kind = match firmware {
        Firmware::Uefi => TYPE_EFI,
        Firmware::Bios => TYPE_BIOS,
    };
    let mut table = String::new();
    let mut command = vec!["sfdisk", "--no-reread", "--wipe-partitions", "always"];
    if place == Place::Whole {
        table.push_str("label: gpt\n");
        command.extend(["--wipe", "always"]);
    } else {
        command.extend(["--append", "--wipe", "never"]);
    }
    command.push(path);
    table += &line(disk.sector, boot, kind, &ids.boot, "BOS boot");
    table += &line(disk.sector, root, TYPE_ROOT, &ids.root, "BOS");
    steps.push(Step::new("Making the partitions", &command).with(Input::Text(table)));
    steps.push(Step::new("Making the partitions", &["partx", "--update", path]));
    steps.push(Step::new("Making the partitions", &["udevadm", "settle"]));
    let find = |id: &str| format!("/dev/disk/by-partuuid/{}", id.to_lowercase());
    Ok(Layout {
        steps,
        boot: find(&ids.boot),
        root: find(&ids.root),
        erased,
    })
}
