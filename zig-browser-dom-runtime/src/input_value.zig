//! What an `input` makes of a value, which its type decides.

const std = @import("std");
const css = @import("css");
const dom = @import("dom.zig");
const decimal = @import("decimal.zig");
const forms = @import("forms.zig");
const text_edit = @import("text_edit.zig");

const Allocator = std.mem.Allocator;
const Decimal = decimal.Decimal;
const Dom = dom.Dom;
const FormState = @import("node.zig").FormState;
const NodeId = dom.NodeId;

pub const Type = enum {
    text,
    search,
    tel,
    url,
    email,
    password,
    date,
    month,
    week,
    time,
    @"datetime-local",
    number,
    range,
    color,
    checkbox,
    radio,
    file,
    submit,
    image,
    reset,
    button,
    hidden,

    /// Null for anything but an `input`.
    pub fn of(doc: *const Dom, id: NodeId) ?Type {
        const n = doc.get(id) orelse return null;
        if (n.kind != .element or !std.ascii.eqlIgnoreCase(n.tag, "input")) return null;
        return named(doc.getAttribute(id, "type") orelse return .text);
    }

    fn named(raw: []const u8) Type {
        const name = std.mem.trim(u8, raw, " \t\r\n\x0c");
        for (std.enums.values(Type)) |known| {
            if (std.ascii.eqlIgnoreCase(name, @tagName(known))) return known;
        }
        return .text;
    }

    pub fn isText(self: Type) bool {
        return switch (self) {
            .range, .color, .checkbox, .radio, .file, .submit, .image, .reset, .button, .hidden => false,
            else => true,
        };
    }

    /// Whether scripts may see and set the selection.
    pub fn hasSelectionApi(self: Type) bool {
        return switch (self) {
            .text, .search, .tel, .url, .password => true,
            else => false,
        };
    }

    pub fn isDate(self: Type) bool {
        return switch (self) {
            .date, .month, .week, .time, .@"datetime-local" => true,
            else => false,
        };
    }

    /// Whether the value is one of its own, and not just the attribute.
    pub fn hasOwnValue(self: Type) bool {
        return switch (self) {
            .checkbox, .radio, .file, .submit, .image, .reset, .button, .hidden => false,
            else => true,
        };
    }
};

/// The value that a script or the attribute gives the control.
pub fn sanitize(doc: *const Dom, allocator: Allocator, id: NodeId, kind: Type, value: []const u8) Allocator.Error![]u8 {
    var buf: [64]u8 = undefined;
    return switch (kind) {
        .text, .search, .tel, .password => withoutLineBreaks(allocator, value),
        .url, .email => blk: {
            const line = try withoutLineBreaks(allocator, value);
            defer allocator.free(line);
            break :blk allocator.dupe(u8, std.mem.trim(u8, line, " \t\x0c"));
        },
        .number => allocator.dupe(u8, if (isNumber(value, .value)) value else ""),
        .date => allocator.dupe(u8, if (isDate(value)) value else ""),
        .month => allocator.dupe(u8, if (yearAndMonth(value) != null) value else ""),
        .week => allocator.dupe(u8, if (isWeek(value)) value else ""),
        .time => allocator.dupe(u8, if (Time.parse(value) != null) value else ""),
        .@"datetime-local" => allocator.dupe(u8, dateAndTime(value, &buf) orelse ""),
        .color => allocator.dupe(u8, color(value, &buf)),
        .range => blk: {
            var range = rangeOf(doc, id);
            range.min = range.min orelse .{};
            range.max = range.max orelse .{ .digits = 1, .exponent = 2 };
            const near = range.nearest(if (isNumber(value, .value)) Decimal.parse(value) else null);
            var text: [Decimal.max_text]u8 = undefined;
            break :blk allocator.dupe(u8, near.format(&text));
        },
        else => allocator.dupe(u8, value),
    };
}

fn withoutLineBreaks(allocator: Allocator, value: []const u8) Allocator.Error![]u8 {
    return forms.normalizeLineBreaks(allocator, value, false);
}

/// The value of a control in which the user typed `text`.
pub fn typedValue(doc: *const Dom, allocator: Allocator, id: NodeId, kind: Type, text: []const u8) Allocator.Error![]u8 {
    if (kind != .number) return if (kind.isDate()) sanitize(doc, allocator, id, kind, text) else allocator.dupe(u8, text);
    var number = text;
    if (std.mem.startsWith(u8, number, "+")) number = number[1..];
    if (std.mem.endsWith(u8, number, ".")) number = number[0 .. number.len - 1];
    return allocator.dupe(u8, if (isNumber(number, .typed)) number else "");
}

