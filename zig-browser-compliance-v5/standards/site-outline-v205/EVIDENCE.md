# Outline ex with an actual authenticated font: narrow v204 candidate

Physical v204. The separate shorthand hunk applies first without conflict
(combined cascade SHA 7313d614c62231d16cd675276d2d9911ab7e72374e0ef3bf81155bc2b028191a).
No shorthand parser edit here. ex is opt-in only for existing outline
math. The pinned Ahem stylesheet must participate in document intake, the
chooser must see Ahem as the first CSS family at supported weight/size,
and SHA-verified Ahem.ttf must supply actual OS/2.sxHeight. The backend
passes only metrics exactly representable on the existing px64 lattice
to the bounded affine resolver. No generic fallback, presumed 0.5em, or
default catalog inference. Existing font-size/position/line-height math
does not accept the scoped unit. Percentages/viewport/unimplemented
math retain previous refusal and no other outline paint modes change.

The unchanged pinned WPT outline-valid.html has one ex math operation:
calc(2em + 3ex). Pinned Chromium loaded the exact WPT ahem.css and font
bytes in a bounded authored fixture and executed the same operation. Its
measured x-height and outline outputs at font 10/20/40/80 were:
  x-height 8/16/32/64; width 44/88/176/352; signed offset -3/-11/-27/-59.
This replay is not the whole original WPT or an alteration of its source.

Actual v204 native intake with same authenticated asset pair and font 20
produced outline width 88 and signed offset -11, exactly equal to canonical
px paint record. Removing the stylesheet or putting an unknown font first
both refuse, retaining the already committed record. This is a targeted
ReleaseSafe fixture, not exhaustive retention or a Chromium pixel proof.
Stock launcher stack. No whole WPT enrollment, score, full renderer compile,
shared source changes, or push. The new callback touches FontBases and
Program, so run ordinary full retention and stack checks before release.
