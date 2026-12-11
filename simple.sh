#!/usr/bin/env bash
# =============================================================================
# simple.sh — INSTALLATION D'ARCH SANS RIEN DE BLOQUANT, EN UNE SEULE COMMANDE
#             SCRIPT UNIQUE : bureau (05), applications (08), personnalisation (10) et écran de connexion (13) inclus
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
# Présence d'un modèle précis : pci_id <fabricant> <identifiant> [identifiant...]
pci_id() { local d v=$1; shift; for d in /sys/bus/pci/devices/*; do
  [[ $(cat "$d/vendor") == "$v" ]] || continue
  [[ " $* " == *" $(cat "$d/device") "* ]] && return 0; done 2>/dev/null; return 1; }
# Carte graphique NVIDIA gérée par nvidia-open (Turing et plus récentes : identifiant >= 0x1e00)
nvidia_recente() { local d; for d in /sys/bus/pci/devices/*; do
  [[ $(cat "$d/class") == 0x03* && $(cat "$d/vendor") == 0x10de ]] || continue
  (( $(cat "$d/device") >= 0x1e00 )) && return 0; done 2>/dev/null; return 1; }

# Modules intégrés (05 bureau, 08 applications, 10 personnalisation, 13 écran de connexion) : écrits dans $1
ecrire_modules() {
cat > "$1/05-archcraft.sh" <<'__X1_FIN_DU_MODULE__'
#!/usr/bin/env bash
# =============================================================================
# 05 — Bureau Openbox + thème Archcraft, en UTILISATEUR NORMAL (pas sudo)
#
# Choix de sécurité : on N'AJOUTE PAS le dépôt binaire Archcraft (paquets non
# signés). Les paquets de thème sont reconstruits localement depuis leurs
# PKGBUILD publics sur GitHub (simples copies de fichiers, faciles à relire).
# Les autres dépendances viennent des dépôts officiels Arch ou de l'AUR (paru).
# =============================================================================
set -euo pipefail
[[ $EUID -ne 0 ]] || { echo "Lance ce script SANS sudo, en utilisateur normal."; exit 1; }

WORK="$HOME/.cache/archcraft-build"
mkdir -p "$WORK"

# --- 1. Assistant AUR : paru -----------------------------------------------------
if ! command -v paru >/dev/null; then
  git clone https://aur.archlinux.org/paru-bin.git "$WORK/paru-bin"
  (cd "$WORK/paru-bin" && makepkg -si --noconfirm)
fi

# --- 2. Environnement graphique (dépôts officiels) ------------------------------
PAQUETS=(
  xorg-server xorg-xinit xorg-xsetroot xorg-xrandr xorg-xset xf86-input-libinput
  mesa
  lightdm lightdm-gtk-greeter
  openbox obconf-qt tint2 polybar rofi dunst picom
  pastel python-lxml xmlstarlet xfce4-settings xfce4-power-manager
  pulsemixer pipewire pipewire-pulse wireplumber pavucontrol
  alacritty kitty thunar thunar-volman gvfs geany firefox viewnior
  network-manager-applet xss-lock feh python-pyxdg zsh xdotool inetutils
  mpd mpc ffmpeg maim xclip yad
  noto-fonts noto-fonts-emoji ttf-jetbrains-mono ttf-jetbrains-mono-nerd
  papirus-icon-theme
)
# Pilotes vidéo selon la carte graphique détectée (Intel / AMD ; NVIDIA : voir README)
GPU_VENDORS=$(for d in /sys/bus/pci/devices/*; do
  [[ $(cat "$d/class") == 0x03* ]] && cat "$d/vendor"; done 2>/dev/null | sort -u || true)
[[ $GPU_VENDORS == *0x8086* ]] && PAQUETS+=(intel-media-driver vulkan-intel)
[[ $GPU_VENDORS == *0x1002* ]] && PAQUETS+=(vulkan-radeon)
if [[ $GPU_VENDORS == *0x10de* ]] && ! pacman -Q nvidia-utils &>/dev/null; then
  echo "!! Carte NVIDIA : pilote libre nouveau utilisé ; récente (GTX 16xx/RTX) : sudo pacman -S nvidia-open-dkms"
fi
# Un paquet retiré des dépôts officiels ne doit pas tout bloquer : repli sur l'AUR
if ! sudo pacman -S --needed --noconfirm "${PAQUETS[@]}"; then
  for p in "${PAQUETS[@]}"; do
    sudo pacman -S --needed --noconfirm "$p" \
      || paru -S --needed --noconfirm --skipreview "$p" \
      || echo "!! $p non installé (non bloquant)"
  done
fi

# --- 3. Dépendances AUR / hors dépôts (une par une, non bloquant) ----------------
AUR_PKGS=(python-pywal16 obmenu-generator perl-linux-desktopfiles xfce-polkit light
          plank ksuperkey betterlockscreen networkmanager-dmenu-git
          xcolor skippy-xd-git)
for p in "${AUR_PKGS[@]}"; do
  paru -S --needed --noconfirm --skipreview "$p" || echo "!! $p non installé (non bloquant)"
done
# Note : 'lead-git' (coins actifs) n'existe que dans le dépôt Archcraft : on s'en passe.

# --- 4. Sources Archcraft --------------------------------------------------------
fetch() {
  if [[ -d "$WORK/$1/.git" ]]; then git -C "$WORK/$1" pull --ff-only
  else git clone --depth 1 "https://github.com/archcraft-os/$1.git" "$WORK/$1"; fi
  echo "   $1 @ $(git -C "$WORK/$1" rev-parse --short HEAD)"
}
echo ">>> Récupération des sources Archcraft (commits à noter pour audit) :"
for r in archcraft-packages archcraft-openbox archcraft-openbox-themes \
         archcraft-themes archcraft-icons archcraft-cursors; do
  fetch "$r"
done

# Construit un PKGBUILD localement puis installe le paquet produit.
# $2 = "nodeps" pour ignorer les dépendances propres à Archcraft.
build() {
  local dir="$1" mode="${2:-}" pkgs
  echo ">>> Construction : $dir"
  ( cd "$dir"
    if [[ "$mode" == nodeps ]]; then makepkg -fcd --noconfirm
    else makepkg -fcs --noconfirm; fi )
  mapfile -t pkgs < <(cd "$dir" && makepkg --packagelist)
  if [[ "$mode" == nodeps ]]; then
    sudo pacman -U --needed --noconfirm -dd "${pkgs[@]}"
  else
    sudo pacman -U --needed --noconfirm "${pkgs[@]}"
  fi
}

build "$WORK/archcraft-packages/archcraft-fonts"
build "$WORK/archcraft-packages/archcraft-artworks"
build "$WORK/archcraft-packages/archcraft-scripts"
build "$WORK/archcraft-openbox-themes"
build "$WORK/archcraft-themes/archcraft-gtk-theme-arc"
build "$WORK/archcraft-icons/archcraft-icons-zafiro"
build "$WORK/archcraft-cursors/archcraft-cursor-qogirr"
# Thèmes supplémentaires : décommente ceux que tu veux (menu Openbox > Styles)
# build "$WORK/archcraft-themes/archcraft-gtk-theme-nordic"
# build "$WORK/archcraft-icons/archcraft-icons-zafironord"

# Config Openbox Archcraft : son script post-install copie la config dans ~/.config
build "$WORK/archcraft-openbox" nodeps
fc-cache -f >/dev/null

# --- 5. Ajustements de la config Openbox ----------------------------------------
AS="$HOME/.config/openbox/autostart"
if [[ -f "$AS" ]]; then
  sed -i 's/^run lead/# run lead/' "$AS"                 # paquet non installé
  sed -i '/## Welcome-App-Run-Once/,$d' "$AS"            # appli de bienvenue absente
  if ! grep -q 'xss-lock' "$AS"; then
    cat >> "$AS" <<'EOF'

# Sécurité : verrouillage auto après 5 min d'inactivité et à la mise en veille
xset s 300 300
run xss-lock --transfer-sleep-lock -- betterlockscreen -l
EOF
  fi
fi

# --- 6. Écran de connexion -------------------------------------------------------
sudo tee /etc/lightdm/lightdm-gtk-greeter.conf >/dev/null <<'EOF'
[greeter]
theme-name = Arc-Dark
icon-theme-name = Zafiro
cursor-theme-name = Qogirr
font-name = Noto Sans 10
hide-user-image = true
indicators = ~host;~spacer;~clock;~spacer;~power
EOF
sudo sed -i 's/^#\?greeter-hide-users=.*/greeter-hide-users=true/' /etc/lightdm/lightdm.conf
sudo systemctl enable lightdm

# Image de l'écran de verrouillage (thème par défaut)
WP="$(find "$HOME/.config/openbox/themes/default" -iname '*.jp*g' -o -iname '*.png' 2>/dev/null | head -1)"
[[ -n "$WP" ]] && command -v betterlockscreen >/dev/null && betterlockscreen -u "$WP" || true

echo
echo "=== Thème Archcraft installé. Redémarre : sudo reboot ==="
echo "Session 'Openbox' dans LightDM. Changer de style : clic droit > Preferences > Styles."
__X1_FIN_DU_MODULE__
chmod +x "$1/05-archcraft.sh"
cat > "$1/08-poste-dev.sh" <<'__X1_FIN_DU_MODULE__'
#!/usr/bin/env bash
# =============================================================================
# 08 — Finalisation du poste de dev (Openbox / Archcraft), en UTILISATEUR NORMAL
#      À lancer APRÈS 05-archcraft.sh. Peut être relancé sans risque.
#
#   - Corrections Archcraft : clavier AZERTY dans le lanceur (touche Windows),
#     fond d'écran (nitrogen -> feh), touches de luminosité (brightnessctl)
#   - Barre du haut : batterie, heure 24 h en français, logo Arch bleu,
#     morceau Spotify en cours
#   - Batterie ThinkPad (TLP, seuils de charge 75-80 %), Bluetooth
#   - Terminal : zsh + Oh My Zsh, thème pygmalion
#   - Applications : Spotify, Signal, ZapZap (WhatsApp), Thunderbird, Evolution
#     (Microsoft 365), Plex, Zen Browser, Pinta, LibreOffice, suite Proton, raccourcis web
#     Microsoft 365 / Proton
#   - Identité Git, clé SSH du poste, signature des commits
# =============================================================================
set -euo pipefail
[[ $EUID -ne 0 ]] || { echo "Lance ce script SANS sudo, en utilisateur normal."; exit 1; }
command -v paru >/dev/null || { echo "Lance d'abord 05-archcraft.sh (paru manquant)."; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GIT_NOM="${GIT_NOM:?définis GIT_NOM (nom pour Git)}"
GIT_MAIL="${GIT_MAIL:?définis GIT_MAIL (e-mail pour Git)}"
OB="$HOME/.config/openbox"
PB="$OB/themes/default/polybar"
APPS="$HOME/.local/share/applications"
FONDS="$HOME/.local/share/fonds"
mkdir -p "$APPS" "$FONDS" "$HOME/.local/bin"
# Nom du poste : /etc/hostname (dans le chroot d'installation, « hostname » renverrait celui de l'ISO)
HOTE="$(cat /etc/hostname 2>/dev/null || hostname)"
# Active une unité systemd utilisateur ; sans session (chroot), crée le lien à la main
unite_user() {  # unite_user <unité> <cible.wants>
  systemctl --user enable --now "$1" 2>/dev/null && return 0
  local src; src=$(ls "$HOME/.config/systemd/user/$1" "/usr/lib/systemd/user/$1" 2>/dev/null | head -1)
  [[ -n $src ]] || { echo "!! $1 introuvable"; return 0; }
  mkdir -p "$HOME/.config/systemd/user/$2"; ln -sf "$src" "$HOME/.config/systemd/user/$2/$1"
}

etape() { echo; echo "=== $* ==="; }

# -----------------------------------------------------------------------------
etape "1/9 Paquets officiels"
PAQUETS=(
  # Matériel : batterie, Bluetooth, luminosité, multimédia
  tlp tlp-rdw ethtool smartmontools bluez bluez-utils blueman brightnessctl playerctl
  # Session / bureau
  feh python-pyxdg xdotool xdg-user-dirs xdg-desktop-portal xdg-desktop-portal-gtk
  gnome-keyring libsecret seahorse
  # Terminal et dev
  zsh git openssh github-cli inetutils
  # Applications natives
  flatpak signal-desktop pinta thunderbird thunderbird-i18n-fr firefox-i18n-fr
  evolution evolution-ews libreoffice-fresh libreoffice-fresh-fr cmatrix
)
# power-profiles-daemon entre en conflit avec TLP
pacman -Q power-profiles-daemon &>/dev/null && sudo pacman -Rdd --noconfirm power-profiles-daemon
if ! sudo pacman -S --needed --noconfirm "${PAQUETS[@]}"; then
  for p in "${PAQUETS[@]}"; do
    sudo pacman -S --needed --noconfirm "$p" || echo "!! $p non installé"
  done
fi
LANG=fr_FR.UTF-8 xdg-user-dirs-update || true

# -----------------------------------------------------------------------------
etape "2/9 Applications Flatpak (isolées du système)"
sudo flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
FLATPAKS=(
  com.spotify.Client                 # Spotify
  app.zen_browser.zen                # Zen Browser (navigateur par défaut)
  com.rtosta.zapzap                  # WhatsApp (client WhatsApp Web)
  tv.plex.PlexDesktop                # Plex
  me.proton.Mail                     # Proton Mail
  me.proton.Pass                     # Proton Pass
  com.protonvpn.www                  # Proton VPN
  me.proton.Authenticator            # Proton Authenticator
  me.proton.Lumo                     # Lumo (IA Proton)
  ch.protonmail.protonmail-bridge    # Proton Mail Bridge (Proton dans Thunderbird/Evolution)
)
for app in "${FLATPAKS[@]}"; do
  sudo flatpak install -y --noninteractive flathub "$app" >/dev/null || echo "!! $app non installé"
done
# Proton Drive / Calendar / Wallet : client Linux si publié un jour, sinon web (étape 3)
PROTON_WEB=()
for app in me.proton.Drive:drive me.proton.Calendar:calendar me.proton.Wallet:wallet; do
  sudo flatpak install -y --noninteractive flathub "${app%%:*}" &>/dev/null || PROTON_WEB+=("${app##*:}")
done

# -----------------------------------------------------------------------------
etape "3/9 Raccourcis : web (Microsoft 365, Proton)"
ZEN="flatpak run app.zen_browser.zen"
webapp() {  # webapp <fichier> <Nom> <Commentaire> <URL> <icône>
  cat > "$APPS/$1.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$2
Comment=$3
Exec=$ZEN --new-window $4
Icon=$5
Categories=Network;Office;
EOF
}
webapp outlook-web "Outlook (Microsoft 365)" "Messagerie et agenda Microsoft 365 (web)" https://outlook.office.com/mail/ internet-mail
webapp teams-web   "Teams (Microsoft 365)"   "Réunions Microsoft Teams (web)"           https://teams.microsoft.com/     teams
webapp office-web  "Microsoft 365"           "Word, Excel, PowerPoint en ligne"          https://www.office.com/          ms-office
for w in "${PROTON_WEB[@]}"; do
  case $w in
    drive)    webapp proton-drive    "Proton Drive"    "Stockage et documents chiffrés Proton" https://drive.proton.me/    folder-cloud ;;
    calendar) webapp proton-calendar "Proton Calendar" "Agenda chiffré Proton"                 https://calendar.proton.me/ office-calendar ;;
    wallet)   webapp proton-wallet   "Proton Wallet"   "Portefeuille Proton"                   https://wallet.proton.me/   wallet-open ;;
  esac
done

gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" &>/dev/null || true
update-desktop-database "$APPS" &>/dev/null || true

# Applications par défaut : Zen (web), Thunderbird (mailto)
MA="$HOME/.config/mimeapps.list"
touch "$MA"; grep -q '^\[Default Applications\]' "$MA" || echo '[Default Applications]' >> "$MA"
defaut() { sed -i "\|^$1=|d" "$MA"; sed -i "/^\[Default Applications\]/a $1=$2" "$MA"; }
for t in x-scheme-handler/http x-scheme-handler/https text/html application/xhtml+xml; do
  defaut "$t" app.zen_browser.zen.desktop
done
defaut x-scheme-handler/mailto thunderbird.desktop

# -----------------------------------------------------------------------------
etape "4/9 Corrections Archcraft (clavier, fond d'écran, luminosité)"
AS="$OB/autostart"

# 4a. Clavier : ksuperkey envoie Alt+F1 via le clavier virtuel XTEST, resté en QWERTY.
#     setxkbmap applique l'AZERTY à tous les claviers X, XTEST compris.
if ! grep -q '^setxkbmap' "$AS"; then
  sed -i 's/^# Keyboard -*$/&\n\n# AZERTY sur TOUS les claviers X (y compris XTEST, utilisé par ksuperkey)\nsetxkbmap -layout fr -variant latin9/' "$AS"
fi

# 4b. Fond d'écran : nitrogen n'est plus dans les dépôts (compilation AUR gtkmm2 fragile).
#     Adaptateur « nitrogen » -> feh, compatible avec les thèmes Archcraft.
sudo tee /usr/local/bin/nitrogen >/dev/null <<'EOF'
#!/usr/bin/env bash
# Adaptateur « nitrogen » -> feh (x1-arch). Gère --restore, --set-*, --save, --head=N
CFG="$HOME/.config/nitrogen/bg-saved.cfg"
mode=--bg-fill; file=""; save=0; restore=0; head=0
for a in "$@"; do
  case "$a" in
    --restore) restore=1 ;;
    --save) save=1 ;;
    --head=*) head="${a#--head=}" ;;
    --set-zoom-fill) mode=--bg-fill ;;
    --set-zoom|--set-auto) mode=--bg-max ;;
    --set-centered) mode=--bg-center ;;
    --set-tiled) mode=--bg-tile ;;
    --set-scaled) mode=--bg-scale ;;
    -*) ;;
    *) file="$a" ;;
  esac
done
[[ "$head" == 0 || "$head" == -1 ]] || exit 0   # feh couvre tous les écrans en un appel
if (( restore )); then
  file=$(sed -n 's/^file=//p' "$CFG" 2>/dev/null | head -1)
  m=$(sed -n "s/^mode=//p" "$CFG" 2>/dev/null | head -1); [[ "$m" == --* ]] && mode=$m
fi
[[ -f "$file" ]] || exit 1
feh --no-fehbg "$mode" "$file"
if (( save )); then
  mkdir -p "${CFG%/*}"
  printf '[xin_-1]\nfile=%s\nmode=%s\nbgcolor=#000000\n' "$file" "$mode" > "$CFG"
