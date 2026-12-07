#!/usr/bin/env bash
# =============================================================================
# simple.sh — INSTALLATION D'ARCH SANS RIEN DE BLOQUANT, EN UNE SEULE COMMANDE
#             (pour PC anciens ou sans TPM : ni chiffrement, ni Secure Boot, ni PIN)
#
# Sur l'ISO Arch officielle (BIOS « Legacy » ou UEFI), une fois connecté au réseau :
#     loadkeys fr
#     iwctl station wlan0 connect "MonWifi"        (ou câble Ethernet)
#     bash <(curl -sL https://raw.githubusercontent.com/35Kn-NW/x1-arch/main/simple.sh)
#
# Toutes les questions sont posées AU DÉBUT, ensuite tout se fait seul :
#   - démarrage GRUB, en UEFI (GPT) comme en BIOS ancien (MBR)
#   - Btrfs + snapshots (snapper), snapshots proposés au menu de démarrage (grub-btrfs)
#   - swap + hibernation, zram, pare-feu, entretien automatique
#   - pilotes adaptés aux vieux matériels (Intel ancien, Wi-Fi Broadcom)
#   - même bureau Openbox, mêmes applications, zsh, Git + clé SSH
#   - fond d'écran animé coupé sur les machines modestes (< 6 Go ou ≤ 2 cœurs)
#   - le Wi-Fi utilisé sur l'ISO est repris par le système installé
#   - à la 1re ouverture de session graphique, la personnalisation du bureau
#     se termine toute seule (terminal ouvert automatiquement)
#
# Réponses possibles d'avance (variables d'environnement) : UTIL, GIT_NOM, GIT_MAIL
# Version chiffrée (LUKS2, Secure Boot, TPM2 + PIN) : chiffre.sh
# =============================================================================
set -euo pipefail
DEPOT="${DEPOT:-35Kn-NW/x1-arch}"
NOM_SCRIPT=simple.sh

titre() { echo; echo "############################################################"; echo "#  $*"; echo "############################################################"; }
oui()   { local r; read -rp "$1 [o/N] " r; [[ $r == [oOyY]* ]]; }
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

