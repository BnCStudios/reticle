test {
    if (@import("builtin").os.tag == .windows) {
        _ = @import("tests_windows.zig");
    } else {
        _ = @import("tests_sh.zig");
    }
    _ = @import("tests_npm.zig");
}
