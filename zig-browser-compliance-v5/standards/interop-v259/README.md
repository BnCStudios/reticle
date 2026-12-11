# v259: half-precision and exact BigInt view operations; synthetic SELECT

Fixed DataView now admits real Float16 and BigInt64/BigUint64 operations using the same transaction-owned bytes. Binary16 uses direct ties-to-even from binary64; BigInt uses exact limbs and residue without a Number shortcut. Byte order and aliasing/rollback hold. No resizable or shared buffers or broader typed arrays are inferred. The expanded pin adds 66 new Test262 files (132 modes) and retains all 20,253 prior raw outcomes. The CSS score remains unchanged; no unsupported BigInt helpers contribute counts.

The narrow synthetic SELECT HR distinction corrects one remaining focused Chromium parser mismatch. All 62 prior authored/pinned matches and 59 native units remain valid.

Pinned totals: CSS 3,013/40,514 (7.44%), JS 10,305/53,832 (19.14%), HTML tree 1,956/1,973 (99.14%). The full normal renderer retains 1/10 exact scripts-off original frames and all 2,067 historical renderer records; the latest six XML-shaped HTTP controls and 16 positioned PNG authored profiles still pass.
