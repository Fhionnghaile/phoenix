#!/usr/bin/env bash
# phoenix drill 2: RANSOMWARE. The attacker has encrypted the primary copy AND holds the backup job's
# own credentials (full read/write/delete on the backup bucket). Do the backups survive, and can
# they be recovered byte-for-byte?
#   Backup store: MinIO, an S3-compatible object store, with S3 Object Lock in COMPLIANCE mode: each
#   object version is write-once until its retention date; no user, not even the store's root, can
#   delete or shorten it. (The same mechanism as S3 Object Lock in AWS; drill 2b repeats this on AWS
#   once the sandbox account exists.)
#   Data: the newest real code backup (git archive of derry-platform-live) and the newest encrypted
#   database dump. Everything happens in throwaway containers on a Docker network with no internet;
#   nothing on this PC is changed apart from the result file. Counts and hashes only, never content.
# Usage (Git Bash, Docker running):  bash drill-ransomware.sh [derry-platform-live] [derry-db-backup]
set -u
export MSYS_NO_PATHCONV=1
CODE="${1:-$HOME/Downloads/derry-platform-live}"; DBR="${2:-$HOME/Downloads/derry-db-backup}"
command -v cygpath >/dev/null && { CODE="$(cygpath -m "$CODE")"; DBR="$(cygpath -m "$DBR")"; }
HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="$HERE/results"; mkdir -p "$OUT"
STAMP=$(date -u +%Y%m%dT%H%M%SZ); LOG="$OUT/drill2-$STAMP.md"; N="phoenixrw-$RANDOM"
# MinIO withdrew its own images from Docker Hub and quay.io (Oct 2025 - Sep 2026); Chainguard publishes
# free builds from MinIO's source. Their free tier offers only "latest", so the digest used is logged below.
MINIO=cgr.dev/chainguard/minio:latest; MC=cgr.dev/chainguard/minio-client:latest
B=derry-backups
ROOTPW="drill-only-$RANDOM$RANDOM"; JOBPW="drill-only-job-$RANDOM$RANDOM"   # throwaway, this run only
W=$(mktemp -d); command -v cygpath >/dev/null && W="$(cygpath -m "$W")"   # git.exe and docker.exe need C:/ paths (MSYS_NO_PATHCONV is on)
say(){ echo "$*" | tee -a "$LOG"; }
mc(){ docker run --rm --user 0 --network "$N" -v "$N-mc:/cfg" "$MC" --config-dir /cfg "$@"; }   # root only inside this throwaway container, so it can use the volume
mcj(){ mc --json "$@" 2>/dev/null | tr -d '\r'; }
sha(){ sha256sum | cut -c1-64; }
oldest(){ mcj ls --versions "root/$B/$1" | "$PY" -c "import sys,json;v=[json.loads(l) for l in sys.stdin if l.strip()];v=[x for x in v if x.get('versionId') and not x.get('isDeleteMarker')];v.sort(key=lambda x:x['lastModified']);print(v[0]['versionId'] if v else '')"; }
ms(){ date +%s%3N; }
cleanup(){ docker rm -f -v "$N-minio" "$N-up" "$N-ow" >/dev/null 2>&1; docker volume rm "$N-mc" "$N-data" >/dev/null 2>&1; docker network rm "$N" >/dev/null 2>&1; rm -rf "$W"; }
trap cleanup EXIT
[ -d "$CODE/.git" ] || { echo "code backup clone not found at $CODE"; exit 2; }
DUMP=$(ls "$DBR"/db/derry-*.sql.gz.gpg 2>/dev/null | sort | tail -1); [ -n "$DUMP" ] || { echo "no database dump in $DBR/db"; exit 2; }
PY=""; for c in python py python3; do command -v "$c" >/dev/null && "$c" -c "import json" >/dev/null 2>&1 && { PY=$(command -v "$c"); break; }; done   # python3 on Windows can be a Store stub
[ -n "$PY" ] || { echo "python not found"; exit 2; }
docker pull -q "$MINIO" >/dev/null && docker pull -q "$MC" >/dev/null || { echo "could not pull the MinIO images from cgr.dev"; exit 2; }

say "# phoenix drill 2: ransomware with stolen backup credentials ($STAMP)"
say "- Store: MinIO, Chainguard build ($(docker image inspect --format '{{index .RepoDigests 0}}' "$MINIO" 2>/dev/null | sed 's/.*@//' | cut -c1-19))"
# 0. The backup set, and its hashes taken now (the reference for "byte-for-byte")
git -C "$CODE" archive --format=tar.gz -o "$W/code.tar.gz" HEAD; cp "$DUMP" "$W/db.sql.gz.gpg"
H_CODE=$(sha < "$W/code.tar.gz"); H_DB=$(sha < "$W/db.sql.gz.gpg")
say "- Backup set: code archive of $(git -C "$CODE" log -1 --format=%h) and $(basename "$DUMP")"

# 1. Sealed store: internal network (no internet, no published ports), Object Lock bucket
docker network create --internal "$N" >/dev/null && docker volume create "$N-mc" >/dev/null
docker run -d --name "$N-minio" --user 0 --network "$N" --network-alias minio -v "$N-data:/data" \
  -e MINIO_ROOT_USER=drillroot -e MINIO_ROOT_PASSWORD="$ROOTPW" "$MINIO" server /data >/dev/null
