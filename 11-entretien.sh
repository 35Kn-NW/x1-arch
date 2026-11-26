#!/usr/bin/env bash
# =============================================================================
# 11 — Entretien automatique du système (à lancer une fois ; peut être relancé)
#
#   - Btrfs : vérification mensuelle de l'intégrité des données (scrub)
#   - pacman : nettoyage hebdomadaire du cache (garde les 3 dernières versions,
#              et 1 seule pour les paquets désinstallés)
#   - systemd-oomd : si la mémoire sature, ferme l'appli fautive au lieu de
#              laisser tout le PC geler
#
# Usage : bash 11-entretien.sh      (demande le mot de passe sudo)
# =============================================================================
set -euo pipefail
[[ $EUID -eq 0 ]] && SUDO="" || SUDO="sudo"

etape() { echo; echo "=== $* ==="; }

# -----------------------------------------------------------------------------
etape "1/3 Btrfs : vérification mensuelle (scrub) de la racine"
# btrfs-progs fournit btrfs-scrub@.timer (mensuel) ; « - » = point de montage « / »
$SUDO systemctl enable --now btrfs-scrub@-.timer

# -----------------------------------------------------------------------------
etape "2/3 Cache pacman : nettoyage hebdomadaire"
$SUDO pacman -S --needed --noconfirm pacman-contrib
$SUDO mkdir -p /etc/systemd/system/paccache.service.d
$SUDO tee /etc/systemd/system/paccache.service.d/10-x1-arch.conf >/dev/null <<'EOF'
# Garde les 3 dernières versions des paquets installés (retour arrière possible)
# et une seule version des paquets désinstallés.
[Service]
ExecStart=
ExecStart=/usr/bin/paccache -rk3
ExecStart=/usr/bin/paccache -ruk1
EOF
$SUDO systemctl daemon-reload
$SUDO systemctl enable --now paccache.timer
avant=$($SUDO du -sh /var/cache/pacman/pkg 2>/dev/null | cut -f1 || true)
$SUDO paccache -rk3 -q || true
$SUDO paccache -ruk1 -q || true
echo "Cache pacman : $avant -> $($SUDO du -sh /var/cache/pacman/pkg 2>/dev/null | cut -f1 || true)"

# -----------------------------------------------------------------------------
etape "3/3 systemd-oomd : protection contre le gel en cas de mémoire saturée"
# Réglages inspirés de Fedora : on surveille la session utilisateur ; si la pression
# mémoire y dépasse 50 % pendant 20 s, oomd ferme le groupe de processus le plus
# gourmand (souvent un onglet ou une appli qui s'emballe), pas toute la session.
$SUDO mkdir -p /etc/systemd/system/user@.service.d /etc/systemd/system/-.slice.d
$SUDO tee /etc/systemd/system/user@.service.d/90-oomd-x1-arch.conf >/dev/null <<'EOF'
[Service]
ManagedOOMMemoryPressure=kill
ManagedOOMMemoryPressureLimit=50%
EOF
$SUDO tee /etc/systemd/system/-.slice.d/90-oomd-x1-arch.conf >/dev/null <<'EOF'
# Swap (zram + fichier) presque plein -> fermer le plus gros consommateur
[Slice]
ManagedOOMSwap=kill
EOF
$SUDO mkdir -p /etc/systemd/oomd.conf.d
$SUDO tee /etc/systemd/oomd.conf.d/10-x1-arch.conf >/dev/null <<'EOF'
[OOM]
DefaultMemoryPressureDurationSec=20s
EOF
$SUDO systemctl daemon-reload
$SUDO systemctl enable --now systemd-oomd.service

# -----------------------------------------------------------------------------
etape "Vérifications"
ok() { if eval "$2" &>/dev/null; then echo "  [OK]  $1"; else echo "  [!!]  $1"; fi; }
ok "Scrub Btrfs mensuel"        "systemctl is-enabled btrfs-scrub@-.timer"
ok "Nettoyage cache pacman"     "systemctl is-active paccache.timer"
ok "systemd-oomd actif"         "systemctl is-active systemd-oomd.service"
ok "oomd surveille la session"  "oomctl | grep -q 'user@'"
echo
systemctl list-timers btrfs-scrub@-.timer paccache.timer --no-pager | head -4
