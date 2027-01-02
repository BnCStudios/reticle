//! The values that each longhand accepts.

const std = @import("std");
const syntax = @import("syntax.zig");
const logical = @import("../logical.zig");
const property_table = @import("../property_table.zig");

const color = "<color>";
const line_style = "none | hidden | dotted | dashed | solid | double | groove | ridge | inset | outset";
const line_width = "thin | medium | thick | <length [0,]>";
const radius = "<length-percentage [0,]>{1,2}~";
const sizing = "min-content | max-content | fit-content | stretch | -webkit-fill-available | -webkit-min-content | -webkit-max-content | -webkit-fit-content | <length-percentage [0,]>";
const size = "auto | " ++ sizing;
const max_size = "none | " ++ sizing;
const inset = "auto | <length-percentage>";
const padding = "<length-percentage [0,]>";
const overflow = "visible | hidden | scroll | auto | clip | overlay";
const box = "border-box | padding-box | content-box";

const position = "center | start | end | flex-start | flex-end";
const self_position = position ++ " | self-start | self-end";
const baseline = "<first-baseline> | [ last baseline ]";
const distribution = "space-between | space-around | space-evenly | stretch";
const safety = "[ safe | unsafe ]? ";

const names = "'[' <line-name>+ ']'";
const breadth = "<length-percentage [0,]> | min-content | max-content | auto";
const flexible = breadth ++ " | <flex [0,]>";
const fixed = "<length-percentage [0,]> | minmax( <length-percentage [0,]> , [ " ++ flexible ++ " ] ) | minmax( [ " ++ breadth ++ " ] , <length-percentage [0,]> )";
const track = flexible ++ " | minmax( [ " ++ breadth ++ " ] , [ " ++ flexible ++ " ] ) | fit-content( <length-percentage [0,]> )";
const automatic = "repeat( [ auto-fill | auto-fit ] , [ " ++ names ++ "? [ " ++ fixed ++ " ] ]+ " ++ names ++ "? )";
const some_fixed = "[ " ++ names ++ "? [ " ++ fixed ++ " | repeat( <integer [1,]> , [ " ++ names ++ "? [ " ++ fixed ++ " ] ]+ " ++ names ++ "? ) ] ]*";
const tracks = "none | [ [ " ++ names ++ "? [ " ++ track ++ " | repeat( <integer [1,]> , [ " ++ names ++ "? [ " ++ track ++ " ] ]+ " ++ names ++ "? ) ] ]+ " ++ names ++ "? ]" ++
    " | [ " ++ some_fixed ++ " " ++ names ++ "? " ++ automatic ++ " " ++ some_fixed ++ " " ++ names ++ "? ]" ++
    " | [ subgrid [ " ++ names ++ " | repeat( [ <integer [1,]> | auto-fill ] , " ++ names ++ "+ ) ]* ]";
const auto_tracks = "[ " ++ track ++ " ]+";
const line = "auto | <line-name> | [ [ <integer [1,]> | <integer [,-1]> ] && <line-name>? ] | [ span && [ <integer [1,]> || <line-name> ] ]";

const shadow_lengths = "<length>{2} <length [0,]>?";

const translate = "translate( <length-percentage> [ , <length-percentage> ]? ) | translate3d( <length-percentage> , <length-percentage> , <length> )";
const paint = "none | context-fill | context-stroke | <color> | [ <url> [ none | <color> ]? ]";
const time_list = "<time>#";
const easing = "ease | ease-in | ease-out | ease-in-out | linear | step-start | step-end | <linear-easing> | " ++
    "cubic-bezier( <number [0,1]> , <number> , <number [0,1]> , <number> ) | " ++
    "<steps>";
const blend_mode = "normal | multiply | screen | overlay | darken | lighten | color-dodge | color-burn | hard-light | soft-light | difference | exclusion | hue | saturation | color | luminosity";
const counter_style = "disc | circle | square | decimal | decimal-leading-zero | lower-roman | upper-roman | lower-greek | lower-latin | upper-latin | lower-alpha | upper-alpha | " ++
    "disclosure-open | disclosure-closed | <custom-ident> | symbols( [ cyclic | numeric | alphabetic | symbolic | fixed ]? [ <string> | <image> ]+ )";

