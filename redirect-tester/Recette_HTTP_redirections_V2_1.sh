#!/bin/bash
# Recette SEO — statuts HTTP + chaînes de redirection, macOS/Linux (Bash + curl).
# Version 2.1 — 18 décembre 2026.
set -u

usage() {
  cat <<'HELP'
Utilisation :
  bash Recette_HTTP_redirections_V2_1.sh liste_urls.txt [options]

Options :
  --output FICHIER.csv   Chemin du CSV (par défaut : à côté de la liste d'URL)
  --method HEAD|GET      HEAD par défaut ; GET pour confirmer les réponses
  --delay SECONDES       Pause entre TOUTES les requêtes (entier >= 1 ; défaut 1)
  --max-hops N           Nombre maximal de redirections suivies (défaut 10, 1 à 30)
  --limit N              Nombre de nouvelles URL sources (défaut 0 = toutes)
  --retries-429 N        Nombre maximal de nouvelles tentatives par saut (défaut 3, 0 à 10)
  --wait-429 SECONDES    Attente minimale initiale (défaut 60 s ; double à chaque échec)
  --max-wait-429 SEC     Durée maximale d'une attente automatique (défaut 900 s)
  --help                 Cette aide

Entrée : fichier texte UTF-8, une URL HTTP(S) absolue par ligne.
Les doublons exacts, les lignes vides et les lignes commençant par # sont ignorés.
Sortie : CSV UTF-8, séparateur virgule, une ligne par tentative d'URL source.
Le CSV inclut les URL, statuts et Location de chaque saut, le résultat final
et le motif des anomalies. Location est l'URL de redirection absolue calculée
par curl (ou l'en-tête brut si l'URL ne peut pas être résolue).
La reprise utilise le fichier .resume.txt créé à côté du CSV : ne pas le supprimer.
Le CSV de synthèse est alimenté après chaque chaîne. Le CSV _journal.csv
enregistre CHAQUE requête (y compris les redirections et tentatives 429).
Sur 429, pause globale respectant Retry-After, puis nouvelle tentative
de la même URL, avec un nombre de tentatives et une durée maximale limités.
Si les limites sont atteintes, arrêt du lot ; le fichier _cooldown.txt
conserve la date de reprise autorisée. Garder tous les fichiers de suivi.
Les autres 4xx (dont 403), 5xx et erreurs réseau terminent la chaîne ;
un 503 avec Retry-After arrête également le lot par précaution.
3 réponses 5xx ou 3 erreurs réseau consécutives arrêtent le lot par précaution.
Aucune relance illimitée ni contournement du rate limiting.
HELP
}

die() { printf 'Erreur : %s\n' "$*" >&2; exit 2; }
if [ $# -eq 0 ]; then usage; exit 2; fi
if [ "$1" = "--help" ] || [ "$1" = "-h" ]; then usage; exit 0; fi
INPUT="$1"; shift
METHOD=HEAD
DELAY=1
MAX_HOPS=10
LIMIT=0
RETRIES_429=3
WAIT_429=60
MAX_WAIT_429=900
OUTPUT=''
while [ $# -gt 0 ]; do
  case "$1" in
    --help|-h) usage; exit 0 ;;
    --method|--delay|--max-hops|--limit|--output|--retries-429|--wait-429|--max-wait-429)
      [ $# -ge 2 ] || die "Valeur manquante pour $1"
      case "$1" in
        --method) METHOD="$2" ;;
        --delay) DELAY="$2" ;;
        --max-hops) MAX_HOPS="$2" ;;
        --limit) LIMIT="$2" ;;
        --output) OUTPUT="$2" ;;
        --retries-429) RETRIES_429="$2" ;;
        --wait-429) WAIT_429="$2" ;;
        --max-wait-429) MAX_WAIT_429="$2" ;;
      esac
      shift 2 ;;
    *) die "Option inconnue : $1" ;;
  esac
