const std = @import("std");
const dom_rt = @import("dom_runtime_v2");
const json_rpc = @import("json_rpc.zig");
const input_types = @import("input_types.zig");
const input_keys = @import("input_keys.zig");

const Modifiers = dom_rt.Modifiers;
const MouseKind = input_types.MouseKind;
const MouseButton = input_types.MouseButton;
const MouseInput = input_types.MouseInput;
const KeyKind = input_types.KeyKind;
const KeyInput = input_types.KeyInput;
const codeForKey = input_keys.codeForKey;

pub fn Parsed(comptime T: type) type {
    return union(enum) {
        ok: T,
        invalid: []const u8,
    };
}

fn parseModifiers(params: ?std.json.ObjectMap) Modifiers {
    const raw = json_rpc.getIntParam(params, "modifiers") orelse return .{};
    return @bitCast(@as(u8, @intCast(raw & 0x0f)));
}

pub fn parseMouse(params: ?std.json.ObjectMap) Parsed(MouseInput) {
    const type_name = json_rpc.getStringParam(params, "type") orelse return .{ .invalid = "Missing type" };
    const kind: MouseKind = if (std.mem.eql(u8, type_name, "mousePressed"))
        .pressed
    else if (std.mem.eql(u8, type_name, "mouseReleased"))
        .released
    else if (std.mem.eql(u8, type_name, "mouseMoved"))
        .moved
    else if (std.mem.eql(u8, type_name, "mouseWheel"))
        .wheel
    else
        return .{ .invalid = "Unsupported mouse event type" };

    const x = json_rpc.getFloatParam(params, "x") orelse return .{ .invalid = "Missing x" };
    const y = json_rpc.getFloatParam(params, "y") orelse return .{ .invalid = "Missing y" };

    const default_button: MouseButton = if (kind == .pressed or kind == .released) .left else .none;
    const button: MouseButton = if (json_rpc.getStringParam(params, "button")) |name|
        std.meta.stringToEnum(MouseButton, name) orelse return .{ .invalid = "Unknown button" }
    else
        default_button;

    const buttons: ?u16 = if (json_rpc.getIntParam(params, "buttons")) |raw|
        std.math.cast(u16, raw) orelse return .{ .invalid = "Invalid buttons" }
    else
        null;
    const click_count: u32 = if (json_rpc.getIntParam(params, "clickCount")) |raw|
        std.math.cast(u32, raw) orelse return .{ .invalid = "Invalid clickCount" }
    else
        1;

    return .{ .ok = .{
        .kind = kind,
        .x = x,
        .y = y,
        .button = button,
        .buttons = buttons,
        .click_count = click_count,
        .modifiers = parseModifiers(params),
        .delta_x = json_rpc.getFloatParam(params, "deltaX") orelse 0,
        .delta_y = json_rpc.getFloatParam(params, "deltaY") orelse 0,
    } };
}

pub fn parseKey(params: ?std.json.ObjectMap) Parsed(KeyInput) {
    const type_name = json_rpc.getStringParam(params, "type") orelse return .{ .invalid = "Missing type" };
    const kind: KeyKind = if (std.mem.eql(u8, type_name, "keyDown"))
        .key_down
    else if (std.mem.eql(u8, type_name, "rawKeyDown"))
        .raw_key_down
    else if (std.mem.eql(u8, type_name, "char"))
        .char
    else if (std.mem.eql(u8, type_name, "keyUp"))
        .key_up
    else
        return .{ .invalid = "Unsupported key event type" };

    const text = json_rpc.getStringParam(params, "text") orelse "";
    var code = json_rpc.getStringParam(params, "code") orelse "";
    var key = json_rpc.getStringParam(params, "key") orelse "";
    if (key.len == 0) {
        key = if (std.mem.eql(u8, code, "Space"))
            " "
        else if (std.mem.eql(u8, code, "Tab") or std.mem.eql(u8, code, "Enter") or
            std.mem.eql(u8, code, "Backspace") or std.mem.eql(u8, code, "Delete"))
            code
        else if (std.mem.eql(u8, text, "\r") or std.mem.eql(u8, text, "\n"))
            "Enter"
        else if (isSingleCharacter(text))
            text
        else
            "Unidentified";
    } else if (std.mem.eql(u8, key, "Space")) {
        key = " ";
    }
    if (code.len == 0) code = codeForKey(key);

    const location: u8 = if (json_rpc.getIntParam(params, "location")) |raw|
        (if (raw >= 0 and raw <= 3) @intCast(raw) else return .{ .invalid = "Invalid location" })
    else
        0;

    return .{ .ok = .{
        .kind = kind,
        .key = key,
        .code = code,
        .text = text,
        .modifiers = parseModifiers(params),
        .location = location,
        .repeat = json_rpc.getBoolParam(params, "autoRepeat") orelse false,
    } };
}

fn isSingleCharacter(text: []const u8) bool {
    if (text.len == 0) return false;
    const len = std.unicode.utf8ByteSequenceLength(text[0]) catch return false;
    return len == text.len;
}
