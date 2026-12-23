//! Separate process that produces OS-injected input with SendInput. It is not
//! a human gesture. Before each event it checks that the target window owns the
//! pointer position or the keyboard, and sends nothing if it does not. Another
//! window can still take either one between that check and the event.
//!   drive HWND      reads commands from stdin, answers one JSON line each
//!   cover X Y W H   hides that desktop area under another window until EOF
//!   layered X Y W H the same, under a layered window
const std = @import("std");
const win32 = @import("win32");

const Result = enum { sent, wrong_target };

fn number(comptime T: type, words: *std.mem.TokenIterator(u8, .scalar)) !T {
    return std.fmt.parseInt(T, words.next() orelse return error.BadCommand, 10);
}

/// The previous chord may still be draining through the input queue.
fn ownsKeyboard(io: std.Io, window: win32.HWND) !bool {
    var tries: usize = 0;
    while (!win32.modifiersReleased()) : (tries += 1) {
        if (tries == 50) return false;
        try std.Io.sleep(io, .fromMilliseconds(5), .awake);
    }
    return win32.GetForegroundWindow() == window;
}

fn keyboard(io: std.Io, window: win32.HWND, key: u16, modifier: ?u16) !Result {
    if (!try ownsKeyboard(io, window)) return .wrong_target;
    try win32.tapKey(key, modifier);
    return .sent;
}

fn perform(io: std.Io, window: win32.HWND, line: []const u8) !Result {
    var words = std.mem.tokenizeScalar(u8, line, ' ');
    const verb = std.meta.stringToEnum(enum { activate, down, up, character, tab, enter, backspace, back, forward }, words.next() orelse "") orelse
        return error.BadCommand;
    switch (verb) {
        .activate => {
            _ = win32.SetForegroundWindow(window);
            return if (win32.GetForegroundWindow() == window) .sent else .wrong_target;
        },
        .down, .up => {
            const x = try number(i32, &words);
            const y = try number(i32, &words);
            const aimed = try win32.aimPointer(window, x, y) orelse {
                if (verb == .up) try win32.releaseButton();
                return .wrong_target;
            };
            try win32.pressAt(aimed, verb == .down);
            return .sent;
        },
        .character => {
            const character = try number(u8, &words);
            if (!try ownsKeyboard(io, window)) return .wrong_target;
            try win32.tapCharacter(character);
            return .sent;
        },
        .tab => return keyboard(io, window, win32.vk.tab, null),
        .enter => return keyboard(io, window, win32.vk.enter, null),
        .backspace => return keyboard(io, window, win32.vk.backspace, null),
        .back => return keyboard(io, window, win32.vk.left, win32.vk.alt),
        .forward => return keyboard(io, window, win32.vk.right, win32.vk.alt),
    }
}

const Class = extern struct {
    style: u32 = 0,
    proc: *const fn (win32.HWND, u32, usize, isize) callconv(.winapi) isize,
    class_extra: c_int = 0,
    window_extra: c_int = 0,
    instance: ?win32.Handle = null,
    icon: ?win32.Handle = null,
    cursor: ?win32.Handle = null,
    background: ?win32.Handle,
    menu: ?[*:0]const u16 = null,
    name: [*:0]const u16,
};
const Message = extern struct { window: ?win32.HWND, id: u32, wide: usize, long: isize, time: u32, at: win32.Point, private: u32 };
extern "user32" fn RegisterClassW(*const Class) callconv(.winapi) u16;
extern "user32" fn CreateWindowExW(u32, [*:0]const u16, [*:0]const u16, u32, c_int, c_int, c_int, c_int, ?win32.HWND, ?win32.Handle, ?win32.Handle, ?*anyopaque) callconv(.winapi) ?win32.HWND;
extern "user32" fn DefWindowProcW(win32.HWND, u32, usize, isize) callconv(.winapi) isize;
extern "user32" fn PeekMessageW(*Message, ?win32.HWND, u32, u32, u32) callconv(.winapi) c_int;
extern "user32" fn DispatchMessageW(*const Message) callconv(.winapi) isize;
extern "user32" fn ShowWindow(win32.HWND, c_int) callconv(.winapi) c_int;
extern "user32" fn SetLayeredWindowAttributes(win32.HWND, u32, u8, u32) callconv(.winapi) c_int;
extern "gdi32" fn CreateSolidBrush(u32) callconv(.winapi) ?win32.Handle;

