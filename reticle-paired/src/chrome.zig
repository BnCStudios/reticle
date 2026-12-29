//! What the runner requires of the reference browser.

const std = @import("std");

pub const pinned_version = "158.0.8127.107";

/// SHA-256 of `chrome-headless-shell` in the linux64 archive of that version.
pub const executable_sha256 = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614";

/// Fixed so that rendering does not depend on the GPU, display or profile.
pub const flags = [_][]const u8{
    "--remote-debugging-pipe",
    "--disable-gpu",
    "--hide-scrollbars",
    "--force-color-profile=srgb",
    "--force-device-scale-factor=1",
    "--disable-lcd-text",
    "--disable-background-networking",
    "--disable-component-update",
    "--no-first-run",
};

/// Moves the pipes from stdin/stdout to descriptors 3 and 4, where
/// `--remote-debugging-pipe` expects them. Without a session bus Chrome cannot
/// ask systemd to move its main process out of the cgroup it was started in,
/// where neither a memory limit nor a measurement would cover it.
pub const pipe_script = "export DBUS_SESSION_BUS_ADDRESS=disabled:; exec \"$0\" \"$@\" 3<&0 4>&1 </dev/null >/dev/null";

/// The version a program reports is only its own claim, so the executable is
/// checked before it is started. Full Chrome reports itself as
/// `Chrome/...` and would open a window, because no `--headless` flag is passed.
pub fn requirePinned(product: []const u8) error{WrongChromeVersion}!void {
    if (!std.mem.eql(u8, product, "HeadlessChrome/" ++ pinned_version)) return error.WrongChromeVersion;
}

/// Explains a failed launch from Chrome's stderr and the kernel setting
/// `kernel.apparmor_restrict_unprivileged_userns` (null when absent).
pub fn explainLaunchFailure(arena: std.mem.Allocator, stderr: []const u8, userns_restricted: ?[]const u8, cause: []const u8) ![]const u8 {
    if (std.mem.indexOf(u8, stderr, "No usable sandbox") != null) {
        const value = std.mem.trim(u8, userns_restricted orelse "absent", " \n");
        if (std.mem.eql(u8, value, "1")) {
            return "Chrome has no usable sandbox: kernel.apparmor_restrict_unprivileged_userns=1 blocks the user " ++
                "namespaces it needs. The host needs an AppArmor profile that grants userns to this executable; " ++
                "the runner does not disable the sandbox.";
        }
        return std.fmt.allocPrint(arena, "Chrome has no usable sandbox (kernel.apparmor_restrict_unprivileged_userns " ++
            "is {s}); the runner does not disable the sandbox.", .{value});
    }
    const text = std.mem.trim(u8, stderr, " \n");
    const tail = text[text.len -| 400..];
    return std.fmt.allocPrint(arena, "Chrome did not start ({s}): {s}", .{ cause, tail });
}
