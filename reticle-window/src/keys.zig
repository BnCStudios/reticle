//! Turns window messages into the engine's own input values. Host-neutral.
const std = @import("std");
const input = @import("engine").input;

pub const Button = input.MouseButton;
pub const Modifiers = input.Modifiers;

/// One typed character in UTF-8, or empty.
pub const Character = struct {
    bytes: [4]u8 = @splat(0),
    len: u8 = 0,

    pub fn from(text: []const u8) ?Character {
        if (text.len == 0 or text.len > 4 or (std.unicode.utf8ByteSequenceLength(text[0]) catch return null) != text.len) return null;
        _ = std.unicode.utf8Decode(text) catch return null;
        if (text.len == 1 and std.ascii.isControl(text[0])) return null;
        var out: Character = .{ .len = @intCast(text.len) };
        @memcpy(out.bytes[0..text.len], text);
        return out;
    }

    /// A surrogate half has no character of its own.
    pub fn fromUtf16(unit: u16) Character {
        var bytes: [4]u8 = undefined;
        const len = std.unicode.utf8Encode(unit, &bytes) catch return .{};
        return from(bytes[0..len]) orelse .{};
    }

    pub fn slice(self: *const Character) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const Point = struct {
    x: i32,
    y: i32,

    /// `packed_position` holds two signed 16-bit screen coordinates, the way
    /// GetMessagePos returns them. Client pixels are page pixels.
    pub fn fromScreen(packed_position: u32, client_x: i32, client_y: i32) Point {
        const x: i16 = @bitCast(@as(u16, @truncate(packed_position)));
        const y: i16 = @bitCast(@as(u16, @truncate(packed_position >> 16)));
        return .{ .x = @as(i32, x) - client_x, .y = @as(i32, y) - client_y };
    }
};

pub const Move = struct { at: Point, modifiers: Modifiers = .{} };
pub const Press = struct {
    at: Point,
    button: Button,
    modifiers: Modifiers = .{},
    /// 2 for the second click of a double click, and so on.
    clicks: u32 = 1,
};

/// Counts clicks that follow each other at the same place.
pub const Clicks = struct {
    last: ?Press = null,
    made_ms: u32 = 0,

    /// Which click `press` begins. `within_ms`, `x` and `y` are how soon and how close it must be.
    pub fn down(self: *Clicks, press: Press, made_ms: u32, within_ms: u32, x: i32, y: i32) u32 {
        const again = if (self.last) |last|
            last.button == press.button and made_ms -% self.made_ms <= within_ms and
                @abs(press.at.x - last.at.x) <= x and @abs(press.at.y - last.at.y) <= y
        else
            false;
        const clicks = if (again) self.last.?.clicks +| 1 else 1;
        self.last = press;
        self.last.?.clicks = clicks;
        self.made_ms = made_ms;
        return clicks;
    }

    /// Which click the release of `button` ends.
    pub fn up(self: *const Clicks, button: Button) u32 {
        const last = self.last orelse return 1;
        return if (last.button == button) last.clicks else 1;
    }
};

pub const Key = struct {
    vk: u8,
    modifiers: Modifiers = .{},
    /// What the key typed, when it typed something.
    character: Character = .{},

    pub fn name(self: *const Key) []const u8 {
        if (named(self.vk)) |text| return text;
        if (self.character.len > 0) return self.character.slice();
        // Ctrl and Alt chords type nothing. Windows numbers these keys by their capitals.
        switch (self.vk) {
            'A'...'Z' => return (if (self.modifiers.shift) capitals else small)[self.vk - 'A' ..][0..1],
            '0'...'9' => if (!self.modifiers.shift) return digits[self.vk - '0' ..][0..1],
            else => {},
        }
        return "Unidentified";
    }
};

const capitals = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
const small = "abcdefghijklmnopqrstuvwxyz";
const digits = "0123456789";

/// A wheel that turns, or fingers on a touch pad.
pub const Turn = struct {
    at: Point,
    /// Positive when the wheel turns away from the user.
    notches: f32 = 0,
    /// Of a wheel that tilts. Positive to the right.
    across: f32 = 0,
    /// Pixels to scroll to the right and down, for a device that has no notches.
    exact: ?[2]f32 = null,
    modifiers: Modifiers = .{},

    /// How far to scroll to the right and down.
    pub fn pixels(self: Turn) [2]f32 {
        // What Chromium scrolls for one wheel notch at the Windows default setting.
        const per_notch = 100;
        return self.exact orelse .{ self.across * per_notch, -self.notches * per_notch };
    }
};

pub const Event = union(enum) {
    move: Move,
    pointer_down: Press,
    pointer_up: Press,
    wheel: Turn,
    key_down: Key,
    text: Character,
    key_up: Key,
};

/// The numbers that Windows has for keys. Other systems' keys are translated to them: `keymap.zig`.
pub const vk = struct {
    pub const backspace = 0x08;
    pub const tab = 0x09;
    pub const enter = 0x0d;
    pub const shift = 0x10;
    pub const control = 0x11;
    pub const alt = 0x12;
    pub const caps_lock = 0x14;
    pub const escape = 0x1b;
    pub const space = 0x20;
    pub const page_up = 0x21;
    pub const page_down = 0x22;
    pub const end = 0x23;
    pub const home = 0x24;
    pub const left = 0x25;
    pub const up = 0x26;
    pub const right = 0x27;
    pub const down = 0x28;
    pub const insert = 0x2d;
    pub const delete = 0x2e;
    pub const meta = 0x5b;
    pub const right_meta = 0x5c;
    pub const menu = 0x5d;
    pub const numpad_0 = 0x60;
    pub const numpad_add = 0x6b;
    pub const numpad_subtract = 0x6d;
    pub const f1 = 0x70;
    pub const f3 = 0x72;
    pub const f5 = 0x74;
    /// Keys and side buttons of a mouse that go through the history.
    pub const browser_back = 0xa6;
    pub const browser_forward = 0xa7;
    pub const plus = 0xbb;
    pub const minus = 0xbd;
    pub const bracket_left = 0xdb;
    pub const bracket_right = 0xdd;
    /// One that types a character and is no key that Windows knows.
    pub const character = 0xe7;
};

/// Keys that do nothing but change what other keys do.
pub fn isModifier(key: u8) bool {
    return switch (key) {
        vk.shift, vk.control, vk.alt, vk.caps_lock, vk.meta, vk.right_meta => true,
        else => false,
    };
}

fn named(key: u8) ?[]const u8 {
    const function_keys = [_][]const u8{ "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12" };
    return switch (key) {
        0x08 => "Backspace",
        0x09 => "Tab",
        vk.enter => "Enter",
        0x10 => "Shift",
        0x11 => "Control",
        0x12 => "Alt",
        0x14 => "CapsLock",
        0x1b => "Escape",
        vk.space => " ",
        0x21 => "PageUp",
        0x22 => "PageDown",
        0x23 => "End",
        0x24 => "Home",
        vk.left => "ArrowLeft",
        0x26 => "ArrowUp",
        vk.right => "ArrowRight",
        0x28 => "ArrowDown",
        0x2d => "Insert",
        0x2e => "Delete",
        0x5b, 0x5c => "Meta",
        0x5d => "ContextMenu",
        0x70...0x7b => function_keys[key - 0x70],
        else => null,
    };
}

/// One Burin host input. `held`, `at` and `character` come from Windows itself:
/// Burin gives no modifiers with the pointer, divides positions by the display
/// scale and does not say what a key typed.
pub const HostInput = struct {
    kind: u8,
    button_or_mods: u8 = 0,
    /// The modifiers held at a pointer event, in Burin's bits. No default, so
    /// that a caller cannot forget them.
    held: u8,
    at: Point = .{ .x = 0, .y = 0 },
    notches: f32 = 0,
    across: f32 = 0,
    vk: u32 = 0,
    character: Character = .{},
    text: []const u8 = "",
};

pub const kind = struct {
    pub const move = 0;
    pub const down = 1;
    pub const up = 2;
    pub const wheel = 3;
    pub const key_down = 4;
    pub const key_up = 5;
    pub const text = 6;
};

pub fn modifiersFrom(bits: u8) Modifiers {
    return .{ .shift = bits & 1 != 0, .ctrl = bits & 2 != 0, .alt = bits & 4 != 0, .meta = bits & 8 != 0 };
}

/// Pasted text and Tab's own character have no meaning here.
pub fn translate(host: HostInput) ?Event {
    switch (host.kind) {
        kind.move => return .{ .move = .{ .at = host.at, .modifiers = modifiersFrom(host.held) } },
        kind.wheel => return .{ .wheel = .{ .at = host.at, .notches = host.notches, .across = host.across, .modifiers = modifiersFrom(host.held) } },
        kind.down, kind.up => {
            const press: Press = .{ .at = host.at, .modifiers = modifiersFrom(host.held), .button = switch (host.button_or_mods) {
                1 => .left,
                2 => .right,
                3 => .middle,
                else => return null,
            } };
            return if (host.kind == kind.down) .{ .pointer_down = press } else .{ .pointer_up = press };
        },
        kind.key_down, kind.key_up => {
            const key: Key = .{
                .vk = std.math.cast(u8, host.vk) orelse return null,
                .modifiers = modifiersFrom(host.button_or_mods),
                .character = host.character,
            };
            return if (host.kind == kind.key_down) .{ .key_down = key } else .{ .key_up = key };
        },
        kind.text => {
            if (host.button_or_mods != 0) return null;
            return .{ .text = Character.from(host.text) orelse return null };
        },
        else => return null,
    }
}

/// Where and when an input message came from. `injected` means that it carries
/// the tag of this package's own input process.
pub const Origin = struct { injected: bool, made_ms: u32 };

/// What the output calls such input. Another program can inject input without
/// the tag, so untagged input is never evidence of a person.
pub fn originLabel(injected: bool) []const u8 {
    return if (injected) "os-injected-input" else "untagged-window-input";
}

/// Windows posts a character without the origin of its key press, so the press
/// is remembered for exactly one character and forgotten on key-up. A character
/// with no press of its own is never called injected. The one gap is a key held
/// while the window loses the keyboard: its key-up is never seen here.
pub const KeyPress = struct {
    held: ?Origin = null,

    pub fn origin(self: *KeyPress, event_kind: u8, message: Origin) Origin {
        switch (event_kind) {
            kind.key_down => self.held = message,
            kind.key_up => self.held = null,
            kind.text => {
                defer self.held = null;
                return self.held orelse .{ .injected = false, .made_ms = message.made_ms };
            },
            else => {},
        }
        return message;
    }
};