done
case "$METHOD" in HEAD|GET) ;; *) die "Méthode HEAD ou GET uniquement." ;; esac
for n in "$DELAY" "$MAX_HOPS" "$LIMIT" "$RETRIES_429" "$WAIT_429" "$MAX_WAIT_429"; do
  case "$n" in ''|*[!0-9]*) die "Les valeurs numériques doivent être des entiers." ;; esac
  [ "${#n}" -le 8 ] || die "Valeur numérique trop grande."
done
# Convertir explicitement en base 10 (évite l'octal avec un zéro initial).
DELAY=$((10#$DELAY)); MAX_HOPS=$((10#$MAX_HOPS)); LIMIT=$((10#$LIMIT))
RETRIES_429=$((10#$RETRIES_429)); WAIT_429=$((10#$WAIT_429)); MAX_WAIT_429=$((10#$MAX_WAIT_429))
[ "$DELAY" -ge 1 ] || die "La pause doit être d'au moins une seconde."
[ "$MAX_HOPS" -ge 1 ] && [ "$MAX_HOPS" -le 30 ] || die "max-hops doit être compris entre 1 et 30."
[ "$RETRIES_429" -le 10 ] || die "retries-429 doit être compris entre 0 et 10."
[ "$WAIT_429" -ge 1 ] && [ "$MAX_WAIT_429" -ge "$WAIT_429" ] && [ "$MAX_WAIT_429" -le 86400 ] || die "Attentes 429 : 1 <= wait-429 <= max-wait-429 <= 86400."
[ -f "$INPUT" ] && [ -r "$INPUT" ] || die "Liste introuvable : $INPUT"
command -v curl >/dev/null 2>&1 || die "curl n'est pas disponible."
if [ -z "$OUTPUT" ]; then
  OUTPUT="${INPUT%.*}_recette_HTTP_${METHOD}_v2_1.csv"
fi
case "$OUTPUT" in *.csv|*.CSV) ;; *) die "Le fichier de sortie doit se terminer par .csv." ;; esac
[ "$OUTPUT" != "$INPUT" ] || die "Le fichier de sortie doit être différent de l'entrée."
[ -d "$(dirname "$OUTPUT")" ] || die "Dossier de sortie introuvable."
STATE="${OUTPUT}.resume.txt"
JOURNAL="${OUTPUT%.*}_journal.csv"
COOLDOWN="${OUTPUT%.*}_cooldown.txt"
LOCK="${OUTPUT}.lock"
for path in "$OUTPUT" "$STATE" "$JOURNAL" "$COOLDOWN"; do
  [ "$path" != "$INPUT" ] || die "Un fichier de sortie correspond à l'entrée."
done
mkdir "$LOCK" 2>/dev/null || die "Sortie verrouillée. Si aucun test ne tourne, supprimer le dossier $LOCK."
WORK="$(mktemp -d "${TMPDIR:-/tmp}/recette-http.XXXXXX")" || { rmdir "$LOCK"; exit 1; }
cleanup() { rm -rf "$WORK"; rm -f "${COOLDOWN}.tmp"; rmdir "$LOCK" 2>/dev/null || :; }
interrupt() { printf '\nInterruption : les chaînes terminées restent dans %s\n' "$OUTPUT"; exit 130; }
trap cleanup EXIT
trap interrupt INT TERM
HEADERS="$WORK/headers"
VISITED="$WORK/visited"
INPUT_CLEAN="$WORK/input.txt"

# Supprimer BOM UTF-8 initial, CRLF et espaces de bord, dédupliquer sans changer les URL.
LC_ALL=C awk 'NR==1 {sub(/^\357\273\277/, "")} {sub(/\r$/, ""); sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "")} length && !/^#/ && !seen[$0]++ {print}' "$INPUT" > "$INPUT_CLEAN" || die "Impossible de préparer la liste."
TOTAL="$(wc -l < "$INPUT_CLEAN" | tr -d '[:space:]')"
[ "$TOTAL" -gt 0 ] || die "Liste vide."

# CSV : guillemets doubles pour toutes les cellules ; neutraliser les
# débuts de formules éventuels provenant d'en-têtes HTTP malveillants.
csv_row() {
  local val sep=''
  for val in "$@"; do
    case "$val" in [=+@-]*|$'\t'*|$'\r'*) val="'$val" ;; esac
    val="${val//\"/\"\"}"
    printf '%s"%s"' "$sep" "$val"
    sep=','
  done
  printf '\n'
}

SLOTS=$((MAX_HOPS+1))
HEADER=( "URL source" "HTTP initial" "URL finale testee" "HTTP final" "Redirections suivies" "Resultat" "Motif" "Retry-After" "Methode" "Date test" "Nb requetes" "Nb HTTP 429" )
JOURNAL_HEADER=( "URL source" "Saut" "Tentative saut" "URL testee" "Code HTTP" "Location" "Retry-After" "Code curl" "Attente prevue (s)" "Action" "Methode" "Date requete" )
for ((i=1; i<=SLOTS; i++)); do
  HEADER+=( "URL $i" "HTTP $i" "Location $i" )
done
CONFIG="recette-http-v2.1|${METHOD}|${MAX_HOPS}"
if [ -e "$OUTPUT" ] || [ -e "$STATE" ] || [ -e "$JOURNAL" ] || [ -e "$COOLDOWN" ]; then
  [ -f "$OUTPUT" ] && [ -f "$STATE" ] && [ -f "$JOURNAL" ] || die "Sortie existante sans fichier de reprise et journal complets. Choisir --output avec un nouveau nom."
  IFS= read -r existing_header < "$OUTPUT" || die "CSV vide ou illisible."
  [ "$existing_header" = "$(csv_row "${HEADER[@]}")" ] || die "Colonnes du CSV incompatibles. Choisir --output avec un nouveau nom."
  IFS= read -r existing_journal_header < "$JOURNAL" || die "Journal vide ou illisible."
  [ "$existing_journal_header" = "$(csv_row "${JOURNAL_HEADER[@]}")" ] || die "Colonnes du journal incompatibles."
  IFS= read -r existing_config < "$STATE" || die "Fichier de reprise illisible."
  [ "$existing_config" = "$CONFIG" ] || die "Méthode ou max-hops différents de la recette précédente. Choisir --output avec un nouveau nom."
else
  csv_row "${HEADER[@]}" > "$OUTPUT" || die "Impossible de créer le CSV."
  csv_row "${JOURNAL_HEADER[@]}" > "$JOURNAL" || die "Impossible de créer le journal."
  printf '%s\n' "$CONFIG" > "$STATE" || die "Impossible de créer le fichier de reprise."
fi

# Dernière valeur de l'en-tête sur le dernier bloc HTTP (proxy / 1xx exclus).
read_header() {
  local wanted="$1"
  LC_ALL=C awk -v wanted="$wanted" '
    /^HTTP\// {value=""}
    {line=$0; sub(/\r$/, "", line); k=index(line, ":"); if(k>0 && tolower(substr(line,1,k-1))==wanted) {value=substr(line,k+1); sub(/^[ \t]+/,"",value); sub(/[ \t]+$/,"",value)}}
    END {printf "%s", value}
  ' "$HEADERS"
}

valid_url() {
  case "$1" in http://*|https://*|HTTP://*|HTTPS://*) ;; *) return 1 ;; esac
  # Ne pas accepter les identifiants intégrés, ni les caractères de contrôle.
  local authority="${1#*://}"
  authority="${authority%%[/?#]*}"
  case "$authority" in ''|*@*) return 1 ;; esac
  case "$1" in *$'\t'*|*$'\r'*|*$'\n'*) return 1 ;; esac
  return 0
}

