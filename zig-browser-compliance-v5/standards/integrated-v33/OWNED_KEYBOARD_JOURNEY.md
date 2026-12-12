# Authenticated static keyboard links

The `--owned-keyboard` opt-in uses the existing authenticated, scripts-off
static root route profile. It certifies fully visible direct-body anchors in
source order. Other focusable nodes, author tab ordering, clipping, scroll to
focus, crossing into browser chrome, resize of an active keyboard owner and
scripts/events are not admitted. An authored integral inset solid outline is
required on the selected link; it is drawn normally from the actual
`:focus` cascade result. This does not implement general `:focus-visible`,
focus-within, keyboard interactions for forms, or a default UA focus ring.

Host input is `{"command":"key","revision":2,"key":"tab"}`; the key may also
be `shift_tab` or `enter`. Keyboard focus ID, when applicable, is published
in the same revision as the frame and action map. Tab has no network access.
Enter activates only the current focused link using the ordinary authenticated
navigation pipeline. Enter from BODY does not navigate; successful navigation
and reauthenticated history reload start with BODY focus, matching the
observed Chromium without BFCache. Rejected transitions are not published.

When a link is focused, a physical click inside the certified viewport but
outside all of its hit boxes returns focus to BODY and clears the outline in
one revision, without a request or history change. It uses the same held
focus painter as Tab and requires identical action geometry. A missed click
outside the viewport, with no focus owner, or after focus is already on BODY
retains the original NoNavigationHit behavior.

The gate drives actual Chromium keys against the same held HTML/CSS. It
compares focus, visible action bounds, the authored outline ink, exact GET
sequence, and first Tab after Back and Forward. No original-site or WPT
credit.
