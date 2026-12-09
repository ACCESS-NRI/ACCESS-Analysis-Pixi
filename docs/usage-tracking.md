# Unique-user counts

The Python startup hook writes minimal records in the format already accepted
by the `xp65-telemetry` ingester:

```text
/g/data/xp65/.logs/are-pixi-py313/<NCI account>/imports.jsonl
/g/data/xp65/.logs/are-pixi-py314/<NCI account>/imports.jsonl
/g/data/xp65/.logs/are-pixi-py315/<NCI account>/imports.jsonl
```

Each record contains `timestamp` (UTC with an explicit offset), `user` (from the
operating-system account) and `release`. No imports, commands, notebooks or data
paths are collected. The existing ingester accepts absent package/process fields
and reduces records to one account/environment/day. Release is diagnostic only;
it does not split the environment or unique-user count.

## Enable on Gadi

Before deploying the first release with this hook, run as a maintainer who can
write `/g/data/xp65/.logs` and set the `xp65`/`xp65_w` group permissions:

```bash
bash scripts/init-usage-logs.sh
```

This provisions only the three Pixi directories. All xp65 members can create
their own user directory, with a sticky bit protecting other users' entries.
Inherited ACLs allow the user and xp65_w maintainers to write inside it; other
xp65 members have read/traverse access. Existing analysis3 directories are not
changed. Verify a first Python start using an ordinary xp65 account, not only a
maintainer account, before relying on the counts.

Deploy through the normal release workflow. The build and deployment both ship
the hook; JOBFS setup installs it into the selected Python's site-packages.
Existing running jobs and older releases are not retroactively instrumented.
Module loads, import tests and ARE kernel registration do not record usage.

## Reuse the dashboard

Include the new `are-pixi-*` directories in the existing synchronization of
`/g/data/xp65/.logs` to the dashboard's `LOGS_SOURCE`, then rerun the existing
ingester. There is no database migration or new service. In the `xp65-telemetry`
checkout, with its services available:

```bash
docker compose restart ingester
```

The existing provisioned dashboard JSON adds **Pixi: unique users overall** and
**Pixi: unique users per environment**. Both use the dashboard's time range
(last 30 days by default) and include all Pixi environments independently of the
older environment dropdown. Overall uses `count(DISTINCT user_id)` across the
Pixi records, so one account using several cores counts once. Provision the
updated dashboard JSON on the Grafana host if it runs from another checkout.

## Limits and checks

These are accounts that started Python during the selected period, not hours of
activity. A kernel that stays open across days produces no new record until a
new Python process starts. Python started with `-S` bypasses startup hooks.
`ACCESS_PIXI_USAGE_DISABLED=1` disables collection for tests or a session.

The collector performs at most one successful persistent write per JOBFS
environment per UTC day, using nonblocking locks to avoid worker contention.
Missing or unwritable logs are ignored and retried on the next Python start;
records cannot be recovered after an unlogged job ends. Check permissions if
expected users are absent. `ACCESS_PIXI_USAGE_ROOT` can redirect logs to an
isolated directory for tests. Run `python3 tests/usage.py` plus the normal
runtime tests; they cover real interpreter startup, concurrent workers,
suppression of setup activity, and unavailable log storage.
