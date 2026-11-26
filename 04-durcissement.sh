#!/usr/bin/env bash
# =============================================================================
# 04 — À lancer une fois Secure Boot ACTIVÉ dans le BIOS
#   - clé de récupération LUKS + déverrouillage TPM2 avec code PIN
#   - sauvegarde de l'en-tête LUKS
#   - pare-feu, snapshots Btrfs (snapper), vérifs AppArmor
# =============================================================================
set -euo pipefail
[[ $EUID -eq 0 ]] || exec sudo bash "$0" "$@"

LUKS_PART="$(cryptsetup status root | awk '/device:/ {print $2}')"
[[ -b "$LUKS_PART" ]] || { echo "Partition LUKS introuvable."; exit 1; }

if ! bootctl status 2>/dev/null | grep -qi 'secure boot: enabled'; then
  echo "Secure Boot n'est pas actif. Active-le dans le BIOS avant de lier le TPM."
  exit 1
fi

# --- 1. Clé de récupération -----------------------------------------------------
echo
echo ">>> Une CLÉ DE RÉCUPÉRATION va s'afficher. Note-la sur papier et range-la au coffre."
read -rp "Entrée pour continuer..." _
systemd-cryptenroll --recovery-key "$LUKS_PART"
read -rp "Clé notée ? Entrée pour continuer..." _

# --- 2. TPM2 + PIN ---------------------------------------------------------------
# PCR 7 = état Secure Boot : si quelqu'un désactive Secure Boot ou change les clés,
# le TPM refuse de libérer la clé -> retour à la phrase de passe.
echo
echo ">>> Choisis un PIN de démarrage (peut contenir lettres et chiffres)."
systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto \
  --tpm2-pcrs=7 --tpm2-with-pin=yes "$LUKS_PART"

cryptsetup luksDump "$LUKS_PART" | sed -n '/^Tokens:/,/^Digests:/p'

# --- 3. Sauvegarde de l'en-tête LUKS (APRÈS les enrôlements) ---------------------
HDR="/root/luks-header-$(hostname)-$(date +%F).img"
cryptsetup luksHeaderBackup "$LUKS_PART" --header-backup-file "$HDR"
chmod 400 "$HDR"
echo
echo ">>> En-tête sauvegardé dans $HDR"
echo ">>> Copie-le sur un support externe CHIFFRÉ, puis supprime-le du portable."

# --- 4. Pare-feu ------------------------------------------------------------------
ufw default deny incoming
ufw default allow outgoing
ufw --force enable
systemctl enable --now ufw

# --- 5. Snapshots Btrfs (racine) ------------------------------------------------
if [[ ! -f /etc/snapper/configs/root ]]; then
  umount /.snapshots
  rmdir /.snapshots
  snapper --no-dbus -c root create-config /
  btrfs subvolume delete /.snapshots
  mkdir /.snapshots
  mount /.snapshots
  chmod 750 /.snapshots
  sed -i \
    -e 's/^TIMELINE_LIMIT_HOURLY=.*/TIMELINE_LIMIT_HOURLY="5"/' \
    -e 's/^TIMELINE_LIMIT_DAILY=.*/TIMELINE_LIMIT_DAILY="7"/' \
    -e 's/^TIMELINE_LIMIT_WEEKLY=.*/TIMELINE_LIMIT_WEEKLY="2"/' \
    -e 's/^TIMELINE_LIMIT_MONTHLY=.*/TIMELINE_LIMIT_MONTHLY="0"/' \
    -e 's/^TIMELINE_LIMIT_YEARLY=.*/TIMELINE_LIMIT_YEARLY="0"/' \
    /etc/snapper/configs/root
  systemctl enable --now snapper-timeline.timer snapper-cleanup.timer
fi
# snap-pac (déjà installé) prend un snapshot avant/après chaque pacman.

# --- 6. Contrôles ----------------------------------------------------------------
echo
echo "AppArmor : $(aa-enabled 2>/dev/null || echo 'non actif (vérifie /etc/kernel/cmdline)')"
swapon --show
ufw status verbose | head -5
echo
echo "=== Durcissement terminé. Redémarre : le PIN TPM doit être demandé. ==="
echo "Firmware : fwupdmgr refresh && fwupdmgr update  (à faire régulièrement)"
echo "Ensuite, en utilisateur normal : ~/x1-arch/05-archcraft.sh"
