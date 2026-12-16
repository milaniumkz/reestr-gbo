# Safe read-only daily health observer

`health-readonly.yml` is a standalone manual/reusable/scheduled workflow. It never
calls deployment, backup, database, payment, restart, migration or deletion tools.
The existing `diagnose-deploy.yml` manual entrypoint calls it on the **same ref**,
so it can be tested on an isolated branch without merging into main.

## Execution and output

Synthetic tests must pass before production observation. Existing production SSH
secrets and strict known_hosts verification are used. The observer is sent via
SSH stdin to `python3 -I -B -u -`; no files are copied to the server, no .env is
read, and no Python bytecode is written there. Only fixed `du`, `systemctl show`,
`docker inspect` and bounded `journalctl` reads are executed. Services, DB and
storage are never changed. Reads can cause ordinary OS access-time accounting.

First: allocated bytes under backups, storage, releases, logs, Docker/containerd,
and the isolated test environment, plus total/available root disk space. `du -x`
uses fixed directories, no following of directory symlinks, and no crossing
mounts. Docker and containerd are separate categories and may use shared mounts;
these are directory usage measurements, not a complete additive disk inventory.
Second: fixed service/container running state and systemd NRestarts (lifetime,
**not** a count limited to the last day). Finally: log aggregates for the fixed
24-hour UTC interval ending when the observer starts.

Every output row contains exactly `code`, `component`, `time`, `count`. Codes and
components are allowlisted constants, not strings from a log. Log times are
bucketed to UTC hours; resource rows use the observation time; coverage counters use its UTC hour.
`BYTES_*` counts are bytes, service states use count=1, log counts count observed
records. The complete report is validated again on the runner before display or
artifact upload. SSH stderr and rejected output are never displayed/uploaded.
Artifacts expire after one day. Confirmed DISK_FULL or inactive checked services
make the run fail **after** publishing its validated report.

## Coverage and limits

Fixed files: backend, backend-error, admin, technical and nginx access log; for
each, current, `.1` and `.2.gz` are examined. Journals: backend, admin, technical,
nginx, PostgreSQL and Redis units. Payment-related lines are excluded from event
classification; there are no payment API calls, DB queries or document reads.

Only records with an explicit timezone-aware ISO timestamp, nginx timestamp or
journald realtime timestamp are eligible. Legacy undated/Nest local-time records
are reported as untimed, **not silently assumed to be from today**. No timestamp
is inferred from file mtime. HTTP routes are classified into inspections, drafts,
photos and role_routing; IDs/query strings/messages are never exported.

Limits: 16 MiB per file/journal, 128 MiB overall, 64 KiB per line, a 180-second
collector budget, command timeouts (25 seconds per size read; 12 seconds for other
commands/journals), 6-minute CI observation job. Plain log tails are read when
large; gzip reads are bounded after decompression. Missing sources, read errors,
untimed data and truncation are explicit codes. File and journal sources can
contain duplicate events: do not add their counts as unique incidents. Docker
engine application logs are not queried. Browser-only faults absent from server
logs and actual completeness of photo contents/DB role transitions are **not
verified**. Empty error counts do not prove the user flows work.

## Daily operation

Before merge, manually dispatch existing `diagnose-deploy.yml` with the reviewed
isolated branch (`--ref ops/safe-daily-health-20261216`), no inputs. No release
workflow is invoked. Main is unchanged until separate review/approval. After the
reviewed observer is merged into the default branch, its schedule runs daily at
02:30 UTC (07:30 Kazakhstan UTC+5), subject to GitHub scheduling delays. It can
also be dispatched manually with no operation/path/SQL/command inputs. A branch
schedule alone does not run automatically; do not claim otherwise.

Checked API routing includes `/inspections/:id/status`, `quality-review/claim`,
`quality-review/release`, `review-data` and `admin-data`. Draft file endpoints
are counted under photos before matching the broader draft prefix. The disk
component is `disk` to avoid GitHub secret masking of the SSH login substring.
