//! Whether a form control keeps to its own rules, such as `required` and `min`, and what the user is
//! told when it does not. The texts are those of Chrome in English.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const input = @import("devtools").input;

const Allocator = std.mem.Allocator;
const Decimal = dom_runtime_mod.decimal.Decimal;
const Dom = dom_runtime_mod.Dom;
const InputType = dom_runtime_mod.input_value.Type;
const NodeId = dom_runtime_mod.NodeId;
const forms = dom_runtime_mod.forms;
const input_value = dom_runtime_mod.input_value;
const none = dom_runtime_mod.none;

/// In the order in which the first broken rule is told.
pub const ValidationReason = enum {
    none,
    bad_input,
    value_missing,
    type_mismatch,
    pattern_mismatch,
    too_long,
    too_short,
    range_underflow,
    range_overflow,
    step_mismatch,
};

pub const ValidationResult = struct {
    valid: bool = true,
    invalid_node: NodeId = none,
    reason: ValidationReason = .none,
};

fn hasAttr(doc: *const Dom, id: NodeId, attr_name: []const u8) bool {
    return doc.getAttribute(id, attr_name) != null;
}

/// Whether the rules hold for this element at all.
pub fn willValidate(doc: *const Dom, id: NodeId) bool {
    const n = doc.get(id) orelse return false;
    if (n.kind != .element or forms.isDisabled(doc, id)) return false;
    var parent = n.parent;
    while (doc.get(parent)) |ancestor| : (parent = ancestor.parent) {
        if (std.mem.eql(u8, ancestor.tag, "datalist")) return false;
    }
    if (std.mem.eql(u8, n.tag, "button")) return @import("forms.zig").isSubmitButton(doc, id);
    if (std.mem.eql(u8, n.tag, "select")) return true;
    if (std.mem.eql(u8, n.tag, "textarea")) return !hasAttr(doc, id, "readonly");
    const kind = InputType.of(doc, id) orelse return false;
    return switch (kind) {
        .hidden, .reset, .button => false,
        .text, .search, .tel, .url, .email, .password, .date, .month, .week, .time, .@"datetime-local", .number, .range, .color, .checkbox, .radio, .file, .submit, .image => !hasAttr(doc, id, "readonly"),
    };
}

fn radioGroupHasChecked(doc: *const Dom, form_id: NodeId, radio_name: []const u8) bool {
    if (radio_name.len == 0) return false;
    var found = false;
    checkRadioRec(doc, form_id, radio_name, 0, &found);
    return found;
}

fn checkRadioRec(doc: *const Dom, cur: NodeId, radio_name: []const u8, depth: usize, found: *bool) void {
    if (found.* or depth > doc.limits.max_depth) return;
    const n = doc.get(cur) orelse return;
    if (InputType.of(doc, cur) == .radio) {
        if (doc.getAttribute(cur, "name")) |nm| {
            if (std.mem.eql(u8, nm, radio_name) and forms.isChecked(doc, cur)) {
                found.* = true;
                return;
            }
        }
    }
    var ch = n.first_child;
    while (ch != none) : (ch = doc.nodes.at(ch).next_sibling) {
        checkRadioRec(doc, ch, radio_name, depth + 1, found);
        if (found.*) return;
    }
}

/// Checks one form control. The regular expression of `pattern` runs with the limits of `js_mod.regexp`.
pub fn validateControl(allocator: Allocator, doc: *const Dom, control_id: NodeId, form_id: ?NodeId) !ValidationResult {
    const reason = try firstBroken(allocator, doc, control_id, form_id);
    return if (reason == .none) .{} else .{ .valid = false, .invalid_node = control_id, .reason = reason };
}

