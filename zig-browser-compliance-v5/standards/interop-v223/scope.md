# v223: object literal prototype setter

The ECMAScript colon-form, noncomputed `__proto__` definition on a
fresh object now inserts its own prototype edge when its value is a
native object or null. Other primitive values leave the default
prototype intact after expression evaluation. Quoted static names
participate in duplicate detection; computed property keys and
shorthand remain ordinary keys. A duplicate is an early syntax error,
even in inactive code. Callable identities not representable as graph
edges still refuse. Existing assignment and host guards are unchanged.

The pinned Chromium matrix used 46 original Test262 files (92 modes).
36 previously unsupported whole originals passed natively in both modes:
35 assertion-bearing positives and one actual parse negative. An
eligible Iterator.includes test still runs into the existing object
limit; reference disagreements and existing false positives are held.
18,509 previously derived native raw-mode results were unchanged.
CLI 16/16 and diagnostic VM 211/211. Eighteen authored cases match
Chromium; two deliberate callable boundary holds are not parity.

Pinned suite coverage: CSS 2,960/40,514 (7.31%), JavaScript
9,370/53,832 (17.41%), HTML tree 1,956/1,973 (99.14%). These are not
browser-wide compatibility totals. All 2,067 retained render results
were unchanged. One meaningful original of ten rendered with scripts
off and unchanged captured inputs. The paired visual gate holds both
Bootstrap outputs byte-identical. Cascade 348, intake 379, layout 127.