# Retry-After est soit un nombre de secondes, soit une date HTTP GMT.
# GNU date (Linux) et BSD date (macOS) n'utilisent pas les mêmes options.
retry_after_seconds() {
  local raw="$1" epoch now
  case "$raw" in
    '') printf '0'; return 0 ;;
    *[!0-9]*) ;;
    *)
      if [ "${#raw}" -gt 10 ]; then printf '%s' -1; return 0; fi
      printf '%s' "$((10#$raw))"; return 0 ;;
  esac
  epoch="$(LC_ALL=C date -u -d "$raw" '+%s' 2>/dev/null)" ||
    epoch="$(LC_ALL=C date -u -j -f '%a, %d %b %Y %H:%M:%S GMT' "$raw" '+%s' 2>/dev/null)" ||
    { printf '0'; return 0; }
  case "$epoch" in ''|*[!0-9]*) printf '0'; return 0 ;; esac
  now="$(date '+%s')"
  if [ "$epoch" -le "$now" ]; then printf '0'; else printf '%s' "$((epoch-now))"; fi
}

retry_wait() {
  local attempt="$1" raw="$2" base="$WAIT_429" web n
  for ((n=1; n<attempt; n++)); do
    base=$((base*2))
    if [ "$base" -ge "$MAX_WAIT_429" ]; then base="$MAX_WAIT_429"; break; fi
  done
  web="$(retry_after_seconds "$raw")"
  if [ "$web" -lt 0 ]; then printf '%s' -1
  elif [ "$web" -gt "$base" ]; then printf '%s' "$web"
  else printf '%s' "$base"; fi
}

