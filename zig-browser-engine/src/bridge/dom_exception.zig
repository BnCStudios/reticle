//! `DOMException`. The engine throws one as an error whose name is that of no class of the
//! language; here such an error gets the prototype that script expects.

const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const members_mod = @import("members.zig");

const Bridge = bridge_mod.Bridge;
const Call = members_mod.Call;
const JsError = @typeInfo(@FieldType(Value, "err")).pointer.child;
const JsObject = js_mod.value.JsObject;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const constant = members_mod.constant;
const getter = members_mod.getter;

/// The names with a code, and the names of the constants.
const codes = [_]struct { []const u8, []const u8, u16 }{
    .{ "IndexSizeError", "INDEX_SIZE_ERR", 1 },
    .{ "", "DOMSTRING_SIZE_ERR", 2 },
    .{ "HierarchyRequestError", "HIERARCHY_REQUEST_ERR", 3 },
    .{ "WrongDocumentError", "WRONG_DOCUMENT_ERR", 4 },
    .{ "InvalidCharacterError", "INVALID_CHARACTER_ERR", 5 },
    .{ "", "NO_DATA_ALLOWED_ERR", 6 },
    .{ "NoModificationAllowedError", "NO_MODIFICATION_ALLOWED_ERR", 7 },
    .{ "NotFoundError", "NOT_FOUND_ERR", 8 },
    .{ "NotSupportedError", "NOT_SUPPORTED_ERR", 9 },
    .{ "InUseAttributeError", "INUSE_ATTRIBUTE_ERR", 10 },
    .{ "InvalidStateError", "INVALID_STATE_ERR", 11 },
    .{ "SyntaxError", "SYNTAX_ERR", 12 },
    .{ "InvalidModificationError", "INVALID_MODIFICATION_ERR", 13 },
    .{ "NamespaceError", "NAMESPACE_ERR", 14 },
    .{ "InvalidAccessError", "INVALID_ACCESS_ERR", 15 },
    .{ "", "VALIDATION_ERR", 16 },
    .{ "TypeMismatchError", "TYPE_MISMATCH_ERR", 17 },
    .{ "SecurityError", "SECURITY_ERR", 18 },
    .{ "NetworkError", "NETWORK_ERR", 19 },
    .{ "AbortError", "ABORT_ERR", 20 },
    .{ "URLMismatchError", "URL_MISMATCH_ERR", 21 },
    .{ "QuotaExceededError", "QUOTA_EXCEEDED_ERR", 22 },
    .{ "TimeoutError", "TIMEOUT_ERR", 23 },
    .{ "InvalidNodeTypeError", "INVALID_NODE_TYPE_ERR", 24 },
    .{ "DataCloneError", "DATA_CLONE_ERR", 25 },
};

/// Names without a code.
const others = [_][]const u8{
    "EncodingError", "NotReadableError", "UnknownError", "ConstraintError", "DataError", "TransactionInactiveError", "ReadOnlyError", "VersionError", "OperationError", "NotAllowedError",
};

pub const constants: []const members_mod.Member = blk: {
    var out: [codes.len]members_mod.Member = undefined;
    for (codes, &out) |entry, *member| member.* = constant(entry[1], entry[2]);
    const all = out;
    break :blk &all;
};

pub const members: []const members_mod.Member = [_]members_mod.Member{
    getter("code", code),
    getter("name", name),
    getter("message", message),
} ++ constants;

fn codeOf(error_name: []const u8) u16 {
    for (codes) |entry| if (entry[0].len > 0 and std.mem.eql(u8, entry[0], error_name)) return entry[2];
    return 0;
}

pub fn isName(error_name: []const u8) bool {
    if (codeOf(error_name) != 0) return true;
    for (others) |other| if (std.mem.eql(u8, other, error_name)) return true;
    return false;
}

fn give(vm: *Vm, err: *JsError, proto: *JsObject) !void {
    const props = try vm.heap.newObject(proto);
    (try props.ensureRare(vm.heap.alloc())).owner = .{ .err = err };
    err.props = props;
}

/// Called for every error that native code throws under a name of its own.
pub fn dress(ctx: *anyopaque, err: *JsError) js_mod.Error!void {
    if (!isName(err.name)) return;
    const self: *Bridge = @ptrCast(@alignCast(ctx));
    const vm = &self.js.inner;
    give(vm, err, self.interfacePrototype(.DOMException) catch |failure| return vm.mapNativeError(failure)) catch |failure| return vm.mapNativeError(failure);
}

/// `SyntaxError` is also a class of the language, so its DOM exceptions are thrown with this. They are
/// of the window whose function throws them, whatever `bridge` that is about.
pub fn throw(bridge: *Bridge, error_name: []const u8, text: []const u8) anyerror {
    const vm = &bridge.js.inner;
    const self: *Bridge = @ptrCast(@alignCast(vm.realm.host.?.ctx));
    const err = try vm.heap.newError(error_name, text);
    try give(vm, err, try self.interfacePrototype(.DOMException));
    vm.thrown = .{ .err = err };
    return error.JsException;
}

pub fn construct(vm: *Vm, proto: *JsObject, args: []const Value) !Value {
    const text = if (args.len == 0 or args[0] == .undefined) "" else (try vm.valueToString(args[0])).bytes;
    const error_name = if (args.len < 2 or args[1] == .undefined) "Error" else (try vm.valueToString(args[1])).bytes;
    const err = try vm.heap.newError(error_name, text);
    try give(vm, err, proto);
    return .{ .err = err };
}

fn errorOf(it: *Call) !*JsError {
    if (it.this != .err) return it.illegal();
    return it.this.err;
}

fn code(it: *Call) !Value {
    return members_mod.number(codeOf((try errorOf(it)).name));
}

fn name(it: *Call) !Value {
    return try it.string((try errorOf(it)).name);
}

fn message(it: *Call) !Value {
    return try it.string((try errorOf(it)).message);
}