fi
EOF
sudo chmod 755 /usr/local/bin/nitrogen
if [[ -d "$SCRIPT_DIR/fonds" ]]; then
  cp "$SCRIPT_DIR"/fonds/*.png "$FONDS/"
  mkdir -p "$HOME/.config/nitrogen"
  printf '[xin_-1]\nfile=%s\nmode=--bg-fill\nbgcolor=#000000\n' "$FONDS/matrix-neon.png" \
    > "$HOME/.config/nitrogen/bg-saved.cfg"
  command -v betterlockscreen &>/dev/null && betterlockscreen -u "$FONDS/connexion.png" &>/dev/null || true
fi

# 4c. Luminosité : le script Archcraft utilise xbacklight (absent, incompatible
#     avec le pilote Intel moderne) -> brightnessctl
OBB="$OB/scripts/ob-brightness"
if [[ -f "$OBB" ]] && grep -q xbacklight "$OBB"; then
  [[ -f "$OBB.orig" ]] || cp "$OBB" "$OBB.orig"
  python3 - "$OBB" <<'EOF'
import sys
p=sys.argv[1]; s=open(p).read()
a=s.index('# Get brightness'); b=s.index('# Get icons')
s=s[:a]+'# Get brightness (brightnessctl)\nget_backlight() {\n\techo "$(brightnessctl -m | cut -d, -f4)"\n}\n\n'+s[b:]
a=s.index('# Increase brightness'); b=s.index('# Execute accordingly')
s=s[:a]+('# Increase brightness\ninc_backlight() {\n\tbrightnessctl -q set 5%+ && notify_bl\n}\n\n'
         '# Decrease brightness (jamais sous 1 %)\ndec_backlight() {\n\tbrightnessctl -q -n1 set 5%- && notify_bl\n}\n\n')+s[b:]
s=s.replace('"Brightness : ','"Luminosité : ')
open(p,'w').write(s)
EOF
fi

# -----------------------------------------------------------------------------
etape "5/9 Barre du haut (polybar, thème default)"
if [[ -f "$PB/config.ini" ]]; then
  [[ -f "$PB/config.ini.orig" ]]  || cp "$PB/config.ini"  "$PB/config.ini.orig"
  [[ -f "$PB/modules.ini.orig" ]] || cp "$PB/modules.ini" "$PB/modules.ini.orig"
  mkdir -p "$PB/scripts"
  cat > "$PB/scripts/musique.sh" <<'EOF'
#!/usr/bin/env bash
# « Artiste — Titre » du morceau Spotify en cours (suit les changements en direct)
echo "Spotify"
playerctl -p spotify --follow metadata --format '{{status}}|{{artist}} — {{title}}' 2>/dev/null |
while IFS='|' read -r etat titre; do
  case "$etat" in
    Playing) echo "$titre" ;;
    Paused)  echo "⏸ $titre" ;;
    *)       echo "Spotify" ;;
  esac
done
echo "Spotify"
EOF
  chmod +x "$PB/scripts/musique.sh"
  python3 - "$PB" <<'EOF'
import re, sys
d=sys.argv[1]+'/'
# Version d'origine comme base : le script reste rejouable
c=open(d+'config.ini.orig').read()
c=re.sub(r"(?m)^modules-center = LD date RD dot-alt LD mpd RD sep song$",
         "modules-center = LD date RD dot-alt LD musique RD", c, count=1)
c=re.sub(r"(?m)^(modules-right = volume dot backlight dot )(bluetooth)",
         r"\1battery dot \2", c, count=1)
open(d+'config.ini','w').write(c)

m=open(d+'modules.ini.orig').read()
# Luminosité : internal/backlight (xbacklight non géré par le pilote modesetting)
m=m.replace("[module/backlight]\ntype = internal/xbacklight",
            "[module/backlight]\ntype = internal/backlight\nuse-actual-brightness = true\nenable-scroll = true",1)
# Heure européenne 24 h, date longue en français au clic
m=m.replace("[module/date]\ntype = internal/date\n","[module/date]\ntype = internal/date\nlocale = fr_FR.UTF-8\n",1)
m=m.replace("time = %I:%M %p","time = %H:%M",1)
m=m.replace("time-alt = %A %b %d, %G","time-alt = %A %d %B %Y  %H:%M",1)
# Logo Arch Linux, bleu officiel #1793D1
i=m.index("[module/menu]"); j=m.index("[module/",i+5); b=m[i:j]
b=re.sub(r"content = .*","content = ",b,count=1)
b=re.sub(r"content-font = .*","content-font = 2",b,count=1)
b=re.sub(r"content-foreground = .*","content-foreground = #1793D1",b,count=1)
b=b.replace("content-padding = 0","content-padding = 1",1)
m=m[:i]+b+m[j:]
m+='''
;; Morceau Spotify en cours (x1-arch) — clic : lecture/pause, molette : suivant/précédent
[module/musique]
type = custom/script
exec = ~/.config/openbox/themes/default/polybar/scripts/musique.sh
tail = true
format = <label>
format-prefix = "\U000f04c7 "
format-prefix-font = 2
format-prefix-foreground = #1DB954
format-background = ${color.ALTBACKGROUND}
label = %output%
label-maxlen = 50
click-left = playerctl -p spotify play-pause
scroll-up = playerctl -p spotify next
scroll-down = playerctl -p spotify previous
'''
open(d+'modules.ini','w').write(m)
EOF
fi

# -----------------------------------------------------------------------------
etape "6/9 Batterie (TLP) et Bluetooth"
PORTABLE=0; ls /sys/class/power_supply/BAT* &>/dev/null && PORTABLE=1
if (( PORTABLE )); then
sudo tee /etc/tlp.d/10-x1-arch.conf >/dev/null <<'EOF'
# Gestion batterie ThinkPad X1 Carbon (x1-arch)
# Charge arrêtée à 80 %, reprise sous 75 % : batterie bien plus durable sur secteur.
# Besoin ponctuel de 100 % (déplacement) : sudo tlp fullcharge
START_CHARGE_THRESH_BAT0=75
STOP_CHARGE_THRESH_BAT0=80
CPU_ENERGY_PERF_POLICY_ON_AC=balance_performance
CPU_ENERGY_PERF_POLICY_ON_BAT=balance_power
PLATFORM_PROFILE_ON_AC=balanced
PLATFORM_PROFILE_ON_BAT=low-power
# Turbo : sans CPU_BOOST_ON_AC, TLP ne le réactivait jamais en rebranchant le secteur
# (PC bloqué à 1,8 GHz). Sur batterie : rafales courtes, modérées par balance_power.
CPU_BOOST_ON_AC=1
CPU_BOOST_ON_BAT=1
CPU_HWP_DYN_BOOST_ON_AC=1
CPU_HWP_DYN_BOOST_ON_BAT=0
# Détection des blocages complets du processeur (TLP la coupe par défaut)
NMI_WATCHDOG=1
WIFI_PWR_ON_BAT=on
RUNTIME_PM_ON_BAT=auto
USB_AUTOSUSPEND=1
USB_EXCLUDE_BTUSB=1
EOF
sudo systemctl enable --now tlp.service
sudo systemctl mask systemd-rfkill.service systemd-rfkill.socket
sudo tlp start >/dev/null 2>&1 || true
# Mode voyage/bureau (clic sur la batterie dans polybar) sans mot de passe :
# seules ces deux commandes exactes sont autorisées.
printf '# Bascule bureau/voyage de la limite de charge (ob-batterie-mode) sans mot de passe\n%s ALL=(root) NOPASSWD: /usr/bin/tlp setcharge BAT0, /usr/bin/tlp fullcharge BAT0\n' "$USER" \
  | sudo tee /etc/sudoers.d/batterie-mode >/dev/null
sudo chmod 440 /etc/sudoers.d/batterie-mode
sudo visudo -cf /etc/sudoers.d/batterie-mode >/dev/null || sudo rm -f /etc/sudoers.d/batterie-mode
else
  echo "Pas de batterie détectée (PC fixe) : TLP non configuré."
fi
sudo systemctl enable --now bluetooth.service

# -----------------------------------------------------------------------------
etape "7/9 Terminal : zsh + Oh My Zsh (thème pygmalion)"
[[ -d "$HOME/.oh-my-zsh" ]] || git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git "$HOME/.oh-my-zsh"
P="$HOME/.oh-my-zsh/custom/plugins"
[[ -d "$P/zsh-autosuggestions" ]]     || git clone --depth 1 https://github.com/zsh-users/zsh-autosuggestions "$P/zsh-autosuggestions"
[[ -d "$P/zsh-syntax-highlighting" ]] || git clone --depth 1 https://github.com/zsh-users/zsh-syntax-highlighting "$P/zsh-syntax-highlighting"
[[ -f "$HOME/.zshrc" ]] && ! grep -q 'x1-arch' "$HOME/.zshrc" && cp "$HOME/.zshrc" "$HOME/.zshrc.bak"
cat > "$HOME/.zshrc" <<'EOF'
# ~/.zshrc — généré par x1-arch (Oh My Zsh, thème pygmalion)
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="pygmalion"
zstyle ':omz:update' mode reminder
plugins=(git sudo archlinux colored-man-pages command-not-found zsh-autosuggestions zsh-syntax-highlighting)
source "$ZSH/oh-my-zsh.sh"

export PATH="$HOME/.local/bin:$PATH"
export EDITOR=nano
export LANG=fr_FR.UTF-8
export SSH_AUTH_SOCK="$XDG_RUNTIME_DIR/gcr/ssh"   # gcr-ssh-agent : phrases gardées dans le trousseau de session
HISTSIZE=50000
SAVEHIST=50000
setopt HIST_IGNORE_SPACE HIST_IGNORE_ALL_DUPS SHARE_HISTORY
EOF
[[ "$(getent passwd "$USER" | cut -d: -f7)" == /usr/bin/zsh ]] || sudo chsh -s /usr/bin/zsh "$USER"

# -----------------------------------------------------------------------------
etape "8/9 Git et clé SSH du poste"
git config --global user.name  "$GIT_NOM"
git config --global user.email "$GIT_MAIL"
git config --global init.defaultBranch main
git config --global pull.rebase true
git config --global core.editor nano
CLE="$HOME/.ssh/id_ed25519_$(tr 'A-Z' 'a-z' <<<"$HOTE")"
mkdir -p -m 700 "$HOME/.ssh"
if [[ ! -f "$CLE" ]]; then
  if [[ -n ${SSH_PHRASE+x} ]]; then   # fournie par l'installateur (questions posées au début)
    ssh-keygen -q -t ed25519 -a 100 -C "$USER@$HOTE $(date +%F)" -f "$CLE" -N "$SSH_PHRASE"
  else
    echo ">>> Création de la clé SSH. Choisis une PHRASE DE PASSE (elle protège la clé si le disque est lu)."
    ssh-keygen -t ed25519 -a 100 -C "$USER@$HOTE $(date +%F)" -f "$CLE"
  fi
fi
# Commits signés avec la même clé SSH
git config --global gpg.format ssh
git config --global user.signingkey "$CLE.pub"
git config --global commit.gpgsign true
git config --global tag.gpgsign true
echo "$GIT_MAIL $(cat "$CLE.pub")" > "$HOME/.ssh/allowed_signers"
git config --global gpg.ssh.allowedSignersFile "$HOME/.ssh/allowed_signers"
if [[ ! -f "$HOME/.ssh/config" ]]; then
  cat > "$HOME/.ssh/config" <<EOF
# ~/.ssh/config — poste de dev $HOTE
# Pas d'IdentityFile ni de StrictHostKeyChecking ici : la PREMIÈRE valeur lue l'emporte,
# elle écraserait les réglages stricts des blocs de serveurs spécifiques (clés d'hôte épinglées).
Host *
    AddKeysToAgent yes
    HashKnownHosts yes
    ServerAliveInterval 60
EOF
  chmod 600 "$HOME/.ssh/config"
fi
# Agent SSH du trousseau GNOME (gcr-ssh-agent) : le trousseau est déverrouillé par le mot de passe de session
# (pam_gnome_keyring de lightdm) ; cocher « déverrouiller automatiquement » à la première utilisation d'une clé
# évite toute phrase ensuite (ne pas le cocher pour une clé d'administration sensible).
systemctl --user disable --now ssh-agent.socket ssh-agent.service 2>/dev/null || true
unite_user gcr-ssh-agent.socket sockets.target.wants
cat > "$HOME/.xprofile" <<'EOF'
# Session graphique (lu par lightdm avant Openbox) : agent SSH du trousseau GNOME pour tout ce qui démarre ici,
# y compris les terminaux lancés au démarrage (gcr-ssh-agent ; trousseau déverrouillé par pam_gnome_keyring).
export SSH_AUTH_SOCK="$XDG_RUNTIME_DIR/gcr/ssh"
systemctl --user import-environment SSH_AUTH_SOCK 2>/dev/null || true
EOF

# -----------------------------------------------------------------------------
etape "9/9 Vérifications"
ok() { if eval "$2" &>/dev/null; then echo "  [OK]  $1"; else echo "  [!!]  $1"; fi; }
ok "Bluetooth actif"                 "systemctl is-active bluetooth"
(( PORTABLE )) && ok "TLP actif (seuils 75-80 %)" "grep -qx 80 /sys/class/power_supply/BAT0/charge_control_end_threshold"
ok "Luminosité pilotable"            "brightnessctl -m"
ok "Adaptateur fond d'écran"         "test -x /usr/local/bin/nitrogen"
ok "Zen Browser"                     "flatpak info app.zen_browser.zen"
ok "Spotify"                         "flatpak info com.spotify.Client"
ok "Plex"                            "flatpak info tv.plex.PlexDesktop"
ok "Proton Mail"                     "flatpak info me.proton.Mail"
ok "Signal / Thunderbird / Evolution / Pinta" "pacman -Q signal-desktop thunderbird evolution pinta"
ok "zsh par défaut"                  "getent passwd $USER | grep -q /usr/bin/zsh"

echo
echo "=== Poste de dev prêt. Déconnecte-toi puis reconnecte-toi (ou sudo reboot). ==="
echo "Clé SSH publique à déclarer sur GitHub et serveurs :"
cat "$CLE.pub"
__X1_FIN_DU_MODULE__
chmod +x "$1/08-poste-dev.sh"
cat > "$1/10-personnalisation.sh" <<'__X1_FIN_DU_MODULE__'
#!/usr/bin/env bash
# =============================================================================
# 10 — Personnalisation du bureau, en UTILISATEUR NORMAL, DANS la session Openbox
#      À lancer APRÈS 08-poste-dev.sh. Peut être relancé sans risque.
#
#   - Outils terminal : fastfetch (remplace neofetch), btop (remplace bashtop), iftop
#   - Phrase de bienvenue aléatoire + fastfetch à l'ouverture du terminal
#   - Touche Windows : suppression des raccourcis Xfce qui volent les touches d'Openbox
#   - Lanceur (touche Windows) : un clic simple lance l'appli + notification animée
#     pendant le chargement
#   - Ctrl+Impr écran : capture d'une zone -> presse-papier -> ouverture dans Pinta
#   - Barre de titre des fenêtres fine et sombre (thème OB-Arc-Dark-Slim)
#   - Thunar et applis GTK en mode sombre (Arc-Dark)
#   - Dock du bas (Plank) désactivé, faux bloc « NA » retiré de la barre du haut
#   - Fenêtres façon Windows : snap au glisser (bords = moitiés, coins = quarts,
#     aperçu bleu avant de lâcher), panneau central au changement de bureau, Win+Gauche/Droite = bureau
#     précédent/suivant, Win+flèche pendant un glisser = emporte la fenêtre,
#     animations picom, Alacritty transparent à 80 %, Alt+Tab sur tous les bureaux,
#     Ctrl+V / clic droit pour coller dans Alacritty
#   - Ctrl+Maj+Impr écran : enregistrement vidéo de l'écran (zone ou plein écran)
#   - Mises à jour : contrôle quotidien + actualités Arch, icône polybar, Flatpak auto
#   - Alt+Tab et notifications (volume, luminosité, alimentation) en verre dépoli
# =============================================================================
set -euo pipefail
[[ $EUID -ne 0 ]] || { echo "Lance ce script SANS sudo, en utilisateur normal."; exit 1; }
[[ -n "${DISPLAY:-}" ]] || { echo "Lance ce script depuis un terminal de la session Openbox."; exit 1; }

OB="$HOME/.config/openbox"
SC="$OB/scripts"
RC="$OB/rc.xml"
PB="$OB/themes/default/polybar"
[[ -f "$RC" ]] || { echo "Config Openbox absente : lance d'abord 05-archcraft.sh."; exit 1; }

etape() { echo; echo "=== $* ==="; }
# Sauvegarde unique de l'original avant la première modification
sauve() { [[ -f "$1" && ! -f "$1.avant-10" ]] && cp "$1" "$1.avant-10" || true; }

# -----------------------------------------------------------------------------
etape "1/9 Paquets"
# acpi : sans lui, le script de lancement de polybar remplace la batterie par un faux « NA »
PAQUETS=(fastfetch btop iftop acpi pinta maim xclip xorg-xprop dunst python-xlib xdotool papirus-icon-theme slop ffmpeg vlc-plugin-ffmpeg nodejs rclone)
# Déjà installés par l'installateur : pas de mot de passe demandé dans ce cas
pacman -T "${PAQUETS[@]}" >/dev/null || sudo pacman -S --needed --noconfirm "${PAQUETS[@]}"

# -----------------------------------------------------------------------------
etape "2/9 Terminal : fastfetch + phrase de bienvenue aléatoire"
# 08-poste-dev.sh réécrit ~/.zshrc : relancer ce script-ci après lui.
if ! grep -q '# --- Accueil du terminal' "$HOME/.zshrc" 2>/dev/null; then
  cat >> "$HOME/.zshrc" <<'EOF'

# --- Accueil du terminal (shells interactifs uniquement) ---
if [[ -o interactive && -z $WELCOME_SHOWN ]]; then
    export WELCOME_SHOWN=1
    command -v fastfetch >/dev/null && fastfetch
    _welcome=(
        "Salut BG 😎"
        "Yo champion, prêt à tout casser ?"
        "Re-bonjour le boss 👑"
        "Salut l'artiste, on code quoi aujourd'hui ?"
        "Hey beau gosse, le terminal t'attendait"
        "Bienvenue chef, café d'abord ? ☕"
        "Ah te revoilà ! Ça m'avait manqué"
        "Salut la légende 🚀"
        "Coucou toi, en forme ?"
        "Bonjour Monsieur l'administrateur système 🎩"
        "Salut BG, sudo rm -rf les soucis"
        "Allez, on va faire des merveilles 💪"
    )
    print -P "%B%F{magenta}${_welcome[RANDOM % ${#_welcome} + 1]}%f%b\n"
    unset _welcome
fi
EOF
fi

# -----------------------------------------------------------------------------
etape "3/9 Raccourcis Xfce en conflit avec Openbox"
# xfsettingsd (lancé par l'autostart) applique ses propres raccourcis clavier et
# « vole » les touches d'Openbox : Alt+F1 = touche Windows (ksuperkey), Impr écran...
# Il doit avoir tourné une fois pour créer sa liste de raccourcis, sinon il la
# recrée au prochain démarrage avec les valeurs par défaut.
pgrep -x xfsettingsd >/dev/null || { setsid -f xfsettingsd >/dev/null 2>&1; sleep 2; }
for k in '<Alt>F1' 'Print' '<Alt>Print' '<Shift>Print' '<Super>e' '<Super>p' '<Super>r' \
         '<Primary><Alt>Delete' '<Primary><Alt>t' '<Primary><Alt>l'; do
  xfconf-query -c xfce4-keyboard-shortcuts -p "/commands/custom/$k" -r -R 2>/dev/null || true
done
# Clapet : géré par le système (logind) -> mise en veille, sur batterie comme sur secteur ;
# xss-lock verrouille avec betterlockscreen juste avant. Sans ça, xfce4-power-manager
# gardait le clapet, tentait seulement un verrouillage (xflock4, qui ignore betterlockscreen)
# et ne mettait PAS le PC en veille.
for k in "logind-handle-lid-switch true" "lock-screen-suspend-hibernate false"; do
  set -- $k
  xfconf-query -c xfce4-power-manager -p /xfce4-power-manager/$1 -n -t bool -s $2 2>/dev/null \
    || xfconf-query -c xfce4-power-manager -p /xfce4-power-manager/$1 -s $2
done
# Écran de verrouillage = même image que l'écran de connexion (13-connexion.sh),
# sans effet « dim » (demandé le 2026-12-07).
xfconf-query -c xfce4-session -p /general/LockCommand -n -t string -s "betterlockscreen -l" 2>/dev/null \
  || xfconf-query -c xfce4-session -p /general/LockCommand -s "betterlockscreen -l"
sed -i 's|^run xss-lock --transfer-sleep-lock -- betterlockscreen -l dim$|run xss-lock --transfer-sleep-lock -- betterlockscreen -l|' "$HOME/.config/openbox/autostart"
FOND_CNX="$(dirname "$(readlink -f "$0")")/fonds/connexion.png"
[[ -f "$FOND_CNX" ]] && command -v betterlockscreen >/dev/null && betterlockscreen -u "$FOND_CNX" >/dev/null 2>&1 || true
# Touches de luminosité : laissées à Openbox (ob-brightness, paliers fins). Sinon
# xfce4-power-manager les prend aussi, par pas de 10 % (de 10 % on tombait à 0 %).
xfconf-query -c xfce4-power-manager -p /xfce4-power-manager/handle-brightness-keys -n -t bool -s false 2>/dev/null \
  || xfconf-query -c xfce4-power-manager -p /xfce4-power-manager/handle-brightness-keys -s false

# -----------------------------------------------------------------------------
etape "4/9 Scripts : capture vers Pinta, notification de lancement"
mkdir -p "$SC" "$HOME/.config/systemd/user"
cat > "$SC/ob-screenshot-edit" <<'EOF'
#!/usr/bin/env bash
# Capture d'une zone sélectionnée à la souris, copie dans le presse-papier,
# puis ouverture dans Pinta pour l'éditer. Échap annule la sélection.
dir="$(xdg-user-dir PICTURES)/Screenshots"
mkdir -p "$dir"
file="$dir/Screenshot_$(date +%Y-%m-%d-%H-%M-%S).png"

maim -u -f png -s -b 2 -c 0.322,0.585,0.886,0.25 -l "$file" || exit 0
[[ -s "$file" ]] || { rm -f "$file"; exit 0; }

xclip -selection clipboard -t image/png < "$file"
exec pinta "$file"
EOF

cat > "$SC/ob-launch-feedback" <<'EOF'
#!/usr/bin/env bash
# Lance une application et affiche une notification animée (icône, nom,
# roue + barre de progression) jusqu'à l'apparition de sa fenêtre.
# Utilisé par rofi-launcher via : -run-command 'ob-launch-feedback {cmd}'

[[ $# -eq 0 ]] && { echo "usage: ob-launch-feedback <commande> [args...]" >&2; exit 1; }

TIMEOUT=30   # secondes max
TAG="string:x-dunst-stack-tag:oblaunch"

clients() { xprop -root _NET_CLIENT_LIST 2>/dev/null | sed 's/.*# //' | tr -d ' '; }
before=$(clients)

# Lancer l'appli, détachée
setsid -f "$@" </dev/null >/dev/null 2>&1
launch_time=$SECONDS

# Nom + icône depuis le fichier .desktop correspondant
bin=$(basename -- "$1")
name=$bin; icon=application-x-executable
desktop=$(grep -l -E "^Exec=(.*/)?${bin}( |$)" \
          ~/.local/share/applications/*.desktop /usr/share/applications/*.desktop \
          /var/lib/flatpak/exports/share/applications/*.desktop 2>/dev/null | head -1)
if [[ -n $desktop ]]; then
    n=$(grep -m1 '^Name=' "$desktop" | cut -d= -f2-); [[ -n $n ]] && name=$n
    i=$(grep -m1 '^Icon=' "$desktop" | cut -d= -f2-); [[ -n $i ]] && icon=$i
fi

# Animation jusqu'à l'apparition d'une nouvelle fenêtre
frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
k=0; p=0; dir=8
while :; do
    dunstify -u low -t 0 -a "Lancement" -h "$TAG" -h "int:value:$p" -i "$icon" \
        "$name" "${frames[k % 10]}  Chargement…"
    (( k++ )); (( p += dir )); (( p >= 100 || p <= 0 )) && (( dir = -dir ))

    (( k % 2 == 0 )) && [[ $(clients) != "$before" ]] && break   # fenêtre ouverte
    (( SECONDS - launch_time > TIMEOUT )) && break
    sleep 0.1
done

dunstify -u low -t 900 -a "Lancement" -h "$TAG" -h "int:value:100" -i "$icon" \
    "$name" "✓  Prêt"
EOF
chmod +x "$SC/ob-screenshot-edit" "$SC/ob-launch-feedback"

# Lanceur rofi : clic simple (sans sélection au survol) + notification de lancement
RL="$SC/rofi-launcher"
if [[ -f "$RL" ]] && ! grep -q 'me-accept-entry' "$RL"; then
  sauve "$RL"
  python3 - "$RL" <<'EOF'
import sys
p=sys.argv[1]; s=open(p).read()
old="    -show drun \\\n"
new=(old+"\t-me-select-entry '' \\\n\t-me-accept-entry MousePrimary \\\n"
     "\t-run-command 'ob-launch-feedback {cmd}' \\\n")
if old in s: open(p,'w').write(s.replace(old,new,1))
else: print("!! rofi-launcher : format inattendu, clic simple non activé")
EOF
fi
# Échap ferme le lanceur (Archcraft ne garde que Alt+F1 pour l'annuler)
# Pas de sélection au survol : ce qu'on tape sélectionne toujours la 1re proposition
[[ -f "$RL" ]] && sed -i '/^\t-hover-select \\$/d' "$RL"
[[ -f "$RL" ]] && sed -i "s/-kb-cancel Alt-F1 \\\\/-kb-cancel 'Escape,Alt-F1' \\\\/" "$RL"

# -----------------------------------------------------------------------------
etape "5/9 Thème des fenêtres : barre de titre fine et sombre"
SRC=/usr/share/themes/OB-Arc-Dark
DST="$HOME/.themes/OB-Arc-Dark-Slim"
if [[ -d "$SRC/openbox-3" ]]; then
  mkdir -p "$HOME/.themes"; rm -rf "$DST"; cp -r "$SRC" "$DST"
  sed -i -e 's/^padding.height: .*/padding.height: 3/' -e 's/^padding.width: .*/padding.width: 6/' \
         -e 's/^border.width: .*/border.width: 1/' \
         -e '/^window\.\(active\|inactive\)\.\(title\.bg\|button\.[a-z.]*bg\|title\.separator\|border\|client\)\.color/s/#2F343F/#1B1D24/' \
         -e '/^window\.inactive\.label\.text\.color/s/#7F8898/#5C6370/' \
         -e '/^window\.\(active\|inactive\)\.\(handle\|grip\)\.bg\.color/s/#383C4A/#1B1D24/' \
         "$DST/openbox-3/themerc"
else
  echo "!! $SRC absent (paquet archcraft-openbox-themes) : thème fin non créé"
fi

# rc.xml : thème fin, police de titre 8, Ctrl+Impr écran -> capture vers Pinta
sauve "$RC"
python3 - "$RC" <<'EOF'
import re, sys
p=sys.argv[1]; s=open(p).read()
s=re.sub(r'(<theme>\s*<name>)[^<]*(</name>)', r'\1OB-Arc-Dark-Slim\2', s, count=1)
s=re.sub(r'(<font place="(?:Active|Inactive)Window">\s*<name>[^<]*</name>\s*<size>)\d+(</size>)', r'\g<1>8\2', s)
s, n=re.subn(r'(<keybind key="C-Print">\s*<action name="Execute">\s*<command>)[^<]*(</command>)',
             r'\1ob-screenshot-edit\2', s, count=1)
if n == 0:
    s=s.replace('</keyboard>','''  <keybind key="C-Print">
      <action name="Execute">
        <command>ob-screenshot-edit</command>
      </action>
    </keybind>
  </keyboard>''',1)
open(p,'w').write(s)
EOF
xmllint --noout "$RC" 2>/dev/null || echo "!! rc.xml invalide : restaure $RC.avant-10"

# Le menu Styles d'Archcraft réécrit rc.xml depuis theme.bash : on l'aligne aussi
TB="$OB/themes/default/theme.bash"
if [[ -f "$TB" ]]; then
  sauve "$TB"
  sed -i -e "s/^ob_theme=.*/ob_theme='OB-Arc-Dark-Slim'/" -e "s/^ob_font_size=.*/ob_font_size='8'/" "$TB"
fi

# -----------------------------------------------------------------------------
etape "6/9 Mode sombre des applis GTK (Thunar...)"
xfconf-query -c xsettings -p /Net/ThemeName -s Arc-Dark 2>/dev/null \
  || xfconf-query -c xsettings -p /Net/ThemeName -n -t string -s Arc-Dark
xfconf-query -c xsettings -p /Gtk/ApplicationPreferDarkTheme -s true 2>/dev/null \
  || xfconf-query -c xsettings -p /Gtk/ApplicationPreferDarkTheme -n -t bool -s true
gsettings set org.gnome.desktop.interface color-scheme prefer-dark 2>/dev/null || true
gsettings set org.gnome.desktop.interface gtk-theme Arc-Dark 2>/dev/null || true

