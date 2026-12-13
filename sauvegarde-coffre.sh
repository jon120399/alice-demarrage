#!/usr/bin/env bash
# =============================================================================
# sauvegarde-coffre.sh — la « petite boîte à clés » d'Al1ce.
#
# Range dans un fichier unique et CHIFFRÉ ce que la sauvegarde d'identité ne
# contient jamais : clés d'API, jetons OAuth, comptes Google, coffre Hermes,
# session WhatsApp.
#
# Le chiffrement se fait avec une phrase de passe que Jonathan tape lui-même.
# Elle n'est jamais écrite sur le disque, jamais affichée, jamais poussée.
# Conséquence : sans cette phrase, le fichier est illisible — même pour Al1ce.
# Elle doit donc vivre HORS de la machine (papier, portefeuille, mémoire).
#
# Usage :
#   bash sauvegarde-coffre.sh              # crée, vérifie, pousse
#   bash sauvegarde-coffre.sh --sans-pousser
#   bash sauvegarde-coffre.sh --test       # dans un dossier scratch, sans push
#
# Code retour : 0 = coffre créé, déchiffré et vérifié ; 1 = échec.
# =============================================================================
set -uo pipefail

RACINE="${HERMES_HOME:-/opt/data}"
REPO="${COFFRE_REPO:-jon120399/alice-coffre}"
TRAVAIL_DEPOT="/opt/data/sauvegardes/alice-coffre"
SORTIE_LOCALE="/opt/data/sauvegardes/coffre"
POUSSER=1
TEST=0

for arg in "$@"; do
  case "$arg" in
    --sans-pousser) POUSSER=0 ;;
    --test) TEST=1; POUSSER=0 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) printf 'option inconnue : %s\n' "$arg" >&2; exit 1 ;;
  esac
done

G=$'\033[0;32m'; Y=$'\033[1;33m'; R=$'\033[0;31m'; B=$'\033[1m'; N=$'\033[0m'
[ -t 1 ] || { G=""; Y=""; R=""; B=""; N=""; }
ok()    { printf '   %s✓%s %s\n' "$G" "$N" "$1"; }
attention() { printf '   %s!%s %s\n' "$Y" "$N" "$1"; }
info()  { printf '     %s\n' "$1"; }
mourir() { printf '\n%sÉCHEC : %s%s\n' "$R" "$1" "$N" >&2; exit 1; }
etape() { printf '\n%s== %s ==%s\n' "$B" "$1" "$N"; }

command -v gpg >/dev/null || mourir "gpg absent (sudo apt install -y gnupg)"
command -v tar >/dev/null || mourir "tar absent"

[ "$TEST" = 1 ] && SORTIE_LOCALE="$(mktemp -d /tmp/coffre-test.XXXXXX)"

TMP="$(mktemp -d /tmp/coffre.XXXXXX)"
trap 'rm -rf "$TMP"; shred -u "$TMP/phrase" 2>/dev/null' EXIT

# ---------------------------------------------------------------------------
etape "1. Rassembler les clés"

# fichiers de la racine de l'identité
FICHIERS=(
  ".env"
  "auth.json"
  "google_token.json"
  "google_client_secret.json"
  "photon-sidecar.json"
  "vault/vault.json.enc"
  "vault/vault.key"
)

pris=0
for rel in "${FICHIERS[@]}"; do
  src="$RACINE/$rel"
  [ -f "$src" ] || { attention "absent, ignoré : $rel"; continue; }
  mkdir -p "$TMP/arbre/$(dirname "$rel")"
  cp -p "$src" "$TMP/arbre/$rel"
  pris=$((pris + 1))
done

