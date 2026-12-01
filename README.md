# phoenix — measured recovery drills

<!-- at-a-glance -->
> **Recovery shown working, timed and verified, not assumed from the existence of backups.**  
> **Result:** full restore, code **and** database, from the nightly off-site backups (27 Nov 2026): **RECOVERED in 106 s**, including decrypting the database; 1,542 / 1,542 code files identical; home, REST API, app and real published pages all load. RPO **under 5 h** for both backups, down from **124 h** before nightly backups.  
> **Reproduce:** `bash drill-derry-restore.sh` (code) or `bash drill-derry-full.sh` (code + database), with Docker.  
> ![CI](https://github.com/Fhionnghaile/phoenix/actions/workflows/ci.yml/badge.svg) [![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/Fhionnghaile/phoenix/badge)](https://scorecard.dev/viewer/?uri=github.com/Fhionnghaile/phoenix)
>
> **What this is worth:** Turns "we have backups" into a recovery time, a recovery point and a file-by-file integrity check that anyone can re-run.

## Drill 1: Derry platform restore
Restores the live platform's code (theme, mu-plugins, app) from its private backup repository into
clean, throwaway containers, installs WordPress fresh (no production data), and then:
1. **Integrity:** hashes every restored file and compares it with a manifest built from the backup.
2. **Health:** home page, REST API and the app must all return 200.
3. **Measures** RTO (start of restore to healthy) and RPO (age of the newest backup commit).

## Drill 1b: full restore, code and database
Restores the newest encrypted database dump (nightly, off-site, encrypted to a key that exists only on
the owner's PC) and the newest code backup into a **sealed sandbox**: a Docker network with no internet
and no published ports, WordPress cron off, site URLs pinned to the sandbox. The restored copy cannot
email users, call payment providers or be reached from outside. The decrypted SQL is streamed straight
into the database and never written to disk, and the results record counts only, never rows.
It checks the import, the active theme, file-by-file code integrity, and that the home page, REST API,
app and real published pages all load, then records RTO and the RPO of both backups.

## Drill 2: ransomware, with the backup credentials stolen too
The hard case: the attacker has encrypted the primary copy **and** holds the nightly backup job's own
credentials, which can read, write and delete the backups. `drill-ransomware.sh` stores the newest real
backups (the code archive and the encrypted database dump) in an S3-compatible store (MinIO, in a
sealed Docker network) with **S3 Object Lock in compliance mode**: each object version is write-once
until its retention date, and no account can delete it or shorten its lock, the store's root account
included. Then, using the stolen credentials, it tries to:
- delete everything (delete markers hide the objects);
- purge every version;
- overwrite the code backup with garbage;
- remove the lock early (also tried as root);
- delete the bucket.

Finally it recovers the original versions and checks each one byte-for-byte against hashes taken
before the attack. Restoring the recovered files is what drills 1b and 3 already prove.
Limit: the store here is MinIO on one machine. Drill 2b (below) repeats the test on Amazon S3, where the
lock is enforced by AWS rather than by software that runs on the same machine.
Result (29 Nov 2026, local Object Lock): every attack step was refused or left the originals untouched (delete, version purge, overwrite, early unlock incl. root, bucket deletion), and both originals came back byte-for-byte, found and verified in 10184 ms ([drill2-20261129T074807Z.md](results/drill2-20261129T074807Z.md)). An earlier run that night reported the backups unprotected; that was a bug in the drill script (it called a Python that could not run), not the store, and its result file was withdrawn.

## Drill 2b: ransomware on real AWS S3
The same attack, run on Amazon S3 in a dedicated AWS sandbox account (us-east-2), so the lock is enforced by AWS
itself. The attacker is stronger than in drill 2: the account's own **administrator** session. The bucket uses
Object Lock in compliance mode with a 1-day retention and holds the newest encrypted database dump
(`derry-20261128T0947Z.sql.gz.gpg`; the key never leaves the operator's PC) and a 1 MB random test object.
Result (30 Nov 2026, run from AWS CloudShell): delete-all only added delete markers; permanently deleting the
original version was refused (AccessDenied), also when claiming the governance bypass; an overwrite became a new
version; shortening the lock and downgrading it to governance were refused (InvalidArgument); deleting the bucket
was refused (BucketNotEmpty). Both originals came back byte-for-byte, found and verified in 1925 ms
([drill2b-20261201T032608Z.md](results/drill2b-20261201T032608Z.md)). The bucket can only be removed after the
retention date, which is the point.

## Drill 3: signed manifests (tamper check before restore)
Drill 1b proves the restore matches the backup. Drill 3 also proves the **backup** is the one that was
taken, before anything is restored.
- **Seal** (`seal-backup.sh`, after each backup): builds the backup's manifest (sha256 of every code file
  and of the encrypted database dump), appends its hash to an append-only Merkle log (RFC 9162, the tree
  from `crypto-audit-log`) in `manifest-log/`, and signs the new tree head with an Ed25519 key that exists
  only on the owner's PC. The public key is in `keys/`.
- **Verify** (`drill-derry-full-3.sh`, step 1): rebuilds the manifest from the backup and checks every
  signature, that each signed tree head extends the previous one (consistency proof), that nothing was
  added unsigned, and that the manifest is in the log (inclusion proof). **If any check fails, nothing is
  restored.**
- **Tested** (`tests/test_manifest_log.py`, 12 tests): a changed backup, an edited old log entry, an
  unsigned added entry, a replayed old tree head, a wrong key and a forged root are all rejected.
- **Limit:** this proves the backup has not changed since it was sealed, not that it was clean when
  sealed. Whoever holds the signing key can seal anything, so the key stays off GitHub.
- **Automatic** (`seal-nightly.sh`, from 1 Dec 2026): a scheduled task on the owner's PC (`install-seal-task.ps1`,
  daily, and at the next start-up if the PC was off) seals each night's code and database backups, verifies the new
  seal at once, and pushes the updated log. It skips a backup pair that is already sealed. It runs on the PC rather
  than inside the server's backup job on purpose: a signing key on the server could be used by whoever takes over
  the server to seal a tampered backup. The cost is a gap of a few hours between a backup and its seal.

## Results so far
| Drill | Date | What came back | RTO | RPO |
|---|---|---|--:|--:|
| 1: code only | 27 Nov 2026 | 1,541 / 1,541 files identical, health 200 | 101 s | 124 h |
| 1b: code + database | 27 Nov 2026 | 45 tables, 82 published pages/posts; 1,542 / 1,542 files identical; home, REST, app, pages load | 106 s | 5 h (code), 4.6 h (database) |
| 2: ransomware, backup credentials stolen | 29 Nov 2026 | Backups in a locked store (S3 Object Lock, compliance mode) survived delete-all, version purge, overwrite, early unlock (also as root) and bucket deletion; both originals recovered byte-for-byte | 10 s to find and verify (restore itself: drills 1b, 3) | 21.7 h (newest backups) |
| 2b: ransomware on real AWS S3, attacker = account administrator | 30 Nov 2026 | Encrypted database dump + test object in S3 Object Lock (compliance) survived delete-all, version delete (also with governance bypass), overwrite, early unlock, downgrade and bucket deletion; both originals recovered byte-for-byte | 1.9 s to find and verify (restore itself: drills 1b, 3) | n/a (lock test; dump from 28 Nov) |
| 3: signed check, then code + database | 29 Nov 2026 | Backup verified against its signed manifest (1,543 hashes, Ed25519 + Merkle proofs) in 11 s, before any restore; then 45 tables, 82 published pages/posts; 1,542 / 1,542 files identical; home, REST, app, pages load | 124 s | 22 h (code), 21.7 h (database) |

Drill 1b's RTO includes typing the decryption passphrase. Its first run failed because the drill started
the import before the sandbox database had finished starting; the script now waits for a real
connection and stops at once if the import fails. The database dump references no uploaded media, so
the code backup's lack of an uploads folder costs nothing today; the drill checks this every run.

Drill 3's 124 s includes the 11 s signed check and typing the passphrase. Its RPO is larger only
because it ran about 22 hours after the last nightly backups, shortly before the next ones: within the
24-hour limit that nightly backups set. Its first attempt stopped before restoring anything, because a
Windows path bug in the drill script kept the verifier from starting (fixed). The drill failed closed, as
designed, but that run's result is not published because its message wrongly blamed the backup.

## What the first drill found
- **Recovery works and is fast:** under two minutes from nothing to a healthy site, every file verified.
- **The backup is the weak point, not the restore:** a 124-hour RPO means up to five days of changes could be lost. A daily backup would cap that at 24 hours. **Fixed 27 Nov 2026:** nightly off-site backups of the code and of the database (encrypted) are now running; drill 1b measures the new RPO.
- **The drill tested itself:** its first integrity check reported every file missing; the cause was a Windows checksum format quirk in the drill script, fixed and recorded in `results/`.

## Planned drills

## Recovery communications
`comms/` holds the recovery-specific templates: a status update for use during recovery, a
service-restored notice for users, and a post-recovery review. Their four rules are: the data-loss
window is stated as a time range; every figure is copied from the log; "restored" means verified; and
nothing is said about cause until the incident lead approves it. They extend the incident-response plan
in the `incident-response` repository.

## NIST CSF 2.0
RC.RP (recovery plan execution), RC.CO (recovery communication); ISO/IEC 27001:2022 A.5.29, A.5.30,
A.8.13, A.8.14; SOC 2 CC7.5, A1.2, A1.3.
