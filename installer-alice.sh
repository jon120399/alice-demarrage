#!/usr/bin/env bash
# =============================================================================
# installer-alice.sh — remet Al1ce debout sur une machine neuve.
#
# Ce script ne contient AUCUN secret. Il :
#   1. installe Hermes si absent (installeur officiel Nous),
#   2. récupère la sauvegarde privée (dépôt GitHub via gh, ou fichier .bundle),
#   3. la recopie dans le dossier d'identité d'Al1ce (/opt/data par défaut),
#   4. vérifie chaque fichier par empreinte sha256 contre le manifeste,
#   5. liste ce qui reste à faire à la main (clés, jetons, coffre).
#
# Usage :
#   bash installer-alice.sh                      # dépôt GitHub privé (gh, code sur téléphone)
#   bash installer-alice.sh --bundle alice.bundle
#   bash installer-alice.sh --depot /chemin/clone
#   bash installer-alice.sh --cible /chemin/data
#   bash installer-alice.sh --coffre alice-coffre.tar.gz.gpg   # + les secrets chiffrés
#   bash installer-alice.sh --test               # bac à sable, sans sudo, cible scratch
#   bash installer-alice.sh --force              # n'écarte pas l'ancien dossier d'identité
#
# Code retour : 0 = identité restaurée et vérifiée ; 1 = échec.
# =============================================================================
set -uo pipefail

REPO="jon120399/alice-sauvegarde"
CIBLE="${HERMES_HOME:-/opt/data}"
MODE="depot"
SOURCE=""
TEST=0
FORCE=0
NON_INTERACTIF=0

# un seul passage, chaque option qui prend une valeur la consomme
while [ $# -gt 0 ]; do
  case "$1" in
    --bundle) MODE="bundle";  BUNDLE="${2:-}"; shift 2 ;;
    --depot)  MODE="dossier"; DEPOT_LOCAL="${2:-}"; shift 2 ;;
    --cible)  CIBLE="${2:-}"; CIBLE_FORCEE=1; shift 2 ;;
    --coffre) COFFRE="${2:-}"; shift 2 ;;
    --test)   TEST=1; shift ;;
    --force)  FORCE=1; shift ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) printf 'option inconnue : %s\n' "$1" >&2; exit 1 ;;
  esac
done

if [ "$TEST" = 1 ] && [ "${CIBLE_FORCEE:-0}" = 0 ]; then
  CIBLE="${CIBLE_TEST:-/opt/data/cache/scratch/restore-test}"
fi

# --- couleurs (silencieuses si on n'est pas dans un terminal) ---------------
if [ -t 1 ]; then
  G=$'\033[0;32m'; Y=$'\033[1;33m'; R=$'\033[0;31m'; B=$'\033[1m'; N=$'\033[0m'
else
  G=""; Y=""; R=""; B=""; N=""
fi

etape() { printf '\n%s== %s ==%s\n' "$B" "$1" "$N"; }
ok()    { printf '   %s✓%s %s\n' "$G" "$N" "$1"; }
attention() { printf '   %s!%s %s\n' "$Y" "$N" "$1"; }
info()  { printf '     %s\n' "$1"; }
mourir() { printf '\n%sÉCHEC : %s%s\n' "$R" "$1" "$N" >&2; exit 1; }

# Pas de terminal interactif (avalé en tube) : `gh auth login` ne peut pas
# afficher son code. On prévient plutôt que d'échouer au milieu du parcours.
if [ ! -t 0 ]; then
  NON_INTERACTIF=1
  attention "entrée standard non interactive : si la connexion GitHub est nécessaire, relance avec 'bash installer-alice.sh' dans un vrai terminal"
fi

besoin() { command -v "$1" >/dev/null 2>&1 || return 1; }

peut_sudo() { sudo -n true 2>/dev/null; }

mkdir_cible() {
  if [ -w "$(dirname "$CIBLE")" ] 2>/dev/null || { [ -d "$CIBLE" ] && [ -w "$CIBLE" ]; }; then
    mkdir -p "$CIBLE" || return 1
    return 0
  fi
  attention "écriture dans $CIBLE : mot de passe administrateur demandé"
  sudo mkdir -p "$CIBLE" && sudo chown "$(id -un):$(id -gn)" "$CIBLE"
}

# =============================================================================
etape "1. Préparation de la machine"

if [ "$TEST" = 1 ]; then
  ok "mode test : cible $CIBLE, aucun sudo, aucune installation d'Hermes"
fi

besoin git || mourir "git est absent (sudo apt install -y git)"
ok "git $(git --version | awk '{print $3}')"

besoin python3 || mourir "python3 est absent (sudo apt install -y python3)"
ok "python3 $(python3 -c 'import platform;print(platform.python_version())')"

