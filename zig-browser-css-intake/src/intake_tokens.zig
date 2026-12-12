//! Shared ASCII keyword matching. The CSS and HTML token sets agree on
//! whitespace, but callers decide whether a particular token is case sensitive.
const std = @import("std");

pub const spaces = " \t\r\n\x0c";

pub fn isAny(name: []const u8, candidates: []const []const u8) bool {
    for (candidates) |candidate| if (std.ascii.eqlIgnoreCase(name, candidate)) return true;
    return false;
}
