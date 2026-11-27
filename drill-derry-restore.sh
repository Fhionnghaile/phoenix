#!/usr/bin/env bash
# phoenix drill 1: restore the Derry platform from its private backup repository into clean,
# throwaway containers, verify integrity file-by-file, health-check it, and measure:
#   RTO = wall-clock time from "start restore" to "all health checks pass"
#   RPO = age of the newest backup commit at the moment the drill starts
# Uses NO production data: WordPress is installed fresh; only code (theme, mu-plugins, app) is restored.
# Usage (Git Bash, Docker running):  bash drill-derry-restore.sh [path-to-derry-platform-live]
set -u
export MSYS_NO_PATHCONV=1
SRC="${1:-$HOME/Downloads/derry-platform-live}"
command -v cygpath >/dev/null && SRC="$(cygpath -m "$SRC")"   # Windows git.exe needs C:/ paths when MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="$HERE/results"; mkdir -p "$OUT"
STAMP=$(date -u +%Y%m%dT%H%M%SZ); LOG="$OUT/drill-$STAMP.md"; NET=phoenix-$RANDOM
win(){ command -v cygpath >/dev/null && cygpath -w "$1" || echo "$1"; }
say(){ echo "$*" | tee -a "$LOG"; }
[ -d "$SRC/.git" ] || { echo "backup repo not found at $SRC"; exit 2; }
T0=$(date +%s)
say "# phoenix drill: Derry platform restore ($STAMP)"
git -C "$SRC" pull -q --ff-only 2>/dev/null || say "- Note: could not refresh the backup clone from GitHub; using the local copy"
LAST=$(git -C "$SRC" log -1 --format=%ct); say "- Backup commit: $(git -C "$SRC" log -1 --format='%h %cI')"
say "- RPO at start: $(( (T0-LAST)/3600 )) h (age of newest backup)"
# 1. Integrity manifest from the backup (what SHOULD come back)
( cd "$SRC" && git ls-files -z derry-training-prestige app | xargs -0 sha256sum ) | sed "s/ \*/  /" | sort -k2 > "$OUT/manifest-expected-$STAMP.txt"
say "- Files in backup manifest: $(wc -l < "$OUT/manifest-expected-$STAMP.txt")"
# 2. Clean environment
docker network create $NET >/dev/null
docker run -d --name ${NET}-db --network $NET -e MARIADB_ROOT_PASSWORD=drill-only -e MARIADB_DATABASE=wp -e MARIADB_USER=wp -e MARIADB_PASSWORD=drill-only mariadb:11 >/dev/null
docker run -d --name ${NET}-wp --network $NET -p 127.0.0.1:8090:80 -e WORDPRESS_DB_HOST=${NET}-db -e WORDPRESS_DB_USER=wp -e WORDPRESS_DB_PASSWORD=drill-only -e WORDPRESS_DB_NAME=wp wordpress:php8.3-apache >/dev/null
# 3. Restore code from the backup (theme, mu-plugins, app) into the clean site
sleep 15
docker cp "$(win "$SRC/derry-training-prestige")" ${NET}-wp:/var/www/html/wp-content/themes/derry-training-prestige
[ -d "$SRC/mu-plugins" ] && docker cp "$(win "$SRC/mu-plugins")" ${NET}-wp:/var/www/html/wp-content/mu-plugins
docker cp "$(win "$SRC/app")" ${NET}-wp:/var/www/html/app
# 4. Fresh install (no production data) and activate the restored theme
docker run --rm --network $NET --volumes-from ${NET}-wp -e WORDPRESS_DB_HOST=${NET}-db -e WORDPRESS_DB_USER=wp -e WORDPRESS_DB_PASSWORD=drill-only -e WORDPRESS_DB_NAME=wp --user 33:33 wordpress:cli sh -c \
  'wp core install --url=http://127.0.0.1:8090 --title=phoenix-drill --admin_user=drill --admin_password=drill-only --admin_email=drill@example.invalid --skip-email && wp theme activate derry-training-prestige' >> "$OUT/wpcli-$STAMP.log" 2>&1
# 5. Integrity: hash what actually landed and compare with the backup manifest
docker exec ${NET}-wp sh -c 'cd /var/www/html/wp-content/themes && find derry-training-prestige -type f -exec sha256sum {} +; cd /var/www/html && find app -type f -exec sha256sum {} +' | sort -k2 > "$OUT/manifest-restored-$STAMP.txt"
MISS=$(join -1 2 -2 2 -v1 <(sort -k2 "$OUT/manifest-expected-$STAMP.txt") <(sort -k2 "$OUT/manifest-restored-$STAMP.txt") | wc -l)
DIFF=$(join -1 2 -2 2 <(sort -k2 "$OUT/manifest-expected-$STAMP.txt") <(sort -k2 "$OUT/manifest-restored-$STAMP.txt") | awk '$2!=$3' | wc -l)
say "- Integrity: missing $MISS, altered $DIFF (of $(wc -l < "$OUT/manifest-expected-$STAMP.txt"))"
# 6. Health checks until all pass (max 5 minutes)
ok=0
for i in $(seq 1 60); do
  h=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8090/); r=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8090/wp-json/); a=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8090/app/)
  [ "$h$r$a" = "200200200" ] && { ok=1; break; }; sleep 5
done
T1=$(date +%s)
say "- Health: home $h, REST $r, app $a"
[ $ok = 1 ] && [ "$MISS$DIFF" = "00" ] && say "- **RESULT: RECOVERED** in $((T1-T0)) s (RTO)" || say "- **RESULT: NOT RECOVERED** after $((T1-T0)) s; see wpcli-$STAMP.log"
# 7. Tear down
docker rm -f ${NET}-wp ${NET}-db >/dev/null; docker network rm $NET >/dev/null
