# Runs inside the new system, one part at a time: bash -s -- PART [WORDS...]
# A part that fails stops the installation.
set -euo pipefail
export SNAP_PAC_SKIP=y LC_ALL=C.UTF-8

note() { printf 'note: %s\n' "$*"; }

# What only the USB stick needs.
clean() {
    rm -f /etc/systemd/system/getty@tty1.service.d/autologin.conf \
        /etc/systemd/system/bos-live-setup.service \
        /etc/systemd/system/multi-user.target.wants/bos-live-setup.service \
        /usr/local/bin/bos-live-setup /usr/local/bin/bos-install /usr/local/bin/bos-installer \
        /etc/sudoers.d/99-bos-live /etc/systemd/coredump.conf.d/90-bos-live.conf \
        /etc/mkinitcpio.conf.d/archiso.conf
    local package
    for package in mkinitcpio-archiso mkinitcpio-nfs-utils memtest86+ memtest86+-efi edk2-shell syslinux; do
        pacman -Qq "$package" &>/dev/null || continue
        pacman -Rs --noconfirm "$package" >/dev/null || note "$package was not removed"
    done
}

# Lets the new system check its updates.
trust() {
    pacman-key --init
    pacman-key --populate archlinux
    pacman-key --add /etc/pacman.d/breadway-repo.asc
    pacman-key --lsign-key 56203B86A110695AE7F310934AF3323D678EB5E2
    if grep -Eq '^\[breadway-(dev|beta)\]' /etc/pacman.conf; then
        pacman-key --add /etc/pacman.d/breadway-test-repo.asc
        pacman-key --lsign-key 784821D1E0558F0195C55E3354897ACC6428255C
    fi
}

