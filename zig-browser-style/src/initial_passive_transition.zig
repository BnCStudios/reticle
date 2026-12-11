//! Declaration grammar for an immutable first frame, NOT a transition
//! sampler. Retain metadata in the compiled source: no previous style,
//! CSSOM view, timeline, @starting-style or navigation may use this proof.
const std = @import("std");
const cssom = @import("cssom_values.zig");
const vars = @import("variables.zig");
const conditional = @import("conditional_value.zig");
const spaces = " \t\r\n\x0c";

pub fn property(raw: []const u8) ?[]const u8 {
    const webkit = std.ascii.startsWithIgnoreCase(raw, "-webkit-");
    const name = if (webkit) raw[8..] else raw;
    for ([_][]const u8{
        "transition",       "transition-property", "transition-duration", "transition-timing-function",
        "transition-delay", "transition-behavior",
    }) |candidate| {
        if (webkit and std.mem.eql(u8, candidate, "transition-behavior")) continue;
        if (std.ascii.eqlIgnoreCase(name, candidate)) return candidate;
    }
    return null;
}

pub fn provesSyntax(key: []const u8, raw: []const u8) bool {
    if (raw.len == 0 or raw.len > vars.max_tokens) return false;
    const scan = conditional.inspect(raw) catch return false;
    if (!scan.has_var) return direct(key, raw);
    // Accept bounded whole-value var chains; neither arbitrary substitute-
    // then-tokenize expressions nor CSS functions with an env()/attr()
    // dependency are needed in the immutable profile. A variable can
    // compute to either a valid transition tuple or the initial tuple.
    // Neither may modify an initial frame in this timeline-free lane.
    return varChain(key, std.mem.trim(u8, raw, spaces), 0);
}

fn direct(key: []const u8, raw: []const u8) bool {
    return switch (cssom.specified(key, raw)) {
        .valid => true,
        .invalid => false,
        .unsupported => std.mem.eql(u8, key, "transition-property") and longPropertyList(raw),
    };
}

// The CSSOM serializer has a shorter output budget than the immutable
// first-frame admission scanner. This branch certifies only bounded ASCII
// custom idents that need no serialization; ordinary CSSOM is unchanged.
fn longPropertyList(raw: []const u8) bool {
    var list = std.mem.splitScalar(u8, raw, ',');
    var count: usize = 0;
    while (list.next()) |entry| {
        count += 1;
        if (count > 32) return false;
        const token = std.mem.trim(u8, entry, spaces);
        if (token.len == 0 or token.len > 64) return false;
        for ([_][]const u8{ "none", "initial", "inherit", "unset", "revert", "revert-layer", "default" }) |reserved|
            if (std.ascii.eqlIgnoreCase(token, reserved)) return false;
        if (token[0] == '-' and (token.len == 1 or std.ascii.isDigit(token[1]))) return false;
        for (token, 0..) |ch, n|
            if (!std.ascii.isAlphabetic(ch) and ch != '_' and ch != '-' and (n == 0 or !std.ascii.isDigit(ch))) return false;
    }
    return count != 0;
}

fn varChain(key: []const u8, raw: []const u8, depth: usize) bool {
    if (depth == 8 or raw.len < 7 or !std.ascii.startsWithIgnoreCase(raw, "var(") or raw[raw.len - 1] != ')')
        return false;
    const args = raw[4 .. raw.len - 1];
    const comma = std.mem.indexOfScalar(u8, args, ',') orelse args.len;
    const name = std.mem.trim(u8, args[0..comma], spaces);
    if (!vars.isName(name)) return false;
    if (comma == args.len) return true;
    const fallback = std.mem.trim(u8, args[comma + 1 ..], spaces);
    if (fallback.len == 0) return true;
    if (std.ascii.startsWithIgnoreCase(fallback, "var(")) return varChain(key, fallback, depth + 1);
    return direct(key, fallback);
}

test "passive initial transition grammar holds unrelated or unbounded syntax" {
    try std.testing.expect(provesSyntax("transition-property", "color,--tw-gradient-via,display,content-visibility,overlay,pointer-events"));
    const long = "color,background-color,border-color,outline-color,text-decoration-color,fill,stroke,--tw-gradient-from,--tw-gradient-via,--tw-gradient-to,opacity,box-shadow,transform,translate,scale,rotate,filter,-webkit-backdrop-filter,backdrop-filter,display,content-visibility,overlay,pointer-events";
    try std.testing.expect(cssom.specified("transition-property", long) == .unsupported);
    try std.testing.expect(provesSyntax("transition-property", long));
    try std.testing.expect(!provesSyntax("transition-property", long ++ ",none"));
    try std.testing.expect(!provesSyntax("transition-property", long ++ ",42"));
    try std.testing.expect(!provesSyntax("transition-property", long ++ ","));
    try std.testing.expect(provesSyntax("transition-timing-function", "var(--ease,var(--default))"));
    try std.testing.expect(provesSyntax("transition-duration", "var(--custom,250ms)"));
    try std.testing.expect(provesSyntax("transition-duration", "var(--custom,)"));
    try std.testing.expect(!provesSyntax("transition-duration", "-2s"));
    try std.testing.expect(!provesSyntax("transition-duration", "var(no-prefix,2s)"));
    try std.testing.expect(!provesSyntax("transition-duration", "var(--a) var(--b)"));
    try std.testing.expect(!provesSyntax("transition-duration", "var(--a,env(foo))"));
    try std.testing.expect(!provesSyntax("transition-duration", "var(--a,var(--b)) junk"));
    try std.testing.expect(property("-webkit-transition-behavior") == null);
}
