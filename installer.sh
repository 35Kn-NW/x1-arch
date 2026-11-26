#!/usr/bin/env bash
# =============================================================================
# installer.sh — INSTALLATION COMPLÈTE EN UNE COMMANDE (chef d'orchestre)
#
# À lancer en root DEPUIS L'ISO ARCH OFFICIELLE, après loadkeys fr + Internet :
#     bash /chemin/vers/x1-arch/installer.sh
#
# Enchaîne les scripts existants, qui restent utilisables seuls :
#   Phase 1 — depuis l'ISO (une seule série de questions au début)
#     01+02  disque chiffré LUKS2, Btrfs, système, utilisateur, durcissement
#            noyau, AppArmor, pare-feu actif dès le 1er démarrage
#     03     clés Secure Boot personnelles, SI le BIOS est en « Setup Mode »
#   Phase 2 — 1re connexion en mode texte (reprise automatique)
#     03     Secure Boot (s'il n'a pas pu être fait depuis l'ISO)
#     04     TPM2 + PIN, clé de récupération, sauvegarde en-tête LUKS, snapshots
#     05     bureau Openbox / Archcraft
#     08     applis, batterie (portables), zsh, Git + clé SSH
#   Phase 3 — 1re session graphique (terminal ouvert automatiquement)
#     10     personnalisation du bureau, puis nettoyage des déclencheurs
#
# Matériel détecté : disque, RAM (taille du swap), Intel/AMD (microcode, pilotes
# vidéo), batterie (TLP seulement sur portable).
# =============================================================================
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MARQUEUR=".installation-en-cours"
ETAT=".etat-installation"
CONFIG=".config-installation"
ETAPES=(secureboot durcissement bureau dev personnalisation)
SETUPMODE_VAR=/sys/firmware/efi/efivars/SetupMode-8be4df61-93ca-11d2-aa0d-00e098032b8c

titre() { echo; echo "############################################################"; echo "#  $*"; echo "############################################################"; }
oui()   { local r; read -rp "$1 [o/N] " r; [[ $r == [oOyY]* ]]; }
setup_mode() { [[ -r $SETUPMODE_VAR ]] && [[ $(od -An -t u1 "$SETUPMODE_VAR" | awk '{print $NF}') == 1 ]]; }

