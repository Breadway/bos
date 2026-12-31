#!/usr/bin/env bash
# shellcheck disable=SC2034

iso_name="bos"
iso_label="BOS_$(date +%Y%m)"
iso_publisher="Breadway"
iso_application="Bread Operating System"
iso_version="$(date +%Y.%m.%d)"
install_dir="arch"
buildmodes=('iso')
# systemd-boot can only read files from the ESP it was launched from, so
# mkarchiso's _make_bootmode_uefi.systemd-boot copies vmlinuz + initramfs
# INTO the FAT efiboot.img on top of the copy already on ISO9660 (~244 MiB
# duplicate). uefi.grub's ESP is only EFI + shell*.efi; GRUB reads ISO9660
# directly. iso/grub/{grub,loopback}.cfg are already BOS-branded.
bootmodes=('bios.syslinux' 'uefi.grub')
arch="x86_64"
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-comp' 'xz' '-Xbcj' 'x86' '-b' '1M' '-Xdict-size' '1M')
file_permissions=(
    ["/etc/shadow"]="0:0:400"
    ["/etc/sudoers.d/99-bos-live"]="0:0:440"
    ["/etc/initcpio/install/bos-snapshot-overlay"]="0:0:755"
    ["/usr/local/bin/bos-live-setup"]="0:0:755"
    ["/usr/local/bin/bos-install"]="0:0:755"
    ["/usr/local/bin/bos-installer"]="0:0:755"
    ["/usr/local/bin/bos-refind-install"]="0:0:755"
    ["/usr/local/bin/bos-refind-kernel-sync"]="0:0:755"
    ["/usr/local/bin/bos-refind-snapshots"]="0:0:755"
    ["/usr/local/bin/bos-greeter"]="0:0:755"
    ["/usr/local/bin/knead-greeter"]="0:0:755"
    ["/usr/local/bin/knead-session"]="0:0:755"
    ["/usr/local/bin/bos-session"]="0:0:755"
    ["/usr/local/bin/bos-netcheck"]="0:0:755"
    ["/usr/local/bin/bos-update"]="0:0:755"
    ["/usr/local/bin/bos-rescue"]="0:0:755"
    ["/usr/local/bin/bos-restore-snapshot"]="0:0:755"
    ["/usr/lib/systemd/systemd-bos-snapshot-overlay"]="0:0:755"
    ["/usr/local/bin/bos-first-boot"]="0:0:755"
    ["/usr/local/bin/bos-secureboot-enable"]="0:0:755"
    ["/usr/local/bin/bos-nvidia-setup"]="0:0:755"
    ["/usr/local/bin/bos-enable-bakery-user-units"]="0:0:755"
    ["/usr/local/bin/bos-auto-brightness"]="0:0:755"
    ["/usr/local/bin/bos-power"]="0:0:755"
    ["/usr/local/bin/tlpctl"]="0:0:755"
    ["/usr/lib/systemd/system-sleep/90-bos-als-reset.sh"]="0:0:755"
)
