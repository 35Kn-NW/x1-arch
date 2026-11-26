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
