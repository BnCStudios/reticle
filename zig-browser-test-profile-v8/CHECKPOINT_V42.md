# Zig browser checkpoint 42: ordinary data objects and sparse arrays

**868/53,832 pinned standalone Test262 files verified (1.612%)**, up 30 from checkpoint 41. The intermediate 10% milestone is **5,384 files** (4,516 remaining); 50% is **26,916 files** (26,048 remaining). Count unique original files, not modes, support files, or authored cases.

## Real execution changes

- A bounded, owned heap gives ordinary data objects and arrays stable identity inside the VM. Aliases observe the same real writes; nested data and BigInts survive successfully committed transactions.
- Array length is independent of heap capacity. Sparse array holes remain distinguishable from explicitly set undefined values. Logical array length can grow without allocating an entry for every index; shortening removes actual out-of-range index properties and preserves ordinary named properties.
- Scoped own data reads and writes, bracket and dot access, identity, safe compound assignment, typeof, Array.isArray, Object.hasOwn, in, and deletion work in the admitted lane. A property assignment retains its original receiver and key across right-hand-side evaluation.
- Heap writes roll back on script failure, including nested allocations. Heap exhaustion fails within explicit bounds. Raw object references cannot be supplied to or fabricated by host callbacks. CLI object output exposes a type label, not a pointer or a mutable instance.
- Full prototypes, accessors, general property descriptors, first-class functions/closures, implicit object coercion, unbounded allocation and garbage collection are still outside this profile. The VM implements data objects; it is not a generic untrusted-script sandbox.

## Evidence

- 26/32 new exact aggregate files at the same standalone pin matched pinned Chromium across all required modes. Six remain unverified: unsupported implicit object coercion and assertions that require passing a raw object through the restricted host boundary. Before the change the same engine gate verified 0/32.
- Four additional exact delete files match across seven required modes. All 30 files are disjoint from the earlier 838, with path, raw SHA256 and Git blob checked. Six authored aggregate probes in both modes and two delete probes in both modes pass; authored controls are not in the numerator.
- Frozen 399/399 preserved. The wider 814-file, 1,603-mode checkpoint-41 closed run retained all 722 prior verified files with identical dispositions. Other previously checked lanes separately retained 34 function, 20 exception, 10 primitive string, and 117 exact-migrated files.
- Native ReleaseSafe core: 66 Zig, 15 CLI, freestanding AArch64. Existing styled runtime: 36 CLI, 13 Zig and the three real loopback navigation cases; 17/17 build steps. Prior CSS/HTML full scores are not recomputed by this JS-only checkpoint.

The architecture choices and invariants are in OBJECT_HEAP_DESIGN.md. Next: make ordinary objects and callbacks usable together with real Array methods, preserve receiver and prototype semantics, and extend exact official test admission without relaxing the host boundary.