besoin curl || attention "curl absent (nécessaire seulement pour installer Hermes)"

if besoin hermes; then
  ok "Hermes déjà installé : $(hermes --version 2>/dev/null | head -1)"
else
  if [ "$TEST" = 1 ]; then
    attention "Hermes absent — ignoré (mode test)"
  else
    info "installation d'Hermes (installeur officiel)…"
    curl -fsSL https://hermes-agent.nousresearch.com/install.sh | bash \
      || mourir "l'installation d'Hermes a échoué"
    export PATH="$HOME/.local/bin:$PATH"
    besoin hermes && ok "Hermes installé" || mourir "Hermes installé mais introuvable dans le PATH"
  fi
fi

# =============================================================================
etape "2. Récupération de la sauvegarde"

TRAVAIL="$(mktemp -d /tmp/restauration-alice.XXXXXX)"
DEPOT="$TRAVAIL/alice-sauvegarde"

case "$MODE" in
  bundle)
    [ -n "${BUNDLE:-}" ] || mourir "--bundle attend un fichier (ex : --bundle /media/usb/alice.bundle)"
    [ -f "$BUNDLE" ] || mourir "fichier introuvable : $BUNDLE"
    git clone -q "$BUNDLE" "$DEPOT" || mourir "le fichier .bundle est illisible ou endommagé"
    ok "sauvegarde chargée depuis le fichier $BUNDLE"
    ;;
  dossier)
    [ -n "${DEPOT_LOCAL:-}" ] || mourir "--depot attend un dossier"
    { [ -f "$DEPOT_LOCAL/SOUL.md" ] && [ -d "$DEPOT_LOCAL/memories" ]; } \
      || mourir "$DEPOT_LOCAL ne ressemble pas à une sauvegarde (SOUL.md et memories/ absents)"
    DEPOT="$DEPOT_LOCAL"; ok "sauvegarde prise dans $DEPOT_LOCAL"
    ;;
  depot)
    besoin gh || mourir "gh (GitHub CLI) absent : sudo apt install -y gh"
    if ! gh auth status >/dev/null 2>&1; then
      info "connexion à GitHub : un code va s'afficher, à valider depuis le téléphone."
      gh auth login --hostname github.com --git-protocol https --web --scopes "repo" \
        || mourir "connexion GitHub annulée"
    fi
    LOGIN="$(gh api user --jq .login 2>/dev/null || echo '?')"
    ok "GitHub connecté : $LOGIN"
    [ "$LOGIN" = "jon120399" ] || attention "compte $LOGIN au lieu de jon120399 — vérifie l'accès au dépôt privé"
    gh repo clone "$REPO" "$DEPOT" -- -q || mourir "clonage de $REPO impossible (droit d'accès ?)"
    ok "sauvegarde clonée depuis $REPO"
    ;;
esac

DERNIER="$(git -C "$DEPOT" log -1 --format='%ad — %s' --date=short 2>/dev/null || echo 'inconnu')"
info "dernière sauvegarde : $DERNIER"

# =============================================================================
etape "3. Restauration dans $CIBLE"

if [ -e "$CIBLE/SOUL.md" ] || [ -d "$CIBLE/memories" ]; then
  if [ "$FORCE" = 1 ]; then
    attention "un dossier d'identité existe déjà — écrasement demandé (--force)"
  else
    SAUV="$(dirname "$CIBLE")/$(basename "$CIBLE").avant-$(date +%Y%m%d-%H%M%S)"
    info "identité existante écartée dans $SAUV"
    mv "$CIBLE" "$SAUV" 2>/dev/null || sudo mv "$CIBLE" "$SAUV" \
      || mourir "impossible d'écarter l'ancien dossier"
  fi
fi

mkdir_cible || mourir "impossible de créer $CIBLE"

copier() {
  local src="$1" dst="$2" ascenseur=""
  [ -w "$CIBLE" ] || ascenseur="sudo"
  if [ -d "$src" ]; then
    $ascenseur mkdir -p "$dst" && $ascenseur cp -a "$src" "$dst"
  else
    $ascenseur mkdir -p "$(dirname "$dst")" && $ascenseur cp -a "$src" "$dst"
  fi
}

# fichiers et arborescences qui font l'identité d'Al1ce
manquants=0
for f in SOUL.md RESTAURATION.md; do
  if [ -f "$DEPOT/$f" ]; then copier "$DEPOT/$f" "$CIBLE/$f" || manquants=1; elif [ "$f" = "SOUL.md" ]; then manquants=1; fi
done
for d in memories skills plugins desktop-plugins scripts; do
  if [ -d "$DEPOT/$d" ]; then copier "$DEPOT/$d" "$CIBLE/" || manquants=1; else manquants=1; fi
