# Stock first-frame DPR-1 border snapping

The renderer's proved device-scale-one profile snaps fractional positive
border widths to a device pixel if below one and otherwise down to the
nearest device pixel. This only changes used border width; it does not
round positions, padding, margins, or other authored CSS lengths. Nine
authored 1x Chromium fixtures match both computed widths and all rendered
RGB pixels, including the 4.8px to 4px boundary.

The exact dashboard proceeds past its generated triangle's fractional
border width and still refuses its 4.08px authored inline margin
(4.078125px used in pinned Chromium). Neither the native Dashboard nor
an original WPT is credited.
