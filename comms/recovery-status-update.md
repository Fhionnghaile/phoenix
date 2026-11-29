# Recovery status update #{n}: {system}, {date} {time} {timezone}

**Status:** {Restoring | Restored and verified | Restore failed, trying {fallback}}
**Next update:** {time}, or sooner if anything changes.

**What happened** (one or two sentences, facts only)
{e.g. At 08:40 the platform's files were found encrypted. The platform was taken offline at 08:52 to stop any further damage.}

**What is being restored, from where**
- Code: backup taken {time} ({backup id}).
- Database: backup taken {time} ({dump name}). This is the newest backup that has passed the integrity check.

**Data that will not come back** (the recovery point)
Changes made between {time of the backup used} and {time of the incident} are not in the backups.
{Who is affected, e.g. assessments submitted in that window, and what is being done about them.}

**Progress**
| Step | Status | Time |
|---|---|---|
| Backup integrity verified (signed manifest, drill 3) | {done / running / failed} | {time} |
| Database restored | | |
| Code restored, all files identical to the backup | | |
| Health and content checks passed | | |
| Service reopened | | |

**What we need from you**
{e.g. Do not re-submit work yet. Do not reply to any message asking for your password.}

Contact: {named person or channel}
