# Transactional local worker prototype

Linux only. Keep beside `zig-browser-live-form` and `zig-headless`. Requires Python
3.10+ and Zig 0.17.1; set `ZIG` to an absolute compiler path if needed.

```sh
./run-tests.sh
python3 -B controller.py demo
```

A fresh process group contains a trusted protocol worker and the real Zig
snapshot executable. The worker takes one of three built-in synthetic fixture
IDs, never a URL, file path, credential, executable, or caller-supplied HTML.
It uses a stripped environment, fixed executable/arguments, no network code,
fixed short input, at most 8 KiB of stdout, and resource limits for CPU time,
virtual memory, file descriptors, core dumps and regular file writes. A
shared wall-clock deadline bounds reads and exit; stdin messages are short
fixed tokens. Python sources and the Zig binary are trusted local build inputs.

The controller validates framing, JSON, tree parents and unique action handles.
It commits only after validated data, a terminal marker, EOF, and a clean
worker exit. The controller alone advances publication generations.
The demo genuinely sends SIGKILL at two deterministic checkpoints:
after worker readiness but before dispatch, and after the Zig child has
returned a complete candidate but before commit. Both preserve the exact
old snapshot object. Invalid Zig input also preserves it. A subsequent fresh
worker can publish a new generation. Tests additionally stop a real process
group with SIGSTOP and verify deadline-driven cleanup.

This is a loopback-free local fixture/process boundary, not a security
sandbox: no seccomp, UID separation, API for arbitrary pages, hostile binary
execution, crash-proof disk journal, network isolation enforcement, or exact
parity with production process models is claimed. OOM under load and controller
crash behavior are not exercised. It does not integrate Caisson or expose
credential handles.
