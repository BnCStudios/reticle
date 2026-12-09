# Pinned Test262 own-property, descriptor and prototype replay

The fixed inventory is 53,832 standalone sources at Test262 revision 169bb1606b2fa39589677883e833eb5ebf210cd9. The runner checks original unchanged Git blob bytes, admits only a closed classic-script grammar, and counts a source only when both Zig and pinned Chromium pass every metadata-required mode. No checkout path, positive assertion, fixture body, or reference result is replaced. Unsupported behavior stays in the full result with exact phases and error names.

The full profile includes native ordinary data descriptors, property-key probes, the standard own predicates and explicit bounded prototype actions. It admits the pinned property helper only when the fixture asks for it. Chromium runs exact SHA-verified upstream helper scripts in isolated realms; native opts in with the separate property-helper diagnostics flag on those fixtures only. Validating metadata, reading the actual property, performing reversible writes, performing the requested destructive/configurable deletion, and restoring the original descriptor when requested are genuine engine operations. Explicit authored controls check positive results and verify that a false writable claim fails both engines. Runtime assert count, not the number of syntactic branches, is compared independently.

Regenerate and replay using the pinned Git database, pinned Headless Shell file and the exact standalone release binary:

```sh
D=zig-browser-compliance-v5/standards/goal-v45
python -B "$D/descriptor-corpus.py" --repo wide-test262-source \
  --profile full-data --inventory-only --output "$D/descriptor-full-final-inventory.json"

python -B "$D/descriptor-corpus.py" --repo wide-test262-source \
  --profile full-data --sealed-inventory "$D/descriptor-full-final-inventory.json" \
  --harness "$H" --chromium "$CHROME" --verify-controls \
  --prior-ids "$D/descriptor-prior-ids.json" --output "$D/descriptor-full-final.json"
```

The broader profiles add no arbitrary callback, async/module script, ambient host access or synthesised conformance fixture. Accessor descriptors, held-out dynamic methods and unsupported inherited global builtins are separate work.

When the canonical engine includes ordered Object.values/Object.entries, use
`--profile with-values-entries` and the matching
`descriptor-enumerate-inventory.json` census instead. This is a superset of the
full-data profile; never add its count to the full-data count.
