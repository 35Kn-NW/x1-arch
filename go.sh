#!/usr/bin/env bash
# Lancement depuis l'ISO Arch (en root, après loadkeys fr + Internet) :
#   bash <(curl -sL https://raw.githubusercontent.com/35Kn-NW/x1-arch/main/go.sh)
set -euo pipefail
cd /root
rm -rf x1-arch "x1-arch-main"
echo ">>> Téléchargement des scripts d'installation (35Kn-NW/x1-arch)..."
curl -fsSL "https://github.com/35Kn-NW/x1-arch/archive/refs/heads/main.tar.gz" | tar xz
[[ "x1-arch-main" == x1-arch ]] || mv "x1-arch-main" x1-arch
chmod +x x1-arch/*.sh
exec bash x1-arch/installer.sh
