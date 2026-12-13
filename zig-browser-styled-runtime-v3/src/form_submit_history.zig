//! A bounded two-entry history for the one owned GET form profile.
//! Returned candidates have no side effects. A host still owes validation,
//! an authorized request, and a complete frame before installing one.
//! The editable form entry and the immutable submitted value are separate.
const std = @import("std");

pub const max_value_bytes = 256;
pub const Stage = enum { form, result };
pub const Error = error{
    OwnedFormHistoryValueLimit,
    InvalidOwnedFormHistoryValue,
    OwnedFormNotCurrent,
    NoOwnedFormBackEntry,
    NoOwnedFormForwardEntry,
};

pub const OwnedValue = struct {
    bytes: [max_value_bytes]u8 = @splat(0),
    len: u16 = 0,

    pub fn init(value: []const u8) Error!OwnedValue {
        if (value.len > max_value_bytes) return error.OwnedFormHistoryValueLimit;
        if (!std.unicode.utf8ValidateSlice(value)) return error.InvalidOwnedFormHistoryValue;
        for (value) |byte| {
            if (byte == 0 or byte == '\r' or byte == '\n') return error.InvalidOwnedFormHistoryValue;
        }
        var owned: OwnedValue = .{ .len = @intCast(value.len) };
        @memcpy(owned.bytes[0..value.len], value);
        return owned;
    }

    pub fn slice(self: *const OwnedValue) []const u8 {
        return self.bytes[0..self.len];
    }
};

const Pair = struct {
    form: OwnedValue,
    submitted: OwnedValue,
};

const Entries = union(enum) {
    start: OwnedValue,
    form_with_forward: Pair,
    result: Pair,
};

pub const History = struct {
    entries: Entries = .{ .start = .{} },

    pub fn stage(self: *const History) Stage {
        return switch (self.entries) {
            .start, .form_with_forward => .form,
            .result => .result,
        };
    }

    pub fn canGoBack(self: *const History) bool {
        return self.entries == .result;
    }

    pub fn canGoForward(self: *const History) bool {
        return self.entries == .form_with_forward;
    }

    /// Current or retained form entry, independent of the result entry.
    pub fn formValue(self: *const History) OwnedValue {
        return switch (self.entries) {
            .start => |first| first,
            .form_with_forward, .result => |pair| pair.form,
        };
    }

    /// A by-value copy. It remains usable if the caller changes this history.
    pub fn submitted(self: *const History) ?OwnedValue {
        return switch (self.entries) {
            .start => null,
            .form_with_forward, .result => |pair| pair.submitted,
        };
    }

    /// Editing the form does not discard a Forward entry or change its bytes.
    pub fn afterFill(self: *const History, value: []const u8) Error!History {
        if (self.stage() != .form) return error.OwnedFormNotCurrent;
        const owned = try OwnedValue.init(value);
        return switch (self.entries) {
            .start => .{ .entries = .{ .start = owned } },
            .form_with_forward => |pair| .{ .entries = .{ .form_with_forward = .{
                .form = owned,
                .submitted = pair.submitted,
            } } },
            .result => unreachable,
        };
    }

    /// A new successful submit replaces the Forward entry. The host passes
    /// the exact current, certified value and must enforce any required flag.
    pub fn afterSubmit(self: *const History, value: []const u8) Error!History {
        if (self.stage() != .form) return error.OwnedFormNotCurrent;
        const owned = try OwnedValue.init(value);
        return .{ .entries = .{ .result = .{ .form = owned, .submitted = owned } } };
    }

    pub fn afterBack(self: *const History) Error!History {
        return switch (self.entries) {
            .result => |pair| .{ .entries = .{ .form_with_forward = pair } },
            .start, .form_with_forward => error.NoOwnedFormBackEntry,
        };
    }

    pub fn afterForward(self: *const History) Error!History {
        return switch (self.entries) {
            .form_with_forward => |pair| .{ .entries = .{ .result = pair } },
            .start, .result => error.NoOwnedFormForwardEntry,
        };
    }
};

const testing = std.testing;

test "initial history owns only an empty form; absent destinations refuse" {
    const initial: History = .{};
    try testing.expectEqual(Stage.form, initial.stage());
    try testing.expectEqualStrings("", initial.formValue().slice());
    try testing.expect(initial.submitted() == null);
    try testing.expect(!initial.canGoBack() and !initial.canGoForward());
    try testing.expectError(error.NoOwnedFormBackEntry, initial.afterBack());
    try testing.expectError(error.NoOwnedFormForwardEntry, initial.afterForward());
}

test "submit candidate freezes the exact input without modifying live history" {
    const initial: History = .{};
    var entry = "café & tea+?".*;
    const candidate = try initial.afterSubmit(&entry);
    @memset(&entry, 'x');
    try testing.expect(initial.submitted() == null);
    try testing.expectEqual(Stage.form, initial.stage());
    try testing.expectEqual(Stage.result, candidate.stage());
    try testing.expect(candidate.canGoBack() and !candidate.canGoForward());
    try testing.expectEqualStrings("café & tea+?", candidate.submitted().?.slice());
    try testing.expectError(error.OwnedFormNotCurrent, candidate.afterFill("blocked"));
    try testing.expectError(error.OwnedFormNotCurrent, candidate.afterSubmit("blocked"));
}

test "Back edits and Forward retain distinct exact history values" {
    const initial: History = .{};
    const result = try initial.afterSubmit("first &amp; value");
    const back = try result.afterBack();
    const edited = try back.afterFill("second  value");
    try testing.expect(edited.canGoForward() and !edited.canGoBack());
    try testing.expectEqualStrings("first &amp; value", back.formValue().slice());
    try testing.expectEqualStrings("second  value", edited.formValue().slice());
    try testing.expectEqualStrings("first &amp; value", edited.submitted().?.slice());
    const forward = try edited.afterForward();
    try testing.expectEqualStrings("first &amp; value", forward.submitted().?.slice());
    const back_again = try forward.afterBack();
    try testing.expectEqualStrings("second  value", back_again.formValue().slice());
}

test "new submit replaces only a committed Forward entry" {
    const initial: History = .{};
    const result = try initial.afterSubmit("first");
    const back = try result.afterBack();
    const form = try back.afterFill("second");
    const candidate = try form.afterSubmit(form.formValue().slice());
    try testing.expectEqualStrings("first", form.submitted().?.slice());
    try testing.expectEqualStrings("second", candidate.submitted().?.slice());
    const later_back = try candidate.afterBack();
    const later_forward = try later_back.afterForward();
    try testing.expectEqualStrings("second", later_forward.submitted().?.slice());
}

test "value bounds and validation do not alter prior snapshots" {
    const maximum: [max_value_bytes]u8 = @splat('x');
    const too_long: [max_value_bytes + 1]u8 = @splat('x');
    const initial: History = .{};
    const valid = try initial.afterFill(&maximum);
    try testing.expectEqualStrings(&maximum, valid.formValue().slice());
    try testing.expectError(error.OwnedFormHistoryValueLimit, valid.afterSubmit(&too_long));
    try testing.expectError(error.InvalidOwnedFormHistoryValue, valid.afterFill("two\nlines"));
    try testing.expectError(error.InvalidOwnedFormHistoryValue, valid.afterFill("\xff"));
    try testing.expectEqualStrings(&maximum, valid.formValue().slice());
    try testing.expect(valid.submitted() == null);
}