var uncover: std.atomic.Value(bool) = .init(false);

fn waitForEnd(io: std.Io) void {
    var buffer: [64]u8 = undefined;
    var reader = std.Io.File.stdin().readerStreaming(io, &buffer);
    _ = reader.interface.discardRemaining() catch {};
    uncover.store(true, .release);
}

fn cover(init: std.process.Init, layered: bool, args: []const [:0]const u8, out: *std.Io.Writer) !void {
    var box: [4]i32 = undefined;
    for (&box, args) |*value, text| value.* = try std.fmt.parseInt(i32, text, 10);
    const name = std.unicode.utf8ToUtf16LeStringLiteral("OwnedFormCover");
    if (RegisterClassW(&.{ .proc = DefWindowProcW, .background = CreateSolidBrush(0x00336699), .name = name }) == 0) return error.CoverFailed;
    // TOPMOST | TOOLWINDOW | NOACTIVATE popup, so the pilot keeps the keyboard.
    const window = CreateWindowExW(@as(u32, 0x08000088) | (if (layered) @as(u32, 0x00080000) else 0), name, name, 0x80000000, box[0], box[1], box[2], box[3], null, null, null, null) orelse
        return error.CoverFailed;
    // A layered window stays invisible until it is given an opacity.
    if (layered and SetLayeredWindowAttributes(window, 0, 255, 2) == 0) return error.CoverFailed;
    _ = ShowWindow(window, 4);
    const pixels = try init.gpa.alloc(win32.Pixel, @intCast(box[2] * box[3]));
    defer init.gpa.free(pixels);
    const reader = try std.Thread.spawn(.{}, waitForEnd, .{init.io});
    reader.detach();
    var announced = false;
    while (!uncover.load(.acquire)) {
        var message: Message = undefined;
        while (PeekMessageW(&message, null, 0, 0, 1) != 0) _ = DispatchMessageW(&message);
        if (!announced) {
            try win32.captureScreen(.{ .x = box[0], .y = box[1] }, @intCast(box[2]), @intCast(box[3]), pixels);
            const hidden = for (pixels) |pixel| {
                if (!std.meta.eql(pixel, win32.Pixel{ 0x33, 0x66, 0x99, 255 })) break false;
            } else true;
            if (hidden) {
                try out.writeAll("{\"kind\":\"covered\"}\n");
                try out.flush();
                announced = true;
            }
        }
        try std.Io.sleep(init.io, .fromMilliseconds(5), .awake);
    }
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var out_buffer: [256]u8 = undefined;
    var output = std.Io.File.stdout().writerStreaming(init.io, &out_buffer);
    const out = &output.interface;
    win32.usePhysicalPixels();
    const layered = args.len == 6 and std.mem.eql(u8, args[1], "layered");
    if (layered or (args.len == 6 and std.mem.eql(u8, args[1], "cover"))) {
        try cover(init, layered, args[2..6], out);
        std.process.exit(0);
    }
    if (args.len != 3 or !std.mem.eql(u8, args[1], "drive")) return error.BadArguments;
    const window: win32.HWND = @ptrFromInt(try std.fmt.parseInt(usize, args[2], 10));
    var in_buffer: [128]u8 = undefined;
    var input = std.Io.File.stdin().readerStreaming(init.io, &in_buffer);
    while (try input.interface.takeDelimiter('\n')) |line| {
        const result = try perform(init.io, window, line);
        try out.print("{{\"kind\":\"input\",\"result\":\"{t}\"}}\n", .{result});
        try out.flush();
    }
}
