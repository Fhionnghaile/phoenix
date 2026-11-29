# Post-recovery review: {incident or drill id}, {date}

Blameless: the review looks at what the system and the process allowed, not at who pressed what.
Every statement links to its evidence: the drill result in `results/`, the incident log, CI runs.

## 1. Summary
{Two or three sentences: what failed, what was restored, how long it took, what was lost.}

## 2. Targets against what happened
| Measure | Target | Achieved | Evidence |
|---|--:|--:|---|
| Recovery time, RTO (detection to service verified) | {e.g. 4 h} | | |
| Recovery point, RPO (age of the restored data) | {e.g. 24 h} | | |
| Backup integrity (signed manifest verified before restore) | pass | | drill 3 output |
| Restored files identical to the backup | 100% | | integrity line |
| Backups survived the attack (if ransomware) | all | | drill 2 output |

## 3. Timeline
| Time | Event | Source |
|---|---|---|
| | | |

## 4. What worked

## 5. What did not, and why
For each: what happened, why the system or process allowed it, and the evidence.

## 6. Data lost
The exact window, the records affected (counts only), who was told and when, and whether any legal notification deadline applied (IR-PLAN).

## 7. Improvements
| # | Change | Owner | Due | Done |
|---|---|---|---|---|
| 1 | | | | |

## 8. Next drill
{Which drill repeats or tests the fixes, and when.}