# -----------------------------------------------------------------------------
etape "7/9 Dock du bas et barre du haut"
AS="$OB/autostart"
[[ -f "$AS" ]] && sed -i 's/^run plank$/# run plank  # désactivé (x1-arch 10)/' "$AS"
pkill -x plank 2>/dev/null || true
# Spotify dans polybar : trait fin d'avancement sous le titre, icône pause en pause
cat > "$PB/scripts/musique.sh" <<'X1EOF'
#!/usr/bin/env bash
# Spotify dans polybar : icône (logo en lecture, pause en pause, mêmes dimensions),
# « Artiste — Titre », et un trait fin sous le texte qui montre l'avancement.
VERT='#1DB954'
MAX=50                       # longueur max du texte (caractères)
ICON_PLAY=$'\U000F04C7'      # nf-md-spotify
ICON_PAUSE=$'\U000F03E5'     # nf-md-pause_circle (même gabarit Material Design)

icone() { printf '%%{T2}%%{F%s}%s%%{F-}%%{T-} ' "$VERT" "$1"; }

dernier=""
while :; do
  ligne=$(playerctl -p spotify metadata --format \
    '{{status}}|{{position}}|{{mpris:length}}|{{artist}} — {{title}}' 2>/dev/null)
  IFS='|' read -r etat pos duree titre <<<"$ligne"
  case "$etat" in
    Playing|Paused)
      [[ $etat == Playing ]] && ic=$ICON_PLAY || ic=$ICON_PAUSE
      (( ${#titre} > MAX )) && titre="${titre:0:MAX-1}…"
      titre=${titre//%/%%}
      n=${#titre}; fait=0
      [[ $duree =~ ^[0-9]+$ && $pos =~ ^[0-9]+$ ]] && (( duree > 0 )) && fait=$(( pos * n / duree ))
      (( fait > n )) && fait=$n
      sortie="$(icone "$ic")%{u$VERT}%{+u}${titre:0:fait}%{-u}${titre:fait}"
      ;;
    *) sortie="$(icone "$ICON_PLAY")Spotify" ;;
  esac
  [[ $sortie != "$dernier" ]] && { echo "$sortie"; dernier=$sortie; }
  sleep 1
done
X1EOF
chmod +x "$PB/scripts/musique.sh"
# Survol du module Spotify : les 5 boutons du lecteur, cadre de largeur fixe
cat > "$PB/scripts/musique.py" <<'X1EOF'
#!/usr/bin/env python3
"""Spotify dans polybar.

Normal  : icône (logo en lecture, pause en pause) + « Artiste — Titre », avec un trait
          fin sous le texte qui montre l'avancement du morceau.
Survol  : les 5 boutons du lecteur (aléatoire, précédent, lecture/pause, suivant,
          répétition), cliquables, à la même largeur que le titre.

Polybar ne gère pas le survol : on lit la position du pointeur (python-xlib) et on
repère la pastille du module en lisant une ligne de pixels de la barre.
"""
import json
import os
import subprocess
import sys
import time

from Xlib import X, display

GREEN = "#1DB954"
DIM = "#5A6477"
MAX = 50                 # longueur max du titre (caractères)
MIN_CHARS = 26           # largeur minimale du module (place pour les boutons)
CHAR_PX = 8              # largeur d'un caractère (JetBrains Mono 10)
BAR_H = 38               # hauteur de la fenêtre polybar
ROW_Y = 19               # ligne de pixels sondée (milieu de la barre)
BG = (0x0E, 0x0F, 0x13)  # fond de la barre (colors.ini BACKGROUND)
TICK = 0.1
CTL = "playerctl -p spotify "
KEY = os.path.expanduser("~/.config/openbox/themes/default/polybar/scripts/spotify-touche.sh") + " "
LAUNCH = "setsid -f flatpak run com.spotify.Client"
CACHE = os.path.expanduser("~/.cache/polybar-musique.json")

I_SPOTIFY, I_PAUSE_CIRCLE = "\U000F04C7", "\U000F03E5"
I_SHUFFLE, I_SHUFFLE_OFF = "\U000F049D", "\U000F049E"
I_PREV, I_NEXT = "\U000F04AE", "\U000F04AD"
I_PLAY, I_PAUSE = "\U000F040A", "\U000F03E4"
I_REPEAT, I_REPEAT_ONE, I_REPEAT_OFF = "\U000F0456", "\U000F0458", "\U000F0457"

d = display.Display()
root = d.screen().root
SCREEN_W = d.screen().width_in_pixels


def sh(cmd):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout.strip()


def act(cmd, text, btn=1):
    return "%%{A%d:%s:}%s%%{A}" % (btn, cmd.replace(":", "\\:"), text)


def icon(glyph, color):
    return "%%{T2}%%{F%s}%s%%{F-}%%{T-}" % (color, glyph)


def read_player():
    out = sh(CTL + "metadata --format "
             "'{{status}}|{{position}}|{{mpris:length}}|{{shuffle}}|{{loop}}|{{artist}} — {{title}}'")
    parts = out.split("|", 5)
    if len(parts) < 6 or parts[0] not in ("Playing", "Paused"):
        return None
    st, pos, dur, shuf, loop, title = parts
    return {"status": st, "pos": int(pos) if pos.isdigit() else 0,
            "dur": int(dur) if dur.isdigit() else 0,
            "shuffle": shuf == "true", "loop": loop or "None", "title": title}


def fit_title(title):
    if len(title) > MAX:
        title = title[:MAX - 1] + "…"
    return title.ljust(MIN_CHARS) if len(title) < MIN_CHARS else title


def normal_line(p):
    if not p:
        # Spotify fermé : un clic le lance (Flatpak)
        return act(LAUNCH, icon(I_SPOTIFY, GREEN) + " Spotify")
    ic = I_SPOTIFY if p["status"] == "Playing" else I_PAUSE_CIRCLE
    t = fit_title(p["title"])
    n = len(t.rstrip())
    done = min(n, p["pos"] * n // p["dur"]) if p["dur"] > 0 else 0
    t = t.replace("%", "%%")
    body = "%%{u%s}%%{+u}%s%%{-u}%s" % (GREEN, t[:done], t[done:])
    return act(CTL + "play-pause", icon(ic, GREEN) + " " + body)


def buttons(p):
    sh_on = p and p["shuffle"]
    loop = p["loop"] if p else "None"
    playing = p and p["status"] == "Playing"
    b_shuf = act(KEY + "ctrl+s", icon(I_SHUFFLE if sh_on else I_SHUFFLE_OFF, GREEN if sh_on else DIM))
    b_prev = act(CTL + "previous", icon(I_PREV, "#ABB2BF"))
    b_play = act(CTL + "play-pause", icon(I_PAUSE if playing else I_PLAY, GREEN))
    b_next = act(CTL + "next", icon(I_NEXT, "#ABB2BF"))
    g = {"Playlist": I_REPEAT, "Track": I_REPEAT_ONE}.get(loop, I_REPEAT_OFF)
    # Spotify ignore shuffle/loop via playerctl : on passe par ses raccourcis clavier
    b_loop = act(KEY + "ctrl+r", icon(g, GREEN if loop != "None" else DIM))
    return "   ".join((b_shuf, b_prev, b_play, b_next, b_loop))


def hover_line(p, pad):
    """Boutons centrés, avec un décalage au pixel près pour garder la largeur du titre."""
    left = max(0, pad) // 2
    right = max(0, pad) - left
    return "%%{O%d}%s%%{O%d}" % (left, buttons(p), right)


def load_cache():
    try:
        with open(CACHE) as f:
            return {k: int(v) for k, v in json.load(f).items()}
    except Exception:
        return {}


def save_cache(c):
    try:
        os.makedirs(os.path.dirname(CACHE), exist_ok=True)
        with open(CACHE, "w") as f:
            json.dump(c, f)
    except Exception:
        pass


def is_green(px):
    r, g, b = px
    return g > 140 and r < 90 and b < 130


def pill_at(x):
    """(début, fin, contient_du_vert) de la pastille sous x, ou None si x est sur le fond."""
    try:
        img = root.get_image(0, ROW_Y, SCREEN_W, 1, X.ZPixmap, 0xFFFFFFFF)
    except Exception:
        return None
    data = img.data
    px = lambda i: (data[4 * i + 2], data[4 * i + 1], data[4 * i])
    if px(x) == BG:
        return None
    a = x
    while a > 0 and px(a - 1) != BG:
        a -= 1
    b = x
    while b < SCREEN_W - 1 and px(b + 1) != BG:
        b += 1
    green = any(is_green(px(i)) for i in range(a, b + 1))
    return a, b, green


def main():
    last_out = None
    player, next_poll = None, 0.0
    hover = False
    base = load_cache()   # largeur (px) de la pastille avec boutons et sans décalage, par état
    normal_w = None       # largeur (px) de la pastille en mode normal
    pad = 0               # décalage total (px) ajouté autour des boutons
    while True:
        now = time.monotonic()
        if now >= next_poll:
            player, next_poll = read_player(), now + 1.0
        key = player["status"] if player else "none"

        ptr = root.query_pointer()
        in_bar = ptr.root_y < BAR_H
        span = pill_at(ptr.root_x) if in_bar else None
        over_us = bool(span and span[2])

        if not hover and over_us and player:
            normal_w = span[1] - span[0] + 1
            pad = normal_w - base.get(key, next(iter(base.values()), 200))  # lecture/pause : même gabarit
            hover = True
        elif hover:
            if not over_us:
                hover = False
            elif last_out and last_out.startswith("%{O"):
                w = span[1] - span[0] + 1
                if w != normal_w:                     # apprend la vraie largeur des boutons
                    base[key] = w - max(0, pad)
                    pad = normal_w - base[key]
                    save_cache(base)
                elif base.get(key) != normal_w - max(0, pad):
                    base[key] = normal_w - max(0, pad)
                    save_cache(base)

        out = hover_line(player, pad) if hover else normal_line(player)
        if out != last_out:
            print(out, flush=True)
            last_out = out
        time.sleep(TICK)


if __name__ == "__main__":
    try:
        main()
    except (BrokenPipeError, KeyboardInterrupt):
        sys.exit(0)
X1EOF
cat > "$PB/scripts/spotify-touche.sh" <<'X1EOF'
#!/usr/bin/env bash
# Envoie un raccourci clavier à Spotify (aléatoire : ctrl+s, répétition : ctrl+r).
# Spotify ignore ces réglages via MPRIS/playerctl : on lui donne le focus un instant.
W=$(xdotool search --onlyvisible --classname '^spotify$' | head -1)
[[ -n $W ]] || exit 0
prev=$(xdotool getactivewindow 2>/dev/null)
xdotool windowactivate --sync "$W" && sleep 0.05 && xdotool key --clearmodifiers "$1"
sleep 0.05
[[ -n $prev && $prev != "$W" ]] && xdotool windowactivate "$prev"
X1EOF
chmod +x "$PB/scripts/musique.py" "$PB/scripts/spotify-touche.sh"
python3 - "$PB" <<'X1EOF'
import sys
d=sys.argv[1]+'/'
m=open(d+'modules.ini').read()
i=m.find('[module/musique]')
if i >= 0:
    j=m.find('[module/', i+5); j=len(m) if j < 0 else j
    b='\n'.join(l for l in m[i:j].split('\n')
                if not l.startswith(('format-prefix', 'label-maxlen', 'click-left')))
    b=b.replace('scripts/musique.sh', 'scripts/musique.py')
    m=m[:i]+b+m[j:]
    open(d+'modules.ini','w').write(m)
c=open(d+'config.ini').read().replace('\nline-size = 2\n', '\nline-size = 1\n')
open(d+'config.ini','w').write(c)
X1EOF
# Doublons Wi-Fi / Bluetooth dans la zone de notification (polybar a déjà ses modules) ;
# xfce-polkit : déjà lancé par l'autostart Openbox, un 2e exemplaire affichait une erreur
mkdir -p "$HOME/.config/autostart"
for a in nm-applet blueman xfce-polkit; do
  printf '[Desktop Entry]\nType=Application\nName=%s\nHidden=true\n' "$a" > "$HOME/.config/autostart/$a.desktop"
done
pkill -x nm-applet 2>/dev/null || true
pkill -f '/usr/bin/[b]lueman-' 2>/dev/null || true
# Bouton power tout à droite, icônes de la zone de notification juste avant
[[ -f "$PB/config.ini" ]] && sed -i 's/^\(modules-right = .*\)LD sysmenu RD dot-alt LD tray RD$/\1LD tray RD dot-alt LD sysmenu RD/' "$PB/config.ini"
# Module Bluetooth : actualisation toutes les 3 s au lieu de 1 s (moins de réveils CPU)
[[ -f "$PB/modules.ini" ]] && sed -i '/scripts\/bluetooth.sh$/{n;s/^interval = 1$/interval = 3/}' "$PB/modules.ini"
# Polybar : largeur fixe pour les valeurs qui changent (sinon toute la barre se décale)
python3 - "$PB/modules.ini" <<'X1EOF'
import re, sys
p = sys.argv[1]; s = open(p).read()
def mod(name, old, new):
    global s
    i = s.find('[module/%s]' % name)
    if i < 0: return
    j = s.find('\n[module/', i + 5); j = len(s) if j < 0 else j
    s = s[:i] + s[i:j].replace(old, new, 1) + s[j:]
mod('cpu', 'label = " %percentage%%"', 'label = " %percentage:2%%"')
mod('memory', 'label = " %mb_used%"', 'label = " %mb_used:9%"')
mod('backlight', 'label = %percentage%%', 'label = %percentage:3%%')
mod('battery', 'label-charging = %percentage%%', 'label-charging = %percentage:2%%')
mod('battery', 'label-discharging = %percentage%%', 'label-discharging = %percentage:2%%')
if '\nlabel-volume = %percentage:3%%' not in s:
    mod('volume', 'format-volume = <ramp-volume> <label-volume>\n',
        'format-volume = <ramp-volume> <label-volume>\nlabel-volume = %percentage:3%%\n')
open(p, 'w').write(s)
X1EOF
# Mises à jour : contrôle quotidien (paquets + actualités Arch, sans rien installer),
# icône dans polybar (clic = mise à jour guidée), Flatpak mis à jour automatiquement
cat > "$SC/ob-maj-verif" <<'X1EOF'
#!/usr/bin/env python3
"""ob-maj-verif — contrôle quotidien des mises à jour Arch (sans rien télécharger
ni installer).

  - nombre de paquets à mettre à jour (checkupdates : base de données temporaire,
    le système n'est pas touché),
  - actualités Arch publiées depuis la dernière mise à jour complète (certaines
    demandent une intervention manuelle avant « pacman -Syu »).

Écrit l'état dans ~/.cache/ob-maj/etat (« paquets actualités », lu par polybar)
et affiche une notification s'il y a quelque chose. Lancé par ob-maj-verif.timer.
Option --silencieux : met à jour l'état sans notification (après une mise à jour).
"""
import datetime as dt
import email.utils
import json
import os
import re
import subprocess
import sys
import urllib.request
import xml.etree.ElementTree as ET

CACHE = os.path.expanduser("~/.cache/ob-maj")
FLUX = "https://archlinux.org/feeds/news/"
ICONE = "/usr/share/icons/Papirus-Dark/48x48/apps/system-software-update.svg"


def derniere_maj():
    """Date de la dernière mise à jour complète (journal de pacman)."""
    last = None
    try:
        with open("/var/log/pacman.log", errors="replace") as f:
            for line in f:
                if "starting full system upgrade" in line:
                    last = line
    except OSError:
        pass
    if not last:
        return dt.datetime.fromtimestamp(0, dt.timezone.utc)
    return dt.datetime.fromisoformat(last[1:last.index("]")])


def actualites(depuis):
    """Actualités Arch publiées après « depuis » : liste de dicts titre/date/lien/texte."""
    req = urllib.request.Request(FLUX, headers={"User-Agent": "ob-maj-verif"})
    with urllib.request.urlopen(req, timeout=20) as r:
        root = ET.fromstring(r.read())
    out = []
    for it in root.iter("item"):
        date = email.utils.parsedate_to_datetime(it.findtext("pubDate"))
        if date > depuis:
            texte = re.sub(r"<[^>]+>", "", it.findtext("description") or "")
            out.append({"titre": it.findtext("title"), "date": date.isoformat(),
                        "lien": it.findtext("link"), "texte": texte.strip()})
    return out


def paquets():
    r = subprocess.run(["checkupdates"], capture_output=True, text=True, timeout=300)
    if r.returncode == 2:          # rien à mettre à jour
        return []
    if r.returncode != 0:
        raise RuntimeError(r.stderr.strip() or "checkupdates a échoué")
    return [l for l in r.stdout.splitlines() if l.strip()]


def main():
    os.makedirs(CACHE, exist_ok=True)
    silencieux = "--silencieux" in sys.argv
    try:
        maj = paquets()
    except Exception as e:     # hors ligne, miroir indisponible… : on garde l'ancien état
        print("ob-maj-verif : paquets :", e, file=sys.stderr)
        return
    try:
        news = actualites(derniere_maj())
    except Exception as e:
        print("ob-maj-verif : actualités :", e, file=sys.stderr)
        news = []
    with open(os.path.join(CACHE, "etat"), "w") as f:
        f.write(f"{len(maj)} {len(news)}\n")
    with open(os.path.join(CACHE, "paquets"), "w") as f:
        f.write("\n".join(maj) + ("\n" if maj else ""))
    with open(os.path.join(CACHE, "actualites.json"), "w") as f:
        json.dump(news, f, ensure_ascii=False, indent=1)
    if silencieux or not (maj or news):
        return
    corps = f"{len(maj)} paquet(s) à mettre à jour"
    noyau = [l for l in maj if l.split()[0] in ("linux", "linux-lts")]
    if noyau:
        corps += " (dont le noyau : redémarrage à prévoir)"
    if news:
        corps += f"\n⚠ {len(news)} actualité(s) Arch à lire avant :\n" + \
                 "\n".join("• " + n["titre"] for n in news[:3])
    corps += "\nClic sur l'icône de polybar pour lancer la mise à jour."
    subprocess.run(["dunstify", "-u", "critical" if news else "normal",
                    "-h", "string:x-dunst-stack-tag:obmaj", "-i", ICONE,
                    "Mises à jour Arch", corps])


if __name__ == "__main__":
    main()
X1EOF
chmod +x "$SC/ob-maj-verif"
cat > "$SC/ob-maj" <<'X1EOF'
#!/usr/bin/env bash
# ob-maj — mise à jour du système, guidée (lancée dans un terminal par le clic sur
# l'icône de polybar, ou à la main) :
#   1. affiche les actualités Arch parues depuis la dernière mise à jour
#      (certaines demandent une action manuelle AVANT de mettre à jour),
#   2. liste les paquets et demande confirmation,
#   3. pacman -Syu (snapper prend un instantané avant/après), puis Flatpak,
#   4. signale les fichiers .pacnew à fusionner et un éventuel redémarrage.
set -uo pipefail
C="$HOME/.cache/ob-maj"
V=$'\e[32m'; J=$'\e[33m'; R=$'\e[31m'; G=$'\e[1m'; N=$'\e[0m'

pause() { echo; read -rp "Entrée pour fermer… " _; }
trap pause EXIT

echo "${G}=== Mise à jour du système ===${N}"
echo "Recherche des mises à jour…"
ob-maj-verif --silencieux

# --- 1. Actualités ----------------------------------------------------------------
if [[ -s $C/actualites.json ]] && [[ $(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$C/actualites.json") -gt 0 ]]; then
	echo
	echo "${R}${G}⚠  Actualités Arch depuis ta dernière mise à jour — à lire avant de continuer :${N}"
	python3 - "$C/actualites.json" <<'PY'
import json, sys, textwrap
for n in json.load(open(sys.argv[1])):
    print(f"\n\033[1m• {n['titre']}\033[0m  ({n['date'][:10]})\n  {n['lien']}")
    print(textwrap.indent(textwrap.fill(n['texte'][:900], 90), "  "))
PY
fi

# --- 2. Paquets -------------------------------------------------------------------
nb=$(wc -l < "$C/paquets" 2>/dev/null || echo 0)
echo
if (( nb == 0 )); then
	echo "${V}Paquets Arch : déjà à jour.${N}"
else
	echo "${G}$nb paquet(s) à mettre à jour :${N}"
	column -t < "$C/paquets" | sed 's/^/  /'
	echo
	read -rp "Lancer la mise à jour ? [O/n] " rep
	[[ ${rep,,} == n* ]] && { echo "Annulé."; exit 0; }
	echo
	if ! sudo pacman -Syu; then
		echo "${R}La mise à jour pacman a échoué ou a été interrompue.${N}"
		echo "Un instantané snapper a été pris avant : retour arrière possible."
		exit 1
	fi
fi

# --- 3. Flatpak -------------------------------------------------------------------
echo
echo "${G}Applications Flatpak…${N}"
flatpak update -y --noninteractive 2>&1 | grep -v '^$' | tail -n 5
flatpak uninstall --unused -y --noninteractive >/dev/null 2>&1

# --- 3b. Micrologiciels (BIOS/UEFI, SSD, dock, clavier... via fwupd/LVFS) ---------
if command -v fwupdmgr >/dev/null; then
	echo
	echo "${G}Micrologiciels (fwupd)…${N}"
	fwupdmgr refresh --force >/dev/null 2>&1
	if fwupdmgr get-updates --no-unreported-check >/dev/null 2>&1; then
		fwupdmgr get-updates --no-unreported-check 2>/dev/null | grep -E '│|├|└' | head -n 20
		read -rp "Installer ces micrologiciels (redémarrage parfois demandé) ? [o/N] " rep
		[[ ${rep,,} == o* ]] && fwupdmgr update --no-unreported-check
	else
		echo "${V}Micrologiciels : à jour (ou matériel non géré).${N}"
	fi
fi

# --- 4. Après-coup ----------------------------------------------------------------
echo
pn=$(pacdiff -o 2>/dev/null)
if [[ -n $pn ]]; then
	echo "${J}Fichiers de configuration à fusionner (.pacnew) :${N}"
	echo "$pn" | sed 's/^/  /'
	echo "  -> « sudo DIFFPROG=meld pacdiff » ou « sudo pacdiff » pour les traiter."
fi
courant=$(uname -r)
if [[ ! -d /usr/lib/modules/$courant ]]; then
	echo "${J}${G}Le noyau a été mis à jour : redémarre pour l'utiliser.${N}"
fi
ob-maj-verif --silencieux
echo "${V}${G}Terminé.${N}"
X1EOF
chmod +x "$SC/ob-maj"
cat > "$PB/scripts/maj.sh" <<'X1EOF'
#!/usr/bin/env bash
# Icône des mises à jour Arch dans polybar (vide = rien à faire -> module caché).
read -r n a < "$HOME/.cache/ob-maj/etat" 2>/dev/null || exit 0
[[ ${n:-0} -eq 0 && ${a:-0} -eq 0 ]] && { echo ""; exit 0; }
if (( ${a:-0} > 0 )); then
	echo "%{F#E06C75}󰚰%{F-} ${n} %{F#E06C75}!%{F-}"     # actualité Arch à lire
else
	echo "%{F#E5C07B}󰚰%{F-} ${n}"
fi
X1EOF
chmod +x "$PB/scripts/maj.sh"
cat > "$HOME/.config/systemd/user/ob-maj-verif.service" <<'X1EOF'
[Unit]
Description=Contrôle des mises à jour Arch (sans installer) + actualités Arch
After=network-online.target

[Service]
Type=oneshot
ExecStart=%h/.config/openbox/scripts/ob-maj-verif
Nice=10
X1EOF
cat > "$HOME/.config/systemd/user/ob-maj-verif.timer" <<'X1EOF'
[Unit]
Description=Contrôle quotidien des mises à jour Arch

[Timer]
OnBootSec=15min
OnCalendar=daily
RandomizedDelaySec=30min
Persistent=true

[Install]
WantedBy=timers.target
X1EOF
cat > "$HOME/.config/systemd/user/flatpak-maj.service" <<'X1EOF'
[Unit]
Description=Mise à jour automatique des applications Flatpak
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/bin/flatpak update -y --noninteractive
ExecStart=/usr/bin/flatpak uninstall --unused -y --noninteractive
Nice=10
IOSchedulingClass=idle
X1EOF
cat > "$HOME/.config/systemd/user/flatpak-maj.timer" <<'X1EOF'
[Unit]
Description=Mise à jour quotidienne des applications Flatpak

[Timer]
OnBootSec=20min
OnCalendar=daily
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
X1EOF
systemctl --user daemon-reload
systemctl --user enable --now ob-maj-verif.timer flatpak-maj.timer
if ! grep -q '^\[module/maj\]' "$PB/modules.ini"; then
  cat >> "$PB/modules.ini" <<'X1EOF'

;; Mises à jour Arch (x1-arch) : icône visible seulement s'il y en a ; clic = mise à jour guidée
[module/maj]
type = custom/script
exec = ~/.config/openbox/themes/default/polybar/scripts/maj.sh
interval = 60
format = <label>
format-background = ${color.BACKGROUND}
format-padding = 1
format-font = 1
label = %output%
click-left = alacritty --title "Mise à jour" -e ~/.config/openbox/scripts/ob-maj &
X1EOF
fi
sed -i 's/^modules-right = volume dot /modules-right = maj volume dot /' "$PB/config.ini"
# Polybar, clics : processeur -> btop, mémoire -> fermer un processus, disque -> Thunar,
# batterie -> bascule « bureau » (80 %) / « voyage » (100 %), avec indicateur du mode voyage
cat > "$SC/ob-tueur" <<'X1EOF'
#!/usr/bin/env bash
# ob-tueur — fermer un processus (clic sur l'indicateur de mémoire dans polybar).
# Liste tes processus, du plus gourmand en mémoire au moins gourmand ; choisis-en un,
# puis « Fermer » (demande polie, SIGTERM) ou « Forcer » (SIGKILL, si bloqué).
RASI="$HOME/.config/openbox/themes/default/rofi/bluetooth.rasi"
rofi_menu() {
	rofi -dmenu -i -theme "$RASI" -hover-select -me-select-entry '' -me-accept-entry MousePrimary \
		-kb-cancel 'Escape' -p "$1"
}

liste=$(ps -u "$USER" -o pid=,rss=,comm= --sort=-rss | head -n 40 | awk '
	$3 !~ /^(ps|head|awk|rofi|ob-tueur|bash)$/ {
		mo = $2 / 1024
		taille = (mo >= 1024) ? sprintf("%5.1f Go", mo / 1024) : sprintf("%5.0f Mo", mo)
		printf "%s   %-28s  [%s]\n", taille, $3, $1
	}')
choix=$(rofi_menu "Mémoire" <<<"$liste") || exit 0
pid=$(sed -n 's/.*\[\([0-9]*\)\]$/\1/p' <<<"$choix")
nom=$(awk '{print $3}' <<<"$choix")
[[ -n $pid ]] || exit 0

action=$(printf 'Fermer %s\nForcer la fermeture (si bloqué)\nAnnuler\n' "$nom" | rofi_menu "$nom") || exit 0
case "$action" in
	Fermer*) sig=TERM ;;
	Forcer*) sig=KILL ;;
	*) exit 0 ;;
esac
if kill -s "$sig" "$pid" 2>/dev/null; then
	dunstify -u low -h string:x-dunst-stack-tag:obtueur "Processus fermé" "$nom (pid $pid, signal $sig)"
else
	dunstify -u normal -h string:x-dunst-stack-tag:obtueur "Impossible de fermer" "$nom (pid $pid)"
fi
X1EOF
chmod +x "$SC/ob-tueur"
cat > "$SC/ob-batterie-mode" <<'X1EOF'
#!/usr/bin/env bash
# ob-batterie-mode — bascule de la limite de charge (clic sur la batterie dans polybar).
#   mode « bureau »  : charge arrêtée à 80 % (reprise sous 75 %) — préserve la batterie
#   mode « voyage »  : charge complète à 100 % (jusqu'au prochain retour en mode bureau
#                      ou au prochain redémarrage)
# Sans mot de passe grâce à /etc/sudoers.d/batterie-mode (NOPASSWD limité aux deux
# commandes tlp ci-dessous) ; à défaut, mot de passe demandé dans rofi (sudo -A).
F=/sys/class/power_supply/BAT0/charge_control_end_threshold
ICON=/usr/share/icons/Papirus-Dark/48x48/status/battery-full-charging.svg
export SUDO_ASKPASS="$HOME/.config/openbox/scripts/rofi-askpass"
fin=$(cat "$F" 2>/dev/null || echo 80)
tlp_root() { sudo -n /usr/bin/tlp "$@" 2>/dev/null || sudo -A /usr/bin/tlp "$@"; }

if (( fin >= 95 )); then
	tlp_root setcharge BAT0 >/dev/null 2>&1 \
		&& msg="Mode bureau : charge arrêtée à $(cat "$F") % (batterie préservée)" \
		|| msg="Échec : limite de charge inchangée"
else
	tlp_root fullcharge BAT0 >/dev/null 2>&1 \
		&& msg="Mode voyage : charge jusqu'à $(cat "$F") %\nReclique pour revenir au mode bureau." \
		|| msg="Échec : limite de charge inchangée"
fi
dunstify -u low -h string:x-dunst-stack-tag:obbatmode -i "$ICON" "Batterie" "$msg"
X1EOF
chmod +x "$SC/ob-batterie-mode"
cat > "$PB/scripts/batmode.sh" <<'X1EOF'
#!/usr/bin/env bash
# Indicateur du mode « voyage » (charge jusqu'à 100 %) ; rien en mode bureau (80 %).
fin=$(cat /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null || echo 80)
(( fin >= 95 )) && echo "%{F#E5C07B}󰂄 100%{F-}" || echo ""
X1EOF
chmod +x "$PB/scripts/batmode.sh"
python3 - "$PB/modules.ini" <<'X1EOF'
import re, sys
p = sys.argv[1]; s = open(p).read()
def wrap(mod, key, cmd):
    global s
    i = s.find('[module/%s]' % mod)
    if i < 0: return
    j = s.find('\n[module/', i + 5); j = len(s) if j < 0 else j
    blk = s[i:j]
    m = re.search(r'^%s = (.*)$' % re.escape(key), blk, re.M)
    if not m or '%{A1:' in m.group(1): return
    blk = blk[:m.start(1)] + '%{A1:' + cmd.replace(':', '\\:') + ':}' + m.group(1) + '%{A}' + blk[m.end(1):]
    s = s[:i] + blk + s[j:]
wrap('cpu', 'format', 'alacritty --title btop -e btop &')
wrap('memory', 'format', '~/.config/openbox/scripts/ob-tueur &')
wrap('filesystem', 'format-mounted', 'thunar &')
for k in ('format-charging', 'format-discharging', 'format-full', 'format-low'):
    wrap('battery', k, '~/.config/openbox/scripts/ob-batterie-mode &')
if '[module/batmode]' not in s:
    s += """
;; Mode « voyage » de la batterie (charge à 100 %) : visible seulement dans ce mode (x1-arch)
[module/batmode]
type = custom/script
exec = ~/.config/openbox/themes/default/polybar/scripts/batmode.sh
interval = 5
format = <label>
format-background = ${color.BACKGROUND}
format-padding = 0
label = %output%
click-left = ~/.config/openbox/scripts/ob-batterie-mode &
"""
open(p, 'w').write(s)
X1EOF
sed -i 's/^\(modules-right = .*\)battery dot /\1battery batmode dot /' "$PB/config.ini"
# Polybar réseau : connexion réellement utilisée (Wi-Fi, câble RJ45/USB, 4G) + débits ↓/↑
cat > "$PB/scripts/reseau.sh" <<'X1EOF'
#!/usr/bin/env bash
# Polybar : connexion réellement utilisée (route par défaut) + débits compacts.
#   Wi-Fi     󰤨 NomDuRéseau  ↓1.2M ↑ 34K   (icône selon le signal)
#   Câble     󰈀 RJ45         ↓ 12M ↑1.1M   (RJ45 ou adaptateur USB)
#   4G        󰣺 Mobile       ↓…    ↑…
#   Rien      󰤭 Hors ligne
# Largeur fixe des débits : la barre ne bouge pas. Clic : menu réseau.
MAG='#C678DD'; DIM='#5A6477'
INTERVALLE=2
CLIC='networkmanager_dmenu &'

debit() {   # octets/s -> 4 caractères : " 12K", "340K", "1.2M", " 12M", "120M"
	local b=$1 k=$(( $1 / 1024 ))
	if   (( k < 1000 ));         then printf '%3dK' "$k"
	elif (( b < 10*1048576 ));   then awk -v b="$b" 'BEGIN{printf "%3.1fM", b/1048576}'
	else                              printf '%3dM' $(( b / 1048576 ))
	fi
}

ssid_cache=""; ssid_dev=""; ssid_t=0
prev_dev=""; prev_rx=0; prev_tx=0
while :; do
	dev=$(ip route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); exit}}')
	if [[ -z $dev || ! -d /sys/class/net/$dev ]]; then
		echo "%{A1:${CLIC}:}%{F${DIM}}󰤭 Hors ligne%{F-}%{A}"
		prev_dev=""; sleep "$INTERVALLE"; continue
	fi
	read -r rx < "/sys/class/net/$dev/statistics/rx_bytes"
	read -r tx < "/sys/class/net/$dev/statistics/tx_bytes"
	if [[ $dev == "$prev_dev" ]]; then
		drx=$(( (rx - prev_rx) / INTERVALLE )); dtx=$(( (tx - prev_tx) / INTERVALLE ))
		(( drx < 0 )) && drx=0; (( dtx < 0 )) && dtx=0
	else
		drx=0; dtx=0
	fi
	prev_dev=$dev; prev_rx=$rx; prev_tx=$tx

	case $dev in
		wl*)
			now=$SECONDS
			if [[ $dev != "$ssid_dev" ]] || (( now - ssid_t >= 15 )); then
				ssid_cache=$(nmcli -t -f active,ssid dev wifi list ifname "$dev" --rescan no 2>/dev/null | awk -F: '$1=="yes"{print $2; exit}')
				ssid_dev=$dev; ssid_t=$now
			fi
			q=$(awk -v d="$dev:" '$1==d{print int($3)}' /proc/net/wireless 2>/dev/null)
			q=${q:-0}
			if   (( q >= 56 )); then ic=󰤨
			elif (( q >= 42 )); then ic=󰤥
			elif (( q >= 28 )); then ic=󰤢
			elif (( q >= 14 )); then ic=󰤟
			else                     ic=󰤯; fi
			nom=${ssid_cache:-Wi-Fi} ;;
		en*|eth*) ic=󰈀; nom=RJ45 ;;
		ww*)      ic=󰣺; nom=Mobile ;;
		*)        ic=󰛳; nom=$dev ;;
	esac
	(( ${#nom} > 16 )) && nom="${nom:0:15}…"
	echo "%{A1:${CLIC}:}%{F${MAG}}%{T2}${ic}%{T-}%{F-} ${nom} %{F${DIM}}↓%{F-}$(debit "$drx") %{F${DIM}}↑%{F-}$(debit "$dtx")%{A}"
	sleep "$INTERVALLE"
done
X1EOF
chmod +x "$PB/scripts/reseau.sh"
python3 - "$PB/modules.ini" <<'X1EOF'
import sys
p = sys.argv[1]; s = open(p).read()
i = s.find('[module/network]')
if i >= 0 and 'scripts/reseau.sh' not in s:
    j = s.find('\n[module/', i + 5); j = len(s) if j < 0 else j
    new = """[module/network]
; Connexion réellement utilisée (Wi-Fi, câble RJ45/USB, 4G) + débits ↓/↑ (x1-arch)
type = custom/script
exec = ~/.config/openbox/themes/default/polybar/scripts/reseau.sh
tail = true
format = <label>
format-background = ${color.BACKGROUND}
format-padding = 1
label = %output%
"""
    s = s[:i] + new + '\n' + s[j:].lstrip('\n')
    open(p, 'w').write(s)
X1EOF
# Écrans haute densité (ex. 2880x1800 en 14") : sans réglage, X reste à 96 dpi et
# la barre, les menus et le texte sont minuscules. ob-dpi calcule la densité réelle
# (pixels / millimètres annoncés par l'écran) et règle Xft.dpi + xsettings au début
# de la session ; launch.sh de polybar s'en sert écran par écran.
cat > "$SC/ob-dpi" <<'X1EOF'
#!/usr/bin/env bash
# ob-dpi — densité d'affichage (x1-arch)
#   ob-dpi <écran>      affiche le dpi conseillé pour cet écran : 96, 144 ou 192
#   ob-dpi --appliquer  règle Xft.dpi, xsettings (GTK) et la taille du curseur d'après
#                       l'écran interne (sinon le principal) ; rien à faire à 96 dpi.
# Forcer une valeur pour tous les écrans : echo 120 > ~/.config/ob-dpi
FORCE="$HOME/.config/ob-dpi"
dpi_ecran() {
	if [[ -s $FORCE ]]; then tr -dc 0-9 < "$FORCE"; return; fi
	xrandr --query | awk -v m="$1" '$1 == m && $2 == "connected" {
		px = 0
		for (i = 3; i <= NF; i++) if ($i ~ /^[0-9]+x[0-9]+\+/) { split($i, g, "x"); px = g[1] }
		mm = $(NF-2); sub("mm", "", mm)
		if (px > 0 && mm + 0 > 0) { d = px * 25.4 / mm; print (d >= 210 ? 192 : (d >= 170 ? 144 : 96)) }
		exit }'
}
if [[ ${1:-} != --appliquer ]]; then
	d=$(dpi_ecran "${1:?usage : ob-dpi <écran> | --appliquer}")
	echo "${d:-96}"; exit 0
fi
ecrans=$(xrandr --query | awk '$2 == "connected"')
out=$(awk '$1 ~ /^(eDP|LVDS|DSI)/ {print $1; exit}' <<<"$ecrans")
[[ -n $out ]] || out=$(awk '$3 == "primary" {print $1; exit}' <<<"$ecrans")
[[ -n $out ]] || out=$(awk 'NR == 1 {print $1}' <<<"$ecrans")
d=$(dpi_ecran "$out"); [[ $d =~ ^[0-9]+$ ]] || d=96
(( d == 96 )) && [[ ! -s $FORCE ]] && exit 0
cur=$(( 24 * d / 96 ))
printf 'Xft.dpi: %s\nXcursor.size: %s\n' "$d" "$cur" | xrdb -merge
xfconf-query -c xsettings -p /Xft/DPI -n -t int -s "$d" 2>/dev/null
xfconf-query -c xsettings -p /Gtk/CursorThemeSize -n -t int -s "$cur" 2>/dev/null
openbox --reconfigure 2>/dev/null
exit 0
X1EOF
chmod +x "$SC/ob-dpi"
# Au début de la session, avant le fond d'écran, la barre et les applis
if ! grep -q 'scripts/ob-dpi' "$AS"; then
  if grep -q '^# Restore wallpaper$' "$AS"; then
    sed -i 's|^# Restore wallpaper$|# Densité d'"'"'affichage (écrans haute résolution), avant la barre et les applis\n~/.config/openbox/scripts/ob-dpi --appliquer\n\n&|' "$AS"
  else
    sed -i '0,/^run_bg ~\/.config\/openbox\/themes\/launch-bar.sh$/s||~/.config/openbox/scripts/ob-dpi --appliquer\n&|' "$AS"
  fi
fi
"$SC/ob-dpi" --appliquer || true
# Polybar sur petits écrans (1366x768, 1280x800, 1024x768...) : la barre débordait à droite
# (menu système et réseau coupés). launch.sh lance, écran par écran, une variante compacte
# générée à chaque démarrage à partir de config.ini :
#   < 1600 px : sans processeur ni disque, police un cran plus petite
#   < 1280 px : sans mémoire ni musique en plus
python3 - "$PB/launch.sh" <<'X1PY' || echo "!! launch.sh de polybar inattendu : variante petits écrans non ajoutée"
import sys
p = sys.argv[1]; s = open(p).read()
if "x1-arch-compact" in s:
    sys.exit(0)
old = '\tfor mon in $(polybar --list-monitors | cut -d":" -f1); do\n\t\tMONITOR=$mon polybar -q main -c "$DIR"/config.ini &\n\tdone'
new = '''\t# x1-arch-compact : variante compacte pour les écrans étroits (< 1600 px, < 1280 px)
\tcompact() {  # compact <niveau> : écrit config-compact<niveau>.ini à partir de config.ini
\t\tlocal f="$DIR/config-compact$1.ini"
\t\tsed -e '/^modules-left/s/ dot cpu//; /^modules-left/s/ dot filesystem//' \\
\t\t    -e '/^font-0/s/size=10/size=9/; /^font-4/s/size=10/size=9/' "$DIR/config.ini" > "$f"
\t\tif (( $1 >= 2 )); then
\t\t\tsed -i -e '/^modules-left/s/ dot memory//' -e '/^modules-center/s/ dot-alt LD musique RD//' "$f"
\t\tfi
\t\techo "$f"
\t}
\t# x1-arch-dpi : écran haute densité -> barre et polices agrandies (dpi de ob-dpi)
\techelle() {  # echelle <config> <dpi> <écran> : copie de la config mise à l'échelle
\t\tlocal f="$DIR/config-dpi-$3.ini"
\t\tsed -e "/^\\[bar\\/main\\]/a dpi = $2" -e "/^height = /s/=.*/= $(( 26 * $2 / 96 ))/" "$1" > "$f"
\t\techo "$f"
\t}
\tpolybar --list-monitors | while IFS=: read -r mon geo; do
\t\tw=${geo%%x*}; w=${w// /}
\t\tdpi=$("$HOME/.config/openbox/scripts/ob-dpi" "$mon" 2>/dev/null) || dpi=96
\t\t[[ $dpi =~ ^[0-9]+$ ]] || dpi=96
\t\tw=$(( w * 96 / dpi ))
\t\tcfg="$DIR/config.ini"
\t\tif (( w < 1280 )); then cfg=$(compact 2); elif (( w < 1600 )); then cfg=$(compact 1); fi
\t\tif (( dpi != 96 )); then cfg=$(echelle "$cfg" "$dpi" "$mon"); fi
\t\tMONITOR=$mon polybar -q main -c "$cfg" &
\tdone'''
if old not in s:
    sys.exit(1)
open(p, 'w').write(s.replace(old, new, 1))
X1PY
# Mise à niveau d'un launch.sh déjà modifié par une version précédente (sans dpi)
python3 - "$PB/launch.sh" <<'X1PY' || echo "!! launch.sh de polybar inattendu : mise à l'échelle HiDPI non ajoutée"
import sys
p = sys.argv[1]; s = open(p).read()
if "x1-arch-dpi" in s:
    sys.exit(0)
old = '''\tpolybar --list-monitors | while IFS=: read -r mon geo; do
\t\tw=${geo%%x*}; w=${w// /}
\t\tcfg="$DIR/config.ini"
\t\tif (( w < 1280 )); then cfg=$(compact 2); elif (( w < 1600 )); then cfg=$(compact 1); fi
\t\tMONITOR=$mon polybar -q main -c "$cfg" &
\tdone'''
new = '''\t# x1-arch-dpi : écran haute densité -> barre et polices agrandies (dpi de ob-dpi)
\techelle() {  # echelle <config> <dpi> <écran> : copie de la config mise à l'échelle
\t\tlocal f="$DIR/config-dpi-$3.ini"
\t\tsed -e "/^\\[bar\\/main\\]/a dpi = $2" -e "/^height = /s/=.*/= $(( 26 * $2 / 96 ))/" "$1" > "$f"
\t\techo "$f"
\t}
\tpolybar --list-monitors | while IFS=: read -r mon geo; do
\t\tw=${geo%%x*}; w=${w// /}
\t\tdpi=$("$HOME/.config/openbox/scripts/ob-dpi" "$mon" 2>/dev/null) || dpi=96
\t\t[[ $dpi =~ ^[0-9]+$ ]] || dpi=96
\t\tw=$(( w * 96 / dpi ))
\t\tcfg="$DIR/config.ini"
\t\tif (( w < 1280 )); then cfg=$(compact 2); elif (( w < 1600 )); then cfg=$(compact 1); fi
\t\tif (( dpi != 96 )); then cfg=$(echelle "$cfg" "$dpi" "$mon"); fi
\t\tMONITOR=$mon polybar -q main -c "$cfg" &
\tdone'''
if old not in s:
    sys.exit(1)
open(p, 'w').write(s.replace(old, new, 1))
X1PY
# Gardien de polybar : relance la barre si elle se bloque en lançant ses scripts
# (défaut connu de polybar : barre figée, modules manquants, SIGTERM ignoré)
cat > "$SC/ob-polybar-garde" <<'X1EOF'
#!/usr/bin/env bash
# ob-polybar-garde — relance polybar s'il est bloqué (lancé chaque minute par
# polybar-garde.timer).
#
# Défaut connu de polybar : en lançant un script de module, le processus « fils »
# peut rester bloqué avant d'exécuter le script (interblocage sur un verrou interne).
# La barre reste affichée mais figée, des modules manquent, et polybar ignore alors
# SIGTERM (launch.sh d'Archcraft attendrait indéfiniment). Signe : un processus
# polybar dont le parent est lui-même polybar, vieux de plus de 20 s.
LAUNCH="$HOME/.config/openbox/themes/default/polybar/launch.sh"
pgrep -x polybar >/dev/null || exit 0          # pas de barre (session sans polybar)

bloque=0
while read -r pid ppid age; do
	[[ $(ps -o comm= -p "$ppid" 2>/dev/null) == polybar ]] && (( age > 20 )) && bloque=1
done < <(ps -C polybar -o pid=,ppid=,etimes=)
(( bloque )) || exit 0

logger -t ob-polybar-garde "polybar bloqué : relance"
pkill -9 -x polybar
for _ in $(seq 20); do pgrep -x polybar >/dev/null || break; sleep 0.2; done
setsid -f bash "$LAUNCH" >/dev/null 2>&1 </dev/null
X1EOF
chmod +x "$SC/ob-polybar-garde"
cat > "$HOME/.config/systemd/user/polybar-garde.service" <<'X1EOF'
[Unit]
Description=Relance polybar s'il est bloqué

[Service]
Type=oneshot
Environment=DISPLAY=:0
ExecStart=%h/.config/openbox/scripts/ob-polybar-garde
X1EOF
cat > "$HOME/.config/systemd/user/polybar-garde.timer" <<'X1EOF'
[Unit]
Description=Surveillance de polybar (chaque minute)

[Timer]
OnBootSec=2min
OnUnitActiveSec=1min
AccuracySec=10s

[Install]
WantedBy=timers.target
X1EOF
systemctl --user daemon-reload
systemctl --user enable --now polybar-garde.timer
# Polybar plus sombre (fond #0E0F13, blocs #181A20)
[[ -f "$PB/colors.ini" ]] && sed -i -E 's/^BACKGROUND = #[0-9A-Fa-f]{6}$/BACKGROUND = #0E0F13/; s/^ALTBACKGROUND = #[0-9A-Fa-f]{6}$/ALTBACKGROUND = #181A20/' "$PB/colors.ini"
# Faux bloc « NA » (batterie) : retiré, y compris de la base que relit 08-poste-dev.sh
for f in "$PB/config.ini" "$PB/config.ini.orig"; do
  [[ -f "$f" ]] && sed -i -E 's/ dot LD btna RD//; s/(modules-right = .*)\bbtna\b/\1battery/' "$f"
done

# -----------------------------------------------------------------------------
etape "8/9 Fenêtres façon Windows, animations, Alacritty transparent"
cat > "$SC/ob-snap" <<'EOF'
#!/usr/bin/env python3
"""ob-snap — snap de fenêtres façon Windows pour Openbox.

- Glisser une fenêtre par sa barre de titre contre un bord de l'écran :
  un aperçu translucide montre la zone cible ; relâcher pour l'appliquer.
    bord gauche/droit -> moitié d'écran ; bord haut -> plein écran ;
    coins -> quart d'écran.
- Pendant le glisser, Win+Gauche/Droite -> la fenêtre part sur le bureau
  précédent/suivant (Openbox emporte la fenêtre en cours de déplacement).

Écoute les événements via l'extension XRecord (fonctionne même pendant que
Openbox a saisi le clavier/la souris). Les placements eux-mêmes sont faits par
des raccourcis Openbox (rc.xml) déclenchés avec xdotool. Dépend de python-xlib
et xdotool ; l'animation de l'aperçu vient de picom.
"""
import os
import subprocess
import time

from Xlib import X, XK, Xatom, display
from Xlib.ext import record
from Xlib.protocol import event as xevent, rq

EDGE = 2        # pixels depuis le bord pour déclencher le snap
CORNER = 150    # longueur (px) de la zone de coin le long de chaque bord
PREVIEW_COLOR = 0x5294E2   # bleu Arc
PREVIEW_OPACITY = 0.30

local = display.Display()   # requêtes
rec = display.Display()     # flux XRecord
scr = local.screen()
root = scr.root
A = local.intern_atom
NET_CURRENT_DESKTOP = A("_NET_CURRENT_DESKTOP")
NET_NUMBER_OF_DESKTOPS = A("_NET_NUMBER_OF_DESKTOPS")
NET_WORKAREA = A("_NET_WORKAREA")
NET_WM_DESKTOP = A("_NET_WM_DESKTOP")
NET_ACTIVE_WINDOW = A("_NET_ACTIVE_WINDOW")
WM_STATE = A("WM_STATE")
NET_WM_WINDOW_OPACITY = A("_NET_WM_WINDOW_OPACITY")

SUPER = {local.keysym_to_keycode(XK.XK_Super_L), local.keysym_to_keycode(XK.XK_Super_R)}
LEFT = local.keysym_to_keycode(XK.XK_Left)
RIGHT = local.keysym_to_keycode(XK.XK_Right)

# zone -> raccourci Openbox qui fait le placement (voir rc.xml)
ZONE_KEYS = {
    "left": "super+ctrl+shift+Left",
    "right": "super+ctrl+shift+Right",
    "max": "super+Up",
    "tl": "super+ctrl+shift+y",
    "tr": "super+ctrl+shift+u",
    "bl": "super+ctrl+shift+b",
    "br": "super+ctrl+shift+n",
}

# Visionneuses de VM : elles capturent tout le clavier quand elles ont le focus,
# Openbox ne voit donc plus Win+flèche -> ob-snap change de bureau à sa place.
VM_CLASSES = {"virt-viewer", "remote-viewer", "virt-manager", "qemu", "qemu-system-x86_64",
              "spicy", "vncviewer", "virtualbox machine", "vmware"}

DEBUG = bool(os.environ.get("OB_SNAP_DEBUG"))


def dbg(*a):
    if DEBUG:
        print("ob-snap:", *a, flush=True)


state = {"super": False, "frame": None, "geom": None, "ptr": None,
         "dragging": False, "zone": None}

# Fenêtre d'aperçu : override-redirect, translucide, animée par picom à l'affichage
preview = root.create_window(
    0, 0, 1, 1, 0, scr.root_depth, X.InputOutput, X.CopyFromParent,
    background_pixel=PREVIEW_COLOR, override_redirect=True)
preview.set_wm_class("ob-snap-preview", "ob-snap-preview")
preview.set_wm_name("ob-snap-preview")
preview.change_property(NET_WM_WINDOW_OPACITY, Xatom.CARDINAL, 32,
                        [int(PREVIEW_OPACITY * 0xFFFFFFFF)])
local.flush()


def frame_geom(win):
    try:
        g = win.get_geometry()
        return (g.x, g.y, g.width, g.height)
    except Exception:
        return None


def window_was_dragged():
    """Vrai si la fenêtre sous le clic a bougé avec le pointeur (déplacement Openbox)."""
    f, g0, p0 = state["frame"], state["geom"], state["ptr"]
    if not f or not g0:
        return False
    g1 = frame_geom(f)
    if not g1 or g1[2:] != g0[2:]:
        return False  # taille changée = redimensionnement, pas un déplacement
    p1 = root.query_pointer()
    moved = abs(g1[0] - g0[0]) + abs(g1[1] - g0[1])
    ptr_moved = abs(p1.root_x - p0[0]) + abs(p1.root_y - p0[1])
    return moved > 0 and ptr_moved > 0


def get_card(atom, idx=0):
    prop = root.get_full_property(atom, X.AnyPropertyType)
    return prop.value[idx] if prop else 0


def workarea():
    prop = root.get_full_property(NET_WORKAREA, X.AnyPropertyType)
    if prop and len(prop.value) >= 4:
        return tuple(prop.value[:4])
    return (0, 0, scr.width_in_pixels, scr.height_in_pixels)


def zone_at(x, y):
    w, h = scr.width_in_pixels, scr.height_in_pixels
    at_l, at_r = x <= EDGE, x >= w - 1 - EDGE
    at_t, at_b = y <= EDGE, y >= h - 1 - EDGE
    near_l, near_r = x < CORNER, x > w - 1 - CORNER
    near_t, near_b = y < CORNER, y > h - 1 - CORNER
    if (at_l and near_t) or (at_t and near_l):
        return "tl"
    if (at_r and near_t) or (at_t and near_r):
        return "tr"
    if (at_l and near_b) or (at_b and near_l):
        return "bl"
    if (at_r and near_b) or (at_b and near_r):
        return "br"
    if at_l:
        return "left"
    if at_r:
        return "right"
    if at_t:
        return "max"
    return None


def zone_rect(zone):
    x, y, w, h = workarea()
    hw, hh = w // 2, h // 2
    return {
        "left": (x, y, hw, h), "right": (x + w - hw, y, hw, h), "max": (x, y, w, h),
        "tl": (x, y, hw, hh), "tr": (x + w - hw, y, hw, hh),
        "bl": (x, y + h - hh, hw, hh), "br": (x + w - hw, y + h - hh, hw, hh),
    }[zone]


def show_preview(zone):
    if zone == state["zone"]:
        return
    if zone is None:
        preview.unmap()
    else:
        x, y, w, h = zone_rect(zone)
        preview.configure(x=x, y=y, width=w, height=h)
        if state["zone"] is None:
            preview.map()
        # sous la fenêtre déplacée, comme sous Windows
        if state["frame"]:
            try:
                preview.configure(sibling=state["frame"], stack_mode=X.Below)
            except Exception:
                pass
    state["zone"] = zone
    local.flush()


def client_of(frame):
    """Fenêtre cliente (celle qui a WM_STATE) dans le cadre Openbox."""
    stack = [frame]
    while stack:
        w = stack.pop()
        try:
            if w.get_full_property(WM_STATE, X.AnyPropertyType):
                return w
            stack.extend(w.query_tree().children)
        except Exception:
            pass
    return None


def carry_to_current_desktop(frame):
    """Openbox change lui-même de bureau sur Win+flèche (même pendant un glisser), mais
    laisse la fenêtre derrière : on l'envoie sur le bureau où on vient d'arriver."""
    client = client_of(frame) if frame else None
    if not client:
        return
    before = get_card(NET_CURRENT_DESKTOP)
    for _ in range(20):                      # attendre le changement (max ~200 ms)
        time.sleep(0.01)
        cur = get_card(NET_CURRENT_DESKTOP)
        if cur != before:
            break
    ev = xevent.ClientMessage(window=client, client_type=NET_WM_DESKTOP,
                              data=(32, [cur, 2, 0, 0, 0]))
    root.send_event(ev, event_mask=X.SubstructureRedirectMask | X.SubstructureNotifyMask)
    local.flush()
    dbg("carry", client.id, "to desktop", cur)


def active_is_vm():
    try:
        wid = get_card(NET_ACTIVE_WINDOW)
        if not wid:
            return False
        cls = local.create_resource_object("window", wid).get_wm_class() or ()
        return any(c.lower() in VM_CLASSES for c in cls)
    except Exception:
        return False


def switch_desktop_for_vm(direction):
    """Win+flèche alors qu'une VM a le focus : si Openbox n'a pas réagi (clavier
    capturé par la visionneuse), on passe nous-mêmes au bureau voisin (avec bouclage).
    Référence = bureau noté à l'appui sur Win (puis après chaque flèche) : Openbox
    peut avoir déjà changé de bureau quand XRecord nous livre la touche."""
    base = state.get("desk_base")
    if base is None:
        base = get_card(NET_CURRENT_DESKTOP)
    cur = base
    for _ in range(15):                      # Openbox a-t-il changé de bureau ? (~150 ms)
        cur = get_card(NET_CURRENT_DESKTOP)
        if cur != base:
            break
        time.sleep(0.01)
    if cur != base:
        state["desk_base"] = cur
        return
    n = get_card(NET_NUMBER_OF_DESKTOPS) or 1
    target = (base + direction) % n
    ev = xevent.ClientMessage(window=root, client_type=NET_CURRENT_DESKTOP,
                              data=(32, [target, X.CurrentTime, 0, 0, 0]))
    root.send_event(ev, event_mask=X.SubstructureRedirectMask | X.SubstructureNotifyMask)
    local.flush()
    state["desk_base"] = target
    dbg("vm: desktop", base, "->", target)


def on_release():
    zone = state["zone"] if state["dragging"] else None
    dbg("release dragging=", state["dragging"], "zone=", zone)
    show_preview(None)
    if zone:
        time.sleep(0.05)  # laisser Openbox terminer le déplacement
        subprocess.run(["xdotool", "key", "--clearmodifiers", ZONE_KEYS[zone]], check=False)


def on_motion(x, y):
    if not state["frame"]:
        return
    if not state["dragging"]:
        state["dragging"] = window_was_dragged()
        if not state["dragging"]:
            return
    z = zone_at(x, y)
    if z != state["zone"]:
        dbg("zone", z, "at", x, y)
    show_preview(z)


def handler(reply):
    if reply.category != record.FromServer or reply.client_swapped or not reply.data:
        return
    data = reply.data
    while data:
        ev, data = rq.EventField(None).parse_binary_value(data, rec.display, None, None)
        try:
            if ev.type == X.MotionNotify:
                on_motion(ev.root_x, ev.root_y)
            elif ev.type == X.KeyPress:
                if ev.detail in SUPER:
                    if not state["super"]:
                        state["desk_base"] = get_card(NET_CURRENT_DESKTOP)
                    state["super"] = True
                elif state["super"] and ev.detail in (LEFT, RIGHT) and state["frame"]:
                    if state["dragging"] or window_was_dragged():
                        carry_to_current_desktop(state["frame"])
                elif state["super"] and ev.detail in (LEFT, RIGHT) and active_is_vm():
                    switch_desktop_for_vm(-1 if ev.detail == LEFT else 1)
            elif ev.type == X.KeyRelease and ev.detail in SUPER:
                state["super"] = False
            elif ev.type == X.ButtonPress and ev.detail == 1:
                p = root.query_pointer()
                f = p.child or None
                if f == preview:
                    f = None
                state.update(frame=f, geom=frame_geom(f) if f else None,
                             ptr=(p.root_x, p.root_y), dragging=False)
                dbg("press", f and f.id, state["geom"])
            elif ev.type == X.ButtonRelease and ev.detail == 1:
                try:
                    on_release()
                finally:
                    state.update(frame=None, geom=None, ptr=None, dragging=False)
        except Exception as e:  # ne jamais laisser mourir le démon
            print("ob-snap:", e, flush=True)


ctx = rec.record_create_context(0, [record.AllClients], [{
    "core_requests": (0, 0), "core_replies": (0, 0),
    "ext_requests": (0, 0, 0, 0), "ext_replies": (0, 0, 0, 0),
    "delivered_events": (0, 0), "device_events": (X.KeyPress, X.MotionNotify),
    "errors": (0, 0), "client_started": False, "client_died": False,
}])
rec.record_enable_context(ctx, handler)
EOF
chmod +x "$SC/ob-snap"
sauve "$HOME/.config/picom.conf"
cat > "$HOME/.config/picom.conf" <<'EOF'
# picom.conf — lancé par ~/.config/openbox/scripts/ob-picom (backend passé en argument)
vsync = true;

# Animations : ouverture/fermeture, minimisation et changement de bureau
# (Openbox masque/affiche les fenêtres quand on change de bureau).
animations = ({
  triggers = [ "open", "show" ];
  preset = "appear";
  scale = 0.95;
  duration = 0.18;
}, {
  triggers = [ "close", "hide" ];
  preset = "disappear";
  scale = 0.95;
  duration = 0.15;
});

# Effet verre dépoli : flou uniquement derrière les fenêtres qui le demandent
blur-background = false;
blur: { method = "dual_kawase"; strength = 6; };

rules = ({
  match = "class_g = 'Rofi'";
  blur-background = true;
  corner-radius = 18;
  shadow = true;
}, {
  match = "class_g = 'Dunst'";
  blur-background = true;
  corner-radius = 14;
  shadow = true;
});
EOF
# Alt+Tab verre dépoli (rofi + miniatures), notifications verre dépoli (dunst),
# volume via wpctl (pulsemixer était très lent), luminosité avec barre de progression
# appui simple : 10 % / 5 % sous 20 % / 1, 0,5, 0 ; touche maintenue : défilement fin et rapide
mkdir -p "$HOME/.config/dunst"
sauve "$SC/ob-alttab"
cat > "$SC/ob-alttab" <<'X1EOF'
#!/usr/bin/env bash
# ob-alttab — Alt+Tab façon Windows avec rofi (toutes les fenêtres, tous les bureaux).
#   Alt maintenu + Tab : fenêtre suivante ; + Maj : précédente ; relâcher Alt : valider.
#   Usage : ob-alttab [next|prev]
RASI="$HOME/.config/openbox/themes/default/rofi/alttab.rasi"
# Largeur d'une carte dans alttab.rasi : 150 px + bordure 2x2 px, plus 8 px d'espacement entre cartes ;
# fenêtre : marges 2x12 px + bordure 2x1 px (+ 4 px de sécurité). Trop juste, rofi fait des « pages ».
CARD=162
MAXCARDS=11   # au-delà, les cartes rétrécissent (toutes les fenêtres restent visibles)

pgrep -x rofi >/dev/null && exit 0   # déjà ouvert : rofi gère lui-même Tab

# Nombre de vraies fenêtres (rofi ignore la barre, le fond d'écran animé, etc.)
n=0
for w in $(xprop -root _NET_CLIENT_LIST 2>/dev/null | grep -o '0x[0-9a-f]*'); do
  case $(xprop -id "$w" _NET_WM_WINDOW_TYPE 2>/dev/null) in
    *DOCK*|*DESKTOP*) ;;
    *) n=$((n + 1)) ;;
  esac
