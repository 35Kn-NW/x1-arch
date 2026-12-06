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
#     (Microsoft 365), Plex, Zen Browser, Pinta, suite Proton, raccourcis web
#     Microsoft 365 / Proton, raccourci Claude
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
  evolution evolution-ews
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
etape "3/9 Raccourcis : web (Microsoft 365, Proton) et Claude"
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

# Claude Code : installé s'il manque, puis raccourci dans le lanceur
if ! command -v claude &>/dev/null && [[ ! -x "$HOME/.local/bin/claude" ]]; then
  curl -fsSL https://claude.ai/install.sh | bash || echo "!! Claude Code non installé"
fi
ICONS="$HOME/.local/share/icons/hicolor/scalable/apps"; mkdir -p "$ICONS"
cat > "$ICONS/claude-code.svg" <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect width="64" height="64" rx="14" fill="#D97757"/><g stroke="#fff" stroke-width="5" stroke-linecap="round"><path d="M32 12v40M12 32h40M18 18l28 28M46 18L18 46"/></g></svg>
EOF
cat > "$APPS/claude-code.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Claude
GenericName=Assistant de développement
Comment=Ouvre Claude Code dans un terminal, dans ton dossier personnel
Exec=alacritty --title Claude --working-directory $HOME -e /usr/bin/zsh -lic "claude; exec zsh"
Icon=claude-code
Terminal=false
Categories=Development;Utility;
Keywords=claude;ia;ai;assistant;
EOF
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
  command -v betterlockscreen &>/dev/null && betterlockscreen -u "$FONDS/verrouillage.png" &>/dev/null || true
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
