# Hardware and recovery

## GPUs

BOS ships the generic **Mesa** stack. AMD and Intel work out of the box.

The proprietary NVIDIA driver is **not on the ISO**. NVIDIA firmware is
not on the image either (`linux-firmware-nvidia` stays commented out in
`packages.x86_64`). Default Hyprland env is vendor-neutral.

On first graphical login, `bos-first-boot` probes `lspci` / `/proc` and,
if an NVIDIA GPU is present, writes `~/.local/state/bos/nvidia-offer.json`
and notifies that the proprietary driver is not on the ISO. It does **not**
install anything.

The optional proprietary path is `bos-nvidia-setup` or the Settings →
Updates NVIDIA button. Supported Turing and newer PCI IDs select `nvidia-open`
with `nvidia-utils` for a linux-only install, or `nvidia-open-dkms` with headers
for every installed kernel when another kernel (including linux-lts) is present.
Maxwell/Pascal require manually maintained `nvidia-580xx-dkms` and
`nvidia-580xx-utils` AUR packages; automatic setup refuses them. Older and unknown
PCI IDs also stop before installation. The allowlist is pinned to NVIDIA's
595.58.03 supported-products table and must be updated for newer hardware.

`bos-nvidia-setup --dry-run` prints the detected driver/package plan without
root or changes. For example, `--dry-run --device-id 1e04 --kernel linux
--kernel linux-lts` selects DKMS plus both headers. First boot records the plan
in `nvidia-offer.json` as `driver_plan` for Settings. A real supported setup writes `~/.config/hypr/nvidia.lua`. `hyprland.lua` dofiles that
drop-in **only if the file exists**, so Mesa machines stay unchanged.
Reboot after. Installing the packages by hand without the drop-in is not
enough for a working Hyprland session.

The same probe leaves a HiDPI hint at `~/.local/state/bos/hidpi-hint.json`
when scale > 1 or the panel is dense; it never rewrites `monitors.json`.
A VM without `/dev/dri` gets a notification only.

## Compatibility and install limits

BOS is an x86-64 image. It cannot boot on Apple Silicon Macs. Intel Macs with
the T2 security chip need external boot enabled in Recovery settings. Their
keyboard and trackpad also need a patched kernel, which the BOS ISO does not
include, so they are not supported out of the box.

On UEFI, BOS can go in free space beside Windows, and the boot menu then offers
both. The installer does not shrink a Windows partition: make at least 21 GiB of
room first, with Disk Management in Windows. On BIOS, BOS takes the whole disk.

The installer offers no disk-backed swap choices. BOS uses compressed zram
swap in memory, which does not preserve a session across power loss. Disk
swap and hibernation are not supported by the installer.

## Recovery

An update that breaks the system is recovered by **reboot → the
snapshots entry of the boot menu**. Snapshot boots are writable through a
temporary overlay, so changes disappear after reboot. `snapper rollback`
will not change what the boot menu starts (`rootflags=subvol=@`).

`snapper rollback` swaps the default subvolume; the installed `grub.cfg`
still boots `@`. Pick the grub-btrfs entry so the kernel command line
matches the snapshot you want.

BOS Settings → Snapshots lists snapshot number, date, and description so
you know which GRUB entry to pick. To keep a working snapshot, run
`sudo bos-restore-snapshot <number>` while booted from it. The helper
preserves the current `@` as `@.broken-<date>`, installs the selected
snapshot as `@`, and reboots. Bakery desktop apps live under `/usr/local`
on `@`, so those same snapshots include them.

Root snapshot cleanup keeps 2-20 normal and 4-10 important snapshots when
space permits. It also tries to keep at least 20% of the filesystem free
and snapshots below 50% of filesystem space.

If the system will not boot (lost EFI entry / broken GRUB), boot the live
ISO and run `sudo bos-rescue`. It mounts `@` + the ESP and offers the same
`grub-install` NVRAM + `--removable` sequence as `post-install.sh`. When
the target has sbctl keys, it rebuilds GRUB with the Secure Boot signing
flags and re-signs GRUB and the kernels afterwards.

See the README Recovery section for the snapshot restore flow, and
[secure-boot.md](secure-boot.md) for Secure Boot enrollment, checking
state with `bos-secureboot-enable --status`, and key backup.
