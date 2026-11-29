#!/usr/bin/env bash
# phoenix drill 3, step A: SEAL the current Derry backup. Run right after a backup is taken.
# Builds the backup's integrity manifest, appends its hash to the signed Merkle log in
# manifest-log/, and signs the new tree head with the Ed25519 key that exists only on this PC.
# First run creates the key pair:  private key -> ~/.phoenix/manifest-signing.key (never commit;
# back it up offline like the gpg key), public key -> keys/manifest-signing.pub (commit it).
# Needs: python with the 'cryptography' package (python -m pip install cryptography).
# Usage (Git Bash): bash seal-backup.sh [derry-platform-live] [derry-db-backup]
set -u
CODE="${1:-$HOME/Downloads/derry-platform-live}"; DBR="${2:-$HOME/Downloads/derry-db-backup}"
command -v cygpath >/dev/null && { CODE="$(cygpath -m "$CODE")"; DBR="$(cygpath -m "$DBR")"; }
HERE="$(cd "$(dirname "$0")" && pwd)"; KEY="$HOME/.phoenix/manifest-signing.key"; PUB="$HERE/keys/manifest-signing.pub"
PY=""; for c in python py python3; do command -v "$c" >/dev/null && "$c" -c "import cryptography" >/dev/null 2>&1 && { PY=$(command -v "$c"); break; }; done   # first python that really has cryptography (on Windows, python3 can be a Store stub)
[ -n "$PY" ] || { echo "No python with the cryptography package found. Run: python -m pip install cryptography"; exit 2; }
[ -f "$KEY" ] || "$PY" "$HERE/tools/manifest_log.py" keygen "$KEY" "$PUB" || exit 1
git -C "$CODE" pull -q --ff-only 2>/dev/null || echo "Note: using the local code backup"
{ git -C "$DBR" fetch -q && git -C "$DBR" reset -q --hard origin/main; } 2>/dev/null || echo "Note: using the local database backup"
NAME="$(git -C "$CODE" log -1 --format=%h)-$(basename "$(ls "$DBR"/db/derry-*.sql.gz.gpg | sort | tail -1)" .sql.gz.gpg).txt"
mkdir -p "$HERE/results"; M="$HERE/results/manifest-sealed-$NAME"   # gitignored: the file list of the private code
bash "$HERE/tools/build-manifest.sh" "$CODE" "$DBR" > "$M" || exit 1
"$PY" "$HERE/tools/manifest_log.py" seal "$M" --log "$HERE/manifest-log" --key "$KEY" || exit 1
echo "Sealed $(wc -l < "$M") files. Commit manifest-log/ and keys/ (hashes and the public key only; push-drill3.sh does this)."
