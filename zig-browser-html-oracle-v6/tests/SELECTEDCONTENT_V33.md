# Customizable select: initial document tree

The detailed document oracle now reflects the initial single selection in an
HTML `selectedcontent` descendant. It prefers the last explicitly selected
option; otherwise a single-row select chooses its first enabled option. Rich
subtrees are cloned as nodes rather than flattened to text. Clones consume the
existing node budget and carry no authored start-tag span; their source option
and its original nodes are unchanged. The clone traversal excludes the
resource-capable element categories identified in the specification and does
not make any DOM, JavaScript or network operations. This is not a sanitizer.

The closed replay verifies all fixture blob identities at the original WPT
pin and admits only inert document records that add `selectedcontent` to the
existing inert tag grammar. It executes no upstream scripts or resources.
The four admitted upstream cases cover default selection, rich formatting and
subtree reconstruction, default from several options, and explicit selection.
The prior document and fragment denominators remain separate.

This checkpoint models the detailed static document projection only. It does
not implement live selection, dynamic updates, fragments, or rendering.
Pinned Chromium preserves authored selectedcontent when no option is selected,
and for `multiple`; the current HTML Standard specifies clearing or multi-option
cloning respectively. These holdouts document the observed Chromium boundary
rather than claiming current-spec support for these cases.

Reference: [WHATWG selectedcontent](https://html.spec.whatwg.org/multipage/form-elements.html#the-selectedcontent-element).

Run the oracle with portable ReleaseSafe builds of the prior and candidate
trees:

```sh
python -B zig-browser-html-oracle-v6/tests/selectedcontent_wpt.py \
  --source "$WPT_GIT_CHECKOUT" --source-files "$PINNED_WPT_FILES" \
  --chromium "$PINNED_CHROMIUM" --baseline "$PRIOR_HTML_ORACLE" \
  --candidate "$CANDIDATE_HTML_ORACLE" --output selectedcontent-v33.json
```

Observed: upstream WPT 0/4 → 4/4 against both references; authored Chromium
holdouts 7/16 → 16/16. The separate frozen 1,109-case document report and
174-case fragment report are byte-identical to the earlier reports.