done
(( n < 1 )) && n=1
shown=$n
# Au-delà de MAXCARDS fenêtres, les cartes rétrécissent pour que TOUT tienne sur une ligne
elem=150; icone=84
if (( n > MAXCARDS )); then
	elem=$(( (1860 - 22) / n - 12 )); (( elem < 70 )) && elem=70
	icone=$(( elem * 84 / 150 ))
	CARD=$(( elem + 12 ))
fi
row=1; (( n < 2 )) && row=0
[[ "${1:-next}" == prev ]] && row=$((n - 1))

rofi -show window -theme "$RASI" -selected-row "$row" -cycle \
  -theme-str "listview { lines: $shown; } window { width: $((shown * CARD - 8 + 30))px; } element { width: ${elem}px; } element-icon { size: ${icone}px; }" \
  -kb-cancel "Escape,Alt+Escape" \
  -kb-accept-entry "!Alt+Tab,!Alt+ISO_Left_Tab,Return,KP_Enter" \
  -kb-element-next "Alt+Tab,Down,Right" \
  -kb-element-prev "Alt+ISO_Left_Tab,Up,Left" \
  -kb-row-down "" -kb-row-up "" \
  -kb-mode-next "" -kb-mode-previous "" -kb-move-char-forward "" -kb-move-char-back "" &
