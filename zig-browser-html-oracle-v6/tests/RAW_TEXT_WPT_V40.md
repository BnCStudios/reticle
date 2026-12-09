# Inert raw-text, RCDATA, and script-data replay

Two parser changes are exercised here. Script-data tokenization now keeps
the separate escaped and double-escaped dash states. In particular, an
immediate closing angle bracket after the escape opener, or after additional
dashes, exits the escaped state instead of swallowing a subsequent real
script end tag and the rest of the page. Matching script names are still
ASCII-case-insensitive and delimiter-sensitive; nonmatching simple end tags
stay text. Script text is never executed.

Separately, metadata encountered after the head temporarily uses the head's
stack entry for correct placement. When its raw-text or template subtree
closes, the parser restores after-head insertion before subsequent comment,
PI, or whitespace tokens. This fixes the pinned tests3.dat:0003 ownership
of comments between a late style and a late script.

The replay verifies 62 pinned fixture blobs and inventories 1,973 cases.
It identifies 395 raw-text-tag/context records. It compares 329 and
documents 66 exclusions, including 38 intentionally unsafe or scripting-mode
records and 28 outside the active/resource or tag grammar. In particular,
no resource attributes, actual iframe contexts or external URLs are
admitted. Chromium parses exact inputs in a detached CSP-bounded harness;
it executes only the authored observation script, never the WPT script data.

Results against pinned Chromium and upstream: scriptdata01 26/26, other
document raw text 286/286, and detached fragment 17/17. The baseline was
328/329 overall; authored holdouts improve from 12/17 to 17/17. The raw-text
lane adds 225 newly observed fixture IDs to the prior report union, bringing
it to 1,657/1,973. These are tree/tokenization observations, not JavaScript
execution, CSS compliance, or complete browser parity.

Run the verifier with portable ReleaseSafe builds of both the prior and
current DOM observer (instruction_oracle_v37.zig) and both prior/current
fragment frontends (main.zig); see raw_text_wpt_v40.py --help.

References: [WHATWG script data escaped states](https://html.spec.whatwg.org/multipage/parsing.html#script-data-escaped-state)
and [after-head tree insertion mode](https://html.spec.whatwg.org/multipage/parsing.html#the-after-head-insertion-mode).
