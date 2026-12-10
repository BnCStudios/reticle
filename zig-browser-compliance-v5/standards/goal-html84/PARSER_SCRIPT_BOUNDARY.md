# Parser/VM continuation boundary: proposed phases, not product functionality

Reference v83 already demonstrates six script-dependent exact original trees. At
v84 the document observer still deliberately has zero execution callbacks. The
JS VM host comments require staged external effects, and the current browser tree
construction loop is synchronous over one contiguous raw token buffer. Neither
enabling the parser flag nor replaying mutations after parsing suffices.

1. **A bounded suspend/resume seam, without script execution.** Isolate a live
   tree-builder session. Emit an internal checkpoint as a script end token is
   consumed, before pulling another token. Retain insertion mode, open elements,
   the active-formatting list, current tokenizer state, and source position.
   Prove inert opt-out output and arena lifetimes against all 1,973 originals.
   Validate ownership of the mutation handle before handing it to any host.
2. **Parser-time attribute effects, not live arbitrary code.** Intern element IDs
   within the current revision; re-resolve them on the same staged graph rather
   than handing Zig/JS raw node pointers. Preflight affected node IDs and apply
   attribute updates before the parser resumes. The adoption and Noah's Ark
   witnesses need the formatting clone/equivalence lookup to observe the updated
   attributes, not an immutable source copy. No navigation, resource acquisition,
   or scripts loaded from HTML/network in this lab.
3. **Parser-time reparenting with ownership checks.** Model document-root removal
   and a retained table holding identity independently from the stack of open
   elements. Distinguish connectedness from parser stack membership. The foster
   witnesses need subsequent text and start tags to re-read the table parent from
   the live staged DOM. Check cycle rejection, stale IDs and removal ordering.
   Never rewrite the stack just because the node moved.
4. **Synchronous writing of inert data.** Model insertion-point cursors over
   stable, bounded source chunks, not a mutable concatenation array invalidating
   borrowed token and attribute slices. The input stream must preserve tokenizer
   state across chunk boundaries and insert before unread source. Stop at the first
   inserted executable script in this stage rather than silently dropping it.
5. **Reentrant script and single transaction.** Add a bounded continuation stack
   shared with the JS interpreter so inserted scripts execute before a pending
   document.write returns while the same realm stays active. Calling the VM's
   ordinary State.run recursively is not a demonstrated safe continuation.
   Distinguish fatal engine/host budget rejection (drop unpublished revision)
   from normal JavaScript exceptions (earlier ordinary DOM side effects retain
   web-observable semantics). Keep resource/authority interactions unavailable
   until separately designed and reviewed.

Report the six WPT rows separately until an actual VM resumes the same native
builder (raw source therefore remains unchanged), exact native/Chromium/upstream
all match, and failure/rollback/no-network controls pass. These stages do not
change the prior 1,950/1,973 tree status.
