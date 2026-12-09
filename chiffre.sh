#!/usr/bin/env bash
# =============================================================================
# chiffre.sh — INSTALLATION COMPLÈTE ET CHIFFRÉE D'ARCH, EN UNE SEULE COMMANDE
#
# Sur l'ISO Arch officielle (démarrée en UEFI), une fois connecté au réseau :
#     loadkeys fr
#     iwctl station wlan0 connect "MonWifi"        (ou câble Ethernet)
#     bash <(curl -sL https://raw.githubusercontent.com/35Kn-NW/x1-arch/main/chiffre.sh)
#
# Toutes les questions sont posées AU DÉBUT, ensuite tout se fait seul :
#   - disque chiffré LUKS2 (argon2id), Btrfs + snapshots, swap/hibernation, zram
#   - UKI + systemd-boot, Secure Boot avec TES clés (si le BIOS est en Setup Mode)
#   - TPM2 + PIN : activé AUTOMATIQUEMENT au 1er démarrage où Secure Boot est actif
#   - clé de récupération affichée à la fin (à noter), en-tête LUKS sauvegardé
#   - AppArmor, durcissement noyau, pare-feu, entretien auto, stabilité
#   - bureau Openbox (Archcraft), applications, zsh, Git + clé SSH
#   - le Wi-Fi utilisé sur l'ISO est repris par le système installé
#   - à la 1re ouverture de session graphique, la personnalisation du bureau
#     se termine toute seule (terminal ouvert automatiquement)
#
# Réponses possibles d'avance (variables d'environnement) : UTIL, GIT_NOM, GIT_MAIL
# Version sans chiffrement, pour PC anciens (BIOS ou UEFI) : simple.sh
# Modes internes : --premier-demarrage (service root), --session, --rappel
# =============================================================================
set -euo pipefail
DEPOT="${DEPOT:-35Kn-NW/x1-arch}"
NOM_SCRIPT=chiffre.sh
SETUPMODE_VAR=/sys/firmware/efi/efivars/SetupMode-8be4df61-93ca-11d2-aa0d-00e098032b8c
ETAT_DIR=/var/lib/x1-arch
MESSAGE="$ETAT_DIR/securite.txt"