/// The numbers that a number field or a slider takes.
pub fn rangeOf(doc: *const Dom, id: NodeId) decimal.Range {
    const min = numberAttribute(doc, id, "min");
    var range: decimal.Range = .{ .min = min, .max = numberAttribute(doc, id, "max") };
    range.base = min orelse numberAttribute(doc, id, "value") orelse .{};
    if (doc.getAttribute(id, "step")) |raw| {
        if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, raw, " \t\r\n\x0c"), "any")) {
            range.step = null;
        } else if (numberAttribute(doc, id, "step")) |step| {
            if (step.digits > 0 and !step.negative) range.step = step;
        }
    }
    return range;
}

fn numberAttribute(doc: *const Dom, id: NodeId, name: []const u8) ?Decimal {
    const raw = doc.getAttribute(id, name) orelse return null;
    return if (isNumber(raw, .value)) Decimal.parse(raw) else null;
}

/// Whether HTML takes `text` as a number. What was typed may also end its whole part with a dot.
fn isNumber(text: []const u8, from: enum { value, typed }) bool {
    var rest = text;
    if (std.mem.startsWith(u8, rest, "-")) rest = rest[1..];
    const whole = digitCount(rest);
    rest = rest[whole..];
    if (std.mem.startsWith(u8, rest, ".")) {
        const fraction = digitCount(rest[1..]);
        if (fraction == 0 and (from == .value or whole == 0)) return false;
        rest = rest[1 + fraction ..];
    } else if (whole == 0) return false;
    if (rest.len > 0) {
        if (rest[0] != 'e' and rest[0] != 'E') return false;
        rest = rest[1..];
        if (rest.len > 0 and (rest[0] == '+' or rest[0] == '-')) rest = rest[1..];
        if (rest.len == 0 or digitCount(rest) != rest.len) return false;
    }
    return std.math.isFinite(std.fmt.parseFloat(f64, text) catch return false);
}

fn digitCount(text: []const u8) usize {
    var count: usize = 0;
    while (count < text.len and std.ascii.isDigit(text[count])) count += 1;
    return count;
}

/// Exactly `text` as digits.
fn digitsOnly(comptime T: type, text: []const u8) ?T {
    if (text.len == 0 or digitCount(text) != text.len) return null;
    return std.fmt.parseInt(T, text, 10) catch null;
}

/// The last year that a JavaScript date reaches.
const max_year = 275760;

fn yearOf(text: []const u8) ?u32 {
    if (text.len < 4) return null;
    const year = digitsOnly(u32, text) orelse return null;
    return if (year == 0 or year > max_year) null else year;
}

const YearMonth = struct { year: u32, month: u32 };

fn yearAndMonth(text: []const u8) ?YearMonth {
    if (text.len < 7 or text[text.len - 3] != '-') return null;
    const year = yearOf(text[0 .. text.len - 3]) orelse return null;
    const month = digitsOnly(u32, text[text.len - 2 ..]) orelse return null;
    if (month < 1 or month > 12) return null;
    return if (year == max_year and month > 9) null else .{ .year = year, .month = month };
}

fn isLeapYear(year: u32) bool {
    return year % 4 == 0 and (year % 100 != 0 or year % 400 == 0);
}

fn isDate(text: []const u8) bool {
    if (text.len < 10 or text[text.len - 3] != '-') return false;
    const in = yearAndMonth(text[0 .. text.len - 3]) orelse return false;
    const day = digitsOnly(u32, text[text.len - 2 ..]) orelse return false;
    const days: u32 = switch (in.month) {
        2 => if (isLeapYear(in.year)) 29 else 28,
        4, 6, 9, 11 => 30,
        else => 31,
    };
    if (in.year == max_year and in.month == 9 and day > 13) return false;
    return day >= 1 and day <= days;
}

fn isWeek(text: []const u8) bool {
    if (text.len < 8 or !std.mem.eql(u8, text[text.len - 4 ..][0..2], "-W")) return false;
    const year = yearOf(text[0 .. text.len - 4]) orelse return false;
    const week = digitsOnly(u32, text[text.len - 2 ..]) orelse return false;
    // A year has 53 weeks when it starts on a Thursday, or on a Wednesday and is a leap year.
    const before = year - 1;
    const first_day = (1 + before + before / 4 - before / 100 + before / 400) % 7;
    const weeks: u32 = if (first_day == 4 or (first_day == 3 and isLeapYear(year))) 53 else 52;
    if (year == max_year and week > 37) return false;
    return week >= 1 and week <= weeks;
}

