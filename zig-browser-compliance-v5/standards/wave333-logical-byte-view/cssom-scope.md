# Physical/logical border state computed CSSOM

The typed border path now keeps style and computed color as well as
snapped width for each real physical edge. Resolve authored writing
mode and direction first (including sideways-lr reversal), expand
homogeneous logical border pairs through the existing specified
grammar, then choose winners over the actual edge. Recognize only a
source-witnessed simple target class in this adapter; real inline,
class and ID cascade priorities and declaration order stay distinct.
Use the existing color resolver for currentcolor, color inheritance,
and selected color-scheme. Existing width-only readback remains usable.

Three originals execute all 132 unchanged grouped tests, with 4,638
matched specified/computed getter observations from authenticated source
and native declaration/setter replay. Seven independent Chromium
controls and three fail-closed guards pass. 393 retained CSSOM results
stay exact; all 117 computed Zig units pass. The separate mixed border
shorthands original is held despite 44/44 pinned reference assertions;
its group expansion has not been implemented/credited.

Read-only/source CSSOM, not a claim of general DOM binding, layout,
rendering or raster parity. The probe and oracle scripts are independent
of production rendering.
