# Backend patch maintenance gate

The backend-only publication procedure intentionally restarts the single backend service.
Nginx may return 502 while the process restarts. A successful post-restart health
check does not prevent a brief interruption to requests already in progress.

The opt-in candidate adds a read-only five-minute idle check immediately before
backups and again immediately before code publication. It counts recognized
inspection or draft mutations (including editor lease claim/heartbeat) from
the fixed Nginx combined access log and its recent rotation; it does not disclose
routes, identifiers, source addresses or log text. Active writes, incomplete
or unsupported log coverage, and reading errors all refuse publication. No
override is supplied. A denied first check makes no backup; a denied final
check leaves the already-made backup and does not restart the service.

This is not a zero-downtime solution: an inspector can start after the check.
Schedule one approved backend publication in a quiet service window; do not
publish several successive backend versions during open inspection sessions.
Require successful isolated tests, a verified backup, and post-publication
health and synthetic recovery checks. Keep the existing rollback trap and exact
previous backend archive. If the post-restart health or integrity check fails,
the existing procedure restores the previous archive and restarts that version;
do not manually delete user data, photos or backups.

Validation (synthetic only):

`python3 -B -m unittest discover -s ops/tests -p test_backend_patch_idle_gate.py -v`

`bash -n ops/publish-backend-patch.sh`

No changes to the application, database, reverse proxy or currently running
service are required just to review this candidate.
