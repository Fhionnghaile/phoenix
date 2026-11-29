#!/usr/bin/env bash
# phoenix drill 3: drill 1b (FULL recovery of the Derry platform, code AND data, from the off-site
# backups) plus a SIGNED integrity check BEFORE anything is restored. The backup's manifest (sha256 of
# every code file and of the encrypted database dump) must match one sealed by seal-backup.sh when the
# backup was taken: Ed25519 signature, Merkle consistency and inclusion proofs (tools/manifest_log.py).
# If it doesn't, the drill stops: a tampered or swapped backup is never restored.
#   code : private repo derry-platform-live (nightly, 03:17)
#   data : private repo derry-db-backup (nightly, 03:47), each dump gpg-encrypted to a key that
#          exists only on P's PC. gpg asks P for the passphrase; nobody else ever sees it.
# Restores both into a SEALED sandbox (a Docker network with no internet and no published ports,
# WordPress cron off, site URLs pinned to the sandbox), so the restored copy can never email users,
# call payment providers or be reached from outside. The decrypted SQL is streamed straight into the
# database and never written to disk. Results record counts only, never rows or personal data.
# Measures RTO (start -> all checks pass) and RPO (age of the newest code and database backups).
# Usage (Git Bash, Docker running):
#   bash drill-derry-full-3.sh [path-to-derry-platform-live] [path-to-derry-db-backup]
# Needs: python with 'cryptography', and the backup sealed first (bash seal-backup.sh).
set -u
export MSYS_NO_PATHCONV=1 LC_ALL=C
CODE="${1:-$HOME/Downloads/derry-platform-live}"; DBR="${2:-$HOME/Downloads/derry-db-backup}"
command -v cygpath >/dev/null && { CODE="$(cygpath -m "$CODE")"; DBR="$(cygpath -m "$DBR")"; }   # Windows git needs C:/ paths
HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="$HERE/results"; mkdir -p "$OUT"
STAMP=$(date -u +%Y%m%dT%H%M%SZ); LOG="$OUT/drill3-$STAMP.md"; NET="phoenixfull-$RANDOM"; DB="$NET-db"; WP="$NET-wp"
win(){ if command -v cygpath >/dev/null; then cygpath -w "$1"; else echo "$1"; fi; }
say(){ echo "$*" | tee -a "$LOG"; }
q(){ docker exec "$DB" mariadb -h127.0.0.1 -uroot -pdrill-only -N -e "$1" wp 2>/dev/null | tr -d '\r'; }
cleanup(){ docker rm -f -v "$WP" "$DB" >/dev/null 2>&1; docker network rm "$NET" >/dev/null 2>&1; }
trap cleanup EXIT
[ -d "$CODE/.git" ] || { echo "code backup clone not found at $CODE"; exit 2; }
[ -d "$DBR/.git" ]  || { echo "database backup clone not found at $DBR (gh repo clone Fhionnghaile/derry-db-backup)"; exit 2; }

T0=$(date +%s)
say "# phoenix drill 3: signed-manifest check, then FULL restore, code + database ($STAMP)"
git -C "$CODE" pull -q --ff-only 2>/dev/null || say "- Note: could not refresh the code backup from GitHub; using the local copy"
# derry-db-backup history is rewritten nightly by design, so reset to GitHub rather than merge
{ git -C "$DBR" fetch -q && git -C "$DBR" reset -q --hard origin/main; } 2>/dev/null || say "- Note: could not refresh the database backup from GitHub; using the local copy"
DUMP=$(ls "$DBR"/db/derry-*.sql.gz.gpg 2>/dev/null | sort | tail -1)
[ -n "$DUMP" ] || { say "- **RESULT: NOT RECOVERED**: no database dump found"; exit 1; }
DN=$(basename "$DUMP"); DTS=$(echo "$DN" | sed -E 's/derry-([0-9]{4})([0-9]{2})([0-9]{2})T([0-9]{2})([0-9]{2})Z.*/\1-\2-\3 \4:\5/')
DB_AGE=$(( (T0 - $(date -u -d "$DTS" +%s)) / 60 )); CODE_AGE=$(( (T0 - $(git -C "$CODE" log -1 --format=%ct)) / 60 ))
say "- Code backup: $(git -C "$CODE" log -1 --format='%h %cI'); RPO $((CODE_AGE/60)) h $((CODE_AGE%60)) min"
say "- Database backup: $DN; RPO $((DB_AGE/60)) h $((DB_AGE%60)) min"

