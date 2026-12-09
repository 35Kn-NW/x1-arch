# Arch Linux + bureau Openbox, installé en une seule commande

Deux installateurs, chacun **une seule commande** tapée sur l'ISO officielle Arch.
`simple.sh` est un **script unique et autonome** : il contient tout (système, bureau, applications,
personnalisation) et ne télécharge à part que les fonds d'écran.
Toutes les questions sont posées au début (disque, poste, utilisateur, mots de passe),
ensuite tout se fait seul : système, bureau Openbox (thème Archcraft), applications,
zsh, Git + clé SSH. Le Wi-Fi utilisé sur l'ISO est repris par le système installé.
À la 1re ouverture de session, la personnalisation du bureau se termine toute seule.

| | `chiffre.sh` | `simple.sh` |
|---|---|---|
| Pour | portable récent (UEFI, TPM2) | PC ancien ou sans TPM, BIOS « Legacy » ou UEFI |
| Disque | chiffré LUKS2 (argon2id) | non chiffré |
| Démarrage | UKI + systemd-boot, Secure Boot avec tes clés | GRUB (+ snapshots au menu) |
| Déverrouillage | TPM2 + PIN (phrase de passe en secours) | rien à taper |
| Commun | Btrfs + snapshots, swap/hibernation, zram, pare-feu, entretien auto | idem |

## Utilisation

Démarre sur l'ISO officielle Arch, puis :

```
loadkeys fr
iwctl station wlan0 connect "MonWifi"      # ou câble Ethernet
bash <(curl -sL https://raw.githubusercontent.com/35Kn-NW/x1-arch/main/chiffre.sh)    # chiffré
bash <(curl -sL https://raw.githubusercontent.com/35Kn-NW/x1-arch/main/simple.sh)     # simple
```

**Le disque choisi est entièrement effacé** (confirmation : taper EFFACER).

### chiffre.sh : Secure Boot et TPM

- Idéal : avant l'installation, BIOS > Security > Secure Boot > **« Reset to Setup Mode »**
  (Secure Boot reste OFF) : tes clés sont installées pendant l'installation.
  Sinon elles s'installent seules au démarrage qui suit ce passage par le BIOS.
- Après l'installation : **active Secure Boot dans le BIOS**. Au démarrage suivant, le TPM2 + PIN
  est activé automatiquement (une notification rappelle ce qui reste à faire).
- La **clé de récupération** s'affiche à la fin de l'installation : note-la sur papier.

Pilotes : détectés et installés automatiquement par `simple.sh` (Intel ancien/récent, AMD, NVIDIA
récente = nvidia-open, ancienne = nouveau, Wi-Fi Broadcom, outils de machine virtuelle).
Avec `chiffre.sh`, carte NVIDIA : pilote à installer à part (`sudo pacman -S nvidia-open-dkms`).
