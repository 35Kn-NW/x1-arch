#!/usr/bin/env bash
# =============================================================================
# 01 — Installation de base, à lancer DEPUIS L'ISO ARCH OFFICIELLE (en root)
#
# Préalables (voir README) :
#   loadkeys fr
#   iwctl  -> station wlan0 connect "MonWifi"     (ou câble Ethernet)
#   lsblk  -> vérifier le nom du disque (normalement /dev/nvme0n1)
#
# Ce script :
#   - EFFACE TOTALEMENT le disque
#   - crée ESP (1 Go, FAT32) + partition LUKS2 (argon2id)
#   - crée Btrfs + sous-volumes @ @home @var_log @var_cache @snapshots @swap
#   - installe le système de base et enchaîne sur 02 dans le chroot
# =============================================================================
set -euo pipefail

# --- Paramètres (modifiables ici ou en variables d'environnement) -------------
DISK="${DISK:-/dev/nvme0n1}"
HOSTNAME_NEW="${HOSTNAME_NEW:-archlinux}"
USERNAME_NEW="${USERNAME_NEW:-arch}"
# Swap >= RAM pour l'hibernation (RAM arrondie au Go supérieur + 4 Go). "0" = pas de swapfile
RAM_GO=$(( ( $(awk '/MemTotal/ {print $2}' /proc/meminfo) + 1048575 ) / 1048576 ))
SWAP_SIZE="${SWAP_SIZE:-$(( RAM_GO + 4 ))g}"
MOUNT_OPTS="noatime,compress=zstd:1"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# --- Vérifications -------------------------------------------------------------
[[ $EUID -eq 0 ]] || { echo "À lancer en root depuis l'ISO."; exit 1; }
[[ -d /sys/firmware/efi/efivars ]] || { echo "Pas démarré en UEFI. Vérifie le BIOS."; exit 1; }
[[ -b "$DISK" ]] || { echo "Disque $DISK introuvable (lsblk)."; exit 1; }
ping -c1 -W3 archlinux.org >/dev/null || { echo "Pas d'accès Internet."; exit 1; }

if [[ "$DISK" == *nvme* || "$DISK" == *mmcblk* ]]; then P="${DISK}p"; else P="$DISK"; fi
ESP="${P}1"
LUKS_PART="${P}2"

echo
lsblk "$DISK"
echo
echo "!!! TOUT le contenu de $DISK va être DÉTRUIT !!!"
read -rp "Tape EFFACER pour continuer : " ok
[[ "$ok" == "EFFACER" ]] || { echo "Annulé."; exit 1; }

timedatectl set-ntp true

# --- Miroirs rapides -----------------------------------------------------------
reflector --country France,Germany,Netherlands --protocol https --latest 15 \
  --sort rate --save /etc/pacman.d/mirrorlist || true
sed -i 's/^#ParallelDownloads.*/ParallelDownloads = 5/' /etc/pacman.conf

# --- Partitionnement GPT -------------------------------------------------------
wipefs -af "$DISK"
sgdisk --zap-all "$DISK"
sgdisk -n1:0:+1G -t1:ef00 -c1:ESP       "$DISK"
sgdisk -n2:0:0   -t2:8309 -c2:cryptroot "$DISK"
partprobe "$DISK"; sleep 2

# --- Chiffrement LUKS2 ---------------------------------------------------------
echo
echo ">>> Choisis la PHRASE DE PASSE LUKS (longue : 5-6 mots minimum)."
echo ">>> C'est ta clé de secours : elle restera valable même après le TPM."
cryptsetup luksFormat --type luks2 \
  --cipher aes-xts-plain64 --key-size 512 --hash sha512 \
  --pbkdf argon2id --iter-time 4000 \
  --label cryptroot \
  --verify-passphrase "$LUKS_PART"

# --allow-discards + --persistent : TRIM SSD, mémorisé dans l'en-tête LUKS2
cryptsetup open --allow-discards --persistent \
  --perf-no_read_workqueue --perf-no_write_workqueue \
  "$LUKS_PART" root