# kernel [encrypted]
kernel() {
    local dir found="" packages hooks="base systemd plymouth autodetect microcode modconf kms keyboard sd-vconsole block"
    for dir in /usr/lib/modules/*/; do
        if [[ -f $dir/vmlinuz && "$(cat "$dir/pkgbase" 2>/dev/null)" == linux ]]; then found="$dir"; fi
    done
    [[ -n $found ]] || { echo "There is no kernel in the new system"; return 1; }
    install -Dm644 "$found/vmlinuz" /boot/vmlinuz-linux
    if [[ ${1:-} == encrypted ]]; then hooks+=" sd-encrypt"; fi
    hooks+=" filesystems bos-snapshot-overlay fsck"
    sed -i "s|^HOOKS=.*|HOOKS=($hooks)|" /etc/mkinitcpio.conf
    if [[ -f /crypto_keyfile.bin ]]; then
        sed -i 's|^FILES=.*|FILES=(/crypto_keyfile.bin)|' /etc/mkinitcpio.conf
    fi
    cat > /etc/mkinitcpio.d/linux.preset <<'PRESET'
ALL_kver="/boot/vmlinuz-linux"
PRESETS=('default')
default_image="/boot/initramfs-linux.img"
PRESET
    plymouth-set-default-theme bos
    # The spare kernel comes from the USB stick, so this works offline.
    packages=(/usr/share/bos/installer-packages/linux-lts-*-x86_64.pkg.tar.zst)
    if [[ -f ${packages[0]} ]]; then
        pacman -U --noconfirm "${packages[0]}"
        rm -f /usr/share/bos/installer-packages/linux-lts-*
    fi
    mkinitcpio -P
    [[ -s /boot/initramfs-linux.img ]]
}

# Secure Boot keys are only made if the firmware is waiting for some.
refind() {
    local state=skipped-not-setup-mode waiting=False
    waiting="$(sbctl status --json 2>/dev/null | python3 -c \
        'import json, sys; print(json.load(sys.stdin).get("setup_mode", False))' 2>/dev/null)" || waiting=False
    if [[ $waiting == True ]]; then
        if sbctl create-keys && sbctl enroll-keys --microsoft; then
            state=enrolled
        else
            state=signing-failed
            note "Secure Boot keys could not be stored"
        fi
    fi
    mkdir -p /var/lib/bos
    printf 'state=%s\nsetup_mode=%s\n' "$state" "$waiting" > /var/lib/bos/secure-boot.state
    bos-refind-install
    [[ -s /boot/efi/EFI/BOS/kernel/vmlinuz-linux && -s /boot/efi/EFI/BOS/kernel/initramfs-linux-combined.img ]]
    [[ -s /boot/efi/EFI/BOOT/BOOTX64.EFI ]]
    command grep -q vmlinuz-linux /boot/efi/EFI/refind/refind.conf
    systemctl enable bos-refind-snapshots.service
}

# grub DISK [encrypted]
grub() {
    local words flags=()
    words="$(cat /etc/bos/kernel-options)"
    sed -i "s|^GRUB_CMDLINE_LINUX_DEFAULT=.*|GRUB_CMDLINE_LINUX_DEFAULT=\"$words\"|" /etc/default/grub
    # Otherwise the spare kernel, whose name sorts last, is what starts.
    echo GRUB_TOP_LEVEL=/boot/vmlinuz-linux >> /etc/default/grub
    if [[ ${2:-} == encrypted ]]; then
        echo GRUB_ENABLE_CRYPTODISK=y >> /etc/default/grub
        flags=(--modules="cryptodisk luks btrfs part_gpt")
    fi
    grub-install --target=i386-pc --recheck "${flags[@]}" "$1"
    grub-mkconfig -o /boot/grub/grub.cfg
    command grep -q vmlinuz-linux /boot/grub/grub.cfg
    systemctl enable grub-btrfsd.service
    mkdir -p /var/lib/bos
    printf 'state=bios\nsetup_mode=False\n' > /var/lib/bos/secure-boot.state
}

# snapshots USER
snapshots() {
    chmod 750 /.snapshots
    install -Dm640 /usr/share/snapper/config-templates/default /etc/snapper/configs/root
    sed -i -e 's|^TIMELINE_CREATE=.*|TIMELINE_CREATE="no"|' \
        -e 's|^NUMBER_CLEANUP=.*|NUMBER_CLEANUP="yes"|' \
        -e 's|^NUMBER_MIN_AGE=.*|NUMBER_MIN_AGE="1800"|' \
        -e 's|^NUMBER_LIMIT=.*|NUMBER_LIMIT="2-20"|' \
        -e 's|^NUMBER_LIMIT_IMPORTANT=.*|NUMBER_LIMIT_IMPORTANT="4-10"|' \
        -e 's|^FREE_LIMIT=.*|FREE_LIMIT="0.2"|' \
        -e 's|^SPACE_LIMIT=.*|SPACE_LIMIT="0.5"|' \
        -e "s|^ALLOW_USERS=.*|ALLOW_USERS=\"$1\"|" /etc/snapper/configs/root
    sed -i 's|^SNAPPER_CONFIGS=.*|SNAPPER_CONFIGS="root"|' /etc/conf.d/snapper
    snapper --no-dbus -c root setup-quota || note "snapshots are not limited by size"
    snapper --no-dbus -c root list >/dev/null
}

services() {
    local unit
    systemctl enable NetworkManager.service greetd.service snapper-cleanup.timer
    for unit in bluetooth.service systemd-timesyncd.service tlp.service fstrim.timer cups.socket \
        avahi-daemon.socket ufw.service fwupd-refresh.timer reflector.timer paccache.timer; do
        systemctl enable "$unit" || note "$unit was not enabled"
    done
    systemctl set-default graphical.target
    systemctl mask getty@tty1.service systemd-homed.service systemd-homed-activate.service \
        systemd-userdbd.service systemd-userdbd.socket systemd-nsresourced.service systemd-nsresourced.socket
    mkdir -p /etc/systemd/journald.conf.d
    cat > /etc/systemd/journald.conf.d/90-bos-journal.conf <<'JOURNAL'
[Journal]
SystemMaxUse=256M
SystemMaxFileSize=32M
RuntimeMaxUse=32M
JOURNAL
    command grep -q mdns_minimal /etc/nsswitch.conf \
        || sed -i 's/^\(hosts:[[:space:]]*\)/\1mdns_minimal [NOTFOUND=return] /' /etc/nsswitch.conf
    bos-enable-bakery-user-units
}

# Nothing may come in but printers saying where they are. ufw is not run here,
# as it would change the live system. It reads this on the first start.
firewall() {
    local rules chain net
    sed -i -e 's/^DEFAULT_INPUT_POLICY=.*/DEFAULT_INPUT_POLICY="DROP"/' \
        -e 's/^DEFAULT_OUTPUT_POLICY=.*/DEFAULT_OUTPUT_POLICY="ACCEPT"/' /etc/default/ufw
    while read -r rules chain net; do
        command grep -q -- "-A $chain -p udp --dport 5353" "$rules" && continue
        sed -i "/^### RULES ###/a \\\\n### tuple ### allow udp 5353 $net any $net in\n-A $chain -p udp --dport 5353 -j ACCEPT\n" "$rules"
        command grep -q -- "--dport 5353" "$rules"
    done <<'RULES'
/etc/ufw/user.rules ufw-user-input 0.0.0.0/0
/etc/ufw/user6.rules ufw6-user-input ::/0
RULES
    sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf
}

# desktop USER LAYOUT
desktop() {
    # As the user, so that the files stay theirs.
    runuser -u "$1" -- python3 - "$2" <<'PYTHON'
import json, pathlib, sys
for name in ("hypr", "knead"):
    path = pathlib.Path.home() / ".config" / name / "settings.json"
    if path.is_file():
        settings = json.loads(path.read_text())
        settings["kb_layout"] = sys.argv[1]
        path.write_text(json.dumps(settings, indent=2) + "\n")
PYTHON
    runuser -u "$1" -- xdg-user-dirs-update || note "the usual folders were not made"
}

"$@" </dev/null
exit