fn firstBroken(allocator: Allocator, doc: *const Dom, id: NodeId, form_id: ?NodeId) !ValidationReason {
    if (!willValidate(doc, id)) return .none;
    const kind = InputType.of(doc, id);
    // Submit buttons can have a custom error, but none of the value constraints.
    if (kind == .submit or kind == .image or std.mem.eql(u8, doc.get(id).?.tag, "button")) return .none;
    const required = hasAttr(doc, id, "required");
    if (kind == .checkbox) return if (required and !forms.isChecked(doc, id)) .value_missing else .none;
    if (kind == .radio) {
        if (!required) return .none;
        const checked = if (form_id) |form| radioGroupHasChecked(doc, form, doc.getAttribute(id, "name") orelse "") else forms.isChecked(doc, id);
        return if (checked) .none else .value_missing;
    }

    const val = try forms.getValue(doc, allocator, id);
    defer allocator.free(val);
    if (val.len == 0) {
        if (kind) |k| if (k == .number or k.isDate()) {
            const text = try forms.getText(doc, allocator, id);
            defer allocator.free(text);
            if (text.len > 0) return .bad_input;
        };
        return if (required) .value_missing else .none;
    }

    if (kind) |k| {
        if (k == .email and emailProblem(doc, id, val) != null) return .type_mismatch;
        if (k == .url and !try js_mod.url.isAbsolute(allocator, val)) return .type_mismatch;
        if (hasPattern(k) and !try matchesPattern(allocator, doc, id, val)) return .pattern_mismatch;
    }

    // Only a value that the user changed last can be too long or too short. Typing never exceeds
    // maxlength, but deleting can leave a longer value from the page above it.
    if (doc.get(id).?.form_state.user_edited) {
        const units = input.utf16Length(val);
        if (input.lengthLimit(doc, id, "maxlength")) |limit| if (units > limit) return .too_long;
        if (input.lengthLimit(doc, id, "minlength")) |limit| if (units < limit) return .too_short;
    }

    if (kind == .number or kind == .range) {
        const range = input_value.rangeOf(doc, id);
        const number = Decimal.parse(val) orelse return .none;
        if (range.min) |min| if (number.isBelow(min)) return .range_underflow;
        if (range.max) |max| if (number.isAbove(max)) return .range_overflow;
        if (range.around(number) != null) return .step_mismatch;
    }
    return .none;
}

fn hasPattern(kind: InputType) bool {
    return switch (kind) {
        .text, .search, .url, .tel, .email, .password => true,
        else => false,
    };
}

/// The whole value has to match. An expression that cannot be read is no rule.
fn matchesPattern(allocator: Allocator, doc: *const Dom, id: NodeId, val: []const u8) !bool {
    const pattern = doc.getAttribute(id, "pattern") orelse return true;
    if (pattern.len == 0) return true;
    const anchored = try std.fmt.allocPrint(allocator, "^(?:{s})$", .{pattern});
    defer allocator.free(anchored);
    var compiled = js_mod.regexp.compile(allocator, anchored, "u") catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return true,
    };
    defer compiled.deinit(allocator);
    const match = js_mod.regexp.exec(allocator, &compiled, val, 0, .{}) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => null,
    };
    return match != null;
}

const EmailProblem = union(enum) {
    empty,
    /// The address, which has no "@".
    no_at: []const u8,
    /// The address, which has nothing before or after the "@".
    no_name: []const u8,
    no_domain: []const u8,
    /// The character that does not belong before or after the "@".
    name_symbol: []const u8,
    domain_symbol: []const u8,
    /// The domain, in which a dot is at an end or beside another one.
    dots: []const u8,
    other,
};

fn emailProblem(doc: *const Dom, id: NodeId, val: []const u8) ?EmailProblem {
    if (!hasAttr(doc, id, "multiple")) return addressProblem(val);
    var addresses = std.mem.splitScalar(u8, val, ',');
    while (addresses.next()) |address| {
        if (addressProblem(std.mem.trim(u8, address, " \t\r\n\x0c"))) |problem| return problem;
    }
    return null;
}

/// Letters outside of ASCII pass in the domain, which browsers write in another way for them.
fn addressProblem(address: []const u8) ?EmailProblem {
    if (address.len == 0) return .empty;
    const at = std.mem.indexOfScalar(u8, address, '@') orelse return .{ .no_at = address };
    const name = address[0..at];
    const domain = address[at + 1 ..];
    if (name.len == 0) return .{ .no_name = address };
    if (domain.len == 0) return .{ .no_domain = address };
    for (name, 0..) |c, i| {
        if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, ".!#$%&'*+/=?^_`{|}~-", c) == null) return .{ .name_symbol = characterAt(name, i) };
    }
    for (domain, 0..) |c, i| {
        if (!std.ascii.isAlphanumeric(c) and c != '.' and c != '-' and c < 0x80) return .{ .domain_symbol = characterAt(domain, i) };
    }
    var labels = std.mem.splitScalar(u8, domain, '.');
    while (labels.next()) |label| if (label.len == 0) return .{ .dots = domain };
    labels.reset();
    while (labels.next()) |label| {
        if (label.len > 63 or label[0] == '-' or label[label.len - 1] == '-') return .other;
    }
    return null;
}

