#!/usr/bin/env bash
# =============================================================================
# 12 — Stabilité : éviter les gels complets et, s'il y en a un, en garder la trace
#
#   - i915.enable_psr=0 : désactive le « Panel Self Refresh » de l'écran intégré,
#     cause connue de gels complets sur les ThinkPad Intel 10e génération
#   - i915.enable_dc=0 : interdit les états d'économie « DC » du contrôleur d'affichage
#     Intel (Comet Lake) : gels complets et silencieux (ni trace, ni NMI watchdog)
#     constatés le 04/12 et le 07/12/2026 sur ce X1 Carbon Gen 8 (coût : un peu de batterie)
#   - noyau LTS démarré par défaut : les gels ont continué malgré enable_dc=0
#     (08/12/2026, journal coupé net, pstore vide) ; le noyau principal reste
#     disponible dans le menu de démarrage
#   - efi_pstore.pstore_disable=0 : le noyau Arch désactive par défaut l'écriture du
#     rapport de plantage dans la mémoire du firmware ; sans ce paramètre, pstore ne
#     récupérait jamais rien
#   - veille s2idle (réveil fiable à l'ouverture du clapet) + 10 s laissées au
#     verrouillage d'écran avant la mise en veille
#   - plantage ou blocage du noyau -> redémarrage automatique au bout de 10 s
#     (au lieu d'un écran figé indéfiniment)
#   - détection des blocages complets du processeur (NMI watchdog, coupé par TLP)
#   - systemd-pstore : récupère au démarrage suivant le rapport de plantage que le
#     noyau a laissé dans la mémoire du firmware -> /var/lib/systemd/pstore/
#
# Usage : bash 12-stabilite.sh   (mot de passe sudo ; redémarrage nécessaire)
# =============================================================================
set -euo pipefail
[[ $EUID -eq 0 ]] && SUDO="" || SUDO="sudo"
etape() { echo; echo "=== $* ==="; }

# -----------------------------------------------------------------------------
etape "1/4 Écran (PSR désactivé), veille s2idle, délai de verrouillage"
CMD=/etc/kernel/cmdline
if ! grep -qw 'i915.enable_psr=0' "$CMD"; then
  $SUDO cp -n "$CMD" "$CMD.avant-12" || true
  $SUDO sed -i 's/$/ i915.enable_psr=0/' "$CMD"
fi
# États DC de l'affichage coupés (gels complets Comet Lake) + rapports de plantage réellement
# écrits dans la mémoire du firmware (désactivé par défaut dans le noyau Arch).
for p in i915.enable_dc=0 efi_pstore.pstore_disable=0; do
  if ! grep -qw "$p" "$CMD"; then
    $SUDO cp -n "$CMD" "$CMD.avant-12" || true
    $SUDO sed -i "s/\$/ $p/" "$CMD"
  fi
done

# Veille légère (s2idle) : sur ce X1 Carbon Gen 8, la veille profonde S3 ne se réveille
# pas à l'ouverture du clapet ; en s2idle, si (consommation en veille un peu plus élevée).
if ! grep -qw 'mem_sleep_default=s2idle' "$CMD"; then
  $SUDO sed -i 's/$/ mem_sleep_default=s2idle/' "$CMD"
fi
# Laisser 10 s (au lieu de 5) au verrouillage d'écran avant la mise en veille :
# betterlockscreen (effet « dim ») peut dépasser 5 s, la session serait alors visible au réveil.
$SUDO mkdir -p /etc/systemd/logind.conf.d
$SUDO tee /etc/systemd/logind.conf.d/90-x1-arch.conf >/dev/null <<'EOF'
[Login]
InhibitDelayMaxSec=10
EOF
$SUDO systemctl kill -s HUP systemd-logind
cat "$CMD"

# Noyau LTS par défaut (gels complets persistants sur le noyau principal, 08/12/2026)
LOADER=/boot/loader/loader.conf
if $SUDO test -f /boot/EFI/Linux/arch-linux-lts.efi && $SUDO test -f "$LOADER"; then
  $SUDO sed -i 's/^default .*/default arch-linux-lts.efi/' "$LOADER"
  $SUDO bootctl set-default arch-linux-lts.efi
fi

# -----------------------------------------------------------------------------
etape "2/4 Plantage du noyau -> redémarrage automatique (10 s)"
$SUDO tee /etc/sysctl.d/90-stabilite.conf >/dev/null <<'EOF'
# x1-arch : en cas de plantage ou de blocage du noyau, redémarrer au bout de 10 s
# (le rapport est sauvé par pstore) au lieu de rester figé indéfiniment.
kernel.panic = 10
kernel.panic_on_oops = 1
kernel.softlockup_panic = 1
kernel.hardlockup_panic = 1
EOF
$SUDO sysctl -q --load=/etc/sysctl.d/90-stabilite.conf

# -----------------------------------------------------------------------------
etape "3/4 Détection des blocages complets (NMI watchdog)"
TLPC=/etc/tlp.d/10-x1-arch.conf
if [[ -f $TLPC ]]; then
  $SUDO sed -i '/^NMI_WATCHDOG=/d' "$TLPC"
  echo "# Détection des blocages complets du processeur (TLP la coupe par défaut)" | $SUDO tee -a "$TLPC" >/dev/null
  echo "NMI_WATCHDOG=1" | $SUDO tee -a "$TLPC" >/dev/null
  $SUDO tlp start >/dev/null
fi

# -----------------------------------------------------------------------------
etape "4/4 Rapports de plantage (pstore) + images de démarrage reconstruites et signées"
$SUDO systemctl enable systemd-pstore.service
$SUDO mkinitcpio -P
$SUDO sbctl verify 2>&1 | grep -E 'arch-linux|✗|not signed' || true

# -----------------------------------------------------------------------------
etape "Vérifications"
ok() { if eval "$2" &>/dev/null; then echo "  [OK]  $1"; else echo "  [!!]  $1"; fi; }
ok "i915.enable_psr=0 dans la ligne de commande" "grep -qw i915.enable_psr=0 $CMD"
ok "i915.enable_dc=0 (gels Comet Lake)" "grep -qw i915.enable_dc=0 $CMD"
ok "Noyau LTS par défaut"             "$SUDO grep -qx 'default arch-linux-lts.efi' /boot/loader/loader.conf"
ok "Rapports pstore écrits (UEFI)"     "grep -qw efi_pstore.pstore_disable=0 $CMD"
ok "Veille s2idle (réveil au clapet)"   "grep -qw mem_sleep_default=s2idle $CMD"
ok "10 s pour verrouiller avant veille" "grep -q 'InhibitDelayMaxSec=10' /etc/systemd/logind.conf.d/90-x1-arch.conf"
ok "Redémarrage auto après plantage"   "[ \$(cat /proc/sys/kernel/panic) = 10 ]"
ok "NMI watchdog actif"                "[ \$(cat /proc/sys/kernel/nmi_watchdog) = 1 ]"
ok "systemd-pstore activé"             "systemctl is-enabled systemd-pstore.service"
ok "Images de démarrage signées"       "! $SUDO sbctl verify 2>&1 | grep -q '✗'"
echo
echo "Redémarre pour appliquer les paramètres du noyau (PSR, DC, pstore, veille s2idle, noyau LTS)."