const Time = struct {
    hour: u8,
    minute: u8,
    second: u8 = 0,
    milli: u16 = 0,

    fn parse(text: []const u8) ?Time {
        if (text.len < 5 or text[2] != ':') return null;
        var out: Time = .{
            .hour = digitsOnly(u8, text[0..2]) orelse return null,
            .minute = digitsOnly(u8, text[3..5]) orelse return null,
        };
        if (text.len > 5) {
            if (text.len < 8 or text[5] != ':') return null;
            out.second = digitsOnly(u8, text[6..8]) orelse return null;
            if (text.len > 8) {
                if (text[8] != '.' or text.len > 12) return null;
                out.milli = digitsOnly(u16, text[9..]) orelse return null;
                for (text.len..12) |_| out.milli *= 10;
            }
        }
        return if (out.hour < 24 and out.minute < 60 and out.second < 60) out else null;
    }
};

fn dateAndTime(text: []const u8, buf: []u8) ?[]const u8 {
    const split = std.mem.indexOfAny(u8, text, "T ") orelse return null;
    if (!isDate(text[0..split])) return null;
    const time = Time.parse(text[split + 1 ..]) orelse return null;
    var out: std.Io.Writer = .fixed(buf);
    writeDateAndTime(&out, text[0..split], time) catch return null;
    return out.buffered();
}

fn writeDateAndTime(out: *std.Io.Writer, date: []const u8, time: Time) !void {
    try out.print("{s}T{d:0>2}:{d:0>2}", .{ date, time.hour, time.minute });
    if (time.second > 0 or time.milli > 0) try out.print(":{d:0>2}", .{time.second});
    if (time.milli > 0) try out.print(".{d:0>3}", .{time.milli});
}

fn color(value: []const u8, buf: []u8) []const u8 {
    const parsed = css.parseColor(value) orelse return "#000000";
    const rgb = switch (parsed) {
        .rgba => |c| c,
        else => return "#000000",
    };
    return std.fmt.bufPrint(buf, "#{x:0>2}{x:0>2}{x:0>2}", .{ rgb.r, rgb.g, rgb.b }) catch unreachable;
}

/// What a control had before an attribute changed that decides over it.
pub const Before = struct {
    kind: Type,
    text: []u8,
    value: []u8,

    pub fn take(doc: *const Dom, id: NodeId) !?Before {
        const kind = Type.of(doc, id) orelse return null;
        const text = try forms.getText(doc, doc.allocator, id);
        errdefer doc.allocator.free(text);
        return .{ .kind = kind, .text = text, .value = try forms.getValue(doc, doc.allocator, id) };
    }

    pub fn deinit(self: *Before, allocator: Allocator) void {
        allocator.free(self.text);
        allocator.free(self.value);
    }
};

/// Follows a new type or new limits: the value moves to where the type keeps it, and becomes one that
/// is allowed now.
pub fn rulesChanged(doc: *Dom, id: NodeId, before: Before) !void {
    const kind = Type.of(doc, id) orelse return;
    if (kind == before.kind) {
        if (kind == .range) try limitsChanged(doc, id, before);
        return;
    }
    const state = &(doc.getMut(id) orelse return).form_state;
    if (before.kind.hasOwnValue() and !kind.hasOwnValue()) {
        state.forgetValue(doc.allocator);
        if (before.value.len > 0) try doc.setAttribute(id, "value", before.value);
        return;
    }
    if (!before.kind.hasOwnValue()) {
        state.forgetValue(doc.allocator);
    } else {
        keepValue(doc, state, try sanitize(doc, doc.allocator, id, kind, before.value));
    }
    if (!kind.isText()) return;
    const text = try forms.getText(doc, doc.allocator, id);
    defer doc.allocator.free(text);
    try text_edit.fieldTypeChanged(doc, id, text, !std.mem.eql(u8, text, before.text), before.kind.hasSelectionApi());
}

/// Takes `value`, which becomes the control's own only if it had one of its own.
fn keepValue(doc: *Dom, state: *FormState, value: []u8) void {
    const own = state.value != null and !state.value_is_default;
    state.forgetValue(doc.allocator);
    state.value = value;
    state.value_is_default = !own;
}

/// A slider stays where it was, as far as the new limits let it, and does not go back when they are gone.
fn limitsChanged(doc: *Dom, id: NodeId, before: Before) !void {
    const allowed = try sanitize(doc, doc.allocator, id, .range, before.value);
    errdefer doc.allocator.free(allowed);
    const shown = try forms.getText(doc, doc.allocator, id);
    defer doc.allocator.free(shown);
    if (std.mem.eql(u8, allowed, shown)) return doc.allocator.free(allowed);
    keepValue(doc, &doc.getMut(id).?.form_state, allowed);
}