# --- Systèmes de fichiers ------------------------------------------------------
mkfs.fat -F32 -n ESP "$ESP"
mkfs.btrfs -f -L archroot /dev/mapper/root

mount /dev/mapper/root /mnt
for sv in @ @home @var_log @var_cache @snapshots @swap; do
  btrfs subvolume create "/mnt/$sv"
done
umount /mnt

mount -o "$MOUNT_OPTS,subvol=@" /dev/mapper/root /mnt
mkdir -p /mnt/{boot,home,var/log,var/cache,.snapshots,swap}
mount -o "$MOUNT_OPTS,subvol=@home"      /dev/mapper/root /mnt/home
mount -o "$MOUNT_OPTS,subvol=@var_log"   /dev/mapper/root /mnt/var/log
mount -o "$MOUNT_OPTS,subvol=@var_cache" /dev/mapper/root /mnt/var/cache
mount -o "$MOUNT_OPTS,subvol=@snapshots" /dev/mapper/root /mnt/.snapshots
mount -o "noatime,subvol=@swap"          /dev/mapper/root /mnt/swap
mount -o umask=0077 "$ESP" /mnt/boot

# --- Swapfile (hibernation) ----------------------------------------------------
if [[ "$SWAP_SIZE" != "0" ]]; then
  btrfs filesystem mkswapfile --size "$SWAP_SIZE" --uuid clear /mnt/swap/swapfile
fi

# --- Système de base -----------------------------------------------------------
# Microcode et gestion thermique selon le processeur (Intel ou AMD)
if grep -q GenuineIntel /proc/cpuinfo; then CPU_PKGS=(intel-ucode thermald)
else CPU_PKGS=(amd-ucode); fi
pacstrap -K /mnt \
  base base-devel linux linux-lts linux-firmware "${CPU_PKGS[@]}" sof-firmware \
  btrfs-progs cryptsetup tpm2-tools tpm2-tss sbctl efibootmgr \
  networkmanager sudo inetutils git vim nano man-db man-pages bash-completion \
  zram-generator snapper snap-pac apparmor ufw fwupd \
  power-profiles-daemon terminus-font reflector openssh rsync

genfstab -U /mnt >> /mnt/etc/fstab
# Retire subvolid= (sinon les restaurations de snapshots cassent le montage)
sed -i 's/,subvolid=[0-9]\+//' /mnt/etc/fstab
if [[ "$SWAP_SIZE" != "0" ]]; then
  echo "/swap/swapfile none swap defaults 0 0" >> /mnt/etc/fstab
fi

# --- Copie des scripts suivants et passage au chroot ---------------------------
mkdir -p /mnt/root/x1-arch
cp -a "$SCRIPT_DIR"/. /mnt/root/x1-arch/   # tous les scripts (01-10, fonds, installer.sh...)
chmod +x /mnt/root/x1-arch/*.sh

arch-chroot /mnt /usr/bin/env \
  LUKS_PART="$LUKS_PART" HOSTNAME_NEW="$HOSTNAME_NEW" USERNAME_NEW="$USERNAME_NEW" \
  bash /root/x1-arch/02-configuration-chroot.sh

# Scripts disponibles aussi dans le dossier de l'utilisateur
mkdir -p "/mnt/home/$USERNAME_NEW/x1-arch"
cp -a /mnt/root/x1-arch/. "/mnt/home/$USERNAME_NEW/x1-arch/"
arch-chroot /mnt chown -R "$USERNAME_NEW:$USERNAME_NEW" "/home/$USERNAME_NEW/x1-arch"

# Installation complète (installer.sh) : Secure Boot dans le chroot + reprise auto
if [[ "${X1_COMPLET:-0}" == 1 ]]; then
  USERNAME_NEW="$USERNAME_NEW" bash "$SCRIPT_DIR/installer.sh" --fin-iso
fi

umount -R /mnt
cryptsetup close root
echo
echo "=== Étapes 01-02 terminées. Retire la clé USB puis : reboot ==="
echo "Au démarrage : phrase de passe LUKS, puis connexion avec $USERNAME_NEW."
echo "Ensuite : BIOS en 'Setup Mode' puis ~/x1-arch/03-secureboot.sh"