# Enregistrer l'échéance AVANT toute attente : un Ctrl+C ne doit pas
# permettre une reprise prématurée après une limitation.
record_cooldown() {
  local secs="$1" deadline
  if [ "$secs" -lt 0 ]; then deadline=manual
  else deadline=$(($(date '+%s')+secs)); fi
  printf '%s\n' "$deadline" > "${COOLDOWN}.tmp" && mv -f "${COOLDOWN}.tmp" "$COOLDOWN" || die "Impossible de sauvegarder l'attente."
}

wait_cooldown() {
  local deadline now remaining
  [ -f "$COOLDOWN" ] || return 0
  IFS= read -r deadline < "$COOLDOWN" || die "Fichier de délai de reprise illisible."
  case "$deadline" in
    manual) printf '\nReprise suspendue : délai serveur inhabituel. Consulter le gestionnaire.\n'; return 1 ;;
    ''|*[!0-9]*) die "Fichier de délai de reprise invalide." ;;
  esac
  while :; do
    now="$(date '+%s')"
    remaining=$((deadline-now))
    if [ "$remaining" -le 0 ]; then
      rm -f "$COOLDOWN" || die "Impossible de lever le délai expiré."
      return 0
    fi
    if [ "$remaining" -gt "$MAX_WAIT_429" ]; then
      printf '\nReprise suspendue : encore %s secondes avant la fin du délai serveur.\n' "$remaining"
      return 1
    fi
    printf '\n  Pause de %s seconde(s) avant la prochaine requête. Ctrl+C pour sauvegarder et interrompre.\n' "$remaining"
    sleep "$remaining" || return 1
  done
}

requests=0
processed=0
skipped=0
server_errors=0
network_errors=0
stop_batch=0
stop_reason=''
printf 'Recette HTTP : %s URL source(s) uniques | %s | délai %ss | max %s sauts\n' "$TOTAL" "$METHOD" "$DELAY" "$MAX_HOPS"
printf 'CSV : %s\n\n' "$OUTPUT"
printf 'Journal HTTP : %s\n' "$JOURNAL"
if ! wait_cooldown; then
  printf 'Aucune nouvelle requête. Conserver les fichiers et reprendre après le délai indiqué.\n'
  exit 0