pid=$!

# Filet de sécurité : rofi ne voit pas le relâchement d'Alt s'il a eu lieu avant
# qu'il prenne le clavier (Alt+Tab très rapide). On surveille Alt et on valide.
python3 -I - "$pid" <<'PY'
import os, subprocess, sys, time
from Xlib import display, XK
pid = int(sys.argv[1])
d = display.Display()
codes = [c for c in (d.keysym_to_keycode(XK.XK_Alt_L), d.keysym_to_keycode(XK.XK_Alt_R)) if c]
alive = lambda: os.path.exists(f"/proc/{pid}")
def alt_down():
    km = d.query_keymap()
    return any(km[c // 8] & (1 << (c % 8)) for c in codes)
def rofi_mapped():
    return subprocess.run(["xdotool", "search", "--onlyvisible", "--classname", "^rofi$"],
                          capture_output=True).returncode == 0
# attendre que rofi soit affiché (et ait donc le clavier)
for _ in range(80):
    if not alive():
        sys.exit()
    if rofi_mapped():
        break
    time.sleep(0.025)
while alive():
    if not alt_down():
        time.sleep(0.15)          # laisser rofi valider lui-même s'il a vu le relâchement
        if alive() and rofi_mapped():
            subprocess.run(["xdotool", "key", "Return"])
        break
    time.sleep(0.03)
PY
wait "$pid"
X1EOF
chmod +x "$SC/ob-alttab"
sauve "$OB/themes/default/rofi/alttab.rasi"
cat > "$OB/themes/default/rofi/alttab.rasi" <<'X1EOF'
/**
 * Alt+Tab façon verre dépoli : cartes horizontales avec miniatures des fenêtres.
 * Le flou derrière vient de picom (règle class_g = 'Rofi' dans ~/.config/picom.conf).
 */

configuration {
    show-icons:          true;
    window-thumbnail:    true;
    window-format:       "{t}";
    hover-select:        true;
    me-select-entry:     "";
    me-accept-entry:     "MousePrimary";
}

* {
    font:                "JetBrains Mono 8";
    glass:               rgba(8, 9, 12, 84%);
    glass-border:        rgba(255, 255, 255, 8%);
    card:                rgba(255, 255, 255, 3%);
    card-selected:       rgba(82, 148, 226, 22%);
    accent:              rgba(82, 148, 226, 90%);
    text:                rgba(230, 233, 240, 100%);
    text-dim:            rgba(230, 233, 240, 50%);
    background-color:    transparent;
    text-color:          @text;
}

window {
    location:            center;
    anchor:              center;
    width:               calc(92% min 1400px);
    padding:             12px;
    border:              1px solid;
    border-color:        @glass-border;
    border-radius:       14px;
    background-color:    @glass;
    children:            [ listview ];
}

listview {
    layout:              horizontal;
    lines:               6;
    columns:             1;
    fixed-height:        false;
    fixed-columns:       true;
    spacing:             8px;
    scrollbar:           false;
    cycle:               true;
    flow:                horizontal;
}

element {
    orientation:         vertical;
    width:               150px;
    padding:             8px;
    spacing:             6px;
    border:              2px solid;
    border-color:        transparent;
    border-radius:       10px;
    background-color:    @card;
    cursor:              pointer;
}

element normal.urgent, element alternate.urgent {
    border-color:        rgba(235, 100, 100, 80%);
}

element selected.normal, element selected.urgent, element selected.active {
    background-color:    @card-selected;
    border-color:        @accent;
}

element-icon {
    size:                84px;
    horizontal-align:    0.5;
    cursor:              inherit;
}

element-text {
    horizontal-align:    0.5;
    vertical-align:      0.5;
    text-color:          @text-dim;
    cursor:              inherit;
}

element selected element-text, element-text selected {
    text-color:          @text;
}
X1EOF
sauve "$SC/ob-volume"
cat > "$SC/ob-volume" <<'X1EOF'
#!/usr/bin/env bash
## Volume (PipeWire via wpctl : ~10x plus rapide que pulsemixer) + notification avec barre.
## Usage : ob-volume [--get|--inc|--dec|--toggle|--toggle-mic]
ICONS='/usr/share/icons/Papirus-Dark/48x48/status'
SINK='@DEFAULT_AUDIO_SINK@'
SRC='@DEFAULT_AUDIO_SOURCE@'
notify() { dunstify -u low -h string:x-dunst-stack-tag:obvolume "$@"; }

# lit "Volume: 0.25 [MUTED]" -> VOL=25 MUTED=0/1
read_vol() {
	local out; out=$(wpctl get-volume "$1")
	VOL=$(awk '{printf "%d", $2*100 + 0.5}' <<<"$out")
	[[ $out == *MUTED* ]] && MUTED=1 || MUTED=0
}

show() {
	read_vol "$SINK"
	local icon
	if (( MUTED || VOL == 0 )); then icon=notification-audio-volume-muted
	elif (( VOL <= 30 )); then icon=notification-audio-volume-low
	elif (( VOL <= 60 )); then icon=notification-audio-volume-medium
	else icon=notification-audio-volume-high; fi
	if (( MUTED )); then
		notify -i "$ICONS/$icon.svg" -h int:value:0 "Volume" "Coupé"
	else
		notify -i "$ICONS/$icon.svg" -h int:value:"$VOL" "Volume" "$VOL %"
	fi
}

case "$1" in
	--get)        read_vol "$SINK"; echo "$VOL" ;;
	--inc)        wpctl set-mute "$SINK" 0; wpctl set-volume -l 1.0 "$SINK" 5%+; show ;;
	--dec)        wpctl set-mute "$SINK" 0; wpctl set-volume "$SINK" 5%-; show ;;
	--toggle)     wpctl set-mute "$SINK" toggle; show ;;
	--toggle-mic)
		wpctl set-mute "$SRC" toggle; read_vol "$SRC"
		if (( MUTED )); then notify -i "$ICONS/microphone-sensitivity-muted.svg" "Micro" "Coupé"
		else notify -i "$ICONS/microphone-sensitivity-high.svg" "Micro" "Activé"; fi ;;
	*)            read_vol "$SINK"; echo "$VOL%" ;;
esac
X1EOF
chmod +x "$SC/ob-volume"
sauve "$SC/ob-brightness"
cat > "$SC/ob-brightness" <<'X1EOF'
#!/usr/bin/env bash
## Luminosité de l'écran (brightnessctl) + notification avec barre.
## Appui simple : 100, 90 … 30, 20 (crans de 10 %), puis 15, 10, 5, puis 1, 0,5 et 0.
## Touche maintenue : défilement fin (5 % / 1 % sous 20 % / 0,2 % sous 5 %), rapide.
##
## Touche maintenue : le firmware du ThinkPad ne répète l'appui que toutes les ~260 ms.
## Après 2 répétitions régulières, un « glisseur » en arrière-plan fait défiler lui-même la
## luminosité (~30 crans/s, en accélérant) tant que les répétitions continuent, et
## s'arrête dès qu'elles cessent (touche relâchée).
## Usage : ob-brightness [--get|--inc|--dec]

ICONS='/usr/share/icons/Papirus-Dark/48x48/status'
RUN="${XDG_RUNTIME_DIR:-/tmp}"
STAMP="$RUN/ob-brightness.streak"   # « horodatage_ms nb_répétitions »
REP_MIN=235         # ms : fenêtre de la répétition matérielle du ThinkPad (~260 ms)
REP_MAX=290
RELEASE_GAP=330     # ms sans appui -> touche relâchée, le glisseur s'arrête
TICK=0.033          # s entre deux crans du glisseur

now_ms() { date +%s%3N; }

read_cur() {
	IFS=, read -r _ _ CUR _ MAX < <(brightnessctl -m)
	# Calculs en millièmes de pourcent sur une grille exacte (0,2 / 1 / 5 %)
	CURM=$(( (CUR * 100000 + MAX / 2) / MAX ))
}
TOL=5   # l'écran a une résolution d'environ 0,004 % : tolérance avec la grille