const table = .{
    .{ size, .{ "width", "height", "min-width", "min-height" } },
    .{ max_size, .{ "max-width", "max-height" } },
    .{ "auto | [ auto? && <ratio> ]", .{"aspect-ratio"} },
    .{ "content-box | border-box", .{"box-sizing"} },
    .{ "fill | contain | cover | none | scale-down", .{"object-fit"} },
    .{ "<position>", .{"object-position"} },
    .{ inset, .{ "margin-top", "margin-right", "margin-bottom", "margin-left", "top", "right", "bottom", "left" } },
    .{ padding, .{ "padding-top", "padding-right", "padding-bottom", "padding-left" } },
    .{ "none | contents | block | inline | inline-block | list-item | flow-root | flex | inline-flex | grid | inline-grid | table | inline-table | table-row-group | table-header-group | " ++
        "table-footer-group | table-row | table-cell | table-column-group | table-column | table-caption | ruby | ruby-text | math | -webkit-box | -webkit-inline-box | -webkit-flex | " ++
        "-webkit-inline-flex | <display-pair>", .{"display"} },
    .{ "static | relative | absolute | fixed | sticky", .{"position"} },
    .{ "auto | <integer>", .{"z-index"} },
    .{ "none | left | right | inline-start | inline-end", .{"float"} },
    .{ "none | left | right | both | inline-start | inline-end", .{"clear"} },
    .{ overflow, .{ "overflow-x", "overflow-y" } },
    .{ "visible | hidden | collapse", .{"visibility"} },
    .{ "ltr | rtl", .{"direction"} },
    .{ "horizontal-tb | vertical-rl | vertical-lr | sideways-rl | sideways-lr | lr | lr-tb | rl | rl-tb | tb | tb-rl", .{"writing-mode"} },
    .{ "mixed | upright | sideways", .{"text-orientation"} },

    .{ "row | row-reverse | column | column-reverse", .{"flex-direction"} },
    .{ "nowrap | wrap | wrap-reverse", .{"flex-wrap"} },
    .{ "<number [0,]>", .{ "flex-grow", "flex-shrink" } },
    .{ "auto | content | " ++ sizing, .{"flex-basis"} },
    .{ "<integer>", .{"order"} },
    .{ "normal | " ++ distribution ++ " | [ " ++ safety ++ "[ " ++ position ++ " | left | right ] ]", .{"justify-content"} },
    .{ "normal | " ++ distribution ++ " | <first-baseline> | [ " ++ safety ++ "[ " ++ position ++ " ] ]", .{"align-content"} },
    .{ "normal | stretch | " ++ baseline ++ " | [ " ++ safety ++ "[ " ++ self_position ++ " ] ]", .{"align-items"} },
    .{ "normal | stretch | " ++ baseline ++ " | [ " ++ safety ++ "[ " ++ self_position ++ " | left | right ] ] | [ legacy || [ left | right | center ] ]", .{"justify-items"} },
    .{ "auto | normal | stretch | anchor-center | " ++ baseline ++ " | [ " ++ safety ++ "[ " ++ self_position ++ " ] ]", .{"align-self"} },
    .{ "auto | normal | stretch | anchor-center | " ++ baseline ++ " | [ " ++ safety ++ "[ " ++ self_position ++ " | left | right ] ]", .{"justify-self"} },
    .{ "normal | <length-percentage [0,]>", .{ "row-gap", "column-gap" } },

    .{ tracks, .{ "grid-template-rows", "grid-template-columns" } },
    .{ "none | <grid-areas>", .{"grid-template-areas"} },
    .{ auto_tracks, .{ "grid-auto-rows", "grid-auto-columns" } },
    .{ "<row-dense> | [ [ row | column ] || dense ]", .{"grid-auto-flow"} },
    .{ line, .{ "grid-row-start", "grid-row-end", "grid-column-start", "grid-column-end" } },

    .{ color, .{ "color", "background-color", "border-top-color", "border-right-color", "border-bottom-color", "border-left-color", "outline-color", "text-decoration-color", "stop-color" } },
    .{ "auto | <color>", .{"caret-color"} },
    .{ "[ none | <image> ]#", .{"background-image"} },
    .{ "<shifted-position>#", .{"background-position"} },
    .{ "<background-size>#", .{"background-size"} },
    .{ "<repeat-style>#", .{"background-repeat"} },
    .{ "[ scroll | fixed | local ]#", .{"background-attachment"} },
    .{ "[ " ++ box ++ " ]#", .{"background-origin"} },
    .{ "[ " ++ box ++ " | text ]#", .{"background-clip"} },

    .{ line_width, .{ "border-top-width", "border-right-width", "border-bottom-width", "border-left-width", "outline-width" } },
    .{ line_style, .{ "border-top-style", "border-right-style", "border-bottom-style", "border-left-style" } },
    .{ "auto | none | dotted | dashed | solid | double | groove | ridge | inset | outset", .{"outline-style"} },
    .{ "auto | rect( [ auto | <length> ] , [ auto | <length> ] , [ auto | <length> ] , [ auto | <length> ] ) | rect( [ auto | <length> ]{4} )", .{"clip"} },
    .{ "<length>", .{"outline-offset"} },
    .{ radius, .{ "border-top-left-radius", "border-top-right-radius", "border-bottom-right-radius", "border-bottom-left-radius" } },
    .{ "none | [ <color>? && <length>{2} [ <length [0,]> <length>? ]? && inset? ]#", .{"box-shadow"} },
    .{ "none | [ <color>? && [ " ++ shadow_lengths ++ " ] ]#", .{"text-shadow"} },
    .{ "none | <image>", .{ "border-image-source", "list-style-image" } },
    .{ "<number-percentage [0,]>{1,4} && fill?", .{"border-image-slice"} },
    .{ "[ auto | <number [0,]> | <length-percentage [0,]> ]{1,4}~", .{"border-image-width"} },
    .{ "[ <number [0,]> | <length [0,]> ]{1,4}~", .{"border-image-outset"} },
    .{ "[ stretch | repeat | round | space ]{1,2}~", .{"border-image-repeat"} },

    .{ "normal | [ [ light | dark | <scheme-name> ]+ && only? ]", .{"color-scheme"} },
    .{ "left | right | center | justify | start | end | -webkit-left | -webkit-right | -webkit-center | -webkit-match-parent", .{"text-align"} },
    .{ "<length-percentage> && hanging? && each-line?", .{"text-indent"} },
    .{ "normal | <length-percentage>", .{ "letter-spacing", "word-spacing" } },
    .{ "<number [0,]> | <length [0,]>", .{"tab-size"} },
    .{ "normal | <number [0,]> | <length-percentage [0,]>", .{"line-height"} },
    .{ "none | spelling-error | grammar-error | [ underline || overline || line-through || blink ]", .{"text-decoration-line"} },
    .{ "solid | double | dotted | dashed | wavy", .{"text-decoration-style"} },
    .{ "auto | from-font | <length-percentage>", .{"text-decoration-thickness"} },
    .{ "clip | ellipsis | <string>", .{"text-overflow"} },
    .{ "none | capitalize | uppercase | lowercase | math-auto", .{"text-transform"} },
    .{ "normal | pre | nowrap | pre-wrap | pre-line | break-spaces", .{"white-space"} },
    .{ "normal | break-all | keep-all | break-word | auto-phrase", .{"word-break"} },
    .{ "normal | break-word | anywhere", .{"overflow-wrap"} },
    .{ "baseline | sub | super | top | text-top | middle | bottom | text-bottom | -webkit-baseline-middle | <length-percentage>", .{"vertical-align"} },
    .{ "none | normal | [ <content-part>+ [ / <content-part>+ ]? ]", .{"content"} },
    .{ "none | [ <counter-name> <integer>? ]+", .{ "counter-increment", "counter-reset", "counter-set" } },
    .{ "auto | none | [ <string> <string> ]+", .{"quotes"} },
    .{ "inside | outside", .{"list-style-position"} },
    .{ "none | <string> | " ++ counter_style, .{"list-style-type"} },
    .{ "separate | collapse", .{"border-collapse"} },
    .{ "<length [0,]>{1,2}~", .{"border-spacing"} },
    .{ "top | bottom", .{"caption-side"} },
    .{ "show | hide", .{"empty-cells"} },
    .{ "auto | fixed", .{"table-layout"} },

    .{ "<family>#", .{"font-family"} },
    .{ "xx-small | x-small | small | medium | large | x-large | xx-large | xxx-large | -webkit-xxx-large | smaller | larger | math | <length-percentage [0,]>", .{"font-size"} },
    .{ "normal | italic | [ oblique <angle [-90,90]>? ]", .{"font-style"} },
    .{ "normal | bold | bolder | lighter | <number [1,1000]>", .{"font-weight"} },
    .{ "normal | ultra-condensed | extra-condensed | condensed | semi-condensed | semi-expanded | expanded | extra-expanded | ultra-expanded | <percentage [0,]>", .{"font-stretch"} },
    .{ "none | from-font | <number [0,]>", .{"font-size-adjust"} },
    .{ "normal | small-caps | all-small-caps | petite-caps | all-petite-caps | unicase | titling-caps", .{"font-variant-caps"} },
    .{ "normal | none | [ [ common-ligatures | no-common-ligatures ] || [ discretionary-ligatures | no-discretionary-ligatures ] || [ historical-ligatures | no-historical-ligatures ] || [ contextual | no-contextual ] ]", .{"font-variant-ligatures"} },
    .{ "normal | [ [ lining-nums | oldstyle-nums ] || [ proportional-nums | tabular-nums ] || [ diagonal-fractions | stacked-fractions ] || ordinal || slashed-zero ]", .{"font-variant-numeric"} },
    .{ "normal | [ [ jis78 | jis83 | jis90 | jis04 | simplified | traditional ] || [ full-width | proportional-width ] || ruby ]", .{"font-variant-east-asian"} },
    .{ "normal | historical-forms", .{"font-variant-alternates"} },
    .{ "normal | sub | super", .{"font-variant-position"} },
    .{ "normal | text | emoji | unicode", .{"font-variant-emoji"} },
    .{ "normal | <string>", .{"font-language-override"} },
    .{ "auto | normal | none", .{"font-kerning"} },
    .{ "auto | none", .{"font-optical-sizing"} },
    .{ "normal | [ <string> [ <integer [0,]> | on | off ]? ]#", .{"font-feature-settings"} },
    .{ "normal | [ <string> <number> ]#", .{"font-variation-settings"} },

    .{ "<share>", .{ "opacity", "fill-opacity", "stroke-opacity", "stop-opacity" } },
    .{ "none | [ " ++ translate ++ " | translateX( <length-percentage> ) | translateY( <length-percentage> ) | translateZ( <length> ) | " ++
        "scale( <share> [ , <share> ]? ) | scaleX( <share> ) | scaleY( <share> ) | scaleZ( <share> ) | scale3d( <share> , <share> , <share> ) | " ++
        "rotate( <zero-angle> ) | rotateX( <zero-angle> ) | rotateY( <zero-angle> ) | rotateZ( <zero-angle> ) | rotate3d( <number> , <number> , <number> , <zero-angle> ) | " ++
        "skew( <zero-angle> [ , <zero-angle> ]? ) | skewX( <zero-angle> ) | skewY( <zero-angle> ) | " ++
        "matrix( <number> [ , <number> ]{5} ) | matrix3d( <number> [ , <number> ]{15} ) | perspective( [ none | <length [0,]> ] ) ]+", .{"transform"} },
    .{ "<transform-origin>", .{"transform-origin"} },
    .{ "none | <scale>", .{"scale"} },
    .{ "none | <rotation>", .{"rotate"} },
    .{ "none | <translation>", .{"translate"} },
    .{ "none | [ blur( <length [0,]>? ) | brightness( <number-percentage [0,]>? ) | contrast( <number-percentage [0,]>? ) | grayscale( <fraction [0,]>? ) | " ++
        "invert( <fraction [0,]>? ) | opacity( <fraction [0,]>? ) | saturate( <number-percentage [0,]>? ) | sepia( <fraction [0,]>? ) | " ++
        "hue-rotate( <zero-angle>? ) | drop-shadow( [ <color>? && [ " ++ shadow_lengths ++ " ] ] ) | <url> ]+", .{"filter"} },
    .{ blend_mode ++ " | plus-lighter | plus-darker", .{"mix-blend-mode"} },
    .{ "auto | isolate", .{"isolation"} },

    .{ "none | <property-name>#", .{"transition-property"} },
    .{ "<time [0,]>#", .{"transition-duration"} },
    .{ time_list, .{ "transition-delay", "animation-delay" } },
    .{ "[ " ++ easing ++ " ]#", .{ "transition-timing-function", "animation-timing-function" } },
    .{ "[ none | <animation-name> ]#", .{"animation-name"} },
    .{ "[ normal | allow-discrete ]#", .{"transition-behavior"} },
    .{ "[ auto | <time [0,]> ]#", .{"animation-duration"} },
    .{ "[ infinite | <number [0,]> ]#", .{"animation-iteration-count"} },
    .{ "[ normal | reverse | alternate | alternate-reverse ]#", .{"animation-direction"} },
    .{ "[ none | forwards | backwards | both ]#", .{"animation-fill-mode"} },
    .{ "[ running | paused ]#", .{"animation-play-state"} },

    .{ "none | <container-name>+", .{"container-name"} },
    .{ "normal | [ [ size | inline-size ] || scroll-state ]", .{"container-type"} },

    .{ "[ <cursor-image> , ]* [ auto | default | none | context-menu | help | pointer | progress | wait | cell | crosshair | text | vertical-text | alias | copy | move | no-drop | not-allowed | " ++
        "grab | grabbing | -webkit-grab | -webkit-grabbing | e-resize | n-resize | ne-resize | nw-resize | s-resize | se-resize | sw-resize | w-resize | ew-resize | ns-resize | nesw-resize | " ++
        "nwse-resize | col-resize | row-resize | all-scroll | zoom-in | zoom-out | -webkit-zoom-in | -webkit-zoom-out ]", .{"cursor"} },
    .{ "auto | none | visiblepainted | visiblefill | visiblestroke | visible | painted | fill | stroke | bounding-box | all", .{"pointer-events"} },
    .{ "auto | text | none | all", .{"user-select"} },
    .{ "none | auto | button | checkbox | listbox | menulist | menulist-button | meter | progress-bar | push-button | radio | searchfield | " ++
        "slider-horizontal | square-button | textarea | textfield", .{"appearance"} },

    .{ paint, .{ "fill", "stroke" } },
    .{ "nonzero | evenodd", .{"fill-rule"} },
    .{ "<number [0,]> | <length-percentage [0,]>", .{"stroke-width"} },
    .{ "none | <dashes>", .{"stroke-dasharray"} },
    .{ "<number> | <length-percentage>", .{"stroke-dashoffset"} },
    .{ "<number [0,]>", .{"stroke-miterlimit"} },
    .{ "butt | round | square", .{"stroke-linecap"} },
    .{ "miter | round | bevel", .{"stroke-linejoin"} },
    .{ "start | middle | end", .{"text-anchor"} },
};

const Entry = struct { []const u8, *const syntax.Node };

const by_name = std.StaticStringMap(*const syntax.Node).initComptime(entries: {
    @setEvalBranchQuota(2_000_000);
    var out: []const Entry = &.{};
    for (table) |row| {
        const node = syntax.parse(row[0]);
        for (row[1]) |name| {
            out = out ++ &[_]Entry{.{ name, node }};
            for (logical.all) |longhand| {
                if (std.mem.eql(u8, longhand.physical[0], name)) out = out ++ &[_]Entry{.{ longhand.name, node }};
            }
        }
    }
    break :entries out[0..out.len].*;
});

comptime {
    @setEvalBranchQuota(2_000_000);
    for (property_table.longhands) |name| {
        if (!by_name.has(name)) @compileError("no syntax for the values of " ++ name);
    }
}

pub fn of(longhand: []const u8) *const syntax.Node {
    return by_name.get(longhand).?;
}
