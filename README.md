# phoenix — measured recovery drills

<!-- at-a-glance -->
> **Recovery shown working, timed and verified, not assumed from the existence of backups.**  
> **Result:** first drill (27 Nov 2026): Derry platform restored into clean containers in **101 s**, **1,541 / 1,541** files verified identical, all health checks 200. RPO at the time: **124 h** (newest backup 5 days old).  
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

## What the first drill found
- **Recovery works and is fast:** under two minutes from nothing to a healthy site, every file verified.
- **The backup is the weak point, not the restore:** a 124-hour RPO means up to five days of changes could be lost. A daily backup would cap that at 24 hours. **Fixed 27 Nov 2026:** nightly off-site backups of the code and of the database (encrypted) are now running; drill 1b measures the new RPO.
- **The drill tested itself:** its first integrity check reported every file missing; the cause was a Windows checksum format quirk in the drill script, fixed and recorded in `results/`.

## Planned drills
- **Drill 2, ransomware:** the primary copy is encrypted; backups in S3 Object Lock (write-once) survive; restore from them. Needs the AWS sandbox.
- **Drill 3, signed manifests:** the integrity manifest is signed and appended to the `crypto-audit-log` Merkle log, so a tampered backup is detected before restore.

## NIST CSF 2.0
RC.RP (recovery plan execution), RC.CO (recovery communication); ISO/IEC 27001:2022 A.5.29, A.5.30,
A.8.13, A.8.14; SOC 2 CC7.5, A1.2, A1.3.