# 1. Integrity manifest from the backup, checked against the signed log BEFORE any restore
PY=""; for c in python py python3; do command -v "$c" >/dev/null && "$c" -c "import cryptography" >/dev/null 2>&1 && { PY=$(command -v "$c"); break; }; done
[ -n "$PY" ] || { say "- **RESULT: NOT RUN**: no python with the cryptography package (python -m pip install cryptography)"; exit 2; }
bash "$HERE/tools/build-manifest.sh" "$CODE" "$DBR" > "$OUT/manifest-expected-$STAMP.txt" || { say "- **RESULT: NOT RECOVERED**: could not build the backup manifest"; exit 1; }
wm(){ if command -v cygpath >/dev/null; then cygpath -m "$1"; else echo "$1"; fi; }   # Windows python needs C:/ paths (MSYS_NO_PATHCONV is on)
V=$("$PY" "$(wm "$HERE/tools/manifest_log.py")" verify "$(wm "$OUT/manifest-expected-$STAMP.txt")" --log "$(wm "$HERE/manifest-log")" --pub "$(wm "$HERE/keys/manifest-signing.pub")" 2>&1); VRC=$?
say "- Signed manifest check: $V"
case "$V" in
  VERIFIED:*) [ $VRC = 0 ] || { say "- **RESULT: NOT RUN**: the verifier gave an inconsistent answer"; exit 2; } ;;
  REJECTED:*) say "- **RESULT: NOT RESTORED (by design)**: the backup does not match a signed manifest, so nothing was restored"; exit 1 ;;
  *) say "- **RESULT: NOT RUN**: the signed check itself could not run (see above); nothing was restored"; exit 2 ;;
esac
T_VERIFY=$(( $(date +%s) - T0 ))
grep -v "  db/" "$OUT/manifest-expected-$STAMP.txt" > "$OUT/manifest-expected-code-$STAMP.txt"   # restored-code comparison below

# 2. Sealed sandbox: internal network = no internet, no published ports
docker network create --internal "$NET" >/dev/null
docker run -d --name "$DB" --network "$NET" -e MARIADB_ROOT_PASSWORD=drill-only -e MARIADB_DATABASE=wp mariadb:11 >/dev/null
# Ready = accepts a TCP query. (During first start MariaDB runs a socket-only init server, then
# restarts; a socket ping can succeed just before that restart, which broke the first run of this drill.)
DB_READY=0
for _ in $(seq 1 90); do docker exec "$DB" mariadb -h127.0.0.1 -uroot -pdrill-only -e "SELECT 1" wp >/dev/null 2>&1 && { DB_READY=1; break; }; sleep 2; done
[ $DB_READY = 1 ] || { say "- **RESULT: NOT RECOVERED**: the sandbox database did not start"; exit 1; }

# 3. Decrypt -> decompress -> import, streamed (the plaintext never touches the disk)
say "- Decrypting and importing (gpg asks for the passphrase now)..."
gpg --quiet --decrypt "$DUMP" | gunzip | docker exec -i "$DB" mariadb -h127.0.0.1 -uroot -pdrill-only wp
RC=("${PIPESTATUS[@]}"); IMPORT_OK=1; [ "${RC[*]}" = "0 0 0" ] || IMPORT_OK=0
say "- Import: gpg ${RC[0]}, gunzip ${RC[1]}, mariadb ${RC[2]} ($([ $IMPORT_OK = 1 ] && echo ok || echo FAILED))"
[ $IMPORT_OK = 1 ] || { say "- **RESULT: NOT RECOVERED**: the database import failed (stopped here; nothing else is meaningful)"; exit 1; }
PREFIX=$(q "SELECT table_name FROM information_schema.tables WHERE table_schema='wp' AND table_name LIKE '%\\_options' ORDER BY table_name LIMIT 1"); PREFIX="${PREFIX%options}"
TABLES=$(q "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='wp'")
PUB=$(q "SELECT COUNT(*) FROM ${PREFIX}posts WHERE post_status='publish' AND post_type IN ('page','post')")
USERS=$(q "SELECT COUNT(*) FROM ${PREFIX}users"); MEDIA=$(q "SELECT COUNT(*) FROM ${PREFIX}posts WHERE post_type='attachment'")
STY=$(q "SELECT option_value FROM ${PREFIX}options WHERE option_name='stylesheet'")
say "- Restored data (counts only): ${TABLES:-0} tables, ${PUB:-0} published pages/posts, ${USERS:-0} user accounts, ${MEDIA:-0} media items; table prefix '${PREFIX}'"

