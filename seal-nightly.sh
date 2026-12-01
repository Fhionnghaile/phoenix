#!/usr/bin/env bash
# phoenix: seal the newest nightly backups automatically (n20_13). Run daily by the Windows scheduled task
# "phoenix-seal" (install-seal-task.ps1), or by hand. Seals only if tonight's pair (code commit + database dump)
# is not sealed yet, checks the seal at once, then commits and pushes manifest-log/ (hashes + signatures only).
# Why on the PC and not inside the server's backup job: the signing key must never be on the server, or whoever
# takes over the server could seal a tampered backup. Cost: a gap of a few hours between backup and seal.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; L="$HOME/.phoenix/seal-nightly.log"; mkdir -p "$HOME/.phoenix"
CODE="$HOME/Downloads/derry-platform-live"; DBR="$HOME/Downloads/derry-db-backup"
log(){ echo "$(date -u +%FT%TZ) $*" | tee -a "$L"; }
git -C "$CODE" pull -q --ff-only 2>/dev/null || log "note: code backup not updated (offline?)"
{ git -C "$DBR" fetch -q && git -C "$DBR" reset -q --hard origin/main; } 2>/dev/null || log "note: database backup not updated (offline?)"
DUMP=$(ls "$DBR"/db/derry-*.sql.gz.gpg 2>/dev/null | sort | tail -1); [ -n "$DUMP" ] || { log "FAIL no database dump found"; exit 1; }
NAME="$(git -C "$CODE" log -1 --format=%h)-$(basename "$DUMP" .sql.gz.gpg).txt"
if [ -f "$HERE/results/manifest-sealed-$NAME" ]; then log "OK already sealed: $NAME"; exit 0; fi
bash "$HERE/seal-backup.sh" "$CODE" "$DBR" >>"$L" 2>&1 || { log "FAIL seal-backup.sh (see above)"; exit 1; }
PY=""; for c in python py python3; do command -v "$c" >/dev/null && "$c" -c "import cryptography" >/dev/null 2>&1 && { PY=$(command -v "$c"); break; }; done
M="$HERE/results/manifest-sealed-$NAME"; [ -f "$M" ] || { log "FAIL manifest not written"; exit 1; }
"$PY" "$HERE/tools/manifest_log.py" verify "$M" --log "$HERE/manifest-log" --pub "$HERE/keys/manifest-signing.pub" >>"$L" 2>&1 \
  || { log "FAIL the new seal did not verify - not pushed"; exit 1; }
cd "$HERE"; git add manifest-log keys
git -c user.name=Fhionnghaile -c user.email=72878739+Fhionnghaile@users.noreply.github.com \
  commit -q -m "Seal nightly backup $NAME" -- manifest-log keys || { log "FAIL commit"; exit 1; }
for i in 1 2 3; do git pull -q --rebase --autostash && git push -q && { log "OK sealed, verified and pushed: $NAME ($(wc -l < manifest-log/entries.txt) in log)"; exit 0; }; sleep 20; done
log "FAIL push (the seal is committed locally and will go up with the next push)"; exit 1
