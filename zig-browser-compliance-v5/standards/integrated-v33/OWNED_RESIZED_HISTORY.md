# Resized viewport and owned history

`--owned-auto-restore` opts into the automatic-scroll history mode for the
existing authenticated static `--owned-scroll` route set. The prior manual
history profile continues to reload at the top. The CLI's history commands
do not add URL, script, or route authority.

Back and Forward reacquire the offered document and stylesheet and check
their original route pins. The current viewport determines the newly
certified scroll range. Each history entry remembers its effective root
scroll offset; automatic travel restores that to the new legal range.
The staged replacement is published only after exact paint and actions have
been constructed at the restored offset. Refusal changes neither index nor
revision nor any visible state. This is not a BFCache, JavaScript history API,
trusted script realm restoration, or nested scroll state restoration.

The same authored HTML and CSS run in pinned Chromium and the shipping CLI:
450×240 → 380×420, navigate by physical hit to an independently scrolled
page, then resize to 380×480 before Back and Forward. Auto Back clamps
the first entry's y260 to the current y200 maximum. Auto Forward restores
the second entry's y80 (instead of reloading at zero). Manual mode stays at
y0/y0. The gate checks all observed action and paint bounds, stale input,
miss at an obsolete physical y, and the exact ordered successful GETs.
A digest-mismatched same-route CSS response is additionally refused without
publishing a history update. No original-site or WPT credit.
