#!/usr/bin/env bash
# Prints the integrity manifest of one Derry backup to stdout: sha256 of every code file in the
# code backup (theme + app), plus the sha256 of the newest encrypted database dump. Byte-for-byte
# reproducible (C-locale sort, '*' from Windows sha256sum stripped), so the same backup always
# gives the same manifest, which is what lets drill 3 compare it with the one sealed earlier.
# Usage: build-manifest.sh <derry-platform-live clone> <derry-db-backup clone>
set -euo pipefail
CODE="$1"; DBR="$2"; export LC_ALL=C
DUMP=$(ls "$DBR"/db/derry-*.sql.gz.gpg 2>/dev/null | sort | tail -1)
[ -n "$DUMP" ] || { echo "no database dump in $DBR/db" >&2; exit 1; }
{
  ( cd "$CODE" && git ls-files -z derry-training-prestige app | xargs -0 sha256sum ) | sed "s/ \*/  /"
  ( cd "$DBR" && sha256sum "db/$(basename "$DUMP")" ) | sed "s/ \*/  /"
} | sort -k2
