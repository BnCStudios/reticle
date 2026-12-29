//! The pinned commit of web-platform-tests and the part of it that runs.

const std = @import("std");

pub const pinned_commit = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32";

/// Directories whose tests run, each counted by itself.
pub const areas = [_][]const u8{
    "console",         "css/CSS2",       "css/css-cascade", "css/css-flexbox",
    "css/css-grid",    "css/css-values", "css/cssom",       "css/selectors",
    "custom-elements", "dom",            "domparsing",      "encoding",
    "fetch/api",       "hr-time",        "html/dom",        "html/semantics",
    "html/syntax",     "input-events",   "pointerevents",   "selection",
    "shadow-dom",      "uievents",       "url",             "webstorage",
    "xhr",
};

/// Directories that tests of the areas load files from.
pub const support = [_][]const u8{ "common", "css/reference", "css/support", "fonts", "html/resources", "images", "interfaces", "resources" };

pub fn areaOf(path: []const u8) ?[]const u8 {
    for (areas) |area| if (isBelow(path, area)) return area;
    return null;
}

pub fn isBelow(path: []const u8, directory: []const u8) bool {
    return path.len > directory.len and path[directory.len] == '/' and std.mem.startsWith(u8, path, directory);
}

/// `head` is the output of `git rev-parse HEAD`, `status` that of
/// `git status --porcelain`, and `listing` that of `git ls-files -t -z` for
/// `areas` and `support`, where `S` marks a file that a sparse checkout left out.
pub fn verify(head: []const u8, status: []const u8, listing: []const u8) error{ WrongCommit, ModifiedCheckout, MissingFile }!void {
    if (!std.mem.eql(u8, std.mem.trim(u8, head, " \r\n"), pinned_commit)) return error.WrongCommit;
    if (std.mem.trim(u8, status, " \r\n").len != 0) return error.ModifiedCheckout;
    var entries = std.mem.tokenizeScalar(u8, listing, 0);
    while (entries.next()) |entry| {
        if (!std.mem.startsWith(u8, entry, "H ")) return error.MissingFile;
    }
}