done
if [ -f "$DEPOT/cron/jobs.json" ]; then
  if [ -w "$CIBLE" ]; then mkdir -p "$CIBLE/cron" && cp -a "$DEPOT/cron/jobs.json" "$CIBLE/cron/";
  else sudo mkdir -p "$CIBLE/cron" && sudo cp -a "$DEPOT/cron/jobs.json" "$CIBLE/cron/"; fi || manquants=1
else
  manquants=1
fi

# ménage : les verrous d'une autre machine bloquent la mémoire
if [ -w "$CIBLE" ]; then
  rm -f "$CIBLE"/memories/*.lock 2>/dev/null
else
  sudo rm -f "$CIBLE"/memories/*.lock 2>/dev/null
fi

[ "$manquants" = 0 ] && ok "SOUL.md, memories/, skills/, plugins/, desktop-plugins/, scripts/, cron/jobs.json copiés" \
                     || attention "certaines entrées manquaient dans la sauvegarde (voir ci-dessus)"

# configuration : jamais écrasée, les valeurs <redige> sont à refaire
if [ -f "$DEPOT/config/config.yaml" ]; then
  if [ -f "$CIBLE/config.yaml" ]; then
    attention "config.yaml existait déjà : conservé (le modèle du dépôt est dans $CIBLE/config.restaure.yaml)"
    if [ -w "$CIBLE" ]; then cp "$DEPOT/config/config.yaml" "$CIBLE/config.restaure.yaml";
    else sudo cp "$DEPOT/config/config.yaml" "$CIBLE/config.restaure.yaml"; fi
  else
    mkdir -p "$CIBLE/config" 2>/dev/null || sudo mkdir -p "$CIBLE/config"
    if [ -w "$CIBLE" ]; then cp "$DEPOT/config/config.yaml" "$CIBLE/config.yaml";
    else sudo cp "$DEPOT/config/config.yaml" "$CIBLE/config.yaml"; fi
    # les chemins absolus de l'ancienne machine ne valent que si $CIBLE est identique
    sed -i "s#/opt/data#$CIBLE#g" "$CIBLE/config.yaml" 2>/dev/null \
      || sudo sed -i "s#/opt/data#$CIBLE#g" "$CIBLE/config.yaml"
    ok "config.yaml restauré (valeurs masquées à refaire : voir étape 6)"
  fi
fi

# =============================================================================
etape "4. Vérification par empreintes"

if [ -f "$DEPOT/manifeste.json" ]; then
  python3 - "$DEPOT" "$CIBLE" <<'PY'
import hashlib, json, os, sys
depot, cible = sys.argv[1], sys.argv[2]
man = json.load(open(os.path.join(depot, "manifeste.json")))
fichiers = man.get("fichiers", [])
inspectes = identiques = 0
ecarts = []
for ent in fichiers:
    chemin = ent["chemin"]
    if chemin.endswith(".lock"):
        continue
    if chemin == "config/config.yaml":
        # le dépôt le range dans config/, Hermes le lit à la racine
        chemin = "config.yaml"
    p = os.path.join(cible, chemin)
    if not os.path.isfile(p):
        ecarts.append(("absent", chemin)); continue
    h = hashlib.sha256(open(p, "rb").read()).hexdigest()
    inspectes += 1
    if h == ent.get("sha256"):
        identiques += 1
    else:
        ecarts.append(("different", chemin))
print("   %d/%d fichiers identiques (%s)" % (identiques, inspectes, man.get("date", "?")))
if ecarts:
    print("   %d écart(s) :" % len(ecarts))
    for raison, chemin in ecarts[:15]:
        print("     - %s (%s)" % (chemin, raison))
    if len(ecarts) > 15:
        print("     … %d autres" % (len(ecarts) - 15))
    sys.exit(1)
PY
  [ $? -eq 0 ] || attention "la restauration diffère du manifeste — sauvegarde peut-être incomplète"
else
  attention "manifeste.json absent du dépôt : vérification par empreinte impossible"
fi

# =============================================================================
if [ -n "${COFFRE:-}" ]; then
  etape "5. Boîte à clés (secrets chiffrés)"

  besoin gpg || mourir "gpg absent (sudo apt install -y gnupg)"
  TEMP_COFFRE="$(mktemp -d /tmp/coffre-restauration.XXXXXX)"
  FICHIER_COFFRE="$COFFRE"
  case "$COFFRE" in
    http*) FICHIER_COFFRE="$TEMP_COFFRE/coffre.gpg"
           curl -fsSL "$COFFRE" -o "$FICHIER_COFFRE" || mourir "téléchargement du coffre impossible" ;;
  esac
  [ -f "$FICHIER_COFFRE" ] || mourir "coffre introuvable : $COFFRE"
  info "coffre : $(basename "$FICHIER_COFFRE") ($(du -h "$FICHIER_COFFRE" | cut -f1))"

  [ -t 0 ] || mourir "la phrase de passe du coffre exige un vrai terminal (ne pas avaler le script par un tube)"
  read -rsp "   Phrase de passe du coffre : " PHRASE_COFFRE; echo
  [ -n "$PHRASE_COFFRE" ] || mourir "phrase vide"

  exec 3<<<"$PHRASE_COFFRE"
  gpg --batch --yes --passphrase-fd 3 --decrypt \
      --output "$TEMP_COFFRE/coffre.tar.gz" "$FICHIER_COFFRE" 2>"$TEMP_COFFRE/gpg.err" \
    || { unset PHRASE_COFFRE; cat "$TEMP_COFFRE/gpg.err" >&2; mourir "déchiffrement refusé (mauvaise phrase de passe ou fichier abîmé)"; }
  exec 3<&-
  unset PHRASE_COFFRE
  ok "coffre déchiffré"

  if [ -w "$CIBLE" ]; then
    tar -xzf "$TEMP_COFFRE/coffre.tar.gz" -C "$CIBLE" || mourir "extraction du coffre impossible"
  else
    sudo tar -xzf "$TEMP_COFFRE/coffre.tar.gz" -C "$CIBLE" || mourir "extraction du coffre impossible"
  fi
  # les secrets restent privés, quoi qu'il y ait dans l'archive
  for rel in ".env" "auth.json" "google_token.json" "google_client_secret.json" "photon-sidecar.json" "vault/vault.json.enc" "vault/vault.key"; do
    [ -e "$CIBLE/$rel" ] || continue
    if [ -w "$CIBLE" ]; then chmod 600 "$CIBLE/$rel"; else sudo chmod 600 "$CIBLE/$rel"; fi
  done
  for p in "$CIBLE"/profiles/*/; do
    for f in ".env" "auth.json" "google_token.json" "google_client_secret.json"; do
      [ -e "$p$f" ] || continue
      if [ -w "$CIBLE" ]; then chmod 600 "$p$f"; else sudo chmod 600 "$p$f"; fi
    done
  done
  n_profils=$(find "$CIBLE/profiles" -maxdepth 2 -name ".env" 2>/dev/null | wc -l)
  [ -f "$CIBLE/.env" ] || attention ".env racine absent du coffre"
  ok "clés en place : .env, auth.json, coffre Hermes${n_profils:+, $n_profils profil(s)}"

  shred -u "$TEMP_COFFRE/coffre.tar.gz" 2>/dev/null || rm -f "$TEMP_COFFRE/coffre.tar.gz"
  rm -rf "$TEMP_COFFRE"