# Présence d'un périphérique PCI : pci <classe (préfixe)> <fabricant>
pci() { local d; for d in /sys/bus/pci/devices/*; do
  [[ $(cat "$d/class") == "$1"* && $(cat "$d/vendor") == "$2" ]] && return 0; done 2>/dev/null; return 1; }

# =============================================================================
# PHASE ISO
# =============================================================================
phase_iso() {
  [[ $EUID -eq 0 ]] || { echo "À lancer en root depuis l'ISO Arch."; exit 1; }
  [[ -d /run/archiso ]] || { echo "Ce n'est pas l'ISO Arch (ce script efface un disque)."; exit 1; }
  loadkeys fr 2>/dev/null || true
  ping -c1 -W5 archlinux.org &>/dev/null || { echo "Pas d'Internet. Wi-Fi : iwctl station wlan0 connect \"MonWifi\""; exit 1; }
  local UEFI=0; [[ -d /sys/firmware/efi/efivars ]] && UEFI=1

  local ici=""
  [[ -f ${BASH_SOURCE[0]} ]] && ici="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  if [[ -n $ici && -f $ici/05-archcraft.sh && -f $ici/$NOM_SCRIPT ]]; then SRC=$ici
  else
    echo ">>> Téléchargement des scripts ($DEPOT)..."
    rm -rf /root/x1-arch-dl && mkdir -p /root/x1-arch-dl
    curl -fsSL "https://github.com/$DEPOT/archive/refs/heads/main.tar.gz" | tar xz -C /root/x1-arch-dl --strip-components=1
    SRC=/root/x1-arch-dl
  fi

  titre "Installation simple — questions (rien n'est encore modifié)"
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

  local HOTE="" MDP_SESSION SSH_PHRASE c
  UTIL=${UTIL:-}; GIT_NOM=${GIT_NOM:-}; GIT_MAIL=${GIT_MAIL:-}
  until [[ $HOTE =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,62}$ ]]; do read -rp "Nom du poste (ex. vieux-portable) : " HOTE; done
  until [[ $UTIL =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; do read -rp "Nom d'utilisateur (minuscules) : " UTIL; done
  until [[ -n $GIT_NOM ]]; do read -rp "Nom pour Git (prénom nom) : " GIT_NOM; done
  until [[ $GIT_MAIL == *@*.* ]]; do read -rp "E-mail pour Git : " GIT_MAIL; done
  echo
  secret MDP_SESSION "Mot de passe de session de $UTIL" 4
  echo ">>> Phrase de passe de la clé SSH (Entrée = sans phrase)."
  read -rsp "Phrase SSH : " SSH_PHRASE; echo
  if [[ -n $SSH_PHRASE ]]; then read -rsp "  Confirme : " c; echo; [[ $c == "$SSH_PHRASE" ]] || { echo "Différentes."; exit 1; }; fi

  # Swap : RAM + 2 Go (hibernation) si le disque le permet, sinon 2 Go sans hibernation
  local ram disque_go swap_go hiber=1
  ram=$(( ( $(awk '/MemTotal/ {print $2}' /proc/meminfo) + 1048575 ) / 1048576 ))
  disque_go=$(( $(lsblk -bdno SIZE "$DISK") / 1073741824 ))
  swap_go=$(( ram + 2 ))
  if (( disque_go < 60 )); then swap_go=2; hiber=0; fi
  titre "Récapitulatif"
  echo "  Disque      : $DISK (${disque_go} Go) — sera ENTIÈREMENT effacé"
  echo "  Démarrage   : $( ((UEFI)) && echo "UEFI (GPT + GRUB)" || echo "BIOS ancien (MBR + GRUB)")"
  echo "  Poste       : $HOTE    utilisateur : $UTIL"
  echo "  RAM         : ${ram} Go -> swap ${swap_go} Go $( ((hiber)) && echo "(hibernation possible)" || echo "(disque petit : pas d'hibernation)") + zram"
  echo "  Chiffrement : aucun (pas de phrase de passe au démarrage)"
  echo "  Git         : $GIT_NOM <$GIT_MAIL>"
  echo
  local ok; read -rp "Tape EFFACER pour lancer l'installation : " ok
  [[ $ok == EFFACER ]] || { echo "Annulé."; exit 1; }
  local debut=$SECONDS

  # ===================================================================================
  titre "1/7 Disque : partitions et Btrfs"
  timedatectl set-ntp true
  local P ROOT ESP="" MOPT="noatime,compress=zstd:1"
  if [[ $DISK == *nvme* || $DISK == *mmcblk* ]]; then P="${DISK}p"; else P="$DISK"; fi
  umount -R /mnt 2>/dev/null || true
  wipefs -af "$DISK"; sgdisk --zap-all "$DISK" &>/dev/null || true
  if (( UEFI )); then
    sgdisk -n1:0:+1G -t1:ef00 -c1:ESP -n2:0:0 -t2:8300 -c2:archroot "$DISK"
    ESP="${P}1"; ROOT="${P}2"
  else
    # MBR : le plus compatible avec les vieux BIOS ; une seule partition amorçable
    printf 'label: dos\n,,L,*\n' | sfdisk --wipe always "$DISK"
    ROOT="${P}1"
  fi
  partprobe "$DISK"; udevadm settle; sleep 2
  [[ -n $ESP ]] && mkfs.fat -F32 -n ESP "$ESP"
  mkfs.btrfs -f -L archroot "$ROOT"
  mount "$ROOT" /mnt
  for sv in @ @home @var_log @var_cache @snapshots @swap; do btrfs subvolume create "/mnt/$sv"; done
  umount /mnt
  mount -o "$MOPT,subvol=@" "$ROOT" /mnt
  mkdir -p /mnt/{home,var/log,var/cache,.snapshots,swap}
  mount -o "$MOPT,subvol=@home"      "$ROOT" /mnt/home
  mount -o "$MOPT,subvol=@var_log"   "$ROOT" /mnt/var/log
  mount -o "$MOPT,subvol=@var_cache" "$ROOT" /mnt/var/cache
  mount -o "$MOPT,subvol=@snapshots" "$ROOT" /mnt/.snapshots
  mount -o "noatime,subvol=@swap"    "$ROOT" /mnt/swap
  if [[ -n $ESP ]]; then mkdir -p /mnt/efi; mount -o umask=0077 "$ESP" /mnt/efi; fi
  btrfs filesystem mkswapfile --size "${swap_go}g" --uuid clear /mnt/swap/swapfile

  # ===================================================================================
  titre "2/7 Système de base"
  sed -i 's/^#ParallelDownloads.*/ParallelDownloads = 5/' /etc/pacman.conf
  timeout 90 reflector --country France,Germany,Netherlands,Belgium --protocol https --latest 15 \
    --sort rate --save /etc/pacman.d/mirrorlist || true
  pacman -Sy --needed --noconfirm archlinux-keyring
  local paq=(base base-devel linux linux-lts linux-firmware sof-firmware btrfs-progs grub grub-btrfs inotify-tools
             networkmanager sudo inetutils git vim nano man-db man-pages bash-completion
             zram-generator snapper snap-pac ufw pacman-contrib power-profiles-daemon
             terminus-font reflector openssh rsync)
  if grep -q GenuineIntel /proc/cpuinfo; then paq+=(intel-ucode); else paq+=(amd-ucode); fi
  (( UEFI )) && paq+=(efibootmgr fwupd)
  # Wi-Fi Broadcom des vieux portables : pilote propriétaire « wl »
  if pci 0x0280 0x14e4; then paq+=(broadcom-wl-dkms linux-headers linux-lts-headers); fi
  pacstrap -K /mnt "${paq[@]}"
  genfstab -U /mnt >> /mnt/etc/fstab
  sed -i 's/,subvolid=[0-9]\+//' /mnt/etc/fstab
  echo "/swap/swapfile none swap defaults 0 0" >> /mnt/etc/fstab
  cp /etc/pacman.d/mirrorlist /mnt/etc/pacman.d/mirrorlist
  wifi_vers_networkmanager /mnt
  mkdir -p "/mnt/home/$UTIL/x1-arch"
  cp -a "$SRC"/. "/mnt/home/$UTIL/x1-arch/"
  rm -f "/mnt/home/$UTIL/x1-arch/".installation-en-cours "/mnt/home/$UTIL/x1-arch/".etat-installation

  # ===================================================================================
  titre "3/7 Configuration du système et démarrage GRUB"
  local reprise=""
  if (( hiber )); then
    reprise="resume=UUID=$(blkid -s UUID -o value "$ROOT") resume_offset=$(btrfs inspect-internal map-swapfile -r /mnt/swap/swapfile)"
  fi
  printf 'HOTE=%q\nUTIL=%q\nUEFI=%q\nDISK=%q\nREPRISE=%q\n' "$HOTE" "$UTIL" "$UEFI" "$DISK" "$reprise" > /mnt/root/x1-vars
  cat > /mnt/root/x1-chroot.sh <<'CHROOT'
set -euo pipefail
source /root/x1-vars
ln -sf /usr/share/zoneinfo/Europe/Paris /etc/localtime
hwclock --systohc
sed -i 's/^#\(fr_FR.UTF-8 UTF-8\)/\1/; s/^#\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
locale-gen >/dev/null
echo "LANG=fr_FR.UTF-8" > /etc/locale.conf
printf 'KEYMAP=fr-latin9\nFONT=ter-v20n\n' > /etc/vconsole.conf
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

# --- GRUB (UEFI : aussi copié au chemin de secours, pour les firmwares capricieux) ----
mkinitcpio -P
sed -i "s|^GRUB_CMDLINE_LINUX_DEFAULT=.*|GRUB_CMDLINE_LINUX_DEFAULT=\"loglevel=3 quiet efi_pstore.pstore_disable=0 $REPRISE\"|" /etc/default/grub
sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=3/' /etc/default/grub
if (( UEFI )); then
  grub-install --target=x86_64-efi --efi-directory=/efi --bootloader-id=Arch
  grub-install --target=x86_64-efi --efi-directory=/efi --removable
else
  grub-install --target=i386-pc "$DISK"
fi
grub-mkconfig -o /boot/grub/grub.cfg

# --- Utilisateur ---------------------------------------------------------------------
id "$UTIL" &>/dev/null || useradd -m -G wheel -s /bin/bash "$UTIL"
echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel; chmod 440 /etc/sudoers.d/10-wheel
passwd -l root >/dev/null

# --- zram, réseau, pare-feu -------------------------------------------------------------
printf '[zram0]\nzram-size = ram / 2\ncompression-algorithm = zstd\nswap-priority = 100\n' > /etc/systemd/zram-generator.conf
cat > /etc/sysctl.d/99-reseau.conf <<'EOF'
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv4.tcp_syncookies = 1
EOF
mkdir -p /etc/NetworkManager/conf.d
printf '[device]\nwifi.scan-rand-mac-address=yes\n[connection]\nwifi.cloned-mac-address=stable\nethernet.cloned-mac-address=stable\n' \
  > /etc/NetworkManager/conf.d/10-mac-aleatoire.conf
systemctl enable NetworkManager systemd-timesyncd fstrim.timer power-profiles-daemon
if (( UEFI )); then systemctl enable fwupd-refresh.timer; fi
sed -i 's/^DEFAULT_INPUT_POLICY=.*/DEFAULT_INPUT_POLICY="DROP"/; s/^DEFAULT_OUTPUT_POLICY=.*/DEFAULT_OUTPUT_POLICY="ACCEPT"/' /etc/default/ufw
sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf
systemctl enable ufw

# --- Stabilité et entretien (11, 12) ---------------------------------------------------
mkdir -p /etc/systemd/logind.conf.d
printf '[Login]\nInhibitDelayMaxSec=10\n' > /etc/systemd/logind.conf.d/90-x1-arch.conf
printf 'kernel.panic = 10\nkernel.panic_on_oops = 1\n' > /etc/sysctl.d/90-stabilite.conf
systemctl enable systemd-pstore.service btrfs-scrub@-.timer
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

  # Snapshots Btrfs (snapper + snap-pac) ; grub-btrfs les ajoute au menu de démarrage
  umount /mnt/.snapshots && rmdir /mnt/.snapshots
  arch-chroot /mnt snapper --no-dbus -c root create-config /
  btrfs subvolume delete /mnt/.snapshots
  mkdir /mnt/.snapshots
  mount -o "$MOPT,subvol=@snapshots" "$ROOT" /mnt/.snapshots
  chmod 750 /mnt/.snapshots
  sed -i -e 's/^TIMELINE_LIMIT_HOURLY=.*/TIMELINE_LIMIT_HOURLY="5"/' -e 's/^TIMELINE_LIMIT_DAILY=.*/TIMELINE_LIMIT_DAILY="7"/' \
    -e 's/^TIMELINE_LIMIT_WEEKLY=.*/TIMELINE_LIMIT_WEEKLY="2"/' -e 's/^TIMELINE_LIMIT_MONTHLY=.*/TIMELINE_LIMIT_MONTHLY="0"/' \
    -e 's/^TIMELINE_LIMIT_YEARLY=.*/TIMELINE_LIMIT_YEARLY="0"/' /mnt/etc/snapper/configs/root
  arch-chroot /mnt systemctl enable snapper-timeline.timer snapper-cleanup.timer grub-btrfsd.service

  # ===================================================================================
  titre "4/7 Bureau Openbox / Archcraft (05)"
  echo "$UTIL ALL=(ALL:ALL) NOPASSWD: ALL" > /mnt/etc/sudoers.d/00-installation-temporaire
  chmod 440 /mnt/etc/sudoers.d/00-installation-temporaire
  arch-chroot /mnt chown -R "$UTIL:$UTIL" "/home/$UTIL"
  comme_util() { arch-chroot /mnt sudo -u "$UTIL" -H env LANG=fr_FR.UTF-8 GIT_NOM="$GIT_NOM" GIT_MAIL="$GIT_MAIL" SSH_PHRASE="$SSH_PHRASE" "$@"; }
  comme_util bash -c 'cd ~/x1-arch && bash ./05-archcraft.sh'
  # Vieux processeurs graphiques Intel (avant 2014) : pilote VA-API « i965 »
  if pci 0x03 0x8086; then arch-chroot /mnt pacman -S --needed --noconfirm libva-intel-driver || true; fi

  titre "5/7 Applications, batterie, terminal, Git (08)"
  comme_util bash -c 'cd ~/x1-arch && bash ./08-poste-dev.sh'
  arch-chroot /mnt pacman -S --needed --noconfirm fastfetch btop iftop acpi pinta maim xclip xorg-xprop dunst \
    python-xlib xdotool papirus-icon-theme slop ffmpeg vlc-plugin-ffmpeg nodejs rclone libnotify || true

  titre "6/7 Écran de connexion (13)"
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
  titre "7/7 Fin : 1re session graphique, nettoyage"
  local h="/mnt/home/$UTIL" as="/mnt/home/$UTIL/.config/openbox/autostart"
  touch "$h/x1-arch/.finir-session"
  if [[ -f $as ]] && ! grep -q 'x1-arch-reprise' "$as"; then
    echo "[[ -f ~/x1-arch/.finir-session ]] && alacritty --title \"Fin de l'installation\" -e bash ~/x1-arch/$NOM_SCRIPT --session &  # x1-arch-reprise" >> "$as"
  fi
  rm -f /mnt/etc/sudoers.d/00-installation-temporaire /mnt/root/x1-chroot.sh /mnt/root/x1-vars
  arch-chroot /mnt chown -R "$UTIL:$UTIL" "/home/$UTIL"
  sync
  umount -R /mnt

  titre "Installation terminée en $(( (SECONDS - debut) / 60 )) min"
  echo "1. Retire la clé USB, puis redémarre."
  echo "2. Connecte-toi : la fin de l'installation s'ouvre toute seule dans un terminal."
  echo "   En cas de pépin après une mise à jour : au menu GRUB, « Arch Linux snapshots »."
  oui "Redémarrer maintenant ?" && reboot
}

