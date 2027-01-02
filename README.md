# BOS: Bread Operating System

BOS is an Arch Linux desktop for x86-64 PCs. Boot the live USB to try the
desktop, then use the **BOS Installer** to install it on your machine.

## The desktop

**Knead** is Bread’s Wayland compositor. It manages windows, workspaces and
displays. **bread-shell** brings the panel, launcher and system controls
together in one place.

The rebuilt Bread apps cover everyday tasks: browse the web with **breadweb**,
manage files with **breadbin**, write with **breadedit** or open a project in
**breadcode**. The exact mix of apps varies by [ISO build](iso/bread-lockfile.toml).

## Try or install BOS

Check [hardware support](docs/hardware.md) first. BOS targets AMD and Intel
graphics. NVIDIA is currently unsupported.

1. [Verify the ISO](docs/signed-repo.md#verify-a-release-iso), then write it to a
   USB drive and boot from it. You can also [try it in a VM](#testing-in-a-vm).
2. The **BOS Installer** opens automatically. Close it to explore the live
   desktop. Press **Super + Shift + I** to reopen it.
3. To install, back up your files, choose the target disk and review the
   installer’s list of partitions it will erase before confirming.
4. When installation finishes, remove the USB drive or detach the ISO and reboot.

Read the [Secure Boot guide](docs/secure-boot.md) before enabling enforcement.
On older UEFI systems, installs done outside Setup Mode have GRUB built without the Secure Boot flags.

## Testing in a VM

Attach the ISO as a virtual DVD. Use UEFI with Secure Boot off and a blank
virtual disk of at least 32 GiB. Eject the ISO before the first reboot.

## Recovery

If an update prevents BOS from starting, [restore a working snapshot](docs/recovery.md).
Keep a separate backup of your home directory.

## Build from source

On an Arch Linux build host, review the [build prerequisites](build-local.sh)
and [Bread app requirements](iso/bread-lockfile.toml) before running:

```sh
sudo ./build-local.sh
```

The ISO lands in `out/`. For a faster development build, use
`sudo FAST_BUILD=1 ./build-local.sh`.

| To change… | Start here |
| --- | --- |
| Installer interface or disk setup | [Rust installer workspace](installer/) |
| System packages | [Arch package list](iso/packages.x86_64) |
| Live session startup | [Live setup script](iso/airootfs/usr/local/bin/bos-live-setup) |
| Defaults for new users | [Home directory template](iso/airootfs/etc/skel/) |

[MIT license](LICENSE) · [Third-party licenses](THIRD_PARTY.md)