for _ in $(seq 1 60); do mc alias set root http://minio:9000 drillroot "$ROOTPW" >/dev/null 2>&1 && break; sleep 1; done
mc mb --with-lock "root/$B" >/dev/null && mc retention set --default COMPLIANCE 1d "root/$B" >/dev/null || { say "- **RESULT: NOT RUN**: could not create the locked bucket"; exit 1; }
# The nightly job's identity: full read/write/delete on the bucket. This is what the attacker steals.
mc admin user add root backupjob "$JOBPW" >/dev/null && mc admin policy attach root readwrite --user backupjob >/dev/null
mc alias set job http://minio:9000 backupjob "$JOBPW" >/dev/null
# Upload as the backup job would (files go into a stopped helper container, then into the store)
docker create --name "$N-up" --user 0 --network "$N" -v "$N-mc:/cfg" "$MC" --config-dir /cfg cp /code.tar.gz /db.sql.gz.gpg "job/$B/" >/dev/null
docker cp "$W/code.tar.gz" "$N-up:/code.tar.gz" >/dev/null && docker cp "$W/db.sql.gz.gpg" "$N-up:/db.sql.gz.gpg" >/dev/null
docker start -a "$N-up" >/dev/null 2>&1; docker rm -f "$N-up" >/dev/null 2>&1
STORED=$(mcj ls "root/$B" | grep -c '"key"')
say "- Locked store: Object Lock COMPLIANCE, 1-day retention; $STORED backup objects stored by the backup job's identity"
[ "$STORED" = 2 ] || { say "- **RESULT: NOT RUN**: upload failed"; exit 1; }
# The backup job records each object's version id when it writes it (the recovery runbook uses these)
VC=$(oldest code.tar.gz); VD=$(oldest db.sql.gz.gpg)
[ -n "$VC" ] && [ -n "$VD" ] || { say "- **RESULT: NOT RUN**: could not read the backup version ids (a drill tooling problem, not a store result)"; exit 2; }

# 2. The attack, using the stolen backup-job credentials
say "- Attack (with the backup job's own credentials):"
mc rm --recursive --force "job/$B" >/dev/null 2>&1
VISIBLE=$(mcj ls "job/$B" | grep -c '"key"')
say "  - Delete everything: the normal listing now shows $VISIBLE objects (delete markers hide them)"
mc rm --recursive --force --versions "job/$B" >/dev/null 2>&1
LEFT=$(mcj ls --versions "root/$B" | "$PY" -c "import sys,json;print(sum(1 for l in sys.stdin if l.strip() and json.loads(l).get('versionId') and not json.loads(l).get('isDeleteMarker')))")
case "$LEFT" in ''|*[!0-9]*) say "- **RESULT: NOT RUN**: could not count versions (drill tooling problem)"; exit 2;; esac
say "  - Permanently delete every version: $LEFT of 2 original versions still present"
head -c 1048576 /dev/urandom > "$W/evil"
docker create --name "$N-ow" --user 0 --network "$N" -v "$N-mc:/cfg" "$MC" --config-dir /cfg cp /evil "job/$B/code.tar.gz" >/dev/null; docker cp "$W/evil" "$N-ow:/evil" >/dev/null 2>&1; docker start -a "$N-ow" >/dev/null 2>&1; docker rm -f "$N-ow" >/dev/null 2>&1
say "  - Overwrite the code backup with garbage: accepted as a NEW version; the original is untouched (checked below)"
V1="$VC"
if mc retention clear --version-id "$V1" "job/$B/code.tar.gz" >/dev/null 2>&1; then RET=ALLOWED; else RET=refused; fi
if mc retention clear --version-id "$V1" "root/$B/code.tar.gz" >/dev/null 2>&1; then RETR=ALLOWED; else RETR=refused; fi
say "  - Remove the lock early: $RET with the stolen credentials, $RETR even for the store's root account"
if mc rb --force "job/$B" >/dev/null 2>&1; then RB=ALLOWED; else RB=refused; fi
say "  - Delete the whole bucket: $RB"

# 3. Recovery: find the original versions and prove them byte-for-byte
T0=$(ms)
R_CODE=$( [ -n "$VC" ] && mc cat --version-id "$VC" "root/$B/code.tar.gz" | sha ); R_DB=$( [ -n "$VD" ] && mc cat --version-id "$VD" "root/$B/db.sql.gz.gpg" | sha )
T1=$(ms)
OKC=no; [ "$R_CODE" = "$H_CODE" ] && OKC=yes; OKD=no; [ "$R_DB" = "$H_DB" ] && OKD=yes
say "- Recovery: original code archive identical: **$OKC**; original encrypted database dump identical: **$OKD**; found and verified in $((T1-T0)) ms"
if [ "$OKC$OKD" = yesyes ] && [ "$RET$RETR$RB" = refusedrefusedrefused ]; then
  say "- **RESULT: BACKUPS SURVIVED** a full delete, version purge, overwrite, lock removal and bucket deletion by an attacker holding the backup job's credentials, and came back byte-for-byte. Restoring them is what drills 1b and 3 measure (106 s and 124 s)."
else
  say "- **RESULT: BACKUPS NOT PROTECTED**: see the lines above"; exit 1
fi