# millièmes de pourcent -> texte : « 3,4 » sous 5 %, entier au-dessus
fmt() {
	local m=$1
	if (( m < 5000 )); then
		local d=$(( (m + 50) / 100 ))
		echo "$(( d / 10 )),$(( d % 10 ))"
	else
		echo "$(( (m + 500) / 1000 ))"
	fi
}

notify_bl() {
	local m=$1 ip=$(( ($1 + 500) / 1000 )) icon txt
	if   (( ip < 20 )); then icon=off
	elif (( ip < 40 )); then icon=low
	elif (( ip < 60 )); then icon=medium
	elif (( ip < 80 )); then icon=high
	else icon=full; fi
	txt="$(fmt "$m") %"
	(( m == 0 )) && txt="0 % (minimum)"
	dunstify -u low -h string:x-dunst-stack-tag:obbacklight -h int:value:"$ip" \
		-i "$ICONS/notification-display-brightness-$icon.svg" "Luminosité" "$txt" &
}

# Calcule le cran suivant : next_level <inc|dec> <multiplicateur>  -> NEW
next_level() {
	local dir=$1 k=$2 step g lim
	if [[ $dir == inc ]]; then
		if   (( CURM + TOL < 5000 ));  then step=200;  lim=5000
		elif (( CURM + TOL < 20000 )); then step=1000; lim=20000
		else                                step=5000; lim=100000; fi
		g=$(( (CURM + TOL) / step * step ))
		NEW=$(( g + step * k )); (( NEW > lim )) && NEW=$lim
	else
		if   (( CURM - TOL <= 5000 ));  then step=200;  lim=0
		elif (( CURM - TOL <= 20000 )); then step=1000; lim=5000
		else                                 step=5000; lim=20000; fi
		g=$(( (CURM + TOL) / step * step ))
		if (( CURM - g <= TOL )); then NEW=$(( g - step * k )); else NEW=$(( g - step * (k - 1) )); fi
		(( NEW < lim )) && NEW=$lim   # 0 = dernier cran (rétroéclairage au minimum matériel)
	fi
}

set_level() {   # set_level <millièmes> : applique sans relire
	brightnessctl -q set "$(( ($1 * MAX + 50000) / 100000 ))"
	CURM=$1
}

# Glisseur : défile tant que la touche est maintenue
glide() {
	local dir=$1 i=0 k last n t
	exec 8>"$RUN/ob-brightness.glide"
	flock -n 8 || return 0          # un seul glisseur à la fois
	read_cur
	while :; do
		read -r last n _ < "$STAMP" 2>/dev/null
		t=$(now_ms)
		(( t - ${last:-0} > RELEASE_GAP )) && break
		# accélération : 1 cran, puis 2, puis 4 par tick
		if   (( i >= 30 )); then k=4
		elif (( i >= 12 )); then k=2
		else                     k=1; fi
		next_level "$dir" "$k"
		(( NEW == CURM )) && break       # butée (0 ou 100 %)
		set_level "$NEW"
		(( i % 3 == 0 )) && notify_bl "$CURM"
		i=$(( i + 1 ))
		sleep "$TICK"
	done
	notify_bl "$CURM"
}

press() {
	local dir=$1 t last n=0
	exec 9>"$RUN/ob-brightness.lock"
	LC_ALL=C flock -w 0.3 9 || exit 0
	local gap prevgap=0
	t=$(now_ms)
	[[ -r $STAMP ]] && read -r last n prevgap < "$STAMP"
	gap=$(( t - ${last:-0} ))
	# Touche maintenue = répétition du firmware : intervalles réguliers de ~260 ms.
	# Des appuis manuels rapides sont irréguliers : ils restent des crans simples.
	if [[ $last =~ ^[0-9]+$ ]] && (( gap >= REP_MIN && gap <= REP_MAX )); then
		n=$(( n + 1 ))
	else
		n=0
	fi
	echo "$t $n $gap" > "$STAMP"

	if (( n >= 2 )) && (( prevgap >= REP_MIN && prevgap <= REP_MAX )); then
		# touche maintenue : on lance (ou on nourrit) le glisseur
		( exec 9>&-; glide "$dir" ) </dev/null >/dev/null 2>&1 &
		disown
		exit 0
	fi
	read_cur
	tap_level "$dir"
	set_level "$NEW"
	notify_bl "$CURM"
}

# Appui simple : crans fixes (millièmes de %) — 10 % au-dessus de 20 %, 5 % en dessous,
# puis 1 %, 0,5 % et 0 pour le très sombre
TAPS=(0 500 1000 5000 10000 15000 20000 30000 40000 50000 60000 70000 80000 90000 100000)
tap_level() {
	local v
	NEW=$CURM
	if [[ $1 == inc ]]; then
		for v in "${TAPS[@]}"; do (( v > CURM + TOL )) && { NEW=$v; return; }; done
	else
		for (( i=${#TAPS[@]}-1; i>=0; i-- )); do v=${TAPS[i]}; (( v < CURM - TOL )) && { NEW=$v; return; }; done
	fi
}

case "$1" in
	--inc) press inc ;;
	--dec) press dec ;;
	*)     read_cur; echo "$(fmt "$CURM")%" ;;
esac
X1EOF
chmod +x "$SC/ob-brightness"
sauve "$HOME/.config/dunst/dunstrc"
cat > "$HOME/.config/dunst/dunstrc" <<'X1EOF'
# dunstrc — notifications façon verre dépoli (flou fourni par picom, règle class_g = 'Dunst')
# Les valeurs non définies ici reprennent celles par défaut de dunst.
[global]
    monitor = 0
    follow = mouse
    width = (280, 360)
    height = (0, 300)
    origin = top-right
    offset = (14, 56)
    notification_limit = 6
    progress_bar = true
    progress_bar_height = 6
    progress_bar_frame_width = 0
    progress_bar_min_width = 150
    progress_bar_max_width = 340
    progress_bar_corner_radius = 3
    icon_corner_radius = 6
    indicate_hidden = yes
    separator_height = 0
    padding = 12
    horizontal_padding = 14
    text_icon_padding = 14
    frame_width = 1
    frame_color = "#FFFFFF26"
    gap_size = 8
    separator_color = frame
    sort = yes
    font = JetBrains Mono 10
    markup = full
    format = "<b>%s</b>\n%b"
    alignment = left
    vertical_alignment = center
    show_age_threshold = 60
    ellipsize = middle
    stack_duplicates = true
    hide_duplicate_count = true
    show_indicators = no
    enable_recursive_icon_lookup = true
    icon_theme = Papirus-Dark, Papirus, Adwaita
    icon_position = left
    min_icon_size = 32
    max_icon_size = 48
    history_length = 20
    browser = /usr/bin/xdg-open
    title = Dunst
    class = Dunst
    corner_radius = 14
    mouse_left_click = close_current
    mouse_middle_click = do_action, close_current
    mouse_right_click = close_all

[urgency_low]
    background = "#161820A6"
    foreground = "#E6E9F0"
    highlight = "#5294E2"
    timeout = 5

[urgency_normal]
    background = "#161820B3"
    foreground = "#E6E9F0"
    highlight = "#5294E2"
    timeout = 8

[urgency_critical]
    background = "#3A1218C0"
    foreground = "#FFFFFF"
    frame_color = "#E0606080"
    highlight = "#E06060"
    timeout = 0

# Volume / luminosité : OSD court, une seule bulle remplacée à chaque appui
[osd_volume]
    stack_tag = obvolume
    timeout = 1.5
    history_ignore = yes
[osd_backlight]
    stack_tag = obbacklight
    timeout = 1.5
    history_ignore = yes
X1EOF
pkill -x dunst 2>/dev/null || true; setsid -f dunst >/dev/null 2>&1
# Menu Bluetooth de polybar : la recherche s'arrêtait aussitôt (bluetoothctl sans
# terminal), et appairage + confiance + connexion en un clic
sauve "$SC/rofi-bluetooth"
cat > "$SC/rofi-bluetooth" <<'X1EOF'
#!/usr/bin/env bash
#             __ _       _     _            _              _   _
#  _ __ ___  / _(_)     | |__ | |_   _  ___| |_ ___   ___ | |_| |__
# | '__/ _ \| |_| |_____| '_ \| | | | |/ _ \ __/ _ \ / _ \| __| '_ \
# | | | (_) |  _| |_____| |_) | | |_| |  __/ || (_) | (_) | |_| | | |
# |_|  \___/|_| |_|     |_.__/|_|\__,_|\___|\__\___/ \___/ \__|_| |_|
#
# Author: Nick Clyde (clydedroid)
#
# A script that generates a rofi menu that uses bluetoothctl to
# connect to bluetooth devices and display status info.
#
# Inspired by networkmanager-dmenu (https://github.com/firecat53/networkmanager-dmenu)
# Thanks to x70b1 (https://github.com/polybar/polybar-scripts/tree/master/polybar-scripts/system-bluetooth-bluetoothctl)
#
# Depends on:
#   Arch repositories: rofi, bluez-utils (contains bluetoothctl)

# Import Current Theme
DIR="$HOME/.config/openbox"
STYLE="default"
RASI="$DIR/themes/$STYLE/rofi/bluetooth.rasi"

# Constants
divider="---------"
goback="Back"

# Checks if bluetooth controller is powered on
power_on() {
    if bluetoothctl show | grep -q "Powered: yes"; then
        return 0
    else
        return 1
    fi
}

# Toggles power state
toggle_power() {
    if power_on; then
        bluetoothctl power off
        show_menu
    else
        if rfkill list bluetooth | grep -q 'blocked: yes'; then
            rfkill unblock bluetooth && sleep 3
        fi
        bluetoothctl power on
        show_menu
    fi
}

# Checks if controller is scanning for new devices
scan_on() {
    if bluetoothctl show | grep -q "Discovering: yes"; then
        echo "Scan: on"
        return 0
    else
        echo "Scan: off"
        return 1
    fi
}

# Toggles scanning state
toggle_scan() {
    if scan_on; then
        pkill -f "bluetoothctl --timeout [0-9]* scan on"
        bluetoothctl scan off
        show_menu
    else
        # Sans terminal, « bluetoothctl scan on » s'arrête aussitôt (et la recherche
        # avec lui) : on lui donne une durée de vie explicite.
        setsid -f bluetoothctl --timeout 30 scan on >/dev/null 2>&1
        dunstify -u low -t 6000 -h string:x-dunst-stack-tag:obbluetooth \
            -i /usr/share/icons/Papirus-Dark/48x48/status/bluetooth-active.svg \
            "Bluetooth" "Recherche des appareils… (30 s)\nMets ton appareil en mode appairage."
        sleep 6
        show_menu
    fi
}

# Checks if controller is able to pair to devices
pairable_on() {
    if bluetoothctl show | grep -q "Pairable: yes"; then
        echo "Pairable: on"
        return 0
    else
        echo "Pairable: off"
        return 1
    fi
}

# Toggles pairable state
toggle_pairable() {
    if pairable_on; then
        bluetoothctl pairable off
        show_menu
    else
        bluetoothctl pairable on
        show_menu
    fi
}

# Checks if controller is discoverable by other devices
discoverable_on() {
    if bluetoothctl show | grep -q "Discoverable: yes"; then
        echo "Discoverable: on"
        return 0
    else
        echo "Discoverable: off"
        return 1
    fi
}

# Toggles discoverable state
toggle_discoverable() {
    if discoverable_on; then
        bluetoothctl discoverable off
        show_menu
    else
        bluetoothctl discoverable on
        show_menu
    fi
}

# Checks if a device is connected
device_connected() {
    device_info=$(bluetoothctl info "$1")
    if echo "$device_info" | grep -q "Connected: yes"; then
        return 0
    else
        return 1
    fi
}

# Toggles device connection
toggle_connection() {
    if device_connected "$1"; then
        bluetoothctl disconnect "$1"
        device_menu "$device"
    else
        bluetoothctl connect "$1"
        device_menu "$device"
    fi
}

# Checks if a device is paired
device_paired() {
    device_info=$(bluetoothctl info "$1")
    if echo "$device_info" | grep -q "Paired: yes"; then
        echo "Paired: yes"
        return 0
    else
        echo "Paired: no"
        return 1
    fi
}

# Toggles device paired state
toggle_paired() {
    if device_paired "$1"; then
        bluetoothctl remove "$1"
        device_menu "$device"
    else
        # Appairage + confiance + connexion en une fois (agent sans saisie : « just works »)
        if bluetoothctl --timeout 25 --agent NoInputNoOutput pair "$1" | grep -q -i -E "Pairing successful|AlreadyExists"; then
            bluetoothctl trust "$1" >/dev/null
            bluetoothctl --timeout 15 connect "$1" >/dev/null
            dunstify -u low -h string:x-dunst-stack-tag:obbluetooth "Bluetooth" "Appairé : $(bluetoothctl info "$1" | sed -n 's/^\s*Name: //p')"
        else
            dunstify -u normal -h string:x-dunst-stack-tag:obbluetooth "Bluetooth" "Échec de l'appairage — l'appareil est-il en mode appairage ?"
        fi
        device_menu "$device"
    fi
}

# Checks if a device is trusted
device_trusted() {
    device_info=$(bluetoothctl info "$1")
    if echo "$device_info" | grep -q "Trusted: yes"; then
        echo "Trusted: yes"
        return 0
    else
        echo "Trusted: no"
        return 1
    fi
}

# Toggles device connection
toggle_trust() {
    if device_trusted "$1"; then
        bluetoothctl untrust "$1"
        device_menu "$device"
    else
        bluetoothctl trust "$1"
        device_menu "$device"
    fi
}

# Prints a short string with the current bluetooth status
# Useful for status bars like polybar, etc.
print_status() {
    if power_on; then
        printf '󰂯'

        paired_devices_cmd="devices Paired"
        # Check if an outdated version of bluetoothctl is used to preserve backwards compatibility
        if (( $(echo "$(bluetoothctl version | cut -d ' ' -f 2) < 5.65" | bc -l) )); then
            paired_devices_cmd="paired-devices"
        fi

        mapfile -t paired_devices < <(bluetoothctl $paired_devices_cmd | grep Device | cut -d ' ' -f 2)
        counter=0

        for device in "${paired_devices[@]}"; do
            if device_connected "$device"; then
                device_alias=$(bluetoothctl info "$device" | grep "Alias" | cut -d ' ' -f 2-)

                if [ $counter -gt 0 ]; then
                    printf ", %s" "$device_alias"
                else
                    printf " %s" "$device_alias"
                fi

                ((counter++))
            fi
        done
        printf "\n"
    else
        echo "󰂲"
    fi
}

# A submenu for a specific device that allows connecting, pairing, and trusting
device_menu() {
    device=$1

    # Get device name and mac address
    device_name=$(echo "$device" | cut -d ' ' -f 3-)
    mac=$(echo "$device" | cut -d ' ' -f 2)

    # Build options
    if device_connected "$mac"; then
        connected="Connected: yes"
    else
        connected="Connected: no"
    fi
    paired=$(device_paired "$mac")
    trusted=$(device_trusted "$mac")
    options="$connected\n$paired\n$trusted\n$divider\n$goback\nExit"

    # Open rofi menu, read chosen option
    chosen="$(echo -e "$options" | "${rofi_command[@]}" "$device_name")"

    # Match chosen option to command
    case "$chosen" in
        "" | "$divider")
            echo "No option chosen."
            ;;
        "$connected")
            toggle_connection "$mac"
            ;;
        "$paired")
            toggle_paired "$mac"
            ;;
        "$trusted")
            toggle_trust "$mac"
            ;;
        "$goback")
            show_menu
            ;;
    esac
}

# Opens a rofi menu with current bluetooth status and options to connect
show_menu() {
    # Get menu options
    if power_on; then
        power="Power: on"

        # Human-readable names of devices, one per line
        # If scan is off, will only list paired devices
        devices=$(bluetoothctl devices | grep Device | cut -d ' ' -f 3-)

        # Get controller flags
        scan=$(scan_on)
        pairable=$(pairable_on)
        discoverable=$(discoverable_on)

        # Options passed to rofi
        options="$devices\n$divider\n$power\n$scan\n$pairable\n$discoverable\nExit"
    else
        power="Power: off"
        options="$power\nExit"
    fi

    # Open rofi menu, read chosen option
    chosen="$(echo -e "$options" | "${rofi_command[@]}" "Bluetooth")"

    # Match chosen option to command
    case "$chosen" in
        "" | "$divider")
            echo "No option chosen."
            ;;
        "$power")
            toggle_power
            ;;
        "$scan")
            toggle_scan
            ;;
        "$discoverable")
            toggle_discoverable
            ;;
        "$pairable")
            toggle_pairable
            ;;
        *)
            device=$(bluetoothctl devices | grep "$chosen")
            # Open a submenu if a device is selected
            if [[ $device ]]; then device_menu "$device"; fi
            ;;
    esac
}

# Rofi command to pipe into, can add any options here
rofi_command=(rofi -theme "${RASI}" -dmenu -hover-select -me-select-entry '' -me-accept-entry MousePrimary "$@" -p)

case "$1" in
    --status)
        print_status
        ;;
    *)
        show_menu
        ;;
esac
X1EOF
chmod +x "$SC/rofi-bluetooth"
# Module Bluetooth de polybar : batterie de l'appareil connecté en trait fin sous son nom
sauve "$PB/scripts/bluetooth.sh"
cat > "$PB/scripts/bluetooth.sh" <<'X1EOF'
#!/usr/bin/env bash

## Copyright (C) 2020-2026 Aditya Shakya <adi1090x@gmail.com>

# Colors
DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
CDIR=$(cd "$DIR" && cd .. && pwd)
POWER_ON=$(grep 'GREEN' < "$CDIR"/colors.ini | head -n1 | cut -d '=' -f2 | tr -d ' ')
POWER_OFF=$(grep 'ALTFOREGROUND' < "$CDIR"/colors.ini | head -n1 | cut -d '=' -f2 | tr -d ' ')

# Checks if bluetooth controller is powered on
power_on() {
    if bluetoothctl show | grep -q "Powered: yes"; then
        return 0
    else
        return 1
    fi
}

# Checks if a device is connected
device_connected() {
    device_info=$(bluetoothctl info "$1")
    if echo "$device_info" | grep -q "Connected: yes"; then
        return 0
    else
        return 1
    fi
}

# Prints a short string with the current bluetooth status
# Useful for status bars like polybar, etc.
print_status() {
    if power_on; then
		if [[ -z $(bluetoothctl info "$device" | grep "Alias" | cut -d ' ' -f 2-) ]]; then
			echo "%{F$POWER_ON}󰂯 %{F-}On"
		fi
		
        paired_devices_cmd="devices Paired"
        # Check if an outdated version of bluetoothctl is used to preserve backwards compatibility
        bt_version=$(bluetoothctl version 2>/dev/null | awk '{print $2}' | head -n1)
        if [ -n "$bt_version" ] && echo "$bt_version < 5.65" | bc -l 2>/dev/null | grep -q 1; then
            paired_devices_cmd="paired-devices"
        else
            paired_devices_cmd="devices Paired"
        fi

        mapfile -t paired_devices < <(bluetoothctl $paired_devices_cmd | grep Device | cut -d ' ' -f 2)
        counter=0
        icons=""

        for device in "${paired_devices[@]}"; do
            if device_connected "$device"; then
                device_alias=$(bluetoothctl info "$device" | grep "Alias" | cut -d ' ' -f 2-)
                connected_device=$device
                device_type=$(bluetoothctl info "$device" | grep "Icon" | cut -d ' ' -f 2-)

                case $device_type in
                    "input-mouse")
                        icons="$icons | 󰍽"
                        ;;
                    "audio-headset")
                        icons="$icons | 󰋎"
                        ;;
                    "audio-headphones")
                        icons="$icons | "
                        ;;
                    "audio-card" | "audio-speaker")
                        icons="$icons | 󰓃"
                        ;;
                    "input-keyboard")
                        icons="$icons | 󰌌"
                        ;;
                    "input-gaming")
                        icons="$icons | 󰖺"
                        ;;
                    "phone")
                        icons="$icons | "
                        ;;
                    *)
                        icons="$icons | $device_type"
                esac
                ((counter++))
            fi
        done
        icons=$(echo "$icons" | cut -c3-)

        if [[ $counter -gt 1 ]]; then
            echo "%{F$POWER_ON} %{F-}$icons"
        elif [[ $counter -gt 0 ]]; then
            # Batterie de l'appareil : trait fin sous son nom (comme l'avancement Spotify)
            batt=$(bluetoothctl info "$connected_device" | sed -n 's/.*Battery Percentage:.*(\([0-9]*\)).*/\1/p')
            if [[ $batt =~ ^[0-9]+$ ]]; then
                if   (( batt <= 15 )); then bcol="#E06C75"
                elif (( batt <= 30 )); then bcol="#E5C07B"
                else                        bcol="$POWER_ON"; fi
                n=${#device_alias}; fait=$(( batt * n / 100 ))
                (( batt > 0 && fait == 0 )) && fait=1
                echo "%{F$POWER_ON} %{F-}$icons | %{u$bcol}%{+u}${device_alias:0:fait}%{-u}${device_alias:fait}"
            else
                echo "%{F$POWER_ON} %{F-}$icons | $device_alias"
            fi
        fi
    else
        echo "%{F$POWER_OFF}󰂲 Off%{F-}"
    fi
}

# Print Status
print_status
X1EOF
chmod +x "$PB/scripts/bluetooth.sh"
# Fond d'écran animé pixel art lo-fi (bureau de hacker la nuit), lancé au démarrage
cat > "$SC/ob-fond-anime" <<'X1EOF'
#!/usr/bin/env python3
"""ob-fond-anime — fond d'écran : photo de la chambre de Neo (plein écran) avec
quelques animations très discrètes, en lueurs douces :
  - écran du CRT : terminal noir, « Wake up, Neo... » en vert fluo (tapé puis effacé),
  - lampe au-dessus de l'écran : lumière jaune et sombre qui vacille,
  - petit écran du moniteur du haut : respiration lente,
  - deux lumières orange au fond : vacillement de bougie,
  - voyants rouges à gauche : clignotements lents, décalés,
  - mug : un filet de vapeur.
Seules ces petites zones sont redessinées : 4 images/s sur secteur, 2 sur batterie,
et rien du tout quand une fenêtre agrandie ou plein écran cache le bureau.
La fenêtre est de type « bureau » et laisse passer les clics (menu d'Openbox).
Image : ~/.local/share/fonds/neo-room-full.png (1920x1080).
Anciennes versions : ob-fond-anime.scene-dessinee (scène pixel art dessinée).
"""
import glob
import math
import os
import random

import cairo
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
from gi.repository import Gdk, GLib, Gtk  # noqa: E402

BASE = os.path.expanduser("~/.local/share/fonds/neo-room-full.png")
FPS_AC, FPS_BAT = 4, 2
rnd = random.Random()


def on_ac():
    for f in glob.glob("/sys/class/power_supply/A*/online"):
        try:
            return open(f).read().strip() == "1"
        except OSError:
            pass
    return True


class Lueur:
    """Halo doux additif, centré en (x, y), rayon r, intensité intens(t) (0..1)."""

    def __init__(self, x, y, r, rgb, intens, sx=1.0, sy=1.0):
        self.x, self.y, self.r, self.rgb, self.intens = x, y, r, rgb, intens
        self.sx, self.sy = sx, sy            # étirement (écrans vus de biais)
        w, h = r * sx, r * sy
        self.box = (int(x - w) - 1, int(y - h) - 1, int(2 * w) + 3, int(2 * h) + 3)

    def draw(self, cr, base, t):
        x, y, w, h = self.box
        cr.save()
        cr.rectangle(x, y, w, h)
        cr.clip()
        a = max(0.0, min(1.0, self.intens(t)))
        if a > 0.002:
            cr.translate(self.x, self.y)
            cr.scale(self.sx, self.sy)
            g = cairo.RadialGradient(0, 0, 0, 0, 0, self.r)
            g.add_color_stop_rgba(0, *self.rgb, a)
            g.add_color_stop_rgba(0.45, *self.rgb, a * 0.45)
            g.add_color_stop_rgba(1, *self.rgb, 0)
            cr.set_operator(cairo.OPERATOR_ADD)
            cr.set_source(g)
            cr.arc(0, 0, self.r, 0, 2 * math.pi)
            cr.fill()
        cr.restore()


