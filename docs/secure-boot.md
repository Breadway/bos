# Secure Boot on BOS

Secure Boot is optional and applies to UEFI systems. **Keep it disabled until
you have verified the boot files and the keys your firmware trusts.** Legacy
BIOS installs use GRUB and skip enrollment.

## Before changing firmware settings

Save your recovery keys, especially for Windows BitLocker, and check how to
restore the manufacturer's keys. Clearing firmware keys can prevent other
operating systems or expansion cards from starting. Disabling Secure Boot
and entering Setup Mode are separate operations.

## What the installer does

In UEFI Setup Mode, the [installer](../installer/crates/engine/src/finish.sh)
uses `sbctl` to create keys and enroll them alongside Microsoft's certificates.
Otherwise it skips enrollment. The [rEFInd installer](../iso/airootfs/usr/local/bin/bos-refind-install)
uses available signing keys for rEFInd, the fallback loader and kernel copies
on the EFI system partition.

## Check an installed system

```sh
cat /var/lib/bos/secure-boot.state
sudo sbctl status
sudo sbctl verify
```

The first command reports the **installation result**. The other two check
current firmware state and boot files.

| Installation result | What to do |
| --- | --- |
| `bios` | No UEFI Secure Boot support on this installation. |
| `skipped-not-setup-mode` | Leave enforcement off. The installer did not enroll BOS keys. |
| `signing-failed` | Keep enforcement off and inspect the installation log. |
| `enrolled` | Check the signatures below before enabling enforcement. |

Check the files under `/boot/efi/EFI/`: `refind/refind_x64.efi`,
`BOOT/BOOTX64.EFI` and each `BOS/kernel/vmlinuz-*` you plan to boot.
Confirm the signing key is trusted by the firmware. If any file is missing,
unsigned or unverified, keep Secure Boot off.

**Existing installations:** the `bos-secureboot-enable` helper still has a
GRUB-specific signing path. Its success alone cannot confirm that the rEFInd
files above are ready. Avoid running GRUB reinstall commands on a rEFInd system.

### Older UEFI installations with GRUB

`bos-secureboot-enable` rebuilds GRUB before signing it.
The rebuild matters because installs done outside Setup Mode can lack the
embedded modules needed under Secure Boot. The helper passes
`--sbat /usr/share/grub/sbat.csv --modules=...` to `grub-install` for both
boot paths. See the [helper](../iso/airootfs/usr/local/bin/bos-secureboot-enable)
for the complete module list.

## After updates

Run `sudo sbctl verify` after kernel or bootloader updates.
If the machine stops booting after enabling Secure Boot, disable it again in
firmware and recheck the files. Keep a private, offline backup of your signing
keys. Never include private keys in a support report.
