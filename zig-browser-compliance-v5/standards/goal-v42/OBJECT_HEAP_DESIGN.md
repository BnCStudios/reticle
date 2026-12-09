# Bounded JavaScript objects: stages on the road to 50%

## The real outcome

The JS engine must run whole families of official tests without gaining authority over page loading, device APIs, or persistent host state. At checkpoint 41 it verified 838/53,832 files. The next threshold is 5,384; the stretch threshold is 26,916, neither achieved by changing the definition of a pass. Corpus counts establish opportunity, not expected gains: Array.prototype has 2,813 files; object literals, defineProperty, and defineProperties account for 2,933 more.

### Structural search

I used the [Move 37 workflow](https://github.com/DannyMac180/skills/blob/main/move-37/SKILL.md) to check the hard design boundaries, not to manufacture a novelty label. The obvious shortcuts are banned: no browser JS outsourcing, no rewriting Test262 source to make it fit, no generic host object capability, and no exemptions for refused syntax.

| Axis | Candidate | Verdict |
|---|---|---|
| Binding time | Compute every key/set effect during parsing | Literal normalization helps. Runtime aliases and late writes make parse-time object state unsound. |
| Representation | Owned typed handles plus a sparse array-index store | Used as the smallest real baseline. Preserves a missing index, explicit undefined, identity, and allocation limits. Not itself a clever shortcut. |
| Agency | Let the orchestrator emulate object properties over host callbacks | Rejected. It would weaken private state boundaries and turn a language feature into an external side effect. |
| Contract | Separate primitive-only host calls from script-internal object construction | Retain. Objects can participate in real JS semantics without ever becoming mutable host capabilities. |
| Mechanism | Treat each script run like an isolated transaction, with object roots and effects committed only on success | Reuse existing VM transaction and validate with a failure after a write. This avoids building separate rollback for each language feature. |

The direct move is a bounded owned data heap. The upstream move is to pin and rank real feature-family cases before broadening them. The strongest combination here is to make the heap transaction and the host boundary one invariant: script state can mutate and alias, but a failed script cannot publish new state and a host cannot receive or fabricate a heap reference. Do not call this general object compatibility. A future journal and reachability collector can replace the reference implementation without changing the script contract.

## Stages and hard checks

1. **Identity and sparse own properties.** Run ordinary record and literal array shapes, computed permitted keys, alias writes, array length growth/truncation, and holes vs undefined. Fail atomically on capacity, unsupported objects or untrusted values. Actual corpus cases remain source- and mode-verified.
2. **Labels and object escape boundaries.** Expose only a type label, never a heap address, in the public CLI. A host callback cannot receive or return arbitrary object identities; inspect native equality entirely within the language.
3. **Receiver-aware callable values.** Make direct JS callbacks and lexical capture real before counting callback-based Array methods. Validate invocation order, early returns, holes, and mutation while iterating.
4. **Descriptors and prototype semantics.** Define own properties before broadening getters, enumeration, constructors, classes, and prototype lookup. Array length/index invariants must hold under actual descriptors and deletes. See [ECMAScript ordinary and exotic objects](https://tc39.es/ecma262/multipage/ordinary-and-exotic-objects-behaviours.html).
5. **Scale real tests.** Select exact families with measured missing features. Preserve source hashes, required mode/error phases, unsupported receipts and a unique-file union between checkpoints.

This checkpoint is a reversible first implementation of stages 1 and 2, not a final object architecture or a numerical pathway promise for every file in the large families.