fi
while IFS= read -r source || [ -n "$source" ]; do
  if grep -Fqx -- "$source" "$STATE"; then skipped=$((skipped+1)); continue; fi
  if [ "$LIMIT" -ne 0 ] && [ "$processed" -ge "$LIMIT" ]; then break; fi
  processed=$((processed+1))
  current="$source"
  code=''
  initial=''
  final_url=''
  final_code=''
  hops=0
  result=''
  reason=''
  retry=''
  completed=1
  source_requests=0
  source_429=0
  step_urls=()
  step_codes=()
  step_locations=()
  : > "$VISITED"
  printf '\n[%s/%s] %s\n' "$((processed+skipped))" "$TOTAL" "$source"

  while :; do
    # Boucle détectée AVANT de réinterroger une URL déjà visitée.
    if grep -Fqx -- "$current" "$VISITED"; then
      result='redir error'; reason='Boucle de redirection (URL deja visitee)'; break
    fi
    if ! valid_url "$current"; then
      result='redir error'; reason='URL non HTTP(S), invalide ou contenant des identifiants'; break
    fi
    printf '%s\n' "$current" >> "$VISITED"
    attempt=1
    while :; do
    if [ "$requests" -gt 0 ]; then sleep "$DELAY"; fi
    requests=$((requests+1))
    source_requests=$((source_requests+1))
    : > "$HEADERS"
    # Pas de -L : les redirections sont traitées une par une par le script.
    # %redirect_url résout les Location relatives / protocol-relative.
    if [ "$METHOD" = HEAD ]; then
      response="$(curl -q --silent --show-error --head --globoff --no-location --proto '=http,https' --disallow-username-in-url --connect-timeout 10 --max-time 25 -D "$HEADERS" -o /dev/null -w '%{http_code}\n%{redirect_url}' -- "$current")"
    else
      response="$(curl -q --silent --show-error --globoff --no-location --proto '=http,https' --disallow-username-in-url --connect-timeout 10 --max-time 25 -D "$HEADERS" -o /dev/null -w '%{http_code}\n%{redirect_url}' -- "$current")"
    fi
    rc=$?
    code="${response%%$'\n'*}"
    if [ -z "$code" ]; then code=000; fi
    next=''
    if [[ "$response" == *$'\n'* ]]; then next="${response#*$'\n'}"; fi
    raw_location="$(read_header location)"
    retry="$(read_header retry-after)"
    location="${next:-$raw_location}"
    wait_seconds=''
    action='response'
    if [ "$code" = 429 ]; then
      source_429=$((source_429+1))
      wait_seconds="$(retry_wait "$attempt" "$retry")"
      record_cooldown "$wait_seconds"
      if [ "$attempt" -le "$RETRIES_429" ] && [ "$wait_seconds" -ge 0 ] && [ "$wait_seconds" -le "$MAX_WAIT_429" ]; then
        action='retry 429'
      else
        action='stop 429'
      fi
    elif [ "$code" = 503 ] && [ -n "$retry" ]; then
      wait_seconds="$(retry_wait 1 "$retry")"
      record_cooldown "$wait_seconds"
      action='stop 503'
    elif [ "$rc" -ne 0 ]; then
      action='curl error'
    fi
    # Journal immédiat de chaque requête, avant la pause ou le prochain saut.
    csv_row "$source" "$((hops+1))" "$attempt" "$current" "$code" "$location" "$retry" "$rc" "$wait_seconds" "$action" "$METHOD" "$(date '+%Y-%m-%d %H:%M:%S %z')" >> "$JOURNAL" || die "Échec d'écriture du journal."
    printf '  %s  %s' "$code" "$current"
    if [ -n "$location" ]; then printf '  ->  %s' "$location"; fi
    printf '\n'
    if [ "$action" = 'retry 429' ]; then
      printf '  HTTP 429 : nouvelle tentative %s/%s après attente (Retry-After : %s).\n' "$attempt" "$RETRIES_429" "${retry:-non fourni}"
      if wait_cooldown; then attempt=$((attempt+1)); continue
      else action='stop 429'; fi
    fi
    # Une réponse 429 intermédiaire reste uniquement dans le journal.
    # La synthèse garde le dernier statut retenu sur ce saut.
    break
    done
    if [ -z "$initial" ]; then initial="$code"; fi
    final_url="$current"
    final_code="$code"
    step_urls+=( "$current" )
    step_codes+=( "$code" )
    step_locations+=( "$location" )
    # 429 non résolu ou 503 avec Retry-After : suspension de tout le lot.
    # Les autres 4xx, y compris 403, ne terminent que la chaîne.
    if [ "$code" = 429 ] || { [ "$code" = 503 ] && [ -n "$retry" ]; }; then
      case "$code" in 429) result='4xx' ;; *) result='5xx' ;; esac
      reason='Limitation persistante ou attente serveur : lot suspendu'
      completed=0; stop_batch=1
      stop_reason="HTTP $code (Retry-After : ${retry:-non fourni}). Délai de reprise enregistré ; attendre avant de relancer."
      break
    fi
    if [ "$rc" -ne 0 ]; then
      result='redir error'; reason="Echec curl $rc"; completed=0
      break
    fi
    case "$code" in
      2[0-9][0-9]) result='2xx'; break ;;
      4[0-9][0-9]) result='4xx'; break ;;
      5[0-9][0-9]) result='5xx'; break ;;
      3[0-9][0-9])
        if [ -z "$next" ]; then
          result='redir error'; reason='HTTP 3xx sans Location exploitable'; break
        fi
        if ! valid_url "$next"; then
          result='redir error'; reason='URL de redirection invalide ou protocole non HTTP(S)'; break
        fi
        if grep -Fqx -- "$next" "$VISITED"; then
          result='redir error'; reason='Boucle de redirection (URL deja visitee)'; break
        fi
        if [ "$hops" -ge "$MAX_HOPS" ]; then
          result='redir error'; reason="Maximum de $MAX_HOPS redirections atteint"; break
        fi
        hops=$((hops+1)); current="$next" ;;
      *) result='redir error'; reason='Statut HTTP absent ou inattendu'; completed=0; break ;;
    esac
  done

  # Une ligne par source et des champs vides pour les sauts inutilisés.
  ROW=( "$source" "$initial" "$final_url" "$final_code" "$hops" "$result" "$reason" "$retry" "$METHOD" "$(date '+%Y-%m-%d %H:%M:%S %z')" "$source_requests" "$source_429" )
  for ((i=0; i<SLOTS; i++)); do
    ROW+=( "${step_urls[i]-}" "${step_codes[i]-}" "${step_locations[i]-}" )
  done
  csv_row "${ROW[@]}" >> "$OUTPUT" || die "Échec d'écriture du CSV."
  if [ "$completed" -eq 1 ]; then
    printf '%s\n' "$source" >> "$STATE" || die "Échec d'écriture de la reprise."
  fi
  printf '  => %s | HTTP final %s | %s redirection(s) suivie(s)%s\n' "$result" "${final_code:-n/a}" "$hops" "${reason:+ | $reason}"
  if [[ "$final_code" == 5?? ]]; then server_errors=$((server_errors+1)); else server_errors=0; fi
  if [ "$completed" -eq 0 ] && [ "$result" = 'redir error' ]; then network_errors=$((network_errors+1)); else network_errors=0; fi
  if [ "$stop_batch" -eq 0 ] && [ "$server_errors" -ge 3 ]; then stop_batch=1; stop_reason='Trois réponses 5xx consécutives. Vérifier la disponibilité du site.'; fi
  if [ "$stop_batch" -eq 0 ] && [ "$network_errors" -ge 3 ]; then stop_batch=1; stop_reason='Trois erreurs réseau consécutives. Vérifier la connexion.'; fi
  if [ "$stop_batch" -eq 1 ]; then printf '\nARRET : %s\n' "$stop_reason"; break; fi
done < "$INPUT_CLEAN"

printf '\nBilan : %s nouvelle(s) source(s), %s deja traitée(s) rencontrée(s), %s requête(s) HTTP.\n' "$processed" "$skipped" "$requests"
printf 'CSV : %s\n' "$OUTPUT"
printf 'Journal : %s\n' "$JOURNAL"
printf 'Reprise : relancer la même commande (conserver le CSV, le journal, %s et le délai de reprise éventuel).\n' "$STATE"
