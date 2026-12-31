//! What a person's browser calls itself. Servers send pages for old phones, or none, to what does not look like
//! a desktop browser. So it names the Chrome that Reticle is compared with, as Edge and Opera do, and then itself.
const std = @import("std");
const builtin = @import("builtin");

/// The major version of the Chrome that `reticle-paired` pins.
const chrome = "158";

pub const default = of(builtin.os.tag, builtin.cpu.arch);

/// The system is the one that `navigator.platform` names. Like Chrome, it says neither which Windows or macOS
/// it is nor that a Mac has no Intel processor.
pub fn of(comptime os: std.Target.Os.Tag, comptime arch: std.Target.Cpu.Arch) [:0]const u8 {
    const system = switch (os) {
        .windows => "Windows NT 10.0; Win64; x64",
        .macos => "Macintosh; Intel Mac OS X 10_15_7",
        else => if (arch == .aarch64) "X11; Linux aarch64" else "X11; Linux x86_64",
    };
    return "Mozilla/5.0 (" ++ system ++ ") AppleWebKit/537.36 (KHTML, like Gecko) Chrome/" ++ chrome ++ ".0.0.0 Safari/537.36 Reticle/0.1";
}

/// Whether a request can say it: visible ASCII and spaces, but not at an end.
pub fn isValid(text: []const u8) bool {
    for (text) |c| if (c < ' ' or c > '~') return false;
    return text.len > 0 and text[0] != ' ' and text[text.len - 1] != ' ';
}