fn characterAt(text: []const u8, at: usize) []const u8 {
    const len = std.unicode.utf8ByteSequenceLength(text[at]) catch 1;
    return text[at..@min(text.len, at + len)];
}

/// What the user is told about a control that `validateControl` found invalid.
pub fn messageAlloc(allocator: Allocator, doc: *const Dom, id: NodeId, reason: ValidationReason) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    writeMessage(allocator, &out.writer, doc, id, reason) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => |e| return e,
    };
    return out.toOwnedSlice();
}

fn writeMessage(allocator: Allocator, out: *std.Io.Writer, doc: *const Dom, id: NodeId, reason: ValidationReason) !void {
    const kind = InputType.of(doc, id);
    const val = try forms.getValue(doc, allocator, id);
    defer allocator.free(val);
    switch (reason) {
        .none => {},
        .bad_input => try out.writeAll(if (kind == .number) "Please enter a number." else "Please enter a valid value. The field is incomplete or has an invalid date."),
        .value_missing => try out.writeAll(if (kind) |k| switch (k) {
            .checkbox => "Please check this box if you want to proceed.",
            .radio => "Please select one of these options.",
            .file => "Please select a file.",
            else => "Please fill out this field.",
        } else if (std.mem.eql(u8, doc.get(id).?.tag, "select")) "Please select an item in the list." else "Please fill out this field."),
        .type_mismatch => {
            if (kind == .url) return out.writeAll("Please enter a URL.");
            const problem = emailProblem(doc, id, val) orelse return;
            switch (problem) {
                .empty => try out.writeAll(if (hasAttr(doc, id, "multiple")) "Please enter a non-empty email address." else "Please enter an email address."),
                .other => try out.writeAll("Please enter an email address."),
                .no_at => |address| try out.print("Please include an '@' in the email address. '{s}' is missing an '@'.", .{address}),
                .no_name => |address| try out.print("Please enter a part followed by '@'. '{s}' is incomplete.", .{address}),
                .no_domain => |address| try out.print("Please enter a part following '@'. '{s}' is incomplete.", .{address}),
                .name_symbol => |symbol| try out.print("A part followed by '@' should not contain the symbol '{s}'.", .{symbol}),
                .domain_symbol => |symbol| try out.print("A part following '@' should not contain the symbol '{s}'.", .{symbol}),
                .dots => |domain| try out.print("'.' is used at a wrong position in '{s}'.", .{domain}),
            }
        },
        .pattern_mismatch => try out.writeAll("Please match the requested format."),
        .too_long => try out.print("Please shorten this text to {d} characters or less (you are currently using {d} character{s}).", lengths(doc, id, "maxlength", val)),
        .too_short => try out.print("Please lengthen this text to {d} characters or more (you are currently using {d} character{s}).", lengths(doc, id, "minlength", val)),
        .range_underflow, .range_overflow, .step_mismatch => try writeRangeMessage(out, doc, id, val, reason),
    }
}

fn lengths(doc: *const Dom, id: NodeId, attribute: []const u8, val: []const u8) struct { usize, usize, []const u8 } {
    const units = input.utf16Length(val);
    return .{ input.lengthLimit(doc, id, attribute) orelse 0, units, if (units == 1) "" else "s" };
}

fn writeRangeMessage(out: *std.Io.Writer, doc: *const Dom, id: NodeId, val: []const u8, reason: ValidationReason) !void {
    const range = input_value.rangeOf(doc, id);
    var bufs: [2][Decimal.max_text]u8 = undefined;
    if (reason == .step_mismatch) {
        const near = range.around(Decimal.parse(val) orelse return) orelse return;
        const below = near[0].format(&bufs[0]);
        const above = near[1] orelse return out.print("Please enter a valid value. The nearest valid value is {s}.", .{below});
        return out.print("Please enter a valid value. The two nearest valid values are {s} and {s}.", .{ below, above.format(&bufs[1]) });
    }
    const min = if (range.min) |min| min.format(&bufs[0]) else "";
    const max = if (range.max) |max| max.format(&bufs[1]) else "";
    if (range.min != null and range.max != null and range.min.?.isAbove(range.max.?))
        return out.print("Minimum value ({s}) must be less than the maximum value ({s}).", .{ min, max });
    if (reason == .range_underflow) return out.print("Value must be greater than or equal to {s}.", .{min});
    try out.print("Value must be less than or equal to {s}.", .{max});
}
