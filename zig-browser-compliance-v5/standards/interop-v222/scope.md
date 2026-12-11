# v222: native Iterator.zip

Native bounded iteration implements the shortest, longest, and strict
modes, ordered evaluation, padding, and reverse close with the proper
abrupt-completion precedence. The private transactional heap and
existing dispatch guards remain in use. Reentrant closing distinguishes
an unstarted helper, already marked complete, from an executing helper.
No product flag, object limit, or stack default changed.

Pinned Chromium passed all 76 modes across the 38 original Test262
files. Native passed 36 modes. Six modes of three older false positives
are excluded because the prior engine could pass by throwing without
implementing zip. Only 15 new whole files, 30 exact modes with native
assertions, receive credit. All 18,479 prior raw native modes remained
unchanged. Authored 22/22, normal CLI 16/16, VM diagnostic 209/209 with
the existing 64 MiB soft stack.

Pinned score: CSS 2,960/40,514 (7.31%), JS 9,334/53,832 (17.34%),
HTML tree 1,956/1,973 (99.14%). Scope is frozen suite coverage, not
overall browser compatibility.

Combined browser integrity: 348 cascade, 379 intake, 127 layout;
all 2,067 retained outcomes unchanged. Bootstrap remains 1/10 frozen
original first frames with scripts off; no current Vercel frame.