# =============================================================================
# PHASE 1 — depuis l'ISO
# =============================================================================
phase_iso() {
  [[ $EUID -eq 0 ]] || { echo "Phase 1 : à lancer en root depuis l'ISO Arch."; exit 1; }
  [[ -d /run/archiso ]] || { echo "Ce n'est pas l'ISO Arch. Sur un système installé : $0 --suite"; exit 1; }
  titre "Installation complète — questions (rien n'est encore modifié)"

  # --- Disque : on exclut la clé USB de démarrage --------------------------------
  local iso_src iso_disk disques=() i=1 choix
  iso_src=$(findmnt -no SOURCE /run/archiso/bootmnt 2>/dev/null || true)
  iso_disk=$( [[ -n $iso_src ]] && lsblk -no PKNAME "$iso_src" 2>/dev/null | head -1 || true)
  while read -r nom taille type; do
    [[ $type == disk && ${nom##*/} != "$iso_disk" && $nom != /dev/loop* && $nom != /dev/zram* ]] && disques+=("$nom")
  done < <(lsblk -dnpo NAME,SIZE,TYPE)
  (( ${#disques[@]} )) || { echo "Aucun disque d'installation trouvé."; exit 1; }
  echo "Disques disponibles :"
  for d in "${disques[@]}"; do
    printf '  %d) %-15s %8s  %s\n' $i "$d" "$(lsblk -dno SIZE "$d")" "$(lsblk -dno MODEL "$d" | xargs)"; ((i++))
  done
  if (( ${#disques[@]} == 1 )); then choix=1
  else read -rp "Numéro du disque à EFFACER et utiliser : " choix; fi
  [[ $choix =~ ^[0-9]+$ ]] && (( choix >= 1 && choix <= ${#disques[@]} )) || { echo "Choix invalide."; exit 1; }
  export DISK="${disques[choix-1]}"

  # --- Identité du poste ---------------------------------------------------------
  local def_user=arch
  read -rp "Nom du poste (ex. mon-pc) : " HOSTNAME_NEW
  [[ $HOSTNAME_NEW =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,62}$ ]] || { echo "Nom invalide (lettres, chiffres, tirets)."; exit 1; }
  read -rp "Nom d'utilisateur [$def_user] : " USERNAME_NEW; USERNAME_NEW=${USERNAME_NEW:-$def_user}
  [[ $USERNAME_NEW =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { echo "Nom d'utilisateur invalide (minuscules)."; exit 1; }
  until [[ -n ${GIT_NOM:-} ]]; do read -rp "Nom pour Git (prénom nom) : " GIT_NOM; done
  until [[ ${GIT_MAIL:-} == *@*.* ]]; do read -rp "E-mail pour Git : " GIT_MAIL; done
  export HOSTNAME_NEW USERNAME_NEW GIT_NOM GIT_MAIL

  # --- Récapitulatif --------------------------------------------------------------
  local ram cpu sb
  ram=$(( ( $(awk '/MemTotal/ {print $2}' /proc/meminfo) + 1048575 ) / 1048576 ))
  cpu=$(grep -q GenuineIntel /proc/cpuinfo && echo Intel || echo AMD)
  if setup_mode; then sb="Setup Mode : clés installées pendant l'installation"
  else sb="PAS en Setup Mode : à faire après (passage par le BIOS)"; fi
  titre "Récapitulatif"
  echo "  Disque         : $DISK (sera ENTIÈREMENT effacé)"
  echo "  Poste          : $HOSTNAME_NEW    utilisateur : $USERNAME_NEW"
  echo "  Processeur     : $cpu    RAM : ${ram} Go -> swap $(( ram + 4 )) Go (hibernation)"
  echo "  Secure Boot    : $sb"
  echo "  Git            : $GIT_NOM <$GIT_MAIL>"
  if ! setup_mode; then
    echo
    echo "  Conseil : pour activer Secure Boot dès maintenant, redémarre dans le BIOS,"
    echo "  Security > Secure Boot > « Reset to Setup Mode », puis relance ce script."
  fi
  echo
  oui "Lancer l'installation ?" || { echo "Annulé."; exit 1; }

  # 01 enchaîne 02 dans le chroot, puis rappelle ce script avec --fin-iso
  X1_COMPLET=1 bash "$DIR/01-installation-iso.sh"
}

# Appelé par 01, /mnt encore monté : Secure Boot + déclencheurs de reprise
fin_iso() {
  : "${USERNAME_NEW:?}"
  local h="/mnt/home/$USERNAME_NEW" x
  x="$h/x1-arch"
  printf 'GIT_NOM=%q\nGIT_MAIL=%q\n' "${GIT_NOM:-}" "${GIT_MAIL:-}" > "$x/$CONFIG"
  touch "$x/$MARQUEUR" "$x/$ETAT"

  if setup_mode; then
    titre "Secure Boot : enregistrement des clés (03)"
    if arch-chroot /mnt bash /root/x1-arch/03-secureboot.sh; then echo secureboot >> "$x/$ETAT"
    else echo "!! Secure Boot non configuré : ce sera reproposé au premier démarrage."; fi
  fi

  # Reprise automatique à la 1re connexion en mode texte (bash ou zsh)
  local hook='[[ -f ~/x1-arch/.installation-en-cours && -z $DISPLAY && $(tty) == /dev/tty1 ]] && ~/x1-arch/installer.sh --suite  # x1-arch-reprise'
  for f in .bash_profile .zprofile; do echo "$hook" >> "$h/$f"; done
  arch-chroot /mnt chown -R "$USERNAME_NEW:$USERNAME_NEW" "/home/$USERNAME_NEW"

  titre "Phase 1 terminée"
  if grep -qx secureboot "$x/$ETAT"; then
    echo "1. Retire la clé USB et redémarre (reboot)."
    echo "2. Entre dans le BIOS (F1 sur ThinkPad, sinon F2/Suppr) : Security > Secure Boot = ON."
    echo "   Profites-en : mot de passe superviseur BIOS, démarrage USB désactivé."
  else
    echo "1. Retire la clé USB et redémarre (reboot)."
  fi
  echo "3. Phrase de passe LUKS, puis connexion en tant que $USERNAME_NEW :"
  echo "   la suite de l'installation démarre toute seule."
}

# =============================================================================
# PHASES 2 et 3 — sur le système installé, en utilisateur normal
# =============================================================================
fait()   { grep -qx "$1" "$HOME/x1-arch/$ETAT" 2>/dev/null; }
marque() { fait "$1" || echo "$1" >> "$HOME/x1-arch/$ETAT"; }

sb_cles_installees() { sudo sbctl status --json 2>/dev/null | grep -Eq '"installed": ?true'; }
sb_actif()           { bootctl status 2>/dev/null | grep -qi 'secure boot: enabled'; }

redemarrer_bios() {
  echo
  if oui "Redémarrer maintenant directement dans le BIOS ?"; then
    systemctl reboot --firmware-setup || sudo systemctl reboot --firmware-setup
    exit 0
  fi
}

phase_suite() {
  [[ $EUID -ne 0 ]] || { echo "--suite : à lancer en utilisateur normal."; exit 1; }
  cd "$HOME/x1-arch"
  [[ -f $CONFIG ]] && source "$CONFIG"
  export GIT_NOM GIT_MAIL
  titre "Suite de l'installation"
  echo "Déjà fait : $(tr '\n' ' ' < "$ETAT" 2>/dev/null)"
  oui "Continuer maintenant ?" || { echo "D'accord : ce sera reproposé à la prochaine connexion."; exit 0; }

  # Internet (Wi-Fi non configuré au 1er démarrage)
  until ping -c1 -W3 archlinux.org &>/dev/null; do
    echo "Pas d'Internet : choisis un réseau dans l'outil qui va s'ouvrir (Échap pour quitter)."
    read -rp "Entrée pour ouvrir nmtui..." _; nmtui-connect || true
  done

  # sudo une seule fois, maintenu pendant toute la suite
  sudo -v
  ( while sleep 50; do sudo -n true 2>/dev/null; kill -0 $$ 2>/dev/null || exit; done ) >/dev/null 2>&1 &
  trap 'kill $! 2>/dev/null' EXIT

  # --- Secure Boot (03) ---------------------------------------------------------
  if ! fait secureboot; then
    titre "Secure Boot (03)"
    if sb_cles_installees; then marque secureboot
    elif sudo sbctl status --json 2>/dev/null | grep -Eq '"setup_mode": ?true'; then
      sudo bash ./03-secureboot.sh && marque secureboot
      echo; echo "Redémarre, puis BIOS > Security > Secure Boot = ON. La suite reprendra à la connexion."
      redemarrer_bios
    else
      echo "Le BIOS n'est pas en Setup Mode : impossible d'installer tes clés Secure Boot."
      echo "BIOS > Security > Secure Boot > « Reset to Setup Mode » (Secure Boot reste OFF),"
      echo "puis reconnecte-toi : la suite reprendra ici."
      redemarrer_bios
      echo "Secure Boot reporté : la suite continue sans (reproposé à chaque connexion)."
    fi
  fi

  # --- TPM + PIN, snapshots (04) : nécessite Secure Boot ACTIF ------------------
  if ! fait durcissement && fait secureboot; then
    titre "TPM2 + PIN, clé de récupération, snapshots (04)"
    if sb_actif; then
      sudo bash ./04-durcissement.sh && marque durcissement
    else
      echo "Les clés sont installées mais Secure Boot n'est pas ACTIVÉ dans le BIOS."
      echo "BIOS > Security > Secure Boot = ON, puis reconnecte-toi."
      redemarrer_bios
      echo "TPM reporté : la suite continue (reproposé à chaque connexion)."
    fi
  fi

  # --- Bureau (05) ------------------------------------------------------------------
  if ! fait bureau; then
    titre "Bureau Openbox / Archcraft (05)"
    bash ./05-archcraft.sh
    marque bureau
    # Phase 3 : terminal ouvert automatiquement à la 1re session graphique
    local as="$HOME/.config/openbox/autostart"
    if [[ -f $as ]] && ! grep -q 'x1-arch-reprise' "$as"; then
      echo '[[ -f ~/x1-arch/.installation-en-cours ]] && alacritty --title "Suite de l installation" -e ~/x1-arch/installer.sh --suite &  # x1-arch-reprise' >> "$as"
    fi
  fi

  # --- Poste de dev (08) -------------------------------------------------------------
  if ! fait dev; then
    titre "Applications, batterie, terminal, Git (08)"
    bash ./08-poste-dev.sh
    marque dev
  fi

  # --- Personnalisation (10) : nécessite la session graphique ----------------------
  if ! fait personnalisation; then
    if [[ -z ${DISPLAY:-} ]]; then
      titre "Presque fini"
      echo "Redémarre : l'écran de connexion graphique s'affiche ; connecte-toi,"
      echo "la dernière étape se lance toute seule dans un terminal."
      oui "Redémarrer maintenant ?" && sudo systemctl reboot
      exit 0
    fi
    titre "Personnalisation du bureau (10)"
    bash ./10-personnalisation.sh
    marque personnalisation
    titre "Entretien automatique (11)"
    bash ./11-entretien.sh
    titre "Stabilité (12)"
    bash ./12-stabilite.sh
    titre "Écran de connexion (13)"
    bash ./13-connexion.sh
  fi

  # --- Fin ou étapes de sécurité en attente ------------------------------------------
  local reste=()
  for e in "${ETAPES[@]}"; do fait "$e" || reste+=("$e"); done
  if (( ${#reste[@]} )); then
    titre "Installation utilisable, mais SÉCURITÉ INCOMPLÈTE"
    echo "Reste à faire : ${reste[*]}"
    echo "Ce sera reproposé à chaque connexion jusqu'à ce que ce soit fait."
    exit 0
  fi
  rm -f "$MARQUEUR"
  sed -i '/x1-arch-reprise/d' "$HOME/.bash_profile" "$HOME/.zprofile" \
    "$HOME/.config/openbox/autostart" 2>/dev/null || true
  titre "Installation complète terminée"
  read -rp "Entrée pour fermer..." _
}

case "${1:-}" in
  "")         phase_iso ;;
  --fin-iso)  fin_iso ;;
  --suite)    phase_suite ;;
  *) echo "usage : $0            (depuis l'ISO)"
     echo "        $0 --suite    (reprise sur le système installé)"; exit 1 ;;
esac
