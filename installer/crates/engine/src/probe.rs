//! What this computer has. Nothing here writes to a disk.

use std::{fs, path::Path, process::Command};

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::{
    Res,
    disk::{Disk, Region, Table, read_table},
    fail,
    layout::{Firmware, Ids, LEAST},
    system::FsIds,
};

/// A partition, for showing.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Shown {
    pub number: u32,
    pub region: Region,
    /// Such as `ntfs`, or nothing.
    pub kind: String,
    pub label: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Found {
    pub disk: Disk,
    pub model: String,
    pub removable: bool,
    pub parts: Vec<Shown>,
}

impl Found {
    /// Free places that BOS fits in.
    pub fn room(&self) -> Vec<Region> {
        let mut free = self.disk.free(None);
        free.retain(|r| r.size >= LEAST);
        free
    }
}

fn said(command: &[&str]) -> Res<String> {
    let name = command[0];
    let done = Command::new(name)
        .args(&command[1..])
        .env("LC_ALL", "C.UTF-8")
        .output()
        .map_err(|e| format!("{name} could not be run: {e}"))?;
    if !done.status.success() {
        return fail(format!(
            "{name}: {}",
            String::from_utf8_lossy(&done.stderr).trim()
        ));
    }
    String::from_utf8(done.stdout).map_err(|e| format!("{name}: {e}"))
}

pub fn firmware() -> Firmware {
    if Path::new("/sys/firmware/efi").exists() {
        Firmware::Uefi
    } else {
        Firmware::Bios
    }
}

fn text(value: &Value) -> String {
    value.as_str().unwrap_or_default().trim().to_owned()
}

/// Mounted, used for swap, or opened by something: itself or a part of it.
fn in_use(device: &Value) -> bool {
    device["mountpoints"]
        .as_array()
        .into_iter()
        .flatten()
        .any(Value::is_string)
        || device["type"] == "crypt"
        || device["type"] == "lvm"
        || device["children"].as_array().into_iter().flatten().any(in_use)
}

pub fn disks() -> Res<Vec<Found>> {
    let columns = "PATH,TYPE,SIZE,LOG-SEC,RO,RM,HOTPLUG,MODEL,MOUNTPOINTS,FSTYPE,LABEL,PARTN";
    // Without --tree, partitions are not listed under their disk, and a disk
    // that is in use looks as if it were not.
    read_disks(
        &said(&["lsblk", "--json", "--bytes", "--tree=PATH", "--output", columns])?,
        &|path| {
            // A disk without a table is an error to sfdisk.
            said(&["sfdisk", "--json", path]).ok()
        },
    )
}

fn read_disks(listed: &str, table: &dyn Fn(&str) -> Option<String>) -> Res<Vec<Found>> {
    let listed: Value = serde_json::from_str(listed).map_err(|e| format!("The disks cannot be read: {e}"))?;
    let all = || listed["blockdevices"].as_array().into_iter().flatten();
    if all().any(|device| device["type"] == "part") {
        return fail("The disks cannot be read: a partition is listed without its disk");
    }
    let mut found = Vec::new();
    for device in all() {
        let (path, size) = (text(&device["path"]), device["size"].as_u64().unwrap_or(0));
        let ours = ["/dev/zram", "/dev/loop", "/dev/fd"]
            .iter()
            .any(|p| path.starts_with(p));
        if device["type"] != "disk" || device["ro"] == true || size == 0 || ours {
            continue;
        }
        let sector = device["log-sec"].as_u64().unwrap_or(512);
        let table = match table(&path) {
            Some(json) => read_table(&path, sector, &json)?,
            None => Table::None,
        };
        let mut parts = Vec::new();
        if let Table::Gpt { partitions, .. } = &table {
            let children = || device["children"].as_array().into_iter().flatten();
            for part in partitions {
                let about = children().find(|c| c["partn"].as_u64() == Some(part.number.into()));
                let about = about.unwrap_or(&Value::Null);
                parts.push(Shown {
                    number: part.number,
                    region: part.region,
                    kind: text(&about["fstype"]),
                    label: text(&about["label"]),
                });
            }
        }
        found.push(Found {
            model: text(&device["model"]),
            removable: device["rm"] == true || device["hotplug"] == true,
            disk: Disk {
                in_use: in_use(device),
                path,
                size,
                sector,
                table,
            },
            parts,
        });
    }
    Ok(found)
}

fn uuid() -> Res<String> {
    let text = fs::read_to_string("/proc/sys/kernel/random/uuid");
    text.map(|t| t.trim().to_owned())
        .map_err(|e| format!("No id could be made: {e}"))
}

pub fn new_ids() -> Res<(Ids, FsIds)> {
    let boot = uuid()?;
    let short = boot[..8].to_owned();
    let parts = Ids { boot, root: uuid()? };
    let filesystems = FsIds {
        boot: short,
        root: uuid()?,
        luks: uuid()?,
    };
    Ok((parts, filesystems))
}

/// The packed system. It moves when the USB stick is copied to memory.
pub fn source() -> Res<String> {
    let places = [
        "/run/archiso/copytoram/airootfs.sfs",
        "/run/archiso/bootmnt/arch/x86_64/airootfs.sfs",
    ];
    let there = places.iter().find(|p| Path::new(p).is_file());
    there
        .map(|p| (*p).to_owned())
        .ok_or_else(|| "BOS was not found on the USB stick".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_disk_with_something_mounted_is_in_use() {
        let disk = |children: &str| {
            let text = format!(
                r#"{{"blockdevices":[{{"path":"/dev/sda","type":"disk","size":9,"log-sec":512,"ro":false,
                "rm":false,"hotplug":false,"model":"A","mountpoints":[null],"children":[{children}]}}]}}"#
            );
            read_disks(&text, &|_| None).unwrap()[0].disk.in_use
        };
        let part = |at: &str, more: &str| {
            format!(r#"{{"path":"/dev/sda1","type":"part","mountpoints":[{at}]{more}}}"#)
        };
        assert!(!disk(&part("null", "")));
        assert!(disk(&part("\"/\"", "")));
        assert!(disk(&part("\"[SWAP]\"", "")));
        let opened = r#","children":[{"path":"/dev/mapper/x","type":"crypt","mountpoints":[null]}]"#;
        assert!(disk(&part("null", opened)));
    }

    #[test]
    fn a_flat_list_is_refused() {
        let flat = r#"{"blockdevices":[{"path":"/dev/sda","type":"disk","size":9,"mountpoints":[null]},
            {"path":"/dev/sda1","type":"part","mountpoints":["/"]}]}"#;
        assert!(read_disks(flat, &|_| None).is_err());
    }

    #[test]
    fn the_disk_these_tests_run_from_is_in_use() {
        // In a container there may be no disk to see.
        if let Ok(found) = disks()
            && !found.is_empty()
            && fs::read_to_string("/proc/mounts")
                .is_ok_and(|m| found.iter().any(|f| m.contains(&f.disk.path)))
        {
            assert!(found.iter().any(|f| f.disk.in_use));
        }
    }
}