titre() { echo; echo "############################################################"; echo "#  $*"; echo "############################################################"; }
oui()   { local r; read -rp "$1 [o/N] " r; [[ $r == [oOyY]* ]]; }
setup_mode() { [[ -r $SETUPMODE_VAR ]] && [[ $(od -An -t u1 "$SETUPMODE_VAR" | awk '{print $NF}') == 1 ]]; }
secret() {  # secret <variable> <question> <longueur mini> : saisie masquée, deux fois
  local a b
  while :; do
    read -rsp "$2 : " a; echo
    (( ${#a} >= $3 )) || { echo "  Trop court (minimum $3 caractères)."; continue; }
    read -rsp "  Confirme : " b; echo
    [[ $a == "$b" ]] && break
    echo "  Les deux saisies diffèrent, recommence."
  done
  printf -v "$1" '%s' "$a"
}

# Reprise du Wi-Fi de l'ISO (iwd) dans NetworkManager — $1 = racine du système installé
wifi_vers_networkmanager() {
  local f nom ssid psk fic dest="$1/etc/NetworkManager/system-connections"
  mkdir -p "$dest"
  for f in /var/lib/iwd/*.psk; do
    [[ -f $f ]] || continue
    nom=$(basename "$f" .psk)
    if [[ $nom == =* ]]; then ssid=$(echo "${nom#=}" | xxd -r -p); else ssid=$nom; fi
    psk=$(sed -n 's/^Passphrase=//p' "$f" | head -1)
    [[ -n $psk ]] || psk=$(sed -n 's/^PreSharedKey=//p' "$f" | head -1)
    [[ -n $psk ]] || continue
    fic="$dest/wifi-$(printf '%s' "$ssid" | tr -c 'A-Za-z0-9_-' _).nmconnection"
    printf '[connection]\nid=%s\ntype=wifi\nautoconnect=true\n\n[wifi]\nmode=infrastructure\nssid=%s\n\n[wifi-security]\nkey-mgmt=wpa-psk\npsk=%s\n\n[ipv4]\nmethod=auto\n\n[ipv6]\nmethod=auto\n' \
      "$ssid" "$ssid" "$psk" > "$fic"
    chmod 600 "$fic"
    echo "  Wi-Fi « $ssid » repris pour le système installé."
  done
}

# =============================================================================
# PHASE ISO
# =============================================================================
phase_iso() {
  [[ $EUID -eq 0 ]] || { echo "À lancer en root depuis l'ISO Arch."; exit 1; }
  [[ -d /run/archiso ]] || { echo "Ce n'est pas l'ISO Arch (ce script efface un disque)."; exit 1; }
  [[ -d /sys/firmware/efi/efivars ]] || { echo "L'ISO n'a pas démarré en UEFI : active l'UEFI dans le BIOS (ou utilise simple.sh)."; exit 1; }
  loadkeys fr 2>/dev/null || true
  ping -c1 -W5 archlinux.org &>/dev/null || { echo "Pas d'Internet. Wi-Fi : iwctl station wlan0 connect \"MonWifi\""; exit 1; }

  # --- Scripts compagnons (bureau, applis, fonds) : à côté de ce script, sinon téléchargés
  local ici=""
  [[ -f ${BASH_SOURCE[0]} ]] && ici="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  if [[ -n $ici && -f $ici/05-archcraft.sh && -f $ici/$NOM_SCRIPT ]]; then SRC=$ici
  else
    echo ">>> Téléchargement des scripts ($DEPOT)..."
    rm -rf /root/x1-arch-dl && mkdir -p /root/x1-arch-dl
    curl -fsSL "https://github.com/$DEPOT/archive/refs/heads/main.tar.gz" | tar xz -C /root/x1-arch-dl --strip-components=1
    SRC=/root/x1-arch-dl
  fi

  titre "Installation chiffrée — questions (rien n'est encore modifié)"
  local iso_src iso_disk disques=() i=1 choix nom taille type d
  iso_src=$(findmnt -no SOURCE /run/archiso/bootmnt 2>/dev/null || true)
  iso_disk=$( [[ -n $iso_src ]] && lsblk -no PKNAME "$iso_src" 2>/dev/null | head -1 || true)
  while read -r nom taille type; do
    [[ $type == disk && ${nom##*/} != "$iso_disk" && $nom != /dev/loop* && $nom != /dev/zram* && $nom != /dev/sr* ]] && disques+=("$nom")
  done < <(lsblk -dnpo NAME,SIZE,TYPE)
  (( ${#disques[@]} )) || { echo "Aucun disque d'installation trouvé."; exit 1; }
  echo "Disques disponibles :"
  for d in "${disques[@]}"; do
    printf '  %d) %-15s %8s  %s\n' $i "$d" "$(lsblk -dno SIZE "$d")" "$(lsblk -dno MODEL "$d" | xargs)"; ((i++))
  done
  if (( ${#disques[@]} == 1 )); then choix=1; else read -rp "Numéro du disque à EFFACER : " choix; fi
  [[ $choix =~ ^[0-9]+$ ]] && (( choix >= 1 && choix <= ${#disques[@]} )) || { echo "Choix invalide."; exit 1; }
  local DISK="${disques[choix-1]}"

  local HOTE="" MDP_SESSION PHRASE_LUKS PIN_TPM="" SSH_PHRASE c
  UTIL=${UTIL:-}; GIT_NOM=${GIT_NOM:-}; GIT_MAIL=${GIT_MAIL:-}
  until [[ $HOTE =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,62}$ ]]; do read -rp "Nom du poste (ex. mon-portable) : " HOTE; done
  until [[ $UTIL =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; do read -rp "Nom d'utilisateur (minuscules) : " UTIL; done
  until [[ -n $GIT_NOM ]]; do read -rp "Nom pour Git (prénom nom) : " GIT_NOM; done
  until [[ $GIT_MAIL == *@*.* ]]; do read -rp "E-mail pour Git : " GIT_MAIL; done
  echo
  secret MDP_SESSION "Mot de passe de session de $UTIL" 4
  echo ">>> Phrase de passe du DISQUE : longue (5-6 mots). Elle reste valable même avec le TPM."
  secret PHRASE_LUKS "Phrase de passe du disque" 8
  local TPM=0
  if [[ -e /sys/class/tpm/tpm0 ]]; then
    TPM=1
    echo ">>> Puce TPM2 détectée : au démarrage, un PIN remplacera la phrase de passe."
    secret PIN_TPM "PIN de démarrage (chiffres et/ou lettres)" 4
  fi
  echo ">>> Phrase de passe de la clé SSH (Entrée = sans phrase, déconseillé)."
  read -rsp "Phrase SSH : " SSH_PHRASE; echo
  if [[ -n $SSH_PHRASE ]]; then read -rsp "  Confirme : " c; echo; [[ $c == "$SSH_PHRASE" ]] || { echo "Différentes."; exit 1; }; fi

  local ram sb
  ram=$(( ( $(awk '/MemTotal/ {print $2}' /proc/meminfo) + 1048575 ) / 1048576 ))
  if setup_mode; then sb="Setup Mode : tes clés seront installées pendant l'installation"
  else sb="pas en Setup Mode : clés installées automatiquement dès que le BIOS le sera"; fi
  titre "Récapitulatif"
  echo "  Disque       : $DISK ($(lsblk -dno SIZE "$DISK")) — sera ENTIÈREMENT effacé"
  echo "  Poste        : $HOTE    utilisateur : $UTIL"
  echo "  RAM          : ${ram} Go -> swap $(( ram + 4 )) Go (hibernation) + zram"
  echo "  Secure Boot  : $sb"
  echo "  TPM2 + PIN   : $( ((TPM)) && echo "oui (activé au 1er démarrage avec Secure Boot actif)" || echo "pas de puce TPM : phrase de passe à chaque démarrage")"
  echo "  Git          : $GIT_NOM <$GIT_MAIL>"
  if ! setup_mode; then
    echo
    echo "  Conseil : pour avoir Secure Boot tout de suite, redémarre dans le BIOS :"
    echo "  Security > Secure Boot > « Reset to Setup Mode » (Secure Boot reste OFF), puis relance."
  fi
  echo
  local ok; read -rp "Tape EFFACER pour lancer l'installation : " ok
  [[ $ok == EFFACER ]] || { echo "Annulé."; exit 1; }
  local debut=$SECONDS

  # ===================================================================================
  titre "1/8 Disque : partitions, chiffrement, Btrfs"
  timedatectl set-ntp true
  local P ESP LUKS MOPT="noatime,compress=zstd:1"
  if [[ $DISK == *nvme* || $DISK == *mmcblk* ]]; then P="${DISK}p"; else P="$DISK"; fi
  ESP="${P}1"; LUKS="${P}2"
  umount -R /mnt 2>/dev/null || true; cryptsetup close root 2>/dev/null || true
  wipefs -af "$DISK"; sgdisk --zap-all "$DISK"
  sgdisk -n1:0:+1G -t1:ef00 -c1:ESP -n2:0:0 -t2:8309 -c2:cryptroot "$DISK"
  partprobe "$DISK"; udevadm settle; sleep 2

  install -d -m700 /run/x1
  printf '%s' "$PHRASE_LUKS" > /run/x1/phrase; chmod 600 /run/x1/phrase
  cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 \
    --hash sha512 --pbkdf argon2id --iter-time 4000 --label cryptroot \
    --key-file /run/x1/phrase "$LUKS"
  cryptsetup open --allow-discards --persistent --perf-no_read_workqueue --perf-no_write_workqueue \
    --key-file /run/x1/phrase "$LUKS" root

  mkfs.fat -F32 -n ESP "$ESP"
  mkfs.btrfs -f -L archroot /dev/mapper/root
  mount /dev/mapper/root /mnt
  for sv in @ @home @var_log @var_cache @snapshots @swap; do btrfs subvolume create "/mnt/$sv"; done
  umount /mnt
  mount -o "$MOPT,subvol=@" /dev/mapper/root /mnt
  mkdir -p /mnt/{boot,home,var/log,var/cache,.snapshots,swap}
  mount -o "$MOPT,subvol=@home"      /dev/mapper/root /mnt/home
  mount -o "$MOPT,subvol=@var_log"   /dev/mapper/root /mnt/var/log
  mount -o "$MOPT,subvol=@var_cache" /dev/mapper/root /mnt/var/cache
  mount -o "$MOPT,subvol=@snapshots" /dev/mapper/root /mnt/.snapshots
  mount -o "noatime,subvol=@swap"    /dev/mapper/root /mnt/swap
  mount -o umask=0077 "$ESP" /mnt/boot
  btrfs filesystem mkswapfile --size "$(( ram + 4 ))g" --uuid clear /mnt/swap/swapfile

  # ===================================================================================
  titre "2/8 Système de base"
  sed -i 's/^#ParallelDownloads.*/ParallelDownloads = 5/' /etc/pacman.conf
  timeout 90 reflector --country France,Germany,Netherlands,Belgium --protocol https --latest 15 \
    --sort rate --save /etc/pacman.d/mirrorlist || true
  pacman -Sy --needed --noconfirm archlinux-keyring
  local cpu=(amd-ucode)
  grep -q GenuineIntel /proc/cpuinfo && cpu=(intel-ucode thermald)
  pacstrap -K /mnt base base-devel linux linux-lts linux-firmware "${cpu[@]}" sof-firmware \
    btrfs-progs cryptsetup tpm2-tools tpm2-tss sbctl efibootmgr \
    networkmanager sudo inetutils git vim nano man-db man-pages bash-completion \
    zram-generator snapper snap-pac apparmor ufw fwupd pacman-contrib \
    power-profiles-daemon terminus-font reflector openssh rsync
  genfstab -U /mnt >> /mnt/etc/fstab
  sed -i 's/,subvolid=[0-9]\+//' /mnt/etc/fstab
  echo "/swap/swapfile none swap defaults 0 0" >> /mnt/etc/fstab
  cp /etc/pacman.d/mirrorlist /mnt/etc/pacman.d/mirrorlist
  wifi_vers_networkmanager /mnt
  # Scripts dans le dossier de l'utilisateur (relançables ; utilisés à la 1re session)
  mkdir -p "/mnt/home/$UTIL/x1-arch"
  cp -a "$SRC"/. "/mnt/home/$UTIL/x1-arch/"
  rm -f "/mnt/home/$UTIL/x1-arch/".installation-en-cours "/mnt/home/$UTIL/x1-arch/".etat-installation

  # ===================================================================================
  titre "3/8 Configuration du système"
  local intel_gpu=0 x1c=0
  for d in /sys/bus/pci/devices/*; do
    [[ $(cat "$d/class") == 0x03* && $(cat "$d/vendor") == 0x8086 ]] && intel_gpu=1
  done 2>/dev/null || true
  grep -qi 'X1 Carbon' /sys/class/dmi/id/product_version 2>/dev/null && x1c=1
  printf 'HOTE=%q\nUTIL=%q\nLUKS=%q\nINTEL_GPU=%q\nX1C=%q\n' "$HOTE" "$UTIL" "$LUKS" "$intel_gpu" "$x1c" > /mnt/root/x1-vars
  cat > /mnt/root/x1-chroot.sh <<'CHROOT'
set -euo pipefail
source /root/x1-vars
ln -sf /usr/share/zoneinfo/Europe/Paris /etc/localtime
hwclock --systohc
sed -i 's/^#\(fr_FR.UTF-8 UTF-8\)/\1/; s/^#\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
locale-gen >/dev/null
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
echo "$HOTE" > /etc/hostname
printf '127.0.0.1   localhost\n::1         localhost\n127.0.1.1   %s.localdomain %s\n' "$HOTE" "$HOTE" > /etc/hosts
sed -i 's/^#Color/Color/; s/^#ParallelDownloads.*/ParallelDownloads = 5/' /etc/pacman.conf

# --- Initramfs systemd + LUKS (le jeton TPM2 est utilisé automatiquement) ----------
sed -i 's/^HOOKS=.*/HOOKS=(base systemd autodetect microcode modconf kms keyboard sd-vconsole block sd-encrypt filesystems fsck)/' /etc/mkinitcpio.conf
UUID=$(blkid -s UUID -o value "$LUKS")
CMD="rd.luks.name=${UUID}=root root=/dev/mapper/root rootflags=subvol=@ rw quiet lsm=landlock,lockdown,yama,integrity,apparmor,bpf"
# Stabilité : PSR et états DC de l'affichage coupés (gels complets connus sur Intel),
# veille s2idle sur X1 Carbon
if (( INTEL_GPU )); then CMD+=" i915.enable_psr=0 i915.enable_dc=0"; fi
# Rapports de plantage écrits dans la mémoire UEFI (désactivé par défaut dans le noyau Arch)
CMD+=" efi_pstore.pstore_disable=0"
if (( X1C )); then CMD+=" mem_sleep_default=s2idle"; fi
echo "$CMD" > /etc/kernel/cmdline
mkdir -p /boot/EFI/Linux
for k in linux linux-lts; do
  printf 'ALL_kver="/boot/vmlinuz-%s"\nPRESETS=(%s)\ndefault_uki="/boot/EFI/Linux/arch-%s.efi"\n' "$k" "'default'" "$k" \
    > "/etc/mkinitcpio.d/${k}.preset"
done
rm -f /boot/initramfs-*.img

# --- Secure Boot : clés personnelles créées dès maintenant ; systemd-boot signé ------
[[ -d /var/lib/sbctl/keys ]] || sbctl create-keys
sbctl sign -s -o /usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed /usr/lib/systemd/boot/efi/systemd-bootx64.efi
if [[ -f /usr/lib/fwupd/efi/fwupdx64.efi ]]; then
  sbctl sign -s -o /usr/lib/fwupd/efi/fwupdx64.efi.signed /usr/lib/fwupd/efi/fwupdx64.efi
  grep -q '^\[uefi_capsule\]' /etc/fwupd/fwupd.conf 2>/dev/null || printf '\n[uefi_capsule]\nDisableShimForSecureBoot=true\n' >> /etc/fwupd/fwupd.conf
fi
bootctl install
# X1 Carbon : noyau LTS par défaut (gels complets du noyau principal en déc. 2026)
DEF=arch-linux.efi; if (( X1C )); then DEF=arch-linux-lts.efi; fi
printf 'default %s\ntimeout 3\nconsole-mode max\neditor no\n' "$DEF" > /boot/loader/loader.conf
mkinitcpio -P      # le hook de sbctl signe les UKI produites
sbctl sign -s /boot/EFI/systemd/systemd-bootx64.efi
sbctl sign -s /boot/EFI/BOOT/BOOTX64.EFI
for f in /boot/EFI/Linux/*.efi; do sbctl sign -s "$f"; done

# --- Utilisateur ---------------------------------------------------------------------
id "$UTIL" &>/dev/null || useradd -m -G wheel -s /bin/bash "$UTIL"
echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel; chmod 440 /etc/sudoers.d/10-wheel
passwd -l root >/dev/null

# --- zram, durcissement, réseau -------------------------------------------------------
printf '[zram0]\nzram-size = ram / 2\ncompression-algorithm = zstd\nswap-priority = 100\n' > /etc/systemd/zram-generator.conf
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
mkdir -p /etc/NetworkManager/conf.d
printf '[device]\nwifi.scan-rand-mac-address=yes\n[connection]\nwifi.cloned-mac-address=stable\nethernet.cloned-mac-address=stable\n' \
  > /etc/NetworkManager/conf.d/10-mac-aleatoire.conf
systemctl enable NetworkManager systemd-timesyncd fstrim.timer apparmor power-profiles-daemon fwupd-refresh.timer
if pacman -Q thermald &>/dev/null; then systemctl enable thermald; fi
sed -i 's/^DEFAULT_INPUT_POLICY=.*/DEFAULT_INPUT_POLICY="DROP"/; s/^DEFAULT_OUTPUT_POLICY=.*/DEFAULT_OUTPUT_POLICY="ACCEPT"/' /etc/default/ufw
sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf
systemctl enable ufw

# --- Stabilité (12) -------------------------------------------------------------------
mkdir -p /etc/systemd/logind.conf.d
printf '[Login]\nInhibitDelayMaxSec=10\n' > /etc/systemd/logind.conf.d/90-x1-arch.conf
cat > /etc/sysctl.d/90-stabilite.conf <<'EOF'
# Plantage ou blocage du noyau : redémarrage au bout de 10 s (rapport gardé par pstore)
kernel.panic = 10
kernel.panic_on_oops = 1
kernel.softlockup_panic = 1
kernel.hardlockup_panic = 1
EOF
systemctl enable systemd-pstore.service

# --- Entretien (11) : scrub Btrfs, cache pacman, systemd-oomd -----------------------------
systemctl enable btrfs-scrub@-.timer
mkdir -p /etc/systemd/system/paccache.service.d
printf '[Service]\nExecStart=\nExecStart=/usr/bin/paccache -rk3\nExecStart=/usr/bin/paccache -ruk1\n' \
  > /etc/systemd/system/paccache.service.d/10-x1-arch.conf
systemctl enable paccache.timer
mkdir -p /etc/systemd/system/user@.service.d /etc/systemd/system/-.slice.d /etc/systemd/oomd.conf.d
printf '[Service]\nManagedOOMMemoryPressure=kill\nManagedOOMMemoryPressureLimit=50%%\n' > /etc/systemd/system/user@.service.d/90-oomd-x1-arch.conf
printf '[Slice]\nManagedOOMSwap=kill\n' > /etc/systemd/system/-.slice.d/90-oomd-x1-arch.conf
printf '[OOM]\nDefaultMemoryPressureDurationSec=20s\n' > /etc/systemd/oomd.conf.d/10-x1-arch.conf
systemctl enable systemd-oomd.service
CHROOT
  arch-chroot /mnt bash /root/x1-chroot.sh
  printf '%s:%s\n' "$UTIL" "$MDP_SESSION" | arch-chroot /mnt chpasswd

  # Snapshots Btrfs (snapper ; snap-pac en prend avant/après chaque pacman)
  umount /mnt/.snapshots && rmdir /mnt/.snapshots
  arch-chroot /mnt snapper --no-dbus -c root create-config /
  btrfs subvolume delete /mnt/.snapshots
  mkdir /mnt/.snapshots
  mount -o "$MOPT,subvol=@snapshots" /dev/mapper/root /mnt/.snapshots
  chmod 750 /mnt/.snapshots
  sed -i -e 's/^TIMELINE_LIMIT_HOURLY=.*/TIMELINE_LIMIT_HOURLY="5"/' -e 's/^TIMELINE_LIMIT_DAILY=.*/TIMELINE_LIMIT_DAILY="7"/' \
    -e 's/^TIMELINE_LIMIT_WEEKLY=.*/TIMELINE_LIMIT_WEEKLY="2"/' -e 's/^TIMELINE_LIMIT_MONTHLY=.*/TIMELINE_LIMIT_MONTHLY="0"/' \
    -e 's/^TIMELINE_LIMIT_YEARLY=.*/TIMELINE_LIMIT_YEARLY="0"/' /mnt/etc/snapper/configs/root
  arch-chroot /mnt systemctl enable snapper-timeline.timer snapper-cleanup.timer

  # ===================================================================================
  titre "4/8 Bureau Openbox / Archcraft (05)"
  # sudo sans mot de passe pendant l'installation seulement (retiré à l'étape 8)
  echo "$UTIL ALL=(ALL:ALL) NOPASSWD: ALL" > /mnt/etc/sudoers.d/00-installation-temporaire
  chmod 440 /mnt/etc/sudoers.d/00-installation-temporaire
  arch-chroot /mnt chown -R "$UTIL:$UTIL" "/home/$UTIL"
  comme_util() { arch-chroot /mnt sudo -u "$UTIL" -H env LANG=fr_FR.UTF-8 GIT_NOM="$GIT_NOM" GIT_MAIL="$GIT_MAIL" SSH_PHRASE="$SSH_PHRASE" "$@"; }
  comme_util bash -c 'cd ~/x1-arch && bash ./05-archcraft.sh'

  titre "5/8 Applications, batterie, terminal, Git (08)"
  comme_util bash -c 'cd ~/x1-arch && bash ./08-poste-dev.sh'
  # Paquets de la personnalisation (10) : la 1re session n'aura rien à demander
  arch-chroot /mnt pacman -S --needed --noconfirm fastfetch btop iftop acpi pinta maim xclip xorg-xprop dunst \
    python-xlib xdotool papirus-icon-theme slop ffmpeg vlc-plugin-ffmpeg nodejs rclone libnotify || true

  titre "6/8 Écran de connexion (13)"
  arch-chroot /mnt pacman -S --needed --noconfirm lightdm-slick-greeter || true
  if arch-chroot /mnt pacman -Q lightdm-slick-greeter &>/dev/null; then
    install -Dm644 "$SRC/fonds/connexion.png" /mnt/usr/share/backgrounds/x1-arch/connexion.png
    cat > /mnt/etc/lightdm/slick-greeter.conf <<'EOF'
[Greeter]
background=/usr/share/backgrounds/x1-arch/connexion.png
background-color=#050b08
draw-user-backgrounds=false
draw-grid=false
theme-name=Arc-Dark
icon-theme-name=Papirus-Dark
cursor-theme-name=Qogirr
cursor-theme-size=24
font-name=Noto Sans 11
xft-antialias=true
xft-hintstyle=hintslight
xft-rgba=rgb
show-hostname=true
show-power=true
show-a11y=false
show-keyboard=false
show-clock=true
show-quit=true
clock-format=%H:%M   ·   %A %d %B
activate-numlock=true
enable-hidpi=auto
EOF
    local LC=/mnt/etc/lightdm/lightdm.conf
    if grep -qE '^greeter-session=' "$LC"; then sed -i 's/^greeter-session=.*/greeter-session=lightdm-slick-greeter/' "$LC"
    else sed -i '/^\[Seat:\*\]/a greeter-session=lightdm-slick-greeter' "$LC"; fi
  fi

  # ===================================================================================
  titre "7/8 Secure Boot, TPM, clé de récupération"
  install -Dm755 "$SRC/$NOM_SCRIPT" /mnt/usr/local/bin/x1-securite
  install -d -m755 "/mnt$ETAT_DIR"
  local SB_FAIT=0
  if setup_mode; then
    chattr -i /sys/firmware/efi/efivars/{PK,KEK,db,dbx}-* 2>/dev/null || true
    # --microsoft : garde les clés Microsoft (option ROM GPU/Thunderbolt, outils firmware)
    if arch-chroot /mnt sbctl enroll-keys --microsoft; then
      SB_FAIT=1
      echo "Clés Secure Boot installées : active Secure Boot dans le BIOS (Security > Secure Boot = ON)." > "/mnt$MESSAGE"
    fi
  fi
  (( SB_FAIT )) || echo "Secure Boot pas encore configuré : BIOS > Security > Secure Boot > « Reset to Setup Mode », puis redémarre (les clés s'installent seules)." > "/mnt$MESSAGE"
  chmod 644 "/mnt$MESSAGE"
  if (( TPM )); then
    # Clé aléatoire temporaire (sur le disque chiffré) : le service du 1er démarrage
    # enrôle le TPM sans rien demander, puis la retire de LUKS et l'efface.
    install -d -m700 /mnt/root/.x1-tpm
    head -c 64 /dev/urandom > /mnt/root/.x1-tpm/cle
    printf '%s' "$PIN_TPM" > /mnt/root/.x1-tpm/pin
    chmod 600 /mnt/root/.x1-tpm/*
    cryptsetup luksAddKey --batch-mode --key-file /run/x1/phrase --pbkdf pbkdf2 --pbkdf-force-iterations 1000 \
      "$LUKS" /mnt/root/.x1-tpm/cle
  fi
  cat > /mnt/etc/systemd/system/x1-securite.service <<EOF
[Unit]
Description=x1-arch : Secure Boot puis TPM2 + PIN (se désactive une fois terminé)
ConditionPathExists=$ETAT_DIR/securite-en-cours
After=local-fs.target tpm2.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/x1-securite --premier-demarrage

[Install]
WantedBy=multi-user.target
EOF
  touch "/mnt$ETAT_DIR/securite-en-cours"
  arch-chroot /mnt systemctl enable x1-securite.service
  local CLE_SECOURS
  CLE_SECOURS=$(systemd-cryptenroll --unlock-key-file=/run/x1/phrase --recovery-key "$LUKS" 2>&1 \
    | grep -oE '[a-z]{8}(-[a-z]{8}){7}' | head -1 || true)

  # ===================================================================================
  titre "8/8 Fin : 1re session graphique, nettoyage"
  local h="/mnt/home/$UTIL" as="/mnt/home/$UTIL/.config/openbox/autostart"
  touch "$h/x1-arch/.finir-session"
  if [[ -f $as ]]; then
    grep -q 'x1-arch-reprise' "$as" || echo "[[ -f ~/x1-arch/.finir-session ]] && alacritty --title \"Fin de l'installation\" -e bash ~/x1-arch/$NOM_SCRIPT --session &  # x1-arch-reprise" >> "$as"
    grep -q 'x1-securite --rappel' "$as" || printf '\n# Rappel tant que Secure Boot / TPM ne sont pas terminés\n/usr/local/bin/x1-securite --rappel &\n' >> "$as"
  fi
  rm -f /mnt/etc/sudoers.d/00-installation-temporaire /mnt/root/x1-chroot.sh /mnt/root/x1-vars
  arch-chroot /mnt chown -R "$UTIL:$UTIL" "/home/$UTIL"
  sync
  umount -R /mnt
  cryptsetup close root
  shred -u /run/x1/phrase 2>/dev/null || rm -f /run/x1/phrase

  titre "Installation terminée en $(( (SECONDS - debut) / 60 )) min"
  if [[ -n $CLE_SECOURS ]]; then
    echo
    echo "  CLÉ DE RÉCUPÉRATION DU DISQUE — à NOTER SUR PAPIER et ranger au coffre :"
    echo
    echo "      $CLE_SECOURS"
    echo
    echo "  (elle ouvre le disque si la phrase de passe est oubliée ou si le TPM refuse)"
    local n
    until read -rp "  Recopie le 1er bloc de 8 lettres pour confirmer : " n; [[ $n == "${CLE_SECOURS%%-*}" ]]; do echo "  Ce n'est pas ça."; done
  else
    echo "!! Clé de récupération non générée : plus tard, « sudo systemd-cryptenroll --recovery-key $LUKS »."
  fi
  echo
  echo "1. Retire la clé USB, puis redémarre."
  if (( SB_FAIT )); then
    echo "2. Au redémarrage, entre dans le BIOS (F1 sur ThinkPad, sinon F2/Suppr) :"
    echo "   Security > Secure Boot = ON (+ mot de passe superviseur, boot USB désactivé)."
  else
    echo "2. Secure Boot, quand tu veux : BIOS > Security > Secure Boot > « Reset to Setup Mode » ;"
    echo "   au démarrage suivant les clés s'installent seules, puis active Secure Boot."
  fi
  echo "3. Phrase de passe du disque, puis connexion : la fin de l'installation s'ouvre"
  echo "   toute seule. Dès que Secure Boot est actif, le TPM s'active automatiquement :"
  echo "   au démarrage suivant, le PIN suffit."
  oui "Redémarrer maintenant ?" && reboot
}

# =============================================================================
# Démarrages suivants — service root x1-securite.service (jusqu'à ce que tout soit fait)
# =============================================================================
phase_premier_demarrage() {
  local part sb_actif=0 f
  part=$(cryptsetup status root 2>/dev/null | awk '/device:/ {print $2}')
  if bootctl status 2>/dev/null | grep -qi 'secure boot: enabled'; then sb_actif=1; fi

  if (( ! sb_actif )); then
    if sbctl status --json 2>/dev/null | grep -Eq '"setup_mode": ?true'; then
      chattr -i /sys/firmware/efi/efivars/{PK,KEK,db,dbx}-* 2>/dev/null || true
      if sbctl enroll-keys --microsoft; then
        for f in /boot/EFI/systemd/systemd-bootx64.efi /boot/EFI/BOOT/BOOTX64.EFI /boot/EFI/Linux/*.efi; do sbctl sign -s "$f" || true; done
        echo "Clés Secure Boot installées : redémarre dans le BIOS et active Secure Boot (Security > Secure Boot = ON)." > "$MESSAGE"
      fi
    elif sbctl status --json 2>/dev/null | grep -Eq '"installed": ?true'; then
      echo "Secure Boot n'est pas encore activé : BIOS > Security > Secure Boot = ON (le TPM s'activera ensuite tout seul)." > "$MESSAGE"
    fi
    return 0
  fi

  if [[ -f /root/.x1-tpm/cle && -b $part ]]; then
    if NEWPIN="$(cat /root/.x1-tpm/pin)" systemd-cryptenroll --unlock-key-file=/root/.x1-tpm/cle \
         --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 --tpm2-with-pin=yes "$part"; then
      cryptsetup luksRemoveKey "$part" /root/.x1-tpm/cle || true
      shred -u /root/.x1-tpm/* 2>/dev/null || true; rmdir /root/.x1-tpm 2>/dev/null || true
      local hdr; hdr="/root/luks-header-$(cat /etc/hostname)-$(date +%F).img"
      cryptsetup luksHeaderBackup "$part" --header-backup-file "$hdr" && chmod 400 "$hdr"
      echo OK > "$ETAT_DIR/tpm"
    else
      echo "Échec de l'activation du TPM (journalctl -u x1-securite) : nouvel essai au prochain démarrage." > "$MESSAGE"
      return 0
    fi
  fi
  echo TERMINE > "$ETAT_DIR/fini"
  rm -f "$MESSAGE" "$ETAT_DIR/securite-en-cours"
  systemctl disable x1-securite.service 2>/dev/null || true
}

# Notification à chaque ouverture de session tant que la sécurité n'est pas terminée
phase_rappel() {
  sleep 8
  if [[ -s $MESSAGE ]]; then notify-send -u critical -a Installation "Sécurité à terminer" "$(cat "$MESSAGE")" || true; fi
  if [[ -f $ETAT_DIR/tpm && ! -f $HOME/.cache/x1-tpm-annonce ]]; then
    notify-send -a Installation "Sécurité complète" "Secure Boot actif, TPM2 + PIN en place. Sauvegarde de l'en-tête LUKS dans /root : copie-la sur un support chiffré." || true
    mkdir -p "$HOME/.cache"; touch "$HOME/.cache/x1-tpm-annonce"
  fi
}

# =============================================================================
# 1re session graphique (terminal ouvert automatiquement par l'autostart)
# =============================================================================
phase_session() {
  cd "$HOME/x1-arch"
  titre "Dernière étape : personnalisation du bureau (10)"
  if bash ./10-personnalisation.sh; then
    rm -f .finir-session
    sed -i '/x1-arch-reprise/d' "$HOME/.config/openbox/autostart"
    if [[ -f fonds/connexion.png ]] && command -v betterlockscreen >/dev/null; then
      betterlockscreen -u fonds/connexion.png >/dev/null 2>&1 || true
    fi
    titre "Installation terminée"
    if [[ -s $MESSAGE ]]; then echo "Sécurité : $(cat "$MESSAGE")"; echo; fi
    echo "Clé SSH publique à déclarer sur GitHub et serveurs :"
    cat "$HOME"/.ssh/id_ed25519_*.pub 2>/dev/null || true
  else
    echo; echo "!! La personnalisation a échoué : elle sera relancée à la prochaine ouverture de session."
  fi
  echo; read -rp "Entrée pour fermer..." _
}

case "${1:-}" in
  "")                  phase_iso ;;
  --premier-demarrage) phase_premier_demarrage ;;
  --rappel)            phase_rappel ;;
  --session)           phase_session ;;
  *) echo "usage : $0   (depuis l'ISO Arch)"; exit 1 ;;
esac
