#!/usr/bin/env bash
# =============================================================================
# 02 — Configuration dans le chroot (lancé automatiquement par 01)
#   locale FR, clavier AZERTY, UKI + systemd-boot, initramfs systemd/sd-encrypt,
#   utilisateur, zram, AppArmor, durcissement sysctl
# =============================================================================
set -euo pipefail
: "${LUKS_PART:?}" "${HOSTNAME_NEW:?}" "${USERNAME_NEW:?}"

# --- Heure, langue, clavier ----------------------------------------------------
ln -sf /usr/share/zoneinfo/Europe/Paris /etc/localtime
hwclock --systohc
sed -i 's/^#\(fr_FR.UTF-8 UTF-8\)/\1/; s/^#\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
locale-gen
echo "LANG=fr_FR.UTF-8" > /etc/locale.conf
printf 'KEYMAP=fr-latin9\nFONT=ter-v24n\n' > /etc/vconsole.conf

mkdir -p /etc/X11/xorg.conf.d
cat > /etc/X11/xorg.conf.d/00-keyboard.conf <<'EOF'
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "fr"
    Option "XkbVariant" "latin9"
EndSection
EOF

echo "$HOSTNAME_NEW" > /etc/hostname
cat > /etc/hosts <<EOF
127.0.0.1   localhost
::1         localhost
127.0.1.1   ${HOSTNAME_NEW}.localdomain ${HOSTNAME_NEW}
EOF

sed -i 's/^#Color/Color/; s/^#ParallelDownloads.*/ParallelDownloads = 5/' /etc/pacman.conf

# --- Initramfs systemd + déverrouillage LUKS -----------------------------------
sed -i 's/^HOOKS=.*/HOOKS=(base systemd autodetect microcode modconf kms keyboard sd-vconsole block sd-encrypt filesystems fsck)/' \
  /etc/mkinitcpio.conf

LUKS_UUID="$(blkid -s UUID -o value "$LUKS_PART")"
# Le jeton TPM2 (enrôlé en 04) est utilisé automatiquement par systemd-cryptsetup
echo "rd.luks.name=${LUKS_UUID}=root root=/dev/mapper/root rootflags=subvol=@ rw quiet lsm=landlock,lockdown,yama,integrity,apparmor,bpf" \
  > /etc/kernel/cmdline

# --- Images noyau unifiées (UKI) : noyau + initramfs + cmdline en un .efi signable
mkdir -p /boot/EFI/Linux
for k in linux linux-lts; do
  cat > "/etc/mkinitcpio.d/${k}.preset" <<EOF
ALL_kver="/boot/vmlinuz-${k}"
PRESETS=('default')
default_uki="/boot/EFI/Linux/arch-${k}.efi"
EOF
done
rm -f /boot/initramfs-*.img

# --- Chargeur de démarrage systemd-boot ---------------------------------------
bootctl install
cat > /boot/loader/loader.conf <<'EOF'
default arch-linux.efi
timeout 3
console-mode max
editor no
EOF
mkinitcpio -P

# --- Utilisateur ----------------------------------------------------------------
useradd -m -G wheel -s /bin/bash "$USERNAME_NEW"
echo ">>> Mot de passe de session pour $USERNAME_NEW :"
until passwd "$USERNAME_NEW"; do echo "Réessaie."; done
echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
chmod 440 /etc/sudoers.d/10-wheel
passwd -l root   # pas de connexion root directe : tout passe par sudo

# --- zram (swap compressé en RAM, prioritaire sur le swapfile) ------------------
cat > /etc/systemd/zram-generator.conf <<'EOF'
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
swap-priority = 100
EOF

# --- Durcissement noyau ---------------------------------------------------------
cat > /etc/sysctl.d/99-durcissement.conf <<'EOF'
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2
kernel.kexec_load_disabled = 1
kernel.yama.ptrace_scope = 1
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv6.conf.all.accept_source_route = 0
net.ipv4.tcp_syncookies = 1
EOF

# Adresse MAC aléatoire sur les Wi-Fi (limite le pistage)
mkdir -p /etc/NetworkManager/conf.d
cat > /etc/NetworkManager/conf.d/10-mac-aleatoire.conf <<'EOF'
[device]
wifi.scan-rand-mac-address=yes
[connection]
wifi.cloned-mac-address=stable
ethernet.cloned-mac-address=stable
EOF

# --- Services -------------------------------------------------------------------
systemctl enable NetworkManager systemd-timesyncd fstrim.timer \
  apparmor power-profiles-daemon fwupd-refresh.timer
pacman -Q thermald &>/dev/null && systemctl enable thermald   # processeurs Intel

# --- Pare-feu actif DÈS LE PREMIER DÉMARRAGE (entrées refusées, sorties permises)
sed -i 's/^DEFAULT_INPUT_POLICY=.*/DEFAULT_INPUT_POLICY="DROP"/;
        s/^DEFAULT_OUTPUT_POLICY=.*/DEFAULT_OUTPUT_POLICY="ACCEPT"/' /etc/default/ufw
sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf
systemctl enable ufw

echo "=== 02 terminé ==="
