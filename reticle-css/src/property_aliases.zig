//! Older names of properties.

pub const all = [_][2][]const u8{
    .{ "grid-gap", "gap" },
    .{ "grid-row-gap", "row-gap" },
    .{ "grid-column-gap", "column-gap" },
    .{ "word-wrap", "overflow-wrap" },
} ++ prefixed;

const prefixed = blk: {
    const names = [_][]const u8{
        "align-content",
        "align-items",
        "align-self",
        "animation",
        "animation-delay",
        "animation-direction",
        "animation-duration",
        "animation-fill-mode",
        "animation-iteration-count",
        "animation-name",
        "animation-play-state",
        "animation-timing-function",
        "appearance",
        "background-clip",
        "background-origin",
        "background-size",
        "border-bottom-left-radius",
        "border-bottom-right-radius",
        "border-radius",
        "border-top-left-radius",
        "border-top-right-radius",
        "box-shadow",
        "box-sizing",
        "column-gap",
        "filter",
        "flex",
        "flex-basis",
        "flex-direction",
        "flex-flow",
        "flex-grow",
        "flex-shrink",
        "flex-wrap",
        "font-feature-settings",
        "justify-content",
        "opacity",
        "order",
        "transform",
        "transform-origin",
        "transition",
        "transition-delay",
        "transition-duration",
        "transition-property",
        "transition-timing-function",
        "user-select",
    };
    var out: [names.len][2][]const u8 = undefined;
    for (&out, names) |*alias, name| alias.* = .{ "-webkit-" ++ name, name };
    break :blk out;
};
