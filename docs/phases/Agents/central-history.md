# Central history on the Mac · proposal

**Status:** proposed, 2026-12-22. Nothing here is built. The owner asked for a proposal and suggested "stores on each machine, aggregated to this macbook as a central db". [D57](../../../deltas/HAL-DELTA-0036.md) already decided that shape: each machine writes its own ledgers, and the Mac aggregates them and keeps everything. This page says how to build it, and adds the one part D57 leaves open: the Mac is also a single point of loss.

## Shape

```
machine A  ledgers + evidence ─┐
machine B  ledgers + evidence ─┼─ SSH, Mac pulls ─▶ Mac: one read-only copy per machine ─▶ off-Mac backup
Mac        ledgers + evidence ─┘                         └─▶ central index: one database to search
```

1. **Each machine stays the only writer of its own ledgers.** Work continues while the Mac is away. Nothing is merged, so nothing conflicts.
2. **The Mac keeps an exact copy per machine.** Losing a machine means restoring its copy with `halcyond restore`, which exists today.
3. **The central database is an index built from the copies.** Sessions, jobs, attempts, escalations, journal entries and evidence paths carry their machine and Context. It can be deleted and rebuilt, so it needs no backup and no migrations.

## How a copy is made

- **Pull, from the Mac.** Machines get no key to the Mac and no listener.
- **Ledgers:** a consistent SQLite snapshot, replacing the previous copy only after an integrity check. Ledgers are under a megabyte today, so copying them whole is simpler than following the journal, and it cannot drift.
- **Evidence:** only files the Mac lacks. Evidence is the bulk: hundreds of megabytes on the Mac against under one for its ledgers.
- **Never copied:** account homes and credentials. The same rule as `halcyon snapshot`.
- **Order:** evidence first, then ledgers, so a copied record never points at a file that is missing.
- **Safety:** a copy whose generation is lower than the last one is refused, and a deletion on a machine does not delete from the Mac until retention does.

## When

| Machine | Trigger |
| --- | --- |
| Reachable without the owner | Every 15 minutes while the Mac is awake, and on wake |
| Needs a fingerprint for each connection | Whenever `hal` connects anyway, over that same connection |

A machine that asks for a fingerprint is therefore only as fresh as the owner's last visit. `hal` shows each machine's copy age, and warns after a day. The alternative is a key on that machine that can run one command, `halcyond export`, and nothing else. It would give 15-minute copies at the cost of a standing read-only path to its agent history.

## Off the Mac

A copy on the Mac protects against losing a machine. It does not protect the Mac's own history, which is the largest. Two options:

- **A nightly snapshot of the whole central folder to storage the owner already runs.** Preferred. It is encrypted before it leaves, because transcripts can hold anything an agent printed.
- **Time Machine.** No code, if a disk is attached often enough.

Keep 7 daily, 4 weekly and 12 monthly.

## Stages

1. **Copy and restore.** `halcyond export`, the Mac's pull, copy age in `hal`, and a restore drill from a copy into a scratch folder that runs in the checks. This ends the risk of losing a machine's history.
2. **Off the Mac.** The nightly encrypted snapshot, and the same drill from it.
3. **Central index.** `halcyon history <words>` over every machine, and waiting tabs on every machine in `hal`'s strip.

Stage 1 is useful alone. Stage 3 is what makes it feel like one database, and it depends on nothing but stage 1.

## Not proposed

- A database server, or machines writing to the Mac: both stop work, or lose it, when the Mac sleeps.
- Two-way replication: each record has one owner, so there is nothing to reconcile.
- Following the journal live: whole-ledger copies do the job until a ledger passes about 50 MB.

## For the owner to decide

1. Whether a machine that needs a fingerprint gets the export-only key, or stays as fresh as the last visit. Recommended: the last visit.
2. Where the nightly snapshot goes.