# 4. WordPress from the restored code, pointed at the restored data; cron off; URLs pinned to the sandbox
docker run -d --name "$WP" --network "$NET" -e WORDPRESS_DB_HOST="$DB" -e WORDPRESS_DB_USER=root \
  -e WORDPRESS_DB_PASSWORD=drill-only -e WORDPRESS_DB_NAME=wp -e WORDPRESS_TABLE_PREFIX="$PREFIX" \
  -e WORDPRESS_CONFIG_EXTRA="define('WP_HOME','http://localhost'); define('WP_SITEURL','http://localhost'); define('DISABLE_WP_CRON', true);" \
  wordpress:php8.3-apache >/dev/null
for _ in $(seq 1 60); do docker exec "$WP" test -f /var/www/html/wp-settings.php 2>/dev/null && break; sleep 2; done
docker cp "$(win "$CODE/derry-training-prestige")" "$WP":/var/www/html/wp-content/themes/derry-training-prestige >/dev/null
[ -d "$CODE/mu-plugins" ] && docker cp "$(win "$CODE/mu-plugins")" "$WP":/var/www/html/wp-content/mu-plugins >/dev/null
docker cp "$(win "$CODE/app")" "$WP":/var/www/html/app >/dev/null
docker exec "$WP" sh -c 'cd /var/www/html/wp-content/themes && find derry-training-prestige -type f -exec sha256sum {} +; cd /var/www/html && find app -type f -exec sha256sum {} +' | sort -k2 > "$OUT/manifest-restored-$STAMP.txt"
MISS=$(join -1 2 -2 2 -v1 "$OUT/manifest-expected-code-$STAMP.txt" "$OUT/manifest-restored-$STAMP.txt" | wc -l)
DIFF=$(join -1 2 -2 2 "$OUT/manifest-expected-code-$STAMP.txt" "$OUT/manifest-restored-$STAMP.txt" | awk '$2!=$3' | wc -l)
say "- Code integrity: missing $MISS, altered $DIFF (of $(wc -l < "$OUT/manifest-expected-code-$STAMP.txt"))"
THEME_OK=0; [ -n "$STY" ] && docker exec "$WP" test -f "/var/www/html/wp-content/themes/$STY/style.css" && THEME_OK=1
say "- Active theme in the restored database: '${STY}'; present in the restored code: $([ $THEME_OK = 1 ] && echo yes || echo NO)"
[ "${MEDIA:-0}" -gt 0 ] && say "- Finding: the database references ${MEDIA} media items; uploaded media files are NOT in the code backup, so images will be missing after a real restore"

# 5. Health and content checks, from inside the sandbox (nothing is exposed)
HC=""
for _ in $(seq 1 36); do
  HC=$(docker exec "$WP" php -r '
    $o = [];
    foreach (["home" => "/", "rest" => "/wp-json/", "app" => "/app/", "pages" => "/wp-json/wp/v2/pages?per_page=5"] as $k => $u) {
      $ctx = stream_context_create(["http" => ["ignore_errors" => true, "timeout" => 20, "follow_location" => 0]]);
      $b = @file_get_contents("http://localhost" . $u, false, $ctx); $c = 0;
      if (isset($http_response_header[0]) && preg_match("/ (\d{3})/", $http_response_header[0], $m)) { $c = (int) $m[1]; }
      $x = "";
      if ($k === "home") { $x = (strpos((string) $b, "Error establishing a database connection") === false && stripos((string) $b, "<title") !== false) ? "content-ok" : "content-BAD"; }
      if ($k === "pages") { $j = json_decode((string) $b, true); $x = "items=" . (is_array($j) ? count($j) : 0); }
      $o[] = $k . "=" . $c . ($x !== "" ? ":" . $x : "");
    }
    echo implode(" ", $o);' 2>/dev/null | tr -d '\r')
  echo "$HC" | grep -q "home=200:content-ok rest=200 app=200 pages=200:items=[1-9]" && break; sleep 5
done
T1=$(date +%s)
say "- Health and content: ${HC:-no response}"
if [ $IMPORT_OK = 1 ] && [ $THEME_OK = 1 ] && [ "$MISS$DIFF" = "00" ] && echo "$HC" | grep -q "home=200:content-ok rest=200 app=200 pages=200:items=[1-9]"; then
  say "- **RESULT: RECOVERED (code + data)** in $((T1-T0)) s (RTO, including passphrase entry; signed check took ${T_VERIFY} s)"
else
  say "- **RESULT: NOT RECOVERED** after $((T1-T0)) s; see the lines above"
fi
