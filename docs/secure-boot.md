# Secure Boot

BOS can run with Secure Boot on. It uses its own keys (created on your
machine at install or enrollment time) via `sbctl`, not a Microsoft-signed
shim. Enrolling Microsoft's keys alongside BOS's own means a dual-booted
Windows and firmware updates from fwupd still verify.

There are two ways to get there. Pick one before you boot the USB stick.

## First: the installer USB is not signed

The BOS ISO bootloader is not signed with a vendor or Microsoft key, so a
machine with factory Secure Boot **on** will refuse to boot it. That is
expected, not a broken download. You have two options:

- **Simplest (Secure Boot off):** turn Secure Boot off in firmware setup,
  boot the USB, and install normally. BOS runs with Secure Boot off.
  You can turn it on later with the steps in "After installing" below.
- **Automatic (Secure Boot on from the first boot):** in firmware setup,
  clear the Secure Boot keys so the firmware enters Setup Mode, then boot
  the USB and install. The installer detects Setup Mode, enrolls BOS keys,
  and signs the boot menu and both kernels. Updates keep working
  because `sbctl` re-signs them automatically.

Firmware key names and menus vary by vendor (Del, F2, or F10 usually opens
setup). Clearing keys may be labelled "Erase Secure Boot keys", "Clear PK",
"Setup Mode", or selecting "Other"/"Custom" keys with none enrolled. On a
dual-boot Windows disk, clearing keys can make BitLocker ask for its
recovery key at the next Windows boot.

## Checking your state

Any time, read-only:

```sh
bos-secureboot-enable --status
```

Example output:

```
state=off
setup_mode=false
secure_boot=false
keys_present=false
signed=no
```

| `state=` | Meaning | What to do |
|----------|---------|------------|
| `enrolled` | BOS keys are in firmware, Secure Boot on | Nothing. Updates re-sign automatically. |
| `setup-mode` | No keys in firmware yet | Run `sudo bos-secureboot-enable`, then enable Secure Boot in firmware. |
| `off` | Factory keys present, Secure Boot off | Finish the "After installing" steps below. |
| `bios` | Booted via BIOS/CSM | Secure Boot does not apply. |
| `unknown` | Could not read firmware state | Run `sudo sbctl status` and check efivars access. |

`signed=` is `yes` only when the boot menu and every installed kernel verify
against the keys on disk.

## After installing (Secure Boot off path)

UEFI systems installed with the current installer start with rEFInd. There is no
GRUB on them to rebuild: rEFInd and the kernels beside it are signed. What is
said about GRUB below is for older installs.

1. Reboot into firmware setup and clear the Secure Boot keys as described
   above (Setup Mode). Save and exit.
2. Boot into BOS and run:

   ```sh
   sudo bos-secureboot-enable
   ```

   This creates keys if needed, enrolls them plus Microsoft's, rebuilds
   both GRUB copies (NVRAM entry and removable fallback) with the Setup
   Mode flags (`--disable-shim-lock`, `--sbat /usr/share/grub/sbat.csv`,
   explicit modules), signs both GRUB copies and every kernel (`linux`
   and `linux-lts`), and verifies each file. It is safe to re-run.

   The rebuild matters because installs done outside Setup Mode (with
   Secure Boot off) built GRUB without those flags: no
   `--disable-shim-lock`, no SBAT, and no explicit module list. Signing
   that plain GRUB can produce a binary that refuses to boot once Secure
   Boot is enabled, so `bos-secureboot-enable` rebuilds it before signing.
3. Reboot into firmware setup and set Secure Boot to **Enabled**.
4. Boot BOS normally. Confirm with `bos-secureboot-enable --status`
   (`state=enrolled`, `signed=yes`).

Preview without changing anything: `bos-secureboot-enable --dry-run`.

## Back up your keys

Your Secure Boot keys live in `/var/lib/sbctl/keys` on the BOS disk.
Kernel and GRUB updates are signed with them. Copy that directory
somewhere safe (for example a USB stick) after enrolling. If the keys are
lost, Secure Boot has to be cleared and re-enrolled from scratch.

## Recovery and Secure Boot

`bos-rescue` detects sbctl keys in the target system. When they are
present it rebuilds GRUB with the same signing flags the installer uses
and re-signs GRUB and the kernels afterwards, so rescuing an enrolled
machine does not leave it unsigned. With no keys present it installs an
unsigned GRUB and says so: use that machine with Secure Boot off, or
enroll afterwards with `bos-secureboot-enable`.

The installer records what it did to `/var/lib/bos/secure-boot.state`
(`enrolled`, `skipped-not-setup-mode`, `signing-failed`, or `bios`). On
first login, BOS reads it (or `bos-secureboot-enable --status`) and shows
a notice only when you need to act: Secure Boot off, or signing that
failed during install. The same state is kept in
`~/.local/state/bos/secureboot-hint.json` for Settings and scripts. The
hint JSON `state` field uses only `enrolled`, `off`, or `signing-failed`
(BSET-162): both installer `skipped-not-setup-mode` and helper
`setup-mode` map to `off`, while the message still tells you to put
firmware in Setup Mode and run `bos-secureboot-enable`.
`bos-secureboot-enable --status` and `/var/lib/bos/secure-boot.state`
keep their own `setup-mode` and `skipped-not-setup-mode` values.

## Manual equivalent

`bos-secureboot-enable` wraps exactly this, in this order:

```sh
sudo sbctl create-keys                       # skip if keys already exist
sudo sbctl enroll-keys --microsoft           # firmware must be in Setup Mode
GRUB_MODULES="all_video btrfs cat configfile cryptodisk echo fat font gfxterm gcry_rijndael gcry_sha1 gcry_sha256 gcry_sha512 halt linux ls luks luks2 normal part_gpt part_msdos png reboot search search_fs_uuid tpm"
# add gcry_rmd160 to GRUB_MODULES if / is LUKS
sudo grub-install --target=x86_64-efi --efi-directory=/boot/efi \
    --bootloader-id=BOS --recheck --disable-shim-lock \
    --sbat /usr/share/grub/sbat.csv --modules="$GRUB_MODULES"
sudo grub-install --target=x86_64-efi --efi-directory=/boot/efi \
    --removable --recheck --disable-shim-lock \
    --sbat /usr/share/grub/sbat.csv --modules="$GRUB_MODULES"
sudo grub-mkconfig -o /boot/grub/grub.cfg
sudo sbctl sign -s /boot/efi/EFI/BOS/grubx64.efi
sudo sbctl sign -s /boot/efi/EFI/BOOT/BOOTX64.EFI
sudo sbctl sign -s /boot/vmlinuz-linux
sudo sbctl sign -s /boot/vmlinuz-linux-lts   # if installed
sudo sbctl sign-all -g
sudo sbctl verify /boot/vmlinuz-linux        # repeat per boot file
```

Note that `enroll-keys` fails unless the firmware is in Setup Mode, and
`sign-all -g` on its own does not add the kernels to sbctl's database:
the explicit `sign -s` lines above are what make future kernel updates
re-sign automatically.
