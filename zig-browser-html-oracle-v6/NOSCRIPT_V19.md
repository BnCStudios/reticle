# Scripting-disabled head noscript recovery

The Zig HTML tree builder now follows a separate bounded insertion path when
an HTML `noscript` is a direct child of the document head. It preserves
whitespace and metadata permitted in that state, ignores disallowed head and
nested noscript tokens, and reprocesses other starts after implicitly closing
the noscript. A mixed decoded whitespace/text run keeps its leading whitespace
in the noscript and resumes body insertion for the rest. Raw-text metadata
processing stays with its own tokenizer state. Body noscript remains ordinary
markup in this inert parser. These are tree-construction changes only:
scripts are never run and this does not add fetches or active DOM behavior.

The rules come from the [WHATWG in-head-noscript insertion mode](https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-inheadnoscript).
The independent comparison inventories the 18 committed `noscript01.dat`
fixtures and verifies the exact blob at the pinned WPT commit. It runs only
15 cases admitted by a closed input grammar. The three metadata cases
containing bgsound, link, or meta remain excluded. The style fixture is
enrolled only with its fixed harmless literal payload. Chromium parses the
allowed fixtures with detached, scripting-disabled DOMParser and Zig runs
its normal detailed document snapshot. Six authored checks separately
exercise body noscript, ignored nesting, entity-decoded whitespace and
literal encoded markup. No upstream active script or external URL is run.
Comments and doctype nodes are not scored, only element/text, parent,
namespaces and attributes.

Reproduce with the pinned Zig toolchain on baseline and candidate sources
using `zig build audit install -Doptimize=ReleaseSafe -Dcpu=baseline`, then
run `../zig-browser-compliance-v5/standards/html_noscript_v19.py` with those
installed binaries and the existing pinned Chromium and WPT source.
Use the unmodified checkpoint-18 baseline source, not an old cloud binary
compiled for a different machine. The older frozen HTML document and
fragment inventories are still scored separately, with no cases added,
removed, or reclassified.


On the same 15 enrolled WPT fixtures, checkpoint 18 matched **10/15** and
checkpoint 19 matches **15/15** against both Chromium and upstream. The
separate six authored controls moved **2/6 → 6/6** against Chromium. The
document and fragment regression reports did not change byte-for-byte.