class Vapeur:
    """Quelques volutes très pâles qui montent au-dessus du mug."""

    def __init__(self, x, y):
        self.x, self.y = x, y
        self.box = (x - 30, y - 90, 60, 95)
        self.wisps = []

    def draw(self, cr, base, t):
        x, y, w, h = self.box
        cr.save()
        cr.rectangle(x, y, w, h)
        cr.clip()
        if rnd.random() < 0.25 and len(self.wisps) < 7:
            self.wisps.append([self.x + rnd.uniform(-6, 6), self.y, 0.0, rnd.uniform(0, 6.28)])
        keep = []
        cr.set_operator(cairo.OPERATOR_ADD)
        for s in self.wisps:
            s[2] += 1
            s[1] -= 1.6
            px = s[0] + 7 * math.sin(s[2] / 7 + s[3])
            life = s[2] / 50
            if life < 1:
                a = 0.10 * math.sin(math.pi * life)
                rad = 6 + 10 * life
                g = cairo.RadialGradient(px, s[1], 0, px, s[1], rad)
                g.add_color_stop_rgba(0, 0.75, 0.8, 0.75, a)
                g.add_color_stop_rgba(1, 0.75, 0.8, 0.75, 0)
                cr.set_source(g)
                cr.arc(px, s[1], rad, 0, 2 * math.pi)
                cr.fill()
                keep.append(s)
        self.wisps = keep
        cr.restore()


class Terminal:
    """Écran du CRT (vu de biais) : terminal noir, « Wake up, Neo... » en vert fluo
    tapé lettre à lettre, curseur clignotant, puis effacé — en boucle."""

    TEXTE = "Wake up, Neo..."
    # repère de l'écran : origine (coin haut-gauche du texte), axe x le long de
    # l'écran (du bas-gauche vers le haut-droite), axe y vers le bas de l'écran
    M = cairo.Matrix(0.663, -0.748, 0.727, 0.687, 557, 457)
    LONG, LARGE = 168, 40

    def __init__(self):
        self.box = (548, 320, 160, 165)

    def _texte(self, t):
        cycle = 9.0
        u = t % cycle
        n = len(self.TEXTE)
        if u < 0.8:                   # écran vide, curseur seul
            return "", True
        if u < 0.8 + n * 0.12:        # frappe
            return self.TEXTE[:int((u - 0.8) / 0.12) + 1], False
        if u < 7.2:                   # message affiché, curseur clignotant
            return self.TEXTE, True
        return "", False              # effacé

    def draw(self, cr, base, t):
        x, y, w, h = self.box
        cr.save()
        cr.rectangle(x, y, w, h)
        cr.clip()
        cr.transform(self.M)
        # dalle noire légèrement verte, bords adoucis
        cr.rectangle(-1, -1, self.LONG + 2, self.LARGE + 2)
        cr.set_source_rgba(0.0, 0.04, 0.015, 0.93)
        cr.fill()
        # lueur de fond qui respire
        cr.rectangle(0, 0, self.LONG, self.LARGE)
        cr.set_source_rgba(0.1, 0.9, 0.35, 0.035 + 0.02 * math.sin(t * 2.1))
        cr.fill()
        txt, curseur = self._texte(t)
        cr.select_font_face("JetBrains Mono", cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_BOLD)
        cr.set_font_size(13)
        x_txt, base_y = 10, 22
        if txt:
            # halo vert puis texte net
            cr.set_source_rgba(0.2, 1.0, 0.45, 0.35)
            for dx, dy in ((-0.6, 0), (0.6, 0), (0, -0.6), (0, 0.6)):
                cr.move_to(x_txt + dx, base_y + dy)
                cr.show_text(txt)
            cr.set_source_rgb(0.55, 1.0, 0.6)
            cr.move_to(x_txt, base_y)
            cr.show_text(txt)
        if curseur and int(t * 2.2) % 2 == 0 or (not curseur and txt and txt != self.TEXTE):
            adv = cr.text_extents(txt).x_advance if txt else 0
            cr.rectangle(x_txt + adv + 1, base_y - 10, 7, 13)
            cr.set_source_rgba(0.55, 1.0, 0.6, 0.9)
            cr.fill()
        # lignes de balayage
        cr.set_source_rgba(0, 0, 0, 0.25)
        for yy in range(0, self.LARGE, 2):
            cr.rectangle(0, yy, self.LONG, 0.8)
        cr.fill()
        cr.restore()


class Lampe:
    """Lampe au-dessus de l'écran : lumière plus jaune et plus sombre, qui vacille.
    Les niveaux d'éclairage sont pré-calculés au démarrage (rendu coûteux) :
    chaque image ne fait que recopier le niveau voulu."""

    NIVEAUX = 12

    def __init__(self, x, y, r, base):
        self.x, self.y, self.r = x, y, r
        self.box = (int(x - r), int(y - r), int(2 * r), int(2 * r))
        self.niv, self.creux = 0.0, 0
        self.sombre_min, self.sombre_max = 0.30, 0.66
        self.variantes = [self._rendu(base, self.sombre_min + (self.sombre_max - self.sombre_min) * k / (self.NIVEAUX - 1))
                          for k in range(self.NIVEAUX)]

    def _rendu(self, base, sombre):
        bx, by, bw, bh = self.box
        surf = cairo.ImageSurface(cairo.FORMAT_RGB24, bw, bh)
        cr = cairo.Context(surf)
        cr.set_source_surface(base, -bx, -by)
        cr.paint()
        cx, cy = self.x - bx, self.y - by
        g = cairo.RadialGradient(cx, cy, 0, cx, cy, self.r)
        g.add_color_stop_rgba(0, 0.95, 0.88, 0.40, sombre)
        g.add_color_stop_rgba(0.7, 0.95, 0.88, 0.40, sombre * 0.7)
        g.add_color_stop_rgba(1, 0.95, 0.88, 0.40, 0)
        cr.set_operator(cairo.OPERATOR_MULTIPLY)   # jaunit et assombrit
        cr.set_source(g)
        cr.paint()
        a = max(0.0, 0.09 - (sombre - self.sombre_min) * 0.25)   # halo chaud quand plus clair
        g2 = cairo.RadialGradient(cx, cy, 0, cx, cy, self.r * 0.8)
        g2.add_color_stop_rgba(0, 1.0, 0.85, 0.3, a)
        g2.add_color_stop_rgba(1, 1.0, 0.85, 0.3, 0)
        cr.set_operator(cairo.OPERATOR_ADD)
        cr.set_source(g2)
        cr.paint()
        return surf

    k = 0
    _tour = 0

    def update(self):
        """Fait évoluer le vacillement (une image sur deux) ; vrai si le niveau change."""
        self._tour += 1
        if self._tour % 2:
            return False
        self.niv = 0.7 * self.niv + 0.3 * rnd.uniform(-1, 1)
        if self.creux > 0:
            self.creux -= 1
        elif rnd.random() < 0.05:
            self.creux = rnd.randint(1, 2)
        sombre = 0.42 + 0.07 * self.niv + (0.18 if self.creux else 0.0)
        k = round((sombre - self.sombre_min) / (self.sombre_max - self.sombre_min) * (self.NIVEAUX - 1))
        k = max(0, min(self.NIVEAUX - 1, k))
        changed, self.k = k != self.k, k
        return changed

    def draw(self, cr, base, t):
        x, y, w, h = self.box
        cr.set_source_surface(self.variantes[self.k], x, y)
        cr.paint()          # limité par le clip posé par la scène


class Scene:
    def __init__(self):
        self.base = cairo.ImageSurface.create_from_png(BASE)
        self.W, self.H = self.base.get_width(), self.base.get_height()
        self.frame = cairo.ImageSurface(cairo.FORMAT_RGB24, self.W, self.H)
        cr = cairo.Context(self.frame)
        cr.set_source_surface(self.base)
        cr.paint()
        self.crt_flick = 0
        self.candle = [0.0, 0.0]
        self.effets = [
            # lampe au-dessus de l'écran (jaune, sombre, vacillante) — en premier, sous le reste
            Lampe(520, 300, 240, self.base),
            # lueur autour de l'écran du CRT
            Lueur(622, 405, 95, (0.2, 0.9, 0.45), self._crt, sx=1.0, sy=0.8),
            # écran du CRT : terminal « Wake up, Neo... »
            Terminal(),
            # petit écran du moniteur du haut
            Lueur(820, 168, 60, (0.55, 0.85, 0.95), lambda t: 0.08 + 0.06 * math.sin(t / 2.3), sy=0.6),
            # lumières orange au fond
            Lueur(1065, 213, 36, (1.0, 0.55, 0.15), self._bougie(0)),
            Lueur(1166, 285, 30, (1.0, 0.5, 0.15), self._bougie(1)),
            # voyants rouges (gauche)
            Lueur(218, 729, 16, (1.0, 0.1, 0.08), lambda t: 0.9 if (t % 2.6) < 1.3 else 0.08),
            Lueur(220, 768, 14, (1.0, 0.1, 0.08), lambda t: 0.8 if (t % 4.1) < 0.3 else 0.05),
            Lueur(337, 872, 20, (1.0, 0.12, 0.08), lambda t: 0.4 + 0.3 * math.sin(t * 1.1)),
            # vapeur du mug
            Vapeur(533, 917),
        ]

    def _crt(self, t):
        if self.crt_flick > 0:
            self.crt_flick -= 1
            return 0.3
        if rnd.random() < 0.008:
            self.crt_flick = 2
        return 0.12 + 0.06 * math.sin(t * 1.4) + rnd.uniform(0, 0.03)

    def _bougie(self, k):
        def f(t):
            self.candle[k] = 0.75 * self.candle[k] + 0.25 * rnd.uniform(0.15, 0.7)
            return self.candle[k]
        return f

    def step(self, t):
        cr = cairo.Context(self.frame)
        lampe, autres = self.effets[0], self.effets[1:]
        sales = [e.box for e in autres]
        if lampe.update():                 # la lampe n'est redessinée que si elle change
            sales.insert(0, lampe.box)
        # 1) remettre l'image d'origine dans les zones à redessiner
        for b in sales:
            cr.rectangle(*b)
        cr.clip()
        cr.set_source_surface(self.base)
        cr.paint()
        # 2) lampe en dessous (sur ces zones seulement), puis les autres effets
        lampe.draw(cr, self.base, t)
        cr.reset_clip()
        for e in autres:
            e.draw(cr, self.base, t)
        return sales


class Fond(Gtk.Window):
    def __init__(self):
        super().__init__(title="ob-fond-anime")
        disp = Gdk.Display.get_default()
        mon = disp.get_primary_monitor() or disp.get_monitor(0)
        g = mon.get_geometry()
        self.W, self.H = g.width, g.height
        self.scene = Scene()
        self.sx, self.sy = self.W / self.scene.W, self.H / self.scene.H
        self.set_type_hint(Gdk.WindowTypeHint.DESKTOP)
        self.set_decorated(False)
        self.set_skip_taskbar_hint(True)
        self.set_skip_pager_hint(True)
        self.set_keep_below(True)
        self.set_accept_focus(False)
        self.set_app_paintable(True)
        self.stick()
        self.move(g.x, g.y)
        self.set_default_size(self.W, self.H)
        self.connect("draw", self.on_draw)
        self.connect("realize", self.on_realize)
        self.connect("destroy", Gtk.main_quit)
        self.t0 = GLib.get_monotonic_time()
        self.timer = None
        self.ac = on_ac()
        self._schedule()
        GLib.timeout_add_seconds(30, self._check_power)
        self.cache = False
        self._xinit()
        GLib.timeout_add(1500, self._check_cache)

    def on_realize(self, *_):
        # Laisser passer les clics vers le bureau (menu d'Openbox, etc.)
        self.get_window().input_shape_combine_region(cairo.Region(), 0, 0)

    def _schedule(self):
        if self.timer:
            GLib.source_remove(self.timer)
        self.timer = GLib.timeout_add(int(1000 / (FPS_AC if self.ac else FPS_BAT)), self.tick)

    def _check_power(self):
        ac = on_ac()
        if ac != self.ac:
            self.ac = ac
            self._schedule()
        return True

    # ---- pause quand le bureau est entièrement caché (économie de batterie) ----
    def _xinit(self):
        try:
            from Xlib import X, display
            self._X = X
            self._d = display.Display()
            self._root = self._d.screen().root
            A = self._d.intern_atom
            self._a = {n: A(n) for n in ("_NET_CLIENT_LIST", "_NET_CURRENT_DESKTOP", "_NET_WM_DESKTOP",
                                          "_NET_WM_STATE", "_NET_WM_STATE_HIDDEN", "_NET_WM_STATE_FULLSCREEN",
                                          "_NET_WM_STATE_MAXIMIZED_VERT", "_NET_WM_STATE_MAXIMIZED_HORZ")}
        except Exception:
            self._d = None

    def _prop(self, w, name):
        p = w.get_full_property(self._a[name], self._X.AnyPropertyType)
        return list(p.value) if p else []

    def _check_cache(self):
        if not self._d:
            return False
        try:
            a = self._a
            cur = (self._prop(self._root, "_NET_CURRENT_DESKTOP") or [0])[0]
            cache = False
            for wid in self._prop(self._root, "_NET_CLIENT_LIST"):
                w = self._d.create_resource_object("window", wid)
                desk = (self._prop(w, "_NET_WM_DESKTOP") or [cur])[0]
                if desk != cur:
                    continue
                st = set(self._prop(w, "_NET_WM_STATE"))
                if a["_NET_WM_STATE_HIDDEN"] in st:
                    continue
                if a["_NET_WM_STATE_FULLSCREEN"] in st or \
                        {a["_NET_WM_STATE_MAXIMIZED_VERT"], a["_NET_WM_STATE_MAXIMIZED_HORZ"]} <= st:
                    cache = True
                    break
        except Exception:
            cache = False
        self.cache = cache
        return True

    def tick(self):
        if self.cache:          # rien de visible : on ne calcule rien
            return True
        t = (GLib.get_monotonic_time() - self.t0) / 1e6
        for (x, y, w, h) in self.scene.step(t):
            self.queue_draw_area(int(x * self.sx), int(y * self.sy),
                                 math.ceil(w * self.sx), math.ceil(h * self.sy))
        return True

    def on_draw(self, _w, cr):
        if (self.sx, self.sy) != (1.0, 1.0):
            cr.scale(self.sx, self.sy)
        cr.set_source_surface(self.scene.frame, 0, 0)
        cr.paint()
        return True


if __name__ == "__main__":
    if os.environ.get("OB_FOND_SNAPSHOT"):
        sc = Scene()
        tt = float(os.environ.get("OB_FOND_T", "3"))
        for k in range(12):
            sc.step(tt - 1 + k / 6)
        sc.frame.write_to_png(os.environ["OB_FOND_SNAPSHOT"])
        raise SystemExit
    import signal
    signal.signal(signal.SIGTERM, lambda *_: Gtk.main_quit())
    signal.signal(signal.SIGINT, lambda *_: Gtk.main_quit())
    w = Fond()
    w.show_all()
    Gtk.main()
X1EOF
chmod +x "$SC/ob-fond-anime"
# Enregistrement vidéo de l'écran : Ctrl+Maj+Impr écran (marche/arrêt)
cat > "$SC/ob-record" <<'X1EOF'
#!/usr/bin/env bash
# ob-record — enregistrement vidéo de l'écran (raccourci : Ctrl+Maj+Impr écran).
#   1er appui : choisir la zone (glisser un rectangle, ou cliquer sur une fenêtre ;
#               Échap = tout l'écran), l'enregistrement démarre.
#   2e appui  : arrêt ; la vidéo est dans ~/Vidéos/Enregistrements/ (chemin copié).
# Avec le son de l'ordinateur (sortie audio active), sans micro.
# Encodage matériel Intel (VAAPI) pour ménager la batterie, sinon x264.
DIR="$(xdg-user-dir VIDEOS 2>/dev/null || echo "$HOME/Videos")/Enregistrements"
RUN="${XDG_RUNTIME_DIR:-/tmp}"
PIDF="$RUN/ob-record.pid"
OUTF="$RUN/ob-record.out"
ICON=/usr/share/icons/Papirus-Dark/48x48/apps/simplescreenrecorder.svg
[[ -f $ICON ]] || ICON=media-record
notify() { dunstify -h string:x-dunst-stack-tag:obrecord -i "$ICON" "$@"; }

# --- arrêt si un enregistrement tourne ---
if [[ -f $PIDF ]] && kill -0 "$(cat "$PIDF")" 2>/dev/null; then
	kill -INT "$(cat "$PIDF")"
	for _ in $(seq 50); do kill -0 "$(cat "$PIDF")" 2>/dev/null || break; sleep 0.1; done
	out=$(cat "$OUTF"); rm -f "$PIDF"
	printf '%s' "$out" | xclip -selection clipboard 2>/dev/null
	notify -u low "Enregistrement terminé" "$(basename "$out")\nChemin copié dans le presse-papier"
	exit 0
fi

# --- choix de la zone ---
geo=$(slop -f '%w %h %x %y' -b 2 -c 0.32,0.58,0.89,0.8 -l 2>/dev/null)
if [[ -z $geo ]]; then        # Échap : tout l'écran
	read -r w h < <(xdpyinfo | awk '/dimensions:/{split($2,a,"x"); print a[1], a[2]}')
	x=0; y=0
else
	read -r w h x y <<<"$geo"
fi
w=$(( w / 2 * 2 )); h=$(( h / 2 * 2 ))    # dimensions paires (exigé par H.264)
(( w < 16 || h < 16 )) && exit 0

mkdir -p "$DIR"
out="$DIR/enregistrement-$(date +%Y-%m-%d_%H-%M-%S).mp4"
echo "$out" > "$OUTF"

src=(-f x11grab -draw_mouse 1 -framerate 30 -video_size "${w}x${h}" -i "${DISPLAY:-:0}.0+${x},${y}")
# Son de l'ordinateur (ce que tu entends) : moniteur de la sortie audio active
sink=$(pactl get-default-sink 2>/dev/null)
aud=(); aenc=()
if [[ -n $sink ]]; then
	aud=(-f pulse -i "${sink}.monitor")
	aenc=(-c:a aac -b:a 160k)
fi
if ffmpeg -hide_banner -loglevel error -vaapi_device /dev/dri/renderD128 -f lavfi -i nullsrc=s=64x64:d=0.1 \
	-vf 'format=nv12,hwupload' -c:v h264_vaapi -f null - 2>/dev/null; then
	enc=(-vaapi_device /dev/dri/renderD128 -vf 'format=nv12,hwupload' -c:v h264_vaapi -qp 24)
else
	enc=(-c:v libx264 -preset veryfast -crf 23 -pix_fmt yuv420p)
fi
setsid -f ffmpeg -hide_banner -loglevel error -y "${src[@]}" "${aud[@]}" "${enc[@]}" "${aenc[@]}" -movflags +faststart "$out" \
	</dev/null >/dev/null 2>"$RUN/ob-record.log"
sleep 0.3
pgrep -n -f "ffmpeg .*$(basename "$out")" > "$PIDF"
notify -u low -t 2500 "Enregistrement démarré" "${w}×${h}${sink:+, avec le son} — Ctrl+Maj+Impr écran pour arrêter"
X1EOF
chmod +x "$SC/ob-record"
ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$HOME/.local/share/fonds"
cp "$ICI/fonds/neo-room-full.png" "$HOME/.local/share/fonds/neo-room-full.png"
nitrogen --set-zoom-fill --save "$HOME/.local/share/fonds/neo-room-full.png" 2>/dev/null || true
grep -q ob-fond-anime "$AS" || sed -i '/^nitrogen --restore$/a\\n# Fond d'"'"'écran animé (pixel art lo-fi), par-dessus le fond fixe de nitrogen\nrun_bg ~/.config/openbox/scripts/ob-fond-anime' "$AS"
pgrep -f 'ob-fond-anime$' >/dev/null || setsid -f "$SC/ob-fond-anime" >/dev/null 2>&1
# Proton Drive dans ~/ProtonDrive (rclone : fichiers à la demande + cache local),
# monté à l'ouverture de session. Le compte se configure à la main une fois :
#   rclone config  ->  n, nom « proton », type « protondrive », identifiant + mot de passe
#   rclone lsd proton: --protondrive-2fa CODE   (code 2FA frais ; la session est ensuite gardée)
mkdir -p "$HOME/ProtonDrive" "$HOME/.config/systemd/user" "$HOME/.cache/rclone"
cat > "$HOME/.config/systemd/user/protondrive.service" <<'X1EOF'
[Unit]
Description=Proton Drive monté dans ~/ProtonDrive (rclone, fichiers à la demande + cache local)
Documentation=https://rclone.org/protondrive/
StartLimitIntervalSec=2h
StartLimitBurst=3
After=graphical-session.target

[Service]
Type=notify
# Fichiers téléchargés à la demande, gardés en cache (10 Go max, 30 jours) ;
# modifications envoyées en arrière-plan 10 s après la fermeture du fichier.
# Débit d'appels limité pour éviter les erreurs 429 de Proton ; pas de
# sondage périodique (Proton Drive ne le gère pas) : la liste des dossiers
# est relue au bout d'une heure, ou tout de suite avec « systemctl --user reload ».
ExecStart=/usr/bin/rclone mount proton: %h/ProtonDrive \
    --vfs-cache-mode full \
    --vfs-cache-max-size 10G \
    --vfs-cache-max-age 720h \
    --vfs-write-back 10s \
    --dir-cache-time 1h \
    --attr-timeout 5s \
    --tpslimit 4 --tpslimit-burst 8 \
    --transfers 2 --checkers 4 \
    --protondrive-replace-existing-draft \
    --cache-dir %h/.cache/rclone \
    --volname ProtonDrive \
    --umask 077 \
    --log-level NOTICE --log-file %h/.cache/rclone/protondrive.log
ExecReload=/bin/kill -HUP $MAINPID
ExecStop=/usr/bin/fusermount3 -uz %h/ProtonDrive
Restart=on-failure
# Proton bloque l'authentification (429, ~1 h) après des connexions répétées : relances espacées et plafonnées
RestartSec=5min

[Install]
WantedBy=default.target
X1EOF
systemctl --user daemon-reload
if rclone listremotes 2>/dev/null | grep -qx 'proton:'; then
  systemctl --user enable --now protondrive.service
else
  echo "!! Proton Drive : compte rclone « proton » absent. Configure-le (voir commentaire ci-dessus),"
  echo "   puis : systemctl --user enable --now protondrive.service"
fi
mkdir -p "$HOME/.config/gtk-3.0"; touch "$HOME/.config/gtk-3.0/bookmarks"
grep -q "file://$HOME/ProtonDrive" "$HOME/.config/gtk-3.0/bookmarks" \
  || echo "file://$HOME/ProtonDrive Proton Drive" >> "$HOME/.config/gtk-3.0/bookmarks"
AL="$HOME/.config/alacritty/alacritty.toml"
[[ -f "$AL" ]] && sed -i 's/^opacity = .*/opacity = 0.8/' "$AL"
if [[ -f "$AL" ]] && ! grep -q 'Coller façon Windows' "$AL"; then
  cat >> "$AL" <<'EOF'

## Coller façon Windows : Ctrl+V et clic droit
[[keyboard.bindings]]
key = "V"
mods = "Control"
action = "Paste"