# =============================================================================
# 1re session graphique (terminal ouvert automatiquement par l'autostart)
# =============================================================================
phase_session() {
  cd "$HOME/x1-arch"
  titre "Dernière étape : personnalisation du bureau (10)"
  if bash ./10-personnalisation.sh; then
    rm -f .finir-session
    local as="$HOME/.config/openbox/autostart"
    sed -i '/x1-arch-reprise/d' "$as"
    # Machine modeste : pas de fond d'écran animé (économise processeur et batterie)
    local ram; ram=$(( $(awk '/MemTotal/ {print $2}' /proc/meminfo) / 1048576 ))
    if (( ram < 6 || $(nproc) <= 2 )); then
      sed -i 's|^run_bg ~/.config/openbox/scripts/ob-fond-anime|# &   # coupé : machine modeste (simple.sh)|' "$as"
      pkill -f 'scripts/ob-fond-anime' 2>/dev/null || true
      echo "Machine modeste (${ram} Go, $(nproc) cœurs) : fond d'écran animé désactivé."
    fi
    if [[ -f fonds/connexion.png ]] && command -v betterlockscreen >/dev/null; then
      betterlockscreen -u fonds/connexion.png >/dev/null 2>&1 || true
    fi
    titre "Installation terminée"
    echo "Clé SSH publique à déclarer sur GitHub et serveurs :"
    cat "$HOME"/.ssh/id_ed25519_*.pub 2>/dev/null || true
  else
    echo; echo "!! La personnalisation a échoué : elle sera relancée à la prochaine ouverture de session."
  fi
  echo; read -rp "Entrée pour fermer..." _
}

case "${1:-}" in
  "")        phase_iso ;;
  --session) phase_session ;;
  *) echo "usage : $0   (depuis l'ISO Arch)"; exit 1 ;;
esac
