# Recovery communications (RC.CO)

These templates are for use during and after a recovery. They work alongside the incident-response
plan in [`incident-response/IR-PLAN.md`](https://github.com/Fhionnghaile/incident-response), which owns
severity, roles and the rules for evidence. These templates cover only what is specific to recovery:
- what has come back;
- how much data was lost (the recovery point);
- how long recovery took (the recovery time);
- how the restored copy was proven intact.

| Template | When | Audience |
|---|---|---|
| [`recovery-status-update.md`](recovery-status-update.md) | Every update while recovery runs, at the time promised in the last one | Leadership, staff, the incident channel |
| [`service-restored-notice.md`](service-restored-notice.md) | Once service is back and verified | Students, employers and other users |
| [`post-recovery-review.md`](post-recovery-review.md) | Within 5 working days of service being restored | Internal; summary to leadership |

**Rules that apply to all three**
1. **The data-loss window is stated as a time range, never as a reassurance.** "Changes made between
   03:47 and 09:12 on 4 March are not in the restored copy" can be acted on. "Minimal data loss" cannot.
2. **Every time and number is copied from the drill or incident log, never from memory.** IR-PLAN
   requires each date in an outgoing statement to be checked against the log (TT-01, improvement 7).
3. **"Restored" means verified.** Say a system is restored only once its integrity check and its health
   checks have passed. Drill 3 provides the signed integrity check and drill 1b the health checks. Until
   then, the word to use is "restoring".
4. **Nothing is said about cause or attribution until the incident lead approves it.** Some
   notifications have legal deadlines; follow IR-PLAN, and take counsel's advice before any decision that
   a breach is unlikely to cause harm.
