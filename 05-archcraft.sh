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
