//! What a person's browser calls itself: `Reticle`, and nothing that it is not. `compat.zig` has the sites that
//! get another name.
const std = @import("std");
const builtin = @import("builtin");

/// The major version of the Chrome that `reticle-paired` pins.
const chrome = "158";

pub const default = of(builtin.os.tag, builtin.cpu.arch);
pub const compat = compatOf(builtin.os.tag, builtin.cpu.arch);

pub fn of(comptime os: std.Target.Os.Tag, comptime arch: std.Target.Cpu.Arch) [:0]const u8 {
    const system = switch (os) {
        .windows => windows,
        .macos => if (arch == .aarch64) "Macintosh; arm64" else "Macintosh; x86_64",
        else => if (arch == .aarch64) x11_arm else x11,
    };
    return "Reticle/0.1 (" ++ system ++ ")";
}

/// For servers that send pages for old phones, or none, to what does not look like a desktop browser. So it
/// names the Chrome that Reticle is compared with, as Edge and Opera do, and then itself. Like Chrome, it says
/// neither which Windows or macOS it is nor that a Mac has no Intel processor.
pub fn compatOf(comptime os: std.Target.Os.Tag, comptime arch: std.Target.Cpu.Arch) [:0]const u8 {
    const system = switch (os) {
        .windows => windows,
        .macos => "Macintosh; Intel Mac OS X 10_15_7",
        else => if (arch == .aarch64) x11_arm else x11,
    };
    return "Mozilla/5.0 (" ++ system ++ ") AppleWebKit/537.36 (KHTML, like Gecko) Chrome/" ++ chrome ++ ".0.0.0 Safari/537.36 Reticle/0.1";
}

const windows = "Windows NT 10.0; Win64; x64";
const x11 = "X11; Linux x86_64";
const x11_arm = "X11; Linux aarch64";

/// Whether a request can say it: visible ASCII and spaces, but not at an end.
pub fn isValid(text: []const u8) bool {
    for (text) |c| if (c < ' ' or c > '~') return false;
    return text.len > 0 and text[0] != ' ' and text[text.len - 1] != ' ';
}