[[mouse.bindings]]
mouse = "Right"
action = "Paste"
EOF
fi
AS="$OB/autostart"
grep -q ob-snap "$AS" || sed -i '\|^run_bg ~/.config/openbox/scripts/ob-picom$|a\\n# Snap des fenêtres au glisser + Win+flèche pendant un glisser\nrun_bg ~/.config/openbox/scripts/ob-snap' "$AS"
sauve "$RC"
python3 - "$RC" <<'EOF'
import re, sys
p=sys.argv[1]; s=open(p).read()
s=s.replace('<screenEdgeWarpTime>400</screenEdgeWarpTime>','<screenEdgeWarpTime>0</screenEdgeWarpTime>')
# Changement de bureau : panneau Openbox au centre de l'écran, texte en 20
s=re.sub(r'<popupTime>\d+</popupTime>', '<popupTime>700</popupTime>', s)
s=re.sub(r'(<font place="(?:Active|Inactive)OnScreenDisplay">\s*<name>[^<]*</name>\s*<size>)\d+(</size>)', r'\g<1>20\2', s)
# Quarts d'écran (utilisés par ob-snap quand on glisse une fenêtre dans un coin)
if 'key="W-C-S-y"' not in s:
    q=''
    for key,x,y in [('y','0','0'),('u','-0','0'),('b','0','-0'),('n','-0','-0')]:
        q+=f"""    <keybind key="W-C-S-{key}">
      <action name="UnmaximizeFull"/>
      <action name="MoveResizeTo">
        <x>{x}</x>
        <y>{y}</y>
        <width>50%</width>
        <height>50%</height>
      </action>
    </keybind>
"""
    s=s.replace('  </keyboard>', q+'  </keyboard>', 1)
# Alt+Tab / Alt+Maj+Tab -> ob-alttab (rofi)
for key, arg, act in (('A-Tab','next','NextWindow'), ('A-S-Tab','prev','PreviousWindow')):
    s=re.sub(r'(<keybind key="%s">)\s*<action name="%s">.*?</action>\s*(</keybind>)' % (re.escape(key), act),
             lambda m: m.group(1)+'\n      <action name="Execute">\n        <command>ob-alttab %s</command>\n      </action>\n    ' % arg + m.group(2),
             s, count=1, flags=re.S)
# Win+Gauche/Droite : les bureaux bouclent (5 -> 1, 1 -> 5)
s=re.sub(r'(<keybind key="W-(?:Left|Right)">\s*<action name="GoToDesktop">\s*<to>\w+</to>\s*<wrap>)no(</wrap>)', r'\1yes\2', s)
# Spotify : AltGr (Mod5) + F9 précédent, F10 stop, F11 lecture/pause, F12 suivant
if 'Mod5-F9' not in s:
    blk='    <!-- Spotify : AltGr+F9 précédent, F10 stop, F11 lecture/pause, F12 suivant -->\n'
    for k, a in (('F9','previous'), ('F10','stop'), ('F11','play-pause'), ('F12','next')):
        blk+=f"""    <keybind key="Mod5-{k}">
      <action name="Execute">
        <command>playerctl -p spotify {a}</command>
      </action>
    </keybind>
"""
    s=s.replace('  </keyboard>', blk+'  </keyboard>', 1)
# Ctrl+Maj+Impr écran -> ob-record (enregistrement vidéo)
if 'ob-record' not in s:
    s=s.replace('  </keyboard>', """    <keybind key="C-S-Print">
      <action name="Execute">
        <command>ob-record</command>
      </action>
    </keybind>
  </keyboard>""", 1)
# Alt+Tab : fenêtres de tous les bureaux
s=re.sub(r'(<keybind key="A-(?:S-)?Tab">.*?<allDesktops>)no(</allDesktops>)', r'\1yes\2', s, flags=re.S)
if 'key="W-C-S-Left"' not in s:
    # l'ancien snap Win+Gauche/Droite passe sur Win+Ctrl+Maj
    s=s.replace('<keybind key="W-Left">\n      <action name="UnmaximizeFull"/>','<keybind key="W-C-S-Left">\n      <action name="UnmaximizeFull"/>',1)
    s=s.replace('<keybind key="W-Right">\n      <action name="UnmaximizeFull"/>','<keybind key="W-C-S-Right">\n      <action name="UnmaximizeFull"/>',1)
    s=s.replace('    <keybind key="W-C-S-Left">', """    <keybind key="W-Left">
      <action name="GoToDesktop">
        <to>previous</to>
        <wrap>yes</wrap>
      </action>
    </keybind>
    <keybind key="W-Right">
      <action name="GoToDesktop">
        <to>next</to>
        <wrap>yes</wrap>
      </action>
    </keybind>
    <keybind key="W-C-S-Left">""",1)
open(p,'w').write(s)
EOF
xmllint --noout "$RC" 2>/dev/null || echo "!! rc.xml invalide : restaure $RC.avant-10"
pkill -f "$SC/ob-snap" 2>/dev/null || true
setsid -f "$SC/ob-snap" >/dev/null 2>&1
setsid -f "$SC/ob-picom" >/dev/null 2>&1

# Thunar : fond presque noir (feuille limitée à window.thunar) et icônes Papirus-Dark (dossiers bleus)
mkdir -p "$HOME/.config/gtk-3.0"
[[ -f "$HOME/.config/gtk-3.0/gtk.css" ]] && ! grep -q "thunar_fond" "$HOME/.config/gtk-3.0/gtk.css" && cp "$HOME/.config/gtk-3.0/gtk.css" "$HOME/.config/gtk-3.0/gtk.css.avant-10"
cat > "$HOME/.config/gtk-3.0/gtk.css" <<'X1CSS'
/* Thunar : fond presque noir, accents bleus (les autres applications gardent Arc-Dark) */
@define-color thunar_fond      #08090C;
@define-color thunar_panneau   #0E1015;
@define-color thunar_barre     #121419;
@define-color thunar_bordure   #1C1F27;
@define-color thunar_texte     #D3DAE3;
@define-color thunar_bleu      #3D8BFF;

window.thunar,
window.thunar .view,
window.thunar iconview,
window.thunar treeview.view,
window.thunar scrolledwindow,
window.thunar viewport {
  background-color: @thunar_fond;
  color: @thunar_texte;
}
window.thunar .sidebar,
window.thunar .sidebar .view,
window.thunar .sidebar treeview.view,
window.thunar placessidebar,
window.thunar placessidebar list,
window.thunar placessidebar row {
  background-color: @thunar_panneau;
  color: @thunar_texte;
}
window.thunar toolbar,
window.thunar menubar,
window.thunar .location-bar,
window.thunar statusbar,
window.thunar notebook header,
window.thunar notebook tabs {
  background-color: @thunar_barre;
  border-color: @thunar_bordure;
}
window.thunar entry {
  background-color: @thunar_fond;
  border-color: @thunar_bordure;
  color: @thunar_texte;
}
window.thunar entry:focus { border-color: @thunar_bleu; }
window.thunar paned > separator { background-color: @thunar_bordure; }
window.thunar .view:selected,
window.thunar iconview:selected,
window.thunar treeview.view:selected,
window.thunar .sidebar .view:selected,
window.thunar placessidebar row:selected {
  background-color: alpha(@thunar_bleu, 0.85);
  color: #FFFFFF;
}
window.thunar .view:hover,
window.thunar placessidebar row:hover { background-color: alpha(@thunar_bleu, 0.15); }
window.thunar .view.rubberband,
window.thunar rubberband {
  background-color: alpha(@thunar_bleu, 0.20);
  border: 1px solid @thunar_bleu;
}
X1CSS
xfconf-query -c xsettings -p /Net/IconThemeName -s Papirus-Dark 2>/dev/null || true
thunar -q 2>/dev/null || true

# Pas de verrouillage ni de veille pendant une vidéo / musique (Plex, navigateur, VLC...) :
# ob-anti-veille remet à zéro l'inactivité X toutes les 30 s tant qu'un son joue,
# qu'un lecteur MPRIS est en lecture ou que la fenêtre active est en plein écran.
cat > "$SC/ob-anti-veille" <<'X1EOF'
#!/usr/bin/env bash
# ob-anti-veille — empêche verrouillage, extinction d'écran et mise en veille
# automatique tant qu'une vidéo/musique est en lecture.
# Lecture détectée si l'un de ces cas est vrai :
#   - un lecteur MPRIS est « Playing » (navigateurs, VLC, mpv, Spotify…)
#   - un flux audio est actif (Plex Desktop, n'importe quelle appli qui joue du son)
#   - la fenêtre active est en plein écran
# Toutes les 30 s on remet à zéro le compteur d'inactivité de X (xset s reset) :
# xss-lock (verrou à 5 min), la DPMS (écran éteint) et xfce4-power-manager
# (veille sur inactivité) repartent de zéro. Fermer le capot met toujours en veille.
# Démarré par ~/.config/openbox/autostart. OB_ANTI_VEILLE_DEBUG=1 pour un journal.
set -u
INTERVALLE=30

journal() { [[ ${OB_ANTI_VEILLE_DEBUG:-0} == 1 ]] && echo "$(date +%T) $*" >&2; return 0; }

mpris_en_lecture() {
	playerctl -a status 2>/dev/null | grep -qx Playing
}

audio_en_lecture() {
	# flux non suspendu (« Corked: no ») vers une sortie audio
	LC_ALL=C pactl list sink-inputs 2>/dev/null | grep -q 'Corked: no'
}

plein_ecran() {
	local id
	id=$(xprop -root _NET_ACTIVE_WINDOW 2>/dev/null | awk '{print $NF}')
	[[ $id == 0x* && $id != 0x0 ]] || return 1
	xprop -id "$id" _NET_WM_STATE 2>/dev/null | grep -q _NET_WM_STATE_FULLSCREEN
}

while :; do
	if mpris_en_lecture; then raison=mpris
	elif audio_en_lecture; then raison=audio
	elif plein_ecran; then raison=plein-ecran
	else raison=; fi
	if [[ -n $raison ]]; then
		xset s reset
		journal "lecture ($raison) : inactivité remise à zéro"
	fi
	sleep "$INTERVALLE"
done
X1EOF
chmod +x "$SC/ob-anti-veille"
grep -q 'ob-anti-veille' "$OB/autostart" || \
  sed -i 's|^run xss-lock --transfer-sleep-lock -- betterlockscreen -l\( dim\)\?$|&\nrun_bg ~/.config/openbox/scripts/ob-anti-veille|' "$OB/autostart"
pgrep -f "$SC/ob-anti-veille" >/dev/null || setsid -f "$SC/ob-anti-veille" >/dev/null 2>&1

# Menu d'extinction : un simple clic valide (rofi demande un double-clic par défaut)
PM="$SC/rofi-powermenu"
if [[ -f $PM ]] && ! grep -q 'me-accept-entry' "$PM"; then
  sauve "$PM"
  sed -i 's|^\t\t-theme ${RASI}$|\t\t-me-select-entry "" -me-accept-entry MousePrimary \\\n\t\t-theme ${RASI}|; s|^\t\t-theme ${CNFR}$|\t\t-me-select-entry "" -me-accept-entry MousePrimary \\\n\t\t-theme ${CNFR}|' "$PM"
fi

# -----------------------------------------------------------------------------
etape "9/9 Application et vérifications"
openbox --reconfigure 2>/dev/null || true
[[ -x "$PB/launch.sh" || -f "$PB/launch.sh" ]] && { bash "$PB/launch.sh" >/dev/null 2>&1 & disown; } || true
sleep 2

ok() { if eval "$2" &>/dev/null; then echo "  [OK]  $1"; else echo "  [!!]  $1"; fi; }
ok "fastfetch / btop / iftop"            "command -v fastfetch && command -v btop && command -v iftop"
ok "Phrase de bienvenue dans ~/.zshrc"   "grep -q 'Accueil du terminal' ~/.zshrc"
ok "Clapet -> veille par le système"     "[ \"\$(xfconf-query -c xfce4-power-manager -p /xfce4-power-manager/logind-handle-lid-switch)\" = true ]"
ok "Touches luminosité laissées à Openbox" "[ \"\$(xfconf-query -c xfce4-power-manager -p /xfce4-power-manager/handle-brightness-keys)\" = false ]"
ok "Alt+F1 libéré côté Xfce"             "! xfconf-query -c xfce4-keyboard-shortcuts -p '/commands/custom/<Alt>F1'"
ok "Lanceur : clic simple"               "grep -q me-accept-entry '$SC/rofi-launcher'"
ok "Ctrl+Impr écran -> Pinta"            "grep -q ob-screenshot-edit '$RC'"
ok "Thème fin OB-Arc-Dark-Slim"          "grep -q OB-Arc-Dark-Slim '$RC' && test -f '$DST/openbox-3/themerc'"
ok "GTK sombre (Arc-Dark)"               "[ \"\$(xfconf-query -c xsettings -p /Net/ThemeName)\" = Arc-Dark ]"
ok "Plank désactivé"                     "! grep -q '^run plank' '$AS'"
ok "Pas de faux « NA » dans la barre"    "! grep -q btna '$PB/config.ini'"
ok "Polybar lancé"                       "pgrep -x polybar"
ok "Densité d'affichage (ob-dpi) au démarrage" "grep -q scripts/ob-dpi '$AS' && test -x '$SC/ob-dpi'"
ok "Snap au glisser (ob-snap) lancé"     "pgrep -f scripts/ob-snap"
ok "Win+Gauche/Droite = bureau"          "grep -q W-C-S-Left '$RC'"
ok "Alt+Tab -> ob-alttab"               "grep -q 'ob-alttab next' '$RC'"
ok "Proton Drive (monté, ou compte pas encore configuré)" "mountpoint -q $HOME/ProtonDrive || ! rclone listremotes | grep -qx proton:"
ok "Contrôle quotidien des mises à jour"  "systemctl --user is-enabled ob-maj-verif.timer"
ok "Flatpak mis à jour automatiquement"  "systemctl --user is-enabled flatpak-maj.timer"
ok "Gardien de polybar actif"            "systemctl --user is-enabled polybar-garde.timer"
ok "picom avec animations"               "pgrep -f 'picom --config'"

echo
echo "=== Personnalisation appliquée. Ouvre un nouveau terminal pour voir l'accueil. ==="
echo "Touche Windows : appui BREF (moins d'une demi-seconde) pour ouvrir le lanceur."
__X1_FIN_DU_MODULE__
chmod +x "$1/10-personnalisation.sh"
cat > "$1/13-connexion.sh" <<'__X1_FIN_DU_MODULE__'
#!/usr/bin/env bash
# =============================================================================
# 13 — Écran de connexion moderne : LightDM + Slick Greeter
#
#   - encadré de connexion centré, grande horloge, boutons veille / arrêt
#   - fond dédié (fonds/connexion.png) : la chambre de Neo floutée, lueur verte
#     d'écran cathodique, vignettage, fines lignes de balayage
#   - thème sombre Arc-Dark, icônes Papirus-Dark, curseur Qogirr
#   - l'ancien écran (lightdm-gtk-greeter) reste installé en secours
#
# Usage : bash 13-connexion.sh    (mot de passe sudo ; visible à la prochaine connexion)
# Retour à l'ancien écran : sudo sed -i 's/^greeter-session=.*/greeter-session=lightdm-gtk-greeter/' /etc/lightdm/lightdm.conf
# =============================================================================
set -euo pipefail
[[ $EUID -eq 0 ]] && SUDO="" || SUDO="sudo"
ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
etape() { echo; echo "=== $* ==="; }

etape "1/3 Slick Greeter"
$SUDO pacman -S --needed --noconfirm lightdm-slick-greeter

etape "2/3 Fond et réglages de l'écran de connexion"
$SUDO install -Dm644 "$ICI/fonds/connexion.png" /usr/share/backgrounds/x1-arch/connexion.png
$SUDO tee /etc/lightdm/slick-greeter.conf >/dev/null <<'EOF'
# x1-arch — écran de connexion (Slick Greeter)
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

etape "3/3 LightDM utilise Slick Greeter"
CONF=/etc/lightdm/lightdm.conf
$SUDO cp -n "$CONF" "$CONF.avant-13" || true
if grep -qE '^greeter-session=' "$CONF"; then
  $SUDO sed -i 's/^greeter-session=.*/greeter-session=lightdm-slick-greeter/' "$CONF"
else
  # ajoute la clé dans la section [Seat:*]
  $SUDO sed -i '/^\[Seat:\*\]/a greeter-session=lightdm-slick-greeter' "$CONF"
fi

echo
ok() { if eval "$2" &>/dev/null; then echo "  [OK]  $1"; else echo "  [!!]  $1"; fi; }
ok "Slick Greeter installé"            "pacman -Q lightdm-slick-greeter"
ok "Session d'accueil = Slick Greeter" "grep -q '^greeter-session=lightdm-slick-greeter' $CONF"
ok "Fond de connexion lisible"         "test -r /usr/share/backgrounds/x1-arch/connexion.png"
ok "Écran de secours (GTK) présent"    "pacman -Q lightdm-gtk-greeter"
echo
echo "Le nouvel écran s'affichera à la prochaine déconnexion ou au prochain démarrage."
echo "En cas de souci : Ctrl+Alt+F2, connexion en console, puis la commande de retour"
echo "indiquée en tête de ce script, et « sudo systemctl restart lightdm »."
__X1_FIN_DU_MODULE__
chmod +x "$1/13-connexion.sh"
}

# =============================================================================
# PHASE ISO
# =============================================================================
phase_iso() {
  [[ $EUID -eq 0 ]] || { echo "À lancer en root depuis l'ISO Arch."; exit 1; }
  [[ -d /run/archiso ]] || { echo "Ce n'est pas l'ISO Arch (ce script efface un disque)."; exit 1; }
  loadkeys fr 2>/dev/null || true
  ping -c1 -W5 archlinux.org &>/dev/null || { echo "Pas d'Internet. Wi-Fi : iwctl station wlan0 connect \"MonWifi\""; exit 1; }
  local UEFI=0; [[ -d /sys/firmware/efi/efivars ]] && UEFI=1

  # Tout est dans ce fichier : on écrit les modules, puis on récupère ce script et les fonds d'écran
  SRC=/root/x1-arch-dl; rm -rf "$SRC"; mkdir -p "$SRC/fonds"
  ecrire_modules "$SRC"
  local BRUT="https://raw.githubusercontent.com/$DEPOT/main" f
  if [[ -f ${BASH_SOURCE[0]} ]]; then cp "${BASH_SOURCE[0]}" "$SRC/$NOM_SCRIPT"
  else curl -fsSL --retry 3 "$BRUT/$NOM_SCRIPT" -o "$SRC/$NOM_SCRIPT"; fi
  echo ">>> Téléchargement des fonds d'écran..."
  for f in connexion.png matrix-neon.png neo-room-full.png verrouillage.png; do
    # Fonds indispensables (bureau, verrouillage, connexion) : 3 essais, sinon arrêt AVANT de toucher au disque
    curl -fsSL --retry 3 --retry-delay 2 "$BRUT/fonds/$f" -o "$SRC/fonds/$f"       || { echo "!! Fond d'écran $f introuvable ($BRUT/fonds/$f) : rien n'a été modifié, relance."; exit 1; }
  done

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
             zram-generator snapper snap-pac ufw pacman-contrib alsa-firmware
             terminus-font reflector openssh rsync)
  # (gestion d'énergie : TLP, installé par 08 ; power-profiles-daemon entre en conflit avec lui)
  if grep -q GenuineIntel /proc/cpuinfo; then paq+=(intel-ucode); else paq+=(amd-ucode); fi
  (( UEFI )) && paq+=(efibootmgr fwupd)
  # Wi-Fi Broadcom des vieux portables : pilote propriétaire « wl », SEULEMENT pour les puces
  # qu'il gère (BCM4311/12/13/21/22/224/225/227/228/31/42/60/52) ; les puces récentes
  # (brcmfmac) marchent avec le noyau et « wl » les casserait.
  if pci_id 0x14e4 0x4311 0x4312 0x4315 0x4727 0x4328 0x4329 0x432a 0x432b 0x432c 0x432d \
                   0x4353 0x4357 0x4358 0x4359 0x4365 0x4331 0x43a0 0x43b1; then
    paq+=(broadcom-wl-dkms linux-headers linux-lts-headers)
  fi
  # NVIDIA récente (Turing / GTX 16xx, RTX et plus, identifiant >= 0x1e00) : pilote officiel
  # nvidia-open (DKMS : reconstruit à chaque mise à jour du noyau, pour les 2 noyaux).
  # Plus ancienne : pilote libre nouveau (déjà dans mesa), rien à ajouter.
  local NVIDIA=0
  if nvidia_recente; then NVIDIA=1; paq+=(nvidia-open-dkms nvidia-utils nvidia-settings linux-headers linux-lts-headers); fi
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
  printf 'HOTE=%q\nUTIL=%q\nUEFI=%q\nDISK=%q\nREPRISE=%q\nNVIDIA=%q\n' "$HOTE" "$UTIL" "$UEFI" "$DISK" "$reprise" "$NVIDIA" > /mnt/root/x1-vars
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
# NVIDIA (nvidia-open) : sans le crochet « kms », nouveau n'entre pas dans l'initramfs
if (( NVIDIA )); then sed -i '/^HOOKS=/s/ kms//' /etc/mkinitcpio.conf; fi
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
systemctl enable NetworkManager systemd-timesyncd fstrim.timer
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
  # --- Pilotes selon le matériel de CE poste (05 a déjà mis mesa + Intel/AMD récents) ---
  local pil=() svc=() virt
  # Vieux processeurs graphiques Intel (avant 2014) : pilote VA-API « i965 »
  pci 0x03 0x8086 && pil+=(libva-intel-driver)
  # AMD / ATI : décodage vidéo et Vulkan (mesa gère aussi les anciennes Radeon)
  pci 0x03 0x1002 && pil+=(vulkan-radeon)
  # NVIDIA ancienne (avant Turing) : pilote libre nouveau, avec Vulkan
  if pci 0x03 0x10de && (( ! NVIDIA )); then pil+=(vulkan-nouveau); fi
  # Machine virtuelle : outils invités (presse-papiers, taille d'écran auto)
  virt=$(systemd-detect-virt 2>/dev/null || true)
  case $virt in
    kvm|qemu) pil+=(qemu-guest-agent spice-vdagent) ;;
    oracle)   pil+=(virtualbox-guest-utils); svc+=(vboxservice.service) ;;
    vmware)   pil+=(open-vm-tools gtkmm3); svc+=(vmtoolsd.service vmware-vmblock-fuse.service) ;;
  esac
  if (( ${#pil[@]} )); then
    echo ">>> Pilotes de ce poste : ${pil[*]}"
    arch-chroot /mnt pacman -S --needed --noconfirm "${pil[@]}" || echo "!! un pilote n'a pas pu être installé (non bloquant)"
  fi
  (( ${#svc[@]} )) && { arch-chroot /mnt systemctl enable "${svc[@]}" || true; }
  (( NVIDIA )) && echo ">>> Carte NVIDIA récente : pilote nvidia-open installé (mis à jour avec le système)."

  titre "5/7 Applications, batterie, terminal, Git (08)"
  comme_util bash -c 'cd ~/x1-arch && bash ./08-poste-dev.sh'
  arch-chroot /mnt pacman -S --needed --noconfirm fastfetch btop iftop acpi pinta maim xclip xorg-xprop dunst \
    python-xlib xdotool papirus-icon-theme slop ffmpeg vlc-plugin-ffmpeg nodejs rclone libnotify || true

  titre "6/7 Écran de connexion (13)"
  # Même écran que le poste de référence : Slick Greeter, fond dédié, thème sombre
  arch-chroot /mnt bash "/home/$UTIL/x1-arch/13-connexion.sh" \
    || echo "!! Écran de connexion moderne non appliqué : l'écran LightDM classique reste actif"

  # ===================================================================================
  titre "7/7 Fin : 1re session graphique, nettoyage"
  local h="/mnt/home/$UTIL" as="/mnt/home/$UTIL/.config/openbox/autostart"
  touch "$h/x1-arch/.finir-session"
  # Toujours ajouté (même si l'autostart manque) : sinon la fin de l'installation
  # ne se lance jamais et rien ne le signale.
  mkdir -p "$(dirname "$as")"
  if ! grep -qs 'x1-arch-reprise' "$as"; then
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
