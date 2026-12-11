# v229: ordered native Error field initialization

Ordinary native Error families share the bounded message and cause initializer
with AggregateError. Native message coercion observes the original receiver
and runs before the real (possibly inherited) cause lookup. A present cause
whose value is undefined still installs an own non-enumerable writable,
configurable property; an absent cause does not. The separate legacy DOM
profile and its existing authorization boundary are unchanged. Callable
options, Proxy and unsupported constructor aliases remain held.

Five whole untouched Test262 originals passed both required modes against
pinned Chromium; two already-passing negatives and three independent holds
were not counted. Eighteen authored controls match, two remain deliberately
unsupported. All 18,791 previous raw diagnostics reproduced unchanged.
Diagnostic VM 224/224, CLI 16/16.

CSS 2,974/40,514 (7.34%), JS 9,480/53,832 (17.61%), HTML tree
1,956/1,973 (99.14%). One of ten unchanged original scripts-off native
first frames; Bootstrap pair and 2,067 retained results unchanged.
