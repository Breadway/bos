//! What is on a disk now, as `sfdisk --json` tells it.

use serde::{Deserialize, Serialize};

use crate::{Res, fail};

pub const MIB: u64 = 1 << 20;
pub const GIB: u64 = 1 << 30;

/// Where something is, in bytes.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Region {
    pub start: u64,
    pub size: u64,
}

impl Region {
    pub fn end(self) -> u64 {
        self.start + self.size
    }

    pub fn holds(self, other: Self) -> bool {
        self.start <= other.start && other.end() <= self.end()
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Partition {
    pub number: u32,
    pub region: Region,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum Table {
    /// Nothing that is understood.
    None,
    Gpt {
        usable: Region,
        partitions: Vec<Partition>,
    },
    /// An old kind, that can only be erased.
    Other(String),
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Disk {
    pub path: String,
    pub size: u64,
    pub sector: u64,
    /// Something on it is mounted, or it is what BOS was started from.
    pub in_use: bool,
    pub table: Table,
}

#[derive(Deserialize)]
struct Dump {
    partitiontable: DumpTable,
}

#[derive(Deserialize)]
struct DumpTable {
    label: String,
    firstlba: Option<u64>,
    lastlba: Option<u64>,
    sectorsize: Option<u64>,
    #[serde(default)]
    partitions: Vec<DumpPartition>,
}

#[derive(Deserialize)]
struct DumpPartition {
    node: String,
    start: u64,
    size: u64,
}

/// `/dev/sda2` and `/dev/nvme0n1p2` are both 2.
fn number(disk: &str, node: &str) -> Option<u32> {
    let rest = node.strip_prefix(disk)?;
    rest.strip_prefix('p').unwrap_or(rest).parse().ok()
}

/// Read what `sfdisk --json` says about the disk at `path`.
pub fn read_table(path: &str, sector: u64, json: &str) -> Res<Table> {
    let dump: Dump =
        serde_json::from_str(json).map_err(|e| format!("The partitions of {path} cannot be read: {e}"))?;
    let table = dump.partitiontable;
    if table.label != "gpt" {
        return Ok(Table::Other(table.label));
    }
    let sector = table.sectorsize.unwrap_or(sector);
    let (Some(first), Some(last)) = (table.firstlba, table.lastlba) else {
        return fail(format!("The partitions of {path} cannot be read"));
    };
    let mut partitions = Vec::new();
    for part in table.partitions {
        let number = number(path, &part.node).ok_or_else(|| format!("{} is not on {path}", part.node))?;
        let region = Region {
            start: part.start * sector,
            size: part.size * sector,
        };
        partitions.push(Partition { number, region });
    }
    partitions.sort_by_key(|p| p.region.start);
    let usable = Region {
        start: first * sector,
        size: (last + 1).saturating_sub(first) * sector,
    };
    Ok(Table::Gpt { usable, partitions })
}

/// Shrink to whole MiB, as every partition should start on one.
pub fn aligned(region: Region) -> Option<Region> {
    let start = region.start.next_multiple_of(MIB);
    let end = region.end() / MIB * MIB;
    (end > start).then(|| Region {
        start,
        size: end - start,
    })
}

impl Disk {
    /// The room between partitions, without `gone`.
    pub fn free(&self, gone: Option<u32>) -> Vec<Region> {
        let Table::Gpt { usable, partitions } = &self.table else {
            return Vec::new();
        };
        let mut free = Vec::new();
        let mut at = usable.start;
        let kept = partitions
            .iter()
            .filter(|p| Some(p.number) != gone)
            .map(|p| p.region);
        let end = Region {
            start: usable.end(),
            size: 0,
        };
        for next in kept.chain([end]) {
            if next.start > at {
                free.extend(aligned(Region {
                    start: at,
                    size: next.start - at,
                }));
            }
            at = at.max(next.end());
        }
        free
    }
}
