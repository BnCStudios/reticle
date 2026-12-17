# Transactional local worker & origin/session isolation prototype

Linux process-group harness (`controller.py`, `worker.py`) paired with a
statically-allocated, freestanding-clean Zig 0.17.1 isolation kernel
(`src/isolation.zig`). Keep beside `zig-browser-live-form` and `zig-headless`.
Requires Python 3.10+ and Zig 0.17.1; set `ZIG` to an absolute compiler path
if needed.

```sh
./run-tests.sh
zig build audit --summary all
zig-out/bin/zig-browser-worker demo
python3 -B controller.py demo
```

## Boundaries Verified on Synthetic Local Fixtures

1. **Linux process-group controller (`controller.py` / `worker.py`)**: Runs
   the real Zig snapshot executable inside a fresh process group with stripped
   environment, resource limits (`RLIMIT_CPU`, `RLIMIT_AS`, `RLIMIT_NOFILE`,
   `RLIMIT_CORE`, `RLIMIT_FSIZE`), wall-clock deadlines, and `SIGKILL`/`SIGSTOP`
   fault injection. Commits only after validated data, terminal marker, EOF,
   and clean worker exit.
2. **Origin/session separation, cancellation & bounded cleanup (`src/isolation.zig`)**:
   Maps each normalized `(origin, session_id)` to a dedicated statically-allocated
   worker slot (`MAX_WORKERS = 16`) with two-phase bounded work (`beginWork` /
   `commit`), explicit per-slot budgets (`max_bytes`, `max_nodes`, `max_steps`,
   `max_wall_ms`) and supervisor-wide in-flight byte cap
   (`MAX_TOTAL_IN_FLIGHT_BYTES`), targeted `cancelWork` / `revokeOrigin` /
   `revokeSession` / `bumpGlobalEpoch` invalidation with immediate reservation
   release and late-commit rejection, and deterministic slot scrubbing/reclamation
   (`reclaimSlot` / `reclaimAllInactive`). Holds zero credential values and
   compiles cleanly for `aarch64-freestanding`.

This is a loopback-free local fixture and process/isolation boundary, not a
production OS sandbox: no seccomp, UID separation, arbitrary page networking,
or live credentials are used.
