# Installation Arch Linux chiffrée et sécurisée + bureau Openbox, en une commande

Disque chiffré (LUKS2), Secure Boot avec clés personnelles, déverrouillage TPM2 + PIN,
AppArmor, pare-feu actif dès le 1er démarrage, snapshots Btrfs, bureau Openbox (thème
Archcraft), applications. S'adapte au matériel : disque, RAM, Intel/AMD, portable ou fixe.

## Utilisation

1. **BIOS** : Secure Boot **OFF** et **« Reset to Setup Mode »** (clés installées pendant l'installation).
2. Démarre sur l'ISO officielle Arch, puis :
   ```
   loadkeys fr
   iwctl station wlan0 connect "MonWifi"     # ou câble Ethernet
   bash <(curl -sL https://raw.githubusercontent.com/35Kn-NW/x1-arch/main/go.sh)
   ```
   Les questions sont posées au début. **Le disque choisi est entièrement effacé**
   (confirmation demandée : taper EFFACER).
3. Redémarre, **active Secure Boot dans le BIOS**, connecte-toi en mode texte :
   la suite démarre seule (Wi-Fi, PIN TPM, clé de récupération à noter, bureau, applis).
4. Redémarre et ouvre la session graphique : la dernière étape s'ouvre dans un terminal.

Interrompu ? Reconnecte-toi : l'installation reprend où elle en était.
Carte NVIDIA : pilote à installer à part (`sudo pacman -S nvidia-open`).