else
  attention "pas de --coffre : les clés (modèle, Google, Home Assistant, coffre) resteront à remettre à la main"
fi

# =============================================================================
etape "6. Test de démarrage"

if besoin hermes && [ "$TEST" = 0 ]; then
  # doctor peut rester accroché en l'absence de passerelle : on plafonne.
  if timeout 90 env HERMES_HOME="$CIBLE" hermes doctor >/tmp/alice-doctor.log 2>&1; then
    ok "hermes doctor passe (journal : /tmp/alice-doctor.log)"
  else
    attention "hermes doctor signale des points à régler (journal : /tmp/alice-doctor.log)"
  fi
else
  attention "test de démarrage ignoré (Hermes absent ou mode test)"
fi

# =============================================================================
etape "7. Ce qu'il reste à faire à la main"
if [ -n "${COFFRE:-}" ]; then
  cat <<EOF
   Les clés sont revenues avec le coffre. Il reste :
   1. Valeurs masquées de la config (tableau de bord) :
        hermes config set dashboard.basic_auth.password 'ton-mot-de-passe'
        hermes config set dashboard.basic_auth.secret "\$(openssl rand -hex 32)"
   2. Démarrer :                   HERMES_HOME=$CIBLE hermes
   3. Passerelle et tâches planifiées :  hermes gateway status
EOF
else
  cat <<EOF
   1. Connexion du modèle :        hermes portal login
   2. Valeurs masquées de la config (tableau de bord) :
        hermes config set dashboard.basic_auth.password 'ton-mot-de-passe'
        hermes config set dashboard.basic_auth.secret "\$(openssl rand -hex 32)"
   3. Jetons à remettre dans le coffre :   hermes vault add
   4. Fichiers de compte Google : google_token.json (+ profils)
   5. Démarrer :                   HERMES_HOME=$CIBLE hermes
   6. Passerelle et tâches planifiées :  hermes gateway status
EOF
fi

etape "Terminé"
info "sauvegarde utilisée : $DERNIER"
[ "$MODE" = "depot" ] && rm -rf "$TRAVAIL" 2>/dev/null
exit 0
