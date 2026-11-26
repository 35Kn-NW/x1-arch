#!/usr/bin/env bash
# =============================================================================
# 03 — Secure Boot avec TES propres clés (sbctl)
#
# AVANT : BIOS (F1 au démarrage) > Security > Secure Boot
#   - "Reset to Setup Mode" (ou "Clear All Secure Boot Keys"), Secure Boot reste OFF
#   - Sauvegarder, redémarrer sur Arch, puis : sudo ~/x1-arch/03-secureboot.sh
# APRÈS : BIOS > activer Secure Boot, puis ~/x1-arch/04-durcissement.sh
# =============================================================================
set -euo pipefail
[[ $EUID -eq 0 ]] || exec sudo bash "$0" "$@"

sbctl status
if ! sbctl status --json | grep -Eq '"setup_mode": ?true'; then
  echo
  echo "Le firmware n'est PAS en Setup Mode."
  echo "BIOS > Security > Secure Boot > Reset to Setup Mode, puis relance ce script."
  exit 1
fi

# Clés propriétaires (stockées dans /var/lib/sbctl, sur le disque chiffré)
# Relançable : ne recrée pas les clés si elles existent déjà
[[ -d /var/lib/sbctl/keys ]] || sbctl create-keys

# Le noyau protège ces variables EFI en écriture : on lève la protection
chattr -i /sys/firmware/efi/efivars/{PK,KEK,db,dbx}-* 2>/dev/null || true

# --microsoft : garde aussi les clés Microsoft. Indispensable sur ThinkPad
# (option ROM du GPU/Thunderbolt, outils firmware Lenovo) : sans elles, risque de
# machine qui ne démarre plus.
sbctl enroll-keys --microsoft

# systemd-boot : version signée que bootctl installera et mettra à jour
sbctl sign -s -o /usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed \
               /usr/lib/systemd/boot/efi/systemd-bootx64.efi
bootctl install

# Binaires présents sur l'ESP (re-signés automatiquement aux mises à jour)
sbctl sign -s /boot/EFI/systemd/systemd-bootx64.efi
sbctl sign -s /boot/EFI/BOOT/BOOTX64.EFI
for f in /boot/EFI/Linux/*.efi; do sbctl sign -s "$f"; done   # le script tourne en root : la liste de /boot est lisible

# fwupd (mises à jour firmware Lenovo via LVFS) sous Secure Boot personnalisé
if [[ -f /usr/lib/fwupd/efi/fwupdx64.efi ]]; then
  sbctl sign -s -o /usr/lib/fwupd/efi/fwupdx64.efi.signed /usr/lib/fwupd/efi/fwupdx64.efi
  if ! grep -q '^\[uefi_capsule\]' /etc/fwupd/fwupd.conf 2>/dev/null; then
    printf '\n[uefi_capsule]\nDisableShimForSecureBoot=true\n' >> /etc/fwupd/fwupd.conf
  fi
fi

# Régénère les UKI : le hook mkinitcpio de sbctl les signe automatiquement
mkinitcpio -P

echo
sbctl verify || true
echo
echo "=== Secure Boot prêt ==="
echo "(Un éventuel 'vmlinuz-* not signed' est normal : on démarre via les UKI signées.)"
echo "Redémarre > BIOS (F1) > Security > Secure Boot : ON"
echo "Profites-en pour : mot de passe Superviseur, boot USB désactivé,"
echo "Thunderbolt 'User Authorization', 'Boot Order Lock' activé."
echo "Puis : ~/x1-arch/04-durcissement.sh"
