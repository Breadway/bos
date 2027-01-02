# Can this PC run BOS?

Try the live desktop before installing. Check that Knead starts, your displays
work at the expected resolution, and you can use the keyboard, network and audio.

| Component | What to check |
| --- | --- |
| CPU | x86-64. Apple Silicon cannot boot this image. |
| Graphics | AMD and Intel are the targets. NVIDIA is unsupported. |
| Intel Macs with T2 | External boot requires a firmware change. The built-in keyboard and trackpad need kernel support absent from the ISO. |
| Virtual machines | Use UEFI to test the default boot path. Give the VM a virtual GPU and a disposable disk. |
| Storage | Allow at least 21 GiB: 1 GiB for boot files and 20 GiB for the system. Leave extra room for apps, updates and snapshots. |

## Choose how to install

**Back up your files first.** Check the disk model and size in the BOS
Installer before confirming any changes.

- **Alongside Windows:** boot the USB in UEFI mode. In Windows Disk Management,
  shrink the Windows volume first. Leave at least 21 GiB together as unallocated
  space. The installer creates a separate boot partition for BOS.
- **Whole disk:** the installer erases the selected disk. This is the only
  option on legacy BIOS systems.

UEFI installs use rEFInd. Legacy BIOS installs use GRUB. Read the
[Secure Boot guide](secure-boot.md) before changing firmware settings.

BOS uses compressed RAM for swap (zram). The installer does not configure
disk-backed swap or hibernation.

## Test in a VM

Attach the ISO as a virtual DVD. After installation, eject it and boot from
the virtual disk. Check that you can sign in and open the launcher. A working
live session alone does not test the installed bootloader.

[Installation steps](../README.md) · [Snapshot recovery](recovery.md) ·
[Installer disk layout](../installer/crates/engine/src/layout.rs)