# un .env par profil (les profils portent chacun leurs propres clés)
NP=0
for p in "$RACINE"/profiles/*/; do
  nom="$(basename "$p")"
  for f in ".env" "auth.json" "google_token.json" "google_client_secret.json"; do
    [ -f "$p$f" ] || continue
    mkdir -p "$TMP/arbre/profiles/$nom"
    cp -p "$p$f" "$TMP/arbre/profiles/$nom/$f"
    pris=$((pris + 1)); NP=$((NP + 1))
  done
done
ok "$pris fichiers de secrets ($NP pour les profils)"

# session WhatsApp : évite un ré-appairage par QR après un sinistre
if [ -d "$RACINE/whatsapp/session" ]; then
  mkdir -p "$TMP/arbre/whatsapp"
  cp -a "$RACINE/whatsapp/session" "$TMP/arbre/whatsapp/session"
  pris=$((pris + 1))
  ok "session WhatsApp incluse"
fi

# aucun .lock, aucun cache, rien de conversationnel
find "$TMP/arbre" -name "*.lock" -delete 2>/dev/null
chmod -R go-rwx "$TMP/arbre"
tar -czf "$TMP/coffre.tar.gz" -C "$TMP/arbre" . || mourir "archive impossible"
info "archive brute : $(du -h "$TMP/coffre.tar.gz" | cut -f1)"

# ---------------------------------------------------------------------------
etape "2. Chiffrer (phrase de passe tapée par toi)"

if [ ! -t 0 ]; then
  mourir "il faut un vrai terminal : la phrase de passe ne passe jamais par un tube"
fi

cat <<'EOF'
   Choisis une phrase de passe que tu n'utilises nulle part ailleurs
   (4 mots à toi, 20 caractères ou plus). Elle ne sera ni affichée ni
   enregistrée : note-la sur papier et garde-la HORS de l'ordinateur.
   Sans elle, ce fichier est définitivement illisible.
EOF
read -rsp "   Phrase de passe : " PHRASE; echo
[ "${#PHRASE}" -ge 12 ] || mourir "phrase trop courte (12 caractères minimum)"
read -rsp "   Encore une fois : " PHRASE2; echo
[ "$PHRASE" = "$PHRASE2" ] || mourir "les deux phrases diffèrent"
unset PHRASE2

mkdir -p "$SORTIE_LOCALE"
DATE="$(date +%Y-%m-%d)"
SORTIE="$SORTIE_LOCALE/alice-coffre-$DATE.tar.gz.gpg"

exec 3<<<"$PHRASE"
gpg --batch --yes --passphrase-fd 3 \
    --symmetric --cipher-algo AES256 \
    --s2k-digest-algo SHA512 --s2k-count 65011712 \
    --compress-algo none \
    --output "$SORTIE" "$TMP/coffre.tar.gz" 2>"$TMP/gpg.err" || { cat "$TMP/gpg.err" >&2; mourir "chiffrement impossible"; }
exec 3<&-
chmod 600 "$SORTIE"
ok "chiffré : $(basename "$SORTIE") ($(du -h "$SORTIE" | cut -f1))"

# ---------------------------------------------------------------------------
etape "3. Prouver que ça se déchiffre"

exec 3<<<"$PHRASE"
gpg --batch --yes --passphrase-fd 3 --decrypt --output "$TMP/relu.tar.gz" \
    "$SORTIE" 2>"$TMP/gpg2.err" || { cat "$TMP/gpg2.err" >&2; mourir "le fichier chiffré ne se relit pas"; }
exec 3<&-
unset PHRASE

mkdir -p "$TMP/relu"
tar -xzf "$TMP/relu.tar.gz" -C "$TMP/relu" || mourir "l'archive déchiffrée est illisible"

compte_relu=$(find "$TMP/relu" -type f ! -path "*/.git/*" | wc -l)
compte_src=$(find "$TMP/arbre" -type f | wc -l)
[ "$compte_relu" -ge "$compte_src" ] && ok "$compte_relu fichiers relus après déchiffrement (attendu : $compte_src)" \
  || mourir "le déchiffrement rend $compte_relu fichiers au lieu de $compte_src"

# les fichiers sensibles restent privés après extraction
mauvais=$(find "$TMP/relu" -type f -perm /o=rwx | wc -l)
[ "$mauvais" = 0 ] && ok "droits d'accès corrects (aucun fichier lisible par les autres)" \
  || attention "$mauvais fichier(s) trop permissif(s) — la restauration forcera 600"

EMPREINTE="$(sha256sum "$SORTIE" | cut -d' ' -f1)"
info "sha256 du coffre : $EMPREINTE"

# ---------------------------------------------------------------------------
etape "4. Mettre le coffre à l'abri"

if [ "$POUSSER" = 0 ]; then
  attention "non poussé (--test ou --sans-pousser)"
  [ "$TEST" = 1 ] && info "coffre de test : $SORTIE"
  exit 0
fi

command -v gh >/dev/null || mourir "gh absent : impossible de pousser le coffre"
gh auth status >/dev/null 2>&1 || mourir "GitHub non connecté (gh auth login)"

if [ -d "$TRAVAIL_DEPOT/.git" ]; then :; fi
mkdir -p "$TRAVAIL_DEPOT"
if [ ! -d "$TRAVAIL_DEPOT/.git" ]; then
  rm -rf "$TRAVAIL_DEPOT"
  gh repo clone "$REPO" "$TRAVAIL_DEPOT" -- -q 2>/dev/null || {
    gh repo view "$REPO" >/dev/null 2>&1 || gh repo create "$REPO" --private --description "Coffre chiffre d'Al1ce (illisible sans la phrase de passe)" >/dev/null || mourir "création du dépôt $REPO impossible"
    gh repo clone "$REPO" "$TRAVAIL_DEPOT" -- -q || mourir "clonage du dépôt coffre impossible"
  }
fi
( cd "$TRAVAIL_DEPOT" && git pull -q --ff-only 2>/dev/null )

# on ne garde que la dernière version du coffre
find "$TRAVAIL_DEPOT" -maxdepth 1 -name "alice-coffre-*.tar.gz.gpg" -delete
cp "$SORTIE" "$TRAVAIL_DEPOT/"
cat > "$TRAVAIL_DEPOT/COFFRE.md" <<EOF2
# Coffre chiffré d'Al1ce — $DATE

Fichier : \`$(basename "$SORTIE")\` — $compte_src fichiers, chiffrement GPG AES-256.
sha256 : \`$EMPREINTE\`

Contenu : clés d'API, jetons OAuth, comptes Google, coffre Hermes, session WhatsApp.

**Illisible sans la phrase de passe**, qui n'est nulle part ici : elle vit hors de
la machine. Elle a été choisie par Jonathan, jamais écrite, jamais transmise.

Restauration : \`bash installer-alice.sh --coffre <ce-fichier>\`.
EOF2
( cd "$TRAVAIL_DEPOT" && git add -A && \
  git -c user.name="Al1ce" -c user.email="jon120399@users.noreply.github.com" \
      commit -q -m "Coffre chiffre $DATE ($compte_src fichiers)" && \
  git push -q origin HEAD ) || mourir "poussée du coffre impossible"
ok "poussé sur $REPO"

# vérification distante : présence et taille du fichier
taille_distante=$(gh api "repos/$REPO/contents/$(basename "$SORTIE")" --jq '.size' 2>/dev/null || echo 0)
taille_locale=$(stat -c%s "$SORTIE")
[ "$taille_distante" = "$taille_locale" ] && ok "vérifié en ligne : $taille_distante octets" \
  || attention "taille distante ($taille_distante) ≠ locale ($taille_locale)"

etape "Terminé"
info "garde la phrase de passe hors de la machine : sans elle, ce coffre est une pierre."
