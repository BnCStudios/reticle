const std = @import("std");
const owned_dom = @import("owned_dom.zig");
const owned_event = @import("owned_click_event.zig");
pub const OwnedDomRealm = owned_dom.Realm(OwnedEngine);
pub const OwnedDomProperties = owned_dom.Properties;
pub const OwnedClickRoute = owned_dom.Route;
const json_lex = @import("json_lex.zig");
const template_lex = @import("template_lex.zig");
const regexp_lex = @import("regexp_literal.zig");
const regexp_ascii = @import("regexp_ascii.zig");
const regexp_slot = @import("regexp_ascii_slot.zig");
const regexp_vm = @import("regexp_ascii_vm.zig");
const RegExpSlots = regexp_slot.Slots(heap.Store(Value));
const heap = @import("object_heap.zig");
const date_time = @import("date_time.zig");
const date_iso = @import("date_iso.zig");
const array_like_index = @import("array_like_index.zig");
const byte_store = @import("byte_store.zig");
const bigint_core = @import("bigint.zig");
const native_stack = @import("native_stack.zig");
const bigint_intrinsic = @import("bigint_intrinsic.zig");
const bigint_reclaim = @import("bigint_reclaim.zig");
const wrapper_intrinsics = @import("wrapper_intrinsics.zig");
const byte_base64 = @import("byte_base64.zig");
const byte_hex = @import("byte_hex.zig");
const string_units = @import("string_units.zig");
const string_protocol = @import("string_protocol.zig");
const StringMember = @import("string_member.zig").Member;
const HtmlWrapper = @import("string_html.zig").Wrapper;
const uri = @import("uri_codec.zig");
const number_decimal = @import("number_decimal.zig");
const number_text = @import("number_text.zig");
const ExactSum = @import("math_exact_sum.zig").Sum;
const unicode_case = @import("unicode_case.zig");
pub const bigint_decimal_capacity = bigint_core.decimal_capacity;

pub const max_source = 8192;
pub const max_tokens = 2048;
pub const default_steps = max_tokens * 4;
pub const max_depth = 32;
pub const max_call_depth = 20;

const NativeDispatchDepth = struct {
    active: usize = 0,

    fn enter(self: *NativeDispatchDepth) bool {
        if (self.active >= max_call_depth) return false;
        self.active += 1;
        return true;
    }

    fn leave(self: *NativeDispatchDepth) void {
        std.debug.assert(self.active != 0);
        self.active -= 1;
    }
};
pub const max_bindings = 64;
pub const max_declarations = 256;
pub const max_name = 48;
pub const max_string = 1024;
pub const max_args = 8;
pub const max_functions = 48;
const max_classes: u16 = 16;
pub const max_callables = 80;
pub const max_captures = 256;
pub const max_cells = 128;
pub const max_try_statements = 48;

pub const Error = error{
    SymbolLimit,
    SymbolTypeError,
    SourceLimit,
    TryLimit,
    CallableLimit,
    ExpiredCallable,
    ScriptThrow,
    WorkLimit,
    TokenLimit,
    DepthLimit,
    BindingLimit,
    NameLimit,
    StringLimit,
    ArgumentLimit,
    InvalidSyntax,
    UnsupportedSyntax,
    MissingBinding,
    DuplicateBinding,
    ImmutableBinding,
    InvalidOperands,
    InvalidString,
    HostRejected,
} || bigint_core.Error || heap.Error;

pub const String = struct {
    buf: [max_string]u8 = undefined,
    len: usize = 0,

    pub fn slice(self: *const String) []const u8 {
        return self.buf[0..self.len];
    }
    /// Raw UTF-8 construction is an external boundary, not JS decoding.
    pub fn init(s: []const u8) Error!String {
        if (!std.unicode.utf8ValidateSlice(s)) return error.InvalidString;
        return fromCanonical(s);
    }
    /// Explicit ordinary UTF-8 projection; never emit isolated surrogates.
    pub fn utf8(self: *const String) Error![]const u8 {
        const raw = self.slice();
        if (!std.unicode.utf8ValidateSlice(raw)) return error.InvalidString;
        return raw;
    }
    fn fromCanonical(s: []const u8) Error!String {
        var out: String = .{};
        try out.append(s);
        return out;
    }
    fn append(self: *String, s: []const u8) Error!void {
        if (self.len > self.buf.len) return error.StringLimit;
        if (string_units.joinedBoundary(self.slice(), s)) |pair| {
            // Six bytes become four. Validate capacity before mutating.
            const needed = s.len - 2;
            if (needed > self.buf.len - self.len) return error.StringLimit;
            @memcpy(self.buf[self.len - 3 ..][0..4], pair.slice());
            @memcpy(self.buf[self.len + 1 ..][0 .. s.len - 3], s[3..]);
            self.len += needed;
            return;
        }
        if (s.len > self.buf.len - self.len) return error.StringLimit;
        @memcpy(self.buf[self.len..][0..s.len], s);
        self.len += s.len;
    }
};

pub const CallableRef = struct {
    index: u16,
    epoch: u64,

    const native_error_base: u16 = 0x8000;
    const object_native_base: u16 = 0x9000;
    const array_native_base: u16 = 0xa000;
    const class_base: u16 = 0x4000;
    const bound_base: u16 = 0x5000;
    const reflect_native_base: u16 = 0xb000;
    const collection_native_base: u16 = 0xc000;
    const uri_native_base: u16 = 0xd000;
    const boxed_value_native_base: u16 = 0xe000;
    const string_native_base: u16 = 0xe100;
    const math_native_base: u16 = 0xe200;
    const number_native_base: u16 = 0xe300;
    const boolean_native_base: u16 = 0xe400;
    const static_native_base: u16 = 0xe500;
    const symbol_native_base: u16 = 0xe600;
    const parser_dom_native_base: u16 = 0xe700;
    const iterator_native_base: u16 = 0xe800;
    const disposal_native_base: u16 = 0xe900;
    const function_native_base: u16 = 0xea00;
    const byte_native_base: u16 = 0xeb00;
    const date_native_base: u16 = 0xec00;
    const regexp_native_base: u16 = 0xed00;
    const bigint_native_base: u16 = 0xee00;

    fn method(comptime T: type, item: T, base: u16) CallableRef {
        return .{ .index = base + @as(u16, @backingInt(item)), .epoch = 0 };
    }
    fn methodAs(self: CallableRef, comptime T: type, base: u16) ?T {
        if (self.epoch != 0 or self.index < base) return null;
        return std.enums.fromInt(T, self.index - base);
    }

    fn errorConstructor(class: heap.ErrorClass) CallableRef {
        return .{ .index = native_error_base + @as(u16, @backingInt(class)), .epoch = 0 };
    }

    fn errorClass(self: CallableRef) ?heap.ErrorClass {
        if (self.epoch != 0 or self.index < native_error_base) return null;
        return std.enums.fromInt(heap.ErrorClass, self.index - native_error_base);
    }
};

pub const Value = union(enum) {
    undefined,
    null,
    boolean: bool,
    number: f64,
    string: String,
    bigint: bigint_core.Ref,
    symbol: u16,
    object: heap.Ref,
    callable: CallableRef,

    pub fn truthy(self: Value) bool {
        return switch (self) {
            .undefined, .null => false,
            .boolean => |b| b,
            .number => |n| n != 0 and !std.math.isNan(n),
            .string => |s| s.len != 0,
            .bigint => |v| v.len != 0,
            .symbol, .object, .callable => true,
        };
    }
    fn equal(a: Value, b: Value) bool {
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        return switch (a) {
            .undefined, .null => true,
            .boolean => |v| v == b.boolean,
            .number => |v| v == b.number,
            .string => |s| std.mem.eql(u8, s.slice(), b.string.slice()),
            .bigint => unreachable,
            .symbol => |id| id == b.symbol,
            .object => |r| r.identity(b.object),
            .callable => |r| r.index == b.callable.index and r.epoch == b.callable.epoch,
        };
    }
};

/// Synchronous read-only form questions. No command, URL, mutation, event
/// or additional script admission is representable in this interface.
pub const ParserFormRole = enum { other, form, control };
pub const ParserFormPick = union(enum) { none, one: u16, multiple };
pub const ParserFormQuery = union(enum) {
    role,
    owner,
    count: ?[]const u8,
    at: struct { index: u32, name: ?[]const u8 },
    named: []const u8,
};
pub const ParserFormResult = union(enum) { role: ParserFormRole, owner: ?u16, count: usize, at: ?u16, named: ParserFormPick };

/// Script tree capabilities for an explicit, synchronous parser diagnostic.
pub const ParserDom = struct {
    ctx: *anyopaque,
    root: *const fn (*anyopaque) ?u16,
    by_id: *const fn (*anyopaque, []const u8) ?u16,
    by_tag: *const fn (*anyopaque, []const u8, u32) ?u16,
    count: *const fn (*anyopaque, []const u8) usize,
    attribute: *const fn (*anyopaque, u16, []const u8) anyerror!?[]const u8,
    set_attribute: *const fn (*anyopaque, u16, []const u8, []const u8) anyerror!void,
    remove: *const fn (*anyopaque, u16) anyerror!void,
    append_to_document: *const fn (*anyopaque, u16) anyerror!void,
    read_form: ?*const fn (*anyopaque, u16, ParserFormQuery, *usize) anyerror!ParserFormResult = null,
};

const ParserDomMethod = enum { getElementById, getElementsByTagName, querySelector, appendChild, getAttribute, setAttribute, remove, item, addEventListener, preventDefault, namedItem };
const ParserDomObject = union(enum) {
    document,
    element: u16,
    named_collection: String,
    click_event: u32,
    form_collection: u16,
    form_name_view: struct { form: u16, key: String },
};

/// Host callbacks must stage their own effects. State only commits its own bindings.
pub const Host = struct {
    ctx: *anyopaque,
    parser_dom: ?ParserDom = null,
    // Only the isolated standards runner may install its specified fixture constructor.
    test262_errors: bool = false,
    // Only an exact propertyHelper fixture admission enables this ordinary-data subset.
    test262_property_helper: bool = false,
    // Synchronous native assertions may inspect internal JS code units.
    // Ordinary callbacks must receive only well-formed UTF-8 strings.
    inspect_js_code_units: bool = false,
    // Test-profile-only narrow assertion callback. JS heap IDs never leave the VM.
    fixture_heap_verdict: ?*const fn (*anyopaque, bool) bool = null,
    call: ?*const fn (*anyopaque, []const u8, []const Value) ?Value = null,
    // An opt-in synchronous inspection seam. Never retain views or return a
    // VM-owned BigInt from the host callback.
    call_with_view: ?*const fn (*anyopaque, []const u8, []const Value, View) ?Value = null,
};

pub const View = struct {
    store: *const bigint_core.Store,

    /// Borrowed synchronous conversion only. The bytes go into caller
    /// storage and no VM-owned reference or view outlives the callback.
    pub fn formatBigInt(self: View, value: Value, output: []u8) Error![]const u8 {
        if (value != .bigint) return error.BigIntTypeError;
        var fuel: usize = default_steps;
        return bigint_core.format(try self.store.get(value.bigint), output, &fuel);
    }

    pub fn same(self: View, a: Value, b: Value) Error!bool {
        if (a == .bigint and b == .bigint)
            return (try self.store.get(a.bigint)).order(try self.store.get(b.bigint)) == .eq;
        return sameValue(a, b);
    }
};

const Binding = struct {
    name: [max_name]u8 = undefined,
    len: usize,
    value: Value,
    immutable: bool,
    initialized: bool = false,
    enumeration_lexical: bool = false,
    script_var: bool = false,
    cell: ?u16 = null,
};

/// Declared by the engine, not inferred from an error name. A null failure
/// phase means an input/work budget rejection (or successful evaluation).
pub const FailurePhase = enum { parse, setup, runtime };

const CollectionKind = enum {
    Map,
    Set,
    WeakMap,
    WeakSet,
    fn weak(kind: CollectionKind) bool {
        return kind == .WeakMap or kind == .WeakSet;
    }
    fn pairs(kind: CollectionKind) bool {
        return kind == .Map or kind == .WeakMap;
    }
    fn constructor(kind: CollectionKind) CollectionOp {
        return switch (kind) {
            .Map => .Map,
            .Set => .Set,
            .WeakMap => .WeakMap,
            .WeakSet => .WeakSet,
        };
    }
};
const CollectionOp = enum {
    Map,
    Set,
    mapGet,
    mapSet,
    mapHas,
    mapDelete,
    mapClear,
    mapForEach,
    setAdd,
    setHas,
    setDelete,
    setClear,
    setForEach,
    setDifference,
    setIntersection,
    setDisjoint,
    setSubset,
    setSuperset,
    setSymmetricDifference,
    setUnion,
    setValues,
    setEntries,
    mapKeys,
    mapValues,
    mapEntries,
    mapGetOrInsert,
    mapGetOrInsertComputed,
    setIteratorNext,
    mapIteratorNext,
    WeakMap,
    WeakSet,
    weakGet,
    weakSet,
    weakMapHas,
    weakMapDelete,
    weakAdd,
    weakSetHas,
    weakSetDelete,
    weakGetOrInsert,
    weakGetOrInsertComputed,
    mapGroupBy,

    fn weakMethod(op: CollectionOp) bool {
        return @backingInt(op) >= @backingInt(CollectionOp.weakGet) and op != .mapGroupBy;
    }

    fn constructorKind(op: CollectionOp) ?CollectionKind {
        return switch (op) {
            .Map => .Map,
            .Set => .Set,
            .WeakMap => .WeakMap,
            .WeakSet => .WeakSet,
            else => null,
        };
    }
};

const CollectionIteration = enum { key, value, map_pair, set_pair };
const CollectionCursor = struct {
    owner: heap.Ref,
    kind: CollectionIteration,
    serial: u64 = 0,
    finished: bool = false,
};

const ArrayIteration = enum { keys, values, entries };
const ArrayCursor = struct {
    source: ?heap.Ref,
    kind: ArrayIteration,
    index: u64 = 0,
};

const StringCursor = struct { text: ?String, byte_index: usize = 0 };
const collection_capacity = 64;
const CollectionEntry = struct { owner: heap.Ref, serial: u64, key: Value, value: Value };
const CollectionState = struct {
    brand: CollectionKind,
    len: u16 = 0,
};

const SymbolName = enum(u16) {
    asyncDispose = 1,
    asyncIterator,
    dispose,
    hasInstance,
    isConcatSpreadable,
    iterator,
    match,
    matchAll,
    replace,
    search,
    species,
    split,
    toPrimitive,
    toStringTag,
    unscopables,

    fn text(name: SymbolName) []const u8 {
        return switch (name) {
            inline else => |n| "Symbol." ++ @tagName(n),
        };
    }
};
const first_dynamic_symbol: u16 = @typeInfo(SymbolName).@"enum".field_names.len + 1;
const max_symbols = 96;
const SymbolRecord = struct { description: ?String, registered: bool };
const SymbolOp = enum { Symbol, @"for", keyFor, valueOf, toString, toPrimitive, description };

pub const State = struct {
    byte_storage: byte_store.Store = .{},
    byte_prototypes: [4]?heap.Ref = @splat(null),
    byte_functions: [@typeInfo(Parser.ByteOp).@"enum".field_names.len]?heap.Ref = @splat(null),
    items: [max_bindings]Binding = undefined,
    len: usize = 0,
    bigints: bigint_core.Store = .{},
    bigint_prototype: ?heap.Ref = null,
    bigint_functions: [@typeInfo(bigint_intrinsic.Op).@"enum".field_names.len]?heap.Ref = @splat(null),
    objects: heap.Store(Value) = .{},
    callable_epoch: u64 = 0,
    symbols: [max_symbols]SymbolRecord = undefined,
    symbol_count: u16 = 0,
    symbol_prototype: ?heap.Ref = null,
    symbol_functions: [@typeInfo(SymbolOp).@"enum".field_names.len]?heap.Ref = @splat(null),
    object_prototype: ?heap.Ref = null,
    error_prototypes: [@typeInfo(heap.ErrorClass).@"enum".field_names.len]?heap.Ref = @splat(null),
    error_functions: [@typeInfo(heap.ErrorClass).@"enum".field_names.len]?heap.Ref = @splat(null),
    function_owners: [@typeInfo(Parser.FunctionOp).@"enum".field_names.len]?heap.Ref = @splat(null),
    array_prototype: ?heap.Ref = null,
    date_prototype: ?heap.Ref = null,
    regexp_prototype: ?heap.Ref = null,
    regexp_functions: [@typeInfo(Parser.RegExpOp).@"enum".field_names.len]?heap.Ref = @splat(null),
    regexp_slots: RegExpSlots = .{},
    date_functions: [@typeInfo(date_time.Operation).@"enum".field_names.len]?heap.Ref = @splat(null),
    reflect_namespace: ?heap.Ref = null,
    reflect_functions: [@typeInfo(Parser.ReflectOperation).@"enum".field_names.len]?heap.Ref = @splat(null),
    uri_functions: [@typeInfo(uri.Operation).@"enum".field_names.len]?heap.Ref = @splat(null),
    string_functions: [@typeInfo(StringMember).@"enum".field_names.len]?heap.Ref = @splat(null),
    array_functions: [@typeInfo(Parser.ArrayMember).@"enum".field_names.len]?heap.Ref = @splat(null),
    math_functions: [@typeInfo(MathMember).@"enum".field_names.len]?heap.Ref = @splat(null),
    number_functions: [@typeInfo(NumberMember).@"enum".field_names.len]?heap.Ref = @splat(null),
    boolean_to_string: ?heap.Ref = null,
    boxed_value_functions: [@typeInfo(Parser.BoxedValueOf).@"enum".field_names.len]?heap.Ref = @splat(null),
    math_namespace: ?heap.Ref = null,
    json_namespace: ?heap.Ref = null,
    static_functions: [@typeInfo(StaticBuiltin).@"enum".field_names.len]?heap.Ref = @splat(null),
    object_functions: [@typeInfo(Parser.ObjectIntrinsic).@"enum".field_names.len]?heap.Ref = @splat(null),
    collection_prototypes: [@typeInfo(CollectionKind).@"enum".field_names.len]?heap.Ref = @splat(null),
    collection_iterator_prototypes: [2]?heap.Ref = @splat(null),
    collection_iterators: [heap.max_objects]?CollectionCursor = @splat(null),
    array_iterator_prototype: ?heap.Ref = null,
    array_iterators: [heap.max_objects]?ArrayCursor = @splat(null),
    string_prototype: ?heap.Ref = null,
    number_prototype: ?heap.Ref = null,
    boolean_prototype: ?heap.Ref = null,
    string_iterator_prototype: ?heap.Ref = null,
    string_iterators: [heap.max_objects]?StringCursor = @splat(null),
    iterator_prototype: ?heap.Ref = null,
    iterator_wrapper_prototype: ?heap.Ref = null,
    iterator_helper_prototype: ?heap.Ref = null,
    iterator_helpers: [heap.max_objects]?Parser.IteratorHelper = @splat(null),
    iterator_concats: [heap.max_objects]?Parser.ConcatCursor = @splat(null),
    iterator_zips: [heap.max_objects]?Parser.ZipCursor = @splat(null),
    iterator_wrappers: [heap.max_objects]?Parser.IteratorRecord = @splat(null),
    iterator_functions: [@typeInfo(Parser.IteratorIntrinsic).@"enum".field_names.len]?heap.Ref = @splat(null),
    disposal_prototype: ?heap.Ref = null,
    disposal_cursors: [heap.max_objects]?Parser.DisposalCursor = @splat(null),
    disposal_functions: [@typeInfo(Parser.DisposalOp).@"enum".field_names.len]?heap.Ref = @splat(null),
    collection_function_properties: [@typeInfo(CollectionOp).@"enum".field_names.len]?heap.Ref = @splat(null),
    collections: [heap.max_objects]?CollectionState = @splat(null),
    collection_entries: [collection_capacity]?CollectionEntry = @splat(null),
    collection_serial: u64 = 0,

    pub fn formatBigInt(self: *const State, value: Value, output: []u8) Error![]const u8 {
        return (View{ .store = &self.bigints }).formatBigInt(value, output);
    }

    /// Drops every BigInt that no root holds and starts a new epoch, so only
    /// live roots and the returned value cross the transaction.
    fn compactWithParser(self: *State, result: *Value, parser: ?*Parser) Error!void {
        if (!self.bigints.present) return;
        try bigint_reclaim.sweep(self, parser, @as(?*Value, result), 0, true);
    }

    fn find(self: *const State, name: []const u8) ?usize {
        return self.findRange(name, 0, self.len);
    }
    fn findRange(self: *const State, name: []const u8, bottom: usize, top: usize) ?usize {
        var i = top;
        while (i > bottom) {
            i -= 1;
            const b = &self.items[i];
            if (std.mem.eql(u8, b.name[0..b.len], name)) return i;
        }
        return null;
    }
    pub fn get(self: *const State, name: []const u8) ?Value {
        return if (self.find(name)) |i| self.items[i].value else null;
    }
    fn predeclare(self: *State, name: []const u8, immutable: bool) Error!void {
        if (self.len == max_bindings) return error.BindingLimit;
        var b: Binding = .{ .len = name.len, .value = .undefined, .immutable = immutable };
        @memcpy(b.name[0..name.len], name);
        self.items[self.len] = b;
        self.len += 1;
    }
    pub fn run(self: *State, source: []const u8, host: ?Host) Error!Value {
        return self.runBudget(source, host, default_steps);
    }

    /// Fuel counts executing statements, prefix evaluations and binary operators.
    /// Separate byte, token and nesting caps bound syntax preflight, including skipped code.
    pub fn runBudget(self: *State, source: []const u8, host: ?Host, steps: usize) Error!Value {
        var phase: ?FailurePhase = null;
        return self.runBudgetWithPhase(source, host, steps, &phase);
    }

    pub fn runBudgetWithPhase(self: *State, source: []const u8, host: ?Host, steps: usize, phase: *?FailurePhase) Error!Value {
        return self.runReclaiming(source, host, steps, phase, .pressure);
    }

    /// Results do not depend on the policy unless storage runs out; tests
    /// force either extreme to show that.
    pub fn runReclaiming(self: *State, source: []const u8, host: ?Host, steps: usize, phase: *?FailurePhase, policy: bigint_reclaim.Policy) Error!Value {
        phase.* = null;
        // Checked in a small frame, before the one that holds a second state.
        if (!native_stack.hasRoom()) return error.DepthLimit;
        return self.runTransaction(source, host, steps, phase, policy);
    }

    noinline fn runTransaction(self: *State, source: []const u8, host: ?Host, steps: usize, phase: *?FailurePhase, policy: bigint_reclaim.Policy) Error!Value {
        var scratch = self.*;
        var declarations: Declarations = .{};
        var execute: Parser = undefined;
        var result = try executeScript(&scratch, &declarations, &execute, source, host, steps, phase, null, policy);
        try execute.snapshotMappedArguments();
        execute.disconnectCells(0);
        try scratch.compactWithParser(&result, null);
        scratch.bigints.regions = null;
        phase.* = null;
        if (execute.parser_dom_syntax) return .undefined;
        self.* = scratch;
        return result;
    }

    noinline fn executeScript(scratch: *State, declarations: *Declarations, execute: *Parser, source: []const u8, host: ?Host, steps: usize, phase: *?FailurePhase, bindings: ?OwnedBindings, policy: bigint_reclaim.Policy) Error!Value {
        phase.* = null;
        if (steps > default_steps) return error.WorkLimit;
        if (source.len > max_source) return error.SourceLimit;
        if (!std.unicode.utf8ValidateSlice(source)) return error.InvalidString;
        // Syntax preflight never touches host state, even for an error after an active call.
        phase.* = .parse;
        const strict = try strictDirective(source);
        const parser_dom_syntax = if (host) |h| h.parser_dom != null else false;
        // Standalone VM or the existing stock Test262 assertion host only.
        // A generic callback host also covers parser writes and legacy page events.
        const regexp_syntax = if (host) |h| !parser_dom_syntax and h.test262_errors and
            h.inspect_js_code_units and h.fixture_heap_verdict != null and
            h.call_with_view != null and h.call == null else true;
        const stack_floor = native_stack.floor();
        var validate = Parser{ .tokens = .{ .source = source, .strict = strict }, .state = scratch, .host = null, .declarations = declarations, .validating = true, .parser_dom_syntax = parser_dom_syntax, .regexp_syntax = regexp_syntax, .stack_floor = stack_floor };
        try validate.start();
        _ = try validate.program(false);
        try declarations.validateVarScopes();
        try declarations.validateFunctionBindings(scratch);
        phase.* = .setup;
        execute.* = Parser{ .tokens = .{ .source = source, .strict = strict }, .state = scratch, .host = host, .declarations = declarations, .budget = steps, .parser_dom_syntax = parser_dom_syntax, .regexp_syntax = regexp_syntax, .stack_floor = stack_floor };
        execute.owned_dom_bindings = bindings;
        execute.bigint_policy = policy;
        execute.bigint_clean = scratch.bigints.len;
        scratch.bigints.regions = &execute.bigint_regions;
        if (parser_dom_syntax) {
            const profile = host.?;
            if (profile.call != null or profile.call_with_view != null or profile.fixture_heap_verdict != null or
                profile.test262_errors or profile.test262_property_helper or profile.inspect_js_code_units)
                return error.HostRejected;
            // Both DOM paths start with a fresh realm. Ordinary parser calls
            // discard it; an admitted owner may retain it without compaction.
            if (scratch.len != 0 or scratch.objects.object_count != 0) return error.HostRejected;
            try scratch.predeclare("document", false);
            execute.setBinding(0, try execute.domObject(.document));
        }
        try declarations.predeclareScriptVars(scratch);
        try declarations.predeclare(0, scratch);
        execute.global_limit = scratch.len;
        if (scratch.callable_epoch == std.math.maxInt(u64)) return error.CallableLimit;
        scratch.callable_epoch += 1;
        phase.* = .runtime;
        try execute.start();
        return execute.program(true);
    }
};

const OwnedBindings = struct {
    properties: *const OwnedDomProperties,
    listeners: *owned_dom.Listeners,
};

const OwnedEngine = struct {
    state: State = .{},
    declarations: Declarations = .{},
    parser: Parser = undefined,

    pub fn start(self: *OwnedEngine, source: []const u8, dom: ParserDom, properties: *const OwnedDomProperties, listeners: *owned_dom.Listeners) Error!void {
        // Form inspection borrows a parser tree for one synchronous turn.
        // The retained event realm must never acquire that capability, even
        // if an embedder accidentally supplies it.
        if (dom.read_form != null) return error.HostRejected;
        if (!native_stack.hasRoom()) return error.DepthLimit;
        var phase: ?FailurePhase = null;
        _ = try State.executeScript(&self.state, &self.declarations, &self.parser, source, .{ .ctx = dom.ctx, .parser_dom = dom }, default_steps, &phase, .{ .properties = properties, .listeners = listeners }, .pressure);
        var unused: Value = .undefined;
        try self.state.compactWithParser(&unused, &self.parser);
    }

    pub fn beginClick(self: *OwnedEngine, target: owned_dom.Target) Error!void {
        if (!self.parser.owned_dom_bindings.?.properties.click_events) return;
        const serial = std.math.add(u32, self.parser.owned_click_serial, 1) catch return error.HostRejected;
        self.parser.owned_click_serial = serial;
        self.parser.owned_click = .{ .serial = serial, .target = target, .current = target };
    }

    pub fn endClick(self: *OwnedEngine) void {
        self.parser.owned_click = null;
        if (self.parser.owned_click_slot) |slot| {
            self.parser.dom_objects[slot] = null;
            self.state.objects.invalidateSlot(slot);
        }
    }

    pub fn clickCanceled(self: *OwnedEngine) bool {
        return if (self.parser.owned_click) |turn| turn.canceled else false;
    }

    pub fn invoke(self: *OwnedEngine, ref: CallableRef, target: owned_dom.Target, phase: owned_event.Phase) Error!void {
        self.parser.budget = default_steps;
        self.parser.stack_floor = native_stack.floor();
        const receiver = try self.parser.domObject(switch (target) {
            .element => |id| .{ .element = id },
            .document => .document,
        });
        if (self.parser.owned_click) |*turn| {
            turn.current = target;
            turn.phase = phase;
            const fnc = (try self.parser.getClosure(ref)).function;
            if (fnc.param_count == 1) {
                const arg = try self.parser.domObject(.{ .click_event = turn.serial });
                _ = try self.parser.callFunction(ref, &.{arg}, receiver);
                var unused: Value = .undefined;
                try self.state.compactWithParser(&unused, &self.parser);
                return;
            }
        }
        _ = try self.parser.callFunction(ref, &.{}, receiver);
        var unused: Value = .undefined;
        try self.state.compactWithParser(&unused, &self.parser);
    }
};

const Kind = enum {
    eof,
    name,
    num,
    radix_num,
    bigint_literal,
    legacy_octal,
    reserved,
    debugger,
    text,
    true,
    false,
    null,
    undefined,
    let,
    @"const",
    @"var",
    @"if",
    @"else",
    @"while",
    do,
    @"for",
    @"break",
    @"continue",
    @"switch",
    function,
    class,
    extends,
    @"return",
    throw,
    @"try",
    @"catch",
    finally,
    case,
    default,
    plus,
    minus,
    inc,
    dec,
    mul,
    div,
    rem,
    power,
    bit_and,
    bit_or,
    bit_xor,
    bit_not,
    shl,
    shr,
    ushr,
    bang,
    typeof,
    instanceof,
    delete,
    new,
    arrow,
    this,
    void,
    assign,
    add_assign,
    sub_assign,
    mul_assign,
    div_assign,
    rem_assign,
    pow_assign,
    bit_and_assign,
    bit_or_assign,
    xor_assign,
    shl_assign,
    shr_assign,
    ushr_assign,
    and_assign,
    or_assign,
    nullish_assign,
    eq,
    neq,
    loose_eq,
    loose_neq,
    less,
    greater,
    le,
    ge,
    and_and,
    or_or,
    nullish,
    lparen,
    rparen,
    lbracket,
    rbracket,
    in,
    lbrace,
    rbrace,
    semicolon,
    comma,
    dot,
    question,
    optional_dot,
    escaped_name,
    regexp_literal,
    template_start,
    template_continuation,
    colon,
};

const Token = struct { kind: Kind, bytes: []const u8, newline_before: bool };

fn provisionalSlash(kind: Kind) bool {
    return kind == .div or kind == .div_assign;
}

fn unicodeLineTerminator(bytes: []const u8) bool {
    return bytes.len >= 3 and bytes[0] == 0xe2 and bytes[1] == 0x80 and
        (bytes[2] == 0xa8 or bytes[2] == 0xa9);
}
const Lexer = struct {
    source: []const u8,
    pos: usize = 0,
    // Cursor snapshots preserve the extent of the consumed token, not the
    // start of the lookahead after its comments and whitespace.
    previous_end: usize = 0,
    count: usize = 0,
    templates: template_lex.Nesting(max_depth) = .{},
    strict: bool = false,

    fn peek(self: *const Lexer, offset: usize) ?u8 {
        return if (self.pos + offset < self.source.len) self.source[self.pos + offset] else null;
    }
    fn eat(self: *Lexer, c: u8) bool {
        if (self.peek(0) != c) return false;
        self.pos += 1;
        return true;
    }
    fn digits(self: *Lexer, preceded_by_digit: bool) Error!void {
        var previous_digit = preceded_by_digit;
        while (self.peek(0)) |c| {
            if (std.ascii.isDigit(c)) {
                previous_digit = true;
            } else if (c == '_') {
                if (!previous_digit or !std.ascii.isDigit(self.peek(1) orelse return error.InvalidSyntax))
                    return error.InvalidSyntax;
                previous_digit = false;
            } else break;
            self.pos += 1;
        }
    }

    fn radixDigits(self: *Lexer, radix: u8) Error!bool {
        var previous_digit = false;
        var saw_digit = false;
        while (self.peek(0)) |c| {
            if (c == '_') {
                if (!previous_digit or self.peek(1) == null or digitForRadix(self.peek(1).?, radix) == null)
                    return error.InvalidSyntax;
                previous_digit = false;
            } else if (digitForRadix(c, radix) != null) {
                previous_digit = true;
                saw_digit = true;
            } else break;
            self.pos += 1;
        }
        if (!saw_digit) return error.InvalidSyntax;
        const bigint_suffix = self.eat('n');
        if (self.peek(0)) |remaining| if (nameContinue(remaining) or remaining == '\\') return error.InvalidSyntax;
        return bigint_suffix;
    }

    fn numberExponent(self: *Lexer) Error!void {
        if (!self.eat('e') and !self.eat('E')) return;
        _ = self.eat('+') or self.eat('-');
        const start = self.pos;
        try self.digits(false);
        if (self.pos == start) return error.InvalidSyntax;
    }

    fn identifierEscape(self: *Lexer) Error!void {
        if (!self.eat('u')) return error.InvalidSyntax;
        if (self.eat('{')) {
            var count: usize = 0;
            while (self.peek(0)) |c| {
                if (digitForRadix(c, 16) == null) break;
                self.pos += 1;
                count += 1;
            }
            if (count == 0 or !self.eat('}')) return error.InvalidSyntax;
        } else for (0..4) |_| {
            if (digitForRadix(self.peek(0) orelse return error.InvalidSyntax, 16) == null) return error.InvalidSyntax;
            self.pos += 1;
        }
    }

    // The grammar has selected a PrimaryExpression, so a provisional '/'
    // or '/=' at this cursor cannot be a DivPunctuator. Keep trivia, token
    // fuel and template state on the same lexer; only the raw end changes.
    fn promoteRegExpPrimary(self: *Lexer, provisional: Token) Error!Token {
        std.debug.assert(provisionalSlash(provisional.kind));
        const at = self.pos - provisional.bytes.len;
        const goal: regexp_lex.Goal = if (self.templates.markers != 0)
            .input_element_reg_exp_or_template_tail
        else
            .input_element_reg_exp;
        const literal = (regexp_lex.scan(self.source, at, goal, regexp_lex.asciiIdentifierPart) catch |err|
            return switch (err) {
                error.InvalidSourceCharacter => error.InvalidString,
                error.UnterminatedRegExp => error.InvalidSyntax,
                error.UnclassifiedFlagBoundary => error.UnsupportedSyntax,
            }) orelse return error.InvalidSyntax;
        self.pos = literal.token.end;
        return .{
            .kind = .regexp_literal,
            .bytes = self.source[literal.token.start..literal.token.end],
            .newline_before = provisional.newline_before,
        };
    }

    fn next(self: *Lexer) Error!Token {
        self.previous_end = self.pos;
        var newline = false;
        while (self.peek(0)) |c| {
            const width = spaceWidth(self.source[self.pos..]);
            if (width != 0) {
                newline = newline or c == '\n' or c == '\r' or unicodeLineTerminator(self.source[self.pos..]);
                self.pos += width;
            } else if (c == '/' and self.peek(1) == '/') {
                self.pos += 2;
                while (self.peek(0)) |n| : (self.pos += 1) {
                    if (n == '\n' or n == '\r' or unicodeLineTerminator(self.source[self.pos..])) break;
                }
            } else if (c == '/' and self.peek(1) == '*') {
                self.pos += 2;
                const end = std.mem.indexOfPos(u8, self.source, self.pos, "*/") orelse return error.InvalidSyntax;
                newline = newline or containsLineTerminator(self.source[self.pos..end]);
                self.pos = end + 2;
            } else break;
        }
        const start = self.pos;
        const ch = self.peek(0) orelse return .{ .kind = .eof, .bytes = "", .newline_before = newline };
        if (self.count == max_tokens) return error.TokenLimit;
        self.count += 1;
        self.pos += 1;
        const kind: Kind = switch (ch) {
            '(', ')', '[', ']', '{', '}', ';', ',', '?', ':', '+', '-', '*', '/', '%', '<', '>', '=', '!', '&', '|', '^', '~' => blk: {
                break :blk switch (ch) {
                    '(' => .lparen,
                    ')' => .rparen,
                    '[' => .lbracket,
                    ']' => .rbracket,
                    '{' => open: {
                        try self.templates.openBrace();
                        break :open .lbrace;
                    },
                    '}' => close: {
                        if (!self.templates.closesSubstitution()) break :close .rbrace;
                        try self.templates.scan(self.source, &self.pos);
                        break :close .template_continuation;
                    },
                    ';' => .semicolon,
                    ',' => .comma,
                    '?' => if (self.eat('?')) (if (self.eat('=')) .nullish_assign else .nullish) else if (self.peek(0) == '.' and !std.ascii.isDigit(self.peek(1) orelse 0)) optional: {
                        self.pos += 1;
                        break :optional .optional_dot;
                    } else .question,
                    ':' => .colon,
                    '+' => if (self.eat('+')) .inc else if (self.eat('=')) .add_assign else .plus,
                    '-' => if (self.eat('-')) .dec else if (self.eat('=')) .sub_assign else .minus,
                    '*' => if (self.eat('*')) (if (self.eat('=')) .pow_assign else .power) else if (self.eat('=')) .mul_assign else .mul,
                    '/' => if (self.eat('=')) .div_assign else .div,
                    '%' => if (self.eat('=')) .rem_assign else .rem,
                    '<' => if (self.eat('<')) (if (self.eat('=')) .shl_assign else .shl) else if (self.eat('=')) .le else .less,
                    '>' => if (self.eat('>')) greater: {
                        const shift: Kind = if (self.eat('>')) .ushr else .shr;
                        if (self.eat('=')) break :greater if (shift == .ushr) .ushr_assign else .shr_assign;
                        break :greater shift;
                    } else if (self.eat('=')) .ge else .greater,
                    '=' => if (self.eat('=')) (if (self.eat('=')) .eq else .loose_eq) else if (self.eat('>')) .arrow else .assign,
                    '!' => if (self.eat('=')) (if (self.eat('=')) .neq else .loose_neq) else .bang,
                    '&' => if (self.eat('&')) (if (self.eat('=')) .and_assign else .and_and) else if (self.eat('=')) .bit_and_assign else .bit_and,
                    '|' => if (self.eat('|')) (if (self.eat('=')) .or_assign else .or_or) else if (self.eat('=')) .bit_or_assign else .bit_or,
                    '^' => if (self.eat('=')) .xor_assign else .bit_xor,
                    '~' => .bit_not,
                    else => unreachable,
                };
            },
            '.' => blk: {
                const next_byte = self.peek(0) orelse break :blk .dot;
                if (!std.ascii.isDigit(next_byte)) break :blk .dot;
                try self.digits(false);
                try self.numberExponent();
                break :blk .num;
            },
            '\'', '"' => blk: {
                while (self.peek(0)) |c| {
                    self.pos += 1;
                    if (c == ch) break :blk .text;
                    if (c == '\n' or c == '\r') return error.InvalidString;
                    if (c == '\\') {
                        const escaped = self.peek(0) orelse return error.InvalidString;
                        if (unicodeLineTerminator(self.source[self.pos..])) {
                            self.pos += 3;
                            continue;
                        }
                        self.pos += 1;
                        if (escaped == '\r') _ = self.eat('\n');
                    }
                } else return error.InvalidString;
            },
            '0'...'9' => blk: {
                if (ch == '0') {
                    if (self.peek(0)) |prefix_byte| {
                        if (radixBits(prefix_byte)) |bits| {
                            self.pos += 1;
                            const bigint_suffix = try self.radixDigits(@as(u8, 1) << bits);
                            break :blk if (bigint_suffix) .bigint_literal else .radix_num;
                        }
                    }
                }
                if (ch == '0' and self.peek(0) == '_') return error.InvalidSyntax;
                if (ch == '0' and std.ascii.isDigit(self.peek(0) orelse 0)) {
                    if (self.strict) return error.InvalidSyntax;
                    var octal = true;
                    while (self.peek(0)) |c| {
                        if (!std.ascii.isDigit(c)) break;
                        if (c >= '8') octal = false;
                        self.pos += 1;
                    }
                    if (self.peek(0) == '_' or self.peek(0) == 'n') return error.InvalidSyntax;
                    if (octal) {
                        if (self.peek(0)) |suffix| {
                            if (nameContinue(suffix) or suffix == '\\') return error.InvalidSyntax;
                        }
                        break :blk .legacy_octal;
                    }
                } else {
                    try self.digits(true);
                    if (self.eat('n')) {
                        if (self.peek(0)) |remaining| if (nameContinue(remaining) or remaining == '\\') return error.InvalidSyntax;
                        break :blk .bigint_literal;
                    }
                }
                if (self.eat('.')) try self.digits(false);
                try self.numberExponent();
                break :blk .num;
            },
            0x60 => blk: {
                try self.templates.scan(self.source, &self.pos);
                break :blk .template_start;
            },
            'a'...'z', 'A'...'Z', '_', '$', 0x5c => blk: {
                var escaped = ch == 0x5c;
                if (escaped) try self.identifierEscape();
                while (self.peek(0)) |c| {
                    if (nameContinue(c)) {
                        self.pos += 1;
                    } else if (c == 0x5c) {
                        self.pos += 1;
                        try self.identifierEscape();
                        escaped = true;
                    } else break;
                }
                if (escaped) break :blk .escaped_name;
                const bytes = self.source[start..self.pos];
                if (std.mem.eql(u8, bytes, "debugger")) break :blk .debugger;
                for ([_]struct { []const u8, Kind }{
                    .{ "true", .true },         .{ "false", .false },      .{ "null", .null },            .{ "undefined", .undefined },
                    .{ "let", .let },           .{ "const", .@"const" },   .{ "if", .@"if" },             .{ "else", .@"else" },
                    .{ "typeof", .typeof },     .{ "void", .void },        .{ "delete", .delete },        .{ "new", .new },
                    .{ "this", .this },         .{ "var", .@"var" },       .{ "while", .@"while" },       .{ "do", .do },
                    .{ "for", .@"for" },        .{ "break", .@"break" },   .{ "continue", .@"continue" }, .{ "switch", .@"switch" },
                    .{ "case", .case },         .{ "default", .default },  .{ "class", .class },          .{ "extends", .extends },
                    .{ "function", .function }, .{ "return", .@"return" }, .{ "throw", .throw },          .{ "try", .@"try" },
                    .{ "catch", .@"catch" },    .{ "finally", .finally },  .{ "in", .in },                .{ "instanceof", .instanceof },
                }) |rule| if (std.mem.eql(u8, bytes, rule[0])) break :blk rule[1];
                for ([_][]const u8{
                    "break",  "case",   "catch",   "class", "continue", "default", "delete",     "do",
                    "enum",   "export", "extends", "for",   "function", "import",  "instanceof", "new",
                    "return", "super",  "switch",  "this",  "try",      "while",   "with",
                }) |word| if (std.mem.eql(u8, bytes, word)) break :blk .reserved;
                if (std.mem.eql(u8, bytes, "await") or std.mem.eql(u8, bytes, "yield")) return error.UnsupportedSyntax;
                if (bytes.len > max_name) return error.NameLimit;
                break :blk .name;
            },
            else => return error.UnsupportedSyntax,
        };
        return .{ .kind = kind, .bytes = self.source[start..self.pos], .newline_before = newline };
    }
};

fn containsLineTerminator(bytes: []const u8) bool {
    return std.mem.indexOfAny(u8, bytes, "\r\n") != null or
        std.mem.indexOf(u8, bytes, "\u{2028}") != null or
        std.mem.indexOf(u8, bytes, "\u{2029}") != null;
}

/// Script directive prologue, limited to grammar admitted by this VM.
fn strictDirective(source: []const u8) Error!bool {
    var scan: Lexer = .{ .source = source };
    var current = try scan.next();
    while (current.kind == .text) {
        const after = try scan.next();
        const standalone = after.kind == .semicolon or after.kind == .eof or after.kind == .rbrace or
            (after.newline_before and Parser.precedence(after.kind) == 0 and after.kind != .question and
                after.kind != .dot and after.kind != .optional_dot and after.kind != .lparen and after.kind != .template_start);
        if (!standalone) return false;
        if (std.mem.eql(u8, current.bytes, "'use strict'") or
            std.mem.eql(u8, current.bytes, "\"use strict\"")) return true;
        current = if (after.kind == .semicolon) try scan.next() else after;
    }
    return false;
}

const radixBits = number_text.radixBits;
const digitForRadix = number_text.digitForRadix;
const parseRadix = number_text.parseRadix;
const parseIntegerRadix = number_text.parseIntegerRadix;

fn nameContinue(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '$';
}

fn hexEscape(bytes: []const u8, start: usize, count: usize) Error!u21 {
    if (start > bytes.len or count > bytes.len - start) return error.InvalidString;
    var cp: u21 = 0;
    for (bytes[start..][0..count]) |c| {
        const n = std.fmt.charToDigit(c, 16) catch return error.InvalidString;
        cp = cp * 16 + n;
    }
    return cp;
}

const LiteralMode = enum { sloppy, strict, template };

fn decode(raw: []const u8, strict: bool) Error!String {
    var out: String = .{};
    try appendDecoded(&out, raw[1 .. raw.len - 1], if (strict) .strict else .sloppy);
    return out;
}

// Both literal forms share one escape decoder and canonical WTF-8 writer.
// Only unescaped line breaks in a template have CR/CRLF normalization.
fn appendDecoded(out: *String, bytes: []const u8, mode: LiteralMode) Error!void {
    var i: usize = 0;
    while (i < bytes.len) : (i += 1) {
        var c = bytes[i];
        if (mode == .template and c == '\r') {
            if (i + 1 < bytes.len and bytes[i + 1] == '\n') i += 1;
            c = '\n';
        }
        if (c == '\\') {
            i += 1;
            if (i >= bytes.len) return error.InvalidString;
            const kind = bytes[i];
            if (unicodeLineTerminator(bytes[i..])) {
                i += 2;
                continue;
            }
            if (kind == '\n') continue;
            if (kind == '\r') {
                if (i + 1 < bytes.len and bytes[i + 1] == '\n') i += 1;
                continue;
            }
            if (kind == 'x' or kind == 'u') {
                if (kind == 'u' and i + 1 < bytes.len and bytes[i + 1] == '{') {
                    i += 2;
                    var scalar: u32 = 0;
                    const first = i;
                    while (i < bytes.len and bytes[i] != '}') : (i += 1) {
                        const digit = std.fmt.charToDigit(bytes[i], 16) catch return error.InvalidSyntax;
                        scalar = scalar * 16 + digit;
                        if (scalar > 0x10ffff) return error.InvalidSyntax;
                    }
                    if (i == first or i == bytes.len) return error.InvalidSyntax;
                    const code = string_units.encode(@intCast(scalar)) catch return error.InvalidString;
                    try out.append(code.slice());
                    continue;
                }
                const digits: usize = if (kind == 'x') 2 else 4;
                const cp = hexEscape(bytes, i + 1, digits) catch return error.InvalidSyntax;
                i += digits;
                const code = string_units.encode(cp) catch return error.InvalidString;
                try out.append(code.slice());
                continue;
            }
            if (std.ascii.isDigit(kind)) {
                const following_digit = i + 1 < bytes.len and std.ascii.isDigit(bytes[i + 1]);
                if (kind == '0' and !following_digit) {
                    try out.append(&.{0});
                    continue;
                }
                if (mode != .sloppy) return error.InvalidSyntax;
                var legacy: u8 = kind;
                if (kind <= '7') {
                    legacy -= '0';
                    var remaining: usize = if (kind <= '3') 2 else 1;
                    while (remaining > 0 and i + 1 < bytes.len and bytes[i + 1] >= '0' and bytes[i + 1] <= '7') : (remaining -= 1) {
                        i += 1;
                        legacy = legacy * 8 + (bytes[i] - '0');
                    }
                }
                var utf8: [4]u8 = undefined;
                const length = std.unicode.utf8Encode(legacy, &utf8) catch unreachable;
                try out.append(utf8[0..length]);
                continue;
            }
            c = switch (kind) {
                'n' => '\n',
                'r' => '\r',
                't' => '\t',
                'b' => 8,
                'f' => 12,
                'v' => 11,
                '\\', '\'', '"' => kind,
                // Identity escapes preserve the remaining UTF-8 source bytes
                // on subsequent loop iterations.
                else => kind,
            };
        }
        try out.append(&.{c});
    }
}

const Cursor = struct { lexer: Lexer, token: Token };

const Declarations = struct {
    const Entry = struct { scope: usize, function_scope: usize, name: []const u8, immutable: bool, script_var: bool, class_lexical: bool = false };
    const Parameter = struct {
        name: []const u8 = "",
        pattern: ?Cursor = null,
        initializer: ?Cursor = null,
        rest: bool = false,
    };
    const Function = struct {
        name: []const u8,
        offset: usize,
        declaration: bool,
        owner: usize,
        has_parameter_expressions: bool = false,
        non_simple_parameters: bool = false,
        method: bool = false,
        parameter_names: [max_bindings][]const u8 = undefined,
        parameter_name_count: usize = 0,
        arrow: bool = false,
        references_arguments: bool = false,
        concise: bool = false,
        params: [max_args]Parameter = undefined,
        param_count: usize = 0,
        formal_length: usize = 0,
        strict: bool = false,
        scope: usize,
        body: Cursor,
        after: Cursor = undefined,
        source_end: usize = 0,
    };
    const Handler = struct { block: Cursor, binding: ?[]const u8 };
    const TryStatement = struct {
        offset: usize,
        body: Cursor,
        handler: ?Handler = null,
        finalizer: ?Cursor = null,
        after: Cursor = undefined,
    };
    tries: [max_try_statements]TryStatement = undefined,
    try_count: usize = 0,
    entries: [max_declarations]Entry = undefined,
    functions: [max_functions]Function = undefined,
    function_count: usize = 0,
    // Scope IDs are source byte offsets, capped before parsing.
    parents: [max_source + 1]u16 = undefined,
    len: usize = 0,

    fn record(self: *Declarations, scope: usize, function_scope: usize, name: []const u8, immutable: bool, script_var: bool) Error!void {
        for (self.entries[0..self.len]) |e| {
            if (e.scope == scope and std.mem.eql(u8, e.name, name)) {
                if (e.script_var and script_var) return;
                return error.DuplicateBinding;
            }
        }
        if (self.len == self.entries.len) return error.BindingLimit;
        self.entries[self.len] = .{ .scope = scope, .function_scope = function_scope, .name = name, .immutable = immutable, .script_var = script_var };
        self.len += 1;
    }

    fn validateVarScopes(self: *const Declarations) Error!void {
        for (self.entries[0..self.len]) |variable| {
            if (!variable.script_var) continue;
            for (self.entries[0..self.len]) |lexical| {
                if (lexical.script_var or lexical.function_scope != variable.function_scope or !std.mem.eql(u8, lexical.name, variable.name)) continue;
                if (lexical.scope == 0) return error.DuplicateBinding;
                var scope = variable.scope;
                while (scope != 0) : (scope = self.parents[scope]) {
                    if (scope == lexical.scope) return error.DuplicateBinding;
                }
            }
        }
    }

    fn findFunction(self: *const Declarations, name: []const u8) ?*const Function {
        for (self.functions[0..self.function_count]) |*func| {
            if (func.declaration and func.owner == 0 and std.mem.eql(u8, func.name, name)) return func;
        }
        return null;
    }

    fn templateAt(self: *const Declarations, offset: usize) ?*const Function {
        for (self.functions[0..self.function_count]) |*func| if (func.offset == offset) return func;
        return null;
    }

    fn validateFunctionBindings(self: *const Declarations, state: *const State) Error!void {
        for (self.functions[0..self.function_count]) |func| {
            if (func.declaration and func.owner == 0 and state.find(func.name) != null) return error.UnsupportedSyntax;
            for (self.entries[0..self.len]) |item| {
                if (func.declaration and func.owner == 0 and item.function_scope == 0 and (item.scope == 0 or item.script_var) and std.mem.eql(u8, func.name, item.name)) {
                    return if (item.script_var) error.UnsupportedSyntax else error.DuplicateBinding;
                }
                if (func.declaration and func.owner != 0 and item.scope == func.owner and
                    !item.script_var and std.mem.eql(u8, item.name, func.name)) return error.DuplicateBinding;
                if (item.scope == func.scope and !item.script_var) {
                    for (func.parameter_names[0..func.parameter_name_count]) |param| {
                        if (std.mem.eql(u8, item.name, param)) return error.DuplicateBinding;
                    }
                }
            }
        }
    }

    fn predeclareFunctionVars(self: *const Declarations, state: *State, owner: usize, bottom: usize) Error!void {
        for (self.entries[0..self.len]) |item| {
            if (!item.script_var or item.function_scope != owner) continue;
            if (state.findRange(item.name, bottom, state.len) != null) continue;
            try state.predeclare(item.name, false);
            state.items[state.len - 1].initialized = true;
            state.items[state.len - 1].script_var = true;
        }
    }

    fn predeclareScriptVars(self: *const Declarations, state: *State) Error!void {
        for (self.entries[0..self.len]) |e| {
            if (!e.script_var or e.function_scope != 0) continue;
            if (state.find(e.name)) |i| {
                if (!state.items[i].script_var) return error.DuplicateBinding;
                continue;
            }
            try state.predeclare(e.name, false);
            state.items[state.len - 1].initialized = true;
            state.items[state.len - 1].script_var = true;
        }
    }

    fn predeclare(self: *const Declarations, scope: usize, state: *State) Error!void {
        for (self.entries[0..self.len]) |e| {
            if (e.scope != scope or e.script_var) continue;
            try state.predeclare(e.name, e.immutable);
            state.items[state.len - 1].enumeration_lexical = e.class_lexical;
        }
    }
};

const Parser = struct {
    tokens: Lexer,
    state: *State,
    host: ?Host,
    tok: Token = undefined,
    member_this: ?MemberReceiver = null,
    depth: usize = 0,
    declarations: *Declarations,
    validating: bool = false,
    parser_dom_syntax: bool = false,
    regexp_syntax: bool = false,
    owned_dom_bindings: ?OwnedBindings = null,
    owned_click_serial: u32 = 0,
    owned_click: ?owned_event.Turn = null,
    owned_click_slot: ?u16 = null,
    dom_objects: [heap.max_objects]?ParserDomObject = @splat(null),
    scope: usize = 0,
    budget: usize = 0,
    loop_depth: usize = 0,
    break_depth: usize = 0,
    loop_flow: LoopFlow = .normal,
    function_scope: usize = 0,
    global_limit: usize = 0,
    locals_bottom: usize = 0,
    arguments_local_floor: usize = 0,
    arguments_lexical_missing: bool = false,
    arguments_lexical_cell: ?u16 = null,
    validating_arguments_reference: bool = false,
    argument_maps: [heap.max_objects]?ArgumentMap = @splat(null),
    return_value: Value = .undefined,
    thrown: Value = .undefined,
    cells: [max_cells]Cell = undefined,
    cell_count: u16 = 0,
    capture_storage: [max_captures]Capture = undefined,
    capture_count: u16 = 0,
    callables: [max_callables]Closure = undefined,
    bound_functions: [max_callables]?BoundFunction = @splat(null),
    callable_count: u16 = 0,
    call_depth: usize = 0,
    native_dispatch_depth: NativeDispatchDepth = .{},
    top_callables: [max_functions]?CallableRef = @splat(null),
    classes: [max_classes]ClassRecord = undefined,
    class_count: u16 = 0,
    callable_properties: [max_callables]?heap.Ref = @splat(null),
    // Owned canonical keys for names first requested by reflection. Each
    // callable slot is initialized on creation just like its closure.
    computed_method_keys: [max_callables]?heap.Key = undefined,
    literal_method_homes: [max_callables]?heap.Ref = undefined,
    validating_literal_method: bool = false,
    literal_home: ?heap.Ref = null,

    this_value: ?Value = null,
    this_needs_box: bool = false,
    arguments_view: ?ArgumentsView = null,
    formal_collector: ?*FormalCollector = null,

    bigint_regions: bigint_core.Regions = .{},
    bigint_policy: bigint_reclaim.Policy = .pressure,
    // BigInts stored below the floor existed when the running function was
    // called. Suspended native code may hold them in its own locals, so they
    // are neither moved nor reclaimed until that call returns.
    bigint_floor: u32 = 0,
    // Store length after this activation's last reclaim, or at its start.
    bigint_clean: u32 = 0,
    held_values: ?*HeldValue = null,
    stack_floor: usize = 0,

    /// A value that only a suspended statement's native frame refers to while
    /// further statements run in the same activation.
    const HeldValue = struct { value: *Value, next: ?*HeldValue };

    const ClassRecord = struct {
        properties: heap.Ref,
        prototype: heap.Ref,
        parent: ?CallableRef,
        initializer: ?CallableRef = null,
        anonymous_expression_start: ?usize = null,
        anonymous_expression_after: ?Cursor = null,
        source_start: usize = 0,
        source_end: usize = 0,
    };
    const FormalCollector = struct {
        names: [max_bindings][]const u8 = undefined,
        count: usize = 0,
        duplicate: bool = false,
        contains_expression: bool = false,

        fn add(self: *FormalCollector, name: []const u8) Error!void {
            for (self.names[0..self.count]) |prior| {
                if (std.mem.eql(u8, prior, name)) {
                    self.duplicate = true;
                    return;
                }
            }
            if (self.count == self.names.len) return error.BindingLimit;
            self.names[self.count] = name;
            self.count += 1;
        }
    };

    const ArgumentsView = struct {
        actual: []const Value,
        function: *const Declarations.Function,
        parameters: [max_args]usize,
        callee: CallableRef,
        materialized: ?heap.Ref = null,
        binding: ?u16 = null,
    };
    const ArgumentMap = struct {
        owner: heap.Ref,
        cells: [max_args]?u16 = @splat(null),
    };

    const Cell = struct { value: Value, initialized: bool, enumeration_lexical: bool = false };
    const Capture = struct { name: [max_name]u8, len: usize, immutable: bool, script_var: bool, cell: u16 };
    const Closure = struct {
        function: *const Declarations.Function,
        begin: u16,
        end: u16,
        lexical_this: ?Value,
        inferred_name: []const u8 = "",
        arguments_lexical_missing: bool = false,
        arguments_lexical_cell: ?u16 = null,
    };

    const LoopFlow = enum { normal, breaking, continuing, returning };
    const Mark = Cursor;

    fn mark(self: *const Parser) Mark {
        return .{ .lexer = self.tokens, .token = self.tok };
    }

    fn rewind(self: *Parser, checkpoint: Mark) void {
        self.tokens = checkpoint.lexer;
        self.tok = checkpoint.token;
    }

    fn findBinding(self: *const Parser, name: []const u8) ?usize {
        if (self.function_scope == 0) return self.state.find(name);
        return self.state.findRange(name, self.locals_bottom, self.state.len) orelse
            self.state.findRange(name, 0, self.global_limit);
    }

    fn bindingCell(self: *const Parser, i: usize) Cell {
        const binding = &self.state.items[i];
        return if (binding.cell) |cell| self.cells[cell] else .{ .value = binding.value, .initialized = binding.initialized, .enumeration_lexical = binding.enumeration_lexical };
    }

    fn setBinding(self: *Parser, i: usize, value: Value) void {
        const binding = &self.state.items[i];
        if (binding.cell) |cell| {
            self.cells[cell].value = value;
            self.cells[cell].initialized = true;
        } else {
            binding.value = value;
            binding.initialized = true;
        }
    }

    fn disconnectCells(self: *Parser, bottom: usize) void {
        for (self.state.items[bottom..self.state.len]) |*binding| {
            if (binding.cell) |cell| {
                binding.value = self.cells[cell].value;
                binding.initialized = self.cells[cell].initialized;
                binding.enumeration_lexical = self.cells[cell].enumeration_lexical;
                binding.cell = null;
            }
        }
    }

    fn lift(self: *Parser, i: usize) Error!u16 {
        const binding = &self.state.items[i];
        if (binding.cell) |cell| return cell;
        if (self.cell_count == max_cells) return error.CallableLimit;
        const index = self.cell_count;
        self.cells[index] = .{ .value = binding.value, .initialized = binding.initialized, .enumeration_lexical = binding.enumeration_lexical };
        self.cell_count += 1;
        binding.cell = index;
        return index;
    }

    fn closure(self: *Parser, func: *const Declarations.Function, top: bool) Error!CallableRef {
        const template_index = (@intFromPtr(func) - @intFromPtr(&self.declarations.functions)) / @sizeOf(Declarations.Function);
        if (top) {
            if (self.top_callables[template_index]) |resident| return resident;
        }
        if (self.callable_count == max_callables) return error.CallableLimit;
        const first = self.capture_count;
        if (!top) {
            const floor = if (self.function_scope == 0) self.global_limit else self.locals_bottom;
            for (floor..self.state.len) |i| {
                if (self.capture_count == max_captures) return error.CallableLimit;
                const cell = try self.lift(i);
                const binding = &self.state.items[i];
                self.capture_storage[self.capture_count] = .{
                    .name = binding.name,
                    .len = binding.len,
                    .immutable = binding.immutable,
                    .script_var = binding.script_var,
                    .cell = cell,
                };
                self.capture_count += 1;
            }
        }
        const index = self.callable_count;
        const lexical_this = if (func.arrow) try self.materializeThis() else null;
        const lexical_arguments = func.arrow and self.implicitArgumentsName("arguments");
        const lexical_arguments_cell = if (lexical_arguments and func.references_arguments and
            (self.arguments_view != null or self.arguments_lexical_cell != null) and !formalArguments(func))
            try self.ensureImplicitArgumentCell()
        else
            null;
        self.callables[index] = .{
            .function = func,
            .begin = first,
            .end = self.capture_count,
            .lexical_this = lexical_this,
            .arguments_lexical_missing = lexical_arguments,
            .arguments_lexical_cell = lexical_arguments_cell,
        };
        self.computed_method_keys[index] = null;
        self.literal_method_homes[index] = null;
        self.callable_count += 1;
        const ref: CallableRef = .{ .index = index, .epoch = self.state.callable_epoch };
        if (top) self.top_callables[template_index] = ref;
        return ref;
    }

    fn materializeThis(self: *Parser) Error!?Value {
        if (self.this_needs_box) {
            // A sloppy call boxes a primitive anew per invocation. Defer
            // allocation when this is never read, preserving callback capacity.
            const primitive = self.this_value.?;
            const ref = try self.boxPrimitive(primitive);
            self.this_value = .{ .object = ref };
            self.this_needs_box = false;
        }
        return self.this_value;
    }

    fn getClosure(self: *const Parser, ref: CallableRef) Error!Closure {
        if (ref.epoch != self.state.callable_epoch or ref.index >= self.callable_count) return error.ExpiredCallable;
        return self.callables[ref.index];
    }

    fn charge(self: *Parser, active: bool) Error!void {
        if (!active) return;
        if (self.budget == 0) return error.WorkLimit;
        self.budget -= 1;
    }

    /// The only place where storage is reclaimed during a turn. It is reached
    /// before a statement runs and when a script function has returned, when
    /// every BigInt made since the floor is held by a visited root or is dead.
    fn reclaimBigInts(self: *Parser, returned: ?*Value) Error!void {
        const store = &self.state.bigints;
        const returned_limbs: ?u32 = if (returned) |value|
            (if (value.* == .bigint and value.bigint.start >= self.bigint_floor) value.bigint.len else 0)
        else
            null;
        if (!bigint_reclaim.due(self.bigint_policy, store, self.bigint_floor, self.bigint_clean, returned_limbs)) return;
        try bigint_reclaim.sweep(self.state, @as(?*Parser, self), returned, self.bigint_floor, false);
        self.bigint_clean = store.len;
    }

    fn start(self: *Parser) Error!void {
        self.tok = try self.tokens.next();
    }
    fn advance(self: *Parser) Error!Token {
        const old = self.tok;
        self.tok = try self.tokens.next();
        return old;
    }
    fn eat(self: *Parser, k: Kind) Error!bool {
        if (self.tok.kind != k) return false;
        _ = try self.advance();
        return true;
    }
    fn need(self: *Parser, k: Kind) Error!Token {
        if (self.tok.kind != k) return error.InvalidSyntax;
        return self.advance();
    }
    /// Every native recursion passes here, directly or in what it calls.
    fn checkStack(self: *const Parser) Error!void {
        if (@frameAddress() < self.stack_floor) return error.DepthLimit;
    }

    fn enter(self: *Parser) Error!void {
        try self.checkStack();
        if (self.depth == max_depth) return error.DepthLimit;
        self.depth += 1;
    }
    fn program(self: *Parser, active: bool) Error!Value {
        var result: Value = .undefined;
        while (self.tok.kind != .eof) result = try self.statement(active);
        return result;
    }
    fn statement(self: *Parser, active: bool) Error!Value {
        try self.charge(active);
        if (active) try self.reclaimBigInts(null);
        try self.enter();
        defer self.depth -= 1;
        switch (self.tok.kind) {
            .debugger => {
                _ = try self.advance();
                try self.terminator();
                return .undefined; // No attached debugger in this VM.
            },
            .semicolon => {
                _ = try self.advance();
                return .undefined;
            },
            .lbrace => return self.blockStatement(active, null),
            .@"if" => {
                _ = try self.advance();
                _ = try self.need(.lparen);
                const decision = try self.sequenceExpression(active);
                _ = try self.need(.rparen);
                const selected = active and decision.truthy();
                const yes = try self.singleStatement(selected);
                if (try self.eat(.@"else")) {
                    const no = try self.singleStatement(active and !selected);
                    return if (selected) yes else no;
                }
                return yes;
            },
            .@"for", .@"while", .do => return self.loopStatement(active),
            .@"switch" => return self.switchStatement(active),
            .@"try" => return self.tryStatement(active),
            .throw => {
                _ = try self.advance();
                if (self.tok.newline_before) return error.InvalidSyntax;
                const value = try self.sequenceExpression(active);
                try self.terminator();
                if (active) {
                    self.thrown = value;
                    return error.ScriptThrow;
                }
                return .undefined;
            },
            .@"catch", .finally => return error.InvalidSyntax,
            .function => return self.functionDeclaration(),
            .class => return self.classDeclaration(active),
            .@"return" => {
                _ = try self.advance();
                if (self.function_scope == 0) return error.InvalidSyntax;
                const value: Value = if (self.tok.newline_before or self.tok.kind == .semicolon or self.tok.kind == .rbrace or self.tok.kind == .eof)
                    .undefined
                else
                    try self.sequenceExpression(active);
                try self.terminator();
                if (active) {
                    self.return_value = value;
                    self.loop_flow = .returning;
                }
                return .undefined;
            },
            .@"break", .@"continue" => {
                const control = (try self.advance()).kind;
                if ((if (control == .@"break") self.break_depth else self.loop_depth) == 0) return error.InvalidSyntax;
                if (self.tok.kind == .name and !self.tok.newline_before) return error.UnsupportedSyntax;
                try self.terminator();
                if (active) self.loop_flow = if (control == .@"break") .breaking else .continuing;
                return .undefined;
            },
            .@"var", .let, .@"const" => {
                try self.declare(active);
                try self.terminator();
                return .undefined;
            },
            else => {},
        }
        const result = try self.sequenceExpression(active);
        try self.terminator();
        return result;
    }

    fn blockStatement(self: *Parser, active: bool, restore_strict: ?bool) Error!Value {
        const opening = try self.advance();
        const old_scope = self.scope;
        const len = self.state.len;
        self.scope = (@intFromPtr(opening.bytes.ptr) - @intFromPtr(self.tokens.source.ptr)) + 1;
        if (self.validating) self.declarations.parents[self.scope] = @intCast(old_scope);
        defer {
            self.state.len = len;
            self.scope = old_scope;
        }
        if (active) try self.declarations.predeclare(self.scope, self.state);
        var result: Value = .undefined;
        var held: HeldValue = .{ .value = &result, .next = self.held_values };
        self.held_values = &held;
        defer self.held_values = held.next;
        while (self.tok.kind != .rbrace and self.tok.kind != .eof) {
            const running = active and self.loop_flow == .normal;
            const value = try self.statement(running);
            if (running and self.loop_flow == .normal) result = value;
        }
        if (restore_strict) |mode| self.tokens.strict = mode;
        _ = try self.need(.rbrace);
        return result;
    }

    fn tokenOffset(self: *const Parser) usize {
        return @intFromPtr(self.tok.bytes.ptr) - @intFromPtr(self.tokens.source.ptr);
    }

    fn requireBlock(self: *Parser) Error!Cursor {
        if (self.tok.kind != .lbrace) return error.InvalidSyntax;
        return self.mark();
    }

    const Completion = struct {
        value: Value = .undefined,
        flow: LoopFlow = .normal,
        returned: Value = .undefined,
        thrown: ?Value = null,
    };

    fn executeTryPart(self: *Parser, cursor: Cursor) Error!Completion {
        self.rewind(cursor);
        self.loop_flow = .normal;
        self.return_value = .undefined;
        const value = self.statement(true) catch |err| switch (err) {
            error.ScriptThrow => {
                // The completion owns the exception from here on. Left in the
                // parser, a handled one would stay a root in later turns.
                const thrown = self.thrown;
                self.thrown = .undefined;
                return .{ .thrown = thrown };
            },
            error.BigIntTypeError, error.SymbolTypeError => return .{ .thrown = try self.makeError(.TypeError, &.{}) },
            error.BigIntRangeError => return .{ .thrown = try self.makeError(.RangeError, &.{}) },
            else => return err,
        };
        return .{ .value = value, .flow = self.loop_flow, .returned = self.return_value };
    }

    fn executeCatch(self: *Parser, handler: Declarations.Handler, thrown: Value) Error!Completion {
        const len = self.state.len;
        defer self.state.len = len;
        if (handler.binding) |name| {
            try self.state.predeclare(name, false);
            self.state.items[len].value = thrown;
            self.state.items[len].initialized = true;
        }
        return self.executeTryPart(handler.block);
    }

    fn tryStatement(self: *Parser, active: bool) Error!Value {
        const offset = self.tokenOffset();
        if (self.validating) {
            if (self.declarations.try_count == max_try_statements) return error.TryLimit;
            const entry = self.declarations.try_count;
            self.declarations.try_count += 1;
            _ = try self.advance();
            var item: Declarations.TryStatement = .{ .offset = offset, .body = try self.requireBlock() };
            _ = try self.statement(false);
            if (try self.eat(.@"catch")) {
                var binding: ?[]const u8 = null;
                if (try self.eat(.lparen)) {
                    if (self.tok.kind == .lbrace) return error.UnsupportedSyntax;
                    const name = (try self.need(.name)).bytes;
                    if (self.tokens.strict and strictFunctionNameForbidden(name)) return error.InvalidSyntax;
                    binding = name;
                    _ = try self.need(.rparen);
                }
                const block = try self.requireBlock();
                const scope = self.tokenOffset() + 1;
                item.handler = .{ .block = block, .binding = binding };
                const initial = self.declarations.len;
                _ = try self.statement(false);
                if (binding) |name| {
                    for (self.declarations.entries[initial..self.declarations.len]) |declaration| {
                        if (declaration.scope == scope and !declaration.script_var and std.mem.eql(u8, declaration.name, name))
                            return error.DuplicateBinding;
                    }
                }
            }
            if (try self.eat(.finally)) {
                item.finalizer = try self.requireBlock();
                _ = try self.statement(false);
            }
            if (item.handler == null and item.finalizer == null) return error.InvalidSyntax;
            item.after = self.mark();
            self.declarations.tries[entry] = item;
            return .undefined;
        }

        // A throw can interrupt a block midway through an expression. Its
        // preflight cursors locate the continuation without re-running code.
        const plan = for (self.declarations.tries[0..self.declarations.try_count]) |*item| {
            if (item.offset == offset) break item;
        } else unreachable;
        defer self.rewind(plan.after);
        if (!active) return .undefined;
        var pending = try self.executeTryPart(plan.body);
        if (pending.thrown) |value| {
            if (plan.handler) |handler| pending = try self.executeCatch(handler, value);
        }
        if (plan.finalizer) |finalizer| {
            const outer_held = self.held_values;
            defer self.held_values = outer_held;
            var held_value: HeldValue = .{ .value = &pending.value, .next = outer_held };
            var held_return: HeldValue = .{ .value = &pending.returned, .next = &held_value };
            self.held_values = &held_return;
            var held_throw: HeldValue = undefined;
            if (pending.thrown) |*value| {
                held_throw = .{ .value = value, .next = &held_return };
                self.held_values = &held_throw;
            }
            const completion = try self.executeTryPart(finalizer);
            if (completion.thrown != null or completion.flow != .normal) pending = completion;
        }
        if (pending.thrown) |value| {
            self.thrown = value;
            return error.ScriptThrow;
        }
        self.return_value = pending.returned;
        self.loop_flow = pending.flow;
        return pending.value;
    }

    fn functionBody(self: *Parser, active: bool, restore_strict: bool) Error!Value {
        try self.charge(active);
        try self.enter();
        defer self.depth -= 1;
        return self.blockStatement(active, restore_strict);
    }

    fn singleStatement(self: *Parser, active: bool) Error!Value {
        if (self.tok.kind == .let or self.tok.kind == .@"const" or self.tok.kind == .class) return error.InvalidSyntax;
        if (self.tok.kind == .function) return error.UnsupportedSyntax;
        return self.statement(active);
    }

    fn patternStarts(kind: Kind) bool {
        return kind == .lbracket or kind == .lbrace;
    }

    fn afterPattern(self: *const Parser) Error!Cursor {
        return patternEnd(self.mark());
    }

    fn assignmentPatternEnd(self: *const Parser) Error!?Cursor {
        if (self.regexp_syntax and self.tok.kind == .lbracket) {
            var look = self.tokens;
            var first = try look.next();
            while (first.kind == .comma) first = try look.next();
            // An array assignment target cannot begin with a bare '/'.
            // Let the ordinary array parser own it, not delimiter scanning.
            if (provisionalSlash(first.kind)) return null;
        }
        return try patternEnd(self.mark());
    }

    fn patternEnd(initial: Cursor) Error!Cursor {
        var look = initial.lexer;
        var closes: [max_depth]Kind = undefined;
        var depth: usize = 0;
        var node = initial.token;
        while (true) {
            const close: ?Kind = switch (node.kind) {
                .lbracket => .rbracket,
                .lbrace => .rbrace,
                .lparen => .rparen,
                else => null,
            };
            if (close) |kind| {
                if (depth == closes.len) return error.DepthLimit;
                closes[depth] = kind;
                depth += 1;
            } else if (node.kind == .rbracket or node.kind == .rbrace or node.kind == .rparen) {
                if (depth == 0 or closes[depth - 1] != node.kind) return error.InvalidSyntax;
                depth -= 1;
                if (depth == 0) {
                    const next = try look.next();
                    return .{ .lexer = look, .token = next };
                }
            } else if (node.kind == .eof) return error.InvalidSyntax;
            node = try look.next();
        }
    }

    fn patternRest(self: *Parser) Error!bool {
        if (self.tok.kind != .dot) return false;
        const offset = self.tokenOffset();
        if (!std.mem.startsWith(u8, self.tokens.source[offset..], "...")) return error.InvalidSyntax;
        for (0..3) |_| _ = try self.need(.dot);
        return true;
    }

    fn patternLeaf(self: *Parser, binding: LoopBinding, value: Value, active: bool, prepare: bool) Error!void {
        const name = (try self.need(.name)).bytes;
        if (self.tokens.strict and strictFunctionNameForbidden(name)) return error.InvalidSyntax;
        if (binding == .assignment) self.noteArgumentsReference(name);
        const lexical = binding == .mutable or binding == .immutable;
        if (prepare and binding == .parameter) {
            const collector = self.formal_collector orelse return error.UnsupportedSyntax;
            try collector.add(name);
        } else if (prepare and binding != .assignment) {
            if (self.validating) {
                if ((binding == .script_variable and self.function_scope == 0) or (lexical and self.scope == 0)) {
                    if (self.findBinding(name)) |index| {
                        if (lexical or !self.state.items[index].script_var) return error.DuplicateBinding;
                    }
                }
                try self.declarations.record(self.scope, self.function_scope, name, binding == .immutable, !lexical);
            } else if (lexical) {
                if (self.findBinding(name)) |index| self.state.items[index].enumeration_lexical = true;
            }
        }
        if (!active) return;
        if (binding == .assignment and self.implicitArgumentsName(name))
            return self.setImplicitArgumentValue(value);
        const index = self.findBinding(name) orelse return error.MissingBinding;
        if (binding == .assignment) {
            _ = try self.bindingValue(index);
            if (self.state.items[index].immutable) return self.raiseNativeException(.TypeError);
        }
        self.setBinding(index, value);
    }

    fn patternTarget(self: *Parser, binding: LoopBinding, value: Value, active: bool, prepare: bool) Error!void {
        if (patternStarts(self.tok.kind))
            return self.destructuringPattern(binding, value, active, prepare);
        return self.patternLeaf(binding, value, active, prepare);
    }

    fn patternElement(self: *Parser, binding: LoopBinding, value: Value, active: bool, prepare: bool) Error!void {
        if (!patternStarts(self.tok.kind)) {
            const start_target = self.mark();
            _ = try self.need(.name);
            const actual = if (try self.eat(.assign)) blk: {
                if (binding == .parameter and prepare) self.formal_collector.?.contains_expression = true;
                const execute = active and value == .undefined;
                const default = try self.expression(1, execute);
                break :blk if (execute) default else value;
            } else value;
            const after = self.mark();
            self.rewind(start_target);
            try self.patternLeaf(binding, actual, active, prepare);
            self.rewind(after);
            return;
        }
        const start_target = self.mark();
        const end_target = try self.afterPattern();
        self.rewind(end_target);
        const actual = if (try self.eat(.assign)) blk: {
            if (binding == .parameter and prepare) self.formal_collector.?.contains_expression = true;
            const execute = active and value == .undefined;
            const default = try self.expression(1, execute);
            break :blk if (execute) default else value;
        } else value;
        const after = self.mark();
        self.rewind(start_target);
        try self.destructuringPattern(binding, actual, active, prepare);
        self.rewind(after);
    }

    const ArrayPatternIterator = union(enum) {
        // The existing native fast path has no new protocol claim. Keep its
        // previous allocation and step behavior, including element access.
        legacy: Enumeration,
        record: IteratorRecord,
        finished: enum { inactive, exhausted, step_fault, closed },
    };

    const PatternRead = enum { value, elision };

    fn startArrayPatternIterator(self: *Parser, input: *const Value, text: *String) Error!ArrayPatternIterator {
        // Reuse exact @@iterator admission and the cached next method used
        // by synchronous for-of. No hooks run in grammar preflight.
        if (input.* == .object) {
            // Host-backed DOM values are not a way into the bounded ordinary
            // iterator lane. Keep the old non-iterable error for this model.
            if (self.domBrand(input.object) != null) return self.raiseNativeException(.TypeError);
            const key: heap.Key = .{ .symbol = @backingInt(SymbolName.iterator) };
            if (self.uint8View(input.object) == null and self.state.objects.hasStoredKey(key)) {
                if (try self.overrideIteratorRecord(input.*, .array_pattern)) |record| return .{ .record = record };
            }
        }
        return .{ .legacy = try self.makeEnumeration(input, .values, text) };
    }

    fn nextPatternValue(self: *Parser, sequence: *ArrayPatternIterator, read: PatternRead) Error!?Value {
        const value = switch (sequence.*) {
            .finished => return null,
            .legacy => |*fast| try self.nextEnumeration(fast),
            .record => |record| self.stepIterator(record, read == .value) catch |err| {
                // IteratorNext/Complete/Value has already failed. Pattern
                // settlement must never call return on that same iterator.
                sequence.* = .{ .finished = .step_fault };
                return err;
            },
        };
        if (value == null) sequence.* = .{ .finished = .exhausted };
        return value;
    }

    fn settleArrayPatternIterator(self: *Parser, sequence: *ArrayPatternIterator, raised: ?Error) Error!void {
        if (sequence.* != .record) return;
        const record = sequence.record;
        // Move ownership before user return lookup/call. Nested patterns
        // settle independently, so their close runs before this outer one.
        sequence.* = .{ .finished = .closed };
        if (raised) |err| {
            // Preserve the incoming JS throw, but do not manufacture one
            // for capacity, fuel, host or otherwise unsupported failures.
            try self.iteratorCloseOnThrow(record, err);
        } else try self.setKeysClose(record);
    }

    fn destructureArrayItems(self: *Parser, sequence: *ArrayPatternIterator, binding: LoopBinding, active: bool, prepare: bool) Error!void {
        while (self.tok.kind != .rbracket) {
            try self.charge(active);
            if (try self.eat(.comma)) {
                if (active) _ = try self.nextPatternValue(sequence, .elision);
                continue;
            }
            if (try self.patternRest()) {
                if (active) {
                    const out = try self.state.objects.create(.array);
                    var index: u32 = 0;
                    while (try self.nextPatternValue(sequence, .value)) |item| : (index += 1)
                        try self.state.objects.put(out, .{ .index = index }, item);
                    try self.patternTarget(binding, .{ .object = out }, true, prepare);
                } else try self.patternTarget(binding, .undefined, false, prepare);
                break;
            }
            const input: Value = if (active) (try self.nextPatternValue(sequence, .value)) orelse .undefined else .undefined;
            try self.patternElement(binding, input, active, prepare);
            if (!try self.eat(.comma)) break;
        }
        _ = try self.need(.rbracket);
    }

    fn destructuringPattern(self: *Parser, binding: LoopBinding, value: Value, active: bool, prepare: bool) Error!void {
        try self.enter();
        defer self.depth -= 1;
        try self.charge(active);
        if (try self.eat(.lbracket)) {
            var text: String = undefined;
            var sequence: ArrayPatternIterator = if (active)
                try self.startArrayPatternIterator(&value, &text)
            else
                .{ .finished = .inactive };
            self.destructureArrayItems(&sequence, binding, active, prepare) catch |err| {
                try self.settleArrayPatternIterator(&sequence, err);
                return err;
            };
            try self.settleArrayPatternIterator(&sequence, null);
            return;
        }
        _ = try self.need(.lbrace);
        const source = if (active) try self.arrayReceiver(value) else undefined;
        var keys: [heap.max_own_keys]heap.Key = undefined;
        var key_count: usize = 0;
        while (self.tok.kind != .rbrace) {
            try self.charge(active);
            if (try self.patternRest()) {
                if (active) {
                    const out = try self.patternCopyRest(source, keys[0..key_count]);
                    try self.patternLeaf(binding, .{ .object = out }, true, prepare);
                } else try self.patternLeaf(binding, .undefined, false, prepare);
                break;
            }
            const key_cursor = self.mark();
            const computed = try self.eat(.lbracket);
            if (computed and binding == .parameter and prepare) self.formal_collector.?.contains_expression = true;
            const token = self.tok;
            const key: heap.Key = if (computed) blk: {
                const property = try self.expression(1, active);
                _ = try self.need(.rbracket);
                break :blk if (active) try self.propertyKey(property) else .{ .index = 0 };
            } else blk: {
                _ = try self.advance();
                const text = switch (token.kind) {
                    .text => try decode(token.bytes, self.tokens.strict),
                    .num => try toString(.{ .number = std.fmt.parseFloat(f64, token.bytes) catch return error.InvalidSyntax }),
                    .radix_num => try toString(.{ .number = parseRadix(token.bytes) }),
                    .legacy_octal => try toString(.{ .number = parseIntegerRadix(token.bytes, 3) }),
                    else => if (identifierName(token)) try String.init(token.bytes) else return error.InvalidSyntax,
                };
                break :blk try heap.Key.fromJsString(text.slice());
            };
            const direct = try self.eat(.colon);
            if (!direct) {
                if (computed or token.kind != .name) return error.InvalidSyntax;
                self.rewind(key_cursor);
            }
            if (key_count == keys.len) return error.WorkLimit;
            keys[key_count] = key;
            key_count += 1;
            const field = if (active) try self.propertyGet(.{ .object = source, .key = key }) else .undefined;
            try self.patternElement(binding, field, active, prepare);
            if (!try self.eat(.comma)) break;
        }
        _ = try self.need(.rbrace);
    }

    fn patternCopyRest(self: *Parser, source: heap.Ref, excluded: []const heap.Key) Error!heap.Ref {
        const result = try self.state.objects.create(.ordinary);
        // Virtual string own indices are not exposed by ownKeys.
        if (try self.state.objects.boxedPrimitive(source)) |box| {
            if (box == .string) {
                const length = string_units.length(box.string.slice()) catch return error.InvalidString;
                for (0..length) |i| {
                    try self.charge(true);
                    const key: heap.Key = .{ .index = @intCast(i) };
                    if (enumerationSeen(excluded, key)) continue;
                    const field = try self.propertyGet(.{ .object = source, .key = key });
                    try self.putOwn(result, key, field);
                }
            }
        }
        var order: [heap.max_own_keys]heap.Key = undefined;
        for (try self.state.objects.ownKeys(source, true, &order)) |key| {
            try self.charge(true);
            if (enumerationSeen(excluded, key)) continue;
            const field = try self.propertyGet(.{ .object = source, .key = key });
            try self.putOwn(result, key, field);
        }
        return result;
    }

    fn destructuringDeclaration(self: *Parser, binding: LoopBinding, active: bool) Error!void {
        const head = self.mark();
        try self.destructuringPattern(binding, .undefined, false, self.validating or active);
        _ = try self.need(.assign);
        const value = try self.expression(1, active);
        if (!active) return;
        const after = self.mark();
        self.rewind(head);
        try self.destructuringPattern(binding, value, true, false);
        self.rewind(after);
    }

    fn destructuringAssignment(self: *Parser, opening: Cursor, active: bool) Error!Value {
        const head = self.mark();
        if (!active) {
            try self.destructuringPattern(.assignment, .undefined, false, false);
        } else self.rewind(opening);
        _ = try self.need(.assign);
        const value = try self.expression(1, active);
        if (active) {
            const after = self.mark();
            self.rewind(head);
            try self.destructuringPattern(.assignment, value, true, false);
            self.rewind(after);
        }
        return value;
    }

    fn namedInitializer(self: *Parser, name: []const u8, active: bool) Error!Value {
        var front = self.mark();
        const prior_count = self.callable_count;
        const prior_class_count = self.class_count;
        const value = try self.expression(1, active);
        if (!active or value != .callable or value.callable.epoch == 0) return value;
        if (isClassCallable(value.callable)) {
            if (value.callable.index - CallableRef.class_base < prior_class_count) return value;
            const class = try self.classRecord(value.callable);
            const source = @intFromPtr(self.tokens.source.ptr);
            const class_start = class.anonymous_expression_start orelse return value;
            var wraps: usize = 0;
            while (@intFromPtr(front.token.bytes.ptr) - source < class_start and front.token.kind == .lparen) : (wraps += 1)
                front.token = try front.lexer.next();
            if (@intFromPtr(front.token.bytes.ptr) - source != class_start) return value;
            var after = class.anonymous_expression_after orelse return value;
            for (0..wraps) |_| {
                if (after.token.kind != .rparen) return value;
                after.token = try after.lexer.next();
            }
            if (after.token.bytes.ptr == self.tok.bytes.ptr) {
                const key = try heap.Key.fromAscii("name");
                const current = try self.state.objects.get(class.properties, key);
                if (current != null and current.? == .string and current.?.string.len == 0)
                    try self.applyOwnDescriptor(class.properties, key, .{ .value = .{ .string = try String.init(name) } });
            }
            return value;
        }
        if (value.callable.index < prior_count or value.callable.index >= self.callable_count) return value;
        const captured = &self.callables[value.callable.index];
        const fun = captured.function;
        if (fun.name.len > 0 or fun.method) return value;
        var wraps: usize = 0;
        const source = @intFromPtr(self.tokens.source.ptr);
        while (@intFromPtr(front.token.bytes.ptr) - source < fun.offset and front.token.kind == .lparen) : (wraps += 1)
            front.token = try front.lexer.next();
        if (@intFromPtr(front.token.bytes.ptr) - source != fun.offset) return value;
        var after = fun.after;
        for (0..wraps) |_| {
            if (after.token.kind != .rparen) return value;
            after.token = try after.lexer.next();
        }
        if (after.token.bytes.ptr == self.tok.bytes.ptr) captured.inferred_name = name;
        return value;
    }

    fn declare(self: *Parser, active: bool) Error!void {
        switch (self.tok.kind) {
            .@"var" => {
                _ = try self.advance();
                while (true) {
                    if (patternStarts(self.tok.kind)) {
                        try self.destructuringDeclaration(.script_variable, active);
                        if (!try self.eat(.comma)) break;
                        continue;
                    }
                    const name = (try self.need(.name)).bytes;
                    if (self.tokens.strict and std.mem.eql(u8, name, "arguments")) return error.InvalidSyntax;
                    if (self.validating) {
                        if (self.function_scope == 0) {
                            if (self.findBinding(name)) |i| {
                                if (!self.state.items[i].script_var) return error.DuplicateBinding;
                            }
                        }
                        try self.declarations.record(self.scope, self.function_scope, name, false, true);
                    }
                    if (try self.eat(.assign)) {
                        const value = try self.namedInitializer(name, active);
                        if (active) {
                            const index = self.findBinding(name) orelse unreachable;
                            std.debug.assert(self.bindingCell(index).initialized);
                            self.setBinding(index, value);
                        }
                    }
                    if (!try self.eat(.comma)) break;
                }
                return;
            },
            .let, .@"const" => {
                const immutable = (try self.advance()).kind == .@"const";
                while (true) {
                    if (patternStarts(self.tok.kind)) {
                        try self.destructuringDeclaration(if (immutable) .immutable else .mutable, active);
                        if (!try self.eat(.comma)) break;
                        continue;
                    }
                    const name = (try self.need(.name)).bytes;
                    if (self.tokens.strict and std.mem.eql(u8, name, "arguments")) return error.InvalidSyntax;
                    if (self.validating) {
                        if (self.scope == 0 and self.findBinding(name) != null) return error.DuplicateBinding;
                        try self.declarations.record(self.scope, self.function_scope, name, immutable, false);
                    }
                    const initialized = try self.eat(.assign);
                    if (!initialized and immutable) return error.InvalidSyntax;
                    const value = if (initialized) try self.namedInitializer(name, active) else .undefined;
                    if (active) self.setBinding(self.findBinding(name) orelse unreachable, value);
                    if (!try self.eat(.comma)) break;
                }
                return;
            },
            else => unreachable,
        }
    }

    fn cycleCondition(self: *Parser, active: bool, empty: bool) Error!bool {
        if (empty and self.tok.kind == .semicolon) return active;
        const value = try self.sequenceExpression(active);
        return active and value.truthy();
    }

    const EnumerationKind = enum { properties, values };
    const LoopBinding = enum { assignment, script_variable, mutable, immutable, parameter };
    const EnumerationHeader = struct {
        kind: EnumerationKind,
        binding: LoopBinding,
        name: []const u8,
        members: usize = 0,
        pattern: bool = false,
    };

    fn enumerationHead(self: *const Parser) Error!?EnumerationHeader {
        var look = self.tokens;
        var tk = self.tok;
        const binding: LoopBinding = switch (tk.kind) {
            .let => .mutable,
            .@"const" => .immutable,
            .@"var" => .script_variable,
            .name, .lbrace, .lbracket => .assignment,
            else => return null,
        };
        if (binding != .assignment) tk = try look.next();
        const is_pattern = patternStarts(tk.kind);
        if (tk.kind != .name and !is_pattern) return null;
        const name = tk.bytes;
        var after = if (is_pattern) (try patternEnd(.{ .lexer = look, .token = tk })).token else try look.next();
        const members = if (binding == .assignment and !is_pattern) try scanMembers(&look, &after) else 0;
        const kind: EnumerationKind = if (after.kind == .in)
            .properties
        else if (after.kind == .name and std.mem.eql(u8, after.bytes, "of"))
            .values
        else
            return null;
        return .{ .kind = kind, .binding = binding, .name = name, .members = members, .pattern = is_pattern };
    }

    const Enumeration = union(enum) {
        empty,
        array: struct { ref: heap.Ref, index: u32 = 0 },
        scalars: std.unicode.Wtf8Iterator,
        collection: CollectionCursor,
        properties: struct {
            next: ?heap.Ref,
            current: ?heap.Ref = null,
            pending: [heap.max_own_keys]heap.Key = undefined,
            count: usize = 0,
            index: usize = 0,
            seen: [heap.max_own_keys + heap.max_objects]heap.Key = undefined,
            seen_count: usize = 0,
            string_index: u32 = 0,
            string_len: u32 = 0,
            seen_string_len: u32 = 0,
        },
    };

    fn makeEnumeration(self: *Parser, value: *const Value, kind: EnumerationKind, owned_text: *String) Error!Enumeration {
        if (kind == .properties) {
            if (value.* == .null or value.* == .undefined) return .empty;
            if (value.* == .callable) return error.UnsupportedSyntax;
            const object = if (value.* == .object) value.object else switch (value.*) {
                .string => (try self.makeBox(.String, &.{value.*})).object,
                .boolean => (try self.makeBox(.Boolean, &.{value.*})).object,
                .number => (try self.makeBox(.Number, &.{value.*})).object,
                else => return error.UnsupportedSyntax,
            };
            return .{ .properties = .{ .next = object } };
        }
        if (value.* == .string) {
            owned_text.* = value.string;
        } else if (value.* == .object) {
            if ((try self.state.objects.kind(value.object)) == .array and (try self.actualPrototypeRoots(value.object)).array)
                return .{ .array = .{ .ref = value.object } };
            if (self.state.collections[value.object.slot]) |col| {
                if (col.brand.weak()) return self.raiseNativeException(.TypeError);
                const proto = try self.collectionPrototype(col.brand);
                if (!(try self.objectIntrinsic(.isPrototypeOf, .{ .object = proto }, &.{value.*})).truthy()) return self.raiseNativeException(.TypeError);
                return .{ .collection = .{ .owner = value.object, .kind = if (col.brand == .Set) .key else .map_pair } };
            }
            const inner = try self.state.objects.boxedPrimitive(value.object) orelse return self.raiseNativeException(.TypeError);
            if (inner != .string or try self.state.objects.prototype(value.object) != .standard)
                return self.raiseNativeException(.TypeError);
            owned_text.* = inner.string;
        } else return self.raiseNativeException(.TypeError);
        const wtf = std.unicode.Wtf8View.init(owned_text.slice()) catch return error.InvalidString;
        return .{ .scalars = wtf.iterator() };
    }

    fn enumerationKey(key: heap.Key) Error!Value {
        return .{ .string = switch (key) {
            .index => |index| blk: {
                var text: String = .{};
                const bytes = std.fmt.bufPrint(&text.buf, "{d}", .{index}) catch return error.StringLimit;
                text.len = bytes.len;
                break :blk text;
            },
            .name => |name| try String.fromCanonical(name.slice()),
            .symbol => return error.UnsupportedSyntax,
        } };
    }

    fn nextEnumeration(self: *Parser, cursor: *Enumeration) Error!?Value {
        try self.charge(true);
        switch (cursor.*) {
            .empty => return null,
            .array => |*array| {
                if (array.index >= try self.state.objects.length(array.ref)) return null;
                const item = try self.arrayElement(array.ref, array.index);
                array.index += 1;
                return item orelse @as(Value, .undefined);
            },
            .scalars => |*scalars| {
                const slice = scalars.nextCodepointSlice() orelse return null;
                return .{ .string = try String.fromCanonical(slice) };
            },
            .collection => |*it| return self.collectionIteratorStep(it),
            .properties => |*walk| {
                while (true) {
                    try self.charge(true);
                    if (walk.string_index < walk.string_len) {
                        const key: heap.Key = .{ .index = walk.string_index };
                        walk.string_index += 1;
                        if (key.index < walk.seen_string_len) continue;
                        walk.seen_string_len = walk.string_index;
                        if (enumerationSeen(walk.seen[0..walk.seen_count], key)) continue;
                        return try enumerationKey(key);
                    }
                    if (walk.index == walk.count) {
                        if (walk.current) |current| walk.next = try self.nextPrototype(current);
                        const next = walk.next orelse return null;
                        walk.current = next;
                        walk.index = 0;
                        walk.count = (try self.state.objects.ownKeys(next, false, &walk.pending)).len;
                        walk.string_index = 0;
                        walk.string_len = 0;
                        if (try self.state.objects.boxedPrimitive(next)) |box| {
                            if (box == .string) {
                                walk.string_len = @intCast(string_units.length(box.string.slice()) catch return error.InvalidString);
                                const length_key = try heap.Key.fromAscii("length");
                                if (!enumerationSeen(walk.seen[0..walk.seen_count], length_key)) {
                                    if (walk.seen_count == walk.seen.len) return error.WorkLimit;
                                    walk.seen[walk.seen_count] = length_key;
                                    walk.seen_count += 1;
                                }
                                // Snapshot records real own keys; indices below
                                // Length are virtual, sorted before all own additions.
                            }
                        }
                        continue;
                    }
                    const key = walk.pending[walk.index];
                    walk.index += 1;
                    if (key == .symbol) continue;
                    if (key == .index and key.index < walk.seen_string_len) continue;
                    if (enumerationSeen(walk.seen[0..walk.seen_count], key)) continue;
                    const desc = try self.ownDescriptor(walk.current.?, key) orelse continue;
                    if (walk.seen_count == walk.seen.len) return error.WorkLimit;
                    walk.seen[walk.seen_count] = key;
                    walk.seen_count += 1;
                    if (desc.attributes.enumerable) return try enumerationKey(key);
                }
            },
        }
    }

    fn enumerationSeen(keys: []const heap.Key, target: heap.Key) bool {
        for (keys) |key| if (key.equal(target)) return true;
        return false;
    }

    const IteratorOverrideConsumer = enum { for_of, array_pattern };

    fn patternIteratorDescriptor(self: *Parser, source: heap.Ref, key: heap.Key) Error!?LocatedProperty {
        // The symbolic pattern lookup only needs stored descriptors and
        // existing prototype roots. Do not create an unrelated Date/Error
        // or wrapper prototype merely to search for an absent override.
        var current: ?heap.Ref = source;
        for (0..heap.max_objects + 1) |_| {
            const owner = current orelse return null;
            if (try self.storedDescriptor(owner, key)) |found|
                return .{ .owner = owner, .value = found.value, .accessor = found.accessor, .getter = found.getter orelse .undefined, .setter = found.setter orelse .undefined };
            if (try self.state.objects.prototype(owner) == .standard) {
                // The known unmaterialized built-in iterator masks a more
                // distant root symbol. Keep those existing lanes virtual.
                if (self.state.array_prototype == null and try self.state.objects.kind(owner) == .array) return null;
                if (self.state.string_prototype == null) {
                    if (try self.state.objects.boxedPrimitive(owner)) |boxed|
                        if (boxed == .string) return null;
                }
            }
            current = try self.observedTagParent(owner);
            if (current != null) try self.charge(true);
        }
        return error.DepthLimit;
    }

    fn overrideIteratorRecord(self: *Parser, source: Value, consumer: IteratorOverrideConsumer) Error!?IteratorRecord {
        if (source != .object) return null;
        const key: heap.Key = .{ .symbol = @backingInt(SymbolName.iterator) };
        const property: Property = .{ .object = source.object, .key = key };
        const found = (switch (consumer) {
            .for_of => try self.locateProperty(property, false),
            .array_pattern => try self.patternIteratorDescriptor(source.object, key),
        }) orelse return null;
        if (!found.accessor and found.value == .callable) {
            // Retain the existing canonical default lanes: this extension
            // handles genuine explicit/custom records without allocating a
            // synthetic cursor for already-supported ordinary iterations.
            const ref = found.value.callable;
            if (ref.methodAs(ArrayMember, CallableRef.array_native_base) == .values and
                try self.state.objects.kind(source.object) == .array and (try self.actualPrototypeRoots(source.object)).array) return null;
            if (consumer == .array_pattern and ref.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base) == .stringIterator and
                try self.state.objects.prototype(source.object) == .standard)
            {
                if (try self.state.objects.boxedPrimitive(source.object)) |boxed|
                    if (boxed == .string) return null;
            }
            if (self.state.collections[source.object.slot]) |col| {
                if (ref.methodAs(CollectionOp, CallableRef.collection_native_base)) |op|
                    if ((op == .mapEntries and col.brand == .Map) or (op == .setValues and col.brand == .Set)) return null;
            }
        }
        const method = try self.getLocated(found, source.object);
        if (method != .callable) return self.raiseNativeException(.TypeError);
        return try self.iteratorFromCall(method.callable, source);
    }

    fn bindIteration(self: *Parser, head: EnumerationHeader, lexical: bool, bottom: usize, target: Mark, member: Mark, value: Value) Error!void {
        if (lexical) {
            try self.declarations.predeclare(self.scope, self.state);
            for (self.state.items[bottom..self.state.len]) |*item| item.enumeration_lexical = true;
        }
        if (head.pattern) {
            self.rewind(target);
            try self.destructuringPattern(head.binding, value, true, false);
        } else if (head.members != 0) {
            self.rewind(member);
            const base = try self.readBoundOrImplicitArgument(head.name);
            const property = (try self.memberReference(base, head.members, true)).?;
            try self.propertySet(property, value);
        } else if (head.binding == .assignment and self.implicitArgumentsName(head.name)) {
            try self.setImplicitArgumentValue(value);
        } else {
            const index = self.findBinding(head.name) orelse return error.MissingBinding;
            if (head.binding == .assignment) {
                _ = try self.bindingValue(index);
                if (self.state.items[index].immutable) return self.raiseNativeException(.TypeError);
            }
            self.setBinding(index, value);
        }
    }

    fn enumerationLoop(self: *Parser, head: EnumerationHeader, offset: usize, active: bool) Error!Value {
        const lexical = head.binding == .mutable or head.binding == .immutable;
        const outer = self.scope;
        const bottom = self.state.len;
        if (lexical) {
            self.scope = offset;
            if (self.validating) self.declarations.parents[self.scope] = @intCast(outer);
        }
        defer if (lexical) {
            self.state.len = bottom;
            self.scope = outer;
        };
        if (head.binding != .assignment) _ = try self.advance();
        const at_target = self.mark();
        if (head.pattern) {
            try self.destructuringPattern(head.binding, .undefined, false, self.validating);
        } else {
            _ = try self.need(.name);
            if (head.binding == .assignment) self.noteArgumentsReference(head.name);
        }
        const member_cursor = self.mark();
        if (head.members != 0) _ = try self.memberReference(.undefined, head.members, false);
        _ = try self.advance();
        if (!head.pattern and head.members == 0 and self.tokens.strict and strictFunctionNameForbidden(head.name)) return error.InvalidSyntax;
        if (!head.pattern and self.validating and head.binding == .script_variable and self.function_scope == 0) {
            if (self.findBinding(head.name)) |i| {
                if (!self.state.items[i].script_var) return error.DuplicateBinding;
            }
        }
        if (!head.pattern and self.validating and head.binding != .assignment) {
            try self.declarations.record(self.scope, self.function_scope, head.name, head.binding == .immutable, !lexical);
        }
        if (lexical and active) {
            try self.declarations.predeclare(self.scope, self.state);
            for (self.state.items[bottom..self.state.len]) |*item| item.enumeration_lexical = true;
        }
        const source = if (head.kind == .properties) try self.sequenceExpression(active) else try self.expression(1, active);
        _ = try self.need(.rparen);
        if (!active) return self.singleStatement(false);
        // The head environment existed only while evaluating the RHS. At
        // each iteration create a fresh cell, even if RHS captured its TDZ.
        if (lexical) self.state.len = bottom;
        var owned_text: String = undefined;
        const record = if (head.kind == .values) try self.overrideIteratorRecord(source, .for_of) else null;
        var cursor = if (record == null) try self.makeEnumeration(&source, head.kind, &owned_text) else .empty;
        const body_start = self.mark();
        var result: Value = .undefined;
        while (if (record) |it| try self.setKeysStep(it) else try self.nextEnumeration(&cursor)) |value| {
            self.bindIteration(head, lexical, bottom, at_target, member_cursor, value) catch |err| {
                if (record) |it| try self.iteratorCloseOnThrow(it, err);
                return err;
            };
            self.rewind(body_start);
            result = self.singleStatement(true) catch |err| {
                if (record) |it| try self.iteratorCloseOnThrow(it, err);
                return err;
            };
            if (lexical) self.state.len = bottom;
            const flow = self.loop_flow;
            self.loop_flow = .normal;
            if (flow == .returning or flow == .breaking) {
                if (record) |it| try self.setKeysClose(it);
                if (flow == .returning) self.loop_flow = .returning;
                return result;
            }
        }
        self.rewind(body_start);
        _ = try self.singleStatement(false);
        return result;
    }

    fn loopStatement(self: *Parser, active: bool) Error!Value {
        const opening = try self.advance();
        self.loop_depth += 1;
        self.break_depth += 1;
        defer {
            self.loop_depth -= 1;
            self.break_depth -= 1;
        }
        var result: Value = .undefined;
        switch (opening.kind) {
            .@"while" => {
                _ = try self.need(.lparen);
                const before_condition = self.mark();
                while (true) {
                    const run_body = try self.cycleCondition(active, false);
                    _ = try self.need(.rparen);
                    const body = try self.singleStatement(run_body);
                    if (!run_body) return result;
                    result = body;
                    const flow = self.loop_flow;
                    if (flow == .returning) return result;
                    self.loop_flow = .normal;
                    if (flow == .breaking) return result;
                    self.rewind(before_condition);
                }
            },
            .do => {
                const before_body = self.mark();
                while (true) {
                    const body = try self.singleStatement(active);
                    const returning = active and self.loop_flow == .returning;
                    const break_loop = active and (self.loop_flow == .breaking or returning);
                    if (active) {
                        result = body;
                        if (!returning) self.loop_flow = .normal;
                    }
                    _ = try self.need(.@"while");
                    _ = try self.need(.lparen);
                    const again = try self.cycleCondition(active and !break_loop, false);
                    _ = try self.need(.rparen);
                    _ = try self.eat(.semicolon); // This statement allows insertion after the closing parenthesis.
                    if (!again) return result;
                    self.rewind(before_body);
                }
            },
            .@"for" => {
                _ = try self.need(.lparen);
                if (try self.enumerationHead()) |head|
                    return self.enumerationLoop(head, (@intFromPtr(opening.bytes.ptr) - @intFromPtr(self.tokens.source.ptr)) + 1, active);
                const outer = self.scope;
                const binding_count = self.state.len;
                const lexical = self.tok.kind == .let or self.tok.kind == .@"const";
                if (lexical) {
                    self.scope = (@intFromPtr(opening.bytes.ptr) - @intFromPtr(self.tokens.source.ptr)) + 1;
                    if (self.validating) self.declarations.parents[self.scope] = @intCast(outer);
                    if (active) try self.declarations.predeclare(self.scope, self.state);
                }
                defer if (lexical) {
                    self.scope = outer;
                    self.state.len = binding_count;
                };
                if (lexical or self.tok.kind == .@"var") {
                    try self.declare(active);
                } else if (self.tok.kind != .semicolon) {
                    _ = try self.sequenceExpression(active);
                }
                _ = try self.need(.semicolon);
                const before_condition = self.mark();
                var run_body = try self.cycleCondition(active, true);
                _ = try self.need(.semicolon);
                const before_update = self.mark();
                if (self.tok.kind != .rparen) _ = try self.sequenceExpression(false);
                _ = try self.need(.rparen);
                const before_body = self.mark();
                while (true) {
                    const body = try self.singleStatement(run_body);
                    if (!run_body) return result;
                    result = body;
                    const flow = self.loop_flow;
                    if (flow == .returning) return result;
                    self.loop_flow = .normal;
                    if (flow == .breaking) return result;
                    // Even an empty-body, empty-condition loop consumes fuel.
                    if (lexical) self.disconnectCells(binding_count);
                    self.rewind(before_update);
                    if (self.tok.kind != .rparen) _ = try self.sequenceExpression(true);
                    self.rewind(before_condition);
                    run_body = try self.cycleCondition(true, true);
                    self.rewind(before_body);
                }
            },
            else => unreachable,
        }
    }

    fn strictFunctionNameForbidden(name: []const u8) bool {
        return std.mem.eql(u8, name, "eval") or std.mem.eql(u8, name, "arguments");
    }

    fn recordClass(self: *Parser, name: []const u8) Error!void {
        if (!self.validating) return;
        if (self.scope == 0 and self.findBinding(name) != null) return error.DuplicateBinding;
        try self.declarations.record(self.scope, self.function_scope, name, false, false);
        self.declarations.entries[self.declarations.len - 1].class_lexical = true;
    }

    fn isClassCallable(ref: CallableRef) bool {
        return ref.index >= CallableRef.class_base and ref.index < CallableRef.class_base + max_classes;
    }

    fn classRecord(self: *Parser, ref: CallableRef) Error!*ClassRecord {
        if (!isClassCallable(ref) or ref.epoch != self.state.callable_epoch) return error.ExpiredCallable;
        const index = ref.index - CallableRef.class_base;
        if (index >= self.class_count) return error.ExpiredCallable;
        return &self.classes[index];
    }

    fn classDeclaration(self: *Parser, active: bool) Error!Value {
        const opening = self.tokenOffset();
        _ = try self.need(.class);
        const name = (try self.need(.name)).bytes;
        try self.recordClass(name);
        const outer = if (active) self.findBinding(name).? else 0;
        const constructor_value = try self.classDefinition(name, active, opening);
        if (active) self.setBinding(outer, constructor_value);
        return .undefined;
    }

    fn classExpression(self: *Parser, active: bool, opening: usize) Error!Value {
        const name = if (self.tok.kind == .name) (try self.advance()).bytes else "";
        const value = try self.classDefinition(name, active, opening);
        if (active and name.len == 0) {
            const class = try self.classRecord(value.callable);
            class.anonymous_expression_start = opening;
            class.anonymous_expression_after = self.mark();
        }
        return value;
    }

    fn classNativeErrorParent(ref: CallableRef) ?heap.ErrorClass {
        const class = ref.errorClass() orelse return null;
        return if (class == .Test262Error) null else class;
    }

    fn nativeObjectOrArray(ref: CallableRef) ?ObjectIntrinsic {
        const op = ref.methodAs(ObjectIntrinsic, CallableRef.object_native_base) orelse return null;
        return if (op == .Array or op == .Object) op else null;
    }

    fn nativeCollectionConstructor(ref: CallableRef) ?CollectionKind {
        const op = ref.methodAs(CollectionOp, CallableRef.collection_native_base) orelse return null;
        return op.constructorKind();
    }

    fn classDefinition(self: *Parser, name: []const u8, active: bool, opening: usize) Error!Value {
        try self.enter();
        defer self.depth -= 1;
        const outer_strict = self.tokens.strict;
        self.tokens.strict = true;
        defer self.tokens.strict = outer_strict;
        if (strictFunctionNameForbidden(name)) return error.InvalidSyntax;
        const outer_count = self.state.len;
        defer self.state.len = outer_count;
        if (active and name.len != 0) {
            try self.state.predeclare(name, true);
            self.state.items[outer_count].enumeration_lexical = true;
        }
        const inherited = try self.eat(.extends);
        const heritage = if (inherited) try self.expression(1, active) else .undefined;
        var result: Value = .undefined;
        var record: *ClassRecord = undefined;
        if (active) {
            var parent: ?CallableRef = null;
            const proto_parent: heap.Ref = if (inherited) blk: {
                if (heritage == .null) return error.UnsupportedSyntax;
                if (heritage != .callable) return self.raiseNative(.TypeError);
                if (heritage.callable.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base) == .ctor) {
                    parent = heritage.callable;
                    break :blk try self.iteratorPrototype();
                }
                if (classNativeErrorParent(heritage.callable)) |class| {
                    if (self.parser_dom_syntax) return error.UnsupportedSyntax;
                    parent = heritage.callable;
                    break :blk try self.errorPrototype(class);
                }
                if (heritage.callable.methodAs(DisposalOp, CallableRef.disposal_native_base) == .ctor) {
                    if (self.parser_dom_syntax) return error.UnsupportedSyntax;
                    parent = heritage.callable;
                    break :blk try self.disposalPrototype();
                }
                if (nativeObjectOrArray(heritage.callable)) |kind| {
                    if (self.parser_dom_syntax) return error.UnsupportedSyntax;
                    parent = heritage.callable;
                    break :blk try self.prototypeRoot(if (kind == .Array) .array else .ordinary);
                }
                if (nativeCollectionConstructor(heritage.callable)) |kind| {
                    if (self.parser_dom_syntax) return error.UnsupportedSyntax;
                    parent = heritage.callable;
                    break :blk try self.collectionPrototype(kind);
                }
                if (!isClassCallable(heritage.callable)) return error.UnsupportedSyntax;
                parent = heritage.callable;
                break :blk (try self.classRecord(heritage.callable)).prototype;
            } else try self.prototypeRoot(.ordinary);
            if (self.class_count == max_classes) return error.CallableLimit;
            const ref: CallableRef = .{ .index = CallableRef.class_base + self.class_count, .epoch = self.state.callable_epoch };
            record = &self.classes[self.class_count];
            self.class_count += 1;
            const prototype = try self.state.objects.create(.ordinary);
            try self.state.objects.setPrototype(prototype, .{ .object = proto_parent });
            const properties = try self.state.objects.create(.ordinary);
            record.* = .{ .properties = properties, .prototype = prototype, .parent = parent, .source_start = opening };
            result = .{ .callable = ref };
            try self.state.objects.seedIntrinsic(prototype, try heap.Key.fromAscii("constructor"), result);
            try self.applyOwnDescriptor(properties, try heap.Key.fromAscii("length"), .{
                .value = .{ .number = 0 },
                .configurable = true,
            });
            try self.applyOwnDescriptor(properties, try heap.Key.fromAscii("name"), .{
                .value = .{ .string = try String.init(name) },
                .configurable = true,
            });
            try self.applyOwnDescriptor(properties, try heap.Key.fromAscii("prototype"), .{ .value = .{ .object = prototype } });
            if (name.len != 0) self.setBinding(outer_count, result);
        }

        _ = try self.need(.lbrace);
        var seen_constructor = false;
        var length: usize = 0;
        while (self.tok.kind != .rbrace) {
            try self.charge(active);
            if (try self.eat(.semicolon)) continue;
            var offset = self.tokenOffset();
            var element_mark = self.mark();
            const first = try self.advance();
            const is_static = identifierName(first) and std.mem.eql(u8, first.bytes, "static") and self.tok.kind != .lparen;
            if (is_static) {
                offset = self.tokenOffset();
                element_mark = self.mark();
            }
            self.rewind(element_mark);
            const accessor = try self.objectAccessorKind();
            if (accessor != null) _ = try self.advance();
            const computed = self.tok.kind == .lbracket;
            const member = self.tok;
            const key = if (computed) try self.nextPropertyKey(active) else try self.classLiteralKey();
            if (self.tok.kind != .lparen) return error.UnsupportedSyntax;

            const constructor_name = !computed and key == .name and std.mem.eql(u8, key.name.slice(), "constructor");
            if (is_static and key == .name and std.mem.eql(u8, key.name.slice(), "prototype")) {
                if (!computed) return error.InvalidSyntax;
                return self.raiseNative(.TypeError);
            }
            const is_constructor = !is_static and constructor_name;
            if (is_constructor) {
                if (seen_constructor or accessor != null) return error.InvalidSyntax;
                if (inherited) return error.UnsupportedSyntax;
                seen_constructor = true;
            }
            if (accessor) |kind| {
                const fn_value = try self.parseAccessor(offset, kind, active);
                if (active) try self.defineAccessor(if (is_static) record.properties else record.prototype, key, kind, fn_value, false);
                continue;
            }

            const plain_name = !computed and identifierName(member);
            const callable = try self.functionSyntax(offset, if (plain_name) member.bytes else "", false, false, false, .opaque_method, active);
            if (active) {
                if (!plain_name) self.computed_method_keys[callable.callable.index] = key;
                if (is_constructor) {
                    record.initializer = callable.callable;
                    length = (try self.getClosure(callable.callable)).function.formal_length;
                } else {
                    try self.applyOwnDescriptor(if (is_static) record.properties else record.prototype, key, .{
                        .value = callable,
                        .writable = true,
                        .enumerable = false,
                        .configurable = true,
                    });
                }
            }
        }
        self.tokens.strict = outer_strict;
        _ = try self.need(.rbrace);
        if (active) {
            record.source_end = self.tokens.previous_end;
            const key = try heap.Key.fromAscii("length");
            const existing = (try self.state.objects.get(record.properties, key)).?;
            if (existing == .number) try self.applyOwnDescriptor(record.properties, key, .{
                .value = .{ .number = @floatFromInt(length) },
                .configurable = true,
            });
        }
        return result;
    }

    fn classLiteralKey(self: *Parser) Error!heap.Key {
        const token = try self.advance();
        if (identifierName(token)) return heap.Key.fromAscii(token.bytes);
        const text = switch (token.kind) {
            .text => try decode(token.bytes, self.tokens.strict),
            .num => try toString(.{ .number = std.fmt.parseFloat(f64, token.bytes) catch return error.InvalidSyntax }),
            .radix_num => try toString(.{ .number = parseRadix(token.bytes) }),
            else => return error.UnsupportedSyntax,
        };
        return heap.Key.fromJsString(text.slice());
    }

    fn classStaticMember(self: *Parser, start_class: CallableRef, key: heap.Key, receiver: Value) Error!?Value {
        var current = start_class;
        for (0..max_classes) |_| {
            try self.charge(true);
            if (current.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base) == .ctor) {
                const own = (try self.reflectFunctionProperties(current)).?;
                const found = (try self.locateProperty(.{ .object = own, .key = key }, true)) orelse return null;
                if (!found.accessor) return found.value;
                if (found.getter == .undefined) return @as(Value, .undefined);
                return try self.callFunction(found.getter.callable, &.{}, receiver);
            }
            if (classNativeErrorParent(current) != null or current.methodAs(DisposalOp, CallableRef.disposal_native_base) == .ctor)
                return self.classNativeStaticMember(current, key, receiver);
            if (nativeObjectOrArray(current) != null or nativeCollectionConstructor(current) != null) {
                if (key == .symbol) {
                    if (try self.functionOwnValue(current, key, receiver, false)) |own| return own;
                    return null;
                }
                return self.functionOwnValue(current, key, receiver, true);
            }
            const record = try self.classRecord(current);
            if (try self.locateProperty(.{ .object = record.properties, .key = key }, true)) |found| {
                if (!found.accessor) return found.value;
                if (found.getter == .undefined) return @as(Value, .undefined);
                return try self.callFunction(found.getter.callable, &.{}, receiver);
            }
            current = record.parent orelse return null;
        }
        return error.DepthLimit;
    }

    // A missing static member, including an absent Symbol, does not force
    // the lazy native function descriptor owner to be allocated.
    noinline fn classNativeStaticMember(self: *Parser, root: CallableRef, key: heap.Key, receiver: Value) Error!?Value {
        if (try self.concatCallableOwn(root, key)) |found|
            return try self.concatReadCallableSpreadDescriptor(found, receiver);
        if (classNativeErrorParent(root)) |class| {
            const base = CallableRef.errorConstructor(.Error);
            if (class != .Error) {
                if (try self.concatCallableOwn(base, key)) |found|
                    return try self.concatReadCallableSpreadDescriptor(found, receiver);
            }
            if (self.state.error_functions[@backingInt(heap.ErrorClass.Error)] == null and
                key == .name and std.mem.eql(u8, key.name.slice(), "isError"))
                return intrinsicObject(.isError);
        }
        return null;
    }

    const FunctionOp = enum {
        ctor,
        proto,
        bind,
        call,
        apply,
        toString,
        has_instance,
        throw_type,

        fn callable(op: FunctionOp) Value {
            return .{ .callable = CallableRef.method(FunctionOp, op, CallableRef.function_native_base) };
        }
    };

    const BoundFunction = struct {
        target: CallableRef,
        parent: CallableRef,
        inputs: heap.Ref,
        properties: heap.Ref,
        prefix_count: u8,
    };

    fn isBoundFunction(ref: CallableRef) bool {
        return ref.index >= CallableRef.bound_base and ref.index < CallableRef.bound_base + max_callables;
    }

    fn boundFunction(self: *const Parser, ref: CallableRef) Error!BoundFunction {
        if (!isBoundFunction(ref) or ref.epoch != self.state.callable_epoch) return error.ExpiredCallable;
        const index = ref.index - CallableRef.bound_base;
        if (index >= self.callable_count) return error.ExpiredCallable;
        return self.bound_functions[index] orelse error.ExpiredCallable;
    }

    fn functionOwner(self: *Parser, op: FunctionOp) Error!heap.Ref {
        const slot = &self.state.function_owners[@backingInt(op)];
        if (slot.*) |owner| return owner;
        const name: []const u8 = switch (op) {
            .ctor => "Function",
            .proto, .throw_type => "",
            .has_instance => "[Symbol.hasInstance]",
            else => @tagName(op),
        };
        const arity: f64 = switch (op) {
            .proto, .toString, .throw_type => 0,
            .apply => 2,
            else => 1,
        };
        const owner = try self.nativeFunctionProperties(slot, name, arity);
        if (op == .ctor) {
            try self.applyOwnDescriptor(owner, try heap.Key.fromAscii("prototype"), .{ .value = FunctionOp.callable(.proto) });
        } else if (op == .proto) {
            try self.state.objects.setPrototype(owner, .{ .object = try self.prototypeRoot(.ordinary) });
            try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii("constructor"), FunctionOp.callable(.ctor));
            inline for (.{ FunctionOp.bind, FunctionOp.call, FunctionOp.apply, FunctionOp.toString }) |member|
                try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii(@tagName(member)), FunctionOp.callable(member));
            try self.applyOwnDescriptor(owner, .{ .symbol = @backingInt(SymbolName.hasInstance) }, .{
                .value = FunctionOp.callable(.has_instance),
            });
            inline for (.{ "caller", "arguments" }) |restricted| {
                const thrower = FunctionOp.callable(.throw_type);
                try self.applyOwnDescriptor(owner, try heap.Key.fromAscii(restricted), .{ .getter = thrower, .setter = thrower, .configurable = true });
            }
        }
        return owner;
    }

    fn callableParent(self: *Parser, ref: CallableRef) Error!?CallableRef {
        if (ref.methodAs(FunctionOp, CallableRef.function_native_base) == .proto) return null;
        if (isBoundFunction(ref)) return (try self.boundFunction(ref)).parent;
        if (ref.methodAs(ByteOp, CallableRef.byte_native_base) == .Uint8Array)
            return ByteOp.typedArrayConstructor.callable().callable;
        if (isClassCallable(ref)) {
            if ((try self.classRecord(ref)).parent) |parent| return parent;
        } else if (classNativeErrorParent(ref)) |class| {
            if (class != .Error) return CallableRef.errorConstructor(.Error);
        }
        return FunctionOp.callable(.proto).callable;
    }

    fn virtualClosureMetadata(self: *Parser, ref: CallableRef, key: heap.Key) Error!?Value {
        if (ref.epoch == 0 or isClassCallable(ref) or isBoundFunction(ref)) return null;
        const closure_value = try self.getClosure(ref);
        if (self.callable_properties[ref.index] != null or key != .name) return null;
        const func = closure_value.function;
        if (key.isLength()) return .{ .number = @floatFromInt(func.formal_length) };
        if (!std.mem.eql(u8, key.name.slice(), "name")) return null;
        return .{ .string = if (self.computed_method_keys[ref.index]) |computed|
            try self.computedMethodName(computed)
        else
            try String.init(if (func.name.len != 0) func.name else closure_value.inferred_name) };
    }

    fn functionOwnValue(self: *Parser, ref: CallableRef, key: heap.Key, receiver: Value, materialize: bool) Error!?Value {
        if (ref.methodAs(bigint_intrinsic.Op, CallableRef.bigint_native_base)) |op| {
            const owner = try self.bigIntFunctionOwner(op);
            const own = (try self.locateProperty(.{ .object = owner, .key = key }, true)) orelse return null;
            return try self.concatReadCallableSpreadDescriptor(own, receiver);
        }
        if (ref.methodAs(RegExpOp, CallableRef.regexp_native_base)) |op| {
            const owner = try self.regexpFunctionOwner(op);
            const own = (try self.locateProperty(.{ .object = owner, .key = key }, true)) orelse return null;
            return try self.concatReadCallableSpreadDescriptor(own, receiver);
        }
        if (ref.methodAs(ByteOp, CallableRef.byte_native_base)) |op| {
            const owner = try self.byteFunctionOwner(op);
            const own = (try self.locateProperty(.{ .object = owner, .key = key }, true)) orelse return null;
            return try self.concatReadCallableSpreadDescriptor(own, receiver);
        }
        if (ref.methodAs(date_time.Operation, CallableRef.date_native_base)) |op| {
            const owner = try self.dateFunctionOwner(op);
            const own = (try self.locateProperty(.{ .object = owner, .key = key }, true)) orelse return null;
            return try self.concatReadCallableSpreadDescriptor(own, receiver);
        }
        if (try self.virtualClosureMetadata(ref, key)) |value| return value;
        if (nativeObjectOrArray(ref) == .Array and self.state.object_functions[@backingInt(ObjectIntrinsic.Array)] == null and
            key == .symbol and key.symbol == @backingInt(SymbolName.species) and !materialize)
            return try self.objectIntrinsic(.arraySpeciesGetter, receiver, &.{});
        if (materialize) {
            const owner = (try self.reflectFunctionProperties(ref)) orelse return error.UnsupportedSyntax;
            const own = (try self.locateProperty(.{ .object = owner, .key = key }, true)) orelse return null;
            return try self.concatReadCallableSpreadDescriptor(own, receiver);
        }
        const own = (try self.concatCallableOwn(ref, key)) orelse return null;
        return try self.concatReadCallableSpreadDescriptor(own, receiver);
    }

    noinline fn ordinaryCallableMember(self: *Parser, ref: CallableRef, key: heap.Key, materialize_own: bool) Error!Value {
        const receiver: Value = .{ .callable = ref };
        var next: ?CallableRef = ref;
        for (0..max_call_depth) |_| {
            const current = next orelse break;
            try self.charge(true);
            if (current.methodAs(FunctionOp, CallableRef.function_native_base) == .proto)
                return self.propertyGet(.{ .object = try self.functionOwner(.proto), .key = key, .primitive_receiver = receiver });
            if (try self.functionOwnValue(current, key, receiver, (current.index == ref.index and materialize_own) or current.methodAs(FunctionOp, CallableRef.function_native_base) != null)) |own|
                return own;
            next = try self.callableParent(current);
        } else return error.DepthLimit;
        return .undefined;
    }

    noinline fn makeBoundFunction(self: *Parser, receiver: Value, args: []const Value) Error!Value {
        if (self.parser_dom_syntax) return error.UnsupportedSyntax;
        if (receiver != .callable) return self.raiseNative(.TypeError);
        const target = receiver.callable;
        const parent = (try self.callableParent(target)) orelse return error.UnsupportedSyntax;
        const count = args.len - @min(args.len, 1);
        const length = (try self.functionOwnValue(target, try heap.Key.fromAscii("length"), receiver, true)) orelse .undefined;
        const bound_len = if (length != .number or std.math.isNan(length.number) or length.number <= 0)
            0
        else
            @max(@trunc(length.number) - @as(f64, @floatFromInt(count)), 0);
        const target_name = try self.ordinaryCallableMember(target, try heap.Key.fromAscii("name"), true);
        var name = try String.init("bound ");
        if (target_name == .string) try name.append(target_name.string.slice());

        if (self.callable_count == max_callables) return error.CallableLimit;
        const inputs = try self.state.objects.create(.ordinary);
        for (args, 0..) |value, i|
            try self.state.objects.put(inputs, .{ .index = @intCast(i) }, value);
        const properties = try self.state.objects.create(.ordinary);
        try self.applyOwnDescriptor(properties, try heap.Key.fromAscii("length"), .{ .value = .{ .number = bound_len }, .configurable = true });
        try self.applyOwnDescriptor(properties, try heap.Key.fromAscii("name"), .{ .value = .{ .string = name }, .configurable = true });
        const index = self.callable_count;
        self.bound_functions[index] = .{ .target = target, .parent = parent, .inputs = inputs, .properties = properties, .prefix_count = @intCast(count) };
        self.callable_count += 1;
        return .{ .callable = .{ .index = CallableRef.bound_base + index, .epoch = self.state.callable_epoch } };
    }

    fn boundArguments(self: *Parser, bound: BoundFunction, args: []const Value, storage: *[max_args]Value) Error![]const Value {
        if (args.len > storage.len - bound.prefix_count) return error.ArgumentLimit;
        for (0..bound.prefix_count) |i|
            storage[i] = (try self.state.objects.get(bound.inputs, .{ .index = @intCast(i + 1) })).?;
        @memcpy(storage[bound.prefix_count..][0..args.len], args);
        return storage[0 .. bound.prefix_count + args.len];
    }

    noinline fn callBoundFunction(self: *Parser, ref: CallableRef, args: []const Value) Error!Value {
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        try self.charge(true);
        const record = try self.boundFunction(ref);
        var storage: [max_args]Value = undefined;
        const merged = try self.boundArguments(record, args, &storage);
        const this = (try self.state.objects.get(record.inputs, .{ .index = 0 })) orelse .undefined;
        return self.callFunction(record.target, merged, this);
    }

    noinline fn constructBoundFunction(self: *Parser, ref: CallableRef, args: []const Value, new_target: CallableRef) Error!Value {
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        try self.charge(true);
        const record = try self.boundFunction(ref);
        if (nonConstructibleIntrinsic(record.target)) return self.raiseNative(.TypeError);
        var storage: [max_args]Value = undefined;
        const merged = try self.boundArguments(record, args, &storage);
        const actual = if (std.meta.eql(ref, new_target)) record.target else new_target;
        return self.instantiateCallable(record.target, merged, actual);
    }

    noinline fn functionCall(self: *Parser, op: FunctionOp, receiver: Value, args: []const Value) Error!Value {
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        try self.charge(true);
        switch (op) {
            .proto => return .undefined,
            .throw_type => return self.raiseNative(.TypeError),
            .toString => return self.functionSourceString(receiver),
            .has_instance => return self.ordinaryHasInstance(receiver, if (args.len > 0) args[0] else .undefined),
            .ctor => return error.UnsupportedSyntax,
            .bind => return self.makeBoundFunction(receiver, args),
            .call, .apply => {
                if (receiver != .callable) return self.raiseNative(.TypeError);
                const this = if (args.len > 0) args[0] else .undefined;
                if (op == .call) return self.callFunction(receiver.callable, args[@min(1, args.len)..], this);
                var storage: [max_args]Value = undefined;
                const list = try self.applyArguments(if (args.len > 1) args[1] else .undefined, &storage);
                return self.callFunction(receiver.callable, list, this);
            },
        }
    }

    fn copyFunctionSource(self: *const Parser, first: usize, end: usize) Error!Value {
        const source = self.tokens.source;
        if (first >= end or end > source.len) return error.UnsupportedSyntax;
        // Own the JS string; byte offsets are valid only for this parser's
        // source lease and callable epoch, never for a subsequent execution.
        return .{ .string = try String.init(source[first..end]) };
    }

    fn nativeFunctionSourceName(ref: CallableRef) ?[]const u8 {
        if (ref.methodAs(bigint_intrinsic.Op, CallableRef.bigint_native_base)) |op| return op.name();
        if (ref.methodAs(RegExpOp, CallableRef.regexp_native_base)) |op| return op.name();
        if (ref.methodAs(ByteOp, CallableRef.byte_native_base)) |op| return op.functionName();
        if (ref.methodAs(FunctionOp, CallableRef.function_native_base)) |op| {
            return switch (op) {
                .ctor => "Function",
                .proto => "",
                .throw_type => null, // Legacy accessor render names vary by runtime.
                .has_instance => "[Symbol.hasInstance]",
                else => @tagName(op),
            };
        }
        if (classNativeErrorParent(ref)) |class| return @tagName(class);
        if (ref.methodAs(ObjectIntrinsic, CallableRef.object_native_base)) |op|
            return switch (op) {
                .errorToString => "toString",
                .arraySpeciesGetter => "get [Symbol.species]",
                else => @tagName(op),
            };
        if (ref.methodAs(ArrayMember, CallableRef.array_native_base)) |op| return @tagName(op);
        if (ref.methodAs(MathMember, CallableRef.math_native_base)) |op| return @tagName(op);
        if (ref.methodAs(NumberMember, CallableRef.number_native_base)) |op| return @tagName(op);
        if (ref.methodAs(date_time.Operation, CallableRef.date_native_base)) |op|
            return if (op == .toPrimitive) "[Symbol.toPrimitive]" else @tagName(op);
        if (ref.methodAs(StaticBuiltin, CallableRef.static_native_base)) |op| return op.name();
        if (ref.methodAs(ReflectOperation, CallableRef.reflect_native_base)) |op| return @tagName(op);
        if (ref.methodAs(DisposalOp, CallableRef.disposal_native_base)) |op|
            return if (op == .disposed) "get disposed" else op.name();
        return null;
    }

    noinline fn functionSourceString(self: *Parser, receiver: Value) Error!Value {
        if (self.parser_dom_syntax) return error.UnsupportedSyntax;
        if (receiver != .callable) return self.raiseNative(.TypeError);
        const ref = receiver.callable;
        if (isClassCallable(ref)) {
            const record = try self.classRecord(ref);
            return self.copyFunctionSource(record.source_start, record.source_end);
        }
        const native_name = if (isBoundFunction(ref)) blk: {
            _ = try self.boundFunction(ref);
            break :blk "";
        } else if (ref.epoch != 0) {
            const function = (try self.getClosure(ref)).function;
            return self.copyFunctionSource(function.offset, function.source_end);
        } else nativeFunctionSourceName(ref) orelse return error.UnsupportedSyntax;
        var result = try String.init("function ");
        try result.append(native_name);
        try result.append("() { [native code] }");
        return .{ .string = result };
    }

    fn weakCollectionKind(name: []const u8) ?CollectionKind {
        const kind = std.meta.stringToEnum(CollectionKind, name) orelse return null;
        return if (kind.weak()) kind else null;
    }

    fn weakConstructor(callable: CallableRef) ?CollectionKind {
        const op = callable.methodAs(CollectionOp, CallableRef.collection_native_base) orelse return null;
        const kind = op.constructorKind() orelse return null;
        return if (kind.weak()) kind else null;
    }

    fn wrapperConstructorOp(ref: CallableRef) ?BoxConstructor {
        return switch (ref.methodAs(StaticBuiltin, CallableRef.static_native_base) orelse return null) {
            .Number => .Number,
            .Boolean => .Boolean,
            else => null,
        };
    }

    fn requireConstructor(self: *Parser, callable: CallableRef) Error!void {
        try self.checkStack();
        if (callable.methodAs(bigint_intrinsic.Op, CallableRef.bigint_native_base) != null)
            return self.raiseNativeException(.TypeError);
        if (callable.methodAs(ReflectOperation, CallableRef.reflect_native_base) != null)
            return self.raiseNativeException(.TypeError);
        if (callable.methodAs(RegExpOp, CallableRef.regexp_native_base)) |op| {
            if (op == .ctor) return;
            return self.raiseNativeException(.TypeError);
        }
        if (callable.methodAs(ByteOp, CallableRef.byte_native_base)) |op| {
            if (op.isConstructor()) return;
            return self.raiseNativeException(.TypeError);
        }
        if (wrapperConstructorOp(callable) != null or callable.methodAs(date_time.Operation, CallableRef.date_native_base) == .Date) return;
        if (isBoundFunction(callable)) {
            var target = callable;
            for (0..max_call_depth) |_| {
                if (!isBoundFunction(target)) {
                    if (nonConstructibleIntrinsic(target)) return self.raiseNativeException(.TypeError);
                    return self.requireConstructor(target);
                }
                try self.charge(true);
                target = (try self.boundFunction(target)).target;
            }
            return error.DepthLimit;
        }
        if (callable.methodAs(FunctionOp, CallableRef.function_native_base)) |op|
            if (op != .ctor) return self.raiseNativeException(.TypeError);
        if (nativeCollectionConstructor(callable) != null or classNativeErrorParent(callable) != null) return;
        if (callable.methodAs(ObjectIntrinsic, CallableRef.object_native_base)) |op| {
            if (op == .Object or op == .Array) return;
        }
        if (callable.methodAs(DisposalOp, CallableRef.disposal_native_base) == .ctor) return;
        if (callable.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base) == .ctor) return;
        if (isClassCallable(callable)) {
            _ = try self.classRecord(callable);
            return;
        }
        if (callable.epoch == 0) return error.UnsupportedSyntax;
        const fun = (try self.getClosure(callable)).function;
        if (fun.arrow or fun.method) return self.raiseNativeException(.TypeError);
    }

    fn functionPrototypeValue(self: *Parser, callable: CallableRef) Error!Value {
        if (callable.methodAs(StaticBuiltin, CallableRef.static_native_base)) |op| {
            if (op == .Number or op == .Boolean) {
                const owner = (try self.reflectFunctionProperties(callable)).?;
                return self.propertyGet(.{ .object = owner, .key = try heap.Key.fromAscii("prototype") });
            }
        }
        return self.ordinaryCallableMember(callable, try heap.Key.fromAscii("prototype"), true);
    }

    // Known ordinary same-realm newTarget only. A primitive prototype uses
    // the target constructor's intrinsic default, not the newTarget's brand.
    noinline fn explicitConstructionPrototype(self: *Parser, target: CallableRef, new_target: CallableRef) Error!?heap.Ref {
        if (std.meta.eql(target, new_target)) return null;
        try self.requireConstructor(new_target);
        const value = try self.functionPrototypeValue(new_target);
        if (value == .callable) return error.UnsupportedSyntax;
        return if (value == .object) value.object else null;
    }

    fn instantiateCallable(self: *Parser, target: CallableRef, args: []const Value, new_target: CallableRef) Error!Value {
        try self.checkStack();
        if (isBoundFunction(target)) return self.constructBoundFunction(target, args, new_target);
        if (target.methodAs(date_time.Operation, CallableRef.date_native_base) == .Date)
            return self.constructDate(target, args, new_target);
        if (target.methodAs(RegExpOp, CallableRef.regexp_native_base)) |op| {
            if (op != .ctor) return self.raiseNative(.TypeError);
            if (!std.meta.eql(target, new_target)) return error.UnsupportedSyntax;
            return self.callFunction(target, args, .undefined);
        }
        if (wrapperConstructorOp(target)) |kind| {
            try self.requireConstructor(new_target);
            const first: Value = if (args.len == 0) .undefined else args[0];
            const primitive: Value = if (kind == .Number)
                .{ .number = if (args.len == 0) 0 else try self.convertedNumber(first) }
            else
                .{ .boolean = first.truthy() };
            const prototype = try self.explicitConstructionPrototype(target, new_target);
            const wrapper = try self.boxPrimitive(primitive);
            if (prototype) |parent| try self.state.objects.setPrototype(wrapper, .{ .object = parent });
            return .{ .object = wrapper };
        }
        if (target.methodAs(ByteOp, CallableRef.byte_native_base)) |op| {
            if (!op.isConstructor()) return self.raiseNativeException(.TypeError);
            return self.constructByteObject(op, target, args, new_target);
        }
        if (isClassCallable(target) and isClassCallable(new_target))
            return self.instantiateClass(target, args, new_target);
        if (isClassCallable(target)) return error.UnsupportedSyntax;
        if (target.methodAs(DisposalOp, CallableRef.disposal_native_base) == .ctor)
            return self.makeDisposableStackWithPrototype(try self.explicitConstructionPrototype(target, new_target));
        if (classNativeErrorParent(target)) |class| {
            const prototype = try self.explicitConstructionPrototype(target, new_target);
            // An explicit Error prototype uses real property lookup even
            // when the realm's default Error graph had been lazy so far.
            // Do not expose the old default-name/message shortcuts there.
            if (prototype != null) _ = try self.errorPrototype(.Error);
            return self.makeErrorWithPrototype(class, args, prototype);
        }
        if (nativeObjectOrArray(target)) |op| {
            if (self.parser_dom_syntax) return error.UnsupportedSyntax;
            const prototype = try self.explicitConstructionPrototype(target, new_target);
            if (op == .Array) return self.constructArrayWithPrototype(args, prototype);
            if (std.meta.eql(target, new_target)) return self.makeBox(.Object, args);
            // Object with a distinct newTarget ignores its first argument,
            // including an ordinary object that the same-target call returns.
            return self.allocateOrdinaryWithPrototype(prototype);
        }
        if (nativeCollectionConstructor(target)) |kind| {
            if (self.parser_dom_syntax and !kind.weak()) return error.UnsupportedSyntax;
            return self.makeCollectionWithPrototype(kind, args, try self.explicitConstructionPrototype(target, new_target));
        }
        try self.requireConstructor(target);
        try self.requireConstructor(new_target);
        const proto = try self.functionPrototypeValue(new_target);
        if (proto == .callable) return error.UnsupportedSyntax;
        if (target.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base) == .ctor) {
            if (std.meta.eql(target, new_target)) return self.raiseNative(.TypeError);
            const instance = try self.state.objects.create(.ordinary);
            try self.state.objects.setPrototype(instance, .{ .object = if (proto == .object) proto.object else try self.iteratorPrototype() });
            return .{ .object = instance };
        }
        const instance = try self.state.objects.create(.ordinary);
        if (proto == .object) try self.state.objects.setPrototype(instance, .{ .object = proto.object });
        const object: Value = .{ .object = instance };
        const completion = try self.callFunction(target, args, object);
        return if (completion == .object or completion == .callable) completion else object;
    }

    fn instantiateClass(self: *Parser, target: CallableRef, args: []const Value, new_target: CallableRef) Error!Value {
        const prototype = (try self.classRecord(new_target)).prototype;
        var current = target;
        for (0..max_classes) |_| {
            try self.charge(true);
            if (current.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base) == .ctor) {
                const ref = try self.state.objects.create(.ordinary);
                try self.state.objects.setPrototype(ref, .{ .object = prototype });
                return .{ .object = ref };
            }
            // The default derived constructor forwards all arguments and
            // uses the most-derived ordinary class's instance prototype.
            // The native allocator must install its own internal data.
            if (classNativeErrorParent(current)) |class|
                return self.makeErrorWithPrototype(class, args, prototype);
            if (current.methodAs(DisposalOp, CallableRef.disposal_native_base) == .ctor)
                return self.makeDisposableStackWithPrototype(prototype);
            if (nativeObjectOrArray(current)) |op|
                return if (op == .Array) self.constructArrayWithPrototype(args, prototype) else self.allocateOrdinaryWithPrototype(prototype);
            if (nativeCollectionConstructor(current)) |kind|
                return self.makeCollectionWithPrototype(kind, args, prototype);
            const record = try self.classRecord(current);
            if (record.parent) |parent| {
                current = parent;
                continue;
            }
            const ref = try self.state.objects.create(.ordinary);
            try self.state.objects.setPrototype(ref, .{ .object = prototype });
            const instance: Value = .{ .object = ref };
            if (record.initializer) |init| {
                const completion = try self.callFunction(init, args, instance);
                if (completion == .object or completion == .callable) return completion;
            }
            return instance;
        }
        return error.DepthLimit;
    }

    fn functionDeclaration(self: *Parser) Error!Value {
        if (self.scope != self.function_scope) return error.UnsupportedSyntax; // No block-level declaration profile.
        const offset = self.tokenOffset();
        _ = try self.need(.function);
        const name = (try self.need(.name)).bytes;
        if (self.tokens.strict and strictFunctionNameForbidden(name)) return error.InvalidSyntax;
        if (self.validating) {
            for (self.declarations.functions[0..self.declarations.function_count]) |func| {
                if (func.declaration and func.owner == self.function_scope and std.mem.eql(u8, func.name, name))
                    return error.UnsupportedSyntax;
            }
        }
        return self.functionSyntax(offset, name, true, false, false, .plain, false);
    }

    fn functionExpression(self: *Parser, token: Token, active: bool) Error!Value {
        const offset = @intFromPtr(token.bytes.ptr) - @intFromPtr(self.tokens.source.ptr);
        const name = if (self.tok.kind == .name) (try self.advance()).bytes else "";
        return self.functionSyntax(offset, name, false, false, false, .plain, active);
    }

    const MethodFlavor = enum { plain, opaque_method, literal_method };

    fn functionSyntax(self: *Parser, offset: usize, name: []const u8, declaration: bool, arrow: bool, bare: bool, flavor: MethodFlavor, active: bool) Error!Value {
        if (!self.validating) {
            const func = self.declarations.templateAt(offset) orelse return error.InvalidSyntax;
            self.rewind(func.after);
            return if (active) .{ .callable = try self.closure(func, false) } else .undefined;
        }
        const prior_arguments_reference = self.validating_arguments_reference;
        self.validating_arguments_reference = false;
        defer self.validating_arguments_reference = prior_arguments_reference or
            (arrow and self.validating_arguments_reference);
        const method = flavor != .plain;
        const outer_literal_method = self.validating_literal_method;
        self.validating_literal_method = flavor == .literal_method;
        defer self.validating_literal_method = outer_literal_method;
        if (self.declarations.function_count == max_functions) return error.CallableLimit;
        const template_index = self.declarations.function_count;
        self.declarations.function_count += 1;
        // Queries from recursive syntax validation only see initialized entries.
        self.declarations.functions[template_index] = .{ .name = name, .offset = offset, .declaration = declaration, .owner = self.function_scope, .scope = 0, .body = undefined };
        if (!bare) _ = try self.need(.lparen);
        var func: Declarations.Function = .{ .name = name, .offset = offset, .declaration = declaration, .owner = self.function_scope, .arrow = arrow, .method = method, .scope = 0, .body = undefined };
        var collector: FormalCollector = .{};
        const previous_collector = self.formal_collector;
        self.formal_collector = &collector;
        defer self.formal_collector = previous_collector;
        var saw_default = false;
        if (bare) {
            const param = (try self.need(.name)).bytes;
            try collector.add(param);
            func.params[0] = .{ .name = param };
            func.param_count = 1;
            func.formal_length = 1;
        } else if (self.tok.kind != .rparen) {
            while (true) {
                if (func.param_count == max_args) return error.ArgumentLimit;
                var param: Declarations.Parameter = .{ .rest = try self.patternRest() };
                if (patternStarts(self.tok.kind)) {
                    param.pattern = self.mark();
                    try self.destructuringPattern(.parameter, .undefined, false, true);
                } else {
                    param.name = (try self.need(.name)).bytes;
                    if (self.tokens.strict and strictFunctionNameForbidden(param.name)) return error.InvalidSyntax;
                    try collector.add(param.name);
                }
                if (try self.eat(.assign)) {
                    if (param.rest) return error.InvalidSyntax;
                    saw_default = true;
                    collector.contains_expression = true;
                    param.initializer = self.mark();
                    _ = try self.expression(1, false);
                }
                func.non_simple_parameters = func.non_simple_parameters or param.pattern != null or param.rest or param.initializer != null;
                if (!saw_default and !param.rest) func.formal_length += 1;
                func.params[func.param_count] = param;
                func.param_count += 1;
                if (!try self.eat(.comma)) break;
                if (param.rest) return error.InvalidSyntax;
                if (self.tok.kind == .rparen) break;
            }
        }
        func.parameter_name_count = collector.count;
        @memcpy(func.parameter_names[0..collector.count], collector.names[0..collector.count]);
        func.has_parameter_expressions = collector.contains_expression;
        if (!bare) _ = try self.need(.rparen);
        if (arrow) {
            if (self.tok.newline_before) return error.InvalidSyntax;
            _ = try self.need(.arrow);
        }
        if (!arrow and self.tok.kind != .lbrace) return error.InvalidSyntax;
        func.body = self.mark();
        func.concise = self.tok.kind != .lbrace;
        func.scope = self.tokenOffset() + 1;
        const outer_strict = self.tokens.strict;
        const own_strict = if (func.concise) false else try strictDirective(self.tokens.source[func.scope..]);
        func.strict = outer_strict or own_strict;
        if (func.non_simple_parameters and own_strict) return error.InvalidSyntax;
        if (collector.duplicate and (func.strict or func.non_simple_parameters or arrow or method)) return error.InvalidSyntax;
        if (func.strict) {
            if (!method and strictFunctionNameForbidden(name)) return error.InvalidSyntax;
            for (func.parameter_names[0..func.parameter_name_count]) |param| {
                if (strictFunctionNameForbidden(param)) return error.InvalidSyntax;
            }
        }
        const prior_scope = self.function_scope;
        const prior_loop = self.loop_depth;
        const prior_break = self.break_depth;
        self.function_scope = func.scope;
        self.loop_depth = 0;
        self.break_depth = 0;
        defer {
            self.function_scope = prior_scope;
            self.loop_depth = prior_loop;
            self.break_depth = prior_break;
        }
        self.tokens.strict = func.strict;
        if (func.concise) {
            _ = try self.expression(1, false);
            self.tokens.strict = outer_strict;
        } else _ = try self.functionBody(false, outer_strict);
        func.after = self.mark();
        func.source_end = self.tokens.previous_end;
        func.references_arguments = self.validating_arguments_reference;
        self.declarations.functions[template_index] = func;
        return .undefined;
    }

    fn domObject(self: *Parser, object: ParserDomObject) Error!Value {
        for (self.dom_objects, 0..) |prior, slot| {
            const candidate = prior orelse continue;
            const same = switch (object) {
                .document => candidate == .document,
                .click_event => |serial| candidate == .click_event and candidate.click_event == serial,
                .element => |id| candidate == .element and candidate.element == id,
                .named_collection => |name| candidate == .named_collection and std.mem.eql(u8, candidate.named_collection.slice(), name.slice()),
                .form_collection => |form| candidate == .form_collection and candidate.form_collection == form,
                // Cache by owner identity plus exact lookup name, not by
                // current members or the mutable value of the form's id.
                // Form IDs belong only to this parser turn. String owns its
                // bytes, so no tree or attribute borrow escapes that turn.
                .form_name_view => |view| candidate == .form_name_view and
                    candidate.form_name_view.form == view.form and
                    std.mem.eql(u8, candidate.form_name_view.key.slice(), view.key.slice()),
            };
            if (same) {
                const slot_id: u16 = @intCast(slot);
                return .{ .object = .{ .slot = slot_id, .epoch = self.state.objects.slotEpoch(slot_id) } };
            }
        }
        if (object == .click_event) {
            if (self.owned_click_slot) |slot| {
                const ref = try self.state.objects.recycle(slot, .ordinary);
                self.dom_objects[slot] = object;
                return .{ .object = ref };
            }
            const ref = try self.state.objects.create(.ordinary);
            self.dom_objects[ref.slot] = object;
            self.owned_click_slot = ref.slot;
            return .{ .object = ref };
        }
        const ref = try self.state.objects.create(.ordinary);
        self.dom_objects[ref.slot] = object;
        return .{ .object = ref };
    }

    fn domElement(self: *Parser, id: ?u16, empty: Value) Error!Value {
        return if (id) |value| self.domObject(.{ .element = value }) else empty;
    }

    fn isStaleClickEvent(self: *const Parser, ref: heap.Ref) bool {
        if (!self.parser_dom_syntax) return false;
        const slot = self.owned_click_slot orelse return false;
        return ref.slot == slot and ref.slot < self.state.objects.object_count and ref.epoch != self.state.objects.slotEpoch(slot);
    }

    fn domBrand(self: *const Parser, ref: heap.Ref) ?ParserDomObject {
        if (!self.parser_dom_syntax or ref.slot >= self.dom_objects.len or ref.slot >= self.state.objects.object_count or
            ref.epoch != self.state.objects.slotEpoch(ref.slot)) return null;
        return self.dom_objects[ref.slot];
    }

    fn ownedEventMember(self: *Parser, serial: u32, name: []const u8) Error!Value {
        const turn = self.owned_click orelse return error.HostRejected;
        if (!turn.owns(serial)) return error.HostRejected;
        if (std.mem.eql(u8, name, "preventDefault"))
            return .{ .callable = CallableRef.method(ParserDomMethod, .preventDefault, CallableRef.parser_dom_native_base) };
        if (std.mem.eql(u8, name, "defaultPrevented")) return .{ .boolean = turn.canceled };
        if (std.mem.eql(u8, name, "cancelable") or std.mem.eql(u8, name, "bubbles")) return .{ .boolean = true };
        if (std.mem.eql(u8, name, "eventPhase")) return .{ .number = @floatFromInt(@backingInt(turn.phase)) };
        if (std.mem.eql(u8, name, "type")) return .{ .string = try String.init("click") };
        const target = if (std.mem.eql(u8, name, "target")) turn.target else if (std.mem.eql(u8, name, "currentTarget")) turn.current else return error.HostRejected;
        return self.domObject(switch (target) {
            .element => |id| .{ .element = id },
            .document => .document,
        });
    }

    fn domFormRead(self: *Parser, dom: ParserDom, id: u16, q: ParserFormQuery) Error!ParserFormResult {
        const call = dom.read_form orelse return error.HostRejected;
        return call(dom.ctx, id, q, &self.budget) catch |err| switch (err) {
            error.WorkLimit => error.WorkLimit,
            else => error.HostRejected,
        };
    }

    fn domFormLength(self: *Parser, dom: ParserDom, form: u16, name: ?[]const u8) Error!Value {
        const result = try self.domFormRead(dom, form, .{ .count = name });
        if (result != .count) return error.HostRejected;
        return .{ .number = @floatFromInt(result.count) };
    }

    fn domFormAt(self: *Parser, dom: ParserDom, form: u16, index: u32, name: ?[]const u8, missing: Value) Error!Value {
        const result = try self.domFormRead(dom, form, .{ .at = .{ .index = index, .name = name } });
        if (result != .at) return error.HostRejected;
        return self.domElement(result.at, missing);
    }

    fn domFormName(self: *Parser, dom: ParserDom, form: u16, key: String, missing: Value) Error!Value {
        const result = try self.domFormRead(dom, form, .{ .named = key.slice() });
        if (result != .named) return error.HostRejected;
        return switch (result.named) {
            .none => missing,
            .one => |id| self.domElement(id, missing),
            .multiple => self.domObject(.{ .form_name_view = .{ .form = form, .key = key } }),
        };
    }

    fn domFormMember(self: *Parser, dom: ParserDom, owner: ParserDomObject, key: heap.Key) Error!?Value {
        if (dom.read_form == null) return null;
        switch (owner) {
            .form_collection, .form_name_view => {
                const form = if (owner == .form_collection) owner.form_collection else owner.form_name_view.form;
                const filter = if (owner == .form_name_view) owner.form_name_view.key.slice() else null;
                if (key == .index) return try self.domFormAt(dom, form, key.index, filter, .undefined);
                if (key != .name) return error.HostRejected;
                if (std.mem.eql(u8, key.name.slice(), "length")) return try self.domFormLength(dom, form, filter);
                if (std.mem.eql(u8, key.name.slice(), "item"))
                    return .{ .callable = CallableRef.method(ParserDomMethod, .item, CallableRef.parser_dom_native_base) };
                // Prototype/RadioNodeList.value and generic WebIDL
                // reflection are not silently represented as undefined.
                if (owner == .form_name_view) return error.HostRejected;
                if (std.mem.eql(u8, key.name.slice(), "namedItem"))
                    return .{ .callable = CallableRef.method(ParserDomMethod, .namedItem, CallableRef.parser_dom_native_base) };
                // HTMLCollection does not override inherited Object members
                // with ID/name hits. Do not claim those generic prototypes.
                for ([_][]const u8{
                    "constructor",          "toString",  "toLocaleString",   "valueOf",          "hasOwnProperty",   "isPrototypeOf",
                    "propertyIsEnumerable", "__proto__", "__defineGetter__", "__defineSetter__", "__lookupGetter__", "__lookupSetter__",
                }) |builtin_name| if (std.mem.eql(u8, key.name.slice(), builtin_name)) return error.HostRejected;
                return try self.domFormName(dom, form, try String.init(key.name.slice()), .undefined);
            },
            .element => |id| {
                if (key != .name) return null;
                const name = key.name.slice();
                if (!std.mem.eql(u8, name, "form") and !std.mem.eql(u8, name, "length") and !std.mem.eql(u8, name, "elements"))
                    return null;
                const role = try self.domFormRead(dom, id, .role);
                if (role != .role) return error.HostRejected;
                if (role.role == .control and std.mem.eql(u8, name, "form")) {
                    const result = try self.domFormRead(dom, id, .owner);
                    if (result != .owner) return error.HostRejected;
                    return try self.domElement(result.owner, .null);
                }
                if (role.role == .form and std.mem.eql(u8, name, "length")) return try self.domFormLength(dom, id, null);
                if (role.role == .form and std.mem.eql(u8, name, "elements")) return try self.domObject(.{ .form_collection = id });
                return null;
            },
            else => return null,
        }
    }

    fn domMember(self: *Parser, owner: ParserDomObject, key: heap.Key) Error!Value {
        const dom = (self.host orelse return error.HostRejected).parser_dom orelse return error.HostRejected;
        if (try self.domFormMember(dom, owner, key)) |member| return member;
        if (key == .index and owner == .named_collection)
            return self.domElement(dom.by_tag(dom.ctx, owner.named_collection.slice(), key.index), .undefined);
        if (key != .name) return error.HostRejected;
        const name = key.name.slice();
        if (owner == .click_event) return self.ownedEventMember(owner.click_event, name);
        if (owner == .document and std.mem.eql(u8, name, "documentElement"))
            return self.domElement(dom.root(dom.ctx), .null);
        if (owner == .named_collection and std.mem.eql(u8, name, "length"))
            return .{ .number = @floatFromInt(dom.count(dom.ctx, owner.named_collection.slice())) };
        if (owner == .element and std.mem.eql(u8, name, "id")) {
            const value = dom.attribute(dom.ctx, owner.element, "id") catch return error.HostRejected;
            return .{ .string = try String.init(value orelse "") };
        }
        if (owner == .element and std.mem.eql(u8, name, "textContent")) {
            const bindings = self.owned_dom_bindings orelse return error.HostRejected;
            const value = bindings.properties.text(dom.ctx, owner.element) catch return error.HostRejected;
            return .{ .string = try String.init(value) };
        }
        const method = std.meta.stringToEnum(ParserDomMethod, name) orelse return error.HostRejected;
        const allowed = switch (method) {
            .getElementById, .getElementsByTagName, .querySelector, .appendChild => owner == .document,
            .getAttribute, .setAttribute, .remove => owner == .element,
            .addEventListener => (owner == .element or owner == .document) and self.owned_dom_bindings != null,
            .item => owner == .named_collection,
            .preventDefault, .namedItem => false,
        };
        if (!allowed) return error.HostRejected;
        return .{ .callable = CallableRef.method(ParserDomMethod, method, CallableRef.parser_dom_native_base) };
    }

    fn domString(self: *Parser, value: Value) Error!String {
        const string = try self.jsString(value);
        if (!std.unicode.utf8ValidateSlice(string.slice())) return error.HostRejected;
        return string;
    }

    fn domSimpleSelector(selector: []const u8) bool {
        if (selector.len == 0 or !std.ascii.isAlphabetic(selector[0])) return false;
        for (selector[1..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return false;
        return true;
    }

    fn domInvoke(self: *Parser, method: ParserDomMethod, receiver: Value, args: []const Value) Error!Value {
        const dom = (self.host orelse return error.HostRejected).parser_dom orelse return error.HostRejected;
        if (receiver != .object) return self.raiseNative(.TypeError);
        if (self.isStaleClickEvent(receiver.object)) return error.HostRejected;
        const owner = self.domBrand(receiver.object) orelse return self.raiseNative(.TypeError);
        const required: usize = switch (method) {
            .remove, .preventDefault => 0,
            .setAttribute, .addEventListener => 2,
            else => 1,
        };
        if (args.len < required) return self.raiseNative(.TypeError);
        switch (method) {
            .getElementById, .getElementsByTagName, .querySelector => {
                if (owner != .document) return self.raiseNative(.TypeError);
                const key = try self.domString(args[0]);
                return switch (method) {
                    .getElementById => self.domElement(dom.by_id(dom.ctx, key.slice()), .null),
                    .getElementsByTagName => self.domObject(.{ .named_collection = key }),
                    .querySelector => query: {
                        const query = std.mem.trim(u8, key.slice(), " \t\r\n\x0c");
                        if (std.mem.eql(u8, query, "*")) break :query self.domElement(dom.by_tag(dom.ctx, query, 0), .null);
                        if (query.len > 1 and query[0] == '#' and domSimpleSelector(query[1..]))
                            break :query self.domElement(dom.by_id(dom.ctx, query[1..]), .null);
                        if (!domSimpleSelector(query)) return error.HostRejected;
                        break :query self.domElement(dom.by_tag(dom.ctx, query, 0), .null);
                    },
                    else => unreachable,
                };
            },
            .appendChild => {
                if (owner != .document or args[0] != .object) return self.raiseNative(.TypeError);
                const child = self.domBrand(args[0].object) orelse return self.raiseNative(.TypeError);
                if (child != .element) return self.raiseNative(.TypeError);
                dom.append_to_document(dom.ctx, child.element) catch return error.HostRejected;
                return args[0];
            },
            .preventDefault => {
                if (owner != .click_event or args.len != 0) return error.HostRejected;
                const turn = if (self.owned_click) |*current| current else return error.HostRejected;
                if (!turn.owns(owner.click_event)) return error.HostRejected;
                turn.canceled = true;
                return .undefined;
            },
            .addEventListener => {
                const bindings = self.owned_dom_bindings orelse return error.HostRejected;
                if ((owner != .element and owner != .document) or args.len > 3 or args[0] != .string or
                    !std.mem.eql(u8, args[0].string.slice(), "click") or args[1] != .callable) return error.HostRejected;
                const ref = args[1].callable;
                if (ref.epoch == 0 or ref.index >= self.callable_count) return error.HostRejected;
                const func = (try self.getClosure(ref)).function;
                const max_params: usize = if (bindings.properties.click_events) 1 else 0;
                if (!func.arrow or func.param_count > max_params or func.references_arguments) return error.HostRejected;
                const capture = if (args.len == 2) false else switch (args[2]) {
                    .boolean => |value| value,
                    else => return error.HostRejected,
                };
                try bindings.listeners.add(switch (owner) {
                    .element => |id| .{ .element = id },
                    .document => .document,
                    .named_collection, .click_event, .form_collection, .form_name_view => unreachable,
                }, ref, capture);
                return .undefined;
            },
            .getAttribute, .setAttribute, .remove => {
                if (owner != .element) return self.raiseNative(.TypeError);
                if (method == .remove) {
                    dom.remove(dom.ctx, owner.element) catch return error.HostRejected;
                    return .undefined;
                }
                const name = try self.domString(args[0]);
                if (method == .getAttribute) {
                    const value = (dom.attribute(dom.ctx, owner.element, name.slice()) catch return error.HostRejected) orelse return .null;
                    return .{ .string = try String.init(value) };
                }
                const value = try self.domString(args[1]);
                dom.set_attribute(dom.ctx, owner.element, name.slice(), value.slice()) catch return error.HostRejected;
                return .undefined;
            },
            .item => {
                switch (owner) {
                    .named_collection => |name| {
                        const n = try self.ordinaryNumber(args[0]);
                        return self.domElement(dom.by_tag(dom.ctx, name.slice(), @bitCast(toInt32(n))), .null);
                    },
                    .form_collection => |id| {
                        const n = try self.ordinaryNumber(args[0]);
                        return self.domFormAt(dom, id, @bitCast(toInt32(n)), null, .null);
                    },
                    .form_name_view => |view| {
                        const n = try self.ordinaryNumber(args[0]);
                        return self.domFormAt(dom, view.form, @bitCast(toInt32(n)), view.key.slice(), .null);
                    },
                    else => return self.raiseNative(.TypeError),
                }
            },
            .namedItem => {
                if (owner != .form_collection) return self.raiseNative(.TypeError);
                return self.domFormName(dom, owner.form_collection, try self.domString(args[0]), .null);
            },
        }
    }

    /// Null when `ref` is a function of the script.
    noinline fn callIntrinsic(self: *Parser, ref: CallableRef, args: []const Value, receiver: Value) Error!?Value {
        if (isBoundFunction(ref)) return try self.callBoundFunction(ref, args);
        if (ref.methodAs(FunctionOp, CallableRef.function_native_base)) |op| return try self.functionCall(op, receiver, args);
        if (ref.methodAs(ByteOp, CallableRef.byte_native_base)) |op| {
            try self.charge(true);
            return try self.byteCall(op, receiver, args);
        }
        if (ref.methodAs(ParserDomMethod, CallableRef.parser_dom_native_base)) |method| {
            try self.charge(true);
            return try self.domInvoke(method, receiver, args);
        }
        // The diagnostic does not claim WebIDL prototypes or reflective
        // property descriptors for these exotic host wrappers.
        if (self.parser_dom_syntax and ref.epoch == 0) {
            if (receiver == .object and self.domBrand(receiver.object) != null) return error.HostRejected;
            for (args) |value| if (value == .object and self.domBrand(value.object) != null) return error.HostRejected;
        }
        if (isClassCallable(ref)) {
            _ = try self.classRecord(ref);
            return self.raiseNativeException(.TypeError);
        }
        if (ref.errorClass()) |class| {
            try self.charge(true);
            return try self.makeError(class, args);
        }
        if (ref.methodAs(ObjectIntrinsic, CallableRef.object_native_base)) |native| {
            try self.charge(true);
            return try self.objectIntrinsic(native, receiver, args);
        }
        if (ref.methodAs(BoxedValueOf, CallableRef.boxed_value_native_base)) |native| {
            try self.charge(true);
            return try self.primitiveBoxMethod(native.constructor(), receiver, .valueOf, args);
        }
        if (ref.methodAs(SymbolOp, CallableRef.symbol_native_base)) |native| return try self.symbolCall(native, receiver, args);
        if (ref.methodAs(StaticBuiltin, CallableRef.static_native_base)) |native| {
            try self.charge(true);
            return try self.staticCall(native, receiver, args);
        }
        if (ref.methodAs(bigint_intrinsic.Op, CallableRef.bigint_native_base)) |op| {
            try self.charge(true);
            return try self.bigIntInvoke(op, receiver, args);
        }
        if (ref.methodAs(MathMember, CallableRef.math_native_base)) |native| {
            try self.charge(true);
            return try self.mathIntrinsic(native, args);
        }
        if (ref.methodAs(date_time.Operation, CallableRef.date_native_base)) |op| {
            try self.charge(true);
            return try self.dateCall(op, receiver, args);
        }
        if (ref.methodAs(NumberMember, CallableRef.number_native_base)) |native| {
            try self.charge(true);
            return try self.numberIntrinsic(native, receiver, args);
        }
        if (ref.methodAs(RegExpOp, CallableRef.regexp_native_base)) |op| {
            try self.charge(true);
            return try self.regexpInvoke(op, receiver, args);
        }
        if (ref.index == CallableRef.boolean_native_base and ref.epoch == 0) {
            try self.charge(true);
            return try self.primitiveBoxMethod(.Boolean, receiver, .toString, args);
        }
        if (ref.methodAs(StringMember, CallableRef.string_native_base)) |native| {
            try self.charge(true);
            return try self.stringIntrinsic(native, receiver, args);
        }
        if (ref.methodAs(DisposalOp, CallableRef.disposal_native_base)) |op| {
            try self.charge(true);
            return try self.disposalIntrinsic(op, receiver, args);
        }
        if (ref.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base)) |native| {
            try self.charge(true);
            return try self.iteratorIntrinsic(native, receiver, args);
        }
        if (ref.methodAs(ArrayMember, CallableRef.array_native_base)) |native| {
            try self.charge(true);
            if ((native == .sort or native == .toSorted) and args.len != 0 and
                args[0] != .undefined and args[0] != .callable) return self.raiseNativeException(.TypeError);
            if (native == .keys or native == .values or native == .entries) {
                if (receiver == .undefined or receiver == .null) return self.raiseNativeException(.TypeError);
                const source = try self.ordinaryDescriptorTarget(try self.makeBox(.Object, &.{receiver}));
                return try self.makeArrayIterator(source, switch (native) {
                    .keys => .keys,
                    .values => .values,
                    .entries => .entries,
                    else => unreachable,
                });
            }
            return try self.arrayMethodOnValue(receiver, native, args);
        }
        if (ref.methodAs(ReflectOperation, CallableRef.reflect_native_base)) |operation| {
            try self.charge(true);
            return try self.reflectOperation(operation, args);
        }
        if (ref.methodAs(CollectionOp, CallableRef.collection_native_base)) |native|
            return try self.collectionCall(native, receiver, args);
        if (ref.methodAs(uri.Operation, CallableRef.uri_native_base)) |operation|
            return try self.uriCall(operation, args);
        return null;
    }

    fn callFunction(self: *Parser, ref: CallableRef, args: []const Value, receiver: Value) Error!Value {
        try self.checkStack();
        if (try self.callIntrinsic(ref, args, receiver)) |result| return result;
        const captured = try self.getClosure(ref);
        const func = captured.function;
        try self.charge(true);
        if (self.call_depth >= max_call_depth) return error.DepthLimit;
        self.call_depth += 1;
        const old_depth = self.depth;
        self.depth = 0;
        defer {
            self.call_depth -= 1;
            self.depth = old_depth;
        }
        const source_location = self.mark();
        const old_len = self.state.len;
        const old_locals = self.locals_bottom;
        const old_scope = self.scope;
        const old_func_scope = self.function_scope;
        const old_break = self.break_depth;
        const old_loop = self.loop_depth;
        const old_flow = self.loop_flow;
        const old_return = self.return_value;
        const old_this = self.this_value;
        const old_literal_home = self.literal_home;
        const old_this_needs_box = self.this_needs_box;
        const old_arguments = self.arguments_view;
        const old_arguments_floor = self.arguments_local_floor;
        const old_lexical_missing = self.arguments_lexical_missing;
        const old_lexical_arguments_cell = self.arguments_lexical_cell;
        const old_bigint_floor = self.bigint_floor;
        const old_bigint_clean = self.bigint_clean;
        defer {
            self.bigint_floor = old_bigint_floor;
            self.bigint_clean = old_bigint_clean;
            self.rewind(source_location);
            self.state.len = old_len;
            self.locals_bottom = old_locals;
            self.scope = old_scope;
            self.function_scope = old_func_scope;
            self.break_depth = old_break;
            self.loop_depth = old_loop;
            self.loop_flow = old_flow;
            self.return_value = old_return;
            self.this_value = old_this;
            self.literal_home = old_literal_home;
            self.this_needs_box = old_this_needs_box;
            self.arguments_view = old_arguments;
            self.arguments_local_floor = old_arguments_floor;
            self.arguments_lexical_missing = old_lexical_missing;
            self.arguments_lexical_cell = old_lexical_arguments_cell;
        }
        self.bigint_floor = self.state.bigints.len;
        self.bigint_clean = self.bigint_floor;
        self.locals_bottom = old_len;
        self.scope = 0;
        self.function_scope = func.scope;
        self.literal_home = self.literal_method_homes[ref.index];
        self.break_depth = 0;
        self.loop_depth = 0;
        self.loop_flow = .normal;
        self.return_value = .undefined;
        self.this_needs_box = !func.arrow and !func.strict and switch (receiver) {
            .boolean, .number, .string => true,
            else => false,
        };
        self.this_value = if (func.arrow)
            captured.lexical_this
        else if (func.strict or receiver == .object or receiver == .callable or self.this_needs_box)
            receiver
        else
            null;
        for (self.capture_storage[captured.begin..captured.end]) |alias| {
            if (self.state.len == max_bindings) return error.BindingLimit;
            self.state.items[self.state.len] = .{
                .name = alias.name,
                .len = alias.len,
                .value = .undefined,
                .immutable = alias.immutable,
                .script_var = alias.script_var,
                .cell = alias.cell,
            };
            self.state.len += 1;
        }
        if (!func.declaration and !func.method and func.name.len != 0) {
            try self.state.predeclare(func.name, true);
            self.setBinding(self.state.len - 1, .{ .callable = ref });
        }
        const params_bottom = self.state.len;
        self.arguments_local_floor = params_bottom;
        self.arguments_lexical_missing = captured.arguments_lexical_missing;
        self.arguments_lexical_cell = captured.arguments_lexical_cell;
        // All parameters exist but are uninitialized while defaults are
        // evaluated left-to-right. Function-body locals do not exist yet.
        var parameter_bindings: [max_args]usize = @splat(0);
        for (func.parameter_names[0..func.parameter_name_count]) |name| {
            try self.state.predeclare(name, false);
            self.state.items[self.state.len - 1].enumeration_lexical = func.non_simple_parameters;
        }
        const params_end = self.state.len;
        for (func.params[0..func.param_count], 0..) |param, i| {
            if (param.pattern == null)
                parameter_bindings[i] = self.state.findRange(param.name, params_bottom, params_end).?;
        }
        self.arguments_view = if (func.arrow) null else .{ .actual = args, .function = func, .parameters = parameter_bindings, .callee = ref };
        for (func.params[0..func.param_count], 0..) |param, i| {
            var value: Value = if (i < args.len) args[i] else .undefined;
            if (param.rest) {
                value = try self.makeArray(args[@min(i, args.len)..], false);
            } else if (value == .undefined) {
                if (param.initializer) |initializer| {
                    self.rewind(initializer);
                    value = try self.expression(1, true);
                }
            }
            if (param.pattern) |pattern| {
                self.rewind(pattern);
                try self.destructuringPattern(.parameter, value, true, false);
            } else self.setBinding(parameter_bindings[i], value);
        }
        // A parameter initializer can close over a parameter but cannot
        // observe a subsequent body var shadowing that parameter binding.
        const body_bottom = if (func.has_parameter_expressions) params_end else params_bottom;
        try self.declarations.predeclareFunctionVars(self.state, func.scope, body_bottom);
        if (func.has_parameter_expressions) {
            for (body_bottom..self.state.len) |i| {
                const item = &self.state.items[i];
                if (self.state.findRange(item.name[0..item.len], params_bottom, params_end)) |param|
                    self.setBinding(i, try self.bindingValue(param));
            }
        }
        if (!func.arrow and !formalArguments(func)) {
            if (self.state.findRange("arguments", body_bottom, self.state.len)) |i| {
                if (self.state.items[i].script_var) {
                    if (func.has_parameter_expressions) {
                        // Parameter initializer arrows keep their parameter environment.
                        self.setBinding(i, try self.implicitArgumentValue());
                    } else if (!self.bodyFunctionShadowsArguments(func)) {
                        self.state.items[i].cell = try self.ensureImplicitArgumentCell();
                    }
                }
            }
        }
        // Bind all bodies first so sibling declarations capture the same cells
        // for forward and mutually recursive references.
        for (self.declarations.functions[0..self.declarations.function_count]) |*nested| {
            if (!nested.declaration or nested.owner != func.scope) continue;
            if (self.state.findRange(nested.name, body_bottom, self.state.len) == null) {
                try self.state.predeclare(nested.name, false);
                self.setBinding(self.state.len - 1, .undefined);
            }
        }
        for (self.declarations.functions[0..self.declarations.function_count]) |*nested| {
            if (!nested.declaration or nested.owner != func.scope) continue;
            const slot = self.state.findRange(nested.name, body_bottom, self.state.len).?;
            const callable = try self.closure(nested, false);
            self.setBinding(slot, .{ .callable = callable });
        }
        self.rewind(func.body);
        self.tokens.strict = func.strict;
        var result = if (func.concise) try self.expression(1, true) else blk: {
            _ = try self.functionBody(true, func.body.lexer.strict);
            break :blk self.return_value;
        };
        // The finished frame no longer holds anything but its result.
        self.state.len = old_len;
        self.return_value = .undefined;
        try self.reclaimBigInts(&result);
        return result;
    }

    fn caseBoundary(kind: Kind) bool {
        return kind == .case or kind == .default or kind == .rbrace or kind == .eof;
    }

    fn switchStatement(self: *Parser, active: bool) Error!Value {
        _ = try self.need(.@"switch");
        _ = try self.need(.lparen);
        const discriminant = try self.sequenceExpression(active);
        _ = try self.need(.rparen);
        const opening = try self.need(.lbrace);

        self.break_depth += 1;
        const outer = self.scope;
        const old_len = self.state.len;
        self.scope = (@intFromPtr(opening.bytes.ptr) - @intFromPtr(self.tokens.source.ptr)) + 1;
        if (self.validating) self.declarations.parents[self.scope] = @intCast(outer);
        defer {
            self.state.len = old_len;
            self.scope = outer;
            self.break_depth -= 1;
        }
        // The discriminant is evaluated in the outer environment. The
        // selectors and all bodies share the newly instantiated case block.
        if (active) try self.declarations.predeclare(self.scope, self.state);

        var match: ?Mark = null;
        var fallback: ?Mark = null;
        // Find the first matching case before executing any statements.
        // Selectors after a default are still tested if there was no prior
        // match. Selectors after a match have no runtime effects.
        while (self.tok.kind != .rbrace) {
            const clause = (try self.advance()).kind;
            switch (clause) {
                .case => {
                    const evaluate = active and match == null;
                    try self.charge(evaluate);
                    const term = try self.sequenceExpression(evaluate);
                    _ = try self.need(.colon);
                    if (evaluate and (try self.bin(.eq, discriminant, term)).boolean) match = self.mark();
                },
                .default => {
                    if (fallback != null) return error.InvalidSyntax;
                    _ = try self.need(.colon);
                    fallback = self.mark();
                },
                else => return error.InvalidSyntax,
            }
            while (!caseBoundary(self.tok.kind)) _ = try self.statement(false);
        }
        _ = try self.need(.rbrace);
        if (!active) return .undefined;
        self.rewind(match orelse fallback orelse return .undefined);
        var result: Value = .undefined;
        var held: HeldValue = .{ .value = &result, .next = self.held_values };
        self.held_values = &held;
        defer self.held_values = held.next;
        while (self.tok.kind != .rbrace) {
            if (try self.eat(.case)) {
                _ = try self.sequenceExpression(false);
                _ = try self.need(.colon);
            } else if (try self.eat(.default)) {
                _ = try self.need(.colon);
            } else {
                const running = self.loop_flow == .normal;
                const value = try self.statement(running);
                if (running and self.loop_flow == .normal) result = value;
            }
        }
        _ = try self.need(.rbrace);
        if (self.loop_flow == .breaking) self.loop_flow = .normal;
        return result;
    }

    fn terminator(self: *Parser) Error!void {
        if (try self.eat(.semicolon)) return;
        if (self.tok.kind == .eof or self.tok.kind == .rbrace or self.tok.newline_before) return;
        return error.InvalidSyntax;
    }
    fn precedence(k: Kind) u8 {
        return switch (k) {
            .or_or, .nullish => 1,
            .and_and => 2,
            .bit_or => 3,
            .bit_xor => 4,
            .bit_and => 5,
            .eq, .neq, .loose_eq, .loose_neq => 6,
            .less, .greater, .le, .ge, .in, .instanceof => 7,
            .shl, .shr, .ushr => 8,
            .plus, .minus => 9,
            .mul, .div, .rem => 10,
            .power => 11,
            else => 0,
        };
    }
    const AssignTarget = struct { groups: usize, kind: Kind, members: usize, base_this: bool = false, calls: usize = 0 };

    fn assignmentTarget(self: *const Parser) Error!?AssignTarget {
        var lexer = self.tokens;
        var token = self.tok;
        var groups: usize = 0;
        while (token.kind == .lparen) : (groups += 1) {
            if (groups >= max_depth) return error.DepthLimit;
            token = try lexer.next();
        }
        if (token.kind != .name and token.kind != .this) return null;
        const base_this = token.kind == .this;
        token = try lexer.next();
        var members = try scanMembers(&lexer, &token);
        var calls: usize = 0;
        var last_call = false;
        if (self.parser_dom_syntax) while (token.kind == .lparen) {
            calls += 1;
            if (members + calls > max_depth) return error.DepthLimit;
            var depth: usize = 1;
            while (depth != 0) {
                token = try lexer.next();
                switch (token.kind) {
                    .lparen => depth += 1,
                    .rparen => depth -= 1,
                    .eof => return error.InvalidSyntax,
                    else => {},
                }
                if (depth > max_depth) return error.DepthLimit;
            }
            token = try lexer.next();
            const suffix = try scanMembers(&lexer, &token);
            members += suffix;
            last_call = suffix == 0;
        };
        for (0..groups) |_| {
            if (token.kind != .rparen) return null;
            token = try lexer.next();
        }
        if (token.kind != .assign and token.kind != .and_assign and token.kind != .or_assign and
            token.kind != .nullish_assign and compoundOperation(token.kind) == null) return null;
        if (last_call or (base_this and members == 0)) return null;
        return .{ .groups = groups, .kind = token.kind, .members = members, .base_this = base_this, .calls = calls };
    }

    fn scanMembers(lexer: *Lexer, token: *Token) Error!usize {
        var members: usize = 0;
        while (token.kind == .dot or token.kind == .lbracket) {
            members += 1;
            if (members > max_depth) return error.DepthLimit;
            if (token.kind == .dot) {
                token.* = try lexer.next();
                if (!identifierName(token.*)) return error.InvalidSyntax;
                token.* = try lexer.next();
            } else {
                var nesting: usize = 1;
                while (nesting != 0) {
                    token.* = try lexer.next();
                    switch (token.kind) {
                        .lbracket => {
                            nesting += 1;
                            if (nesting > max_depth) return error.DepthLimit;
                        },
                        .rbracket => nesting -= 1,
                        .eof => return error.InvalidSyntax,
                        else => {},
                    }
                }
                token.* = try lexer.next();
            }
        }
        return members;
    }

    fn compoundOperation(kind: Kind) ?Kind {
        return switch (kind) {
            .add_assign => .plus,
            .sub_assign => .minus,
            .mul_assign => .mul,
            .div_assign => .div,
            .rem_assign => .rem,
            .pow_assign => .power,
            .bit_and_assign => .bit_and,
            .bit_or_assign => .bit_or,
            .xor_assign => .bit_xor,
            .shl_assign => .shl,
            .shr_assign => .shr,
            .ushr_assign => .ushr,
            else => null,
        };
    }

    /// Resolve the same named intrinsic root as ordinary reads when the
    /// Reference traverses its existing prototype. Local/global bindings
    /// and lexical functions remain authoritative over these names.
    fn intrinsicPrototypeReference(self: *Parser, name: []const u8, members: usize) Error!?Value {
        if (self.tok.kind == .lbracket and members != 0) {
            if (std.mem.eql(u8, name, "Math")) return try self.mathNamespace();
            if (std.mem.eql(u8, name, "JSON")) return try self.jsonNamespace();
            if (std.mem.eql(u8, name, "Reflect")) return try self.reflectNamespace();
        }
        if (!self.parser_dom_syntax) {
            if (std.mem.eql(u8, name, "Number")) return staticCallable(.Number);
            if (std.mem.eql(u8, name, "Boolean")) return staticCallable(.Boolean);
            if (std.mem.eql(u8, name, "BigInt")) return bigIntCallable(.ctor);
        }
        if (std.mem.eql(u8, name, "Date")) return dateCallable(.Date);
        if (self.regexp_syntax and std.mem.eql(u8, name, "RegExp")) return regexpCallable(.ctor);
        if (members < 2) return null;
        var look = self.tokens;
        const prototype = switch (self.tok.kind) {
            .dot => part: {
                const token = try look.next();
                if (token.kind != .name) return null;
                break :part token.bytes;
            },
            .lbracket => part: {
                const token = try look.next();
                if (token.kind != .text or token.bytes.len < 2 or (try look.next()).kind != .rbracket) return null;
                break :part token.bytes[1 .. token.bytes.len - 1];
            },
            else => return null,
        };
        if (!std.mem.eql(u8, prototype, "prototype")) return null;
        if (std.mem.eql(u8, name, "Object")) return intrinsicObject(.Object);
        if (std.mem.eql(u8, name, "Array")) return intrinsicObject(.Array);
        if (std.mem.eql(u8, name, "String")) return staticCallable(.String);
        if (std.mem.eql(u8, name, "Symbol")) return symbolIntrinsic(.Symbol);
        if (std.meta.stringToEnum(CollectionKind, name)) |kind| return collectionIntrinsic(kind.constructor());
        return null;
    }

    fn assignment(self: *Parser, target: AssignTarget, active: bool) Error!Value {
        if (target.groups + self.depth > max_depth) return error.DepthLimit;
        self.depth += target.groups;
        defer self.depth -= target.groups;
        if (target.kind != .assign) try self.charge(active);
        for (0..target.groups) |_| _ = try self.need(.lparen);
        const name = (try self.need(if (target.base_this) .this else .name)).bytes;
        if (target.members == 0 and self.tokens.strict and strictFunctionNameForbidden(name)) return error.InvalidSyntax;
        self.noteArgumentsReference(name);
        const implicit_args = active and !target.base_this and self.implicitArgumentsName(name);
        const binding_idx = if (active and !target.base_this and !implicit_args) self.findBinding(name) else null;
        var property: ?AssignmentReference = null;
        if (target.members != 0) {
            const base: Value = if (!active) .undefined else if (target.base_this)
                (try self.materializeThis()) orelse return error.UnsupportedSyntax
            else if (binding_idx) |index|
                try self.bindingValue(index)
            else if (implicit_args)
                try self.implicitArgumentValue()
            else if (self.declarations.findFunction(name)) |fun|
                .{ .callable = try self.closure(fun, true) }
            else if (std.mem.eql(u8, name, "Function") and !self.parser_dom_syntax)
                FunctionOp.callable(.ctor)
            else if (weakCollectionKind(name)) |kind|
                collectionIntrinsic(kind.constructor())
            else
                (try self.intrinsicPrototypeReference(name, target.members)) orelse return error.MissingBinding;
            property = if (target.calls == 0)
                try self.memberAssignmentReference(base, target.members, active, .class_assignment)
            else if (try self.callingMemberReference(base, target.members, target.calls, active)) |resolved|
                .{ .property = resolved }
            else
                null;
        }
        for (0..target.groups) |_| _ = try self.need(.rparen);
        _ = try self.need(target.kind);
        if (active and target.members == 0 and !target.base_this and !implicit_args and binding_idx == null and self.declarations.findFunction(name) != null)
            return error.UnsupportedSyntax;
        const logical = target.kind == .and_assign or target.kind == .or_assign or target.kind == .nullish_assign;
        // Compound/logical forms perform GetValue before evaluating the RHS.
        const left = if (active and target.kind != .assign) blk: {
            if (property) |p| break :blk try self.propertyGet(try p.resolve(self));
            if (implicit_args) break :blk try self.implicitArgumentValue();
            break :blk self.bindingValue(binding_idx) catch |err| {
                if (logical and err == error.MissingBinding) return self.raiseNative(.ReferenceError);
                return err;
            };
        } else .undefined;
        const exec_rhs = active and switch (target.kind) {
            .and_assign => left.truthy(),
            .or_assign => !left.truthy(),
            .nullish_assign => left == .null or left == .undefined,
            else => true,
        };
        const evaluated = if ((target.kind == .assign or logical) and target.members == 0)
            self.namedInitializer(name, exec_rhs)
        else
            self.expression(1, exec_rhs);
        const right = evaluated catch |err| {
            if (logical and err == error.MissingBinding) return self.raiseNative(.ReferenceError);
            return err;
        };
        if (!active) return .undefined;
        if (!exec_rhs) return left;
        const value = if (compoundOperation(target.kind)) |op| try self.bin(op, left, right) else right;
        if (property) |p| {
            try self.propertySet(try p.resolve(self), value);
        } else if (implicit_args) {
            try self.setImplicitArgumentValue(value);
        } else {
            const i = binding_idx orelse return error.MissingBinding;
            _ = try self.bindingValue(i);
            if (self.state.items[i].immutable) {
                if (logical or self.bindingCell(i).enumeration_lexical) return self.raiseNative(.TypeError);
                return error.ImmutableBinding;
            }
            self.setBinding(i, value);
        }
        return value;
    }

    fn arrowHead(self: *const Parser) Error!?bool {
        var look = self.tokens;
        if (self.tok.kind == .name) {
            const after = try look.next();
            return if (after.kind == .arrow) true else null;
        }
        if (self.tok.kind != .lparen) return null;
        var token = try look.next();
        // A formal parameter cannot start at this primary. In a grouping
        // expression the real parser will choose the goal for the slash.
        if (self.regexp_syntax and provisionalSlash(token.kind)) return null;
        var nest: usize = 1;
        while (true) {
            switch (token.kind) {
                .lparen => {
                    nest += 1;
                    if (nest > max_depth) return error.DepthLimit;
                },
                .rparen => {
                    nest -= 1;
                    if (nest == 0) break;
                },
                .eof => return null,
                else => {},
            }
            token = try look.next();
        }
        return if ((try look.next()).kind == .arrow) false else null;
    }

    const MixedShortCircuit = enum { none, logical, nullish };

    // Grammar Expression (as distinct from AssignmentExpression). Each
    // operand is read before advancing to the next; this never returns
    // a Reference, including when the result is a callable property value.
    fn sequenceExpression(self: *Parser, active: bool) Error!Value {
        var value = try self.expression(1, active);
        while (self.tok.kind == .comma) {
            try self.charge(active);
            _ = try self.advance();
            value = try self.expression(1, active);
            self.member_this = null;
        }
        return value;
    }

    fn expression(self: *Parser, min: u8, active: bool) Error!Value {
        var short_circuit: MixedShortCircuit = .none;
        return self.expressionChain(min, active, &short_circuit);
    }

    fn expressionChain(self: *Parser, min: u8, active: bool, short_circuit: *MixedShortCircuit) Error!Value {
        try self.enter();
        defer self.depth -= 1;
        if (min == 1) {
            if (try self.arrowHead()) |bare| return self.functionSyntax(self.tokenOffset(), "", false, true, bare, .plain, active);
            if (try self.assignmentTarget()) |target| {
                defer self.member_this = null;
                return self.assignment(target, active);
            }
            if (patternStarts(self.tok.kind)) {
                if (try self.assignmentPatternEnd()) |after| {
                    if (after.token.kind == .assign) {
                        defer self.member_this = null;
                        return self.destructuringAssignment(after, active);
                    }
                }
            }
        }
        // An unparenthesized unary expression cannot be the immediate
        // left operand of exponentiation. Parentheses start their own parse.
        const unary_lhs = switch (self.tok.kind) {
            .plus, .minus, .bang, .bit_not, .typeof, .void, .delete => true,
            else => false,
        };
        var result = try self.prefix(active);
        // A tag may span a line break. Do not treat its template as a new
        // statement through ASI while tagged template objects are unsupported.
        if (self.tok.kind == .template_start) return error.UnsupportedSyntax;
        if (unary_lhs and self.tok.kind == .power) return error.InvalidSyntax;
        while (precedence(self.tok.kind) >= min) {
            try self.charge(active);
            const op = (try self.advance()).kind;
            if (op == .instanceof) {
                result = try self.intrinsicInstanceOf(result, active);
                self.member_this = null;
                continue;
            }
            const current: MixedShortCircuit = switch (op) {
                .and_and, .or_or => .logical,
                .nullish => .nullish,
                else => .none,
            };
            if (current != .none) {
                if (short_circuit.* != .none and short_circuit.* != current) return error.InvalidSyntax;
                short_circuit.* = current;
            }
            const eval_right = active and switch (op) {
                .and_and => result.truthy(),
                .or_or => !result.truthy(),
                .nullish => result == .null or result == .undefined,
                else => true,
            };
            const right = try self.expressionChain(precedence(op) + @as(u8, if (op == .power) 0 else 1), eval_right, short_circuit);
            self.member_this = null;
            if (!active) continue;
            if (current != .none) {
                if (eval_right) result = right;
            } else result = try self.bin(op, result, right);
        }
        if (min == 1 and try self.eat(.question)) {
            const selected = active and result.truthy();
            const yes = try self.expression(1, selected);
            _ = try self.need(.colon);
            const no = try self.expression(1, active and !selected);
            self.member_this = null;
            return if (selected) yes else no;
        }
        return result;
    }

    // The special typeof rule applies to an unresolvable Reference, not to any
    // error thrown while evaluating its operand. Grouping preserves a Reference.
    // A read of an existing uninitialized binding still fails in reference().
    const SpecialTypeof = struct { depth: usize, is_function: bool };

    fn typeofUnresolvedDepth(self: *Parser, active: bool) Error!?SpecialTypeof {
        if (!active) return null;
        var tokens = self.tokens;
        var tok = self.tok;
        var groups: usize = 0;
        while (tok.kind == .lparen) : (groups += 1) tok = try tokens.next();
        if (tok.kind != .name) return null;
        if (self.implicitArgumentsName(tok.bytes)) {
            if (self.arguments_view == null and self.arguments_lexical_cell == null) return error.UnsupportedSyntax;
            return null;
        }
        if (self.findBinding(tok.bytes) != null or numberConstant(tok.bytes) != null) return null;
        const root = tok.bytes;
        if (std.mem.eql(u8, root, "Reflect") or std.mem.eql(u8, root, "Math") or std.mem.eql(u8, root, "JSON") or
            globalStaticMember(root) != null or (!self.parser_dom_syntax and
            (std.mem.eql(u8, root, "Function") or std.mem.eql(u8, root, "BigInt")))) return null;
        var is_function = self.declarations.findFunction(tok.bytes) != null or std.meta.stringToEnum(CollectionKind, root) != null or byteGlobal(root) != null;
        if (std.meta.stringToEnum(uri.Operation, tok.bytes) != null) is_function = true;
        is_function = is_function or std.mem.eql(u8, root, "Symbol") or std.mem.eql(u8, root, "Date") or std.mem.eql(u8, root, "DisposableStack") or
            (self.regexp_syntax and std.mem.eql(u8, root, "RegExp"));
        if (std.meta.stringToEnum(heap.ErrorClass, tok.bytes)) |class|
            is_function = is_function or class != .Test262Error or self.hasTest262Errors();
        tok = try tokens.next();
        if (boxedConstructor(root) != null and !is_function) {
            is_function = true;
            if (tok.kind == .dot) {
                const part = try tokens.next();
                const root_string = std.mem.eql(u8, root, "String");
                if (std.mem.eql(u8, part.bytes, "prototype")) {
                    tok = try tokens.next();
                    if (tok.kind != .dot) return null;
                    const method = try tokens.next();
                    if (std.meta.stringToEnum(BoxMethod, method.bytes) == null) {
                        if (root_string) {
                            const intrinsic = std.meta.stringToEnum(StringMember, method.bytes) orelse return null;
                            if (intrinsic == .length) return null;
                        } else if (!std.mem.eql(u8, root, "Number") or
                            std.meta.stringToEnum(number_decimal.Mode, method.bytes) == null) return null;
                    }
                } else if (!root_string or !(std.mem.eql(u8, part.bytes, "fromCharCode") or
                    std.mem.eql(u8, part.bytes, "fromCodePoint") or std.mem.eql(u8, part.bytes, "raw"))) return null;
                tok = try tokens.next();
            }
        }
        if ((std.mem.eql(u8, root, "Object") or std.mem.eql(u8, root, "Array")) and !is_function) {
            is_function = true;
            if (tok.kind == .dot) {
                tok = try tokens.next();
                if (!std.mem.eql(u8, root, "Array") or
                    (!std.mem.eql(u8, tok.bytes, "isArray") and !std.mem.eql(u8, tok.bytes, "of") and !std.mem.eql(u8, tok.bytes, "from"))) return null;
                tok = try tokens.next();
            }
        }
        if (tok.kind == .lparen or tok.kind == .dot or tok.kind == .optional_dot or tok.kind == .lbracket or ((tok.kind == .inc or tok.kind == .dec) and !tok.newline_before)) return null;
        for (0..groups) |_| {
            if (tok.kind != .rparen) return null;
            tok = try tokens.next();
        }
        // Once a group has a member access it is no longer the bare
        // unresolvable Reference to which the typeof exception applies.
        if (tok.kind == .dot or tok.kind == .optional_dot or tok.kind == .lbracket) return null;
        return .{ .depth = groups + 1, .is_function = is_function };
    }

    // ECMA-262 §13.2.8: each substitution's ToString precedes the next
    // expression. Never collect arguments or evaluate an inactive branch.
    noinline fn templateLiteral(self: *Parser, first: Token, active: bool) Error!Value {
        var token = first;
        var result: String = .{};
        while (true) {
            const segment = try template_lex.Segment.fromToken(token.bytes);
            if (active) {
                if (segment.body.len > self.budget) return error.WorkLimit;
                self.budget -= segment.body.len;
            } else {
                // Still validate each escape, without accumulating a value.
                result.len = 0;
            }
            try appendDecoded(&result, segment.body, .template);
            if (segment.complete) break;
            const value = try self.sequenceExpression(active);
            self.member_this = null;
            if (self.tok.kind != .template_continuation) return error.InvalidSyntax;
            if (active) {
                try self.charge(true);
                const text = try self.stringArgument(value);
                if (text.len > self.budget) return error.WorkLimit;
                self.budget -= text.len;
                try result.append(text.slice());
            }
            token = try self.advance();
        }
        return if (active) .{ .string = result } else .undefined;
    }

    fn prefix(self: *Parser, active: bool) Error!Value {
        try self.charge(active);
        try self.enter();
        defer self.depth -= 1;
        self.member_this = null;
        if (try self.memberUpdateHead()) |head| return self.updateMember(head, active);
        if (self.regexp_syntax and provisionalSlash(self.tok.kind)) self.tok = try self.tokens.promoteRegExpPrimary(self.tok);
        const tok = try self.advance();
        if (tok.kind == .name) {
            if ((self.tok.kind == .inc or self.tok.kind == .dec) and !self.tok.newline_before) {
                const op = (try self.advance()).kind;
                return self.update(tok.bytes, op, false, active);
            }
            return self.reference(tok.bytes, active);
        }
        return self.prefixForm(tok, active);
    }

    noinline fn prefixForm(self: *Parser, tok: Token, active: bool) Error!Value {
        return switch (tok.kind) {
            .regexp_literal => self.regexpLiteral(tok, active),
            .null => self.valuePostfix(.null, active),
            .undefined => self.valuePostfix(.undefined, active),
            .true => self.valuePostfix(.{ .boolean = true }, active),
            .false => self.valuePostfix(.{ .boolean = false }, active),
            .radix_num => self.valuePostfix(.{ .number = parseRadix(tok.bytes) }, active),
            .bigint_literal => self.valuePostfix(if (active) .{ .bigint = try self.literalBigInt(tok.bytes) } else .undefined, active),
            .legacy_octal => .{ .number = parseIntegerRadix(tok.bytes, 3) },
            .reserved => if (std.mem.eql(u8, tok.bytes, "super")) self.literalSuperRead(active) else error.UnsupportedSyntax,
            .escaped_name => error.UnsupportedSyntax,
            .template_start => self.valuePostfix(try self.templateLiteral(tok, active), active),
            .num => self.valuePostfix(.{ .number = std.fmt.parseFloat(f64, tok.bytes) catch return error.InvalidSyntax }, active),
            .function => self.valuePostfix(try self.functionExpression(tok, active), active),
            .class => self.valuePostfix(try self.classExpression(active, @intFromPtr(tok.bytes.ptr) - @intFromPtr(self.tokens.source.ptr)), active),
            .this => if (active) self.valuePostfix((try self.materializeThis()) orelse return error.UnsupportedSyntax, true) else self.valuePostfix(.undefined, false),
            .new => self.valuePostfix(try self.constructor(active), active),
            .lbracket => self.valuePostfix(try self.arrayLiteral(active), active),
            .lbrace => self.valuePostfix(try self.objectLiteral(active), active),
            .text => self.valuePostfix(.{ .string = try decode(tok.bytes, self.tokens.strict) }, active),
            .inc, .dec => blk: {
                var groups: usize = 0;
                while (try self.eat(.lparen)) {
                    groups += 1;
                    if (groups + self.depth > max_depth) return error.DepthLimit;
                }
                const operand = try self.need(.name);
                if (self.tok.kind == .dot or self.tok.kind == .lparen) return error.UnsupportedSyntax;
                for (0..groups) |_| _ = try self.need(.rparen);
                if (self.tok.kind == .dot or self.tok.kind == .lparen) return error.UnsupportedSyntax;
                break :blk self.update(operand.bytes, tok.kind, true, active);
            },
            .lparen => blk: {
                const result = try self.sequenceExpression(active);
                _ = try self.need(.rparen);
                break :blk self.valuePostfixWithReceiver(result, active, self.member_this);
            },
            .typeof => blk: {
                defer self.member_this = null;
                const unresolvable = try self.typeofUnresolvedDepth(active);
                // Read only inert identifier/group tokens on this path. Charge
                // normal fuel too, so undefined names do not bypass evaluation limits.
                if (unresolvable) |special| {
                    for (0..special.depth) |_| try self.charge(active);
                    _ = try self.prefix(false);
                    break :blk .{ .string = try String.init(if (special.is_function) "function" else "undefined") };
                }
                const v = try self.prefix(active);
                if (!active) break :blk .undefined;
                break :blk .{ .string = try String.init(switch (v) {
                    .undefined => "undefined",
                    .null => "object",
                    .boolean => "boolean",
                    .number => "number",
                    .string => "string",
                    .bigint => "bigint",
                    .symbol => "symbol",
                    .object => "object",
                    .callable => "function",
                }) };
            },
            .delete => self.deletePrefix(active),
            .void => blk: {
                defer self.member_this = null;
                _ = try self.prefix(active);
                break :blk .undefined;
            },
            .bang, .bit_not, .minus, .plus => blk: {
                defer self.member_this = null;
                const v = try self.prefix(active);
                if (!active) break :blk .undefined;
                if (tok.kind == .bang) break :blk .{ .boolean = !v.truthy() };
                if (v == .callable) return error.UnsupportedSyntax;
                const primitive = if (v == .object) try self.toPrimitiveValue(v, .number) else v;
                if (primitive == .bigint) {
                    const ref = primitive.bigint;
                    const store = &self.state.bigints;
                    break :blk switch (tok.kind) {
                        .plus => error.BigIntTypeError,
                        .minus => .{ .bigint = try store.flip(ref) },
                        .bit_not => .{ .bigint = try bigint_core.apply(store, .complement, try store.get(ref), bigint_core.one, &self.budget) },
                        else => unreachable,
                    };
                }
                const n = try toNumber(primitive);
                break :blk .{ .number = switch (tok.kind) {
                    .minus => -n,
                    .bit_not => @floatFromInt(~toInt32(n)),
                    else => n,
                } };
            },
            else => error.InvalidSyntax,
        };
    }
    noinline fn literalSuperRead(self: *Parser, active: bool) Error!Value {
        if (self.parser_dom_syntax or (self.validating and !self.validating_literal_method)) return error.UnsupportedSyntax;
        if (self.tok.kind != .dot and self.tok.kind != .lbracket) return error.UnsupportedSyntax;
        const actual = if (active) (try self.materializeThis()) orelse return error.UnsupportedSyntax else .undefined;
        const home = if (active) self.literal_home orelse return error.UnsupportedSyntax else undefined;
        const bracket = try self.eat(.lbracket);
        const raw_key = if (bracket) blk: {
            const value = try self.sequenceExpression(active);
            _ = try self.need(.rbracket);
            break :blk value;
        } else .undefined;
        const dot_key = if (!bracket) try self.nextPropertyKey(false) else undefined;
        const next = self.tok.kind;
        if (next == .assign or next == .and_assign or next == .or_assign or next == .nullish_assign or compoundOperation(next) != null or
            ((next == .inc or next == .dec) and !self.tok.newline_before)) return error.UnsupportedSyntax;
        if (!active) return self.valuePostfix(.undefined, false);

        // Snapshot the live prototype after the bracket expression, but
        // before ToPropertyKey can run user code. A null base fails first.
        const base = try self.currentPrototype(home);
        if (base == .null) return self.raiseNative(.TypeError);
        const key = if (bracket) try self.propertyKey(raw_key) else dot_key;
        const lookup: Property = .{ .object = base.object, .key = key, .primitive_receiver = actual };
        // Exclude native virtual collection accessors from this initial
        // ordinary-object reference path; their brand uses a special store.
        if (try self.collectionSizeBrand(lookup) != null) return error.UnsupportedSyntax;
        const value = try self.propertyGet(lookup);
        return self.valuePostfixWithReceiver(value, true, .{ .value = actual, .super_read = true });
    }

    fn deletePrefix(self: *Parser, active: bool) Error!Value {
        var look = self.tokens;
        var token = self.tok;
        var groups: usize = 0;
        while (token.kind == .lparen) : (groups += 1) {
            if (groups >= max_depth) return error.DepthLimit;
            token = try look.next();
        }
        if (token.kind == .name) {
            token = try look.next();
            const members = try scanMembers(&look, &token);
            var closed: usize = 0;
            while (closed < groups and token.kind == .rparen) : (closed += 1) token = try look.next();
            if (closed == groups and token.kind != .lparen and token.kind != .lbracket and token.kind != .dot and
                ((token.kind != .inc and token.kind != .dec) or token.newline_before))
            {
                if (groups + self.depth > max_depth) return error.DepthLimit;
                self.depth += groups;
                defer self.depth -= groups;
                for (0..groups) |_| _ = try self.need(.lparen);
                const name = (try self.need(.name)).bytes;
                self.noteArgumentsReference(name);
                if (members == 0 and self.tokens.strict) return error.InvalidSyntax;
                const implicit_args = active and self.implicitArgumentsName(name);
                const base: Value = if (!active or members == 0) .undefined else if (implicit_args)
                    try self.implicitArgumentValue()
                else if (self.findBinding(name)) |i|
                    try self.bindingValue(i)
                else if (self.declarations.findFunction(name)) |fun|
                    .{ .callable = try self.closure(fun, true) }
                else
                    (try self.intrinsicPrototypeReference(name, members)) orelse return error.MissingBinding;
                const property = try self.memberReference(base, members, active);
                for (0..groups) |_| _ = try self.need(.rparen);
                if (!active) return .undefined;
                if (property) |p| {
                    if (self.domBrand(p.object) != null) return error.HostRejected;
                    if (p.primitive_receiver != null) return .{ .boolean = true };
                    const string_fixed = try self.boxedStringOwn(p.object, p.key);
                    const removed = if (string_fixed) false else try self.deleteOwn(p.object, p.key);
                    if (!removed and self.tokens.strict) {
                        if (p.key.isLength() and (try self.state.objects.kind(p.object)) == .array)
                            return error.InvalidOperands; // preserve the older direct CLI contract
                        return self.raiseNative(.TypeError);
                    }
                    return .{ .boolean = removed };
                }
                if (implicit_args and self.arguments_view == null and self.arguments_lexical_cell == null) return error.UnsupportedSyntax;
                if (implicit_args or numberConstant(name) != null) return .{ .boolean = false };
                return .{ .boolean = self.findBinding(name) == null and self.declarations.findFunction(name) == null };
            }
        }
        // Other references need a general Reference Record. Do not evaluate a
        // member read and then claim deletion succeeded by deleting a value.
        return error.UnsupportedSyntax;
    }

    const MemberUpdateHead = struct {
        op: Kind,
        prefix_form: bool,
        groups: usize,
        members: usize,
        base_this: bool,
    };

    fn memberUpdateHead(self: *const Parser) Error!?MemberUpdateHead {
        var look = self.tokens;
        var token = self.tok;
        const prefix_form = token.kind == .inc or token.kind == .dec;
        const prefix_op = token.kind;
        if (prefix_form) token = try look.next();
        var groups: usize = 0;
        while (token.kind == .lparen) : (groups += 1) {
            if (groups >= max_depth) return error.DepthLimit;
            token = try look.next();
        }
        if (token.kind != .name and token.kind != .this) return null;
        const base_this = token.kind == .this;
        token = try look.next();
        const members = try scanMembers(&look, &token);
        if (members == 0) return null;
        for (0..groups) |_| {
            if (token.kind != .rparen) return null;
            token = try look.next();
        }
        if (!prefix_form and ((token.kind != .inc and token.kind != .dec) or token.newline_before)) return null;
        if (prefix_form and (token.kind == .dot or token.kind == .optional_dot or token.kind == .lbracket or token.kind == .lparen or
            ((token.kind == .inc or token.kind == .dec) and !token.newline_before)))
            return null;
        return .{ .op = if (prefix_form) prefix_op else token.kind, .prefix_form = prefix_form, .groups = groups, .members = members, .base_this = base_this };
    }

    fn updateMember(self: *Parser, head: MemberUpdateHead, active: bool) Error!Value {
        if (head.groups + self.depth > max_depth) return error.DepthLimit;
        self.depth += head.groups;
        defer self.depth -= head.groups;
        if (head.prefix_form) _ = try self.need(head.op);
        for (0..head.groups) |_| _ = try self.need(.lparen);
        const name = (try self.need(if (head.base_this) .this else .name)).bytes;
        if (!head.base_this) self.noteArgumentsReference(name);
        const base: Value = if (!active) .undefined else if (head.base_this)
            (try self.materializeThis()) orelse return error.UnsupportedSyntax
        else if (self.implicitArgumentsName(name))
            try self.implicitArgumentValue()
        else if (self.findBinding(name)) |i|
            try self.bindingValue(i)
        else if (self.declarations.findFunction(name)) |fun|
            .{ .callable = try self.closure(fun, true) }
        else
            (try self.intrinsicPrototypeReference(name, head.members)) orelse return self.raiseNative(.ReferenceError);
        const member_ref = try self.memberAssignmentReference(base, head.members, active, .property_update);
        for (0..head.groups) |_| _ = try self.need(.rparen);
        if (!head.prefix_form) _ = try self.need(head.op);
        if (!active) return .undefined;
        const ref = member_ref orelse return error.InvalidSyntax;
        const old = try self.propertyGet(try ref.resolve(self));
        const numeric = if (old == .object) try self.hostedOrdinaryPrimitive(old, .number) else old;
        if (numeric == .callable) return error.UnsupportedSyntax;
        var before: Value = numeric;
        const after: Value = if (numeric == .bigint) blk: {
            const store = &self.state.bigints;
            break :blk .{ .bigint = try bigint_core.apply(store, if (head.op == .inc) .add else .sub, try store.get(numeric.bigint), bigint_core.one, &self.budget) };
        } else blk: {
            before = .{ .number = try toNumber(numeric) };
            break :blk .{ .number = if (head.op == .inc) before.number + 1 else before.number - 1 };
        };
        // Chromium re-coerces a computed object key at Put after numeric
        // conversion. Do not re-evaluate the base or key expression.
        try self.propertySet(try ref.resolve(self), after);
        return if (head.prefix_form) after else before;
    }

    fn update(self: *Parser, name: []const u8, op: Kind, prefix_form: bool, active: bool) Error!Value {
        if (self.tokens.strict and strictFunctionNameForbidden(name)) return error.InvalidSyntax;
        self.noteArgumentsReference(name);
        if (!active) return .undefined;
        const implicit_args = self.implicitArgumentsName(name);
        const i: ?usize = if (implicit_args) null else self.findBinding(name);
        const before_value = if (implicit_args) try self.implicitArgumentValue() else try self.bindingValue(i);
        if (i) |index| if (self.state.items[index].immutable) return error.ImmutableBinding;
        if (before_value == .callable) return error.UnsupportedSyntax;
        const numeric_source = if (before_value == .object) try self.toPrimitiveValue(before_value, .number) else before_value;
        if (numeric_source == .bigint) {
            const store = &self.state.bigints;
            const result = try bigint_core.apply(store, if (op == .inc) .add else .sub, try store.get(numeric_source.bigint), bigint_core.one, &self.budget);
            const value: Value = .{ .bigint = result };
            if (implicit_args) try self.setImplicitArgumentValue(value) else self.setBinding(i.?, value);
            return if (prefix_form) value else numeric_source;
        }
        const before = try toNumber(numeric_source);
        const after = if (op == .inc) before + 1 else before - 1;
        if (implicit_args) try self.setImplicitArgumentValue(.{ .number = after }) else self.setBinding(i.?, .{ .number = after });
        return .{ .number = if (prefix_form) after else before };
    }

    fn bigIntCallable(op: bigint_intrinsic.Op) Value {
        return .{ .callable = CallableRef.method(bigint_intrinsic.Op, op, CallableRef.bigint_native_base) };
    }

    fn bigIntPrototype(self: *Parser) Error!heap.Ref {
        if (self.state.bigint_prototype) |known| return known;
        const owner = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(owner, .{ .object = try self.prototypeRoot(.ordinary) });
        try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii("constructor"), bigIntCallable(.ctor));
        inline for ([_]bigint_intrinsic.Op{ .toLocaleString, .toString, .valueOf }) |op|
            try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii(op.name()), bigIntCallable(op));
        try self.defineObjectTag(owner, "BigInt");
        self.state.bigint_prototype = owner;
        return owner;
    }

    fn bigIntFunctionOwner(self: *Parser, op: bigint_intrinsic.Op) Error!heap.Ref {
        const slot = &self.state.bigint_functions[@backingInt(op)];
        if (slot.*) |known| return known;
        const owner = try self.nativeFunctionProperties(slot, op.name(), op.arity());
        if (op == .ctor) {
            try self.applyOwnDescriptor(owner, try heap.Key.fromAscii("prototype"), .{ .value = .{ .object = try self.bigIntPrototype() } });
            inline for ([_]bigint_intrinsic.Op{ .asUintN, .asIntN }) |method|
                try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii(method.name()), bigIntCallable(method));
        }
        return owner;
    }

    fn bigIntNumberHint(self: *Parser, value: Value) Error!Value {
        if (value == .object) {
            return self.toPrimitiveValue(value, .number);
        }
        if (value != .callable) return value;
        const hook = try self.ordinaryCallableMember(value.callable, .{ .symbol = @backingInt(SymbolName.toPrimitive) }, false);
        if (hook != .undefined and hook != .null) {
            if (hook != .callable) return self.raiseNative(.TypeError);
            const result = try self.callFunction(hook.callable, &.{.{ .string = try String.init("number") }}, value);
            if (result == .object or result == .callable) return self.raiseNative(.TypeError);
            return result;
        }
        for ([_][]const u8{ "valueOf", "toString" }) |member| {
            const method = try self.ordinaryCallableMember(value.callable, try heap.Key.fromAscii(member), false);
            if (method != .callable) continue;
            const result = try self.callFunction(method.callable, &.{}, value);
            if (result != .object and result != .callable) return result;
        }
        return self.raiseNative(.TypeError);
    }

    fn bigIntPrimitiveNumber(self: *Parser, value: Value) Error!f64 {
        if (value == .bigint or value == .symbol) return self.raiseNativeException(.TypeError);
        return toNumber(value);
    }

    fn bigIntFromPrimitive(self: *Parser, value: Value, allow_number: bool) Error!bigint_core.Ref {
        switch (value) {
            .bigint => |ref| return ref,
            .number => |number| {
                if (!allow_number) return self.raiseNativeException(.TypeError);
                return bigint_core.fromNumber(&self.state.bigints, number) catch |err| return switch (err) {
                    error.BigIntRangeError => self.raiseNativeException(.RangeError),
                    else => |other| other,
                };
            },
            .boolean => |flag| return bigint_core.fromNumber(&self.state.bigints, if (flag) 1 else 0),
            .string => |text| return (try self.stringBigInt(text.slice())) orelse return self.raiseNativeException(.SyntaxError),
            else => return self.raiseNativeException(.TypeError),
        }
    }

    fn bigIntReceiver(self: *Parser, receiver: Value) Error!bigint_core.Ref {
        const value = if (receiver == .object)
            (try self.state.objects.boxedPrimitive(receiver.object)) orelse return self.raiseNativeException(.TypeError)
        else
            receiver;
        return if (value == .bigint) value.bigint else self.raiseNativeException(.TypeError);
    }

    noinline fn bigIntInvoke(self: *Parser, op: bigint_intrinsic.Op, receiver: Value, args: []const Value) Error!Value {
        if (self.parser_dom_syntax) return error.HostRejected;
        const first: Value = if (args.len > 0) args[0] else .undefined;
        switch (op) {
            .ctor => return .{ .bigint = try self.bigIntFromPrimitive(try self.bigIntNumberHint(first), true) },
            .asIntN, .asUintN => {
                // ToIndex precedes ToBigInt, even when wrapping at width zero.
                // The second conversion is not invoked on a first-step error.
                const width = bigint_intrinsic.index(try self.bigIntPrimitiveNumber(try self.bigIntNumberHint(first))) orelse
                    return self.raiseNative(.RangeError);
                const second: Value = if (args.len > 1) args[1] else .undefined;
                const ref = try self.bigIntFromPrimitive(try self.bigIntNumberHint(second), false);
                return .{ .bigint = try bigint_core.wrap(&self.state.bigints, try self.state.bigints.get(ref), width, op == .asIntN, &self.budget) };
            },
            .valueOf => return .{ .bigint = try self.bigIntReceiver(receiver) },
            .toString => {
                const ref = try self.bigIntReceiver(receiver);
                const base: u8 = if (first == .undefined) 10 else bigint_intrinsic.radix(
                    try self.bigIntPrimitiveNumber(try self.bigIntNumberHint(first)),
                ) orelse return self.raiseNative(.RangeError);
                var bytes: [bigint_core.max_bits + 2]u8 = undefined;
                return .{ .string = try String.init(try bigint_core.formatRadix(try self.state.bigints.get(ref), base, &bytes, &self.budget)) };
            },
            .toLocaleString => {
                _ = try self.bigIntReceiver(receiver);
                return error.UnsupportedSyntax; // Intl/locale formatting has no implementation in this VM.
            },
        }
    }

    fn literalBigInt(self: *Parser, bytes: []const u8) Error!bigint_core.Ref {
        const digits = bytes[0 .. bytes.len - 1];
        if (digits.len >= 2 and digits[0] == '0') {
            if (radixBits(digits[1])) |bits|
                return bigint_core.parse(&self.state.bigints, @as(u8, 1) << bits, digits[2..], false, &self.budget);
        }
        return bigint_core.parse(&self.state.bigints, 10, digits, false, &self.budget);
    }

    fn stringBigInt(self: *Parser, input: []const u8) Error!?bigint_core.Ref {
        var digits = trimNumber(input);
        if (digits.len == 0) return try bigint_core.parse(&self.state.bigints, 10, "0", false, &self.budget);
        const signed = digits[0] == '-' or digits[0] == '+';
        const negative = digits[0] == '-';
        if (signed) digits = digits[1..];
        var base: u8 = 10;
        if (!signed and digits.len >= 2 and digits[0] == '0') {
            if (radixBits(digits[1])) |bits| {
                base = @as(u8, 1) << bits;
                digits = digits[2..];
            }
        }
        if (digits.len == 0) return null;
        for (digits) |c| if (digitForRadix(c, base) == null) return null;
        return try bigint_core.parse(&self.state.bigints, base, digits, negative, &self.budget);
    }

    const BoxConstructor = enum { Number, Boolean, String, Object };
    const BoxMethod = enum { valueOf, toString };

    const BoxedValueOf = enum {
        Number,
        Boolean,
        String,

        fn constructor(op: BoxedValueOf) BoxConstructor {
            return switch (op) {
                .Number => .Number,
                .Boolean => .Boolean,
                .String => .String,
            };
        }
    };

    fn symbolIntrinsic(op: SymbolOp) Value {
        return .{ .callable = CallableRef.method(SymbolOp, op, CallableRef.symbol_native_base) };
    }

    fn symbolDescription(self: *const Parser, id: u16) Error!?String {
        if (std.enums.fromInt(SymbolName, id)) |known| return try String.init(known.text());
        if (id < first_dynamic_symbol or id - first_dynamic_symbol >= self.state.symbol_count) return error.UnsupportedSyntax;
        return self.state.symbols[id - first_dynamic_symbol].description;
    }

    fn symbolText(self: *Parser, id: u16) Error!String {
        var out = try String.init("Symbol(");
        if (try self.symbolDescription(id)) |description| try out.append(description.slice());
        try out.append(")");
        return out;
    }

    fn symbolReceiver(self: *Parser, value: Value) Error!u16 {
        const primitive = if (value == .object)
            (try self.state.objects.boxedPrimitive(value.object)) orelse .undefined
        else
            value;
        if (primitive != .symbol) return self.raiseNativeException(.TypeError);
        return primitive.symbol;
    }

    fn symbolCall(self: *Parser, op: SymbolOp, receiver: Value, args: []const Value) Error!Value {
        try self.charge(true);
        const first: Value = if (args.len == 0) .undefined else args[0];
        switch (op) {
            .Symbol, .@"for" => {
                const registered = op == .@"for";
                const description: ?String = if (!registered and first == .undefined) null else try self.jsString(try self.hostedOrdinaryPrimitive(first, .string));
                if (registered) for (self.state.symbols[0..self.state.symbol_count], 0..) |record, i| {
                    try self.charge(true);
                    if (record.registered and std.mem.eql(u8, record.description.?.slice(), description.?.slice()))
                        return .{ .symbol = first_dynamic_symbol + @as(u16, @intCast(i)) };
                };
                if (self.state.symbol_count == max_symbols) return error.SymbolLimit;
                const id = first_dynamic_symbol + self.state.symbol_count;
                self.state.symbols[self.state.symbol_count] = .{ .description = description, .registered = registered };
                self.state.symbol_count += 1;
                return .{ .symbol = id };
            },
            .keyFor => {
                if (first != .symbol) return self.raiseNative(.TypeError);
                const id = first.symbol;
                if (id < first_dynamic_symbol) return .undefined;
                const record = self.state.symbols[id - first_dynamic_symbol];
                return if (record.registered) .{ .string = record.description.? } else .undefined;
            },
            .valueOf, .toPrimitive => return .{ .symbol = try self.symbolReceiver(receiver) },
            .description => return if (try self.symbolDescription(try self.symbolReceiver(receiver))) |text| .{ .string = text } else .undefined,
            .toString => return .{ .string = try self.symbolText(try self.symbolReceiver(receiver)) },
        }
    }

    fn symbolPrototype(self: *Parser) Error!heap.Ref {
        if (self.state.symbol_prototype) |cached| return cached;
        const ref = try self.state.objects.create(.ordinary);
        self.state.symbol_prototype = ref;
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("constructor"), symbolIntrinsic(.Symbol));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("valueOf"), symbolIntrinsic(.valueOf));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("toString"), symbolIntrinsic(.toString));
        try self.applyOwnDescriptor(ref, .{ .symbol = @backingInt(SymbolName.toPrimitive) }, .{
            .value = symbolIntrinsic(.toPrimitive),
            .configurable = true,
        });
        try self.applyOwnDescriptor(ref, .{ .symbol = @backingInt(SymbolName.toStringTag) }, .{
            .value = .{ .string = try String.init("Symbol") },
            .configurable = true,
        });
        try self.applyOwnDescriptor(ref, try heap.Key.fromAscii("description"), .{
            .getter = symbolIntrinsic(.description),
            .configurable = true,
        });
        return ref;
    }

    fn symbolProperties(self: *Parser, op: SymbolOp) Error!heap.Ref {
        const slot = &self.state.symbol_functions[@backingInt(op)];
        const names = [_][]const u8{ "Symbol", "for", "keyFor", "valueOf", "toString", "[Symbol.toPrimitive]", "get description" };
        const argc: f64 = switch (op) {
            .Symbol, .@"for", .keyFor, .toPrimitive => 1,
            else => 0,
        };
        if (slot.*) |cached| return cached;
        const ref = try self.nativeFunctionProperties(slot, names[@backingInt(op)], argc);
        if (op == .Symbol) {
            try self.applyOwnDescriptor(ref, try heap.Key.fromAscii("prototype"), .{ .value = .{ .object = try self.symbolPrototype() } });
            try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("for"), symbolIntrinsic(.@"for"));
            try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("keyFor"), symbolIntrinsic(.keyFor));
            inline for (@typeInfo(SymbolName).@"enum".field_names) |name| {
                try self.applyOwnDescriptor(ref, try heap.Key.fromAscii(name), .{
                    .value = .{ .symbol = @backingInt(@field(SymbolName, name)) },
                });
            }
        }
        return ref;
    }

    fn boxedValueMethod(self: *Parser, ref: heap.Ref) Error!Value {
        const primitive = (try self.state.objects.boxedPrimitive(ref)) orelse return error.UnsupportedSyntax;
        const op: BoxedValueOf = switch (primitive) {
            .number => .Number,
            .boolean => .Boolean,
            .string => .String,
            else => return error.UnsupportedSyntax,
        };
        return .{ .callable = CallableRef.method(BoxedValueOf, op, CallableRef.boxed_value_native_base) };
    }
    const CoercionHint = enum { default, number, string };

    fn boxedConstructor(name: []const u8) ?BoxConstructor {
        return std.meta.stringToEnum(BoxConstructor, name);
    }

    noinline fn instanceOfWithConstructor(self: *Parser, candidate: Value, constructor_value: Value) Error!Value {
        try self.checkStack();
        if (constructor_value == .object) {
            // A non-callable object can still provide the operator's real
            // Symbol method, even for a primitive left operand.
            const method = try self.propertyGet(.{
                .object = constructor_value.object,
                .key = .{ .symbol = @backingInt(SymbolName.hasInstance) },
            });
            if (method != .callable) return self.raiseNative(.TypeError);
            return .{ .boolean = (try self.callFunction(method.callable, &.{candidate}, constructor_value)).truthy() };
        }
        if (constructor_value != .callable) return self.raiseNative(.TypeError);
        // An untouched Symbol method stays virtual. This avoids forcing a
        // prototype owner into every existing default instanceof path.
        if (self.state.function_owners[@backingInt(FunctionOp.proto)] != null or self.state.symbol_prototype != null) {
            const method = try self.ordinaryCallableMember(constructor_value.callable, .{ .symbol = @backingInt(SymbolName.hasInstance) }, false);
            if (method != .undefined and method != .null and
                !(method == .callable and method.callable.methodAs(FunctionOp, CallableRef.function_native_base) == .has_instance))
            {
                if (method != .callable) return self.raiseNative(.TypeError);
                return .{ .boolean = (try self.callFunction(method.callable, &.{candidate}, constructor_value)).truthy() };
            }
        }
        return self.ordinaryHasInstance(constructor_value, candidate);
    }

    noinline fn ordinaryHasInstance(self: *Parser, constructor_value: Value, candidate: Value) Error!Value {
        try self.checkStack();
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        if (constructor_value != .callable) return .{ .boolean = false };
        if (isBoundFunction(constructor_value.callable)) {
            try self.charge(true);
            const record = try self.boundFunction(constructor_value.callable);
            return self.instanceOfWithConstructor(candidate, .{ .callable = record.target });
        }
        if (candidate != .object and candidate != .callable) return .{ .boolean = false };
        const prototype = try self.functionPrototypeValue(constructor_value.callable);
        if (prototype != .object and prototype != .callable) return self.raiseNative(.TypeError);
        if (candidate == .object) {
            // A callable parent edge has no representation in the ordinary
            // object store yet. Do not substitute its descriptor owner.
            if (prototype == .callable) return error.UnsupportedSyntax;
            return self.objectIntrinsic(.isPrototypeOf, prototype, &.{candidate});
        }
        var next: ?CallableRef = candidate.callable;
        for (0..max_call_depth) |_| {
            const current = next orelse break;
            try self.charge(true);
            next = try self.callableParent(current);
            if (next) |parent| {
                if (prototype == .callable and std.meta.eql(prototype.callable, parent)) return .{ .boolean = true };
            }
        } else return error.DepthLimit;
        return .{ .boolean = prototype == .object and prototype.object.identity(try self.prototypeRoot(.ordinary)) };
    }

    fn intrinsicInstanceOf(self: *Parser, candidate: Value, active: bool) Error!Value {
        // The right operand must be an identifier in the bounded grammar.
        // User functions walk their live prototype; Symbol.hasInstance and
        // arbitrary callable expressions are not supported.
        const known = try self.need(.name);
        const constructor_kind = boxedConstructor(known.bytes);
        const error_class = std.meta.stringToEnum(heap.ErrorClass, known.bytes);
        const array = std.mem.eql(u8, known.bytes, "Array");
        const collection = std.meta.stringToEnum(CollectionKind, known.bytes);
        if (self.tok.kind == .dot or self.tok.kind == .lbracket or self.tok.kind == .lparen or
            self.tok.kind == .inc or self.tok.kind == .dec or precedence(self.tok.kind) > precedence(.instanceof))
            return error.UnsupportedSyntax;
        if (!active) return .undefined;
        const bound: ?Value = if (self.findBinding(known.bytes)) |binding|
            try self.bindingValue(binding)
        else if (self.declarations.findFunction(known.bytes)) |fun|
            .{ .callable = try self.closure(fun, true) }
        else
            null;
        if (bound) |target| return self.instanceOfWithConstructor(candidate, target);
        if (byteGlobal(known.bytes)) |op| return self.instanceOfWithConstructor(candidate, op.callable());
        if (std.mem.eql(u8, known.bytes, "Date")) return self.instanceOfWithConstructor(candidate, dateCallable(.Date));
        if (self.regexp_syntax and std.mem.eql(u8, known.bytes, "RegExp"))
            return self.instanceOfWithConstructor(candidate, regexpCallable(.ctor));
        if (std.mem.eql(u8, known.bytes, "Function") and !self.parser_dom_syntax)
            return .{ .boolean = candidate == .callable and candidate.callable.methodAs(FunctionOp, CallableRef.function_native_base) != .proto };
        if (std.mem.eql(u8, known.bytes, "Symbol")) {
            if (candidate != .object) return .{ .boolean = false };
            return self.objectIntrinsic(.isPrototypeOf, .{ .object = try self.symbolPrototype() }, &.{candidate});
        }
        if (std.mem.eql(u8, known.bytes, "DisposableStack")) {
            if (candidate != .object) return .{ .boolean = false };
            return self.objectIntrinsic(.isPrototypeOf, .{ .object = try self.disposalPrototype() }, &.{candidate});
        }
        if (constructor_kind == null and error_class == null and !array and collection == null) return error.UnsupportedSyntax;
        if (collection) |kind| {
            if (candidate != .object) return .{ .boolean = false };
            return self.objectIntrinsic(.isPrototypeOf, .{ .object = try self.collectionPrototype(kind) }, &.{candidate});
        }
        if (error_class) |class| {
            if (class == .Test262Error and !self.hasTest262Errors()) return error.MissingBinding;
            if (candidate != .object) return .{ .boolean = false };
            const custom_error_edge = (try self.state.objects.errorClass(candidate.object)) != null and
                (try self.state.objects.prototype(candidate.object)) != .standard;
            if (class != .Test262Error and (self.errorRealmObserved() or custom_error_edge)) {
                const prototype = try self.errorPrototype(class);
                return self.objectIntrinsic(.isPrototypeOf, .{ .object = prototype }, &.{candidate});
            }
            const brand = try self.state.objects.errorClass(candidate.object) orelse return .{ .boolean = false };
            return .{ .boolean = brand == class or (class == .Error and brand != .Test262Error) };
        }
        if (array) {
            if (candidate != .object) return .{ .boolean = false };
            const root: Value = .{ .object = try self.prototypeRoot(.array) };
            return self.objectIntrinsic(.isPrototypeOf, root, &.{candidate});
        }
        const builtin_kind = constructor_kind orelse unreachable;
        if (candidate == .callable) return .{ .boolean = builtin_kind == .Object };
        if (candidate != .object) return .{ .boolean = false };
        if (builtin_kind == .Object) {
            if (self.state.object_prototype) |root|
                return self.objectIntrinsic(.isPrototypeOf, .{ .object = root }, &.{candidate});
            return .{ .boolean = (try self.actualPrototypeRoots(candidate.object)).object };
        }
        if (builtin_kind == .Number or builtin_kind == .Boolean) {
            const primitive: Value = if (builtin_kind == .Number) .{ .number = 0 } else .{ .boolean = false };
            // Use the default brand only while the object and constructor
            // still have their unobservable default prototype edges.
            if (self.observedWrapperPrototype(primitive) != null or self.state.function_owners[@backingInt(FunctionOp.proto)] != null or
                (try self.state.objects.prototype(candidate.object)) != .standard)
                return self.instanceOfWithConstructor(candidate, staticCallable(if (builtin_kind == .Number) .Number else .Boolean));
        }
        const primitive = try self.state.objects.boxedPrimitive(candidate.object) orelse return .{ .boolean = false };
        return .{ .boolean = boxReceiverMatches(builtin_kind, primitive) };
    }

    fn boxReceiverMatches(kind: BoxConstructor, value: Value) bool {
        return switch (kind) {
            .Number => value == .number,
            .Boolean => value == .boolean,
            .String => value == .string,
            .Object => value == .object,
        };
    }

    fn raiseNativeException(self: *Parser, class: heap.ErrorClass) Error {
        self.thrown = self.makeError(class, &.{}) catch |err| return err;
        return error.ScriptThrow;
    }

    fn raiseNative(self: *Parser, class: heap.ErrorClass) Error!Value {
        self.thrown = try self.makeError(class, &.{});
        return error.ScriptThrow;
    }

    /// Whether a wrapper's inherited methods must be read from the heap rather
    /// than assumed to be the untouched intrinsics.
    fn hasLiveWrapperPrototype(self: *const Parser, ref: heap.Ref, primitive: Value) Error!bool {
        return self.observedWrapperPrototype(primitive) != null or
            (try self.state.objects.prototype(ref)) != .standard;
    }

    fn usesLiveWrapperLookup(self: *const Parser, ref: heap.Ref, primitive: Value) Error!bool {
        if (primitive != .number and primitive != .boolean and primitive != .string) return false;
        return try self.hasLiveWrapperPrototype(ref, primitive) or
            (try self.state.objects.has(ref, try heap.Key.fromAscii("toString"))) or
            (try self.state.objects.has(ref, try heap.Key.fromAscii("valueOf")));
    }

    fn boxedCoercion(self: *Parser, object: Value, hint: CoercionHint) Error!Value {
        if (try self.state.objects.boxedPrimitive(object.object) == null) return error.UnsupportedSyntax;
        const coerced = try self.toPrimitiveValue(object, hint);
        return if (hint == .string) .{ .string = try self.jsString(coerced) } else coerced;
    }

    /// The only ToPrimitive route for boxed primitives. Symbol.toPrimitive is
    /// read exactly once, before the wrapper's methods are inspected, because
    /// its getter may install a method or replace the prototype.
    fn toPrimitiveValue(self: *Parser, value: Value, hint: CoercionHint) Error!Value {
        try self.checkStack();
        if (value != .object) return value;
        if (try self.symbolPrimitiveOverride(value, @tagName(hint))) |coerced| return coerced;
        if (try self.state.objects.boxedPrimitive(value.object)) |primitive| switch (primitive) {
            .number, .boolean, .string => {
                // Default methods stay virtual until something observes them.
                if (!try self.usesLiveWrapperLookup(value.object, primitive))
                    return if (hint == .string) .{ .string = try self.jsString(primitive) } else primitive;
                _ = try self.wrapperPrototype(primitive);
            },
            // BigInt and Symbol wrappers always take the full method lookup.
            else => {},
        };
        return self.ordinaryPrimitiveWithoutSymbol(value, hint);
    }

    fn convertedNumber(self: *Parser, value: Value) Error!f64 {
        const primitive = try self.toPrimitiveValue(value, .number);
        if (primitive == .symbol) return self.raiseNativeException(.TypeError);
        return if (primitive == .bigint)
            (try self.state.bigints.get(primitive.bigint)).toFloat(f64, .nearest_even)[0]
        else
            try toNumber(primitive);
    }

    fn boxPrimitive(self: *Parser, primitive: Value) Error!heap.Ref {
        const box = try self.state.objects.createBox(primitive);
        if (primitive == .symbol) try self.state.objects.setPrototype(box, .{ .object = try self.symbolPrototype() });
        if (primitive == .bigint and !self.parser_dom_syntax)
            try self.state.objects.setPrototype(box, .{ .object = try self.bigIntPrototype() });
        return box;
    }

    fn makeBox(self: *Parser, kind: BoxConstructor, args: []const Value) Error!Value {
        const first: Value = if (args.len == 0) .undefined else args[0];
        const primitive: Value = switch (kind) {
            .Number => .{ .number = if (args.len == 0) 0 else try self.convertedNumber(first) },
            .Boolean => .{ .boolean = first.truthy() },
            .String => .{ .string = if (args.len == 0) .{} else try self.jsString(first) },
            .Object => switch (first) {
                .undefined, .null => return .{ .object = try self.state.objects.create(.ordinary) },
                .object, .callable => return first,
                .number, .string, .boolean, .bigint, .symbol => first,
            },
        };
        return .{ .object = try self.boxPrimitive(primitive) };
    }

    fn boxedStringOwn(self: *Parser, ref: heap.Ref, key: heap.Key) Error!bool {
        const boxed = try self.state.objects.boxedPrimitive(ref) orelse return false;
        if (boxed != .string) return false;
        return switch (key) {
            .index => |index| index < (string_units.length(boxed.string.slice()) catch return error.InvalidString),
            .name => key.isLength(),
            .symbol => false,
        };
    }

    fn primitiveBoxMethod(self: *Parser, constructor_kind: BoxConstructor, receiver: Value, method: BoxMethod, args: []const Value) Error!Value {
        const primitive = if (receiver == .object)
            (try self.state.objects.boxedPrimitive(receiver.object)) orelse return self.raiseNative(.TypeError)
        else
            receiver;
        if (!boxReceiverMatches(constructor_kind, primitive)) return self.raiseNative(.TypeError);
        if (method == .valueOf) return primitive;
        if (primitive != .number or args.len == 0 or args[0] == .undefined)
            return .{ .string = try toString(primitive) };
        const radix_primitive = try self.mathArgumentPrimitive(args[0]);
        if (radix_primitive == .bigint) return self.raiseNative(.TypeError);
        if (radix_primitive == .callable) return error.UnsupportedSyntax;
        const raw_radix = try toNumber(radix_primitive);
        const radix = if (std.math.isNan(raw_radix)) 0 else @trunc(raw_radix);
        if (radix < 2 or radix > 36 or !std.math.isFinite(radix)) return self.raiseNative(.RangeError);
        return .{ .string = try finiteNumberRadix(primitive.number, @intFromFloat(radix)) };
    }

    /// ToPrimitive with number hint for the existing ordinary data-property
    /// heap. Own callable conversions use the real receiver and can throw.
    /// Prototype mutation and Symbols remain outside the heap's scope.
    fn decimalDigitsPrimitive(self: *Parser, value: Value) Error!Value {
        if (value != .object) return value;
        const ref = value.object;
        const objects = &self.state.objects;
        if (try objects.boxedPrimitive(ref) != null) return self.toPrimitiveValue(value, .number);
        const methods = [_][]const u8{ "valueOf", "toString" };
        for (methods, 0..) |name, index| {
            if (try objects.get(ref, try heap.Key.fromAscii(name))) |own| {
                if (own != .callable) continue;
                const converted = try self.callFunction(own.callable, &.{}, value);
                if (converted != .object and converted != .callable) return converted;
                continue;
            }
            if (index == 0) continue;
            if (try objects.kind(ref) == .array) return self.arrayMember(ref, .toString, &.{});
            if (try objects.errorClass(ref) != null) return error.UnsupportedSyntax;
            return .{ .string = try String.init("[object Object]") };
        }
        return self.raiseNative(.TypeError);
    }

    fn numberDecimalMethod(self: *Parser, receiver: Value, method: number_decimal.Mode, args: []const Value) Error!Value {
        const primitive = if (receiver == .object)
            (try self.state.objects.boxedPrimitive(receiver.object)) orelse return self.raiseNative(.TypeError)
        else
            receiver;
        if (primitive != .number) return self.raiseNative(.TypeError);
        const x = primitive.number;
        const first: Value = if (args.len == 0) .undefined else args[0];
        if (method == .toPrecision and first == .undefined) return .{ .string = try toString(primitive) };
        const digits = try self.decimalDigitsPrimitive(first);
        if (digits == .bigint) return self.raiseNative(.TypeError);
        if (digits == .callable) return error.UnsupportedSyntax;
        const raw = try toNumber(digits);
        const integer = if (std.math.isNan(raw)) 0 else @trunc(raw);
        if (method != .toFixed and !std.math.isFinite(x)) return .{ .string = try toString(primitive) };
        const minimum: f64 = if (method == .toPrecision) 1 else 0;
        if (integer < minimum or integer > 100) return self.raiseNative(.RangeError);
        if (!std.math.isFinite(x) or (method == .toFixed and @abs(x) >= 1e21))
            return .{ .string = try toString(primitive) };
        const precision: ?u8 = if (method == .toExponential and first == .undefined) null else @intFromFloat(integer);
        var rendered: String = .{};
        const written = number_decimal.format(&rendered.buf, x, method, precision) catch return error.StringLimit;
        rendered.len = @intCast(written.len);
        return .{ .string = rendered };
    }

    fn constructor(self: *Parser, active: bool) Error!Value {
        if (self.tok.kind == .class or self.tok.kind == .lparen) {
            const is_class_expression = self.tok.kind == .class;
            const opening = self.tokenOffset();
            _ = try self.advance();
            const target = if (is_class_expression) try self.classExpression(active, opening) else try self.sequenceExpression(active);
            if (!is_class_expression) _ = try self.need(.rparen);
            var storage: [max_args]Value = undefined;
            const arguments = if (try self.eat(.lparen)) try self.callArgs(&storage, active) else &[_]Value{};
            if (!active) return .undefined;
            if (target != .callable) return self.raiseNative(.TypeError);
            if (nonConstructibleIntrinsic(target.callable)) return self.raiseNative(.TypeError);
            return self.instantiateCallable(target.callable, arguments, target.callable);
        }
        if (self.tok.kind != .name) return error.UnsupportedSyntax;
        const name = (try self.advance()).bytes;
        if (self.tok.kind == .optional_dot) return error.InvalidSyntax;
        const starts_member = self.tok.kind == .dot or self.tok.kind == .lbracket;
        if (starts_member and (!active or self.findBinding(name) != null or self.declarations.findFunction(name) != null or
            std.mem.eql(u8, name, "Array") or std.mem.eql(u8, name, "Object") or std.mem.eql(u8, name, "Map") or std.mem.eql(u8, name, "Set") or std.mem.eql(u8, name, "String") or std.mem.eql(u8, name, "Number") or std.mem.eql(u8, name, "Boolean") or
            std.mem.eql(u8, name, "Date") or std.mem.eql(u8, name, "Iterator") or std.mem.eql(u8, name, "DisposableStack") or
            std.mem.eql(u8, name, "Reflect") or (!self.parser_dom_syntax and std.mem.eql(u8, name, "BigInt")) or
            (self.regexp_syntax and std.mem.eql(u8, name, "RegExp"))))
        {
            return self.constructMember(name, active);
        }
        if (try self.nativeConstructorMember(name, active)) |target| {
            if (self.tok.kind == .optional_dot) return error.InvalidSyntax;
            if (self.tok.kind == .dot or self.tok.kind == .lbracket) return error.UnsupportedSyntax;
            var storage: [max_args]Value = undefined;
            const arguments = if (try self.eat(.lparen)) try self.callArgs(&storage, active) else &[_]Value{};
            if (!active) return .undefined;
            if (target != .callable or nonConstructibleIntrinsic(target.callable)) return self.raiseNative(.TypeError);
            return self.instantiateCallable(target.callable, arguments, target.callable);
        }
        const is_array = std.mem.eql(u8, name, "Array");
        const class = std.meta.stringToEnum(heap.ErrorClass, name);
        const box_kind = boxedConstructor(name);
        const collection = std.meta.stringToEnum(CollectionKind, name);
        if (!active and self.tok.kind == .dot) {
            while (self.tok.kind == .dot) _ = try self.nextPropertyKey(false);
        }
        if (self.tok.kind == .dot or self.tok.kind == .lbracket) return error.UnsupportedSyntax;
        const bound: ?Value = if (active) blk: {
            if (self.findBinding(name)) |i| break :blk try self.bindingValue(i);
            if (self.declarations.findFunction(name)) |fun| break :blk .{ .callable = try self.closure(fun, true) };
            break :blk null;
        } else null;
        if (active and bound == null) {
            if (class == .Test262Error and !self.hasTest262Errors()) return error.MissingBinding;
        }
        var storage: [max_args]Value = undefined;
        const args = if (try self.eat(.lparen)) try self.callArgs(&storage, active) else &[_]Value{};
        if (!active) return .undefined;
        if (bound == null and (std.mem.eql(u8, name, "Symbol") or std.mem.eql(u8, name, "Reflect"))) return self.raiseNative(.TypeError);
        if (bound) |target| {
            if (target != .callable) return self.raiseNative(.TypeError);
            if (nonConstructibleIntrinsic(target.callable)) return self.raiseNative(.TypeError);
            return self.instantiateCallable(target.callable, args, target.callable);
        }
        if (byteGlobal(name)) |op| return self.constructByteObject(op, op.callable().callable, args, op.callable().callable);
        if (std.mem.eql(u8, name, "Date")) {
            const date = dateCallable(.Date).callable;
            return self.constructDate(date, args, date);
        }
        if (self.regexp_syntax and std.mem.eql(u8, name, "RegExp"))
            return self.callFunction(regexpCallable(.ctor).callable, args, .undefined);
        if (std.mem.eql(u8, name, "DisposableStack")) return self.makeDisposableStack();
        if (std.mem.eql(u8, name, "Iterator")) return self.raiseNative(.TypeError); // Abstract base constructor.
        if (std.meta.stringToEnum(uri.Operation, name) != null) return self.raiseNative(.TypeError);
        if (class == null and box_kind == null and !is_array and collection == null) return error.UnsupportedSyntax;
        if (collection) |kind| return self.makeCollection(kind, args);
        if (is_array) return self.makeArray(args, true);
        if (box_kind) |kind| return self.makeBox(kind, args);
        return self.makeError(class.?, args);
    }

    /// A bounded MemberExpression base: ordinary identifier bindings and the
    /// two materialized native constructors. Resolve keys/accessors left to
    /// right, then evaluate arguments, then check IsConstructor.
    fn constructMember(self: *Parser, name: []const u8, active: bool) Error!Value {
        var target: Value = if (active) blk: {
            if (self.findBinding(name)) |i| break :blk try self.bindingValue(i);
            if (self.declarations.findFunction(name)) |fun| break :blk .{ .callable = try self.closure(fun, true) };
            if (std.mem.eql(u8, name, "Array")) break :blk intrinsicObject(.Array);
            if (std.mem.eql(u8, name, "Object")) break :blk intrinsicObject(.Object);
            if (std.mem.eql(u8, name, "Map")) break :blk collectionIntrinsic(.Map);
            if (std.mem.eql(u8, name, "Set")) break :blk collectionIntrinsic(.Set);
            if (std.mem.eql(u8, name, "String")) break :blk staticCallable(.String);
            if (std.mem.eql(u8, name, "Number")) break :blk staticCallable(.Number);
            if (std.mem.eql(u8, name, "Boolean")) break :blk staticCallable(.Boolean);
            if (std.mem.eql(u8, name, "Date")) break :blk dateCallable(.Date);
            if (std.mem.eql(u8, name, "Reflect")) break :blk try self.reflectNamespace();
            if (!self.parser_dom_syntax and std.mem.eql(u8, name, "BigInt")) break :blk bigIntCallable(.ctor);
            if (self.regexp_syntax and std.mem.eql(u8, name, "RegExp")) break :blk regexpCallable(.ctor);
            if (std.mem.eql(u8, name, "Iterator")) break :blk iteratorCallable(.ctor);
            if (std.mem.eql(u8, name, "DisposableStack")) break :blk disposalCallable(.ctor);
            return error.UnsupportedSyntax;
        } else .undefined;
        while (self.tok.kind == .dot or self.tok.kind == .lbracket) {
            const member = try self.nextPropertyKey(active);
            if (!active) continue;
            if (target == .undefined or target == .null) return self.raiseNative(.TypeError);
            if (target == .callable and (wrapperConstructorOp(target.callable) != null or
                target.callable.methodAs(date_time.Operation, CallableRef.date_native_base) == .Date or
                target.callable.methodAs(RegExpOp, CallableRef.regexp_native_base) != null or
                target.callable.methodAs(bigint_intrinsic.Op, CallableRef.bigint_native_base) != null))
            {
                target = try self.ordinaryCallableMember(target.callable, member, true);
                continue;
            }
            const owner = try self.ordinaryDescriptorTarget(try self.makeBox(.Object, &.{target}));
            target = try self.propertyGet(.{ .object = owner, .key = member, .primitive_receiver = if (target != .object) target else null });
        }
        if (self.tok.kind == .optional_dot) return error.InvalidSyntax;
        var storage: [max_args]Value = undefined;
        const args = if (try self.eat(.lparen)) try self.callArgs(&storage, active) else &[_]Value{};
        if (!active) return .undefined;
        if (target != .callable or nonConstructibleIntrinsic(target.callable)) return self.raiseNative(.TypeError);
        if (target.callable.methodAs(ObjectIntrinsic, CallableRef.object_native_base)) |ctor| switch (ctor) {
            .Object => return self.makeBox(.Object, args),
            .Array => return self.makeArray(args, true),
            else => unreachable,
        };
        if (target.callable.methodAs(CollectionOp, CallableRef.collection_native_base)) |op|
            if (op.constructorKind()) |kind| return self.makeCollection(kind, args);
        if (target.callable.methodAs(StaticBuiltin, CallableRef.static_native_base) == .String)
            return self.makeBox(.String, args);
        return self.instantiateCallable(target.callable, args, target.callable);
    }

    fn collectionIntrinsic(op: CollectionOp) Value {
        return .{ .callable = CallableRef.method(CollectionOp, op, CallableRef.collection_native_base) };
    }

    fn collectionPrototype(self: *Parser, kind: CollectionKind) Error!heap.Ref {
        const index = @backingInt(kind);
        if (self.state.collection_prototypes[index]) |ref| return ref;
        const parent = try self.prototypeRoot(.ordinary);
        const ref = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(ref, .{ .object = parent });
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("constructor"), collectionIntrinsic(kind.constructor()));
        const Method = struct { []const u8, CollectionOp };
        const methods: []const Method = switch (kind) {
            .Map => &.{
                .{ "get", .mapGet },         .{ "set", .mapSet },                 .{ "has", .mapHas },                                 .{ "delete", .mapDelete },
                .{ "clear", .mapClear },     .{ "forEach", .mapForEach },         .{ "keys", .mapKeys },                               .{ "values", .mapValues },
                .{ "entries", .mapEntries }, .{ "getOrInsert", .mapGetOrInsert }, .{ "getOrInsertComputed", .mapGetOrInsertComputed },
            },
            .Set => &.{
                .{ "add", .setAdd },                 .{ "has", .setHas },           .{ "delete", .setDelete },         .{ "clear", .setClear },                             .{ "forEach", .setForEach },
                .{ "keys", .setValues },             .{ "values", .setValues },     .{ "entries", .setEntries },       .{ "difference", .setDifference },                   .{ "intersection", .setIntersection },
                .{ "isDisjointFrom", .setDisjoint }, .{ "isSubsetOf", .setSubset }, .{ "isSupersetOf", .setSuperset }, .{ "symmetricDifference", .setSymmetricDifference }, .{ "union", .setUnion },
            },
            .WeakMap => &.{
                .{ "get", .weakGet },                 .{ "set", .weakSet },                                 .{ "has", .weakMapHas }, .{ "delete", .weakMapDelete },
                .{ "getOrInsert", .weakGetOrInsert }, .{ "getOrInsertComputed", .weakGetOrInsertComputed },
            },
            .WeakSet => &.{ .{ "add", .weakAdd }, .{ "has", .weakSetHas }, .{ "delete", .weakSetDelete } },
        };
        try self.defineObjectTag(ref, @tagName(kind));

        for (methods) |method|
            try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii(method[0]), collectionIntrinsic(method[1]));
        if (!kind.weak())
            try self.state.objects.seedIntrinsic(ref, .{ .symbol = @backingInt(SymbolName.iterator) }, collectionIntrinsic(if (kind == .Map) .mapEntries else .setValues));
        self.state.collection_prototypes[index] = ref;
        return ref;
    }

    fn collectionSame(self: *Parser, a: Value, b: Value) Error!bool {
        if (a == .number and b == .number)
            return a.number == b.number or (std.math.isNan(a.number) and std.math.isNan(b.number));
        return (View{ .store = &self.state.bigints }).same(a, b);
    }

    fn collectionFind(self: *Parser, owner: heap.Ref, key: Value) Error!?usize {
        for (self.state.collection_entries, 0..) |slot, i| {
            if (slot) |entry| if (entry.owner.identity(owner)) {
                try self.charge(true);
                if (try self.collectionSame(entry.key, key)) return i;
            };
        }
        return null;
    }

    fn collectionInsert(self: *Parser, owner: heap.Ref, key: Value, value: Value) Error!void {
        if (try self.collectionFind(owner, key)) |found| {
            self.state.collection_entries[found].?.value = value;
            return;
        }
        for (&self.state.collection_entries) |*slot| {
            if (slot.* != null) continue;
            if (self.state.collection_serial == std.math.maxInt(u64)) return error.ObjectLimit;
            self.state.collection_serial += 1;
            slot.* = .{ .owner = owner, .serial = self.state.collection_serial, .key = if (key == .number and key.number == 0) .{ .number = 0 } else key, .value = value };
            self.state.collections[owner.slot].?.len += 1;
            return;
        }
        return error.ObjectLimit;
    }

    fn makeCollection(self: *Parser, kind: CollectionKind, args: []const Value) Error!Value {
        return self.makeCollectionWithPrototype(kind, args, null);
    }

    fn makeCollectionWithPrototype(self: *Parser, kind: CollectionKind, args: []const Value, derived: ?heap.Ref) Error!Value {
        const prototype = derived orelse try self.collectionPrototype(kind);
        const instance = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(instance, .{ .object = prototype });
        self.state.collections[instance.slot] = .{ .brand = kind };
        const receiver: Value = .{ .object = instance };
        const input = if (args.len == 0) .undefined else args[0];
        if (input == .undefined or input == .null) return receiver;
        const adder = try self.propertyGet(.{ .object = instance, .key = try heap.Key.fromAscii(if (kind.pairs()) "set" else "add") });
        if (adder != .callable) return self.raiseNative(.TypeError);
        if ((kind.weak() or derived != null) and input == .object) {
            // Constructor-derived instances may consume a real custom
            // iterator. A present Symbol.iterator is never silently replaced
            // by the default array/enumeration lane.
            const symbol = Property{ .object = input.object, .key = .{ .symbol = @backingInt(SymbolName.iterator) } };
            if (try self.locateProperty(symbol, false) != null) {
                const method = try self.propertyGet(symbol);
                if (method != .callable) return self.raiseNative(.TypeError);
                const iterator = try self.iteratorFromCall(method.callable, input);
                while (try self.setKeysStep(iterator)) |item| {
                    self.collectionConstructorStep(kind, adder.callable, receiver, item) catch |err| {
                        // IteratorClose on a throw retains the original error
                        // even if retrieving or calling return throws.
                        if (err == error.ScriptThrow or err == error.BigIntTypeError or err == error.BigIntRangeError or err == error.SymbolTypeError) {
                            const held = self.thrown;
                            self.setKeysClose(iterator) catch |closing| switch (closing) {
                                error.ScriptThrow, error.BigIntTypeError, error.BigIntRangeError, error.SymbolTypeError => {},
                                else => return closing,
                            };
                            self.thrown = held;
                        }
                        return err;
                    };
                }
                return receiver;
            }
        }
        // Real bounded Array, String, Set and Map built-in iteration.
        var text: String = undefined;
        var walk = try self.makeEnumeration(&input, .values, &text);
        while (try self.nextEnumeration(&walk)) |item| {
            if (kind.weak()) {
                try self.collectionConstructorStep(kind, adder.callable, receiver, item);
            } else if (!kind.pairs()) {
                _ = try self.callFunction(adder.callable, &.{item}, receiver);
            } else {
                if (item != .object) return self.raiseNative(.TypeError);
                const key = try self.propertyGet(.{ .object = item.object, .key = .{ .index = 0 } });
                const value = try self.propertyGet(.{ .object = item.object, .key = .{ .index = 1 } });
                _ = try self.callFunction(adder.callable, &.{ key, value }, receiver);
            }
        }
        return receiver;
    }

    fn collectionConstructorStep(self: *Parser, kind: CollectionKind, adder: CallableRef, receiver: Value, item: Value) Error!void {
        if (!kind.pairs()) {
            _ = try self.callFunction(adder, &.{item}, receiver);
            return;
        }
        const owner = switch (item) {
            .object => item.object,
            .callable => (try self.reflectFunctionProperties(item.callable)) orelse return error.UnsupportedSyntax,
            else => return self.raiseNativeException(.TypeError),
        };
        const key = try self.propertyGet(.{ .object = owner, .key = .{ .index = 0 }, .primitive_receiver = if (item == .callable) item else null });
        const value = try self.propertyGet(.{ .object = owner, .key = .{ .index = 1 }, .primitive_receiver = if (item == .callable) item else null });
        _ = try self.callFunction(adder, &.{ key, value }, receiver);
    }

    fn collectionMetadata(op: CollectionOp) struct { name: []const u8, length: f64 } {
        return .{ .name = switch (op) {
            .Map, .Set, .WeakMap, .WeakSet => @tagName(op),
            .mapGet, .weakGet => "get",
            .mapSet, .weakSet => "set",
            .setAdd, .weakAdd => "add",
            .mapHas, .setHas, .weakMapHas, .weakSetHas => "has",
            .mapDelete, .setDelete, .weakMapDelete, .weakSetDelete => "delete",
            .mapClear, .setClear => "clear",
            .mapForEach, .setForEach => "forEach",
            .setDifference => "difference",
            .setIntersection => "intersection",
            .setDisjoint => "isDisjointFrom",
            .setSubset => "isSubsetOf",
            .setSuperset => "isSupersetOf",
            .setSymmetricDifference => "symmetricDifference",
            .setUnion => "union",
            .mapKeys => "keys",
            .setValues, .mapValues => "values",
            .setEntries, .mapEntries => "entries",
            .mapGetOrInsert, .weakGetOrInsert => "getOrInsert",
            .mapGetOrInsertComputed, .weakGetOrInsertComputed => "getOrInsertComputed",
            .setIteratorNext, .mapIteratorNext => "next",
            .mapGroupBy => "groupBy",
        }, .length = switch (op) {
            .Map, .Set, .WeakMap, .WeakSet, .mapClear, .setClear, .mapKeys, .mapValues, .mapEntries, .setValues, .setEntries, .setIteratorNext, .mapIteratorNext => 0,
            .mapSet, .mapGetOrInsert, .mapGetOrInsertComputed, .mapGroupBy, .weakSet, .weakGetOrInsert, .weakGetOrInsertComputed => 2,
            else => 1,
        } };
    }

    fn collectionNext(self: *Parser, owner: heap.Ref, serial: u64) Error!?CollectionEntry {
        try self.charge(true);
        var next: ?CollectionEntry = null;
        for (self.state.collection_entries) |slot| if (slot) |entry| {
            if (entry.owner.identity(owner) and entry.serial > serial and (next == null or entry.serial < next.?.serial))
                next = entry;
        };
        return next;
    }

    fn makeCollectionIterator(self: *Parser, owner: heap.Ref, kind: CollectionIteration) Error!Value {
        const ref = try self.state.objects.create(.ordinary);
        const brand = self.state.collections[owner.slot].?.brand;
        const index = @backingInt(brand);
        const parent = self.state.collection_iterator_prototypes[index] orelse blk: {
            const proto = try self.state.objects.create(.ordinary);
            try self.state.objects.setPrototype(proto, .{ .object = try self.iteratorPrototype() });
            try self.applyOwnDescriptor(proto, .{ .symbol = @backingInt(SymbolName.toStringTag) }, .{
                .value = .{ .string = try String.init(if (brand == .Map) "Map Iterator" else "Set Iterator") },
                .configurable = true,
            });
            try self.state.objects.seedIntrinsic(proto, try heap.Key.fromAscii("next"), collectionIntrinsic(if (brand == .Set) .setIteratorNext else .mapIteratorNext));
            self.state.collection_iterator_prototypes[index] = proto;
            break :blk proto;
        };
        try self.state.objects.setPrototype(ref, .{ .object = parent });
        self.state.collection_iterators[ref.slot] = .{ .owner = owner, .kind = kind };
        return .{ .object = ref };
    }

    fn collectionIteratorStep(self: *Parser, cursor: *CollectionCursor) Error!?Value {
        if (cursor.finished) return null;
        const next = (try self.collectionNext(cursor.owner, cursor.serial)) orelse {
            cursor.finished = true;
            return null;
        };
        cursor.serial = next.serial;
        return switch (cursor.kind) {
            .key => next.key,
            .value => next.value,
            .map_pair => try self.makeArray(&.{ next.key, next.value }, false),
            .set_pair => try self.makeArray(&.{ next.key, next.key }, false),
        };
    }

    fn collectionNextResult(self: *Parser, brand: CollectionKind, receiver: Value) Error!Value {
        if (receiver != .object) return self.raiseNative(.TypeError);
        const slot = &self.state.collection_iterators[receiver.object.slot];
        if (slot.* == null or self.state.collections[slot.*.?.owner.slot].?.brand != brand) return self.raiseNative(.TypeError);
        const next = try self.collectionIteratorStep(&slot.*.?);
        const result = try self.state.objects.create(.ordinary);
        try self.putOwn(result, try heap.Key.fromAscii("value"), next orelse .undefined);
        try self.putOwn(result, try heap.Key.fromAscii("done"), .{ .boolean = next == null });
        return .{ .object = result };
    }

    const DisposalOp = enum {
        ctor,
        use,
        adopt,
        defer_,
        dispose,
        disposed,
        move,

        fn name(self: DisposalOp) []const u8 {
            return switch (self) {
                .ctor => "DisposableStack",
                .defer_ => "defer",
                .disposed => "get disposed",
                else => @tagName(self),
            };
        }

        fn arity(self: DisposalOp) f64 {
            return switch (self) {
                .use, .defer_ => 1,
                .adopt => 2,
                else => 0,
            };
        }
    };
    const DisposalKind = enum(u8) { use, adopt, defer_ };
    const DisposalCursor = struct {
        entries: ?heap.Ref = null,
        count: u32 = 0,
        disposed: bool = false,
    };

    fn disposalCallable(op: DisposalOp) Value {
        return .{ .callable = CallableRef.method(DisposalOp, op, CallableRef.disposal_native_base) };
    }

    fn disposalPrototype(self: *Parser) Error!heap.Ref {
        if (self.state.disposal_prototype) |known| return known;
        const ref = try self.state.objects.create(.ordinary);
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("constructor"), disposalCallable(.ctor));
        inline for (.{ DisposalOp.adopt, DisposalOp.defer_, DisposalOp.dispose }) |op|
            try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii(op.name()), disposalCallable(op));
        try self.applyOwnDescriptor(ref, try heap.Key.fromAscii("disposed"), .{
            .getter = disposalCallable(.disposed),
            .configurable = true,
        });
        inline for (.{ DisposalOp.move, DisposalOp.use }) |op|
            try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii(op.name()), disposalCallable(op));
        try self.state.objects.seedIntrinsic(ref, .{ .symbol = @backingInt(SymbolName.dispose) }, disposalCallable(.dispose));
        try self.applyOwnDescriptor(ref, .{ .symbol = @backingInt(SymbolName.toStringTag) }, .{
            .value = .{ .string = try String.init("DisposableStack") },
            .configurable = true,
        });
        self.state.disposal_prototype = ref;
        return ref;
    }

    fn makeDisposableStack(self: *Parser) Error!Value {
        return self.makeDisposableStackWithPrototype(null);
    }

    fn makeDisposableStackWithPrototype(self: *Parser, prototype: ?heap.Ref) Error!Value {
        if (self.parser_dom_syntax) return error.UnsupportedSyntax;
        const proto = prototype orelse try self.disposalPrototype();
        const ref = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(ref, .{ .object = proto });
        self.state.disposal_cursors[ref.slot] = .{};
        return .{ .object = ref };
    }

    fn addDisposable(self: *Parser, cursor: *DisposalCursor, kind: DisposalKind, value: Value, callback: Value) Error!void {
        const owner = cursor.entries orelse blk: {
            const ref = try self.state.objects.create(.ordinary);
            cursor.entries = ref;
            break :blk ref;
        };
        // Private ordinary storage uses the existing property budget and
        // BigInt remapping rather than introducing another inline Value arena.
        const i = cursor.count * 3;
        try self.state.objects.put(owner, .{ .index = i }, .{ .number = @floatFromInt(@backingInt(kind)) });
        try self.state.objects.put(owner, .{ .index = i + 1 }, value);
        try self.state.objects.put(owner, .{ .index = i + 2 }, callback);
        cursor.count += 1;
    }

    noinline fn drainDisposable(self: *Parser, cursor: *DisposalCursor) Error!Value {
        if (cursor.disposed) return .undefined;
        cursor.disposed = true;
        const owner = cursor.entries orelse return .undefined;
        var count = cursor.count;
        cursor.entries = null;
        cursor.count = 0;
        var thrown: ?Value = null;
        while (count > 0) {
            try self.charge(true);
            count -= 1;
            const i = count * 3;
            const kind_value = (try self.state.objects.get(owner, .{ .index = i })) orelse return error.InvalidPropertyKey;
            const value = (try self.state.objects.get(owner, .{ .index = i + 1 })) orelse return error.InvalidPropertyKey;
            const callback = (try self.state.objects.get(owner, .{ .index = i + 2 })) orelse return error.InvalidPropertyKey;
            const kind: DisposalKind = @fromBackingInt(@intCast(@as(u8, @intFromFloat(kind_value.number))));
            _ = try self.state.objects.delete(owner, .{ .index = i });
            _ = try self.state.objects.delete(owner, .{ .index = i + 1 });
            _ = try self.state.objects.delete(owner, .{ .index = i + 2 });

            const receiver: Value = if (kind == .use) value else .undefined;
            const args: []const Value = if (kind == .adopt) &.{value} else &.{};
            _ = self.callFunction(callback.callable, args, receiver) catch |err| {
                const next = switch (err) {
                    error.ScriptThrow => self.thrown,
                    error.BigIntTypeError, error.SymbolTypeError => try self.makeError(.TypeError, &.{}),
                    error.BigIntRangeError => try self.makeError(.RangeError, &.{}),
                    else => return err,
                };
                thrown = if (thrown) |previous| try self.makeSuppressedError(&.{ next, previous }, null) else next;
                continue;
            };
        }
        if (thrown) |result| {
            self.thrown = result;
            return error.ScriptThrow;
        }
        return .undefined;
    }

    noinline fn disposalIntrinsic(self: *Parser, op: DisposalOp, receiver: Value, args: []const Value) Error!Value {
        if (op == .ctor) return self.raiseNative(.TypeError);
        if (self.parser_dom_syntax) return error.UnsupportedSyntax;
        if (receiver != .object) return self.raiseNative(.TypeError);
        _ = try self.state.objects.kind(receiver.object);
        const slot = &self.state.disposal_cursors[receiver.object.slot];
        if (slot.* == null) return self.raiseNative(.TypeError);
        const cursor = &slot.*.?;
        if (op == .disposed) return .{ .boolean = cursor.disposed };
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        if (op == .dispose) return self.drainDisposable(cursor);
        if (cursor.disposed) return self.raiseNative(.ReferenceError);
        const first: Value = if (args.len > 0) args[0] else .undefined;
        switch (op) {
            .move => {
                const moved = try self.makeDisposableStack();
                self.state.disposal_cursors[moved.object.slot].? = cursor.*;
                cursor.* = .{ .disposed = true };
                return moved;
            },
            .use => {
                if (first == .undefined or first == .null) return first;
                if (first == .callable) return error.UnsupportedSyntax;
                if (first != .object) return self.raiseNative(.TypeError);
                const key: heap.Key = .{ .symbol = @backingInt(SymbolName.dispose) };
                const callback = try self.propertyGet(.{ .object = first.object, .key = key });
                if (callback != .callable) return self.raiseNative(.TypeError);
                // A getter can re-enter dispose/move and replace the selected
                // capability; do not append to a different one by accident.
                if (cursor.disposed) return error.UnsupportedSyntax;
                try self.addDisposable(cursor, .use, first, callback);
                return first;
            },
            .adopt => {
                const callback: Value = if (args.len > 1) args[1] else .undefined;
                if (callback != .callable) return self.raiseNative(.TypeError);
                try self.addDisposable(cursor, .adopt, first, callback);
                return first;
            },
            .defer_ => {
                if (first != .callable) return self.raiseNative(.TypeError);
                try self.addDisposable(cursor, .defer_, .undefined, first);
                return .undefined;
            },
            else => unreachable,
        }
    }

    noinline fn makeSuppressedError(self: *Parser, args: []const Value, prototype: ?heap.Ref) Error!Value {
        if (self.parser_dom_syntax) return error.UnsupportedSyntax;
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        const primary: Value = if (args.len > 0) args[0] else .undefined;
        const previous: Value = if (args.len > 1) args[1] else .undefined;
        const msg: Value = if (args.len > 2) args[2] else .undefined;
        const ref = try self.allocateError(.SuppressedError, prototype);
        if (msg != .undefined) try self.initializeErrorFields(ref, msg, .undefined);
        try self.defineErrorField(ref, "error", primary);
        try self.defineErrorField(ref, "suppressed", previous);
        return .{ .object = ref };
    }

    const IteratorIntrinsic = enum {
        next,
        identity,
        stringNext,
        stringIterator,
        ctor,
        from,
        wrappedNext,
        wrappedReturn,
        map,
        filter,
        take,
        drop,
        toArray,
        reduce,
        forEach,
        some,
        every,
        find,
        helperNext,
        helperReturn,
        join,
        includes,
        concat,
        dispose,
        flatMap,
        zip,
        zipKeyed,
        tagGet,
        tagSet,

        fn name(op: IteratorIntrinsic) []const u8 {
            return switch (op) {
                .next, .stringNext, .wrappedNext, .helperNext => "next",
                .wrappedReturn, .helperReturn => "return",
                .identity, .stringIterator => "[Symbol.iterator]",
                .dispose => "[Symbol.dispose]",
                .tagGet => "get [Symbol.toStringTag]",
                .tagSet => "set [Symbol.toStringTag]",
                .ctor => "Iterator",
                else => @tagName(op),
            };
        }
        fn arity(op: IteratorIntrinsic) f64 {
            return if (op == .from or op == .map or op == .filter or op == .take or op == .drop or op == .some or op == .every or op == .find or op == .forEach or op == .reduce or op == .join or op == .includes or op == .flatMap or op == .zip or op == .zipKeyed or op == .tagSet) 1 else 0;
        }
    };

    fn iteratorCallable(op: IteratorIntrinsic) Value {
        return .{ .callable = CallableRef.method(IteratorIntrinsic, op, CallableRef.iterator_native_base) };
    }

    fn iteratorPrototype(self: *Parser) Error!heap.Ref {
        if (self.state.iterator_prototype) |known| return known;
        const ref = try self.state.objects.create(.ordinary);
        try self.state.objects.seedIntrinsic(ref, .{ .symbol = @backingInt(SymbolName.iterator) }, iteratorCallable(.identity));
        try self.state.objects.seedIntrinsic(ref, .{ .symbol = @backingInt(SymbolName.dispose) }, iteratorCallable(.dispose));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("map"), iteratorCallable(.map));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("filter"), iteratorCallable(.filter));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("flatMap"), iteratorCallable(.flatMap));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("take"), iteratorCallable(.take));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("drop"), iteratorCallable(.drop));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("toArray"), iteratorCallable(.toArray));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("some"), iteratorCallable(.some));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("every"), iteratorCallable(.every));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("find"), iteratorCallable(.find));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("forEach"), iteratorCallable(.forEach));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("reduce"), iteratorCallable(.reduce));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("join"), iteratorCallable(.join));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("includes"), iteratorCallable(.includes));
        try self.applyOwnDescriptor(ref, objectTagKey(), .{
            .getter = iteratorCallable(.tagGet),
            .setter = iteratorCallable(.tagSet),
            .configurable = true,
        });
        self.state.iterator_prototype = ref;
        return ref;
    }

    fn arrayIteratorPrototype(self: *Parser) Error!heap.Ref {
        if (self.state.array_iterator_prototype) |known| return known;
        const proto = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(proto, .{ .object = try self.iteratorPrototype() });
        try self.applyOwnDescriptor(proto, .{ .symbol = @backingInt(SymbolName.toStringTag) }, .{
            .value = .{ .string = try String.init("Array Iterator") },
            .configurable = true,
        });
        try self.state.objects.seedIntrinsic(proto, try heap.Key.fromAscii("next"), iteratorCallable(.next));
        self.state.array_iterator_prototype = proto;
        return proto;
    }

    fn makeArrayIterator(self: *Parser, source: heap.Ref, kind: ArrayIteration) Error!Value {
        const proto = try self.arrayIteratorPrototype();
        const iterator = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(iterator, .{ .object = proto });
        self.state.array_iterators[iterator.slot] = .{ .source = source, .kind = kind };
        return .{ .object = iterator };
    }

    fn arrayLikeIndexKey(index: u64) Error!heap.Key {
        if (array_like_index.exoticIndex(index)) |narrow| return .{ .index = narrow };
        var name: [16]u8 = undefined;
        return heap.Key.fromAscii(std.fmt.bufPrint(&name, "{d}", .{index}) catch unreachable);
    }

    fn arrayIteratorStep(self: *Parser, cursor: *ArrayCursor) Error!?Value {
        const owner = cursor.source orelse return null;
        // Capture the upcoming index before observing the (possibly accessor)
        // length. Advancing before Get(index) preserves effects of a throwing
        // indexed getter, and exhaustion permanently releases the source.
        const index = cursor.index;
        const length: f64 = if (self.uint8View(owner)) |view| @floatFromInt(view.len) else try self.arrayLikeLength(owner);
        if (@as(f64, @floatFromInt(index)) >= length) {
            cursor.source = null;
            return null;
        }
        cursor.index = index + 1;
        const index_value: Value = .{ .number = @floatFromInt(index) };
        if (cursor.kind == .keys) return index_value;
        const value = try self.propertyGet(.{ .object = owner, .key = try arrayLikeIndexKey(index) });
        return if (cursor.kind == .values) value else try self.makeArray(&.{ index_value, value }, false);
    }

    fn wrapperPrototype(self: *Parser, primitive: Value) Error!?heap.Ref {
        const slot = switch (primitive) {
            .number => &self.state.number_prototype,
            .boolean => &self.state.boolean_prototype,
            .string => return try self.stringPrototype(),
            else => return null,
        };
        if (slot.*) |known| return known;
        const branded: Value = if (primitive == .number) .{ .number = 0 } else .{ .boolean = false };
        const root = try self.state.objects.createBox(branded);
        try self.state.objects.setPrototype(root, .{ .object = try self.prototypeRoot(.ordinary) });
        try self.state.objects.seedIntrinsic(root, try heap.Key.fromAscii("constructor"), staticCallable(if (primitive == .number) .Number else .Boolean));
        const methods: []const []const u8 = if (primitive == .number)
            &wrapper_intrinsics.number_prototype_methods
        else
            &wrapper_intrinsics.boolean_prototype_methods;
        for (methods) |name| {
            const method = primitiveCallable(primitive == .number, name) orelse continue;
            try self.state.objects.seedIntrinsic(root, try heap.Key.fromAscii(name), .{ .callable = method });
        }
        slot.* = root;
        return root;
    }

    fn observedWrapperPrototype(self: *const Parser, primitive: Value) ?heap.Ref {
        return switch (primitive) {
            .number => self.state.number_prototype,
            .boolean => self.state.boolean_prototype,
            .string => self.state.string_prototype,
            else => null,
        };
    }

    fn ensureNumberConstructor(self: *Parser, owner: heap.Ref) Error!void {
        inline for (wrapper_intrinsics.number_static_methods) |name|
            try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii(name), staticCallable(@field(StaticBuiltin, "Number." ++ name)));
        inline for (wrapper_intrinsics.number_constants) |name|
            try self.applyOwnDescriptor(owner, try heap.Key.fromAscii(name), .{ .value = numberConstant("Number." ++ name).? });
    }

    const string_methods = blk: {
        @setEvalBranchQuota(20_000);
        const fields = @typeInfo(StringMember).@"enum".field_names;
        var table: [fields.len]heap.Store(Value).Methods.Entry = undefined;
        // "length" is a string exotic own property, not a method.
        table[0] = .{ .key = heap.Key.fromAscii("constructor") catch unreachable, .value = staticCallable(.String) };
        var next: usize = 1;
        for (fields) |name| {
            if (std.mem.eql(u8, name, "length")) continue;
            const method = intrinsicString(@field(StringMember, name));
            table[next] = .{ .key = heap.Key.fromAscii(name) catch unreachable, .value = method };
            next += 1;
        }
        break :blk table;
    };

    fn stringPrototype(self: *Parser) Error!heap.Ref {
        if (self.state.string_prototype) |known| return known;
        const ref = try self.state.objects.createIntrinsicBox(.{ .string = .{} }, &string_methods);
        try self.state.objects.seedIntrinsic(ref, .{ .symbol = @backingInt(SymbolName.iterator) }, iteratorCallable(.stringIterator));
        self.state.string_prototype = ref;
        return ref;
    }

    fn stringIteratorPrototype(self: *Parser) Error!heap.Ref {
        if (self.state.string_iterator_prototype) |known| return known;
        const ref = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(ref, .{ .object = try self.iteratorPrototype() });
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("next"), iteratorCallable(.stringNext));
        try self.applyOwnDescriptor(ref, .{ .symbol = @backingInt(SymbolName.toStringTag) }, .{
            .value = .{ .string = try String.init("String Iterator") },
            .configurable = true,
        });
        self.state.string_iterator_prototype = ref;
        return ref;
    }

    fn makeStringIterator(self: *Parser, receiver: Value) Error!Value {
        if (receiver == .undefined or receiver == .null or receiver == .symbol) return self.raiseNative(.TypeError);
        const text = try self.stringArgument(receiver);
        const proto = try self.stringIteratorPrototype();
        const ref = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(ref, .{ .object = proto });
        self.state.string_iterators[ref.slot] = .{ .text = text };
        return .{ .object = ref };
    }

    fn stringIteratorStep(cursor: *StringCursor) Error!?Value {
        const text = if (cursor.text) |*value| value else return null;
        if (cursor.byte_index == text.len) {
            cursor.text = null;
            return null;
        }
        // Strings already use canonical WTF-8: paired surrogate code units
        // are a single scalar, while isolated halves survive as their own
        // three-byte scalars. Taking a scalar slice preserves both cases.
        const bytes = text.slice()[cursor.byte_index..];
        const count = std.unicode.utf8ByteSequenceLength(bytes[0]) catch return error.InvalidString;
        if (count > bytes.len) return error.InvalidString;
        cursor.byte_index += count;
        return .{ .string = try String.fromCanonical(bytes[0..count]) };
    }

    fn makeIteratorResult(self: *Parser, next: ?Value) Error!Value {
        const result = try self.state.objects.create(.ordinary);
        try self.putOwn(result, try heap.Key.fromAscii("value"), next orelse .undefined);
        try self.putOwn(result, try heap.Key.fromAscii("done"), .{ .boolean = next == null });
        return .{ .object = result };
    }

    fn flattenableIterator(self: *Parser, input: Value, allow_string: bool) Error!IteratorRecord {
        if (input == .callable) return error.UnsupportedSyntax;
        const symbol: heap.Key = .{ .symbol = @backingInt(SymbolName.iterator) };
        const method = switch (input) {
            .string => if (allow_string)
                if (self.state.string_prototype) |proto|
                    try self.propertyGet(.{ .object = proto, .key = symbol, .primitive_receiver = input })
                else
                    iteratorCallable(.stringIterator)
            else
                self.raiseNativeException(.TypeError),
            .object => try self.propertyGet(.{ .object = input.object, .key = symbol }),
            else => self.raiseNativeException(.TypeError),
        };
        const actual = try method;
        if (actual == .undefined or actual == .null) {
            if (input != .object) return self.raiseNativeException(.TypeError);
            return self.iteratorRecord(input);
        }
        if (actual != .callable) return self.raiseNativeException(.TypeError);
        return self.iteratorFromCall(actual.callable, input);
    }

    fn iteratorFrom(self: *Parser, source: Value) Error!Value {
        const record = try self.flattenableIterator(source, true);
        const ancestor = try self.iteratorPrototype();
        if ((try self.objectIntrinsic(.isPrototypeOf, .{ .object = ancestor }, &.{record.iterator})).truthy())
            return record.iterator;
        const proto = self.state.iterator_wrapper_prototype orelse blk: {
            const own = try self.state.objects.create(.ordinary);
            try self.state.objects.setPrototype(own, .{ .object = ancestor });
            try self.state.objects.seedIntrinsic(own, try heap.Key.fromAscii("next"), iteratorCallable(.wrappedNext));
            try self.state.objects.seedIntrinsic(own, try heap.Key.fromAscii("return"), iteratorCallable(.wrappedReturn));
            self.state.iterator_wrapper_prototype = own;
            break :blk own;
        };
        const wrapper = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(wrapper, .{ .object = proto });
        self.state.iterator_wrappers[wrapper.slot] = record;
        return .{ .object = wrapper };
    }

    // These states hold only stable heap/callable refs. No raw Value or
    // BigInt slices survive between evaluation transactions.
    const ConcatOpen = struct { owner: heap.Ref, method: CallableRef };
    const CompactIterator = struct {
        owner: heap.Ref,
        next: ?CallableRef, // A noncallable next fails only when stepped.
        fn init(iter: IteratorRecord) CompactIterator {
            return .{ .owner = iter.iterator.object, .next = if (iter.next == .callable) iter.next.callable else null };
        }
        fn record(self: CompactIterator) IteratorRecord {
            return .{
                .iterator = .{ .object = self.owner },
                .next = if (self.next) |next| .{ .callable = next } else .undefined,
            };
        }
    };
    const ConcatCursor = struct {
        open: [max_args]ConcatOpen = undefined,
        count: usize = 0,
        index: usize = 0,
        active: ?CompactIterator = null,
        running: bool = false,
        done: bool = false,
    };

    const ZipMode = enum { shortest, longest, strict };
    const ZipRow = union(enum) {
        indexed,
        // Private indexed vector of canonical keys. The nullable ref is
        // used only before selection yields its first actual column.
        keyed: ?heap.Ref,
    };
    const ZipCursor = struct {
        items: [max_args]?CompactIterator = @splat(null),
        count: usize = 0,
        open: usize = 0,
        mode: ZipMode,
        row: ZipRow = .indexed,
        padding: ?heap.Ref = null,
        yielded: bool = false,
        running: bool = false,
        done: bool = false,
    };

    fn requiredSyncObjectIterator(self: *Parser, value: Value) Error!IteratorRecord {
        if (value == .callable) return error.UnsupportedSyntax;
        if (value != .object) return self.raiseNativeException(.TypeError);
        const method = try self.propertyGet(.{ .object = value.object, .key = .{ .symbol = @backingInt(SymbolName.iterator) } });
        if (method != .callable) return self.raiseNativeException(.TypeError);
        return self.iteratorFromCall(method.callable, value);
    }

    // Slot occurrences, not object identities, are closed in reverse.
    // The input iterator, when included, is first in acquisition order.
    noinline fn zipCloseAll(self: *Parser, cursor: *ZipCursor, input: ?IteratorRecord, cause: ?Error) Error!void {
        var completion = cause;
        var i = cursor.count;
        while (i > 0) {
            i -= 1;
            const item = cursor.items[i] orelse continue;
            cursor.items[i] = null;
            cursor.open -= 1;
            if (completion) |err| {
                try self.iteratorCloseOnThrow(item.record(), err);
            } else {
                self.setKeysClose(item.record()) catch |err| switch (err) {
                    error.ScriptThrow, error.BigIntTypeError, error.BigIntRangeError, error.SymbolTypeError => completion = err,
                    else => return err,
                };
            }
        }
        if (input) |record| {
            if (completion) |err| {
                try self.iteratorCloseOnThrow(record, err);
            } else {
                try self.setKeysClose(record);
            }
        }
        if (completion) |err| return err;
    }

    noinline fn zipReadPadding(self: *Parser, cursor: *ZipCursor, setting: Value) Error!void {
        const padding = self.requiredSyncObjectIterator(setting) catch |err| {
            try self.zipCloseAll(cursor, null, err);
            return err;
        };
        // Keep padding in the existing transaction-owned heap. No borrowed
        // String/BigInt data is stored in the zip cursor.
        const owner: ?heap.Ref = if (cursor.count > 0) try self.state.objects.create(.array) else null;
        var i: usize = 0;
        while (i < cursor.count) : (i += 1) {
            const next = self.setKeysStep(padding) catch |err| {
                try self.zipCloseAll(cursor, null, err);
                return err;
            };
            const value = next orelse {
                cursor.padding = owner;
                return;
            };
            try self.state.objects.put(owner.?, .{ .index = @intCast(i) }, value);
        }
        self.setKeysClose(padding) catch |err| {
            try self.zipCloseAll(cursor, null, err);
            return err;
        };
        cursor.padding = owner;
    }

    fn storeZipKey(self: *Parser, cursor: *ZipCursor, key: heap.Key) Error!void {
        const owner = cursor.row.keyed orelse blk: {
            const vector = try self.state.objects.create(.array);
            cursor.row = .{ .keyed = vector };
            break :blk vector;
        };
        const stable: Value = switch (key) {
            .index => |index| .{ .number = @floatFromInt(index) },
            .name => .{ .string = try keyString(key) },
            .symbol => |symbol| .{ .symbol = symbol },
        };
        try self.state.objects.put(owner, .{ .index = @intCast(cursor.count) }, stable);
    }

    fn readZipKey(self: *Parser, owner: heap.Ref, index: usize) Error!heap.Key {
        const stored = (try self.state.objects.get(owner, .{ .index = @intCast(index) })) orelse return error.InvalidPropertyKey;
        return switch (stored) {
            .number => |n| .{ .index = @intFromFloat(n) },
            .string => |n| try heap.Key.fromJsString(n.slice()),
            .symbol => |symbol| .{ .symbol = symbol },
            else => error.InvalidPropertyKey,
        };
    }

    noinline fn zipPrepareKeyed(self: *Parser, cursor: *ZipCursor, source: heap.Ref, padding: Value) Error!void {
        var storage: [heap.max_own_keys]heap.Key = undefined;
        const keys = try self.exoticOwnKeys(source, false, &storage);
        for (keys) |key| {
            try self.charge(true);
            // Keys are snapshotted, but earlier live getters/openers may
            // delete a later property or change its current descriptor.
            const desc = (try self.ownDescriptor(source, key)) orelse continue;
            if (!desc.attributes.enumerable) continue;
            const value = self.propertyGet(.{ .object = source, .key = key }) catch |err| {
                try self.zipCloseAll(cursor, null, err);
                return err;
            };
            if (value == .undefined) continue;
            if (cursor.count == cursor.items.len) return error.ArgumentLimit;
            const item = self.iteratorFlattenableObject(value) catch |err| {
                try self.zipCloseAll(cursor, null, err);
                return err;
            };
            try self.storeZipKey(cursor, key);
            cursor.items[cursor.count] = item;
            cursor.count += 1;
            cursor.open += 1;
        }
        if (padding == .undefined or cursor.count == 0) return;
        const owned_padding = try self.state.objects.create(.array);
        for (0..cursor.count) |i| {
            const key = try self.readZipKey(cursor.row.keyed.?, i);
            const fallback = self.propertyGet(.{ .object = padding.object, .key = key }) catch |err| {
                try self.zipCloseAll(cursor, null, err);
                return err;
            };
            try self.state.objects.put(owned_padding, .{ .index = @intCast(i) }, fallback);
        }
        cursor.padding = owned_padding;
    }

    noinline fn iteratorZip(self: *Parser, iterables: Value, options: Value, keyed: bool) Error!Value {
        if (keyed and self.parser_dom_syntax) return error.UnsupportedSyntax;
        if (iterables == .callable or options == .callable) return error.UnsupportedSyntax;
        if (iterables != .object or (options != .undefined and options != .object)) return self.raiseNative(.TypeError);
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        const mode: ZipMode = if (options == .object) blk: {
            const chosen = try self.propertyGet(.{ .object = options.object, .key = try heap.Key.fromAscii("mode") });
            if (chosen == .undefined) break :blk .shortest;
            if (chosen != .string) return self.raiseNative(.TypeError);
            break :blk std.meta.stringToEnum(ZipMode, chosen.string.slice()) orelse return self.raiseNative(.TypeError);
        } else .shortest;
        const padding = if (options == .object and mode == .longest)
            try self.propertyGet(.{ .object = options.object, .key = try heap.Key.fromAscii("padding") })
        else
            .undefined;
        if (padding == .callable) return error.UnsupportedSyntax;
        if (padding != .undefined and padding != .object) return self.raiseNative(.TypeError);

        var cursor: ZipCursor = .{ .mode = mode };
        if (keyed) {
            cursor.row = .{ .keyed = null };
            try self.zipPrepareKeyed(&cursor, iterables.object, padding);
        } else {
            const input = try self.requiredSyncObjectIterator(iterables);
            while (true) {
                const next = self.setKeysStep(input) catch |err| {
                    try self.zipCloseAll(&cursor, null, err);
                    return err;
                };
                const item = next orelse break;
                if (cursor.count == cursor.items.len) return error.ArgumentLimit;
                const iterator = self.iteratorFlattenableObject(item) catch |err| {
                    try self.zipCloseAll(&cursor, input, err);
                    return err;
                };
                cursor.items[cursor.count] = iterator;
                cursor.count += 1;
                cursor.open += 1;
            }
            if (padding != .undefined) try self.zipReadPadding(&cursor, padding);
        }
        const proto = try self.iteratorHelperPrototype();
        const owner = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(owner, .{ .object = proto });
        self.state.iterator_zips[owner.slot] = cursor;
        return .{ .object = owner };
    }

    fn zipPaddingValue(self: *Parser, cursor: *const ZipCursor, index: usize) Error!Value {
        const owner = cursor.padding orelse return .undefined;
        return (try self.state.objects.get(owner, .{ .index = @intCast(index) })) orelse .undefined;
    }

    noinline fn zipStrictTail(self: *Parser, cursor: *ZipCursor) Error!void {
        for (cursor.items[1..cursor.count], 1..) |slot, i| {
            const item = slot orelse unreachable;
            // Strict mode checks only Done after column zero ends. A
            // forbidden Value read would invoke a getter on a discarded row.
            const next = self.stepIterator(item.record(), false) catch |err| {
                cursor.items[i] = null;
                cursor.open -= 1;
                try self.zipCloseAll(cursor, null, err);
                return err;
            };
            if (next != null) return self.zipCloseAll(cursor, null, self.raiseNativeException(.TypeError));
            cursor.items[i] = null;
            cursor.open -= 1;
        }
    }

    noinline fn zipNext(self: *Parser, cursor: *ZipCursor) Error!?Value {
        if (cursor.running) return self.raiseNativeException(.TypeError);
        if (cursor.done) return null;
        if (!self.native_dispatch_depth.enter()) return self.raiseNativeException(.RangeError);
        defer self.native_dispatch_depth.leave();
        cursor.running = true;
        defer cursor.running = false;
        errdefer cursor.done = true;
        if (cursor.open == 0) {
            cursor.done = true;
            return null;
        }
        var row: [max_args]Value = undefined;
        for (cursor.items[0..cursor.count], 0..) |slot, i| {
            if (slot) |item| {
                const next = self.setKeysStep(item.record()) catch |err| {
                    cursor.items[i] = null;
                    cursor.open -= 1;
                    try self.zipCloseAll(cursor, null, err);
                    return err;
                };
                if (next) |value| {
                    row[i] = value;
                    continue;
                }
                cursor.items[i] = null;
                cursor.open -= 1;
                switch (cursor.mode) {
                    .shortest => {
                        cursor.done = true;
                        try self.zipCloseAll(cursor, null, null);
                        return null;
                    },
                    .strict => {
                        cursor.done = true;
                        if (i == 0)
                            try self.zipStrictTail(cursor)
                        else
                            try self.zipCloseAll(cursor, null, self.raiseNativeException(.TypeError));
                        return null;
                    },
                    .longest => if (cursor.open == 0) {
                        cursor.done = true;
                        return null;
                    },
                }
            }
            row[i] = try self.zipPaddingValue(cursor, i);
        }
        const result = switch (cursor.row) {
            .indexed => try self.state.objects.create(.array),
            .keyed => blk: {
                const output = try self.state.objects.create(.ordinary);
                try self.state.objects.setPrototype(output, .none);
                break :blk output;
            },
        };
        for (row[0..cursor.count], 0..) |value, i| {
            const key: heap.Key = switch (cursor.row) {
                .indexed => .{ .index = @intCast(i) },
                .keyed => |keys| try self.readZipKey(keys.?, i),
            };
            try self.state.objects.put(result, key, value);
        }
        cursor.yielded = true;
        return .{ .object = result };
    }

    noinline fn zipClose(self: *Parser, cursor: *ZipCursor) Error!void {
        if (cursor.running) return self.raiseNativeException(.TypeError);
        if (cursor.done) return;
        if (!self.native_dispatch_depth.enter()) return self.raiseNativeException(.RangeError);
        defer self.native_dispatch_depth.leave();
        // Closing from suspended-start completes before visiting return
        // hooks, unlike resuming an already yielded row for close.
        cursor.running = cursor.yielded;
        defer cursor.running = false;
        cursor.done = true;
        try self.zipCloseAll(cursor, null, null);
    }

    noinline fn iteratorConcat(self: *Parser, args: []const Value) Error!Value {
        if (args.len > max_args) return error.ArgumentLimit;
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        var cursor: ConcatCursor = .{};
        const key: heap.Key = .{ .symbol = @backingInt(SymbolName.iterator) };
        for (args) |item| {
            if (item == .callable) return error.UnsupportedSyntax;
            if (item != .object) return self.raiseNative(.TypeError);
            const method = try self.propertyGet(.{ .object = item.object, .key = key });
            if (method != .callable) return self.raiseNative(.TypeError);
            cursor.open[cursor.count] = .{ .owner = item.object, .method = method.callable };
            cursor.count += 1;
        }
        const proto = try self.iteratorHelperPrototype();
        const owner = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(owner, .{ .object = proto });
        self.state.iterator_concats[owner.slot] = cursor;
        return .{ .object = owner };
    }

    noinline fn concatNext(self: *Parser, cursor: *ConcatCursor) Error!?Value {
        if (cursor.running) return self.raiseNativeException(.TypeError);
        if (cursor.done) return null;
        if (!self.native_dispatch_depth.enter()) return self.raiseNativeException(.RangeError);
        defer self.native_dispatch_depth.leave();
        cursor.running = true;
        defer cursor.running = false;
        errdefer {
            cursor.active = null;
            cursor.done = true;
        }
        // Capture of the opener has happened at construction. Calls are
        // deferred, in source order, until the preceding iterator is done.
        while (cursor.index < cursor.count or cursor.active != null) {
            if (cursor.active == null) {
                const open = cursor.open[cursor.index];
                cursor.index += 1;
                const record = try self.iteratorFromCall(open.method, .{ .object = open.owner });
                cursor.active = CompactIterator.init(record);
            }
            if (try self.setKeysStep(cursor.active.?.record())) |value| return value;
            cursor.active = null;
        }
        cursor.done = true;
        return null;
    }

    noinline fn concatClose(self: *Parser, cursor: *ConcatCursor) Error!void {
        if (cursor.running) return self.raiseNativeException(.TypeError);
        if (cursor.done) return;
        if (!self.native_dispatch_depth.enter()) return self.raiseNativeException(.RangeError);
        defer self.native_dispatch_depth.leave();
        cursor.done = true;
        // Unopened or exhausted iterators cannot be closed by this helper.
        if (cursor.active) |active| {
            cursor.active = null;
            cursor.running = true;
            defer cursor.running = false;
            try self.setKeysClose(active.record());
        }
    }

    const IteratorHelper = struct {
        underlying: IteratorRecord,
        op: IteratorIntrinsic,
        callback: ?CallableRef = null,
        flat_inner: ?CompactIterator = null,
        index: u64 = 0,
        remaining: f64 = 0,
        running: bool = false,
        done: bool = false,
    };

    fn iteratorHelperPrototype(self: *Parser) Error!heap.Ref {
        if (self.state.iterator_helper_prototype) |known| return known;
        const proto = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(proto, .{ .object = try self.iteratorPrototype() });
        try self.state.objects.seedIntrinsic(proto, try heap.Key.fromAscii("next"), iteratorCallable(.helperNext));
        try self.state.objects.seedIntrinsic(proto, try heap.Key.fromAscii("return"), iteratorCallable(.helperReturn));
        try self.applyOwnDescriptor(proto, .{ .symbol = @backingInt(SymbolName.toStringTag) }, .{
            .value = .{ .string = try String.init("Iterator Helper") },
            .configurable = true,
        });
        self.state.iterator_helper_prototype = proto;
        return proto;
    }

    fn throwAndCloseIterator(self: *Parser, record: IteratorRecord, class: heap.ErrorClass) Error {
        const raised = self.raiseNativeException(class);
        self.iteratorCloseOnThrow(record, raised) catch |err| return err;
        return raised;
    }

    fn makeIteratorHelper(self: *Parser, op: IteratorIntrinsic, receiver: Value, first: Value) Error!Value {
        if (receiver == .callable) return error.UnsupportedSyntax;
        if (receiver != .object) return self.raiseNative(.TypeError);
        const bare: IteratorRecord = .{ .iterator = receiver, .next = .undefined };
        const has_limit = op == .take or op == .drop;
        const remaining = if (has_limit) blk: {
            const raw = self.ordinaryNumber(first) catch |err| {
                try self.iteratorCloseOnThrow(bare, err);
                return err;
            };
            const limit = @trunc(raw);
            if (std.math.isNan(raw) or limit < 0 or (std.math.isFinite(raw) and raw > 9007199254740991))
                return self.throwAndCloseIterator(bare, .RangeError);
            break :blk limit;
        } else 0;
        if (!has_limit and first != .callable) return self.throwAndCloseIterator(bare, .TypeError);
        const record = try self.iteratorRecord(receiver);
        const underlying = if (op == .flatMap) CompactIterator.init(record).record() else record;
        const proto = try self.iteratorHelperPrototype();
        const ref = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(ref, .{ .object = proto });
        self.state.iterator_helpers[ref.slot] = .{
            .underlying = underlying,
            .op = op,
            .remaining = remaining,
            .callback = if (has_limit) null else first.callable,
        };
        return .{ .object = ref };
    }

    noinline fn flatMapCreate(self: *Parser, receiver: Value, mapper: Value) Error!Value {
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        return self.makeIteratorHelper(.flatMap, receiver, mapper);
    }

    fn iteratorFlattenableObject(self: *Parser, mapped: Value) Error!CompactIterator {
        if (mapped == .callable) return error.UnsupportedSyntax;
        if (mapped != .object) return self.raiseNativeException(.TypeError);
        const key: heap.Key = .{ .symbol = @backingInt(SymbolName.iterator) };
        const method = try self.propertyGet(.{ .object = mapped.object, .key = key });
        const record = switch (method) {
            .null, .undefined => try self.iteratorRecord(mapped),
            .callable => try self.iteratorFromCall(method.callable, mapped),
            else => return self.raiseNativeException(.TypeError),
        };
        return CompactIterator.init(record);
    }

    noinline fn flatMapNext(self: *Parser, helper: *IteratorHelper) Error!?Value {
        if (helper.running) return self.raiseNativeException(.TypeError);
        if (helper.done) return null;
        if (!self.native_dispatch_depth.enter()) return self.raiseNativeException(.RangeError);
        defer self.native_dispatch_depth.leave();
        helper.running = true;
        defer helper.running = false;
        errdefer {
            helper.flat_inner = null;
            helper.done = true;
        }
        while (true) {
            if (helper.flat_inner) |inner| {
                // An inner step throw closes the outer only; an ordinary
                // exhausted inner is discarded without calling its return.
                const next = self.setKeysStep(inner.record()) catch |err| {
                    try self.iteratorCloseOnThrow(helper.underlying, err);
                    return err;
                };
                if (next) |item| return item;
                helper.flat_inner = null;
                helper.index += 1;
            }
            // Outer step failures do not close the same iterator.
            const outer = (try self.setKeysStep(helper.underlying)) orelse {
                helper.done = true;
                return null;
            };
            const index: Value = .{ .number = @floatFromInt(helper.index) };
            const mapped = self.callFunction(helper.callback.?, &.{ outer, index }, .undefined) catch |err| {
                try self.iteratorCloseOnThrow(helper.underlying, err);
                return err;
            };
            helper.flat_inner = self.iteratorFlattenableObject(mapped) catch |err| {
                try self.iteratorCloseOnThrow(helper.underlying, err);
                return err;
            };
        }
    }

    noinline fn flatMapClose(self: *Parser, helper: *IteratorHelper) Error!void {
        if (helper.running) return self.raiseNativeException(.TypeError);
        if (helper.done) return;
        if (!self.native_dispatch_depth.enter()) return self.raiseNativeException(.RangeError);
        defer self.native_dispatch_depth.leave();
        helper.running = true;
        defer helper.running = false;
        helper.done = true;
        if (helper.flat_inner) |inner| {
            helper.flat_inner = null;
            self.setKeysClose(inner.record()) catch |err| {
                // Close outer after inner, preserving the first script error.
                // Engine refusals do not masquerade as JavaScript throws.
                try self.iteratorCloseOnThrow(helper.underlying, err);
                return err;
            };
        }
        try self.setKeysClose(helper.underlying);
    }

    fn iteratorHelperNext(self: *Parser, helper: *IteratorHelper) Error!?Value {
        if (helper.op == .flatMap) return self.flatMapNext(helper);
        if (helper.running) return self.raiseNativeException(.TypeError);
        if (helper.done) return null;
        helper.running = true;
        defer helper.running = false;
        errdefer helper.done = true;
        if (helper.op == .take) {
            if (helper.remaining == 0) {
                helper.done = true;
                try self.setKeysClose(helper.underlying);
                return null;
            }
            helper.remaining -= 1;
            const next = try self.setKeysStep(helper.underlying);
            if (next == null) helper.done = true;
            return next;
        }
        if (helper.op == .drop) {
            while (helper.remaining > 0) {
                helper.remaining -= 1;
                if ((try self.stepIterator(helper.underlying, false)) == null) {
                    helper.done = true;
                    return null;
                }
            }
            const next = try self.setKeysStep(helper.underlying);
            if (next == null) helper.done = true;
            return next;
        }
        while (try self.setKeysStep(helper.underlying)) |item| {
            const idx: Value = .{ .number = @floatFromInt(helper.index) };
            const mapped = self.callFunction(helper.callback.?, &.{ item, idx }, .undefined) catch |err| {
                try self.iteratorCloseOnThrow(helper.underlying, err);
                return err;
            };
            helper.index += 1;
            if (helper.op == .map) return mapped;
            if (mapped.truthy()) return item;
        }
        helper.done = true;
        return null;
    }

    fn iteratorHelperClose(self: *Parser, helper: *IteratorHelper) Error!void {
        if (helper.op == .flatMap) return self.flatMapClose(helper);
        if (helper.running) return self.raiseNativeException(.TypeError);
        if (helper.done) return;
        helper.done = true;
        try self.setKeysClose(helper.underlying);
    }

    fn iteratorTerminal(self: *Parser, op: IteratorIntrinsic, receiver: Value, args: []const Value) Error!Value {
        if (receiver != .object and receiver != .callable) return self.raiseNative(.TypeError);
        const callback = if (args.len > 0) args[0] else .undefined;
        if (callback != .callable) return self.throwAndCloseIterator(
            .{ .iterator = receiver, .next = .undefined },
            .TypeError,
        );
        const record = try self.iteratorRecord(receiver);
        var index: f64 = 0;
        if (op == .reduce) {
            var accumulator = if (args.len > 1) args[1] else blk: {
                const first = (try self.setKeysStep(record)) orelse return self.raiseNative(.TypeError);
                index = 1;
                break :blk first;
            };
            while (try self.setKeysStep(record)) |item| : (index += 1) {
                accumulator = self.callFunction(callback.callable, &.{ accumulator, item, .{ .number = index } }, .undefined) catch |err| {
                    try self.iteratorCloseOnThrow(record, err);
                    return err;
                };
            }
            return accumulator;
        }
        while (try self.setKeysStep(record)) |item| : (index += 1) {
            const predicate = self.callFunction(callback.callable, &.{ item, .{ .number = index } }, .undefined) catch |err| {
                try self.iteratorCloseOnThrow(record, err);
                return err;
            };
            if (op == .forEach) continue;
            const matches = predicate.truthy();
            if (matches == (op != .every)) {
                try self.setKeysClose(record);
                return if (op == .find) item else .{ .boolean = matches };
            }
        }
        return if (op == .find or op == .forEach) .undefined else .{ .boolean = op == .every };
    }

    noinline fn iteratorJoin(self: *Parser, receiver: Value, separator: Value) Error!Value {
        if (receiver != .object and receiver != .callable) return self.raiseNative(.TypeError);
        // Live coercion, next and return can re-enter through other native
        // methods without adding a closure frame. Share the locale guard.
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        // A separator throw closes the receiver but must not read next.
        // The ordinary iterator record is read only once, after coercion.
        const sep = if (separator == .undefined) try String.init(",") else self.iteratorJoinText(separator) catch |err| {
            try self.iteratorCloseOnThrow(.{ .iterator = receiver, .next = .undefined }, err);
            return err;
        };
        const iter = try self.iteratorRecord(receiver);
        var output: String = .{};
        var first = true;
        while (try self.setKeysStep(iter)) |item| {
            if (!first) try output.append(sep.slice());
            first = false;
            if (item == .null or item == .undefined) continue;
            const text = self.iteratorJoinText(item) catch |err| {
                try self.iteratorCloseOnThrow(iter, err);
                return err;
            };
            try output.append(text.slice());
        }
        return .{ .string = output };
    }

    fn iteratorJoinText(self: *Parser, item: Value) Error!String {
        // Preserve admitted live property/coercion observations, not
        // String()'s explicit Symbol descriptive-string exception.
        if (item == .callable) return error.UnsupportedSyntax;
        const primitive = if (item == .object) try self.iteratorJoinPrimitive(item) else item;
        if (primitive == .symbol) return self.stringFailure(.TypeError);
        return self.jsString(primitive);
    }

    fn iteratorJoinPrimitive(self: *Parser, item: Value) Error!Value {
        if (try self.symbolPrimitiveOverride(item, "string")) |value| return value;
        const ref = item.object;
        if (self.state.array_prototype == null and (try self.actualPrototypeRoots(ref)).array)
            _ = try self.prototypeRoot(.array);
        const unknown_proto = (try self.state.objects.prototype(ref)) == .standard and
            ((try self.state.objects.boxedPrimitive(ref)) != null or (try self.state.objects.errorClass(ref)) != null);
        for ([_][]const u8{ "toString", "valueOf" }) |name| {
            const loc: Property = .{ .object = ref, .key = try heap.Key.fromAscii(name) };
            const property = try self.locateProperty(loc, false);
            if (unknown_proto and self.reachedObjectRoot(property)) return error.UnsupportedSyntax;
            const method = if (property) |found|
                try self.getLocated(found, ref)
            else
                (try self.standardMember(loc)) orelse .undefined;
            if (method != .callable) continue;
            const result = if (method.callable.methodAs(ArrayMember, CallableRef.array_native_base) == .toString)
                try self.localeArrayToString(item)
            else
                try self.callFunction(method.callable, &.{}, item);
            if (result != .object and result != .callable) return result;
        }
        return self.raiseNativeException(.TypeError);
    }

    noinline fn iteratorIncludes(self: *Parser, receiver: Value, search: Value, skip: Value) Error!Value {
        if (receiver != .object and receiver != .callable) return self.raiseNative(.TypeError);
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();

        // This argument is checked as a Number without ToNumeric or
        // coercion. Its abrupt validation closes the bare receiver before
        // observing the next property.
        const bare: IteratorRecord = .{ .iterator = receiver, .next = .undefined };
        var remaining: f64 = switch (skip) {
            .undefined => 0,
            .number => skip.number,
            else => return self.throwAndCloseIterator(bare, .TypeError),
        };
        if (std.math.isNan(remaining) or (std.math.isFinite(remaining) and @trunc(remaining) != remaining))
            return self.throwAndCloseIterator(bare, .TypeError);
        if (remaining < 0 or (std.math.isFinite(remaining) and remaining > 9007199254740991))
            return self.throwAndCloseIterator(bare, .RangeError);

        const iterator = try self.iteratorRecord(receiver);
        // IteratorStepValue observes every value even if skipped. Natural
        // exhaustion and iterator-protocol errors do not trigger close.
        while (try self.setKeysStep(iterator)) |value| {
            if (remaining > 0) {
                if (std.math.isFinite(remaining)) remaining -= 1;
                continue;
            }
            if (try self.collectionSame(value, search)) {
                try self.setKeysClose(iterator);
                return .{ .boolean = true };
            }
        }
        return .{ .boolean = false };
    }

    noinline fn iteratorDispose(self: *Parser, receiver: Value) Error!Value {
        if (receiver == .undefined or receiver == .null) return self.raiseNative(.TypeError);
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();

        // GetMethod observes the live return property once, with its exact
        // receiver. This is not IteratorClose: the result is discarded even
        // when it is primitive, and no "next" property is read.
        const key = try heap.Key.fromAscii("return");
        const method: Value = switch (receiver) {
            .object => try self.propertyGet(.{ .object = receiver.object, .key = key }),
            .string, .symbol => blk: {
                const owner = if (receiver == .string) try self.stringPrototype() else try self.symbolPrototype();
                break :blk try self.propertyGet(.{ .object = owner, .key = key, .primitive_receiver = receiver });
            },
            .callable => blk: {
                const owner = (try self.reflectFunctionProperties(receiver.callable)) orelse return error.UnsupportedSyntax;
                const part = (try self.locateProperty(.{ .object = owner, .key = key }, true)) orelse return error.UnsupportedSyntax;
                break :blk if (!part.accessor) part.value else if (part.getter == .undefined) .undefined else try self.callFunction(part.getter.callable, &.{}, receiver);
            },
            // These mutable primitive prototype chains are not modeled.
            else => return error.UnsupportedSyntax,
        };
        if (method == .undefined or method == .null) return .undefined;
        if (method != .callable) return self.raiseNative(.TypeError);
        _ = try self.callFunction(method.callable, &.{}, receiver);
        return .undefined;
    }

    fn iteratorIntrinsic(self: *Parser, op: IteratorIntrinsic, receiver: Value, args: []const Value) Error!Value {
        if (op == .tagGet) return .{ .string = try String.init("Iterator") };
        if (op == .tagSet) {
            if (receiver != .object and receiver != .callable) return self.raiseNative(.TypeError);
            const owner = try self.ordinaryDescriptorTarget(receiver);
            const root = try self.iteratorPrototype();
            if (owner.identity(root)) return self.raiseNative(.TypeError);
            const key = objectTagKey();
            const value: Value = if (args.len != 0) args[0] else .undefined;
            if (try self.ownDescriptor(owner, key)) |slot| {
                if (slot.accessor) {
                    const setter = slot.setter orelse return self.raiseNative(.TypeError);
                    if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
                    defer self.native_dispatch_depth.leave();
                    _ = try self.callFunction(setter.callable, &.{value}, receiver);
                } else if (!slot.attributes.writable or !try self.tryOwnDescriptor(owner, key, .{ .value = value })) {
                    return self.raiseNative(.TypeError);
                }
            } else if (!try self.tryOwnDescriptor(owner, key, .{ .value = value, .writable = true, .enumerable = true, .configurable = true })) {
                return self.raiseNative(.TypeError);
            }
            return .undefined;
        }
        switch (op) {
            .tagGet, .tagSet => unreachable,
            .ctor => return self.raiseNative(.TypeError),
            .from => return self.iteratorFrom(if (args.len > 0) args[0] else .undefined),
            .concat => return self.iteratorConcat(args),
            .zip, .zipKeyed => return self.iteratorZip(if (args.len > 0) args[0] else .undefined, if (args.len > 1) args[1] else .undefined, op == .zipKeyed),
            .dispose => return self.iteratorDispose(receiver),
            .flatMap => return self.flatMapCreate(receiver, if (args.len > 0) args[0] else .undefined),
            .map, .filter, .take, .drop => return self.makeIteratorHelper(op, receiver, if (args.len > 0) args[0] else .undefined),
            .some, .every, .find, .forEach, .reduce => return self.iteratorTerminal(op, receiver, args),
            .join => return self.iteratorJoin(receiver, if (args.len > 0) args[0] else .undefined),
            .includes => return self.iteratorIncludes(receiver, if (args.len > 0) args[0] else .undefined, if (args.len > 1) args[1] else .undefined),
            .toArray => {
                if (receiver != .object and receiver != .callable) return self.raiseNative(.TypeError);
                const record = try self.iteratorRecord(receiver);
                const array = try self.state.objects.create(.array);
                var index: u32 = 0;
                while (try self.setKeysStep(record)) |item| : (index += 1) {
                    if (index == std.math.maxInt(u32)) return error.InvalidArrayLength;
                    try self.state.objects.put(array, .{ .index = index }, item);
                }
                return .{ .object = array };
            },
            .helperNext, .helperReturn => {
                if (receiver != .object) return self.raiseNative(.TypeError);
                const zipped = &self.state.iterator_zips[receiver.object.slot];
                if (zipped.* != null) {
                    if (op == .helperReturn) {
                        try self.zipClose(&zipped.*.?);
                        return self.makeIteratorResult(null);
                    }
                    return self.makeIteratorResult(try self.zipNext(&zipped.*.?));
                }
                const concatenated = &self.state.iterator_concats[receiver.object.slot];
                if (concatenated.* != null) {
                    if (op == .helperReturn) {
                        try self.concatClose(&concatenated.*.?);
                        return self.makeIteratorResult(null);
                    }
                    return self.makeIteratorResult(try self.concatNext(&concatenated.*.?));
                }
                const slot = &self.state.iterator_helpers[receiver.object.slot];
                if (slot.* == null) return self.raiseNative(.TypeError);
                if (op == .helperReturn) {
                    try self.iteratorHelperClose(&slot.*.?);
                    return self.makeIteratorResult(null);
                }
                return self.makeIteratorResult(try self.iteratorHelperNext(&slot.*.?));
            },
            .wrappedNext, .wrappedReturn => {
                if (receiver != .object) return self.raiseNative(.TypeError);
                const record = self.state.iterator_wrappers[receiver.object.slot] orelse return self.raiseNative(.TypeError);
                const method = if (op == .wrappedNext) record.next else try self.propertyGet(.{
                    .object = record.iterator.object,
                    .key = try heap.Key.fromAscii("return"),
                });
                if (op == .wrappedReturn and (method == .undefined or method == .null)) return self.makeIteratorResult(null);
                if (method != .callable) return self.raiseNative(.TypeError);
                return self.callFunction(method.callable, &.{}, record.iterator);
            },
            .identity => return receiver,
            .stringIterator => return self.makeStringIterator(receiver),
            .stringNext => {
                if (receiver != .object) return self.raiseNative(.TypeError);
                const slot = &self.state.string_iterators[receiver.object.slot];
                if (slot.* == null) return self.raiseNative(.TypeError);
                const next = try stringIteratorStep(&slot.*.?);
                const result = try self.state.objects.create(.ordinary);
                try self.putOwn(result, try heap.Key.fromAscii("value"), next orelse .undefined);
                try self.putOwn(result, try heap.Key.fromAscii("done"), .{ .boolean = next == null });
                return .{ .object = result };
            },
            .next => {
                if (receiver != .object) return self.raiseNative(.TypeError);
                const slot = &self.state.array_iterators[receiver.object.slot];
                if (slot.* == null) return self.raiseNative(.TypeError);
                const next = try self.arrayIteratorStep(&slot.*.?);
                const result = try self.state.objects.create(.ordinary);
                try self.putOwn(result, try heap.Key.fromAscii("value"), next orelse .undefined);
                try self.putOwn(result, try heap.Key.fromAscii("done"), .{ .boolean = next == null });
                return .{ .object = result };
            },
        }
    }

    const SetRecord = struct {
        object: Value,
        size: f64,
        has: CallableRef,
        keys: CallableRef,
    };
    const IteratorRecord = struct { iterator: Value, next: Value };

    fn setRecord(self: *Parser, other: Value) Error!SetRecord {
        if (other == .callable) return error.UnsupportedSyntax;
        if (other != .object) return self.raiseNativeException(.TypeError);
        const raw = try self.propertyGet(.{ .object = other.object, .key = try heap.Key.fromAscii("size") });
        if (raw == .callable) return error.UnsupportedSyntax;
        const primitive = try self.hostedOrdinaryPrimitive(raw, .number);
        if (primitive == .bigint) return self.raiseNativeException(.TypeError);
        const number = try toNumber(primitive);
        if (std.math.isNan(number)) return self.raiseNativeException(.TypeError);
        const size = @trunc(number);
        if (size < 0) return self.raiseNativeException(.RangeError);
        const has = try self.propertyGet(.{ .object = other.object, .key = try heap.Key.fromAscii("has") });
        if (has != .callable) return self.raiseNativeException(.TypeError);
        const keys = try self.propertyGet(.{ .object = other.object, .key = try heap.Key.fromAscii("keys") });
        if (keys != .callable) return self.raiseNativeException(.TypeError);
        return .{ .object = other, .size = size, .has = has.callable, .keys = keys.callable };
    }

    fn setKeysIterator(self: *Parser, other: SetRecord) Error!IteratorRecord {
        return self.iteratorFromCall(other.keys, other.object);
    }

    fn iteratorFromCall(self: *Parser, method: CallableRef, receiver: Value) Error!IteratorRecord {
        const iterator = try self.callFunction(method, &.{}, receiver);
        if (iterator == .callable) return error.UnsupportedSyntax;
        if (iterator != .object) return self.raiseNativeException(.TypeError);
        return self.iteratorRecord(iterator);
    }

    fn iteratorGet(self: *Parser, value: Value, key: heap.Key) Error!Value {
        return switch (value) {
            .object => |object| self.propertyGet(.{ .object = object, .key = key }),
            .callable => |callable| self.ordinaryCallableMember(callable, key, false),
            else => unreachable,
        };
    }

    fn iteratorRecord(self: *Parser, iterator: Value) Error!IteratorRecord {
        const next = try self.iteratorGet(iterator, try heap.Key.fromAscii("next"));
        return .{ .iterator = iterator, .next = next };
    }

    fn setKeysStep(self: *Parser, record: IteratorRecord) Error!?Value {
        return self.stepIterator(record, true);
    }

    fn stepIterator(self: *Parser, record: IteratorRecord, read_value: bool) Error!?Value {
        try self.checkStack();
        try self.charge(true);
        if (record.next != .callable) return self.raiseNativeException(.TypeError);
        if (record.iterator == .object) {
            const receiver = record.iterator.object;
            if (record.next.callable.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base) == .helperNext) {
                if (self.state.iterator_zips[receiver.slot] != null)
                    return self.zipNext(&self.state.iterator_zips[receiver.slot].?);
                if (self.state.iterator_concats[receiver.slot] != null)
                    return self.concatNext(&self.state.iterator_concats[receiver.slot].?);
                if (self.state.iterator_helpers[receiver.slot] != null)
                    return self.iteratorHelperNext(&self.state.iterator_helpers[receiver.slot].?);
            }
            if (self.state.array_iterators[receiver.slot] != null and
                record.next.callable.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base) == .next)
                return self.arrayIteratorStep(&self.state.array_iterators[receiver.slot].?);
            if (self.state.string_iterators[receiver.slot] != null and
                record.next.callable.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base) == .stringNext)
                return stringIteratorStep(&self.state.string_iterators[receiver.slot].?);
            if (self.state.collection_iterators[receiver.slot]) |native| {
                const brand = self.state.collections[native.owner.slot].?.brand;
                const op: CollectionOp = if (brand == .Set) .setIteratorNext else .mapIteratorNext;
                if (record.next.callable.methodAs(CollectionOp, CallableRef.collection_native_base) == op) {
                    // Genuine native iterator result has own unobservable data
                    // properties; only the abstract value/done pair is consumed here.
                    return self.collectionIteratorStep(&self.state.collection_iterators[receiver.slot].?);
                }
            }
        }
        const item = try self.callFunction(record.next.callable, &.{}, record.iterator);
        if (item != .object and item != .callable) return self.raiseNativeException(.TypeError);
        const done = try self.iteratorGet(item, try heap.Key.fromAscii("done"));
        if (done.truthy()) return null;
        if (!read_value) return @as(Value, .undefined);
        return try self.iteratorGet(item, try heap.Key.fromAscii("value"));
    }

    fn setKeysClose(self: *Parser, record: IteratorRecord) Error!void {
        const method = try self.iteratorGet(record.iterator, try heap.Key.fromAscii("return"));
        if (method == .undefined or method == .null) return;
        if (method != .callable) return self.raiseNativeException(.TypeError);
        const result = try self.callFunction(method.callable, &.{}, record.iterator);
        if (result != .object and result != .callable) return self.raiseNativeException(.TypeError);
    }

    fn collectionRemove(self: *Parser, owner: heap.Ref, key: Value) Error!void {
        if (try self.collectionFind(owner, key)) |i| {
            self.state.collection_entries[i] = null;
            self.state.collections[owner.slot].?.len -= 1;
        }
    }

    fn copySet(self: *Parser, from: heap.Ref, to: heap.Ref) Error!void {
        var serial: u64 = 0;
        while (try self.collectionNext(from, serial)) |entry| {
            serial = entry.serial;
            try self.collectionInsert(to, entry.key, .undefined);
        }
    }

    fn setOperation(self: *Parser, operation: CollectionOp, owner: heap.Ref, other: Value) Error!Value {
        const record = try self.setRecord(other);
        // GetSetRecord can execute getters that mutate the receiver, so
        // obtain its current size only after these ordered reads finish.
        const size: f64 = @floatFromInt(self.state.collections[owner.slot].?.len);
        const use_this = size <= record.size;
        if (operation == .setSubset and !use_this) return .{ .boolean = false };
        if (operation == .setSuperset and size < record.size) return .{ .boolean = false };
        const relation = operation == .setSubset or operation == .setSuperset or operation == .setDisjoint;
        const keys_first = operation == .setSymmetricDifference or operation == .setUnion;
        // Union and symmetric difference call keys before snapshotting this.
        const early_iterator: ?IteratorRecord = if (keys_first) try self.setKeysIterator(record) else null;
        const result = if (relation) null else (try self.makeCollection(.Set, &.{})).object;
        if (result) |r| {
            if (operation != .setIntersection) try self.copySet(owner, r);
        }
        const iterate_this = operation == .setSubset or (use_this and
            (operation == .setDifference or operation == .setIntersection or operation == .setDisjoint));
        if (iterate_this) {
            // Difference iterates the pre-call clone, not the live source.
            // The other three walk the source's live insertion serials.
            const subject = if (operation == .setDifference) result.? else owner;
            var serial: u64 = 0;
            while (try self.collectionNext(subject, serial)) |entry| {
                serial = entry.serial;
                const has = (try self.callFunction(record.has, &.{entry.key}, record.object)).truthy();
                switch (operation) {
                    .setSubset => if (!has) return .{ .boolean = false },
                    .setDisjoint => if (has) return .{ .boolean = false },
                    .setDifference => if (has) try self.collectionRemove(result.?, entry.key),
                    .setIntersection => if (has) try self.collectionInsert(result.?, entry.key, .undefined),
                    else => unreachable,
                }
            }
        } else {
            const iterator = early_iterator orelse try self.setKeysIterator(record);
            while (try self.setKeysStep(iterator)) |value| {
                switch (operation) {
                    .setSuperset, .setDisjoint => {
                        const present = (try self.collectionFind(owner, value)) != null;
                        if (present == (operation == .setDisjoint)) {
                            try self.setKeysClose(iterator);
                            return .{ .boolean = false };
                        }
                    },
                    .setDifference => try self.collectionRemove(result.?, value),
                    .setIntersection => if ((try self.collectionFind(owner, value)) != null)
                        try self.collectionInsert(result.?, value, .undefined),
                    .setUnion => try self.collectionInsert(result.?, value, .undefined),
                    .setSymmetricDifference => if ((try self.collectionFind(owner, value)) != null)
                        try self.collectionRemove(result.?, value)
                    else
                        try self.collectionInsert(result.?, value, .undefined),
                    else => unreachable,
                }
            }
        }
        return if (result) |r| .{ .object = r } else .{ .boolean = true };
    }

    // No GC/WeakRef hooks are exposed by this bounded VM. Only object and
    // non-registered symbol identity can be weakly held within its state.
    fn canBeHeldWeakly(self: *const Parser, value: Value) bool {
        return switch (value) {
            .object, .callable => true,
            .symbol => |id| if (id < first_dynamic_symbol)
                std.enums.fromInt(SymbolName, id) != null
            else
                id - first_dynamic_symbol < self.state.symbol_count and !self.state.symbols[id - first_dynamic_symbol].registered,
            else => false,
        };
    }

    fn collectionCall(self: *Parser, op: CollectionOp, receiver: Value, args: []const Value) Error!Value {
        try self.charge(true);
        const brand: CollectionKind = switch (op) {
            .Map, .Set, .WeakMap, .WeakSet => return self.raiseNative(.TypeError),
            .mapGroupBy => return self.mapGroupBy(if (args.len > 0) args[0] else .undefined, if (args.len > 1) args[1] else .undefined),
            .weakGet, .weakSet, .weakMapHas, .weakMapDelete, .weakGetOrInsert, .weakGetOrInsertComputed => .WeakMap,
            .weakAdd, .weakSetHas, .weakSetDelete => .WeakSet,
            .setIteratorNext => return self.collectionNextResult(.Set, receiver),
            .mapIteratorNext => return self.collectionNextResult(.Map, receiver),
            .mapGet, .mapSet, .mapHas, .mapDelete, .mapClear, .mapForEach, .mapKeys, .mapValues, .mapEntries, .mapGetOrInsert, .mapGetOrInsertComputed => .Map,
            else => .Set,
        };
        if (receiver != .object) return self.raiseNative(.TypeError);
        const owner = receiver.object;
        const state = self.state.collections[owner.slot] orelse return self.raiseNative(.TypeError);
        if (state.brand != brand) return self.raiseNative(.TypeError);
        const first = if (args.len > 0) args[0] else .undefined;
        const second = if (args.len > 1) args[1] else .undefined;
        if (brand.weak() and !self.canBeHeldWeakly(first)) return switch (op) {
            .weakGet => .undefined,
            .weakMapHas, .weakMapDelete, .weakSetHas, .weakSetDelete => .{ .boolean = false },
            else => self.raiseNative(.TypeError),
        };
        switch (op) {
            .setDifference, .setIntersection, .setDisjoint, .setSubset, .setSuperset, .setSymmetricDifference, .setUnion => return self.setOperation(op, owner, first),
            .mapKeys, .setValues => return self.makeCollectionIterator(owner, .key),
            .mapValues => return self.makeCollectionIterator(owner, .value),
            .mapEntries => return self.makeCollectionIterator(owner, .map_pair),
            .setEntries => return self.makeCollectionIterator(owner, .set_pair),
            .mapGetOrInsert, .mapGetOrInsertComputed, .weakGetOrInsert, .weakGetOrInsertComputed => {
                const computed = op == .mapGetOrInsertComputed or op == .weakGetOrInsertComputed;
                if (computed and second != .callable) return self.raiseNative(.TypeError);
                const key: Value = if (first == .number and first.number == 0) .{ .number = 0 } else first;
                if (try self.collectionFind(owner, key)) |i| return self.state.collection_entries[i].?.value;
                const value = if (computed) try self.callFunction(second.callable, &.{key}, .undefined) else second;
                // Re-search after callback mutation: update in-place if the
                // callback inserted this key, without changing insertion order.
                try self.collectionInsert(owner, key, value);
                return value;
            },
            .mapSet, .setAdd, .weakSet, .weakAdd => {
                try self.collectionInsert(owner, first, if (brand.pairs()) second else .undefined);
                return receiver;
            },
            .mapGet, .mapHas, .setHas, .mapDelete, .setDelete, .weakGet, .weakMapHas, .weakMapDelete, .weakSetHas, .weakSetDelete => {
                const found = try self.collectionFind(owner, first);
                if (op == .mapGet or op == .weakGet) return if (found) |i| self.state.collection_entries[i].?.value else .undefined;
                if ((op == .mapDelete or op == .setDelete or op == .weakMapDelete or op == .weakSetDelete) and found != null) {
                    self.state.collection_entries[found.?] = null;
                    self.state.collections[owner.slot].?.len -= 1;
                }
                return .{ .boolean = found != null };
            },
            .mapClear, .setClear => {
                for (&self.state.collection_entries) |*slot| if (slot.*) |entry| {
                    if (entry.owner.identity(owner)) slot.* = null;
                };
                self.state.collections[owner.slot].?.len = 0;
                return .undefined;
            },
            .mapForEach, .setForEach => {
                if (first != .callable) return self.raiseNative(.TypeError);
                var visited: u64 = 0;
                while (true) {
                    try self.charge(true);
                    var next: ?CollectionEntry = null;
                    for (self.state.collection_entries) |slot| if (slot) |entry| {
                        if (entry.owner.identity(owner) and entry.serial > visited and
                            (next == null or entry.serial < next.?.serial)) next = entry;
                    };
                    const entry = next orelse break;
                    visited = entry.serial;
                    _ = try self.callFunction(first.callable, &.{ if (brand == .Map) entry.value else entry.key, entry.key, receiver }, second);
                }
                return .undefined;
            },
            else => unreachable,
        }
    }

    fn collectionSizeBrand(self: *Parser, p: Property) Error!?CollectionKind {
        if (p.key != .name or !std.mem.eql(u8, p.key.name.slice(), "size")) return null;
        var current: ?heap.Ref = p.object;
        for (0..heap.max_objects + 1) |_| {
            const ref = current orelse return null;
            for (self.state.collection_prototypes[0..2], 0..) |slot, i| {
                if (slot) |prototype| if (ref.identity(prototype)) return @fromBackingInt(@intCast(i));
            }
            current = try self.nextPrototype(ref);
        }
        return error.DepthLimit;
    }

    fn hasTest262Errors(self: *const Parser) bool {
        return if (self.host) |host| host.test262_errors else false;
    }

    fn allocateError(self: *Parser, class: heap.ErrorClass, prototype: ?heap.Ref) Error!heap.Ref {
        const ref = try self.state.objects.createError(class);
        if (prototype) |actual| try self.state.objects.setPrototype(ref, .{ .object = actual });
        return ref;
    }

    fn makeError(self: *Parser, class: heap.ErrorClass, args: []const Value) Error!Value {
        return self.makeErrorWithPrototype(class, args, null);
    }

    noinline fn makeErrorWithPrototype(self: *Parser, class: heap.ErrorClass, args: []const Value, prototype: ?heap.Ref) Error!Value {
        try self.checkStack();
        if (class == .AggregateError) return self.makeAggregateError(args, prototype);
        if (class == .SuppressedError) return self.makeSuppressedError(args, prototype);
        if (class == .Test262Error and !self.hasTest262Errors()) return error.MissingBinding;
        const msg: Value = if (args.len == 0) .undefined else args[0];
        const objects = &self.state.objects;
        const ref = try self.allocateError(class, prototype);
        const message_key = try heap.Key.fromAscii("message");
        if (class == .Test262Error) {
            try objects.put(ref, message_key, if (msg.truthy()) msg else .{ .string = .{} });
            return .{ .object = ref };
        }
        const options = if (args.len > 1) args[1] else .undefined;
        if (self.parser_dom_syntax) {
            // Preserve the existing separate DOM profile; admitting ordinary
            // Error cause accessors must not broaden host-side evaluation.
            if (msg != .undefined) try objects.put(ref, message_key, .{ .string = try self.jsString(msg) });
            if (options == .object) {
                const key = try heap.Key.fromAscii("cause");
                if (try objects.get(options.object, key)) |cause| try objects.put(ref, key, cause);
            }
            return .{ .object = ref };
        }
        if (msg == .object or options == .object) {
            if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
            defer self.native_dispatch_depth.leave();
            try self.initializeErrorFields(ref, msg, options);
        } else try self.initializeErrorFields(ref, msg, options);
        return .{ .object = ref };
    }

    fn defineErrorField(self: *Parser, owner: heap.Ref, key: []const u8, value: Value) Error!void {
        try self.applyOwnDescriptor(owner, try heap.Key.fromAscii(key), .{
            .value = value,
            .writable = true,
            .enumerable = false,
            .configurable = true,
        });
    }

    fn initializeErrorFields(self: *Parser, owner: heap.Ref, message: Value, options: Value) Error!void {
        if (message != .undefined) {
            if (message == .callable) return error.UnsupportedSyntax;
            const primitive = if (message == .object) try self.hostedOrdinaryPrimitive(message, .string) else message;
            try self.defineErrorField(owner, "message", .{ .string = try self.jsString(primitive) });
        }
        if (options == .callable) return error.UnsupportedSyntax;
        if (options == .object) {
            const key = try heap.Key.fromAscii("cause");
            const property: Property = .{ .object = options.object, .key = key };
            // One real HasProperty search followed by Get on the initial
            // receiver. A present undefined value is still installed.
            if (try self.locateProperty(property, false)) |found|
                try self.defineErrorField(owner, "cause", try self.getLocated(found, options.object));
        }
    }

    noinline fn makeAggregateError(self: *Parser, args: []const Value, prototype: ?heap.Ref) Error!Value {
        if (self.parser_dom_syntax) return error.UnsupportedSyntax;
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        const errors = if (args.len > 0) args[0] else .undefined;
        const message = if (args.len > 1) args[1] else .undefined;
        const options = if (args.len > 2) args[2] else .undefined;
        const owner = try self.allocateError(.AggregateError, prototype);
        try self.initializeErrorFields(owner, message, options);

        const iterator = switch (errors) {
            .object => try self.requiredSyncObjectIterator(errors),
            .string => try self.flattenableIterator(errors, true),
            .undefined, .null => return self.raiseNative(.TypeError),
            // Other primitive prototype lookup and callable iterator
            // objects remain outside the current ordinary realm profile.
            else => return error.UnsupportedSyntax,
        };
        // It is private while draining, so there is no observable
        // property installation or array access until all steps complete.
        const copy = try self.state.objects.create(.array);
        var index: u32 = 0;
        while (try self.setKeysStep(iterator)) |item| : (index += 1) {
            if (index == std.math.maxInt(u32)) return error.InvalidArrayLength;
            try self.state.objects.put(copy, .{ .index = index }, item);
        }
        try self.defineErrorField(owner, "errors", .{ .object = copy });
        return .{ .object = owner };
    }

    fn errorBrandPredicate(self: *Parser, value: Value) Error!Value {
        if (self.parser_dom_syntax) return error.UnsupportedSyntax;
        if (value != .object) return .{ .boolean = false };
        const brand = try self.state.objects.errorClass(value.object);
        // The harness-only Test262Error representation is not an
        // ECMAScript ErrorData slot. No user property or prototype is read.
        return .{ .boolean = if (brand) |native| native != .Test262Error else false };
    }

    fn errorRealmObserved(self: *const Parser) bool {
        return self.state.error_prototypes[@backingInt(heap.ErrorClass.Error)] != null;
    }

    noinline fn errorPrototype(self: *Parser, class: heap.ErrorClass) Error!heap.Ref {
        try self.checkStack();
        if (class == .Test262Error) return error.UnsupportedSyntax;
        const slot = &self.state.error_prototypes[@backingInt(class)];
        if (slot.*) |known| return known;
        const parent = if (class == .Error) try self.prototypeRoot(.ordinary) else try self.errorPrototype(.Error);
        const root = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(root, .{ .object = parent });
        try self.state.objects.seedIntrinsic(root, try heap.Key.fromAscii("constructor"), .{ .callable = CallableRef.errorConstructor(class) });
        try self.state.objects.seedIntrinsic(root, try heap.Key.fromAscii("name"), .{ .string = try String.init(@tagName(class)) });
        try self.state.objects.seedIntrinsic(root, try heap.Key.fromAscii("message"), .{ .string = .{} });
        if (class == .Error)
            try self.state.objects.seedIntrinsic(root, try heap.Key.fromAscii("toString"), intrinsicObject(.errorToString));
        slot.* = root;
        return root;
    }

    noinline fn errorPrototypeString(self: *Parser, receiver: Value) Error!Value {
        if (receiver == .callable) return error.UnsupportedSyntax;
        if (receiver != .object) return self.raiseNative(.TypeError);
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        const name = try self.propertyGet(.{ .object = receiver.object, .key = try heap.Key.fromAscii("name") });
        var label = if (name == .undefined) try String.init("Error") else try self.jsString(name);
        const message = try self.propertyGet(.{ .object = receiver.object, .key = try heap.Key.fromAscii("message") });
        const text = if (message == .undefined) String{} else try self.jsString(message);
        if (label.len == 0) return .{ .string = text };
        if (text.len != 0) {
            try label.append(": ");
            try label.append(text.slice());
        }
        return .{ .string = label };
    }

    fn errorString(self: *Parser, ref: heap.Ref, class: heap.ErrorClass) Error!String {
        // No unbounded implicit recursive coercion: nested object values and
        // own data shadowing of native coercion methods are outside this lane.
        const objects = &self.state.objects;
        if (try objects.get(ref, try heap.Key.fromAscii("toString")) != null or
            try objects.get(ref, try heap.Key.fromAscii("valueOf")) != null) return error.UnsupportedSyntax;
        const message = try objects.get(ref, try heap.Key.fromAscii("message")) orelse .undefined;
        if (message == .object) return error.UnsupportedSyntax;
        if (class == .Test262Error) {
            var out = try String.init("Test262Error: ");
            const value = try self.jsString(message);
            try out.append(value.slice());
            return out;
        }
        const name: Value = try objects.get(ref, try heap.Key.fromAscii("name")) orelse .{ .string = try String.init(@tagName(class)) };
        if (name == .object) return error.UnsupportedSyntax;
        var out = if (name == .undefined) try String.init("Error") else try self.jsString(name);
        if (message == .undefined) return out;
        const text = try self.jsString(message);
        if (out.len == 0) return text;
        if (text.len == 0) return out;
        try out.append(": ");
        try out.append(text.slice());
        return out;
    }

    fn jsString(self: *Parser, value: Value) Error!String {
        try self.checkStack();
        if (value == .object) {
            if (try self.state.objects.boxedPrimitive(value.object) != null)
                return self.jsString(try self.toPrimitiveValue(value, .string));
            if (try self.symbolPrimitiveOverride(value, "string")) |result| return self.jsString(result);
            const class = try self.state.objects.errorClass(value.object) orelse return error.UnsupportedSyntax;
            if (class != .Test262Error and self.errorRealmObserved())
                return self.jsString(try self.hostedOrdinaryPrimitive(value, .string));
            return self.errorString(value.object, class);
        }
        if (value != .bigint) return toString(value);
        var buf: [bigint_decimal_capacity]u8 = undefined;
        const bytes = try self.state.bigints.get(value.bigint);
        return String.init(try bigint_core.format(bytes, &buf, &self.budget));
    }

    fn uriCall(self: *Parser, operation: uri.Operation, args: []const Value) Error!Value {
        try self.charge(true);
        const first: Value = if (args.len == 0) .undefined else args[0];
        const primitive = try self.hostedOrdinaryPrimitive(first, .string);
        const input = try self.jsString(primitive);
        var out: String = .{};
        out.len = uri.run(operation, input.slice(), &out.buf, &self.budget) catch |err| switch (err) {
            error.MalformedUri => return self.raiseNative(.URIError),
            else => |other| return other,
        };
        return .{ .string = out };
    }

    // OrdinaryToPrimitive including real inherited property reads and
    // accessor/call side effects in the admitted heap.
    fn hostedOrdinaryPrimitive(self: *Parser, value: Value, hint: CoercionHint) Error!Value {
        if (value != .object) return value;
        if (try self.symbolPrimitiveOverride(value, @tagName(hint))) |primitive| return primitive;
        return self.ordinaryPrimitiveWithoutSymbol(value, hint);
    }

    fn ordinaryPrimitiveWithoutSymbol(self: *Parser, value: Value, hint: CoercionHint) Error!Value {
        try self.checkStack();
        if (value != .object) return value;
        const ref = value.object;
        const order = if (hint == .string) [_][]const u8{ "toString", "valueOf" } else [_][]const u8{ "valueOf", "toString" };
        for (order) |name| {
            // A materialized Object.prototype must not hide the methods of an
            // Array.prototype that is still virtual.
            if (self.state.object_prototype != null and self.state.array_prototype == null and
                (try self.actualPrototypeRoots(ref)).array) _ = try self.prototypeRoot(.array);
            const p: Property = .{ .object = ref, .key = try heap.Key.fromAscii(name) };
            if (try self.locateProperty(p, false)) |prop| native: {
                if (try self.hasVirtualPrimitiveMethod(ref, prop)) break :native;
                const method = if (!prop.accessor) prop.value else if (prop.getter == .undefined) .undefined else try self.callFunction(prop.getter.callable, &.{}, value);
                if (method != .callable) continue;
                const converted = try self.callFunction(method.callable, &.{}, value);
                if (converted != .object and converted != .callable) return converted;
                continue;
            }
            const roots = try self.actualPrototypeRoots(ref);
            if (!roots.object) continue;
            const boxed = try self.state.objects.boxedPrimitive(ref);
            const virtual_box = if (boxed) |primitive|
                if (try self.hasLiveWrapperPrototype(ref, primitive)) null else primitive
            else
                null;
            if (std.mem.eql(u8, name, "valueOf")) {
                if (virtual_box) |primitive| return primitive;
                continue;
            }
            if (virtual_box) |primitive| return .{ .string = try self.jsString(primitive) };
            if (roots.array) return self.arrayMember(ref, .toString, &.{});
            if (try self.state.objects.errorClass(ref)) |class| return .{ .string = try self.errorString(ref, class) };
            return .{ .string = try String.init("[object Object]") };
        }
        return self.raiseNative(.TypeError);
    }

    fn stringFailure(self: *Parser, class: heap.ErrorClass) Error {
        self.thrown = self.makeError(class, &.{}) catch |err| return err;
        return error.ScriptThrow;
    }

    fn constructStringUnits(self: *Parser, args: []const Value, code_points: bool) Error!Value {
        var result: String = .{};
        for (args) |arg| {
            try self.charge(true);
            if (arg == .callable) return error.UnsupportedSyntax;
            const primitive = if (arg == .object) try self.boxedCoercion(arg, .number) else arg;
            if (primitive == .bigint) return self.stringFailure(.TypeError);
            const n = try toNumber(primitive);
            const cp: u21 = if (code_points) conversion: {
                if (!std.math.isFinite(n) or n < 0 or n > 0x10ffff or @trunc(n) != n)
                    return self.stringFailure(.RangeError);
                break :conversion @intFromFloat(n);
            } else @as(u16, @truncate(@as(u32, @bitCast(toInt32(n)))));
            const bytes = string_units.encode(cp) catch return error.InvalidString;
            try result.append(bytes.slice());
        }
        return .{ .string = result };
    }

    fn fixtureArraySame(self: *Parser, a: Value, b: Value) Error!bool {
        if (a != .object or b != .object) return error.UnsupportedSyntax;
        if (self.uint8View(a.object) != null or self.uint8View(b.object) != null)
            return self.fixtureTypedArraySame(a.object, b.object);
        const heap_view = &self.state.objects;
        if (try heap_view.kind(a.object) != .array or try heap_view.kind(b.object) != .array)
            return error.UnsupportedSyntax;
        const len = try heap_view.length(a.object);
        if (len != try heap_view.length(b.object)) return false;
        const view: View = .{ .store = &self.state.bigints };
        for (0..len) |i| {
            try self.charge(true);
            const key: heap.Key = .{ .index = @intCast(i) };
            const left = try heap_view.get(a.object, key) orelse .undefined;
            const right = try heap_view.get(b.object, key) orelse .undefined;
            if (!try view.same(left, right)) return false;
        }
        return true;
    }

    fn fixtureTypedArraySame(self: *Parser, a: heap.Ref, b: heap.Ref) Error!bool {
        const length = try heap.Key.fromAscii("length");
        const left_len: Property = .{ .object = a, .key = length };
        const right_len = try self.propertyGet(.{ .object = b, .key = length });
        const left_length = try self.propertyGet(left_len);
        if (left_length == .number and right_len == .number) {
            if (left_length.number != right_len.number) return false;
        } else if (!try (View{ .store = &self.state.bigints }).same(left_length, right_len)) return false;
        const view: View = .{ .store = &self.state.bigints };
        var i: u32 = 0;
        while (@as(f64, @floatFromInt(i)) < try self.ordinaryNumber(try self.propertyGet(left_len))) : (i += 1) {
            try self.charge(true);
            const key: heap.Key = .{ .index = i };
            const right = try self.propertyGet(.{ .object = b, .key = key });
            const left = try self.propertyGet(.{ .object = a, .key = key });
            if (!try view.same(right, left)) return false;
        }
        return true;
    }

    fn fixtureAssertThrows(self: *Parser, args: []const Value) Error!Value {
        const host = self.host orelse return error.HostRejected;
        const verdict = host.fixture_heap_verdict orelse return error.HostRejected;
        if (args.len < 2 or args.len > 3 or args[0] != .callable or args[1] != .callable)
            return error.HostRejected;
        const expected = args[0].callable.errorClass();
        const pending = self.thrown;
        defer self.thrown = pending;
        // Execute the real function; only a branded language throw counts.
        // A resource refusal or generic host failure must propagate as itself.
        const pass = pass: {
            _ = self.callFunction(args[1].callable, &.{}, .undefined) catch |err| switch (err) {
                error.BigIntTypeError, error.SymbolTypeError => break :pass expected == .TypeError,
                error.BigIntRangeError => break :pass expected == .RangeError,
                error.ScriptThrow => {
                    if (self.thrown != .object) break :pass false;
                    const thrown = self.thrown.object;
                    if (expected) |native| break :pass try self.state.objects.errorClass(thrown) == native and
                        try self.state.objects.prototype(thrown) == .standard;
                    const ctor = try self.propertyGet(.{ .object = thrown, .key = try heap.Key.fromAscii("constructor") });
                    break :pass ctor == .callable and std.meta.eql(ctor.callable, args[0].callable);
                },
                else => return err,
            };
            break :pass false;
        };
        return if (verdict(host.ctx, pass)) .undefined else error.HostRejected;
    }

    /// ToPrimitive with number hint for the existing ordinary data-property
    /// heap. Own callable conversions use the real receiver and can throw.
    /// Prototype mutation and Symbols remain outside the heap's scope.
    fn mathArgumentPrimitive(self: *Parser, value: Value) Error!Value {
        if (value != .object) return value;
        if (try self.state.objects.boxedPrimitive(value.object) != null) return self.toPrimitiveValue(value, .number);
        if (try self.symbolPrimitiveOverride(value, "number")) |primitive| return primitive;
        const ref = value.object;
        const objects = &self.state.objects;
        const roots = try self.actualPrototypeRoots(ref);
        const methods = [_][]const u8{ "valueOf", "toString" };
        for (methods, 0..) |name, index| {
            if (try self.locateProperty(.{ .object = ref, .key = try heap.Key.fromAscii(name) }, false)) |located| native: {
                if (try self.hasVirtualPrimitiveMethod(ref, located)) break :native;
                const own = located.value;
                if (own != .callable) continue;
                const converted = try self.callFunction(own.callable, &.{}, value);
                if (converted != .object and converted != .callable) return converted;
                continue;
            }
            if (!roots.object) continue;
            if (index == 0) continue;
            if (roots.array) return self.arrayMember(ref, .toString, &.{});
            if (try objects.errorClass(ref) != null) return error.UnsupportedSyntax;
            return .{ .string = try String.init("[object Object]") };
        }
        return self.raiseNative(.TypeError);
    }

    fn arraySumPrecise(self: *Parser, input: Value) Error!Value {
        var sum: ExactSum = .{};
        if (input == .string) {
            if (input.string.len != 0) return self.raiseNative(.TypeError);
            return .{ .number = sum.finish() };
        }
        if (input != .object) return self.raiseNative(.TypeError);
        // Plain arrays carry the native value iterator. No Symbol-keyed
        // override or user-provided iterator is represented by this heap.
        if (try self.state.objects.kind(input.object) != .array or !(try self.actualPrototypeRoots(input.object)).array)
            return self.raiseNative(.TypeError);
        const len = try self.state.objects.length(input.object);
        for (0..len) |index| {
            try self.charge(true);
            const item = (try self.arrayElement(input.object, @intCast(index))) orelse .undefined;
            if (item != .number) return self.raiseNative(.TypeError);
            sum.add(item.number);
        }
        return .{ .number = sum.finish() };
    }

    fn rawTemplateObject(self: *Parser, value: Value) Error!heap.Ref {
        return switch (value) {
            .object => value.object,
            .null, .undefined => return self.stringFailure(.TypeError),
            .callable => return error.UnsupportedSyntax,
            else => try self.boxPrimitive(value),
        };
    }

    fn stringRaw(self: *Parser, template: Value, substitutions: []const Value) Error!Value {
        const cooked = try self.rawTemplateObject(template);
        const raw = try self.rawTemplateObject(try self.propertyGet(.{ .object = cooked, .key = try heap.Key.fromAscii("raw") }));
        const count_input = try self.propertyGet(.{ .object = raw, .key = try heap.Key.fromAscii("length") });
        const count_primitive = try self.hostedOrdinaryPrimitive(count_input, .number);
        if (count_primitive == .bigint) return self.stringFailure(.TypeError);
        if (count_primitive == .callable) return error.UnsupportedSyntax;
        const count_number = try toNumber(count_primitive);
        if (std.math.isNan(count_number) or count_number <= 0) return .{ .string = .{} };
        const count: u64 = @intFromFloat(@min(@trunc(count_number), 9007199254740991));
        var out: String = .{};
        for (0..count) |i| {
            try self.charge(true);
            const key: heap.Key = if (i < std.math.maxInt(u32)) .{ .index = @intCast(i) } else key: {
                var storage: [20]u8 = undefined;
                const numeric_name = std.fmt.bufPrint(&storage, "{d}", .{i}) catch unreachable;
                break :key try heap.Key.fromAscii(numeric_name);
            };
            const value = try self.propertyGet(.{ .object = raw, .key = key });
            const segment = try self.jsString(try self.hostedOrdinaryPrimitive(value, .string));
            try out.append(segment.slice());
            if (i + 1 < count and i < substitutions.len) {
                try self.charge(true);
                const substitution = try self.jsString(try self.hostedOrdinaryPrimitive(substitutions[i], .string));
                try out.append(substitution.slice());
            }
        }
        return .{ .string = out };
    }

    fn builtin(self: *Parser, path: []const u8, args: []const Value) Error!?Value {
        try self.checkStack();
        if (self.parser_dom_syntax)
            for (args) |value| if (value == .object and self.domBrand(value.object) != null) return error.HostRejected;
        if (std.mem.eql(u8, path, "String.fromCharCode")) return try self.constructStringUnits(args, false);
        if (std.mem.eql(u8, path, "String.fromCodePoint")) return try self.constructStringUnits(args, true);
        if (std.mem.eql(u8, path, "assert.throws")) return try self.fixtureAssertThrows(args);
        const first: Value = if (args.len > 0) args[0] else .undefined;
        const second: Value = if (args.len > 1) args[1] else .undefined;
        if (std.mem.eql(u8, path, "String.raw")) return try self.stringRaw(first, if (args.len == 0) &.{} else args[1..]);
        if (std.mem.eql(u8, path, "Math.sumPrecise")) return try self.arraySumPrecise(first);
        const compare_fixture = std.mem.eql(u8, path, "compareArray");
        const assert_fixture = std.mem.eql(u8, path, "assert.compareArray");
        const is_same = std.mem.eql(u8, path, "assert.sameValue");
        const not_same = std.mem.eql(u8, path, "assert.notSameValue");
        if ((is_same or not_same) and (first == .object or second == .object or first == .callable or second == .callable or first == .symbol or second == .symbol)) {
            const host = self.host orelse return error.HostRejected;
            const verdict = host.fixture_heap_verdict orelse return error.HostRejected;
            if (args.len < 2 or args.len > 3) return error.HostRejected;
            if (args.len == 3 and args[2] != .string and args[2] != .undefined) return error.UnsupportedSyntax;
            const equal = try (View{ .store = &self.state.bigints }).same(first, second);
            if (!verdict(host.ctx, equal == is_same)) return error.HostRejected;
            return .undefined;
        }
        if (compare_fixture or assert_fixture) {
            const host = self.host orelse return error.HostRejected;
            const verdict = host.fixture_heap_verdict orelse return error.HostRejected;
            if (args.len < 2 or args.len > (if (assert_fixture) @as(usize, 3) else 2)) return error.HostRejected;
            if (args.len == 3 and args[2] != .string and args[2] != .undefined) return error.UnsupportedSyntax;
            const equal = try self.fixtureArraySame(first, second);
            if (compare_fixture) return .{ .boolean = equal };
            if (!verdict(host.ctx, equal)) return error.HostRejected;
            return .undefined;
        }
        const store = &self.state.bigints;
        if (std.mem.eql(u8, path, "Object")) return try self.makeBox(.Object, args);
        if (std.mem.eql(u8, path, "Number")) return .{ .number = if (args.len == 0) 0 else try self.convertedNumber(first) };
        if (std.mem.eql(u8, path, "String")) return .{ .string = if (args.len == 0) .{} else if (first == .symbol) try self.symbolText(first.symbol) else try self.jsString(first) };
        if (std.mem.lastIndexOfScalar(u8, path, '.')) |dot| {
            const receiver_path = path[0..dot];
            const member = path[dot + 1 ..];
            if (std.meta.stringToEnum(number_decimal.Mode, member)) |method| {
                if (std.mem.eql(u8, receiver_path, "Number.prototype"))
                    return try self.numberDecimalMethod(.{ .number = 0 }, method, args);
                if (numberConstant(receiver_path)) |constant|
                    return try self.numberDecimalMethod(constant, method, args);
            }
            const number_method_prefix = "Number.prototype.";
            if (std.mem.startsWith(u8, receiver_path, number_method_prefix)) {
                if (std.meta.stringToEnum(number_decimal.Mode, receiver_path[number_method_prefix.len..])) |method| {
                    if (std.mem.eql(u8, member, "call"))
                        return try self.numberDecimalMethod(first, method, args[@min(args.len, 1)..]);
                    if (std.mem.eql(u8, member, "hasOwnProperty")) {
                        const key = try self.propertyKey(first);
                        return .{ .boolean = key == .name and (key.isLength() or std.mem.eql(u8, key.name.slice(), "name")) };
                    }
                }
            }
        }
        if (std.mem.endsWith(u8, path, ".call")) {
            const sep = std.mem.indexOf(u8, path, ".prototype.") orelse path.len;
            if (sep < path.len -| (".prototype.".len + ".call".len)) {
                const method = path[sep + ".prototype.".len .. path.len - ".call".len];
                if (boxedConstructor(path[0..sep])) |kind| {
                    if (kind != .Object) {
                        if (std.meta.stringToEnum(BoxMethod, method)) |intrinsic|
                            return try self.primitiveBoxMethod(kind, first, intrinsic, args[@min(1, args.len)..]);
                    }
                }
            }
        }
        // The intrinsic Number.prototype has its own [[NumberData]] +0.
        // Global numeric constants are primitive receivers, not global calls.
        if (std.mem.lastIndexOfScalar(u8, path, '.')) |last| {
            if (std.meta.stringToEnum(BoxMethod, path[last + 1 ..])) |method| {
                const root = path[0..last];
                if (std.mem.eql(u8, root, "Number.prototype"))
                    return try self.primitiveBoxMethod(.Number, .{ .number = 0 }, method, args);
                if (numberConstant(root)) |val|
                    return try self.primitiveBoxMethod(.Number, val, method, args);
            }
        }
        if (std.mem.eql(u8, path, "Array")) return try self.makeArray(args, true);
        if (std.mem.eql(u8, path, "Array.of")) return try self.makeArray(args, false);
        if (std.mem.eql(u8, path, "Array.from")) return try self.arrayFrom(first, second, if (args.len > 2) args[2] else .undefined, null);
        if (std.mem.startsWith(u8, path, "Array.prototype.") and std.mem.endsWith(u8, path, ".call")) {
            const method = std.meta.stringToEnum(ArrayMember, path["Array.prototype.".len .. path.len - ".call".len]) orelse
                return error.UnsupportedSyntax;
            return try self.arrayMethodOnValue(first, method, args[@min(args.len, 1)..]);
        }
        if (std.meta.stringToEnum(heap.ErrorClass, path)) |class| return try self.makeError(class, args);
        if (std.mem.eql(u8, path, "Array.isArray"))
            return .{ .boolean = first == .object and try self.state.objects.kind(first.object) == .array };
        if (self.host) |host| if (host.test262_property_helper) {
            if (std.mem.eql(u8, path, "verifyProperty")) return try self.fixtureVerifyProperty(args, host);
            if (std.meta.stringToEnum(DescriptorCheck, path)) |kind| return try self.fixtureDescriptorCheck(kind, args, host);
        };
        if (std.mem.eql(u8, path, "Object.getOwnPropertyDescriptors")) return try self.objectDescriptors(first);
        if (std.mem.eql(u8, path, "Object.getOwnPropertyDescriptor")) return try self.getOwnPropertyDescriptor(first, second);
        if (std.mem.eql(u8, path, "JSON.parse")) return try self.jsonParse(first, second);
        if (std.mem.eql(u8, path, "JSON.stringify")) return try self.jsonStringify(first, second, if (args.len > 2) args[2] else .undefined);
        if (std.mem.eql(u8, path, "Object.assign")) return try self.objectAssign(first, args[@min(args.len, 1)..]);
        if (std.mem.eql(u8, path, "Object.fromEntries")) return try self.objectFromEntries(first);
        if (std.mem.eql(u8, path, "Object.groupBy")) return try self.objectGroupBy(first, second);
        if (std.mem.eql(u8, path, "Object.values")) return try self.objectValues(first, false);
        if (std.mem.eql(u8, path, "Object.entries")) return try self.objectValues(first, true);
        if (std.mem.eql(u8, path, "Object.create")) {
            if (first != .object and first != .null) return try self.raiseNative(.TypeError);
            const ref = try self.state.objects.create(.ordinary);
            try self.state.objects.setPrototype(ref, if (first == .object) .{ .object = first.object } else .none);
            const result: Value = .{ .object = ref };
            return if (second == .undefined) result else try self.defineProperties(result, second);
        }
        if (std.mem.eql(u8, path, "Object.getPrototypeOf")) {
            if (first == .undefined or first == .null) return try self.raiseNative(.TypeError);
            if (first == .callable and isClassCallable(first.callable)) {
                const base = (try self.classRecord(first.callable)).parent orelse return error.UnsupportedSyntax;
                return .{ .callable = base };
            }
            if (first == .callable and (self.state.function_owners[@backingInt(FunctionOp.proto)] != null or
                fullyBackedOrdinaryCallable(first.callable) or isTypedArrayConstructor(first.callable) or
                first.callable.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base) != null or
                first.callable.methodAs(FunctionOp, CallableRef.function_native_base) != null))
            {
                if (try self.callableParent(first.callable)) |parent| return .{ .callable = parent };
                return .{ .object = try self.prototypeRoot(.ordinary) };
            }
            if (first == .symbol) return .{ .object = try self.symbolPrototype() };
            if (try self.wrapperPrototype(first)) |root| return .{ .object = root };
            if (first != .object) return error.UnsupportedSyntax;
            return try self.currentPrototype(first.object);
        }
        if (std.mem.eql(u8, path, "Object.setPrototypeOf")) return try self.objectSetPrototype(first, second);
        if (std.mem.eql(u8, path, "Object.defineProperty"))
            return try self.defineProperty(first, second, if (args.len > 2) args[2] else .undefined);
        if (std.mem.eql(u8, path, "Object.defineProperties")) return try self.defineProperties(first, second);
        if (std.mem.eql(u8, path, "Object.getOwnPropertySymbols")) {
            if (first == .undefined or first == .null) return try self.raiseNative(.TypeError);
            const result = try self.state.objects.create(.array);
            if (first != .object and first != .callable) return .{ .object = result };
            const owner = try self.ordinaryDescriptorTarget(first);
            var keys: [heap.max_own_keys]heap.Key = undefined;
            var i: u32 = 0;
            for (try self.exoticOwnKeys(owner, false, &keys)) |key| {
                if (key != .symbol) continue;
                try self.putOwn(result, .{ .index = i }, .{ .symbol = key.symbol });
                i += 1;
            }
            return .{ .object = result };
        }
        if (std.mem.eql(u8, path, "Object.getOwnPropertyNames")) return try self.objectOwnKeys(first, false);
        if (std.mem.eql(u8, path, "Object.keys")) return try self.objectOwnKeys(first, true);
        if (std.mem.startsWith(u8, path, "Object.")) {
            if (std.meta.stringToEnum(IntegrityOperation, path["Object.".len..])) |operation|
                return try self.objectIntegrity(first, operation);
        }
        if (std.mem.eql(u8, path, "Object.hasOwn")) {
            // Unlike the prototype methods, ToObject precedes ToPropertyKey.
            if (first == .undefined or first == .null) return try self.raiseNative(.TypeError);
            return try self.ownPropertyPredicate(first, try self.propertyKey(second), false);
        }
        if (std.mem.eql(u8, path, "Boolean")) return .{ .boolean = first.truthy() };
        if (std.mem.eql(u8, path, "Object.is")) return .{ .boolean = try (View{ .store = store }).same(first, second) };
        const op_kind = std.meta.stringToEnum(Builtin, path);
        if (op_kind) |op| switch (op) {
            .@"Number.isNaN", .@"Number.isFinite", .@"Number.isInteger", .@"Number.isSafeInteger" => if (first == .object) return .{ .boolean = false },
            else => {},
        };
        if (op_kind) |op| {
            if (std.mem.startsWith(u8, path, "Math.")) {
                var coerced: [max_args]Value = undefined;
                const wanted: usize = switch (op) {
                    .@"Math.min", .@"Math.max", .@"Math.hypot" => args.len,
                    .@"Math.pow", .@"Math.imul", .@"Math.atan2" => @min(2, args.len),
                    else => @min(1, args.len),
                };
                for (args[0..wanted], 0..) |input, i| {
                    const primitive = try self.mathArgumentPrimitive(input);
                    if (primitive == .bigint) return error.BigIntTypeError;
                    if (primitive == .callable) return error.UnsupportedSyntax;
                    coerced[i] = primitive;
                }
                return invokeBuiltin(path, coerced[0..wanted]);
            }
            if (op == .isNaN or op == .isFinite or
                op == .parseInt or op == .parseFloat or op == .@"Number.parseInt" or op == .@"Number.parseFloat")
            {
                var coerced: [max_args]Value = undefined;
                const wanted: usize = switch (op) {
                    .@"Math.min", .@"Math.max", .@"Math.hypot" => args.len,
                    .@"Math.pow", .@"Math.imul", .parseInt, .@"Number.parseInt" => @min(2, args.len),
                    else => @min(1, args.len),
                };
                var changed = false;
                for (args[0..wanted], 0..) |value, i| {
                    const string_hint = i == 0 and (op == .parseInt or op == .parseFloat or
                        op == .@"Number.parseInt" or op == .@"Number.parseFloat");
                    coerced[i] = if (value == .object) try self.boxedCoercion(value, if (string_hint) .string else .number) else value;
                    changed = changed or value == .object;
                }
                if (changed) return self.builtin(path, coerced[0..wanted]);
            }
        }
        if (op_kind != null or std.mem.eql(u8, path, "BigInt") or
            std.mem.eql(u8, path, "BigInt.asIntN") or std.mem.eql(u8, path, "BigInt.asUintN"))
        {
            for (args) |arg| if (arg == .object or arg == .callable) return error.UnsupportedSyntax;
        }
        const signed_width = std.mem.eql(u8, path, "BigInt.asIntN");
        if (signed_width or std.mem.eql(u8, path, "BigInt.asUintN")) {
            if (first == .bigint) return error.BigIntTypeError;
            const n = try toNumber(first);
            const i = if (std.math.isNan(n)) 0 else @trunc(n);
            if (!std.math.isFinite(i) or i < 0 or i > 9007199254740991) return error.BigIntRangeError;
            const width: u64 = @intFromFloat(i);
            const ref = switch (second) {
                .bigint => |v| v,
                .boolean => |v| try bigint_core.fromNumber(store, if (v) 1 else 0),
                .string => |v| (try self.stringBigInt(v.slice())) orelse return error.InvalidBigInt,
                else => return error.BigIntTypeError,
            };
            return .{ .bigint = try bigint_core.wrap(store, try store.get(ref), width, signed_width, &self.budget) };
        }
        if (std.mem.eql(u8, path, "BigInt")) {
            return switch (first) {
                .bigint => first,
                .number => |v| .{ .bigint = try bigint_core.fromNumber(store, v) },
                .boolean => |v| .{ .bigint = try bigint_core.fromNumber(store, if (v) 1 else 0) },
                .string => |v| .{ .bigint = (try self.stringBigInt(v.slice())) orelse return error.InvalidBigInt },
                else => error.BigIntTypeError,
            };
        }
        const op = std.meta.stringToEnum(Builtin, path) orelse return null;
        if (first != .bigint and second != .bigint and op != .@"Math.min" and op != .@"Math.max" and op != .@"Math.hypot")
            return invokeBuiltin(path, args);
        switch (op) {
            .Number => if (first == .bigint) return .{ .number = (try store.get(first.bigint)).toFloat(f64, .nearest_even)[0] },
            .String => if (first == .bigint) return .{ .string = try self.jsString(first) },
            .Boolean => return .{ .boolean = first.truthy() },
            .@"Object.is" => return .{ .boolean = try (View{ .store = store }).same(first, second) },
            .parseInt, .@"Number.parseInt" => {
                if (second == .bigint) return error.BigIntTypeError;
                const text = try self.jsString(first);
                return .{ .number = parseInteger(text.slice(), toInt32(try toNumber(second))) };
            },
            .parseFloat, .@"Number.parseFloat" => {
                const text = try self.jsString(first);
                const input = trimStart(text.slice());
                return .{ .number = floatFromText(input[0..decimalPrefix(input)]) };
            },
            .@"Number.isNaN", .@"Number.isFinite", .@"Number.isInteger", .@"Number.isSafeInteger" => {
                if (first == .bigint) return .{ .boolean = false };
            },
            .@"Math.min", .@"Math.max", .@"Math.hypot" => {
                for (args) |value| if (value == .bigint) return error.BigIntTypeError;
            },
            .@"Math.pow", .@"Math.imul", .@"Math.atan2" => if (first == .bigint or second == .bigint) return error.BigIntTypeError,
            else => if (first == .bigint) return error.BigIntTypeError,
        }
        // Non-variadic builtins ignore extraneous arguments.
        return invokeBuiltin(path, args);
    }

    fn compareBigOther(self: *Parser, a: bigint_core.Ref, other: Value) Error!?std.math.Order {
        const store = &self.state.bigints;
        if (other == .string) {
            const ref = (try self.stringBigInt(other.string.slice())) orelse return null;
            return (try store.get(a)).order(try store.get(ref));
        }
        return bigint_core.compareNumber(try store.get(a), try toNumber(other));
    }

    fn bin(self: *Parser, op: Kind, a: Value, b: Value) Error!Value {
        try self.checkStack();
        if (op == .in) {
            if (b != .object) return error.InvalidOperands;
            return .{ .boolean = try self.propertyHas(.{ .object = b.object, .key = try self.propertyKey(a) }, false) };
        }
        if ((a == .symbol or b == .symbol) and a != .object and b != .object) {
            const equal = Value.equal(a, b);
            return switch (op) {
                .eq, .loose_eq => .{ .boolean = equal },
                .neq, .loose_neq => .{ .boolean = !equal },
                else => error.SymbolTypeError,
            };
        }
        if (a == .callable or b == .callable) {
            const equal = Value.equal(a, b);
            return switch (op) {
                .eq => .{ .boolean = equal },
                .neq => .{ .boolean = !equal },
                .loose_eq, .loose_neq => if ((a == .callable and (b == .callable or b == .object or b == .null or b == .undefined)) or
                    (b == .callable and (a == .object or a == .null or a == .undefined)))
                    .{ .boolean = if (op == .loose_eq) equal else !equal }
                else
                    error.UnsupportedSyntax,
                else => error.UnsupportedSyntax,
            };
        }
        if (a == .object or b == .object) {
            const no_coercion = op == .eq or op == .neq or ((op == .loose_eq or op == .loose_neq) and
                ((a == .object and b == .object) or a == .null or a == .undefined or b == .null or b == .undefined));
            if (!no_coercion) {
                const hint: CoercionHint = if (op == .plus or op == .loose_eq or op == .loose_neq) .default else .number;
                const left = if (a == .object) try self.toPrimitiveValue(a, hint) else a;
                const right = if (b == .object) try self.toPrimitiveValue(b, hint) else b;
                return self.bin(op, left, right);
            }
            const equal = Value.equal(a, b);
            return switch (op) {
                .eq => .{ .boolean = equal },
                .neq => .{ .boolean = !equal },
                .plus => if (a == .string or b == .string) blk: {
                    var text = try self.jsString(a);
                    const term = try self.jsString(b);
                    try text.append(term.slice());
                    break :blk .{ .string = text };
                } else error.UnsupportedSyntax,
                .loose_eq, .loose_neq => if ((a == .object and b == .object) or
                    a == .null or a == .undefined or b == .null or b == .undefined)
                    .{ .boolean = if (op == .loose_eq) equal else !equal }
                else
                    error.UnsupportedSyntax,
                else => error.UnsupportedSyntax,
            };
        }
        if (a != .bigint and b != .bigint) return binary(op, a, b);
        const store = &self.state.bigints;
        switch (op) {
            .eq, .neq => {
                const eq = try (View{ .store = store }).same(a, b);
                return .{ .boolean = if (op == .eq) eq else !eq };
            },
            .loose_eq, .loose_neq => {
                const eq = if (a == .bigint and b == .bigint)
                    try (View{ .store = store }).same(a, b)
                else blk: {
                    const other = if (a == .bigint) b else a;
                    if (other == .undefined or other == .null) break :blk false;
                    break :blk (try self.compareBigOther(if (a == .bigint) a.bigint else b.bigint, other)) == .eq;
                };
                return .{ .boolean = if (op == .loose_eq) eq else !eq };
            },
            .less, .greater, .le, .ge => {
                const order = if (a == .bigint and b == .bigint)
                    (try store.get(a.bigint)).order(try store.get(b.bigint))
                else if (a == .bigint)
                    (try self.compareBigOther(a.bigint, b)) orelse return .{ .boolean = false }
                else
                    ((try self.compareBigOther(b.bigint, a)) orelse return .{ .boolean = false }).invert();
                return .{ .boolean = switch (op) {
                    .less => order == .lt,
                    .greater => order == .gt,
                    .le => order != .gt,
                    .ge => order != .lt,
                    else => unreachable,
                } };
            },
            .plus => if (a == .string or b == .string) {
                var left = try self.jsString(a);
                const right = try self.jsString(b);
                try left.append(right.slice());
                return .{ .string = left };
            },
            else => {},
        }
        if (a != .bigint or b != .bigint or op == .ushr) return error.BigIntTypeError;
        const kind: bigint_core.Operator = switch (op) {
            .plus => .add,
            .minus => .sub,
            .mul => .mul,
            .div => .div,
            .rem => .rem,
            .power => .power,
            .bit_and => .bit_and,
            .bit_or => .bit_or,
            .bit_xor => .bit_xor,
            .shl => .shl,
            .shr => .shr,
            else => return error.UnsupportedSyntax,
        };
        return .{ .bigint = try bigint_core.apply(store, kind, try store.get(a.bigint), try store.get(b.bigint), &self.budget) };
    }

    const Property = struct {
        object: heap.Ref,
        key: heap.Key,
        primitive_receiver: ?Value = null,
        callable_receiver: ?CallableRef = null,
    };

    fn identifierName(tok: Token) bool {
        if (tok.bytes.len == 0 or std.ascii.isDigit(tok.bytes[0])) return false;
        for (tok.bytes) |c| if (!nameContinue(c)) return false;
        return true;
    }

    fn optionalPropertyIdentifier(token: Token) Error!heap.Key {
        if (token.kind != .escaped_name) {
            if (!identifierName(token)) return error.InvalidSyntax;
            return heap.Key.fromAscii(token.bytes);
        }
        if (token.bytes.len > max_string - 2) return error.NameLimit;
        // Reuse the checked Unicode escape decoder for the lexically verified
        // identifier; only the VM's already-modeled ASCII IdentifierName
        // character classes are admitted here.
        var quoted: [max_string]u8 = undefined;
        quoted[0] = '"';
        @memcpy(quoted[1 .. token.bytes.len + 1], token.bytes);
        quoted[token.bytes.len + 1] = '"';
        const name = try decode(quoted[0 .. token.bytes.len + 2], true);
        for (name.slice(), 0..) |c, n| {
            if (c >= 0x80) return error.UnsupportedSyntax;
            if (!nameContinue(c) or (n == 0 and std.ascii.isDigit(c))) return error.InvalidSyntax;
        }
        return heap.Key.fromAscii(name.slice());
    }

    fn bindingValue(self: *Parser, maybe_index: ?usize) Error!Value {
        const cell = self.bindingCell(maybe_index orelse return error.MissingBinding);
        if (!cell.initialized) {
            if (cell.enumeration_lexical) return self.raiseNative(.ReferenceError);
            return error.MissingBinding;
        }
        return cell.value;
    }

    fn propertyKey(self: *Parser, value: Value) Error!heap.Key {
        if (value == .callable) return error.UnsupportedSyntax;
        if (value == .symbol) return .{ .symbol = value.symbol };
        const primitive = if (value == .object) try self.stringPropertyPrimitive(value) else value;
        if (primitive == .symbol) return .{ .symbol = primitive.symbol };
        const text = try self.jsString(primitive);
        return heap.Key.fromJsString(text.slice());
    }

    fn symbolPrimitiveOverride(self: *Parser, value: Value, hint: []const u8) Error!?Value {
        if (value != .object) return null;
        if (self.state.symbol_prototype == null and self.state.date_prototype == null and
            try self.state.objects.dateValue(value.object) == null) return null;
        const hook: Property = .{ .object = value.object, .key = .{ .symbol = @backingInt(SymbolName.toPrimitive) } };
        const present = (try self.locateProperty(hook, false)) orelse return null;
        const method = try self.getLocated(present, value.object);
        if (method == .undefined or method == .null) return null;
        if (method != .callable) return self.raiseNativeException(.TypeError);
        const result = try self.callFunction(method.callable, &.{.{ .string = try String.init(hint) }}, value);
        if (result == .object or result == .callable) return self.raiseNativeException(.TypeError);
        return result;
    }

    fn stringPropertyPrimitive(self: *Parser, object: Value) Error!Value {
        const owner = object.object;
        if (try self.state.objects.boxedPrimitive(owner) != null) return self.toPrimitiveValue(object, .string);
        const kind = try self.state.objects.kind(owner);
        if (try self.symbolPrimitiveOverride(object, "string")) |primitive| return primitive;
        for ([_][]const u8{ "toString", "valueOf" }) |method| {
            const key = try heap.Key.fromAscii(method);
            const place: Property = .{ .object = owner, .key = key };
            if (try self.locateProperty(place, false)) |part| native: {
                if (try self.hasVirtualPrimitiveMethod(owner, part)) break :native;
                const f = try self.getLocated(part, owner);
                if (f != .callable) continue;
                const result = try self.callFunction(f.callable, &.{}, object);
                if (result != .object and result != .callable) return result;
                continue;
            }
            if (!(try self.actualPrototypeRoots(owner)).object) continue;
            // Native Object.prototype.toString applies here only to an
            // ordinary object without boxed, Array, Error, or other slots.
            if (kind != .ordinary or try self.state.objects.errorClass(owner) != null)
                return error.UnsupportedSyntax;
            if (std.mem.eql(u8, method, "toString"))
                return .{ .string = try String.init("[object Object]") };
        }
        return self.raiseNativeException(.TypeError);
    }

    fn nextPropertyKey(self: *Parser, active: bool) Error!heap.Key {
        if (try self.eat(.dot)) {
            const name = try self.advance();
            if (!identifierName(name)) return error.InvalidSyntax;
            return heap.Key.fromAscii(name.bytes);
        }
        _ = try self.need(.lbracket);
        const key = try self.sequenceExpression(active);
        _ = try self.need(.rbracket);
        if (!active) return .{ .index = 0 };
        return self.propertyKey(key);
    }

    const ObjectIntrinsic = enum {
        Object,
        Array,
        hasOwnProperty,
        propertyIsEnumerable,
        isPrototypeOf,
        toString,
        valueOf,
        __defineGetter__,
        __defineSetter__,
        __lookupGetter__,
        __lookupSetter__,
        toLocaleString,
        errorToString,
        isError,
        arraySpeciesGetter,

        fn arity(op: ObjectIntrinsic) f64 {
            return switch (op) {
                .toString, .toLocaleString, .valueOf, .errorToString, .arraySpeciesGetter => 0,
                .__defineGetter__, .__defineSetter__ => 2,
                else => 1,
            };
        }
    };

    fn objectTag(self: *Parser, receiver: Value) Error![]const u8 {
        try self.checkStack();
        return switch (receiver) {
            .undefined => "Undefined",
            .null => "Null",
            .number => "Number",
            .boolean => "Boolean",
            .string => "String",
            .bigint => "Object",
            .symbol => "Object",
            .callable => "Function",
            .object => tag: {
                const ref = receiver.object;
                if (try self.state.objects.kind(ref) == .array) break :tag "Array";
                if (try self.state.objects.isArguments(ref)) break :tag "Arguments";
                if (try self.state.objects.errorClass(ref) != null) break :tag "Error";
                if (try self.state.objects.dateValue(ref) != null) break :tag "Date";
                if (try self.regexpBrand(receiver)) break :tag "RegExp";
                if (try self.state.objects.boxedPrimitive(ref)) |primitive|
                    break :tag try self.objectTag(primitive);
                break :tag "Object";
            },
        };
    }

    // Ordinary receivers can also inherit a collection's @@toStringTag;
    // the missing symbol model is not evidence that such a tag is absent.
    fn hasCollectionTagPrototype(self: *Parser, ref: heap.Ref) Error!bool {
        if (self.state.collection_prototypes[0] == null and self.state.collection_prototypes[1] == null) return false;
        var current = ref;
        for (0..heap.max_objects + 1) |_| {
            for (self.state.collection_prototypes[0..2]) |maybe| if (maybe) |prototype| {
                if (current.identity(prototype)) return true;
            };
            current = (try self.nextPrototype(current)) orelse return false;
            try self.charge(true);
        }
        return error.DepthLimit;
    }

    fn objectTagKey() heap.Key {
        return .{ .symbol = @backingInt(SymbolName.toStringTag) };
    }

    fn defineObjectTag(self: *Parser, owner: heap.Ref, tag: []const u8) Error!void {
        try self.applyOwnDescriptor(owner, objectTagKey(), .{
            .value = .{ .string = try String.init(tag) },
            .configurable = true,
        });
    }

    fn observedTagParent(self: *const Parser, ref: heap.Ref) Error!?heap.Ref {
        // Unobserved ordinary prototypes contain no mutable stored tag.
        // Follow already-observed edges, without forcing Date/Error/wrapper
        // descriptor tables into existence solely for a missing tag.
        switch (try self.state.objects.prototype(ref)) {
            .none => return null,
            .object => |owner| return owner,
            .standard => {},
        }
        if (try self.state.objects.kind(ref) == .array)
            return self.state.array_prototype orelse self.state.object_prototype;
        if (try self.state.objects.dateValue(ref) != null)
            return self.state.date_prototype orelse self.state.object_prototype;
        if (try self.state.objects.errorClass(ref)) |kind| {
            if (kind != .Test262Error) {
                if (self.state.error_prototypes[@backingInt(kind)]) |owner| return owner;
                if (self.state.error_prototypes[@backingInt(heap.ErrorClass.Error)]) |owner| return owner;
            }
        }
        if (try self.state.objects.boxedPrimitive(ref)) |primitive| {
            if (self.observedWrapperPrototype(primitive)) |owner| if (!owner.identity(ref)) return owner;
        }
        return self.state.object_prototype;
    }

    fn storedObjectTag(self: *Parser, initial: ?heap.Ref, receiver: Value) Error!Value {
        var current = initial;
        for (0..heap.max_objects + 1) |_| {
            const owner = current orelse return .undefined;
            if (try self.storedDescriptor(owner, objectTagKey())) |desc| {
                if (!desc.accessor) return desc.value;
                const getter = desc.getter orelse return .undefined;
                // Pinned Chromium preserves the primitive as the actual
                // receiver for this Get; an explicit box stays that exact
                // object. Current ECMA text models Get on ToObject(receiver),
                // so this difference is an explicit oracle fixture boundary.
                return self.callFunction(getter.callable, &.{}, receiver);
            }
            current = try self.observedTagParent(owner);
            if (current != null) try self.charge(true);
        }
        return error.DepthLimit;
    }

    fn callableObjectTag(self: *Parser, receiver: Value) Error!Value {
        var next: ?CallableRef = receiver.callable;
        for (0..max_call_depth) |_| {
            const current = next orelse return .undefined;
            if (current.methodAs(FunctionOp, CallableRef.function_native_base) == .proto) {
                const owner = self.state.function_owners[@backingInt(FunctionOp.proto)] orelse self.state.object_prototype;
                return self.storedObjectTag(owner, receiver);
            }
            if (try self.concatCallableOwn(current, objectTagKey())) |found|
                return self.concatReadCallableSpreadDescriptor(found, receiver);
            next = try self.callableParent(current);
            try self.charge(true);
        }
        return error.DepthLimit;
    }

    fn observableObjectTag(self: *Parser, receiver: Value) Error!Value {
        if (receiver == .bigint) {
            if (!self.parser_dom_syntax) if (self.state.bigint_prototype) |proto|
                return self.storedObjectTag(proto, receiver);
            return .{ .string = try String.init("BigInt") };
        }
        if (receiver == .object) {
            if (self.domBrand(receiver.object) != null) {
                // Keep the existing DOM guard/lookup surface. Ordinary ECMAScript
                // record lookup must not invent a new DOM symbol host operation.
                const was_visible = self.state.symbol_prototype != null or self.state.iterator_prototype != null or
                    self.state.collection_prototypes[2] != null or self.state.collection_prototypes[3] != null or
                    self.errorRealmObserved() or self.state.byte_prototypes[0] != null or self.state.byte_prototypes[1] != null or
                    self.state.byte_prototypes[2] != null;
                return if (was_visible) self.propertyGet(.{ .object = receiver.object, .key = objectTagKey() }) else .undefined;
            }
            if (try self.state.objects.prototype(receiver.object) == .standard) {
                if (try self.state.objects.boxedPrimitive(receiver.object)) |primitive| {
                    if (primitive == .bigint) {
                        if (try self.storedDescriptor(receiver.object, objectTagKey()) == null)
                            return .{ .string = try String.init("BigInt") };
                    }
                }
            }
        }
        if (receiver == .symbol and self.state.symbol_prototype == null)
            return .{ .string = try String.init("Symbol") };
        if (!self.state.objects.hasStoredKey(objectTagKey())) return .undefined;
        return switch (receiver) {
            .undefined, .null => .undefined,
            .object => self.storedObjectTag(receiver.object, receiver),
            .callable => self.callableObjectTag(receiver),
            .symbol => self.storedObjectTag(self.state.symbol_prototype, receiver),
            .boolean, .number, .string => self.storedObjectTag(self.observedWrapperPrototype(receiver) orelse self.state.object_prototype, receiver),
            .bigint => unreachable,
        };
    }

    fn objectBaseString(self: *Parser, receiver: Value) Error!Value {
        const builtin_tag = try self.objectTag(receiver);
        const tag = if (receiver == .undefined or receiver == .null) .undefined else try self.observableObjectTag(receiver);
        var result = try String.init("[object ");
        try result.append(if (tag == .string) tag.string.slice() else builtin_tag);
        try result.append("]");
        return .{ .string = result };
    }

    fn hasVirtualPrimitiveMethod(self: *Parser, receiver: heap.Ref, present: LocatedProperty) Error!bool {
        if (present.accessor or present.value != .callable) return false;
        const operation = present.value.callable.methodAs(ObjectIntrinsic, CallableRef.object_native_base) orelse return false;
        const root = self.state.object_prototype orelse return false;
        if (!present.owner.identity(root)) return false;
        if (try self.state.objects.boxedPrimitive(receiver)) |primitive| {
            if (try self.hasLiveWrapperPrototype(receiver, primitive)) return false;
        }
        // A default wrapper still has its distinct primitive prototype
        // conversion methods above Object.prototype.
        if (operation == .valueOf)
            return (try self.state.objects.prototype(receiver)) == .standard and
                (try self.state.objects.boxedPrimitive(receiver)) != null;
        return operation == .toString and ((try self.state.objects.boxedPrimitive(receiver)) != null or
            ((try self.state.objects.errorClass(receiver)) != null and !self.errorRealmObserved()));
    }
    const PrototypeRoots = struct { object: bool = false, array: bool = false };

    fn objectIntrinsic(self: *Parser, op: ObjectIntrinsic, receiver: Value, args: []const Value) Error!Value {
        try self.checkStack();
        const first: Value = if (args.len > 0) args[0] else .undefined;
        return switch (op) {
            .Object => self.makeBox(.Object, args),
            .Array => self.makeArray(args, true),
            .toString => self.objectBaseString(receiver),
            .errorToString => self.errorPrototypeString(receiver),
            .isError => self.errorBrandPredicate(first),
            .arraySpeciesGetter => receiver,
            .toLocaleString => self.objectLocaleString(receiver),
            .valueOf => switch (receiver) {
                .undefined, .null => self.raiseNative(.TypeError),
                .object, .callable => receiver,
                else => .{ .object = try self.boxPrimitive(receiver) },
            },
            .hasOwnProperty, .propertyIsEnumerable => self.ownPropertyPredicate(receiver, try self.propertyKey(first), op == .propertyIsEnumerable),
            .__defineGetter__, .__defineSetter__, .__lookupGetter__, .__lookupSetter__ => self.legacyAccessor(op, receiver, args),
            .isPrototypeOf => blk: {
                if (first == .callable and receiver == .callable and
                    (isBoundFunction(first.callable) or self.state.function_owners[@backingInt(FunctionOp.proto)] != null))
                {
                    var target = first.callable;
                    for (0..max_call_depth) |_| {
                        try self.charge(true);
                        target = (try self.callableParent(target)) orelse break :blk .{ .boolean = false };
                        if (std.meta.eql(target, receiver.callable)) break :blk .{ .boolean = true };
                    }
                    return error.DepthLimit;
                }
                if (first != .object) break :blk .{ .boolean = false };
                const ref = try self.arrayReceiver(receiver);
                var current = first.object;
                for (0..heap.max_objects + 1) |_| {
                    try self.charge(true);
                    current = (try self.nextPrototype(current)) orelse break :blk .{ .boolean = false };
                    if (current.identity(ref)) break :blk .{ .boolean = true };
                }
                return error.DepthLimit;
            },
        };
    }

    noinline fn objectLocaleString(self: *Parser, receiver: Value) Error!Value {
        if (receiver == .undefined or receiver == .null) return self.raiseNative(.TypeError);
        // Native-to-native recursion does not traverse the existing closure
        // depth gate. Keep the dispatch budget and restore it on all exits.
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        const key = try heap.Key.fromAscii("toString");
        const method: Value = switch (receiver) {
            .object => blk: {
                const ref = receiver.object;
                // Make Array's real toString visible before searching a
                // potentially already materialized Object.prototype.
                if (self.state.array_prototype == null and (try self.actualPrototypeRoots(ref)).array)
                    _ = try self.prototypeRoot(.array);
                const p: Property = .{ .object = ref, .key = key };
                const found = try self.locateProperty(p, false);
                if ((try self.state.objects.prototype(ref)) == .standard and
                    ((try self.state.objects.boxedPrimitive(ref)) != null or (try self.state.objects.errorClass(ref)) != null) and
                    self.reachedObjectRoot(found)) return error.UnsupportedSyntax;
                break :blk if (found) |part| try self.getLocated(part, ref) else (try self.standardMember(p)) orelse .undefined;
            },
            .string, .symbol => blk: {
                const owner = if (receiver == .string) try self.stringPrototype() else try self.symbolPrototype();
                const p: Property = .{ .object = owner, .key = key, .primitive_receiver = receiver };
                if (try self.locateProperty(p, false)) |part| {
                    break :blk if (!part.accessor) part.value else if (part.getter == .undefined) .undefined else try self.callFunction(part.getter.callable, &.{}, receiver);
                }
                break :blk (try self.standardMember(p)) orelse .undefined;
            },
            .callable => blk: {
                // Callable own descriptors are live; Function.prototype's
                // ordinary toString is not represented by that store.
                const owner = (try self.reflectFunctionProperties(receiver.callable)) orelse return error.UnsupportedSyntax;
                const part = (try self.locateProperty(.{ .object = owner, .key = key }, true)) orelse return error.UnsupportedSyntax;
                break :blk if (!part.accessor) part.value else if (part.getter == .undefined) .undefined else try self.callFunction(part.getter.callable, &.{}, receiver);
            },
            // These distinct mutable primitive prototype chains are not
            // available. Do not replace their Get with Object.prototype.
            else => return error.UnsupportedSyntax,
        };
        if (method != .callable) return self.raiseNative(.TypeError);
        if (method.callable.methodAs(ArrayMember, CallableRef.array_native_base) == .toString)
            return self.localeArrayToString(receiver);
        return self.callFunction(method.callable, &.{}, receiver);
    }

    // Array.prototype.toString calls the live join property. The older
    // direct Array toString lane owns different historical admission; this
    // bounded generic locale dispatch must not use its comma-only shortcut.
    noinline fn localeArrayToString(self: *Parser, receiver: Value) Error!Value {
        try self.checkStack();
        try self.charge(true);
        if (receiver != .object) return error.UnsupportedSyntax;
        const ref = receiver.object;
        if (self.state.array_prototype == null and (try self.actualPrototypeRoots(ref)).array)
            _ = try self.prototypeRoot(.array);
        const prop: Property = .{ .object = ref, .key = try heap.Key.fromAscii("join") };
        const method = if (try self.locateProperty(prop, false)) |part|
            try self.getLocated(part, ref)
        else
            (try self.standardMember(prop)) orelse .undefined;
        // The fallback is the intrinsic itself, not a second observable
        // Get of the mutable Object.prototype.toString property.
        if (method != .callable) return self.objectBaseString(receiver);
        if (method.callable.methodAs(ArrayMember, CallableRef.array_native_base) == .toString) {
            if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
            defer self.native_dispatch_depth.leave();
            return self.localeArrayToString(receiver);
        }
        return self.callFunction(method.callable, &.{}, receiver);
    }

    fn reachedObjectRoot(self: *Parser, found: ?LocatedProperty) bool {
        return if (found) |part| if (self.state.object_prototype) |root| part.owner.identity(root) else false else true;
    }

    fn blockedOwnLocale(self: *Parser, ref: heap.Ref, found: ?LocatedProperty) Error!bool {
        if (!self.reachedObjectRoot(found)) return false;
        if ((try self.actualPrototypeRoots(ref)).array) return true;
        if ((try self.state.objects.prototype(ref)) == .standard)
            if (try self.state.objects.boxedPrimitive(ref)) |primitive|
                return primitive == .number or primitive == .bigint;
        return false;
    }

    fn legacyAccessor(self: *Parser, op: ObjectIntrinsic, receiver: Value, args: []const Value) Error!Value {
        // Annex B algorithms ToObject the receiver before key coercion. For
        // definitions, callable validation precedes any observable key coercion.
        if (receiver == .null or receiver == .undefined) return self.raiseNative(.TypeError);
        const object = try self.ordinaryDescriptorTarget(try self.makeBox(.Object, &.{receiver}));
        const key_arg: Value = if (args.len > 0) args[0] else .undefined;
        if (op == .__defineGetter__ or op == .__defineSetter__) {
            const hook: Value = if (args.len > 1) args[1] else .undefined;
            if (hook != .callable) return self.raiseNative(.TypeError);
            const key = try self.propertyKey(key_arg);
            try self.applyOwnDescriptor(object, key, .{
                .getter = if (op == .__defineGetter__) hook else null,
                .setter = if (op == .__defineSetter__) hook else null,
                .enumerable = true,
                .configurable = true,
            });
            return .undefined;
        }
        const key = try self.propertyKey(key_arg);
        // Locate only descriptors. A target getter is not invoked and an own
        // data property shadows an otherwise matching accessor upstream.
        const part = (try self.locateProperty(.{ .object = object, .key = key }, false)) orelse return .undefined;
        if (!part.accessor) return .undefined;
        return if (op == .__lookupGetter__) part.getter else part.setter;
    }

    fn intrinsicObject(op: ObjectIntrinsic) Value {
        return .{ .callable = CallableRef.method(ObjectIntrinsic, op, CallableRef.object_native_base) };
    }

    fn intrinsicArray(op: ArrayMember) Value {
        return .{ .callable = CallableRef.method(ArrayMember, op, CallableRef.array_native_base) };
    }

    fn prototypeRoot(self: *Parser, kind: heap.Kind) Error!heap.Ref {
        try self.checkStack();
        if (kind == .array) {
            if (self.state.array_prototype) |ref| return ref;
            const parent = try self.prototypeRoot(.ordinary);
            const ref = try self.state.objects.create(.array);
            try self.state.objects.setPrototype(ref, .{ .object = parent });
            try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("constructor"), intrinsicObject(.Array));
            inline for (@typeInfo(ArrayMember).@"enum".field_names) |member| {
                try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii(member), intrinsicArray(@field(ArrayMember, member)));
            }
            try self.state.objects.seedIntrinsic(ref, .{ .symbol = @backingInt(SymbolName.iterator) }, intrinsicArray(.values));
            self.state.array_prototype = ref;
            return ref;
        }
        if (self.state.object_prototype) |ref| return ref;
        const ref = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(ref, .none);
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("constructor"), intrinsicObject(.Object));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("hasOwnProperty"), intrinsicObject(.hasOwnProperty));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("propertyIsEnumerable"), intrinsicObject(.propertyIsEnumerable));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("isPrototypeOf"), intrinsicObject(.isPrototypeOf));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("toString"), intrinsicObject(.toString));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("valueOf"), intrinsicObject(.valueOf));
        inline for (.{ ObjectIntrinsic.__defineGetter__, .__defineSetter__, .__lookupGetter__, .__lookupSetter__ }) |method| {
            try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii(@tagName(method)), intrinsicObject(method));
        }
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("toLocaleString"), intrinsicObject(.toLocaleString));
        self.state.object_prototype = ref;
        return ref;
    }

    fn nextPrototype(self: *Parser, ref: heap.Ref) Error!?heap.Ref {
        const edge = try self.state.objects.prototype(ref);
        if (edge == .standard and self.errorRealmObserved()) {
            if (try self.state.objects.errorClass(ref)) |class|
                if (class != .Test262Error) return try self.errorPrototype(class);
        }
        if (edge == .standard) {
            if (try self.state.objects.dateValue(ref) != null) return try self.datePrototype();
            if (try self.state.objects.boxedPrimitive(ref)) |primitive| {
                if (self.observedWrapperPrototype(primitive)) |root| {
                    // A branded prototype's own default parent is the
                    // ordinary root, not itself. Keep that ordinary root
                    // lazy rather than materializing unrelated intrinsics.
                    if (!ref.identity(root)) return root;
                }
            }
        }
        return switch (edge) {
            .none => null,
            .object => edge.object,
            .standard => if (try self.state.objects.kind(ref) == .array)
                self.state.array_prototype orelse self.state.object_prototype
            else
                self.state.object_prototype,
        };
    }

    fn currentPrototype(self: *Parser, ref: heap.Ref) Error!Value {
        const edge = try self.state.objects.prototype(ref);
        return switch (edge) {
            .none => .null,
            .object => .{ .object = edge.object },
            .standard => blk: {
                // Error and boxed prototype identities are separate intrinsics.
                if (try self.state.objects.errorClass(ref)) |class|
                    break :blk .{ .object = try self.errorPrototype(class) };
                if (try self.state.objects.dateValue(ref) != null)
                    break :blk .{ .object = try self.datePrototype() };
                if (try self.state.objects.boxedPrimitive(ref)) |primitive| {
                    if (try self.wrapperPrototype(primitive)) |root| {
                        const parent = if (ref.identity(root)) try self.prototypeRoot(.ordinary) else root;
                        break :blk .{ .object = parent };
                    }
                    return error.UnsupportedSyntax;
                }
                break :blk .{ .object = try self.prototypeRoot(try self.state.objects.kind(ref)) };
            },
        };
    }

    fn objectSetPrototype(self: *Parser, target: Value, proto: Value) Error!Value {
        if ((target == .undefined or target == .null) or (proto != .object and proto != .null))
            return self.raiseNative(.TypeError);
        if (target != .object) {
            if (target == .callable) return error.UnsupportedSyntax;
            return target;
        }
        if (!try self.trySetPrototype(target.object, proto)) return self.raiseNative(.TypeError);
        return target;
    }

    fn trySetPrototype(self: *Parser, target: heap.Ref, proto: Value) Error!bool {
        // Error instance mutation stays separate from observing the native
        // default parent. Ordinary prototype nodes may be edited normally.
        if ((try self.state.objects.errorClass(target)) != null) return error.UnsupportedSyntax;
        const current = try self.currentPrototype(target);
        if (Value.equal(current, proto)) return true;
        if (self.state.object_prototype != null and target.identity(self.state.object_prototype.?))
            return false;
        if (!try self.state.objects.extensible(target)) return false;
        if (proto == .object) {
            var next: ?heap.Ref = proto.object;
            for (0..heap.max_objects + 1) |_| {
                const candidate = next orelse break;
                try self.charge(true);
                if (candidate.identity(target)) return false;
                next = try self.nextPrototype(candidate);
            } else return error.DepthLimit;
        }
        try self.state.objects.setPrototype(target, if (proto == .object) .{ .object = proto.object } else .none);
        return true;
    }

    fn actualPrototypeRoots(self: *Parser, ref: heap.Ref) Error!PrototypeRoots {
        var current = ref;
        var saw_array = false;
        var saw_object = false;
        for (0..heap.max_objects + 1) |_| {
            if (self.state.array_prototype) |root| if (current.identity(root)) {
                saw_array = true;
            };
            if (self.state.object_prototype) |root| if (current.identity(root)) {
                saw_object = true;
            };
            const edge = try self.state.objects.prototype(current);
            if (edge == .standard) {
                if (try self.state.objects.kind(current) == .array and self.state.array_prototype == null) saw_array = true;
                if (self.state.object_prototype == null and
                    (self.state.array_prototype == null or try self.state.objects.kind(current) != .array)) saw_object = true;
            }
            current = (try self.nextPrototype(current)) orelse return .{ .object = saw_object, .array = saw_array };
        }
        return error.DepthLimit;
    }

    const LocatedProperty = struct {
        owner: heap.Ref,
        value: Value,
        accessor: bool = false,
        getter: Value = .undefined,
        setter: Value = .undefined,
    };

    fn getLocated(self: *Parser, part: LocatedProperty, receiver: heap.Ref) Error!Value {
        if (!part.accessor) return part.value;
        if (part.getter == .undefined) return .undefined;
        return self.callFunction(part.getter.callable, &.{}, .{ .object = receiver });
    }

    fn locateProperty(self: *Parser, property: Property, own: bool) Error!?LocatedProperty {
        const present = try self.locatePropertyRaw(property, own);
        if (!own and property.key == .name and std.mem.eql(u8, property.key.name.slice(), "toLocaleString") and
            try self.blockedOwnLocale(property.object, present)) return error.UnsupportedSyntax;
        return present;
    }

    fn locatePropertyRaw(self: *Parser, property: Property, own: bool) Error!?LocatedProperty {
        var current = property.object;
        for (0..heap.max_objects + 1) |_| {
            const p: Property = .{ .object = current, .key = property.key };
            if (self.uint8View(current)) |view| if (try typedIndex(view, p.key)) |index| {
                return if (index == .element) .{ .owner = current, .value = try self.uint8Value(current, index.element) } else null;
            };
            if (try self.boxedStringOwn(current, p.key)) {
                const value = (try self.state.objects.boxedPrimitive(current)).?.string;
                if (p.key.isLength()) return .{ .owner = current, .value = .{ .number = @floatFromInt(string_units.length(value.slice()) catch return error.InvalidString) } };
                const unit = (string_units.charAt(value.slice(), p.key.index) catch return error.InvalidString).?;
                return .{ .owner = current, .value = .{ .string = try String.fromCanonical(unit.slice()) } };
            }
            if (p.key.isLength() and try self.state.objects.kind(current) == .array)
                return .{ .owner = current, .value = .{ .number = @floatFromInt(try self.state.objects.length(current)) } };
            if (try self.storedDescriptor(current, p.key)) |found|
                return .{ .owner = current, .value = found.value, .accessor = found.accessor, .getter = found.getter orelse .undefined, .setter = found.setter orelse .undefined };
            if (own) return null;
            if (!self.errorRealmObserved() and p.key == .name and std.mem.eql(u8, p.key.name.slice(), "constructor")) {
                if (try self.state.objects.errorClass(current)) |class|
                    if (class != .Test262Error and (try self.state.objects.prototype(current)) == .standard) {
                        current = try self.errorPrototype(class);
                        try self.charge(true);
                        continue;
                    };
            }
            current = (try self.nextPrototype(current)) orelse return null;
            try self.charge(true);
        }
        return error.DepthLimit;
    }

    fn standardMember(self: *Parser, p: Property) Error!?Value {
        if (p.key == .symbol and p.key.symbol == @backingInt(SymbolName.iterator)) {
            if (self.state.array_prototype == null and (try self.actualPrototypeRoots(p.object)).array)
                return intrinsicArray(.values);
            if (try self.state.objects.boxedPrimitive(p.object)) |primitive| if (primitive == .string and
                try self.state.objects.prototype(p.object) == .standard)
            {
                if (self.state.string_prototype) |proto| {
                    // Direct access to the intrinsic itself was already
                    // searched. A deletion on that object stays deleted.
                    if (p.object.identity(proto)) return null;
                    const member = (try self.locateProperty(.{ .object = proto, .key = p.key }, false)) orelse return null;
                    return try self.getLocated(member, p.object);
                }
                return iteratorCallable(.stringIterator);
            };
        }
        if (p.key != .name) return null;
        const name = p.key.name.slice();
        const roots = try self.actualPrototypeRoots(p.object);
        if (roots.array and self.state.array_prototype == null) {
            if (std.meta.stringToEnum(ArrayMember, name)) |method| return intrinsicArray(method);
            if (std.mem.eql(u8, name, "constructor")) return intrinsicObject(.Array);
        }
        if (roots.object and self.state.object_prototype == null) {
            if (std.mem.eql(u8, name, "hasOwnProperty")) return intrinsicObject(.hasOwnProperty);
            if (std.mem.eql(u8, name, "propertyIsEnumerable")) return intrinsicObject(.propertyIsEnumerable);
            if (std.mem.eql(u8, name, "isPrototypeOf")) return intrinsicObject(.isPrototypeOf);
            inline for (.{ ObjectIntrinsic.__defineGetter__, .__defineSetter__, .__lookupGetter__, .__lookupSetter__ }) |method| {
                if (std.mem.eql(u8, name, @tagName(method))) return intrinsicObject(method);
            }
            if (std.mem.eql(u8, name, "toString")) return intrinsicObject(.toString);
            if (std.mem.eql(u8, name, "toLocaleString")) return intrinsicObject(.toLocaleString);
            if (std.mem.eql(u8, name, "valueOf")) {
                if ((try self.state.objects.prototype(p.object)) == .standard and
                    (try self.state.objects.boxedPrimitive(p.object)) != null) return try self.boxedValueMethod(p.object);
                return intrinsicObject(.valueOf);
            }
            if (std.mem.eql(u8, name, "constructor")) return intrinsicObject(.Object);
        }
        return null;
    }

    fn propertyInherits(self: *Parser, p: Property) Error!bool {
        if (p.key != .name) return false;
        const key = p.key.name.slice();
        const roots = try self.actualPrototypeRoots(p.object);
        if (try self.state.objects.errorClass(p.object)) |class| {
            if (class != .Test262Error and (try self.state.objects.prototype(p.object)) == .standard and
                (std.mem.eql(u8, key, "name") or std.mem.eql(u8, key, "message"))) return true;
        }
        if (roots.object) for ([_][]const u8{
            "__proto__",        "constructor",      "toString",             "valueOf",
            "hasOwnProperty",   "isPrototypeOf",    "propertyIsEnumerable", "__defineGetter__",
            "__defineSetter__", "__lookupGetter__", "__lookupSetter__",
        }) |name| {
            if (std.mem.eql(u8, key, name)) return true;
        };
        if (!roots.array) return false;
        for ([_][]const u8{
            "at",        "concat",   "copyWithin",    "entries", "every",   "fill",    "filter",     "find",
            "findIndex", "findLast", "findLastIndex", "flat",    "flatMap", "forEach", "includes",   "indexOf",
            "join",      "keys",     "lastIndexOf",   "map",     "pop",     "push",    "reduce",     "reduceRight",
            "reverse",   "shift",    "slice",         "some",    "sort",    "splice",  "toReversed", "toSorted",
            "toSpliced", "unshift",  "values",        "with",
        }) |name| if (std.mem.eql(u8, key, name)) return true;
        return false;
    }

    fn propertyGet(self: *Parser, p: Property) Error!Value {
        try self.checkStack();
        if (p.callable_receiver) |ref| return self.ordinaryCallableMember(ref, p.key, false);
        if (self.isStaleClickEvent(p.object)) return error.HostRejected;
        if (self.domBrand(p.object)) |owner| return self.domMember(owner, p.key);
        if (try self.locateProperty(p, false)) |present| {
            if (p.key == .name and std.mem.eql(u8, p.key.name.slice(), "valueOf") and
                try self.hasVirtualPrimitiveMethod(p.object, present)) return self.boxedValueMethod(p.object);
            if (p.primitive_receiver) |receiver| {
                if (!present.accessor) return present.value;
                if (present.getter == .undefined) return .undefined;
                return self.callFunction(present.getter.callable, &.{}, receiver);
            }
            return self.getLocated(present, p.object);
        }
        if (try self.collectionSizeBrand(p)) |brand| {
            const collection = self.state.collections[p.object.slot] orelse return self.raiseNative(.TypeError);
            if (collection.brand != brand) return self.raiseNative(.TypeError);
            return .{ .number = @floatFromInt(collection.len) };
        }
        if (try self.standardMember(p)) |standard| return standard;
        if (p.key == .name) if (try self.state.objects.errorClass(p.object)) |class| {
            if (class != .Test262Error and !self.errorRealmObserved()) {
                const name = p.key.name.slice();
                if (std.mem.eql(u8, name, "name")) return .{ .string = try String.init(@tagName(class)) };
                if (std.mem.eql(u8, name, "message")) return .{ .string = .{} };
                if (std.mem.eql(u8, name, "stack")) return error.UnsupportedSyntax;
            }
        };
        if (try self.propertyInherits(p)) return error.UnsupportedSyntax;
        return .undefined;
    }

    const JsonNode = struct { owner: heap.Ref, key: heap.Key, value: Value, begin: usize, end: usize };
    const JsonSource = struct {
        records: [heap.max_properties + 1]JsonNode = undefined,
        len: usize = 0,

        fn record(self: *JsonSource, owner: heap.Ref, key: heap.Key, value: Value, begin: usize, end: usize) Error!void {
            for (self.records[0..self.len]) |*entry| {
                if (entry.owner.identity(owner) and entry.key.equal(key)) {
                    entry.* = .{ .owner = owner, .key = key, .value = value, .begin = begin, .end = end };
                    return;
                }
            }
            if (self.len == self.records.len) return error.PropertyLimit;
            self.records[self.len] = .{ .owner = owner, .key = key, .value = value, .begin = begin, .end = end };
            self.len += 1;
        }
    };

    fn jsonParse(self: *Parser, text: Value, reviver: Value) Error!Value {
        const value = if (text == .object) try self.stringPropertyPrimitive(text) else text;
        const string = try self.jsString(value);
        var cursor: json_lex.Cursor = .{ .raw = string.slice() };
        var source: JsonSource = .{};
        const observing = reviver == .callable;
        cursor.space();
        const begin = cursor.at;
        const result = try self.jsonValue(&cursor, 0, if (observing) &source else null);
        const end = cursor.at;
        cursor.space();
        if (cursor.peek() != null) return self.raiseNative(.SyntaxError);
        if (!observing) return result;
        const holder = try self.state.objects.create(.ordinary);
        const key = try heap.Key.fromAscii("");
        try self.putOwn(holder, key, result);
        try source.record(holder, key, result, begin, end);
        return self.jsonRevive(holder, key, reviver.callable, &source, string.slice(), 0);
    }

    fn jsonRevive(self: *Parser, holder: heap.Ref, key: heap.Key, reviver: CallableRef, source: *const JsonSource, raw: []const u8, depth: usize) Error!Value {
        try self.checkStack();
        if (depth >= max_depth) return error.DepthLimit;
        try self.charge(true);
        const value = try self.propertyGet(.{ .object = holder, .key = key });
        if (value == .object) {
            const owner = value.object;
            if (try self.state.objects.kind(owner) == .array) {
                const length = try self.state.objects.length(owner);
                for (0..length) |i| try self.jsonApplyRevive(owner, .{ .index = @intCast(i) }, reviver, source, raw, depth + 1);
            } else {
                var keys: [heap.max_own_keys]heap.Key = undefined;
                for (try self.state.objects.ownKeys(owner, true, &keys)) |child|
                    try self.jsonApplyRevive(owner, child, reviver, source, raw, depth + 1);
            }
        }
        const context = try self.state.objects.create(.ordinary);
        if (value != .object and value != .callable) {
            for (source.records[0..source.len]) |node| {
                if (node.owner.identity(holder) and node.key.equal(key)) {
                    if (try (View{ .store = &self.state.bigints }).same(node.value, value)) {
                        try self.putOwn(context, try heap.Key.fromAscii("source"), .{ .string = try String.fromCanonical(raw[node.begin..node.end]) });
                    }
                    break;
                }
            }
        }
        return self.callFunction(reviver, &.{ .{ .string = try keyString(key) }, value, .{ .object = context } }, .{ .object = holder });
    }

    fn jsonApplyRevive(self: *Parser, owner: heap.Ref, key: heap.Key, reviver: CallableRef, source: *const JsonSource, raw: []const u8, depth: usize) Error!void {
        const v = try self.jsonRevive(owner, key, reviver, source, raw, depth);
        if (v == .undefined) {
            _ = self.deleteOwn(owner, key) catch |err| switch (err) {
                error.IncompatibleDescriptor => false,
                else => return err,
            };
        } else {
            _ = try self.tryOwnDescriptor(owner, key, .{ .value = v, .writable = true, .enumerable = true, .configurable = true });
        }
    }

    fn jsonValue(self: *Parser, cursor: *json_lex.Cursor, depth: usize, source: ?*JsonSource) Error!Value {
        try self.checkStack();
        if (depth >= max_depth) return error.DepthLimit;
        try self.charge(true);
        cursor.space();
        const c = cursor.peek() orelse return self.raiseNative(.SyntaxError);
        switch (c) {
            'n' => if (cursor.literal("null")) return .null,
            't' => if (cursor.literal("true")) return .{ .boolean = true },
            'f' => if (cursor.literal("false")) return .{ .boolean = false },
            '"' => {
                const raw = cursor.quoted() orelse return self.raiseNative(.SyntaxError);
                return .{ .string = try decode(raw, true) };
            },
            '-', '0'...'9' => {
                const raw = cursor.number() orelse return self.raiseNative(.SyntaxError);
                return .{ .number = std.fmt.parseFloat(f64, raw) catch return self.raiseNative(.SyntaxError) };
            },
            '[', '{' => {
                const array = c == '[';
                const closer: u8 = if (array) ']' else '}';
                _ = cursor.take(c);
                cursor.space();
                const owner = try self.state.objects.create(if (array) .array else .ordinary);
                if (cursor.take(closer)) return .{ .object = owner };
                var index: u32 = 0;
                while (true) {
                    cursor.space();
                    const key: heap.Key = if (array) .{ .index = index } else blk: {
                        const raw = cursor.quoted() orelse return self.raiseNative(.SyntaxError);
                        const name = try decode(raw, true);
                        cursor.space();
                        if (!cursor.take(':')) return self.raiseNative(.SyntaxError);
                        break :blk try heap.Key.fromJsString(name.slice());
                    };
                    cursor.space();
                    const value_start = cursor.at;
                    const value = try self.jsonValue(cursor, depth + 1, source);
                    if (source) |slices| try slices.record(owner, key, value, value_start, cursor.at);
                    try self.putOwn(owner, key, value);
                    index += 1;
                    cursor.space();
                    if (cursor.take(closer)) return .{ .object = owner };
                    if (!cursor.take(',')) return self.raiseNative(.SyntaxError);
                    try self.charge(true);
                }
            },
            else => {},
        }
        return self.raiseNative(.SyntaxError);
    }

    const JsonWriter = struct {
        out: String = .{},
        gap: String = .{},
        keys: [heap.max_own_keys]heap.Key = undefined,
        key_count: ?usize = null,
        replacer: ?CallableRef = null,
        active: [max_depth]heap.Ref = undefined,
        depth: usize = 0,

        fn newline(self: *JsonWriter, depth: usize) Error!void {
            if (self.gap.len == 0) return;
            try self.out.append("\n");
            for (0..depth) |_| try self.out.append(self.gap.slice());
        }

        fn quote(self: *JsonWriter, text: String) Error!void {
            try self.out.append("\"");
            var index: usize = 0;
            const raw = text.slice();
            while (index < raw.len) {
                const byte = raw[index];
                index += 1;
                switch (byte) {
                    '\"' => try self.out.append("\\\""),
                    '\\' => try self.out.append("\\\\"),
                    0x08 => try self.out.append("\\b"),
                    0x09 => try self.out.append("\\t"),
                    0x0a => try self.out.append("\\n"),
                    0x0c => try self.out.append("\\f"),
                    0x0d => try self.out.append("\\r"),
                    0...7, 0x0b, 0x0e...0x1f => try self.quoteCodeUnit(byte),
                    0xed => {
                        if (index + 1 < raw.len and raw[index] >= 0xa0 and raw[index] <= 0xbf) {
                            const cp = (@as(u16, byte & 0x0f) << 12) |
                                (@as(u16, raw[index] & 0x3f) << 6) | (raw[index + 1] & 0x3f);
                            try self.quoteCodeUnit(cp);
                            index += 2;
                        } else try self.out.append(&.{byte});
                    },
                    else => try self.out.append(&.{byte}),
                }
            }
            try self.out.append("\"");
        }

        fn quoteCodeUnit(self: *JsonWriter, value: u16) Error!void {
            const digits = "0123456789abcdef";
            try self.out.append(&.{ '\\', 'u', digits[(value >> 12) & 15], digits[(value >> 8) & 15], digits[(value >> 4) & 15], digits[value & 15] });
        }
    };

    fn jsonStringify(self: *Parser, root: Value, replacer: Value, space: Value) Error!Value {
        var writer: JsonWriter = .{};
        if (replacer == .callable) writer.replacer = replacer.callable;
        if (replacer == .object and try self.state.objects.kind(replacer.object) == .array) {
            writer.key_count = 0;
            const len = try self.state.objects.length(replacer.object);
            for (0..len) |i| {
                try self.charge(true);
                const item = try self.propertyGet(.{ .object = replacer.object, .key = .{ .index = @intCast(i) } });
                const include = switch (item) {
                    .string, .number => true,
                    .object => if (try self.state.objects.boxedPrimitive(item.object)) |p| p == .string or p == .number else false,
                    else => false,
                };
                if (!include) continue;
                const key = try self.propertyKey(item);
                const count = writer.key_count.?;
                for (writer.keys[0..count]) |k| {
                    if (k.equal(key)) break;
                } else {
                    if (count == writer.keys.len) return error.PropertyLimit;
                    writer.keys[count] = key;
                    writer.key_count = count + 1;
                }
            }
        }
        const gap: Value = if (space == .object) scope: {
            const p = (try self.state.objects.boxedPrimitive(space.object)) orelse break :scope .undefined;
            if (p == .string) break :scope try self.stringPropertyPrimitive(space);
            if (p == .number) break :scope .{ .number = try self.convertedNumber(space) };
            break :scope .undefined;
        } else space;
        if (gap == .number and gap.number > 0) {
            const count: usize = @intFromFloat(@min(10, @trunc(gap.number)));
            try writer.gap.append("          "[0..count]);
        }
        if (gap == .string) {
            const len = string_units.length(gap.string.slice()) catch return error.InvalidString;
            const count = @min(len, 10);
            for (0..count) |i| {
                const c = (string_units.charAt(gap.string.slice(), i) catch return error.InvalidString).?;
                try writer.gap.append(c.slice());
            }
        }
        const empty = try heap.Key.fromAscii("");
        const holder: Value = if (writer.replacer != null) blk: {
            const obj = try self.state.objects.create(.ordinary);
            try self.putOwn(obj, empty, root);
            break :blk .{ .object = obj };
        } else .undefined;
        if (!try self.jsonWriteValue(&writer, root, holder, empty)) return .undefined;
        return .{ .string = writer.out };
    }

    fn jsonWriteValue(self: *Parser, writer: *JsonWriter, input: Value, holder: Value, key: heap.Key) Error!bool {
        try self.checkStack();
        try self.charge(true);
        var value = input;
        if (value == .object) {
            const hook = try self.propertyGet(.{ .object = value.object, .key = try heap.Key.fromAscii("toJSON") });
            if (hook == .callable) value = try self.callFunction(hook.callable, &.{.{ .string = try keyString(key) }}, value);
        }
        if (writer.replacer) |replace| value = try self.callFunction(replace, &.{ .{ .string = try keyString(key) }, value }, holder);
        if (value == .object) {
            const ref = value.object;
            if (try self.state.objects.boxedPrimitive(ref)) |p| {
                const wrapper: Value = .{ .object = ref };
                const unboxed: Value = switch (p) {
                    .number => .{ .number = try self.convertedNumber(wrapper) },
                    .string => .{ .string = try self.jsString(try self.stringPropertyPrimitive(wrapper)) },
                    .symbol => wrapper,
                    else => p,
                };
                value = unboxed;
            }
        }
        switch (value) {
            .undefined, .callable => return false,
            .bigint => return self.raiseNativeException(.TypeError),
            .symbol => return false,
            .null => try writer.out.append("null"),
            .boolean => |b| try writer.out.append(if (b) "true" else "false"),
            .string => |s| try writer.quote(s),
            .number => |n| if (!std.math.isFinite(n)) {
                try writer.out.append("null");
            } else {
                const rendered = try toString(value);
                try writer.out.append(rendered.slice());
            },
            .object => |r| try self.jsonWriteObject(writer, r),
        }
        return true;
    }

    fn jsonWriteObject(self: *Parser, writer: *JsonWriter, ref: heap.Ref) Error!void {
        try self.checkStack();
        if (writer.depth == writer.active.len) return error.DepthLimit;
        for (writer.active[0..writer.depth]) |p| if (p.identity(ref)) return self.raiseNativeException(.TypeError);
        writer.active[writer.depth] = ref;
        writer.depth += 1;
        defer writer.depth -= 1;
        const holder: Value = .{ .object = ref };
        const array = try self.state.objects.kind(ref) == .array;
        try writer.out.append(if (array) "[" else "{");
        var any = false;
        if (array) {
            const len = try self.state.objects.length(ref);
            for (0..len) |i| {
                if (any) try writer.out.append(",");
                try writer.newline(writer.depth);
                const key: heap.Key = .{ .index = @intCast(i) };
                const got = try self.propertyGet(.{ .object = ref, .key = key });
                if (!try self.jsonWriteValue(writer, got, holder, key)) try writer.out.append("null");
                any = true;
            }
        } else {
            var keys: [heap.max_own_keys]heap.Key = undefined;
            const order = if (writer.key_count) |n| writer.keys[0..n] else try self.state.objects.ownKeys(ref, true, &keys);
            for (order) |key| {
                if (key == .symbol) continue;
                const before = writer.out.len;
                if (any) try writer.out.append(",");
                try writer.newline(writer.depth);
                try writer.quote(try keyString(key));
                try writer.out.append(if (writer.gap.len == 0) ":" else ": ");
                const got = try self.propertyGet(.{ .object = ref, .key = key });
                if (try self.jsonWriteValue(writer, got, holder, key)) {
                    any = true;
                } else writer.out.len = before;
            }
        }
        if (any) try writer.newline(writer.depth - 1);
        try writer.out.append(if (array) "]" else "}");
    }

    const ReflectOperation = enum {
        apply,
        construct,
        get,
        set,
        has,
        deleteProperty,
        defineProperty,
        getOwnPropertyDescriptor,
        ownKeys,
        getPrototypeOf,
        setPrototypeOf,
        isExtensible,
        preventExtensions,
    };

    fn reflectNamespace(self: *Parser) Error!Value {
        if (self.state.reflect_namespace) |ref| return .{ .object = ref };
        const obj = try self.state.objects.create(.ordinary);
        inline for (@typeInfo(ReflectOperation).@"enum".field_names) |name| {
            const op = @field(ReflectOperation, name);
            try self.state.objects.seedIntrinsic(obj, try heap.Key.fromAscii(name), .{
                .callable = CallableRef.method(ReflectOperation, op, CallableRef.reflect_native_base),
            });
        }
        try self.defineObjectTag(obj, "Reflect");
        self.state.reflect_namespace = obj;
        return .{ .object = obj };
    }

    fn nonConstructibleIntrinsic(ref: CallableRef) bool {
        return ref.methodAs(bigint_intrinsic.Op, CallableRef.bigint_native_base) != null or
            (if (ref.methodAs(RegExpOp, CallableRef.regexp_native_base)) |op| op != .ctor else false) or
            (if (ref.methodAs(ByteOp, CallableRef.byte_native_base)) |op| !op.isConstructor() else false) or
            (if (ref.methodAs(FunctionOp, CallableRef.function_native_base)) |op| op != .ctor else false) or
            ref.methodAs(SymbolOp, CallableRef.symbol_native_base) != null or
            ref.methodAs(ReflectOperation, CallableRef.reflect_native_base) != null or
            ref.methodAs(uri.Operation, CallableRef.uri_native_base) != null or
            (if (ref.methodAs(DisposalOp, CallableRef.disposal_native_base)) |op| op != .ctor else false) or
            (if (ref.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base)) |op| op != .ctor else false) or
            ref.methodAs(StringMember, CallableRef.string_native_base) != null or
            ref.methodAs(ArrayMember, CallableRef.array_native_base) != null or
            ref.methodAs(MathMember, CallableRef.math_native_base) != null or
            ref.methodAs(NumberMember, CallableRef.number_native_base) != null or
            (if (ref.methodAs(date_time.Operation, CallableRef.date_native_base)) |op| op != .Date else false) or
            (ref.methodAs(StaticBuiltin, CallableRef.static_native_base) != null and wrapperConstructorOp(ref) == null) or
            (if (ref.methodAs(ObjectIntrinsic, CallableRef.object_native_base)) |method| method != .Object and method != .Array else false) or
            (if (ref.methodAs(CollectionOp, CallableRef.collection_native_base)) |op| op.constructorKind() == null else false) or
            ref.methodAs(BoxedValueOf, CallableRef.boxed_value_native_base) != null or
            (ref.epoch == 0 and ref.index == CallableRef.boolean_native_base);
    }

    fn nativeFunctionProperties(self: *Parser, slot: *?heap.Ref, name: []const u8, arity: f64) Error!heap.Ref {
        if (slot.*) |obj| return obj;
        const obj = try self.state.objects.create(.ordinary);
        try self.applyOwnDescriptor(obj, try heap.Key.fromAscii("length"), .{
            .value = .{ .number = arity },
            .configurable = true,
        });
        try self.applyOwnDescriptor(obj, try heap.Key.fromAscii("name"), .{
            .value = .{ .string = try String.init(name) },
            .configurable = true,
        });
        slot.* = obj;
        return obj;
    }

    fn reflectFunctionProperties(self: *Parser, ref: CallableRef) Error!?heap.Ref {
        if (ref.methodAs(bigint_intrinsic.Op, CallableRef.bigint_native_base)) |op| return try self.bigIntFunctionOwner(op);
        if (ref.methodAs(RegExpOp, CallableRef.regexp_native_base)) |op| return try self.regexpFunctionOwner(op);
        if (ref.methodAs(ByteOp, CallableRef.byte_native_base)) |op| return try self.byteFunctionOwner(op);
        if (isBoundFunction(ref)) return (try self.boundFunction(ref)).properties;
        if (ref.methodAs(FunctionOp, CallableRef.function_native_base)) |op| return try self.functionOwner(op);
        if (ref.methodAs(date_time.Operation, CallableRef.date_native_base)) |op| return try self.dateFunctionOwner(op);
        if (ref.errorClass()) |class| {
            if (class == .Test262Error) return null;
            const slot = &self.state.error_functions[@backingInt(class)];
            if (slot.*) |known| return known;
            const owner = try self.nativeFunctionProperties(slot, @tagName(class), if (class == .SuppressedError) 3 else if (class == .AggregateError) 2 else 1);
            try self.applyOwnDescriptor(owner, try heap.Key.fromAscii("prototype"), .{ .value = .{ .object = try self.errorPrototype(class) } });
            if (class == .Error)
                try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii("isError"), intrinsicObject(.isError));
            return owner;
        }
        if (ref.methodAs(DisposalOp, CallableRef.disposal_native_base)) |op| {
            const slot = &self.state.disposal_functions[@backingInt(op)];
            if (slot.*) |known| return known;
            const owner = try self.nativeFunctionProperties(slot, op.name(), op.arity());
            if (op == .ctor)
                try self.applyOwnDescriptor(owner, try heap.Key.fromAscii("prototype"), .{ .value = .{ .object = try self.disposalPrototype() } });
            return owner;
        }
        if (ref.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base)) |op| {
            const slot = &self.state.iterator_functions[@backingInt(op)];
            if (slot.*) |known| return known;
            const owner = try self.nativeFunctionProperties(slot, op.name(), op.arity());
            if (op == .ctor) {
                try self.applyOwnDescriptor(owner, try heap.Key.fromAscii("prototype"), .{ .value = .{ .object = try self.iteratorPrototype() } });
                try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii("from"), iteratorCallable(.from));
                try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii("concat"), iteratorCallable(.concat));
                try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii("zip"), iteratorCallable(.zip));
                try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii("zipKeyed"), iteratorCallable(.zipKeyed));
            }
            return owner;
        }
        if (ref.methodAs(SymbolOp, CallableRef.symbol_native_base)) |op| return try self.symbolProperties(op);
        if (ref.methodAs(StaticBuiltin, CallableRef.static_native_base)) |method| {
            const slot = &self.state.static_functions[@backingInt(method)];
            const first_observation = slot.* == null;
            const owner = try self.nativeFunctionProperties(slot, method.name(), method.arity());
            if (first_observation and (method == .Number or method == .Boolean)) {
                const primitive: Value = if (method == .Number) .{ .number = 0 } else .{ .boolean = false };
                const root = (try self.wrapperPrototype(primitive)).?;
                try self.applyOwnDescriptor(owner, try heap.Key.fromAscii("prototype"), .{ .value = .{ .object = root } });
                if (method == .Number) try self.ensureNumberConstructor(owner);
            }
            if (method == .String) {
                const key = try heap.Key.fromAscii("prototype");
                if (!try self.state.objects.has(owner, key))
                    try self.applyOwnDescriptor(owner, key, .{ .value = .{ .object = try self.stringPrototype() } });
            }
            return owner;
        }
        if (ref.methodAs(ObjectIntrinsic, CallableRef.object_native_base)) |method| {
            if (method == .Object or method == .Array) return try self.constructorProperties(method);
            return try self.nativeFunctionProperties(&self.state.object_functions[@backingInt(method)], switch (method) {
                .errorToString => "toString",
                .arraySpeciesGetter => "get [Symbol.species]",
                else => @tagName(method),
            }, method.arity());
        }
        if (ref.methodAs(MathMember, CallableRef.math_native_base)) |method|
            return try self.nativeFunctionProperties(&self.state.math_functions[@backingInt(method)], @tagName(method), method.arity());
        if (ref.methodAs(ArrayMember, CallableRef.array_native_base)) |method|
            return try self.nativeFunctionProperties(&self.state.array_functions[@backingInt(method)], @tagName(method), arrayMethodLength(method));
        if (ref.methodAs(NumberMember, CallableRef.number_native_base)) |method|
            return try self.nativeFunctionProperties(&self.state.number_functions[@backingInt(method)], @tagName(method), if (method == .toLocaleString) 0 else 1);
        if (ref.methodAs(BoxedValueOf, CallableRef.boxed_value_native_base)) |method|
            return try self.nativeFunctionProperties(&self.state.boxed_value_functions[@backingInt(method)], "valueOf", 0);
        if (ref.epoch == 0 and ref.index == CallableRef.boolean_native_base)
            return try self.nativeFunctionProperties(&self.state.boolean_to_string, "toString", 0);
        if (isClassCallable(ref)) return (try self.classRecord(ref)).properties;
        if (ref.epoch != 0) {
            const captured = try self.getClosure(ref);
            const fun = captured.function;
            if (self.callable_properties[ref.index]) |object| return object;
            const object = try self.state.objects.create(.ordinary);
            const name = if (self.computed_method_keys[ref.index]) |key|
                try self.computedMethodName(key)
            else
                try String.init(if (fun.name.len != 0) fun.name else captured.inferred_name);
            try self.applyOwnDescriptor(object, try heap.Key.fromAscii("length"), .{
                .value = .{ .number = @floatFromInt(fun.formal_length) },
                .configurable = true,
            });
            try self.applyOwnDescriptor(object, try heap.Key.fromAscii("name"), .{
                .value = .{ .string = name },
                .configurable = true,
            });
            if (!fun.method and !fun.arrow) {
                if (!fun.strict) {
                    try self.applyOwnDescriptor(object, try heap.Key.fromAscii("arguments"), .{ .value = .null });
                    try self.applyOwnDescriptor(object, try heap.Key.fromAscii("caller"), .{ .value = .null });
                }
                const prototype = try self.state.objects.create(.ordinary);
                try self.applyOwnDescriptor(prototype, try heap.Key.fromAscii("constructor"), .{
                    .value = .{ .callable = ref },
                    .writable = true,
                    .configurable = true,
                });
                try self.applyOwnDescriptor(object, try heap.Key.fromAscii("prototype"), .{
                    .value = .{ .object = prototype },
                    .writable = true,
                });
            }
            self.callable_properties[ref.index] = object;
            return object;
        }
        if (ref.methodAs(uri.Operation, CallableRef.uri_native_base)) |operation| {
            const index: usize = @backingInt(operation);
            if (self.state.uri_functions[index]) |obj| return obj;
            const obj = try self.state.objects.create(.ordinary);
            try self.applyOwnDescriptor(obj, try heap.Key.fromAscii("length"), .{ .value = .{ .number = 1 }, .configurable = true });
            try self.applyOwnDescriptor(obj, try heap.Key.fromAscii("name"), .{ .value = .{ .string = try String.init(@tagName(operation)) }, .configurable = true });
            self.state.uri_functions[index] = obj;
            return obj;
        }
        if (ref.methodAs(CollectionOp, CallableRef.collection_native_base)) |native| {
            const i: usize = @backingInt(native);
            if (self.state.collection_function_properties[i]) |obj| return obj;
            const obj = try self.state.objects.create(.ordinary);
            const meta = collectionMetadata(native);
            try self.applyOwnDescriptor(obj, try heap.Key.fromAscii("length"), .{ .value = .{ .number = meta.length }, .configurable = true });
            try self.applyOwnDescriptor(obj, try heap.Key.fromAscii("name"), .{ .value = .{ .string = try String.init(meta.name) }, .configurable = true });
            if (native.constructorKind()) |kind| try self.applyOwnDescriptor(obj, try heap.Key.fromAscii("prototype"), .{
                .value = .{ .object = try self.collectionPrototype(kind) },
            });
            if (native == .Map) try self.state.objects.seedIntrinsic(obj, try heap.Key.fromAscii("groupBy"), collectionIntrinsic(.mapGroupBy));
            self.state.collection_function_properties[i] = obj;
            return obj;
        }
        if (ref.methodAs(StringMember, CallableRef.string_native_base)) |method|
            return try self.nativeFunctionProperties(&self.state.string_functions[@backingInt(method)], @tagName(method), method.arity());
        const id = ref.methodAs(ReflectOperation, CallableRef.reflect_native_base) orelse return null;
        const n: usize = @backingInt(id);
        if (self.state.reflect_functions[n]) |obj| return obj;
        const obj = try self.state.objects.create(.ordinary);
        const arity: f64 = switch (id) {
            .apply, .defineProperty, .set => 3,
            .construct, .deleteProperty, .get, .getOwnPropertyDescriptor, .has, .setPrototypeOf => 2,
            .ownKeys, .getPrototypeOf, .isExtensible, .preventExtensions => 1,
        };
        try self.applyOwnDescriptor(obj, try heap.Key.fromAscii("length"), .{
            .value = .{ .number = arity },
            .configurable = true,
        });
        try self.applyOwnDescriptor(obj, try heap.Key.fromAscii("name"), .{
            .value = .{ .string = try String.init(@tagName(id)) },
            .configurable = true,
        });
        self.state.reflect_functions[n] = obj;
        return obj;
    }

    fn reflectOperation(self: *Parser, operation: ReflectOperation, args: []const Value) Error!Value {
        const target = if (args.len > 0) args[0] else .undefined;
        if (operation == .construct) {
            const list = if (args.len > 1) args[1] else .undefined;
            const new_target = if (args.len > 2) args[2] else target;
            if (target != .callable or new_target != .callable) return self.raiseNative(.TypeError);
            if (nonConstructibleIntrinsic(target.callable) or nonConstructibleIntrinsic(new_target.callable))
                return self.raiseNative(.TypeError);
            for ([_]CallableRef{ target.callable, new_target.callable }) |ref| if (ref.methodAs(CollectionOp, CallableRef.collection_native_base)) |op| {
                if (op.constructorKind() == null) return self.raiseNative(.TypeError);
            };
            // Validate that target and newTarget are constructors before
            // CreateListFromArrayLike can start invoking user getters.
            try self.requireConstructor(target.callable);
            try self.requireConstructor(new_target.callable);
            if (list != .object and list != .callable) return self.raiseNative(.TypeError);
            var storage: [max_args]Value = undefined;
            return self.instantiateCallable(target.callable, try self.applyArguments(list, &storage), new_target.callable);
        }
        if (operation == .apply) {
            if (target != .callable) return self.raiseNative(.TypeError);
            const receiver = if (args.len > 1) args[1] else .undefined;
            const list = if (args.len > 2) args[2] else .undefined;
            if (list != .object and list != .callable) return self.raiseNative(.TypeError);
            var storage: [max_args]Value = undefined;
            return self.callFunction(target.callable, try self.applyArguments(list, &storage), receiver);
        }
        if (target != .object and target != .callable) return self.raiseNative(.TypeError);
        const callable: ?CallableRef = if (target == .callable) target.callable else null;
        if (callable) |ref| {
            if (operation == .getPrototypeOf and (isTypedArrayConstructor(ref) or
                ref.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base) != null))
                return .{ .callable = (try self.callableParent(ref)).? };
            const class_reference = isClassCallable(ref) and
                (operation == .get or operation == .set or operation == .has);
            if (!fullyBackedOrdinaryCallable(ref) and !class_reference) return error.UnsupportedSyntax;
        }
        const owner = try self.ordinaryDescriptorTarget(target);
        const second = if (args.len > 1) args[1] else .undefined;
        switch (operation) {
            .getPrototypeOf => if (callable) |ref| {
                const parent = (try self.callableParent(ref)) orelse return error.UnsupportedSyntax;
                return .{ .callable = parent };
            } else return self.currentPrototype(owner),
            .setPrototypeOf => {
                if (callable != null or second == .callable) return error.UnsupportedSyntax;
                if (second != .object and second != .null) return self.raiseNative(.TypeError);
                return .{ .boolean = try self.trySetPrototype(owner, second) };
            },
            .isExtensible => return .{ .boolean = try self.state.objects.extensible(owner) },
            .preventExtensions => {
                try self.state.objects.preventExtensions(owner);
                return .{ .boolean = true };
            },
            .ownKeys => return self.objectOwnKeysMode(target, .all),
            .getOwnPropertyDescriptor => return self.getOwnPropertyDescriptor(target, second),
            else => {},
        }
        const key = try self.propertyKey(second);
        const p: Property = if (callable != null and isClassCallable(callable.?))
            try self.classPropertyReference(callable.?, key)
        else
            .{ .object = owner, .key = key, .callable_receiver = callable };
        const third = if (args.len > 2) args[2] else .undefined;
        return switch (operation) {
            .has => .{ .boolean = if (callable) |ref| (try self.callableSetDescriptor(ref, key)) != null else try self.propertyHas(p, false) },
            .get => blk: {
                if (args.len < 3) break :blk try self.propertyGet(p);
                const candidate = if (callable) |ref|
                    try self.callableSetDescriptor(ref, key)
                else
                    try self.locateProperty(p, false);
                const found = candidate orelse break :blk try self.propertyGet(p);
                if (!found.accessor) break :blk found.value;
                if (found.getter == .undefined) break :blk .undefined;
                break :blk try self.callFunction(found.getter.callable, &.{}, third);
            },
            .set => .{ .boolean = try self.reflectSet(p, third, if (args.len > 3) args[3] else target) },
            .deleteProperty => blk: {
                if (try self.boxedStringOwn(owner, key)) break :blk .{ .boolean = false };
                break :blk .{ .boolean = try self.deleteOwn(owner, key) };
            },
            .defineProperty => blk: {
                const patch = try self.ownDescriptorPatch(third);
                break :blk .{ .boolean = try self.tryOwnDescriptor(owner, key, patch) };
            },
            else => unreachable,
        };
    }

    fn reflectSet(self: *Parser, p: Property, value: Value, receiver: Value) Error!bool {
        if (self.uint8View(p.object)) |view| if (try typedIndex(view, p.key)) |index| {
            if (receiver == .object and receiver.object.identity(p.object)) {
                try self.uint8Set(p.object, index, value);
                return true;
            }
            if (index == .invalid) return true;
        };
        const located = if (p.callable_receiver) |ref|
            try self.callableSetDescriptor(ref, p.key)
        else
            try self.locateProperty(p, false);
        if (located) |found| {
            if (found.accessor) {
                if (found.setter == .undefined) return false;
                _ = try self.callFunction(found.setter.callable, &.{value}, receiver);
                return true;
            }
            if (try self.boxedStringOwn(found.owner, p.key)) return false;
            if (try self.ownDescriptor(found.owner, p.key)) |desc| {
                if (!desc.attributes.writable) return false;
            }
        } else if (p.key == .name and std.mem.eql(u8, p.key.name.slice(), "__proto__") and
            (try self.actualPrototypeRoots(p.object)).object) return error.UnsupportedSyntax;

        if (try self.inheritedInvalidTypedIndex(p)) return true;
        if (receiver != .object and receiver != .callable) return false;
        if (receiver == .callable and !fullyBackedOrdinaryCallable(receiver.callable) and !isClassCallable(receiver.callable))
            return error.UnsupportedSyntax;
        const identity = try self.ordinaryDescriptorTarget(receiver);
        if (try self.boxedStringOwn(identity, p.key)) return false;
        if (try self.ownDescriptor(identity, p.key)) |desc| {
            if (desc.accessor or !desc.attributes.writable) return false;
            return self.tryOwnDescriptor(identity, p.key, .{ .value = value });
        }
        return self.tryOwnDescriptor(identity, p.key, .{
            .value = value,
            .writable = true,
            .enumerable = true,
            .configurable = true,
        });
    }

    fn propertyHas(self: *Parser, p: Property, own: bool) Error!bool {
        if (self.domBrand(p.object) != null) return error.HostRejected;
        if (try self.locateProperty(p, own) != null) return true;
        if (try self.collectionSizeBrand(p)) |brand| {
            if (!own or p.object.identity(self.state.collection_prototypes[@backingInt(brand)].?)) return true;
        }
        return !own and (try self.standardMember(p) != null or try self.propertyInherits(p));
    }

    noinline fn callableSetDescriptor(self: *Parser, start_ref: CallableRef, key: heap.Key) Error!?LocatedProperty {
        // Only first and prototype owners of mutable modeled callables are
        // visited. Unsupported callable inheritance edges are not fabricated.
        var next: ?CallableRef = start_ref;
        for (0..max_call_depth) |_| {
            const ref = next orelse return null;
            try self.charge(true);
            if (ref.methodAs(FunctionOp, CallableRef.function_native_base) == .proto) {
                const root = try self.functionOwner(.proto);
                return self.locateProperty(.{ .object = root, .key = key }, false);
            }
            const owner = (try self.reflectFunctionProperties(ref)) orelse return error.UnsupportedSyntax;
            if (try self.locateProperty(.{ .object = owner, .key = key }, true)) |part| return part;
            next = try self.callableParent(ref);
        }
        return error.DepthLimit;
    }

    fn callablePropertyValue(self: *Parser, ref: CallableRef, key: heap.Key) Error!?Value {
        const found = (try self.callableSetDescriptor(ref, key)) orelse return null;
        return try self.concatReadCallableSpreadDescriptor(found, .{ .callable = ref });
    }

    fn propertySet(self: *Parser, p: Property, value: Value) Error!void {
        if (self.domBrand(p.object)) |owner| {
            if (owner != .element or p.key != .name) return error.HostRejected;
            const dom = (self.host orelse return error.HostRejected).parser_dom orelse return error.HostRejected;
            const name = p.key.name.slice();
            if (std.mem.eql(u8, name, "id")) {
                const string = try self.domString(value);
                dom.set_attribute(dom.ctx, owner.element, "id", string.slice()) catch return error.HostRejected;
                return;
            }
            const bindings = self.owned_dom_bindings orelse return error.HostRejected;
            if (std.mem.eql(u8, name, "textContent")) {
                const string = if (value == .null) String{} else try self.domString(value);
                bindings.properties.set_text(dom.ctx, owner.element, string.slice()) catch return error.HostRejected;
            } else if (std.mem.eql(u8, name, "href")) {
                const string = try self.domString(value);
                bindings.properties.set_href(dom.ctx, owner.element, string.slice()) catch return error.HostRejected;
            } else return error.HostRejected;
            return;
        }
        if (self.uint8View(p.object)) |view| if (try typedIndex(view, p.key)) |index| {
            try self.uint8Set(p.object, index, value);
            return;
        };
        if (p.primitive_receiver) |primitive| {
            if (try self.locateProperty(p, false)) |found| {
                if (found.accessor and found.setter != .undefined) {
                    _ = try self.callFunction(found.setter.callable, &.{value}, primitive);
                    return;
                }
            }
            if (self.tokens.strict) _ = try self.raiseNative(.TypeError);
            return;
        }
        if (try self.collectionSizeBrand(p) != null and try self.locateProperty(p, false) == null) {
            if (self.tokens.strict) _ = try self.raiseNative(.TypeError);
            return;
        }
        if (try self.boxedStringOwn(p.object, p.key)) {
            if (self.tokens.strict) _ = try self.raiseNative(.TypeError);
            return;
        }
        if (p.key.isLength() and try self.state.objects.kind(p.object) == .array) {
            if (value == .bigint or value == .object or value == .callable) return error.UnsupportedSyntax;
            const n = try toNumber(value);
            if (!std.math.isFinite(n) or n < 0 or n > 4294967295 or @trunc(n) != n) return error.InvalidOperands;
            self.state.objects.setLength(p.object, @intFromFloat(n)) catch |err| switch (err) {
                error.PropertyNotWritable => if (self.tokens.strict) return self.raiseNativeException(.TypeError),
                else => return err,
            };
            return;
        }
        const existing = if (p.callable_receiver) |ref| try self.callableSetDescriptor(ref, p.key) else try self.locateProperty(p, false);
        if (existing) |found| {
            if (found.accessor) {
                if (found.setter == .undefined) {
                    if (self.tokens.strict) return self.raiseNativeException(.TypeError);
                    return;
                }
                const receiver: Value = if (p.callable_receiver) |ref| .{ .callable = ref } else .{ .object = p.object };
                _ = try self.callFunction(found.setter.callable, &.{value}, receiver);
                return;
            }
            if (!found.owner.identity(p.object)) {
                const inherited = try self.ownDescriptor(found.owner, p.key);
                if ((inherited != null and !inherited.?.attributes.writable) or try self.boxedStringOwn(found.owner, p.key)) {
                    if (self.tokens.strict) return self.raiseNativeException(.TypeError);
                    return;
                }
            }
        } else if (p.key == .name and std.mem.eql(u8, p.key.name.slice(), "__proto__") and
            (try self.actualPrototypeRoots(p.object)).object) return error.UnsupportedSyntax;
        if (existing == null and try self.inheritedInvalidTypedIndex(p)) return;
        self.putOwn(p.object, p.key, value) catch |err| switch (err) {
            error.PropertyNotWritable, error.ObjectNotExtensible => if (self.tokens.strict) return self.raiseNativeException(.TypeError),
            else => return err,
        };
    }

    fn ordinaryStorageReference(original: Value, owner: heap.Ref, key: heap.Key) Property {
        return .{
            .object = owner,
            .key = key,
            .callable_receiver = if (original == .callable and fullyBackedOrdinaryCallable(original.callable)) original.callable else null,
        };
    }

    fn ordinaryDescriptorTarget(self: *Parser, target: Value) Error!heap.Ref {
        if (target == .callable) return (try self.reflectFunctionProperties(target.callable)) orelse error.UnsupportedSyntax;
        if (target != .object) return self.raiseNativeException(.TypeError);
        return target.object;
    }

    fn ownDescriptor(self: *Parser, owner: heap.Ref, key: heap.Key) Error!?heap.Store(Value).Descriptor {
        if (self.uint8View(owner)) |view| if (try typedIndex(view, key)) |index| {
            return if (index == .element) .{
                .value = try self.uint8Value(owner, index.element),
                .attributes = .{ .writable = true, .enumerable = true, .configurable = true },
            } else null;
        };
        const objects = &self.state.objects;
        if (try objects.boxedPrimitive(owner)) |boxed| {
            if (boxed == .string) {
                if (try stringOwnDescriptor(boxed.string, key)) |desc| return desc;
            }
        }
        if (key.isLength() and (try objects.kind(owner)) == .array)
            return .{
                .value = .{ .number = @floatFromInt(try objects.length(owner)) },
                .attributes = .{ .writable = try objects.lengthWritable(owner) },
            };
        return self.storedDescriptor(owner, key);
    }

    fn ownPropertyPredicate(self: *Parser, target: Value, key: heap.Key, enumerable: bool) Error!Value {
        const desc = switch (target) {
            .undefined, .null => return self.raiseNative(.TypeError),
            .boolean, .number, .bigint, .symbol => null, // wrappers for these primitives have no own properties
            .string => try stringOwnDescriptor(target.string, key),
            .object => blk: {
                if (try self.state.objects.boxedPrimitive(target.object)) |primitive| {
                    if (primitive == .string) {
                        if (try stringOwnDescriptor(primitive.string, key)) |own| break :blk own;
                    }
                }
                break :blk try self.ownDescriptor(target.object, key);
            },
            .callable => blk: {
                const owner = (try self.reflectFunctionProperties(target.callable)) orelse return error.UnsupportedSyntax;
                break :blk try self.ownDescriptor(owner, key);
            },
        };
        return .{ .boolean = if (desc) |value| !enumerable or value.attributes.enumerable else false };
    }

    fn getOwnPropertyDescriptor(self: *Parser, target: Value, property: Value) Error!Value {
        if (target == .undefined or target == .null) return self.raiseNative(.TypeError);
        const key = try self.propertyKey(property);
        if (target == .callable) {
            const owner = try self.ordinaryDescriptorTarget(target);
            const own = (try self.ownDescriptor(owner, key)) orelse return .undefined;
            return self.descriptorObject(own);
        }
        if (target == .string) {
            const d = (try stringOwnDescriptor(target.string, key)) orelse return .undefined;
            return self.descriptorObject(d);
        }
        if (target != .object) return .undefined;
        if (try self.state.objects.boxedPrimitive(target.object)) |boxed| {
            if (boxed == .string) {
                if (try stringOwnDescriptor(boxed.string, key)) |d| return self.descriptorObject(d);
            }
        }
        const desc = try self.ownDescriptor(target.object, key) orelse return .undefined;
        return self.descriptorObject(desc);
    }

    fn objectDescriptors(self: *Parser, target: Value) Error!Value {
        if (target == .undefined or target == .null) return self.raiseNative(.TypeError);
        const result = try self.state.objects.create(.ordinary);
        if (target == .string) {
            const len = string_units.length(target.string.slice()) catch return error.InvalidString;
            for (0..len) |i| {
                try self.charge(true);
                const key: heap.Key = .{ .index = @intCast(i) };
                try self.putOwn(result, key, try self.descriptorObject((try stringOwnDescriptor(target.string, key)).?));
            }
            const key = try heap.Key.fromAscii("length");
            try self.putOwn(result, key, try self.descriptorObject((try stringOwnDescriptor(target.string, key)).?));
        }
        if (target != .object and target != .callable) return .{ .object = result };
        const owner = try self.ordinaryDescriptorTarget(target);
        var keys: [heap.max_own_keys]heap.Key = undefined;
        const owned = try self.exoticOwnKeys(owner, false, &keys);
        for (owned) |key| {
            try self.charge(true);
            const descriptor = (try self.ownDescriptor(owner, key)) orelse continue;
            try self.putOwn(result, key, try self.descriptorObject(descriptor));
        }
        return .{ .object = result };
    }

    fn stringOwnDescriptor(text: String, key: heap.Key) Error!?heap.Store(Value).Descriptor {
        if (key.isLength()) return .{
            .value = .{ .number = @floatFromInt(string_units.length(text.slice()) catch return error.InvalidString) },
            .attributes = .{},
        };
        if (key != .index) return null;
        const unit = (string_units.charAt(text.slice(), key.index) catch return error.InvalidString) orelse return null;
        return .{ .value = .{ .string = try String.fromCanonical(unit.slice()) }, .attributes = .{ .enumerable = true } };
    }

    fn descriptorObject(self: *Parser, desc: heap.Store(Value).Descriptor) Error!Value {
        const objects = &self.state.objects;
        const result = try objects.create(.ordinary);
        if (desc.accessor) {
            try self.putOwn(result, try heap.Key.fromAscii("get"), desc.getter orelse .undefined);
            try self.putOwn(result, try heap.Key.fromAscii("set"), desc.setter orelse .undefined);
        } else {
            try self.putOwn(result, try heap.Key.fromAscii("value"), desc.value);
            try self.putOwn(result, try heap.Key.fromAscii("writable"), .{ .boolean = desc.attributes.writable });
        }
        try self.putOwn(result, try heap.Key.fromAscii("enumerable"), .{ .boolean = desc.attributes.enumerable });
        try self.putOwn(result, try heap.Key.fromAscii("configurable"), .{ .boolean = desc.attributes.configurable });
        return .{ .object = result };
    }

    const PropertyPatch = heap.Store(Value).DescriptorPatch;

    fn ownDescriptorPatch(self: *Parser, attributes: Value) Error!PropertyPatch {
        const owner = try self.ordinaryDescriptorTarget(attributes);
        const callable = if (attributes == .callable and fullyBackedOrdinaryCallable(attributes.callable)) attributes.callable else null;
        const enumerable = try self.descriptorField(owner, callable, "enumerable");
        const configurable = try self.descriptorField(owner, callable, "configurable");
        const value = try self.descriptorField(owner, callable, "value");
        const writable = try self.descriptorField(owner, callable, "writable");
        const getter = try self.descriptorField(owner, callable, "get");
        if (getter) |candidate| if (candidate != .undefined and candidate != .callable) return self.raiseNativeException(.TypeError);
        const setter = try self.descriptorField(owner, callable, "set");
        if (setter) |candidate| if (candidate != .undefined and candidate != .callable) return self.raiseNativeException(.TypeError);
        if ((getter != null or setter != null) and (value != null or writable != null)) return self.raiseNativeException(.TypeError);
        return .{
            .value = value,
            .writable = if (writable) |flag| flag.truthy() else null,
            .enumerable = if (enumerable) |flag| flag.truthy() else null,
            .configurable = if (configurable) |flag| flag.truthy() else null,
            .getter = getter,
            .setter = setter,
        };
    }

    fn descriptorField(self: *Parser, source: heap.Ref, callable: ?CallableRef, key: []const u8) Error!?Value {
        const name = try heap.Key.fromAscii(key);
        if (callable) |owner| return self.callablePropertyValue(owner, name);
        const property: Property = .{ .object = source, .key = name };
        if (try self.locateProperty(property, false)) |present| return try self.getLocated(present, property.object);
        return self.standardMember(property);
    }

    fn tryOwnDescriptor(self: *Parser, owner: heap.Ref, key: heap.Key, incoming: PropertyPatch) Error!bool {
        try self.checkStack();
        if (self.uint8View(owner)) |view| if (try typedIndex(view, key)) |index| {
            if (index == .invalid or incoming.getter != null or incoming.setter != null or
                incoming.writable == false or incoming.enumerable == false or incoming.configurable == false) return false;
            if (incoming.value) |value| try self.uint8Set(owner, index, value);
            return true;
        };
        const objects = &self.state.objects;
        var patch = incoming;
        if (key.isLength() and (try objects.kind(owner)) == .array) {
            const new: ?u32 = if (patch.value) |v| blk: {
                // ArraySetLength performs distinct ToUint32 and ToNumber
                // conversions, both of which can invoke user coercion.
                const length: u32 = @bitCast(toInt32(try self.ordinaryNumber(v)));
                const number = try self.ordinaryNumber(v);
                if (number != @as(f64, @floatFromInt(length))) return self.raiseNativeException(.RangeError);
                break :blk length;
            } else null;
            if (patch.configurable == true or patch.enumerable == true or patch.getter != null or patch.setter != null)
                return false;
            objects.defineLength(owner, new, patch.writable) catch |err| switch (err) {
                error.IncompatibleDescriptor => return false,
                else => return err,
            };
            return true;
        }
        if (try self.boxedStringOwn(owner, key)) {
            const existing = (try self.ownDescriptor(owner, key)).?;
            if (patch.configurable == true or patch.writable == true or
                patch.getter != null or patch.setter != null) return false;
            if (patch.enumerable) |flag| if (flag != existing.attributes.enumerable) return false;
            return if (patch.value) |v| (View{ .store = &self.state.bigints }).same(existing.value, v) else true;
        }
        const mapped = self.mappedArgumentCell(owner, key);
        // A writable:false definition without a value must freeze the
        // current parameter value, not the underlying originally stored one.
        if (mapped) |cell| if (patch.writable == false and patch.value == null and patch.getter == null and patch.setter == null) {
            patch.value = self.cells[cell].value;
        };
        const old = try self.storedDescriptor(owner, key);
        const view = View{ .store = &self.state.bigints };
        const same: heap.Store(Value).SameOperands = if (old) |d| .{
            .value = if (patch.value) |v| try view.same(d.value, v) else false,
            .getter = if (patch.getter) |v| try view.same(d.getter orelse .undefined, v) else false,
            .setter = if (patch.setter) |v| try view.same(d.setter orelse .undefined, v) else false,
        } else .{};
        objects.defineOwnData(owner, key, patch, .undefined, same) catch |err| switch (err) {
            error.IncompatibleDescriptor, error.ObjectNotExtensible => return false,
            else => return err,
        };
        if (mapped) |cell| {
            if (incoming.getter != null or incoming.setter != null) {
                self.unmapArgument(owner, key);
            } else {
                if (incoming.value) |value| self.cells[cell].value = value;
                if (incoming.writable == false) self.unmapArgument(owner, key);
            }
        }
        return true;
    }

    fn applyOwnDescriptor(self: *Parser, owner: heap.Ref, key: heap.Key, patch: PropertyPatch) Error!void {
        if (!try self.tryOwnDescriptor(owner, key, patch)) return self.raiseNativeException(.TypeError);
    }

    fn defineProperty(self: *Parser, target: Value, property: Value, attributes: Value) Error!Value {
        const owner = try self.ordinaryDescriptorTarget(target);
        const key = try self.propertyKey(property);
        try self.applyOwnDescriptor(owner, key, try self.ownDescriptorPatch(attributes));
        return target;
    }

    fn defineProperties(self: *Parser, target: Value, properties: Value) Error!Value {
        const owner = try self.ordinaryDescriptorTarget(target);
        if (properties == .undefined or properties == .null) return self.raiseNativeException(.TypeError);
        if (properties == .boolean or properties == .number or properties == .bigint) return target;
        const source = try self.ordinaryDescriptorTarget(try self.makeBox(.Object, &.{properties}));
        var keys: [heap.max_own_keys]heap.Key = undefined;
        const source_keys = try self.exoticOwnKeys(source, false, &keys);
        var patches: [heap.max_own_keys]?PropertyPatch = @splat(null);
        // Finish conversion of every enumerable descriptor before performing
        // any mutation. A failing application thereafter keeps earlier JS
        // writes when caught, with the ordinary VM transaction boundary intact.
        for (source_keys, 0..) |key, i| {
            try self.charge(true);
            const own = (try self.ownDescriptor(source, key)) orelse continue;
            if (!own.attributes.enumerable) continue;
            const val = try self.propertyGet(ordinaryStorageReference(properties, source, key));
            patches[i] = try self.ownDescriptorPatch(val);
        }
        for (source_keys, 0..) |key, i| {
            const patch = patches[i] orelse continue;
            try self.charge(true);
            try self.applyOwnDescriptor(owner, key, patch);
        }
        return target;
    }

    fn exoticOwnKeys(self: *Parser, source: heap.Ref, enumerable: bool, keys: *[heap.max_own_keys]heap.Key) Error![]const heap.Key {
        const own = try self.state.objects.ownKeys(source, enumerable, keys);
        if (self.uint8View(source)) |view| {
            const count: usize = view.len;
            if (own.len + count > keys.len) return error.PropertyLimit;
            std.mem.copyBackwards(heap.Key, keys[count .. count + own.len], own);
            for (0..count) |i| {
                try self.charge(true);
                keys[i] = .{ .index = @intCast(i) };
            }
            return keys[0 .. count + own.len];
        }
        const boxed = try self.state.objects.boxedPrimitive(source) orelse return own;
        if (boxed != .string) return own;
        const unit_count = string_units.length(boxed.string.slice()) catch return error.InvalidString;
        const length_field: usize = if (enumerable) 0 else 1;
        if (own.len + unit_count + length_field > keys.len) return error.PropertyLimit;
        var numbers: usize = 0;
        while (numbers < own.len and own[numbers] == .index) : (numbers += 1) {}
        const total = own.len + unit_count + length_field;
        std.mem.copyBackwards(heap.Key, keys[numbers + unit_count + length_field .. total], keys[numbers..own.len]);
        std.mem.copyBackwards(heap.Key, keys[unit_count .. unit_count + numbers], keys[0..numbers]);
        for (0..unit_count) |index| keys[index] = .{ .index = @intCast(index) };
        if (!enumerable) keys[numbers + unit_count] = try heap.Key.fromAscii("length");
        return keys[0..total];
    }

    fn objectOwnKeys(self: *Parser, value: Value, enumerable: bool) Error!Value {
        return self.objectOwnKeysMode(value, if (enumerable) .enumerable else .names);
    }

    fn objectOwnKeysMode(self: *Parser, value: Value, mode: enum { enumerable, names, all }) Error!Value {
        if (value == .undefined or value == .null) return self.raiseNativeException(.TypeError);
        if (value == .boolean or value == .number or value == .bigint or value == .symbol) return self.makeArray(&.{}, false);
        const source = try self.ordinaryDescriptorTarget(try self.makeBox(.Object, &.{value}));
        var keys: [heap.max_own_keys]heap.Key = undefined;
        const selected = try self.exoticOwnKeys(source, mode == .enumerable, &keys);
        const target = try self.state.objects.create(.array);
        var i: u32 = 0;
        for (selected) |key| {
            if (key == .symbol) {
                if (mode == .all) {
                    try self.putOwn(target, .{ .index = i }, .{ .symbol = key.symbol });
                    i += 1;
                }
                continue;
            }
            const name = switch (key) {
                .symbol => unreachable,
                .name => |n| try String.fromCanonical(n.slice()),
                .index => |index| blk: {
                    var scratch: [10]u8 = undefined;
                    break :blk try String.init(std.fmt.bufPrint(&scratch, "{d}", .{index}) catch unreachable);
                },
            };
            try self.state.objects.put(target, .{ .index = i }, .{ .string = name });
            i += 1;
        }
        return .{ .object = target };
    }

    fn keyString(key: heap.Key) Error!String {
        return switch (key) {
            .name => |name| String.fromCanonical(name.slice()),
            .symbol => error.UnsupportedSyntax,
            .index => |index| blk: {
                var bytes: [10]u8 = undefined;
                break :blk String.init(std.fmt.bufPrint(&bytes, "{d}", .{index}) catch unreachable);
            },
        };
    }

    fn objectAssign(self: *Parser, raw_target: Value, sources: []const Value) Error!Value {
        if (raw_target == .undefined or raw_target == .null) return self.raiseNative(.TypeError);
        const target = try self.makeBox(.Object, &.{raw_target});
        const target_ref = try self.ordinaryDescriptorTarget(target);
        for (sources) |src| {
            if (src == .undefined or src == .null or src == .boolean or src == .number or src == .bigint) continue;
            const source = try self.ordinaryDescriptorTarget(try self.makeBox(.Object, &.{src}));
            var list: [heap.max_own_keys]heap.Key = undefined;
            // Own keys are snapshotted; later descriptors and values are visible after getters.
            for (try self.exoticOwnKeys(source, false, &list)) |key| {
                try self.charge(true);
                const desc = (try self.ownDescriptor(source, key)) orelse continue;
                if (!desc.attributes.enumerable) continue;
                const v = try self.propertyGet(ordinaryStorageReference(src, source, key));
                if (!try self.reflectSet(ordinaryStorageReference(target, target_ref, key), v, target))
                    return self.raiseNative(.TypeError);
            }
        }
        return target;
    }

    /// Explicit @@iterator (including an inherited one) overrides the VM's
    /// native fast paths. Null/undefined are not a request for a fallback:
    /// these consumers require an iterable, unlike Array.from.
    fn requiredIteratorRecord(self: *Parser, input: Value) Error!?IteratorRecord {
        if (input == .callable) return error.UnsupportedSyntax;
        if (input != .object) return null;
        const symbol: Property = .{ .object = input.object, .key = .{ .symbol = @backingInt(SymbolName.iterator) } };
        const has_slot = try self.locateProperty(symbol, false) != null;
        if (!has_slot) {
            const known_protocol = self.state.collections[input.object.slot] != null or
                self.state.collection_iterators[input.object.slot] != null or self.state.array_iterators[input.object.slot] != null or
                self.state.string_iterators[input.object.slot] != null;
            if (known_protocol) return self.raiseNativeException(.TypeError);
            return null;
        }
        const method = try self.propertyGet(symbol);
        if (method != .callable) return self.raiseNativeException(.TypeError);
        return try self.iteratorFromCall(method.callable, input);
    }

    fn objectFromEntries(self: *Parser, input: Value) Error!Value {
        const target = try self.state.objects.create(.ordinary);
        if (input == .object and try self.plainMapEntriesForOwnObject(input.object, target))
            return .{ .object = target };
        if (try self.requiredIteratorRecord(input)) |iterator| {
            while (try self.setKeysStep(iterator)) |entry| {
                self.objectAddEntry(target, entry) catch |err| {
                    try self.iteratorCloseOnThrow(iterator, err);
                    return err;
                };
            }
        } else {
            var text: String = undefined;
            var iter = try self.makeEnumeration(&input, .values, &text);
            while (try self.nextEnumeration(&iter)) |entry| try self.objectAddEntry(target, entry);
        }
        return .{ .object = target };
    }

    fn plainMapEntriesForOwnObject(self: *Parser, source: heap.Ref, target: heap.Ref) Error!bool {
        const box = self.state.collections[source.slot] orelse return false;
        if (box.brand != .Map or self.state.collection_iterator_prototypes[@backingInt(CollectionKind.Map)] != null)
            return false;
        const key: heap.Key = .{ .symbol = @backingInt(SymbolName.iterator) };
        const method = (try self.locateProperty(.{ .object = source, .key = key }, false)) orelse return false;
        if (method.accessor or method.value != .callable or
            method.value.callable.methodAs(CollectionOp, CallableRef.collection_native_base) != .mapEntries) return false;
        // Fresh intrinsic cursor and result pairs are not exposed when
        // every key is primitive. No user code can change the iterator or
        // observe a native pair Get, so emit directly without heap churn.
        for (self.state.collection_entries) |candidate| if (candidate) |entry| {
            if (entry.owner.identity(source) and (entry.key == .object or entry.key == .callable)) return false;
        };
        var serial: u64 = 0;
        while (try self.collectionNext(source, serial)) |entry| {
            serial = entry.serial;
            try self.state.objects.put(target, try self.propertyKey(entry.key), entry.value);
        }
        return true;
    }

    fn objectAddEntry(self: *Parser, target: heap.Ref, entry: Value) Error!void {
        const owner = switch (entry) {
            .object => entry.object,
            .callable => (try self.reflectFunctionProperties(entry.callable)) orelse return error.UnsupportedSyntax,
            else => return self.raiseNativeException(.TypeError),
        };
        const raw_key = try self.propertyGet(.{ .object = owner, .key = .{ .index = 0 }, .primitive_receiver = if (entry == .callable) entry else null });
        const item = try self.propertyGet(.{ .object = owner, .key = .{ .index = 1 }, .primitive_receiver = if (entry == .callable) entry else null });
        const key = try self.propertyKey(raw_key);
        // CreateDataProperty, not a mutation through an inherited setter.
        try self.state.objects.put(target, key, item);
    }

    fn mapGroupBy(self: *Parser, items: Value, callback: Value) Error!Value {
        if (items == .undefined or items == .null or callback != .callable) return self.raiseNative(.TypeError);
        const target = try self.makeCollection(.Map, &.{});
        if (try self.requiredIteratorRecord(items)) |iterator| {
            var index: usize = 0;
            while (try self.setKeysStep(iterator)) |item| : (index += 1) {
                self.mapGroupAppend(target.object, callback.callable, item, index) catch |err| {
                    try self.iteratorCloseOnThrow(iterator, err);
                    return err;
                };
            }
            return target;
        }
        var text: String = undefined;
        var iter = try self.makeEnumeration(&items, .values, &text);
        var index: usize = 0;
        while (try self.nextEnumeration(&iter)) |item| : (index += 1)
            try self.mapGroupAppend(target.object, callback.callable, item, index);
        return target;
    }

    fn mapGroupAppend(self: *Parser, target: heap.Ref, callback: CallableRef, item: Value, index: usize) Error!void {
        const key = try self.callFunction(callback, &.{ item, .{ .number = @floatFromInt(index) } }, .undefined);
        const group = if (try self.collectionFind(target, key)) |slot| self.state.collection_entries[slot].?.value.object else blk: {
            const created = try self.state.objects.create(.array);
            try self.collectionInsert(target, key, .{ .object = created });
            break :blk created;
        };
        const len = try self.state.objects.length(group);
        if (len == std.math.maxInt(u32)) return error.InvalidArrayLength;
        try self.state.objects.put(group, .{ .index = len }, item);
    }

    // IteratorClose on a throw retains the original error even if retrieving
    // or calling return throws. Capacity and policy refusals are not JS throws.
    fn iteratorCloseOnThrow(self: *Parser, iterator: IteratorRecord, err: Error) Error!void {
        switch (err) {
            error.ScriptThrow, error.BigIntTypeError, error.BigIntRangeError, error.SymbolTypeError => {},
            else => return,
        }
        const held = self.thrown;
        self.setKeysClose(iterator) catch |closing| switch (closing) {
            error.ScriptThrow, error.BigIntTypeError, error.BigIntRangeError, error.SymbolTypeError => {},
            else => return closing,
        };
        self.thrown = held;
    }

    fn objectGroupBy(self: *Parser, items: Value, callback: Value) Error!Value {
        if (items == .undefined or items == .null or callback != .callable) return self.raiseNative(.TypeError);
        const target = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(target, .none);
        var index: usize = 0;
        if (try self.requiredIteratorRecord(items)) |iterator| {
            while (try self.setKeysStep(iterator)) |item| : (index += 1) {
                self.objectGroupAppend(target, callback.callable, item, index) catch |err| {
                    try self.iteratorCloseOnThrow(iterator, err);
                    return err;
                };
            }
        } else {
            var text: String = undefined;
            var iter = try self.makeEnumeration(&items, .values, &text);
            while (try self.nextEnumeration(&iter)) |item| : (index += 1) {
                try self.objectGroupAppend(target, callback.callable, item, index);
            }
        }
        return .{ .object = target };
    }

    fn objectGroupAppend(self: *Parser, target: heap.Ref, callback: CallableRef, item: Value, index: usize) Error!void {
        const raw_key = try self.callFunction(callback, &.{ item, .{ .number = @floatFromInt(index) } }, .undefined);
        const key = try self.propertyKey(raw_key);
        const group = if (try self.state.objects.get(target, key)) |existing| existing.object else blk: {
            const created = try self.state.objects.create(.array);
            try self.state.objects.put(target, key, .{ .object = created });
            break :blk created;
        };
        const len = try self.state.objects.length(group);
        if (len == std.math.maxInt(u32)) return error.InvalidArrayLength;
        try self.state.objects.put(group, .{ .index = len }, item);
    }

    fn objectValuesPush(self: *Parser, output: heap.Ref, key: heap.Key, value: Value, index: u32, entries: bool) Error!void {
        try self.charge(true);
        const element = if (entries) try self.makeArray(&.{ .{ .string = try keyString(key) }, value }, false) else value;
        try self.state.objects.put(output, .{ .index = index }, element);
    }

    fn objectValues(self: *Parser, input: Value, entries: bool) Error!Value {
        if (input == .undefined or input == .null) return self.raiseNative(.TypeError);
        const output = try self.state.objects.create(.array);
        if (input != .object and input != .string and input != .callable) return .{ .object = output };
        const source = try self.ordinaryDescriptorTarget(try self.makeBox(.Object, &.{input}));
        var index: u32 = 0;
        var scratch: [heap.max_own_keys]heap.Key = undefined;
        for (try self.exoticOwnKeys(source, true, &scratch)) |key| {
            if (key == .symbol) continue;
            const property = ordinaryStorageReference(input, source, key);
            const desc = (try self.ownDescriptor(source, key)) orelse continue;
            if (!desc.attributes.enumerable) continue;
            try self.objectValuesPush(output, key, try self.propertyGet(property), index, entries);
            index += 1;
        }
        return .{ .object = output };
    }

    const IntegrityOperation = enum { preventExtensions, isExtensible, seal, freeze, isSealed, isFrozen };

    /// This realm owns complete descriptors for plain and bound callables
    /// and the two admitted wrapper constructors. Other native and class
    /// callables remain outside this ordinary integrity path.
    fn fullyBackedOrdinaryCallable(ref: CallableRef) bool {
        return wrapperConstructorOp(ref) != null or ref.methodAs(date_time.Operation, CallableRef.date_native_base) == .Date or
            ref.methodAs(RegExpOp, CallableRef.regexp_native_base) != null or
            ref.methodAs(bigint_intrinsic.Op, CallableRef.bigint_native_base) != null or isBoundFunction(ref) or (ref.epoch != 0 and !isClassCallable(ref));
    }

    fn objectIntegrity(self: *Parser, value: Value, operation: IntegrityOperation) Error!Value {
        if (value == .callable and !fullyBackedOrdinaryCallable(value.callable)) return error.UnsupportedSyntax;
        if (value != .object and value != .callable) {
            return switch (operation) {
                .preventExtensions, .seal, .freeze => value,
                .isExtensible => .{ .boolean = false },
                .isSealed, .isFrozen => .{ .boolean = true },
            };
        }
        const owner = try self.ordinaryDescriptorTarget(value);
        const objects = &self.state.objects;
        switch (operation) {
            .preventExtensions => try objects.preventExtensions(owner),
            .seal, .freeze => {
                if (self.uint8View(owner)) |view| if (view.len != 0) return error.UnsupportedSyntax;
                if (operation == .freeze) {
                    if (self.argument_maps[owner.slot]) |map| {
                        if (map.owner.identity(owner)) for (map.cells, 0..) |cell, index| {
                            if (cell != null) try self.applyOwnDescriptor(owner, .{ .index = @intCast(index) }, .{
                                .writable = false,
                                .configurable = false,
                            });
                        };
                    }
                }
                try objects.setIntegrity(owner, operation == .freeze);
            },
            .isExtensible => return .{ .boolean = try objects.extensible(owner) },
            .isSealed, .isFrozen => {
                if (self.uint8View(owner)) |view| if (view.len != 0) return error.UnsupportedSyntax;
                return .{ .boolean = try objects.hasIntegrity(owner, operation == .isFrozen) };
            },
        }
        return value;
    }

    fn fixtureVerifyProperty(self: *Parser, args: []const Value, host: Host) Error!Value {
        const verdict = host.fixture_heap_verdict orelse return error.HostRejected;
        if (!verdict(host.ctx, args.len >= 3)) return error.HostRejected;
        if (args.len > 4 or (args[1] != .string and args[1] != .symbol)) return error.UnsupportedSyntax;
        const owner = try self.ordinaryDescriptorTarget(args[0]);
        const key = try self.propertyKey(args[1]);
        const objects = &self.state.objects;
        const before = try self.ownDescriptor(owner, key);
        if (args[2] == .undefined) {
            if (!verdict(host.ctx, before == null)) return error.HostRejected;
            return .{ .boolean = true };
        }
        if (!verdict(host.ctx, before != null)) return error.HostRejected;
        if (!verdict(host.ctx, args[2] != .null)) return error.HostRejected;
        if (!verdict(host.ctx, args[2] == .object)) return error.HostRejected;
        const original = before orelse unreachable;
        if (original.accessor) return error.UnsupportedSyntax;
        const expected = try self.ordinaryDescriptorTarget(args[2]);
        var slots: [heap.max_own_keys]heap.Key = undefined;
        const expected_keys = try objects.ownKeys(expected, false, &slots);
        for (expected_keys) |field| {
            if (field == .name and (std.mem.eql(u8, field.name.slice(), "get") or std.mem.eql(u8, field.name.slice(), "set")))
                return error.UnsupportedSyntax;
            const valid = field == .name and std.meta.stringToEnum(enum { value, writable, enumerable, configurable }, field.name.slice()) != null;
            if (!verdict(host.ctx, valid)) return error.HostRejected;
        }
        var restore = false;
        if (args.len == 4 and args[3] != .undefined and args[3] != .null) {
            const options = try self.ordinaryDescriptorTarget(args[3]);
            var options_keys: [heap.max_own_keys]heap.Key = undefined;
            for (try objects.ownKeys(options, false, &options_keys)) |setting| {
                if (setting != .name) return error.UnsupportedSyntax;
                if (std.mem.eql(u8, setting.name.slice(), "restore")) {
                    const flag = (try objects.get(options, setting)).?;
                    restore = flag.truthy();
                } else if (!std.mem.eql(u8, setting.name.slice(), "label")) return error.UnsupportedSyntax;
            }
        }
        const view = View{ .store = &self.state.bigints };
        var good = true;
        if (try objects.get(expected, try heap.Key.fromAscii("value"))) |value| {
            const observed = try self.propertyGet(.{ .object = owner, .key = key });
            if (!try view.same(value, original.value) or !try view.same(value, observed)) good = false;
        }
        if (try objects.get(expected, try heap.Key.fromAscii("enumerable"))) |flag| if (flag != .undefined) {
            if (flag != .boolean or flag.boolean != original.attributes.enumerable) {
                good = false;
            } else {
                var actual_keys: [heap.max_own_keys]heap.Key = undefined;
                var found = false;
                for (try self.exoticOwnKeys(owner, true, &actual_keys)) |entry| if (entry.equal(key)) {
                    found = true;
                    break;
                };
                if (found != flag.boolean) good = false;
            }
        };
        if (try objects.get(expected, try heap.Key.fromAscii("writable"))) |flag| if (flag != .undefined) {
            if (flag != .boolean or flag.boolean != original.attributes.writable) {
                good = false;
            } else {
                const wrote = try self.fixtureProbeWrite(owner, key, key, original.value, null);
                if (wrote != flag.boolean) good = false;
            }
        };
        if (try objects.get(expected, try heap.Key.fromAscii("configurable"))) |flag| if (flag != .undefined) {
            if (flag != .boolean or flag.boolean != original.attributes.configurable) {
                good = false;
            } else {
                _ = if (try self.boxedStringOwn(owner, key)) false else try self.deleteOwn(owner, key);
                if (((try self.ownDescriptor(owner, key)) == null) != flag.boolean) good = false;
            }
        };
        if (!good and !verdict(host.ctx, false)) return error.HostRejected;
        if (restore) try self.applyOwnDescriptor(owner, key, .{
            .value = original.value,
            .writable = original.attributes.writable,
            .enumerable = original.attributes.enumerable,
            .configurable = original.attributes.configurable,
        });
        return .{ .boolean = true };
    }

    const DescriptorCheck = enum { verifyEqualTo, verifyWritable, verifyNotWritable, verifyEnumerable, verifyNotEnumerable, verifyConfigurable, verifyNotConfigurable };

    fn fixtureProbeWrite(self: *Parser, owner: heap.Ref, key: heap.Key, observed_at: heap.Key, old: ?Value, specified: ?Value) Error!bool {
        const objects = &self.state.objects;
        const array_length = key.isLength() and (try objects.kind(owner)) == .array;
        const prior = old orelse .undefined;
        const trial: Value = specified orelse switch (prior) {
            .number => |x| .{ .number = if (x <= 0 or array_length) (if (x == -std.math.inf(f64)) 0 else x + 1) else if (x < std.math.inf(f64)) x - 1 else 0 },
            .bigint => |ref| blk: {
                const a = try self.state.bigints.get(ref);
                const kind: bigint_core.Operator = if (!a.positive or a.limbs.len == 0 or
                    (a.limbs.len == 1 and a.limbs[0] == 0)) .add else .sub;
                break :blk .{ .bigint = try bigint_core.apply(&self.state.bigints, kind, a, bigint_core.one, &self.budget) };
            },
            else => .{ .string = try String.init(if (prior == .string and std.mem.eql(u8, prior.string.slice(), "unlikelyValue"))
                "unlikelyValue2"
            else
                "unlikelyValue") },
        };
        if (array_length) {
            if (trial != .number or !std.math.isFinite(trial.number) or trial.number < 0 or
                trial.number > 4294967295 or @trunc(trial.number) != trial.number) return error.UnsupportedSyntax;
            objects.setLength(owner, @intFromFloat(trial.number)) catch |err| switch (err) {
                error.PropertyNotWritable => {},
                else => return err,
            };
        } else {
            _ = try self.reflectSet(.{ .object = owner, .key = key }, trial, .{ .object = owner });
        }
        const view = View{ .store = &self.state.bigints };
        const wrote = try view.same(try self.propertyGet(.{ .object = owner, .key = observed_at }), trial);
        if (wrote) {
            if (array_length) {
                objects.setLength(owner, @intFromFloat(prior.number)) catch |err| switch (err) {
                    error.PropertyNotWritable => {},
                    else => return err,
                };
            } else if (old != null) {
                self.putOwn(owner, key, prior) catch |err| switch (err) {
                    error.PropertyNotWritable, error.ObjectNotExtensible => {},
                    else => return err,
                };
            } else _ = try self.deleteOwn(owner, key);
        }
        return wrote;
    }

    fn fixtureDescriptorCheck(self: *Parser, kind: DescriptorCheck, args: []const Value, host: Host) Error!Value {
        const verdict = host.fixture_heap_verdict orelse return error.HostRejected;
        if (args.len < 2 or (args[1] != .string and args[1] != .symbol) or args.len > 4) return error.UnsupportedSyntax;
        const owner = try self.ordinaryDescriptorTarget(args[0]);
        const key = try self.propertyKey(args[1]);
        if (kind == .verifyEqualTo) {
            if (args.len != 3) return error.UnsupportedSyntax;
            const view = View{ .store = &self.state.bigints };
            if (!try view.same(try self.propertyGet(.{ .object = owner, .key = key }), args[2]))
                return self.raiseNativeException(.Test262Error);
            return .undefined;
        }
        const descriptor = try self.ownDescriptor(owner, key);
        if (descriptor != null and descriptor.?.accessor) return error.UnsupportedSyntax;
        switch (kind) {
            .verifyEqualTo => unreachable,
            .verifyWritable, .verifyNotWritable => {
                const desired = kind == .verifyWritable;
                const elsewhere = args.len > 2 and args[2].truthy();
                if (!elsewhere) {
                    const current = descriptor orelse return self.raiseNativeException(.TypeError);
                    if (!verdict(host.ctx, current.attributes.writable == desired)) return error.HostRejected;
                }
                const probe = if (elsewhere) try self.propertyKey(args[2]) else key;
                const old = if (descriptor) |d| d.value else null;
                const outcome = try self.fixtureProbeWrite(owner, key, probe, old, if (args.len > 3) args[3] else null);
                if (outcome != desired) return self.raiseNativeException(.Test262Error);
            },
            .verifyEnumerable, .verifyNotEnumerable => {
                const desired = kind == .verifyEnumerable;
                const current = descriptor orelse return self.raiseNativeException(.TypeError);
                if (!verdict(host.ctx, current.attributes.enumerable == desired)) return error.HostRejected;
                var keys: [heap.max_own_keys]heap.Key = undefined;
                var found = false;
                for (try self.exoticOwnKeys(owner, true, &keys)) |entry| if (entry.equal(key)) {
                    found = true;
                    break;
                };
                if (found != desired) return self.raiseNativeException(.Test262Error);
            },
            .verifyConfigurable, .verifyNotConfigurable => {
                const desired = kind == .verifyConfigurable;
                const current = descriptor orelse return self.raiseNativeException(.TypeError);
                if (!verdict(host.ctx, current.attributes.configurable == desired)) return error.HostRejected;
                _ = if (try self.boxedStringOwn(owner, key)) false else try self.deleteOwn(owner, key);
                if (((try self.ownDescriptor(owner, key)) == null) != desired) return self.raiseNativeException(.Test262Error);
            },
        }
        return .undefined;
    }

    fn putOwn(self: *Parser, target: heap.Ref, key: heap.Key, value: Value) Error!void {
        if (self.uint8View(target)) |view| if (try typedIndex(view, key)) |index| {
            if (index == .invalid) return error.PropertyNotWritable;
            return self.uint8Set(target, index, value);
        };
        try self.state.objects.put(target, key, value);
        if (self.mappedArgumentCell(target, key)) |cell| self.cells[cell].value = value;
    }

    fn deleteOwn(self: *Parser, owner: heap.Ref, key: heap.Key) Error!bool {
        if (self.uint8View(owner)) |view| if (try typedIndex(view, key)) |index| return index == .invalid;
        const removed = try self.state.objects.delete(owner, key);
        if (removed) self.unmapArgument(owner, key);
        return removed;
    }

    fn mappedArgumentCell(self: *const Parser, owner: heap.Ref, key: heap.Key) ?u16 {
        if (key != .index or key.index >= max_args or owner.slot >= self.argument_maps.len) return null;
        const map = self.argument_maps[owner.slot] orelse return null;
        if (!map.owner.identity(owner)) return null;
        return map.cells[key.index];
    }

    fn unmapArgument(self: *Parser, owner: heap.Ref, key: heap.Key) void {
        if (self.mappedArgumentCell(owner, key) != null)
            self.argument_maps[owner.slot].?.cells[key.index] = null;
    }

    fn storedDescriptor(self: *const Parser, owner: heap.Ref, key: heap.Key) Error!?heap.Store(Value).Descriptor {
        var descriptor = (try self.state.objects.descriptor(owner, key)) orelse return null;
        if (self.mappedArgumentCell(owner, key)) |cell| descriptor.value = self.cells[cell].value;
        return descriptor;
    }

    fn snapshotMappedArguments(self: *Parser) Error!void {
        // Cells represent live closures only during this execution epoch.
        // Keep durable ordinary descriptor values and never persist a cell
        // index into a later Parser; do this before BigInt root compaction.
        for (self.argument_maps) |maybe| {
            const map = maybe orelse continue;
            for (map.cells, 0..) |cell, index| {
                if (cell) |id| try self.state.objects.put(map.owner, .{ .index = @intCast(index) }, self.cells[id].value);
            }
        }
    }

    const MemberReferenceTiming = enum { eager, class_assignment, property_update };

    const AssignmentReference = union(enum) {
        property: Property,
        class_computed: struct { receiver: CallableRef, name_value: Value },
        update_computed: struct { receiver: Value, name_value: Value },

        fn resolve(self: AssignmentReference, parser: *Parser) Error!Property {
            return switch (self) {
                .property => |p| p,
                // Pinned Chromium coerces at the actual Get/Put, not during
                // evaluation of the LHS. An observable object key is
                // re-coerced on Put after an earlier Get (binary/logical).
                .class_computed => |raw| parser.classPropertyReference(raw.receiver, try parser.propertyKey(raw.name_value)),
                .update_computed => |raw| parser.ownedPropertyReference(raw.receiver, try parser.propertyKey(raw.name_value)),
            };
        }
    };

    fn computedClassAssignmentReference(self: *Parser, receiver: CallableRef) Error!AssignmentReference {
        _ = try self.need(.lbracket);
        const name_value = try self.sequenceExpression(true);
        _ = try self.need(.rbracket);
        return .{ .class_computed = .{ .receiver = receiver, .name_value = name_value } };
    }

    fn callingMemberReference(self: *Parser, base: Value, parts: usize, calls: usize, active: bool) Error!?Property {
        var current = base;
        var this_arg: Value = .undefined;
        for (0..parts + calls) |position| {
            try self.charge(active);
            if (try self.eat(.lparen)) {
                var args: [max_args]Value = undefined;
                const actual = try self.callArgs(&args, active);
                if (active) {
                    if (current != .callable) return self.raiseNativeException(.TypeError);
                    current = try self.callFunction(current.callable, actual, this_arg);
                    this_arg = .undefined;
                }
                continue;
            }
            const key = try self.nextPropertyKey(active);
            if (!active) continue;
            if (current != .object) return self.raiseNativeException(.TypeError);
            const member: Property = .{ .object = current.object, .key = key };
            if (position + 1 == parts + calls) return member;
            this_arg = current;
            current = try self.propertyGet(member);
        }
        return null;
    }

    fn classPropertyReference(self: *Parser, ref: CallableRef, key: heap.Key) Error!Property {
        // Keep the exact callable receiver separate from the heap descriptor
        // owner. A class may inherit a static setter, but writes and the
        // setter's this still refer to the original subclass.
        const own = (try self.classRecord(ref)).properties;
        return .{ .object = own, .key = key, .callable_receiver = ref };
    }

    fn memberReference(self: *Parser, base: Value, count: usize, active: bool) Error!?Property {
        const ref = (try self.memberAssignmentReference(base, count, active, .eager)) orelse return null;
        return try ref.resolve(self);
    }

    fn ownedPropertyReference(self: *Parser, receiver: Value, key: heap.Key) Error!Property {
        if (receiver == .callable and isClassCallable(receiver.callable))
            return self.classPropertyReference(receiver.callable, key);
        const owner = if (receiver == .object) receiver.object else if (receiver == .callable)
            (try self.reflectFunctionProperties(receiver.callable)) orelse return error.UnsupportedSyntax
        else if (receiver == .symbol)
            try self.symbolPrototype()
        else if (receiver == .number or receiver == .boolean)
            (try self.wrapperPrototype(receiver)).?
        else
            return error.UnsupportedSyntax;
        const managed = receiver == .callable and (fullyBackedOrdinaryCallable(receiver.callable) or
            receiver.callable.methodAs(FunctionOp, CallableRef.function_native_base) != null);
        const property: Property = .{
            .object = owner,
            .key = key,
            .primitive_receiver = if (receiver == .symbol or receiver == .number or receiver == .boolean) receiver else null,
            .callable_receiver = if (managed) receiver.callable else null,
        };
        if (receiver == .callable and !managed) {
            if (try self.locateProperty(property, false)) |found| if (found.accessor) return error.UnsupportedSyntax;
        }
        return property;
    }

    fn memberAssignmentReference(self: *Parser, base: Value, count: usize, active: bool, timing: MemberReferenceTiming) Error!?AssignmentReference {
        var receiver = base;
        for (0..count) |i| {
            try self.charge(active);
            const final = i + 1 == count;
            if (active and final and timing == .class_assignment and receiver == .callable and isClassCallable(receiver.callable) and self.tok.kind == .lbracket)
                return try self.computedClassAssignmentReference(receiver.callable);
            if (active and timing == .property_update) {
                if (receiver == .undefined or receiver == .null) {
                    if (try self.eat(.lbracket)) {
                        _ = try self.sequenceExpression(true);
                        _ = try self.need(.rbracket);
                    }
                    // The computed expression runs, but ToObject fails before
                    // converting its result to a property key.
                    return self.raiseNativeException(.TypeError);
                }
                if (final and try self.eat(.lbracket)) {
                    const key_value = try self.sequenceExpression(true);
                    _ = try self.need(.rbracket);
                    return .{ .update_computed = .{ .receiver = receiver, .name_value = key_value } };
                }
            }
            const key = try self.nextPropertyKey(active);
            if (!active) continue;
            const property = try self.ownedPropertyReference(receiver, key);
            if (final) return .{ .property = property };
            receiver = try self.propertyGet(property);
        }
        return null;
    }

    fn arrayLiteral(self: *Parser, active: bool) Error!Value {
        const ref = if (active) try self.state.objects.create(.array) else undefined;
        var length: u32 = 0;
        while (self.tok.kind != .rbracket) {
            try self.charge(active);
            if (try self.eat(.comma)) {
                length += 1; // Elision grows length but creates no property.
                continue;
            }
            const expanding = try self.patternRest();
            const value = try self.expression(1, active);
            if (expanding) {
                if (active) {
                    var storage: String = undefined;
                    var sequence = try self.makeEnumeration(&value, .values, &storage);
                    while (try self.nextEnumeration(&sequence)) |item| {
                        try self.putOwn(ref, .{ .index = length }, item);
                        length += 1;
                    }
                }
            } else {
                if (active) try self.putOwn(ref, .{ .index = length }, value);
                length += 1;
            }
            if (!try self.eat(.comma)) break;
        }
        _ = try self.need(.rbracket);
        if (!active) return .undefined;
        try self.state.objects.setLength(ref, length);
        return .{ .object = ref };
    }

    const ObjectAccessor = enum { get, set };

    fn objectAccessorKind(self: *Parser) Error!?ObjectAccessor {
        if (self.tok.kind != .name) return null;
        const kind = std.meta.stringToEnum(ObjectAccessor, self.tok.bytes) orelse return null;
        var ahead = self.tokens;
        const next = try ahead.next();
        if (next.kind == .lbracket or next.kind == .text or next.kind == .num or
            next.kind == .radix_num or next.kind == .legacy_octal or identifierName(next))
            return kind;
        return null;
    }

    fn objectAccessorName(self: *Parser, kind: ObjectAccessor, key: heap.Key) Error!String {
        var result = try String.init(@tagName(kind));
        if (key == .symbol) {
            if (try self.symbolDescription(key.symbol)) |description| {
                try result.append(" [");
                try result.append(description.slice());
                try result.append("]");
            } else try result.append(" ");
        } else {
            try result.append(" ");
            try result.append((try keyString(key)).slice());
        }
        return result;
    }

    fn computedMethodName(self: *const Parser, key: heap.Key) Error!String {
        if (key != .symbol) return keyString(key);
        const description = (try self.symbolDescription(key.symbol)) orelse return .{};
        var name = try String.init("[");
        try name.append(description.slice());
        try name.append("]");
        return name;
    }

    fn parseAccessor(self: *Parser, offset: usize, kind: ObjectAccessor, active: bool) Error!Value {
        if (self.tok.kind != .lparen) return error.InvalidSyntax;
        const value = try self.functionSyntax(offset, "", false, false, false, .opaque_method, active);
        const template = self.declarations.templateAt(offset) orelse return error.InvalidSyntax;
        if ((kind == .get and template.param_count != 0) or
            (kind == .set and (template.param_count != 1 or template.params[0].rest)))
            return error.InvalidSyntax;
        return value;
    }

    fn defineAccessor(self: *Parser, owner: heap.Ref, key: heap.Key, kind: ObjectAccessor, value: Value, enumerable: bool) Error!void {
        const callable_props = (try self.reflectFunctionProperties(value.callable)).?;
        try self.applyOwnDescriptor(callable_props, try heap.Key.fromAscii("name"), .{
            .value = .{ .string = try self.objectAccessorName(kind, key) },
        });
        return self.applyOwnDescriptor(owner, key, .{
            .getter = if (kind == .get) value else null,
            .setter = if (kind == .set) value else null,
            .enumerable = enumerable,
            .configurable = true,
        });
    }

    fn objectLiteral(self: *Parser, active: bool) Error!Value {
        const ref = if (active) try self.state.objects.create(.ordinary) else undefined;
        var saw_proto_setter = false;
        while (self.tok.kind != .rbrace) {
            try self.charge(active);
            const accessor_offset = self.tokenOffset();
            const accessor = try self.objectAccessorKind();
            if (accessor != null) _ = try self.advance();
            const computed = try self.eat(.lbracket);
            const token = self.tok;
            const key: heap.Key = if (computed) blk: {
                const value = try self.expression(1, active);
                _ = try self.need(.rbracket);
                break :blk if (active) try self.propertyKey(value) else .{ .index = 0 };
            } else blk: {
                _ = try self.advance();
                const text = switch (token.kind) {
                    .text => try decode(token.bytes, self.tokens.strict),
                    .num => try toString(.{ .number = std.fmt.parseFloat(f64, token.bytes) catch return error.InvalidSyntax }),
                    .radix_num => try toString(.{ .number = parseRadix(token.bytes) }),
                    .legacy_octal => try toString(.{ .number = parseIntegerRadix(token.bytes, 3) }),
                    else => if (identifierName(token)) try String.init(token.bytes) else return error.UnsupportedSyntax,
                };
                break :blk try heap.Key.fromJsString(text.slice());
            };
            if (accessor) |kind| {
                const fn_value = try self.parseAccessor(accessor_offset, kind, active);
                if (active) try self.defineAccessor(ref, key, kind, fn_value, true);
                if (!try self.eat(.comma)) break;
                continue;
            }
            const value = if (try self.eat(.colon)) blk: {
                if (!computed and key == .name and std.mem.eql(u8, key.name.slice(), "__proto__")) {
                    // A literal PrototypeSetter is syntax, not an ordinary
                    // own definition or a call to the legacy inherited setter.
                    if (saw_proto_setter) return error.InvalidSyntax;
                    saw_proto_setter = true;
                    const proto = try self.expression(1, active);
                    if (active) switch (proto) {
                        .object => try self.state.objects.setPrototype(ref, .{ .object = proto.object }),
                        .null => try self.state.objects.setPrototype(ref, .none),
                        // A callable is an object, but its stable identity
                        // cannot yet be represented as a prototype edge.
                        .callable => return error.UnsupportedSyntax,
                        else => {},
                    };
                    if (!try self.eat(.comma)) break;
                    continue;
                }
                break :blk try self.expression(1, active);
            } else if (computed and self.tok.kind == .lparen) blk: {
                const method = try self.functionSyntax(accessor_offset, "", false, false, false, .literal_method, active);
                if (active) {
                    self.computed_method_keys[method.callable.index] = key;
                    self.literal_method_homes[method.callable.index] = ref;
                }
                break :blk method;
            } else if (!computed and identifierName(token) and self.tok.kind == .lparen) blk: {
                const offset = @intFromPtr(token.bytes.ptr) - @intFromPtr(self.tokens.source.ptr);
                const method = try self.functionSyntax(offset, token.bytes, false, false, false, .literal_method, active);
                if (active) self.literal_method_homes[method.callable.index] = ref;
                break :blk method;
            } else if (!computed and token.kind == .name and (self.tok.kind == .comma or self.tok.kind == .rbrace)) blk: {
                self.noteArgumentsReference(token.bytes);
                break :blk if (active) try self.readBoundOrImplicitArgument(token.bytes) else .undefined;
            } else return error.UnsupportedSyntax;
            // Literal data properties replace an earlier accessor without
            // invoking it. Object literal writes are definitions, not Set.
            if (active) try self.applyOwnDescriptor(ref, key, .{
                .value = value,
                .writable = true,
                .enumerable = true,
                .configurable = true,
            });
            if (!try self.eat(.comma)) break;
        }
        _ = try self.need(.rbrace);
        return if (active) .{ .object = ref } else .undefined;
    }

    fn arrayReceiver(self: *Parser, value: Value) Error!heap.Ref {
        return switch (value) {
            .undefined, .null => self.raiseNativeException(.TypeError),
            .object => value.object,
            .boolean, .number, .string, .symbol => self.boxPrimitive(value),
            else => error.UnsupportedSyntax,
        };
    }

    fn appendFrom(self: *Parser, target: ArrayDestination, mapper: Value, this_arg: Value, index: u32, input: Value) Error!void {
        try self.charge(true);
        const arguments = [_]Value{ input, .{ .number = @floatFromInt(index) } };
        const value = if (mapper == .callable) try self.callFunction(mapper.callable, &arguments, this_arg) else input;
        try self.defineArrayDestination(target, index, value);
    }

    fn arrayFrom(self: *Parser, source: Value, mapper: Value, this_arg: Value, allocator: ?CallableRef) Error!Value {
        if (mapper != .undefined and mapper != .callable) return self.raiseNative(.TypeError);
        if (source == .undefined or source == .null) return self.raiseNative(.TypeError);
        if (source == .callable and !fullyBackedOrdinaryCallable(source.callable))
            return error.UnsupportedSyntax;
        var has_explicit_iterator = false;
        if (source == .object or source == .callable) {
            const symbol: heap.Key = .{ .symbol = @backingInt(SymbolName.iterator) };
            const iter_method: ?Value = if (source == .callable)
                try self.callablePropertyValue(source.callable, symbol)
            else method: {
                const prop: Property = .{ .object = source.object, .key = symbol };
                break :method if ((try self.locateProperty(prop, false)) != null) try self.propertyGet(prop) else null;
            };
            has_explicit_iterator = iter_method != null;
            const record: ?CallableRef = if (iter_method) |method| explicit: {
                if (method == .undefined or method == .null) break :explicit null;
                if (method != .callable) return self.raiseNative(.TypeError);
                break :explicit method.callable;
            } else null;
            if (record) |method| {
                var output: ArrayDestination = undefined;
                if (allocator != null) output = try self.createFromDestination(allocator, null);
                const iterator = try self.iteratorFromCall(method, source);
                if (allocator == null) output = try self.createFromDestination(null, null);
                var index: u32 = 0;
                while (try self.setKeysStep(iterator)) |item| : (index += 1) {
                    if (index == std.math.maxInt(u32)) return error.InvalidArrayLength;
                    self.appendFrom(output, mapper, this_arg, index, item) catch |err| {
                        try self.iteratorCloseOnThrow(iterator, err);
                        return err;
                    };
                }
                if (!output.fresh) try self.setArrayDestinationLength(output, index);
                return .{ .object = output.ref };
            }
        }
        const boxed = if (source == .object) try self.state.objects.boxedPrimitive(source.object) else null;
        const string_source: ?String = if (source == .string) source.string else if (!has_explicit_iterator and boxed != null and boxed.? == .string and try self.state.objects.prototype(source.object) == .standard)
            boxed.?.string
        else
            null;
        if (string_source) |text| {
            const output = try self.createFromDestination(allocator, null);
            const view = std.unicode.Wtf8View.init(text.slice()) catch return error.InvalidString;
            var sequence = view.iterator();
            var index: u32 = 0;
            // Default string iteration uses Unicode code points; array-like
            // string indexed properties elsewhere remain UTF-16 code units.
            while (sequence.nextCodepointSlice()) |unit| : (index += 1) {
                try self.appendFrom(output, mapper, this_arg, index, .{ .string = try String.fromCanonical(unit) });
            }
            if (!output.fresh) try self.setArrayDestinationLength(output, index);
            return .{ .object = output.ref };
        } else if (source == .object) {
            const iterator = !has_explicit_iterator and (try self.state.objects.kind(source.object)) == .array and (try self.actualPrototypeRoots(source.object)).array;
            const raw_length = try self.propertyGet(.{ .object = source.object, .key = try heap.Key.fromAscii("length") });
            const length = @max(0, try self.arrayInteger(raw_length));
            if (length > 4294967295) {
                if (allocator != null) return error.UnsupportedSyntax;
                return self.raiseNative(.RangeError);
            }
            const snapshot: u32 = @intFromFloat(length);
            const output = try self.createFromDestination(allocator, if (iterator) null else snapshot);
            var index: u32 = 0;
            while (index < (if (iterator) try self.state.objects.length(source.object) else snapshot)) : (index += 1) {
                const element = (try self.arrayElement(source.object, index)) orelse .undefined;
                try self.appendFrom(output, mapper, this_arg, index, element);
            }
            if (!output.fresh) try self.setArrayDestinationLength(output, index);
            return .{ .object = output.ref };
        }
        if (source == .callable) {
            const owner: ArrayLikeOwner = .{ .callable = source.callable };
            const length = try self.readArrayLikeLength(owner);
            if (length > 4294967295) {
                if (allocator != null) return error.UnsupportedSyntax;
                return self.raiseNative(.RangeError);
            }
            const snapshot: u32 = @intCast(length);
            const output = try self.createFromDestination(allocator, snapshot);
            for (0..snapshot) |index| {
                const element = (try self.readArrayElement(owner, @intCast(index))) orelse .undefined;
                try self.appendFrom(output, mapper, this_arg, @intCast(index), element);
            }
            if (!output.fresh) try self.setArrayDestinationLength(output, snapshot);
            return .{ .object = output.ref };
        }
        const output = try self.createFromDestination(allocator, 0);
        if (!output.fresh) try self.setArrayDestinationLength(output, 0);
        return .{ .object = output.ref };
    }

    fn createFromDestination(self: *Parser, allocator: ?CallableRef, length: ?u32) Error!ArrayDestination {
        if (allocator) |candidate| {
            if (try self.ordinaryConstructibleOrNone(candidate)) |ctor| {
                const one = [_]Value{.{ .number = @floatFromInt(length orelse 0) }};
                return self.constructArrayDestination(ctor, if (length == null) &.{} else &one);
            }
        }
        return .{ .ref = try self.state.objects.create(.array), .fresh = true };
    }

    const ByteBrand = enum { buffer, view, uint8, typed };
    const ByteOp = enum {
        ArrayBuffer,
        DataView,
        Uint8Array,
        typedArrayConstructor,
        typedBuffer,
        typedByteOffset,
        typedByteLength,
        typedLength,
        typedTag,
        typedKeys,
        typedValues,
        typedEntries,
        isView,
        species,
        bufferByteLength,
        bufferMaxByteLength,
        bufferResizable,
        bufferDetached,
        viewBuffer,
        viewByteOffset,
        viewByteLength,
        getInt8,
        getUint8,
        getInt16,
        getUint16,
        getInt32,
        getUint32,
        getFloat32,
        getFloat64,
        setInt8,
        setUint8,
        setInt16,
        setUint16,
        setInt32,
        setUint32,
        setFloat32,
        setFloat64,
        getFloat16,
        setFloat16,
        getBigInt64,
        getBigUint64,
        setBigInt64,
        setBigUint64,
        bufferSlice,
        fromHex,
        toHex,
        setFromHex,
        fromBase64,
        toBase64,
        setFromBase64,
        typedAt,
        typedFill,
        typedSubarray,
        typedSet,
        typedCopyWithin,
        typedReverse,

        fn callable(op: ByteOp) Value {
            return .{ .callable = CallableRef.method(ByteOp, op, CallableRef.byte_native_base) };
        }

        fn isConstructor(op: ByteOp) bool {
            return op == .ArrayBuffer or op == .DataView or op == .Uint8Array or op == .typedArrayConstructor;
        }

        fn functionName(op: ByteOp) []const u8 {
            return switch (op) {
                .species => "get [Symbol.species]",
                .typedArrayConstructor => "TypedArray",
                .typedBuffer => "get buffer",
                .typedByteOffset => "get byteOffset",
                .typedByteLength => "get byteLength",
                .typedLength => "get length",
                .typedTag => "get [Symbol.toStringTag]",
                .typedKeys => "keys",
                .typedValues => "values",
                .typedEntries => "entries",
                .typedAt => "at",
                .typedFill => "fill",
                .typedSubarray => "subarray",
                .typedSet => "set",
                .typedCopyWithin => "copyWithin",
                .typedReverse => "reverse",
                .bufferByteLength, .viewByteLength => "get byteLength",
                .bufferMaxByteLength => "get maxByteLength",
                .bufferResizable => "get resizable",
                .bufferDetached => "get detached",
                .bufferSlice => "slice",
                .viewBuffer => "get buffer",
                .viewByteOffset => "get byteOffset",
                else => @tagName(op),
            };
        }

        fn arity(op: ByteOp) f64 {
            return switch (op) {
                .Uint8Array => 3,
                .ArrayBuffer, .DataView, .isView, .fromHex, .setFromHex, .fromBase64, .setFromBase64, .typedAt, .typedFill, .typedSet, .getInt8, .getUint8, .getInt16, .getUint16, .getInt32, .getUint32, .getFloat32, .getFloat64, .getFloat16, .getBigInt64, .getBigUint64 => 1,
                .setInt8, .setUint8, .setInt16, .setUint16, .setInt32, .setUint32, .setFloat32, .setFloat64, .setFloat16, .setBigInt64, .setBigUint64, .bufferSlice, .typedSubarray, .typedCopyWithin => 2,
                else => 0,
            };
        }
    };

    fn isTypedArrayConstructor(ref: CallableRef) bool {
        const op = ref.methodAs(ByteOp, CallableRef.byte_native_base) orelse return false;
        return op == .Uint8Array or op == .typedArrayConstructor;
    }

    fn byteGlobal(name: []const u8) ?ByteOp {
        if (std.mem.eql(u8, name, "ArrayBuffer")) return .ArrayBuffer;
        if (std.mem.eql(u8, name, "DataView")) return .DataView;
        if (std.mem.eql(u8, name, "Uint8Array")) return .Uint8Array;
        return null;
    }

    fn byteGetter(self: *Parser, owner: heap.Ref, name: []const u8, op: ByteOp) Error!void {
        try self.applyOwnDescriptor(owner, try heap.Key.fromAscii(name), .{
            .getter = op.callable(),
            .configurable = true,
        });
    }

    fn bytePrototype(self: *Parser, brand: ByteBrand) Error!heap.Ref {
        try self.checkStack();
        const slot = &self.state.byte_prototypes[@backingInt(brand)];
        if (slot.*) |known| return known;
        const object = try self.state.objects.create(.ordinary);
        const ctor: ByteOp = switch (brand) {
            .buffer => .ArrayBuffer,
            .view => .DataView,
            .typed => .typedArrayConstructor,
            .uint8 => .Uint8Array,
        };
        try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii("constructor"), ctor.callable());
        if (brand == .buffer or brand == .view) try self.applyOwnDescriptor(object, .{ .symbol = @backingInt(SymbolName.toStringTag) }, .{
            .value = .{ .string = try String.init(ctor.functionName()) },
            .configurable = true,
        });
        if (brand == .buffer) {
            try self.byteGetter(object, "byteLength", .bufferByteLength);
            try self.byteGetter(object, "maxByteLength", .bufferMaxByteLength);
            try self.byteGetter(object, "resizable", .bufferResizable);
            try self.byteGetter(object, "detached", .bufferDetached);
            try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii("slice"), ByteOp.bufferSlice.callable());
        } else if (brand == .uint8) {
            try self.state.objects.setPrototype(object, .{ .object = try self.bytePrototype(.typed) });
            try self.applyOwnDescriptor(object, try heap.Key.fromAscii("BYTES_PER_ELEMENT"), .{ .value = .{ .number = 1 } });
            try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii("toHex"), ByteOp.toHex.callable());
            try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii("setFromHex"), ByteOp.setFromHex.callable());
            try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii("toBase64"), ByteOp.toBase64.callable());
            try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii("setFromBase64"), ByteOp.setFromBase64.callable());
        } else if (brand == .typed) {
            try self.byteGetter(object, "buffer", .typedBuffer);
            try self.byteGetter(object, "byteOffset", .typedByteOffset);
            try self.byteGetter(object, "byteLength", .typedByteLength);
            try self.byteGetter(object, "length", .typedLength);
            try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii("keys"), ByteOp.typedKeys.callable());
            try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii("values"), ByteOp.typedValues.callable());
            try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii("entries"), ByteOp.typedEntries.callable());
            for ([_]ByteOp{ .typedAt, .typedFill, .typedSubarray, .typedSet, .typedCopyWithin, .typedReverse }) |method|
                try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii(method.functionName()), method.callable());
            try self.applyOwnDescriptor(object, .{ .symbol = @backingInt(SymbolName.iterator) }, .{
                .value = ByteOp.typedValues.callable(),
                .writable = true,
                .configurable = true,
            });
            try self.applyOwnDescriptor(object, .{ .symbol = @backingInt(SymbolName.toStringTag) }, .{
                .getter = ByteOp.typedTag.callable(),
                .configurable = true,
            });
        } else {
            try self.byteGetter(object, "buffer", .viewBuffer);
            try self.byteGetter(object, "byteOffset", .viewByteOffset);
            try self.byteGetter(object, "byteLength", .viewByteLength);
            const operations = [_]ByteOp{
                .getInt8,    .getUint8,   .getInt16,    .getUint16,    .getInt32,    .getUint32,    .getFloat32, .getFloat64,
                .setInt8,    .setUint8,   .setInt16,    .setUint16,    .setInt32,    .setUint32,    .setFloat32, .setFloat64,
                .getFloat16, .setFloat16, .getBigInt64, .getBigUint64, .setBigInt64, .setBigUint64,
            };
            for (operations) |op|
                try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii(op.functionName()), op.callable());
        }
        slot.* = object;
        return object;
    }

    fn byteFunctionOwner(self: *Parser, op: ByteOp) Error!heap.Ref {
        const slot = &self.state.byte_functions[@backingInt(op)];
        if (slot.*) |known| return known;
        const object = try self.nativeFunctionProperties(slot, op.functionName(), op.arity());
        if (op.isConstructor()) {
            const proto = try self.bytePrototype(switch (op) {
                .ArrayBuffer => .buffer,
                .DataView => .view,
                .Uint8Array => .uint8,
                .typedArrayConstructor => .typed,
                else => unreachable,
            });
            try self.applyOwnDescriptor(object, try heap.Key.fromAscii("prototype"), .{ .value = .{ .object = proto } });
        }
        if (op == .Uint8Array) {
            try self.applyOwnDescriptor(object, try heap.Key.fromAscii("BYTES_PER_ELEMENT"), .{ .value = .{ .number = 1 } });
            try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii("fromHex"), ByteOp.fromHex.callable());
            try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii("fromBase64"), ByteOp.fromBase64.callable());
        }
        if (op == .ArrayBuffer)
            try self.state.objects.seedIntrinsic(object, try heap.Key.fromAscii("isView"), ByteOp.isView.callable());
        if (op == .ArrayBuffer or op == .typedArrayConstructor) {
            try self.applyOwnDescriptor(object, .{ .symbol = @backingInt(SymbolName.species) }, .{
                .getter = ByteOp.species.callable(),
                .configurable = true,
            });
        }
        return object;
    }

    fn byteToIndex(self: *Parser, value: Value) Error!u64 {
        const n = try self.ordinaryNumber(value);
        if (std.math.isNan(n) or n == 0) return 0;
        const integer = @trunc(n);
        if (integer < 0 or integer > 9007199254740991) return self.raiseNativeException(.RangeError);
        return @intFromFloat(integer);
    }

    fn constructByteObject(self: *Parser, op: ByteOp, target: CallableRef, args: []const Value, new_target: CallableRef) Error!Value {
        if (self.parser_dom_syntax) return error.UnsupportedSyntax;
        const first: Value = if (args.len > 0) args[0] else .undefined;
        const second: Value = if (args.len > 1) args[1] else .undefined;
        if (op == .typedArrayConstructor) return self.raiseNativeException(.TypeError);
        if (op == .Uint8Array) return self.constructUint8(target, new_target, args);
        if (op == .ArrayBuffer) {
            const length = try self.byteToIndex(first);
            if (second == .object) {
                const option = try self.propertyGet(.{ .object = second.object, .key = try heap.Key.fromAscii("maxByteLength") });
                if (option != .undefined) {
                    const maximum = try self.byteToIndex(option);
                    if (length > maximum) return self.raiseNativeException(.RangeError);
                    return error.UnsupportedSyntax; // Resizable ownership and resizing are not represented.
                }
            } else if (second == .callable) {
                return error.UnsupportedSyntax; // Callable options are objects in ECMAScript.
            }
            const proto = (try self.explicitConstructionPrototype(target, new_target)) orelse try self.bytePrototype(.buffer);
            if (length > byte_store.capacity or !self.state.byte_storage.canAllocate(@intCast(length))) return error.WorkLimit;
            // Allocation work is charged in 64-byte portions. Exhaustion is
            // a VM budget hold, not an invented JavaScript RangeError.
            for (0..(@as(usize, @intCast(length)) + 63) / 64) |_| try self.charge(true);
            const object = try self.state.objects.create(.ordinary);
            try self.state.objects.setPrototype(object, .{ .object = proto });
            self.state.byte_storage.allocate(object, @intCast(length)) catch |err| switch (err) {
                error.Capacity => return error.WorkLimit,
                error.InvalidRef, error.Bounds => return error.InvalidObjectRef,
            };
            return .{ .object = object };
        }
        if (first != .object) return self.raiseNativeException(.TypeError);
        const buffer = self.state.byte_storage.buffer(first.object) orelse return self.raiseNativeException(.TypeError);
        const offset = try self.byteToIndex(second);
        if (offset > buffer.len) return self.raiseNativeException(.RangeError);
        const third: Value = if (args.len > 2) args[2] else .undefined;
        const length = if (third == .undefined) buffer.len - offset else try self.byteToIndex(third);
        if (length > buffer.len - offset) return self.raiseNativeException(.RangeError);
        const proto = (try self.explicitConstructionPrototype(target, new_target)) orelse try self.bytePrototype(.view);
        const object = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(object, .{ .object = proto });
        self.state.byte_storage.createView(object, buffer.owner, @intCast(offset), @intCast(length)) catch
            return error.InvalidObjectRef;
        return .{ .object = object };
    }

    fn uint8View(self: *const Parser, owner: heap.Ref) ?byte_store.View {
        const view = self.state.byte_storage.view(owner) orelse return null;
        return if (view.kind == .uint8) view else null;
    }

    fn constructUint8(self: *Parser, target: CallableRef, new_target: CallableRef, args: []const Value) Error!Value {
        const first: Value = if (args.len > 0) args[0] else .undefined;
        const second: Value = if (args.len > 1) args[1] else .undefined;
        const third: Value = if (args.len > 2) args[2] else .undefined;
        var source: ?byte_store.View = null;
        var buffer: ?byte_store.Buffer = null;
        var offset: u64 = 0;
        var length: u64 = 0;
        var array_like: ?heap.Ref = null;
        var items: [heap.max_own_keys]Value = undefined;
        var count: usize = 0;

        // GetPrototypeFromConstructor happens before ToIndex on the buffer
        // (or allocation length) path.
        const proto = (try self.explicitConstructionPrototype(target, new_target)) orelse try self.bytePrototype(.uint8);
        switch (first) {
            .object => |ref| {
                buffer = self.state.byte_storage.buffer(ref);
                if (buffer) |owner| {
                    offset = try self.byteToIndex(second);
                    const wanted: ?u64 = if (third == .undefined) null else try self.byteToIndex(third);
                    if (offset > owner.len) return self.raiseNativeException(.RangeError);
                    length = wanted orelse owner.len - offset;
                    if (length > owner.len - offset) return self.raiseNativeException(.RangeError);
                } else if (self.uint8View(ref)) |typed| {
                    source = typed;
                    length = typed.len;
                } else {
                    const method = try self.propertyGet(.{ .object = ref, .key = .{ .symbol = @backingInt(SymbolName.iterator) } });
                    if (method == .undefined or method == .null) {
                        array_like = ref;
                        length = @intFromFloat(try self.arrayLikeLength(ref));
                    } else {
                        if (method != .callable) return self.raiseNativeException(.TypeError);
                        const record = try self.iteratorFromCall(method.callable, first);
                        // IterableToList finishes collection before numeric
                        // conversion. This bounded VM holds oversized lists.
                        while (try self.setKeysStep(record)) |item| {
                            if (count == items.len) return error.WorkLimit;
                            items[count] = item;
                            count += 1;
                        }
                        length = count;
                    }
                }
            },
            .callable => return error.UnsupportedSyntax,
            else => length = try self.byteToIndex(first),
        }
        if (buffer == null) {
            if (length > byte_store.capacity or !self.state.byte_storage.canAllocate(@intCast(length))) return error.WorkLimit;
            for (0..(@as(usize, @intCast(length)) + 63) / 64) |_| try self.charge(true);
            const backing = try self.state.objects.create(.ordinary);
            try self.state.objects.setPrototype(backing, .{ .object = try self.bytePrototype(.buffer) });
            self.state.byte_storage.allocate(backing, @intCast(length)) catch return error.InvalidObjectRef;
            if (source) |typed| self.state.byte_storage.copyRange(typed.buffer, typed.offset, backing, typed.len) catch
                return error.InvalidObjectRef;
            buffer = self.state.byte_storage.buffer(backing).?;
        }
        const owner = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(owner, .{ .object = proto });
        self.state.byte_storage.createKindView(owner, buffer.?.owner, @intCast(offset), @intCast(length), .uint8) catch
            return error.InvalidObjectRef;
        if (array_like) |ref| for (0..@as(usize, @intCast(length))) |i| {
            try self.charge(true);
            const item = try self.propertyGet(.{ .object = ref, .key = .{ .index = @intCast(i) } });
            try self.uint8Set(owner, .{ .element = i }, item);
        };
        for (items[0..count], 0..) |item, i| try self.uint8Set(owner, .{ .element = i }, item);
        return .{ .object = owner };
    }

    const TypedIndex = union(enum) { invalid, element: usize };

    fn typedIndex(view: byte_store.View, key: heap.Key) Error!?TypedIndex {
        switch (key) {
            .symbol => return null,
            .index => |index| return if (index < view.len) .{ .element = index } else .invalid,
            .name => |name| {
                const text = name.slice();
                if (text.len == 0) return null;
                if (!(std.ascii.isDigit(text[0]) or text[0] == '-' or text[0] == 'N' or text[0] == 'I')) return null;
                if (std.mem.eql(u8, text, "-0")) return .invalid;
                const canonical = try formatDecimalNumber(numberFromString(text));
                // Any canonical numeric name that is an in-bounds element is
                // already represented by heap.Key.index, never by Key.name.
                return if (std.mem.eql(u8, canonical.slice(), text)) .invalid else null;
            },
        }
    }

    fn inheritedInvalidTypedIndex(self: *Parser, p: Property) Error!bool {
        if (self.state.byte_prototypes[@backingInt(ByteBrand.uint8)] == null) return false;
        var current = p.object;
        for (0..heap.max_objects + 1) |_| {
            if (self.uint8View(current)) |view| if (try typedIndex(view, p.key)) |index| return index == .invalid;
            if (try self.ownDescriptor(current, p.key) != null) return false;
            current = (try self.nextPrototype(current)) orelse return false;
            try self.charge(true);
        }
        return error.DepthLimit;
    }

    fn uint8Value(self: *const Parser, owner: heap.Ref, index: usize) Error!Value {
        const raw = self.state.byte_storage.read(owner, index, 1, false) catch return error.InvalidObjectRef;
        return .{ .number = @floatFromInt(raw) };
    }

    fn uint8Set(self: *Parser, owner: heap.Ref, index: TypedIndex, value: Value) Error!void {
        const bits = try self.byteStoreValue(.setUint8, value);
        if (index == .element) self.state.byte_storage.write(owner, index.element, 1, false, bits) catch
            return error.InvalidObjectRef;
    }

    fn byteToBigIntResidue(self: *Parser, value: Value) Error!u64 {
        // Unlike the BigInt constructor, ToBigInt must reject JS Numbers.
        // Standalone callable objects still lack full ToPrimitive backing.
        if (value == .callable) return error.UnsupportedSyntax;
        const primitive = try self.hostedOrdinaryPrimitive(value, .number);
        return switch (primitive) {
            .bigint => |ref| bigint_core.byteResidue64(try self.state.bigints.get(ref)),
            .boolean => |flag| @intFromBool(flag),
            .string => |text| blk: {
                const ref = (try self.stringBigInt(text.slice())) orelse
                    return self.raiseNativeException(.SyntaxError);
                break :blk bigint_core.byteResidue64(try self.state.bigints.get(ref));
            },
            .number, .undefined, .null, .symbol => self.raiseNativeException(.TypeError),
            .object, .callable => error.UnsupportedSyntax,
        };
    }

    fn byteStoreValue(self: *Parser, op: ByteOp, value: Value) Error!u64 {
        if (op == .setBigInt64 or op == .setBigUint64) return self.byteToBigIntResidue(value);
        const number = try self.ordinaryNumber(value);
        return switch (op) {
            .setInt8, .setUint8, .setInt16, .setUint16, .setInt32, .setUint32 => @as(u32, @bitCast(toInt32(number))),
            .setFloat16 => byte_store.encodeBinary16(number),
            .setFloat32 => if (std.math.isNan(number)) 0x7fc00000 else @as(u32, @bitCast(@as(f32, @floatCast(number)))),
            .setFloat64 => if (std.math.isNan(number)) 0x7ff8000000000000 else @bitCast(number),
            else => unreachable,
        };
    }

    fn byteSpecies(self: *Parser, source: heap.Ref, fallback: ByteOp) Error!CallableRef {
        const intrinsic = fallback.callable().callable;
        const original = try self.propertyGet(.{ .object = source, .key = try heap.Key.fromAscii("constructor") });
        if (original == .undefined) return intrinsic;
        const key: heap.Key = .{ .symbol = @backingInt(SymbolName.species) };
        const selected = switch (original) {
            .object => try self.propertyGet(.{ .object = original.object, .key = key }),
            .callable => try self.ordinaryCallableMember(original.callable, key, false),
            else => return self.raiseNativeException(.TypeError),
        };
        switch (selected) {
            .undefined, .null => return intrinsic,
            .callable => return (try self.ordinaryConstructibleOrNone(selected.callable)) orelse
                return self.raiseNativeException(.TypeError),
            else => return self.raiseNativeException(.TypeError),
        }
    }

    fn fixedByteSlice(self: *Parser, receiver: Value, args: []const Value) Error!Value {
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        if (receiver != .object) return self.raiseNativeException(.TypeError);
        const source = self.state.byte_storage.buffer(receiver.object) orelse return self.raiseNativeException(.TypeError);
        const begin_index = try self.arrayClamp(if (args.len > 0) args[0] else .undefined, source.len);
        const end_index = if (args.len < 2 or args[1] == .undefined) @as(u32, source.len) else try self.arrayClamp(args[1], source.len);
        const count = end_index -| begin_index;
        const species = try self.byteSpecies(source.owner, .ArrayBuffer);
        const result = try self.instantiateCallable(species, &.{.{ .number = @floatFromInt(count) }}, species);
        if (result != .object or result.object.identity(source.owner)) return self.raiseNativeException(.TypeError);
        const destination = self.state.byte_storage.buffer(result.object) orelse return self.raiseNativeException(.TypeError);
        if (destination.len < count) return self.raiseNativeException(.TypeError);
        // Do not snapshot bytes ahead of user code. Species and coercion can
        // mutate the source with DataView, and those real writes are copied.
        for (0..(@as(usize, count) + 63) / 64) |_| try self.charge(true);
        self.state.byte_storage.copyRange(source.owner, begin_index, destination.owner, count) catch
            return error.InvalidObjectRef;
        return result;
    }

    fn writeBytePrefix(self: *Parser, owner: heap.Ref, decoded: []const u8) Error!void {
        for (decoded, 0..) |byte, index| self.state.byte_storage.write(owner, index, 1, false, byte) catch
            return error.InvalidObjectRef;
    }

    fn fromHex(self: *Parser, input: Value) Error!Value {
        if (input != .string) return self.raiseNativeException(.TypeError);
        var decoded: [max_string / 2]u8 = undefined;
        const result = byte_hex.decodePrefix(input.string.slice(), &decoded, self.budget);
        self.budget -= result.steps;
        switch (result.status) {
            .invalid_wtf8 => return error.InvalidString,
            .odd_length, .invalid_digit => return self.raiseNativeException(.SyntaxError),
            .work_limit => return error.WorkLimit,
            .done => {},
        }
        const ctor = ByteOp.Uint8Array.callable().callable;
        const output = try self.constructByteObject(.Uint8Array, ctor, &.{.{ .number = @floatFromInt(result.written) }}, ctor);
        try self.writeBytePrefix(output.object, decoded[0..result.written]);
        return output;
    }

    fn setFromHex(self: *Parser, owner: heap.Ref, view: byte_store.View, input: Value) Error!Value {
        if (input != .string) return self.raiseNativeException(.TypeError);
        var decoded: [max_string / 2]u8 = undefined;
        const result = byte_hex.decodePrefix(input.string.slice(), decoded[0..@min(view.len, decoded.len)], self.budget);
        self.budget -= result.steps;
        switch (result.status) {
            .invalid_wtf8 => return error.InvalidString,
            .odd_length => return self.raiseNativeException(.SyntaxError),
            .work_limit => return error.WorkLimit,
            .invalid_digit, .done => {},
        }
        // A caught language exception leaves completed writes observable to
        // aliases. A host refusal never publishes an incomplete transaction.
        try self.writeBytePrefix(owner, decoded[0..result.written]);
        if (result.status == .invalid_digit) return self.raiseNativeException(.SyntaxError);
        return self.byteWriteResult(result.read, result.written);
    }

    fn byteWriteResult(self: *Parser, read: usize, written: usize) Error!Value {
        const record = try self.state.objects.create(.ordinary);
        try self.putOwn(record, try heap.Key.fromAscii("read"), .{ .number = @floatFromInt(read) });
        try self.putOwn(record, try heap.Key.fromAscii("written"), .{ .number = @floatFromInt(written) });
        return .{ .object = record };
    }

    fn toHex(self: *Parser, owner: heap.Ref, view: byte_store.View) Error!Value {
        if (view.len > max_string / 2) return error.StringLimit;
        if (view.len > self.budget) return error.WorkLimit;
        var bytes: [max_string / 2]u8 = undefined;
        for (bytes[0..view.len], 0..) |*byte, index| {
            const native = self.state.byte_storage.read(owner, index, 1, false) catch return error.InvalidObjectRef;
            byte.* = @intCast(native);
        }
        var output: String = .{};
        const result = byte_hex.encodeLower(bytes[0..view.len], &output.buf, self.budget);
        self.budget -= result.steps;
        switch (result.status) {
            .work_limit => return error.WorkLimit,
            .output_limit => return error.StringLimit,
            .done => {},
        }
        output.len = result.written;
        return .{ .string = output };
    }

    fn base64Option(self: *Parser, options: Value, name: []const u8) Error!Value {
        const key = try heap.Key.fromAscii(name);
        return switch (options) {
            .undefined => .undefined,
            .object => self.propertyGet(.{ .object = options.object, .key = key }),
            .callable => self.ordinaryCallableMember(options.callable, key, false),
            else => self.raiseNativeException(.TypeError),
        };
    }

    fn base64Alphabet(self: *Parser, options: Value) Error!byte_base64.Alphabet {
        const selected = try self.base64Option(options, "alphabet");
        if (selected == .undefined) return .base64;
        if (selected != .string) return self.raiseNativeException(.TypeError);
        if (std.mem.eql(u8, selected.string.slice(), "base64")) return .base64;
        if (std.mem.eql(u8, selected.string.slice(), "base64url")) return .base64url;
        return self.raiseNativeException(.TypeError);
    }

    fn base64Last(self: *Parser, options: Value) Error!byte_base64.Last {
        const selected = try self.base64Option(options, "lastChunkHandling");
        if (selected == .undefined) return .loose;
        if (selected != .string) return self.raiseNativeException(.TypeError);
        const name = selected.string.slice();
        if (std.mem.eql(u8, name, "loose")) return .loose;
        if (std.mem.eql(u8, name, "strict")) return .strict;
        if (std.mem.eql(u8, name, "stop-before-partial")) return .stop;
        return self.raiseNativeException(.TypeError);
    }

    fn decodeBase64(self: *Parser, into: ?heap.Ref, input: Value, options: Value) Error!Value {
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        if (input != .string) return self.raiseNativeException(.TypeError);
        const alphabet = try self.base64Alphabet(options);
        const last = try self.base64Last(options);
        var decoded: [(max_string / 4) * 3]u8 = undefined;
        const capacity = if (into) |owner|
            @min(decoded.len, (self.uint8View(owner) orelse return self.raiseNativeException(.TypeError)).len)
        else
            decoded.len;
        const result = byte_base64.decode(input.string.slice(), decoded[0..capacity], alphabet, last, self.budget);
        self.budget -= result.steps;
        if (result.status == .work_limit) return error.WorkLimit;
        const bytes = decoded[0..result.written];
        if (into) |owner| {
            // Completed tuples are visible to aliases after a caught SyntaxError.
            try self.writeBytePrefix(owner, bytes);
            if (result.status == .syntax) return self.raiseNativeException(.SyntaxError);
            return self.byteWriteResult(result.read, result.written);
        }
        if (result.status == .syntax) return self.raiseNativeException(.SyntaxError);
        const ctor = ByteOp.Uint8Array.callable().callable;
        const output = try self.constructByteObject(.Uint8Array, ctor, &.{.{ .number = @floatFromInt(bytes.len) }}, ctor);
        try self.writeBytePrefix(output.object, bytes);
        return output;
    }

    fn toBase64(self: *Parser, owner: heap.Ref, options: Value) Error!Value {
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        const alphabet = try self.base64Alphabet(options);
        const omit_padding = (try self.base64Option(options, "omitPadding")).truthy();
        const view = self.uint8View(owner) orelse return self.raiseNativeException(.TypeError);
        const enc = byte_base64.encoder(alphabet, omit_padding);
        var output: String = .{};
        const size = enc.calcSize(view.len);
        if (size > output.buf.len) return error.StringLimit;
        if (view.len > self.budget) return error.WorkLimit;
        self.budget -= view.len;
        var bytes: [(max_string / 4) * 3]u8 = undefined;
        for (bytes[0..view.len], 0..) |*byte, index|
            byte.* = @intCast(self.state.byte_storage.read(owner, index, 1, false) catch return error.InvalidObjectRef);
        output.len = (enc.encode(output.buf[0..size], bytes[0..view.len])).len;
        return .{ .string = output };
    }

    fn copyUint8Elements(self: *Parser, source: heap.Ref, from: u32, target: heap.Ref, to: u32, count: u32) Error!void {
        for (0..(@as(usize, count) + 63) / 64) |_| try self.charge(true);
        self.state.byte_storage.copyView(source, from, target, to, count) catch return error.InvalidObjectRef;
    }

    fn setUint8Elements(self: *Parser, target: byte_store.View, input: Value, offset_arg: Value) Error!Value {
        const offset = try self.arrayInteger(offset_arg);
        if (offset < 0) return self.raiseNativeException(.RangeError);
        if (input == .object) if (self.uint8View(input.object)) |source| {
            if (offset > @as(f64, @floatFromInt(target.len)) or
                @as(f64, @floatFromInt(source.len)) > @as(f64, @floatFromInt(target.len)) - offset)
                return self.raiseNativeException(.RangeError);
            try self.copyUint8Elements(source.owner, 0, target.owner, @intFromFloat(offset), source.len);
            return .undefined;
        };
        const source = try self.arrayReceiver(input);
        const length = try self.arrayLikeLength(source);
        // A positive infinity is rejected only after reading source length.
        const capacity: f64 = @floatFromInt(target.len);
        if (offset > capacity or length > capacity - offset) return self.raiseNativeException(.RangeError);
        const destination_start: u32 = @intFromFloat(offset);
        for (0..@as(u32, @intFromFloat(length))) |index| {
            try self.charge(true);
            const value = (try self.arrayElement(source, @intCast(index))) orelse .undefined;
            // Getter/conversion and write are interleaved. A later caught
            // language error does not undo earlier index writes.
            try self.uint8Set(target.owner, .{ .element = destination_start + index }, value);
        }
        return .undefined;
    }

    fn fixedUint8Method(self: *Parser, op: ByteOp, receiver: Value, args: []const Value) Error!Value {
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        if (receiver != .object) return self.raiseNativeException(.TypeError);
        const source = self.uint8View(receiver.object) orelse return self.raiseNativeException(.TypeError);
        const first: Value = if (args.len > 0) args[0] else .undefined;
        if (op == .typedAt) {
            const length: f64 = @floatFromInt(source.len);
            const relative = try self.arrayInteger(first);
            const index = if (relative < 0) length + relative else relative;
            if (index < 0 or index >= length) return .undefined;
            return self.uint8Value(source.owner, @intFromFloat(index));
        }
        const second: Value = if (args.len > 1) args[1] else .undefined;
        if (op == .typedSet) return self.setUint8Elements(source, first, second);
        if (op == .typedCopyWithin) {
            const to = try self.arrayClamp(first, source.len);
            const from = try self.arrayClamp(second, source.len);
            const until: u32 = if (args.len <= 2 or args[2] == .undefined) source.len else try self.arrayClamp(args[2], source.len);
            try self.copyUint8Elements(source.owner, from, source.owner, to, @min(until -| from, @as(u32, source.len) - to));
            return receiver;
        }
        if (op == .typedReverse) {
            for (0..(@as(usize, source.len) + 127) / 128) |_| try self.charge(true);
            self.state.byte_storage.reverseView(source.owner) catch return error.InvalidObjectRef;
            return receiver;
        }
        if (op == .typedFill) {
            const value: u8 = @truncate(try self.byteStoreValue(.setUint8, first));
            const from = try self.arrayClamp(second, source.len);
            const until: u32 = if (args.len <= 2 or args[2] == .undefined) source.len else try self.arrayClamp(args[2], source.len);
            const count = until -| from;
            for (0..(@as(usize, count) + 63) / 64) |_| try self.charge(true);
            self.state.byte_storage.fillView(source.owner, from, count, value) catch return error.InvalidObjectRef;
            return receiver;
        }
        std.debug.assert(op == .typedSubarray);
        const from = try self.arrayClamp(first, source.len);
        const until: u32 = if (second == .undefined) source.len else try self.arrayClamp(second, source.len);
        const ctor = try self.byteSpecies(source.owner, .Uint8Array);
        const result = try self.instantiateCallable(ctor, &.{
            .{ .object = source.buffer },
            .{ .number = @floatFromInt(@as(u32, source.offset) + from) },
            .{ .number = @floatFromInt(until -| from) },
        }, ctor);
        if (result != .object or self.uint8View(result.object) == null)
            return self.raiseNativeException(.TypeError);
        return result;
    }

    fn byteCall(self: *Parser, op: ByteOp, receiver: Value, args: []const Value) Error!Value {
        const first: Value = if (args.len > 0) args[0] else .undefined;
        switch (op) {
            .ArrayBuffer, .DataView, .Uint8Array, .typedArrayConstructor => return self.raiseNativeException(.TypeError),
            .fromHex => return self.fromHex(first),
            .fromBase64 => return self.decodeBase64(null, first, if (args.len > 1) args[1] else .undefined),
            .setFromBase64, .toBase64 => {
                if (receiver != .object or self.uint8View(receiver.object) == null)
                    return self.raiseNativeException(.TypeError);
                return if (op == .toBase64)
                    self.toBase64(receiver.object, first)
                else
                    self.decodeBase64(receiver.object, first, if (args.len > 1) args[1] else .undefined);
            },
            .setFromHex, .toHex => {
                if (receiver != .object) return self.raiseNativeException(.TypeError);
                const view = self.uint8View(receiver.object) orelse return self.raiseNativeException(.TypeError);
                return if (op == .toHex) self.toHex(receiver.object, view) else self.setFromHex(receiver.object, view, first);
            },
            .typedAt, .typedFill, .typedSubarray, .typedSet, .typedCopyWithin, .typedReverse => return self.fixedUint8Method(op, receiver, args),
            .typedTag => {
                if (receiver != .object or self.uint8View(receiver.object) == null) return .undefined;
                return .{ .string = try String.init("Uint8Array") };
            },
            .typedKeys, .typedValues, .typedEntries => {
                if (receiver != .object or self.uint8View(receiver.object) == null)
                    return self.raiseNativeException(.TypeError);
                return self.makeArrayIterator(receiver.object, switch (op) {
                    .typedKeys => .keys,
                    .typedValues => .values,
                    .typedEntries => .entries,
                    else => unreachable,
                });
            },
            .typedBuffer, .typedByteOffset, .typedByteLength, .typedLength => {
                if (receiver != .object) return self.raiseNativeException(.TypeError);
                const view = self.uint8View(receiver.object) orelse return self.raiseNativeException(.TypeError);
                return switch (op) {
                    .typedBuffer => .{ .object = view.buffer },
                    .typedByteOffset => .{ .number = @floatFromInt(view.offset) },
                    .typedByteLength, .typedLength => .{ .number = @floatFromInt(view.len) },
                    else => unreachable,
                };
            },
            .species => return receiver,
            .bufferSlice => return self.fixedByteSlice(receiver, args),
            .isView => return .{ .boolean = first == .object and self.state.byte_storage.view(first.object) != null },
            .bufferByteLength, .bufferMaxByteLength, .bufferResizable, .bufferDetached => {
                if (receiver != .object) return self.raiseNativeException(.TypeError);
                const buffer = self.state.byte_storage.buffer(receiver.object) orelse return self.raiseNativeException(.TypeError);
                return switch (op) {
                    .bufferByteLength, .bufferMaxByteLength => .{ .number = @floatFromInt(buffer.len) },
                    .bufferResizable, .bufferDetached => .{ .boolean = false },
                    else => unreachable,
                };
            },
            else => {},
        }
        if (receiver != .object) return self.raiseNativeException(.TypeError);
        const view = self.state.byte_storage.view(receiver.object) orelse return self.raiseNativeException(.TypeError);
        if (view.kind != .data_view) return self.raiseNativeException(.TypeError);
        switch (op) {
            .viewBuffer => return .{ .object = view.buffer },
            .viewByteOffset => return .{ .number = @floatFromInt(view.offset) },
            .viewByteLength => return .{ .number = @floatFromInt(view.len) },
            else => {},
        }
        const offset = try self.byteToIndex(first);
        const writing = switch (op) {
            .setInt8, .setUint8, .setInt16, .setUint16, .setInt32, .setUint32, .setFloat32, .setFloat64, .setFloat16, .setBigInt64, .setBigUint64 => true,
            else => false,
        };
        const width: usize = switch (op) {
            .getInt8, .getUint8, .setInt8, .setUint8 => 1,
            .getInt16, .getUint16, .setInt16, .setUint16, .getFloat16, .setFloat16 => 2,
            .getInt32, .getUint32, .getFloat32, .setInt32, .setUint32, .setFloat32 => 4,
            .getFloat64, .setFloat64, .getBigInt64, .getBigUint64, .setBigInt64, .setBigUint64 => 8,
            else => unreachable,
        };
        if (writing) {
            // SetViewValue converts the value after ToIndex but before the
            // range check: user coercion can throw even for a too-wide write.
            const bits = try self.byteStoreValue(op, if (args.len > 1) args[1] else .undefined);
            const little = args.len > 2 and args[2].truthy();
            if (offset > view.len) return self.raiseNativeException(.RangeError);
            self.state.byte_storage.write(receiver.object, @intCast(offset), width, little, bits) catch |err| switch (err) {
                error.Bounds => return self.raiseNativeException(.RangeError),
                error.Capacity, error.InvalidRef => return error.InvalidObjectRef,
            };
            return .undefined;
        }
        const little = args.len > 1 and args[1].truthy();
        if (offset > view.len) return self.raiseNativeException(.RangeError);
        const bits = self.state.byte_storage.read(receiver.object, @intCast(offset), width, little) catch |err| switch (err) {
            error.Bounds => return self.raiseNativeException(.RangeError),
            error.Capacity, error.InvalidRef => return error.InvalidObjectRef,
        };
        if (op == .getBigInt64 or op == .getBigUint64)
            return .{ .bigint = try bigint_core.fromByteBits64(&self.state.bigints, bits, op == .getBigInt64) };
        return .{ .number = switch (op) {
            .getFloat16 => byte_store.decodeBinary16(@truncate(bits)),
            .getInt8 => @floatFromInt(@as(i8, @bitCast(@as(u8, @truncate(bits))))),
            .getInt16 => @floatFromInt(@as(i16, @bitCast(@as(u16, @truncate(bits))))),
            .getInt32 => @floatFromInt(@as(i32, @bitCast(@as(u32, @truncate(bits))))),
            .getUint8, .getUint16, .getUint32 => @floatFromInt(bits),
            .getFloat32 => @floatCast(@as(f32, @bitCast(@as(u32, @truncate(bits))))),
            .getFloat64 => @bitCast(bits),
            else => unreachable,
        } };
    }

    fn allocateOrdinaryWithPrototype(self: *Parser, prototype: ?heap.Ref) Error!Value {
        const ref = try self.state.objects.create(.ordinary);
        if (prototype) |target| try self.state.objects.setPrototype(ref, .{ .object = target });
        return .{ .object = ref };
    }

    fn constructArrayWithPrototype(self: *Parser, args: []const Value, prototype: ?heap.Ref) Error!Value {
        return self.makeArrayWithPrototype(args, true, prototype) catch |err| switch (err) {
            error.InvalidArrayLength => self.raiseNative(.RangeError),
            else => err,
        };
    }

    fn makeArray(self: *Parser, args: []const Value, numeric_length: bool) Error!Value {
        return self.makeArrayWithPrototype(args, numeric_length, null);
    }

    fn makeArrayWithPrototype(self: *Parser, args: []const Value, numeric_length: bool, prototype: ?heap.Ref) Error!Value {
        const ref = try self.state.objects.create(.array);
        if (prototype) |target| try self.state.objects.setPrototype(ref, .{ .object = target });
        if (numeric_length and args.len == 1 and args[0] == .number) {
            const length = args[0].number;
            if (!std.math.isFinite(length) or length < 0 or length > 4294967295 or @trunc(length) != length)
                return error.InvalidArrayLength;
            try self.state.objects.setLength(ref, @intFromFloat(length));
        } else {
            for (args, 0..) |arg, i| try self.state.objects.put(ref, .{ .index = @intCast(i) }, arg);
        }
        return .{ .object = ref };
    }

    const ArrayMember = enum {
        at,
        indexOf,
        lastIndexOf,
        includes,
        slice,
        concat,
        join,
        toString,
        push,
        pop,
        shift,
        unshift,
        reverse,
        fill,
        copyWithin,
        map,
        filter,
        reduce,
        reduceRight,
        every,
        some,
        forEach,
        find,
        findIndex,
        findLast,
        findLastIndex,
        splice,
        toSpliced,
        toReversed,
        with,
        sort,
        toSorted,
        flat,
        flatMap,
        keys,
        values,
        entries,
    };

    fn arrayInteger(self: *Parser, value: Value) Error!f64 {
        const n = try self.ordinaryNumber(value);
        return if (std.math.isNan(n)) 0 else @trunc(n);
    }

    fn arrayLikeLength(self: *Parser, receiver: heap.Ref) Error!f64 {
        return @floatFromInt(try self.readArrayLikeLength(.{ .object = receiver }));
    }

    fn arrayClampWide(self: *Parser, value: Value, length: u64) Error!u64 {
        return array_like_index.clamp(try self.arrayInteger(value), length);
    }

    fn arrayClamp(self: *Parser, value: Value, length: u32) Error!u32 {
        return @intCast(try self.arrayClampWide(value, length));
    }

    fn putElement(self: *Parser, owner: heap.Ref, index: u32, value: ?Value) Error!void {
        if (value) |item| {
            try self.state.objects.put(owner, .{ .index = index }, item);
        } else {
            _ = try self.state.objects.delete(owner, .{ .index = index });
        }
    }

    fn arrayElement(self: *Parser, receiver: heap.Ref, index: u32) Error!?Value {
        return self.arrayKeyValue(receiver, .{ .index = index });
    }

    fn arrayKeyValue(self: *Parser, receiver: heap.Ref, key: heap.Key) Error!?Value {
        const property: Property = .{ .object = receiver, .key = key };
        if (try self.state.objects.boxedPrimitive(receiver)) |boxed| {
            if (boxed == .string) {
                if (try stringOwnDescriptor(boxed.string, property.key)) |own| return own.value;
            }
        }
        if (try self.locateProperty(property, false)) |present| return try self.getLocated(present, property.object);
        return null;
    }

    fn appendArrayRange(self: *Parser, result: ArrayDestination, source: heap.Ref, begin: u32, end: u32, offset: u32) Error!u32 {
        if (end < begin) return offset;
        const final = std.math.add(u32, offset, end - begin) catch return error.InvalidArrayLength;
        var i = begin;
        while (i < end) : (i += 1) {
            try self.charge(true);
            if (try self.arrayElement(source, i)) |value|
                try self.defineArrayDestination(result, (i - begin) + offset, value);
        }
        return final;
    }

    fn plainIndexedPrototype(self: *Parser, ref: heap.Ref) Error!bool {
        var parent = try self.nextPrototype(ref);
        for (0..heap.max_objects + 1) |_| {
            const current = parent orelse return true;
            var scratch: [heap.max_properties + 1]heap.Key = undefined;
            for (try self.state.objects.ownKeys(current, false, &scratch)) |key| {
                if (key == .index) {
                    const item = try self.ownDescriptor(current, key);
                    if (item != null and !item.?.attributes.writable) return false;
                }
            }
            parent = try self.nextPrototype(current);
            try self.charge(true);
        }
        return error.DepthLimit;
    }

    fn arrayMutationMayChangeDescriptors(method: ArrayMember, args: []const Value) bool {
        const observed = switch (method) {
            .fill => args[@min(args.len, 1)..][0..@min(args.len -| 1, 2)],
            .copyWithin => args[0..@min(args.len, 3)],
            .sort => args[0..@min(args.len, 1)],
            else => return false,
        };
        for (observed) |argument| if (argument == .object or argument == .callable) return true;
        return false;
    }

    fn arraySpeciesConstructor(self: *Parser, receiver: heap.Ref) Error!Value {
        const key = try heap.Key.fromAscii("constructor");
        var owner = receiver;
        for (0..heap.max_objects + 1) |_| {
            if (try self.locateProperty(.{ .object = owner, .key = key }, true)) |part|
                return self.getLocated(part, receiver);
            // A not-yet-materialized Array.prototype still has its own
            // constructor. Do not read a mutated Object.prototype first.
            if (self.state.array_prototype == null and try self.state.objects.kind(owner) == .array and
                try self.state.objects.prototype(owner) == .standard) return intrinsicObject(.Array);
            owner = (try self.nextPrototype(owner)) orelse return .undefined;
            try self.charge(true);
        }
        return error.DepthLimit;
    }

    const ArrayDestination = struct {
        ref: heap.Ref,
        // A species constructor can return any admitted object, including
        // the source itself or an Array with restrictive descriptors.
        fresh: bool,
    };

    fn defineArrayDestination(self: *Parser, result: ArrayDestination, index: u32, value: Value) Error!void {
        if (result.fresh) return self.state.objects.put(result.ref, .{ .index = index }, value);
        return self.applyOwnDescriptor(result.ref, .{ .index = index }, .{
            .value = value,
            .writable = true,
            .enumerable = true,
            .configurable = true,
        });
    }

    fn setArrayDestinationLength(self: *Parser, result: ArrayDestination, length: u32) Error!void {
        if (result.fresh) return self.state.objects.setLength(result.ref, length);
        return self.genericLength(result.ref, length);
    }

    fn arraySpeciesAllocator(self: *Parser, receiver: heap.Ref) Error!?CallableRef {
        if (try self.state.objects.kind(receiver) != .array) return null;
        const constructor_value = try self.arraySpeciesConstructor(receiver);
        if (constructor_value == .undefined) return null;
        const species_key: heap.Key = .{ .symbol = @backingInt(SymbolName.species) };
        const species = switch (constructor_value) {
            .object => try self.propertyGet(.{ .object = constructor_value.object, .key = species_key }),
            .callable => blk: {
                if (nativeObjectOrArray(constructor_value.callable) == .Array and self.state.object_functions[@backingInt(ObjectIntrinsic.Array)] == null) return null;
                break :blk try self.ordinaryCallableMember(constructor_value.callable, species_key, false);
            },
            else => return self.raiseNativeException(.TypeError),
        };
        switch (species) {
            .undefined, .null => return null,
            .callable => {
                if (nativeObjectOrArray(species.callable) == .Array) return null;
                return (try self.ordinaryConstructibleOrNone(species.callable)) orelse return self.raiseNativeException(.TypeError);
            },
            else => return self.raiseNativeException(.TypeError),
        }
    }

    fn constructArrayDestination(self: *Parser, ctor: CallableRef, args: []const Value) Error!ArrayDestination {
        try self.requireConstructor(ctor);
        const result = try self.instantiateCallable(ctor, args, ctor);
        if (result != .object or self.domBrand(result.object) != null) return error.UnsupportedSyntax;
        return .{ .ref = result.object, .fresh = false };
    }

    fn allocateSpeciesArray(self: *Parser, receiver: heap.Ref, length: u32) Error!ArrayDestination {
        if (try self.arraySpeciesAllocator(receiver)) |ctor|
            return self.constructArrayDestination(ctor, &.{.{ .number = @floatFromInt(length) }});
        return self.createPlainArrayDestination(length);
    }

    fn createPlainArrayDestination(self: *Parser, length: u32) Error!ArrayDestination {
        const result = try self.state.objects.create(.array);
        if (length != 0) try self.state.objects.setLength(result, length);
        return .{ .ref = result, .fresh = true };
    }

    fn createSpeciesArray(self: *Parser, receiver: heap.Ref, length: u32) Error!ArrayDestination {
        if (!self.native_dispatch_depth.enter()) return self.raiseNativeException(.RangeError);
        defer self.native_dispatch_depth.leave();
        return self.allocateSpeciesArray(receiver, length);
    }

    // Read only existing backing descriptors. Materializing an untouched
    // builtin here would allocate an observable heap budget slot per element.
    fn concatCallableOwn(self: *Parser, ref: CallableRef, key: heap.Key) Error!?LocatedProperty {
        const owner: ?heap.Ref = blk: {
            if (isClassCallable(ref)) break :blk (try self.classRecord(ref)).properties;
            if (isBoundFunction(ref)) break :blk (try self.boundFunction(ref)).properties;
            if (ref.methodAs(FunctionOp, CallableRef.function_native_base)) |op| break :blk self.state.function_owners[@backingInt(op)];
            if (ref.epoch != 0) {
                _ = try self.getClosure(ref);
                break :blk self.callable_properties[ref.index];
            }
            if (ref.errorClass()) |kind| {
                if (kind == .Test262Error) return error.UnsupportedSyntax;
                break :blk self.state.error_functions[@backingInt(kind)];
            }
            inline for (.{
                .{ ByteOp, CallableRef.byte_native_base, "byte_functions" },
                .{ IteratorIntrinsic, CallableRef.iterator_native_base, "iterator_functions" },
                .{ DisposalOp, CallableRef.disposal_native_base, "disposal_functions" },
                .{ SymbolOp, CallableRef.symbol_native_base, "symbol_functions" },
                .{ StaticBuiltin, CallableRef.static_native_base, "static_functions" },
                .{ ObjectIntrinsic, CallableRef.object_native_base, "object_functions" },
                .{ MathMember, CallableRef.math_native_base, "math_functions" },
                .{ ArrayMember, CallableRef.array_native_base, "array_functions" },
                .{ NumberMember, CallableRef.number_native_base, "number_functions" },
                .{ date_time.Operation, CallableRef.date_native_base, "date_functions" },
                .{ RegExpOp, CallableRef.regexp_native_base, "regexp_functions" },
                .{ bigint_intrinsic.Op, CallableRef.bigint_native_base, "bigint_functions" },
                .{ BoxedValueOf, CallableRef.boxed_value_native_base, "boxed_value_functions" },
                .{ uri.Operation, CallableRef.uri_native_base, "uri_functions" },
                .{ CollectionOp, CallableRef.collection_native_base, "collection_function_properties" },
                .{ StringMember, CallableRef.string_native_base, "string_functions" },
                .{ ReflectOperation, CallableRef.reflect_native_base, "reflect_functions" },
            }) |family| {
                if (ref.methodAs(family[0], family[1])) |op| break :blk @field(self.state, family[2])[@backingInt(op)];
            }
            if (ref.index == CallableRef.boolean_native_base) break :blk self.state.boolean_to_string;
            return error.UnsupportedSyntax;
        };
        return if (owner) |actual|
            try self.locateProperty(.{ .object = actual, .key = key }, true)
        else
            null;
    }

    fn concatReadCallableSpreadDescriptor(self: *Parser, found: LocatedProperty, receiver: Value) Error!Value {
        if (!found.accessor) return found.value;
        if (found.getter == .undefined) return .undefined;
        return self.callFunction(found.getter.callable, &.{}, receiver);
    }

    fn concatCallableSpreadable(self: *Parser, value: Value) Error!bool {
        const ref = value.callable;
        const key: heap.Key = .{ .symbol = @backingInt(SymbolName.isConcatSpreadable) };
        if (isClassCallable(ref)) {
            if (try self.classStaticMember(ref, key, value)) |spreadable| return spreadable.truthy();
        } else {
            if (try self.concatCallableOwn(ref, key)) |found|
                return (try self.concatReadCallableSpreadDescriptor(found, value)).truthy();
            // Intrinsic native Error subclasses inherit the Error constructor
            // before Function.prototype, even without general callable topology.
            if (ref.errorClass()) |kind| if (kind != .Error) {
                if (try self.concatCallableOwn(CallableRef.errorConstructor(.Error), key)) |found|
                    return (try self.concatReadCallableSpreadDescriptor(found, value)).truthy();
            };
        }
        // The modeled Function.prototype edge is not mutable and the stock
        // intrinsic has no own spread symbol; its Object.prototype is live.
        const root = self.state.object_prototype orelse return false;
        const found = (try self.locateProperty(.{ .object = root, .key = key }, true)) orelse return false;
        return (try self.concatReadCallableSpreadDescriptor(found, value)).truthy();
    }

    fn concatAppend(self: *Parser, result: ArrayDestination, offset: u32, value: Value) Error!u32 {
        if (value == .object) {
            if (self.domBrand(value.object) != null) return error.UnsupportedSyntax;
            const spreadable = try self.propertyGet(.{
                .object = value.object,
                .key = .{ .symbol = @backingInt(SymbolName.isConcatSpreadable) },
            });
            const spread = if (spreadable == .undefined)
                try self.state.objects.kind(value.object) == .array
            else
                spreadable.truthy();
            if (spread) {
                const length = try self.arrayLikeLength(value.object);
                const next: f64 = @as(f64, @floatFromInt(offset)) + length;
                if (next > 9007199254740991) return self.raiseNativeException(.TypeError);
                // The full algorithm could perform more indexed accesses
                // before Array's length assignment throws. Don't fake it.
                if (next > std.math.maxInt(u32)) return error.UnsupportedSyntax;
                return self.appendArrayRange(result, value.object, 0, @intFromFloat(length), offset);
            }
        } else if (value == .callable) {
            if (try self.concatCallableSpreadable(value)) return error.UnsupportedSyntax;
        }
        if (offset == std.math.maxInt(u32)) return error.UnsupportedSyntax;
        try self.defineArrayDestination(result, offset, value);
        return offset + 1;
    }

    noinline fn arrayConcat(self: *Parser, receiver: heap.Ref, args: []const Value) Error!Value {
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        const result = try self.allocateSpeciesArray(receiver, 0);
        var n = try self.concatAppend(result, 0, .{ .object = receiver });
        for (args) |value| n = try self.concatAppend(result, n, value);
        try self.setArrayDestinationLength(result, n);
        return .{ .object = result.ref };
    }

    const ArrayLikeOwner = union(enum) {
        object: heap.Ref,
        callable: CallableRef,

        fn receiver(self: ArrayLikeOwner) Value {
            return switch (self) {
                .object => |ref| .{ .object = ref },
                .callable => |ref| .{ .callable = ref },
            };
        }
    };

    fn readArrayElement(self: *Parser, source: ArrayLikeOwner, index: u64) Error!?Value {
        const key = try arrayLikeIndexKey(index);
        return switch (source) {
            .object => |object| self.arrayKeyValue(object, key),
            .callable => |ref| self.callablePropertyValue(ref, key),
        };
    }

    fn readArrayLikeLength(self: *Parser, source: ArrayLikeOwner) Error!u64 {
        const key = try heap.Key.fromAscii("length");
        const raw = switch (source) {
            .object => |object| try self.propertyGet(.{ .object = object, .key = key }),
            .callable => |callee| (try self.callablePropertyValue(callee, key)) orelse .undefined,
        };
        return array_like_index.length(try self.arrayInteger(raw));
    }

    fn supportsArrayGenericWindow(method: ArrayMember) bool {
        return switch (method) {
            .map,
            .filter,
            .reduce,
            .reduceRight,
            .every,
            .some,
            .forEach,
            .find,
            .findIndex,
            .findLast,
            .findLastIndex,
            .at,
            .includes,
            .indexOf,
            .lastIndexOf,
            .join,
            .slice,
            .push,
            .pop,
            .shift,
            .unshift,
            .reverse,
            .fill,
            .copyWithin,
            .splice,
            .toSpliced,
            .toReversed,
            .with,
            => true,
            else => false,
        };
    }

    fn arrayMethodOnValue(self: *Parser, receiver: Value, method: ArrayMember, args: []const Value) Error!Value {
        if (receiver != .callable) return self.arrayMember(try self.arrayReceiver(receiver), method, args);
        if (!fullyBackedOrdinaryCallable(receiver.callable) or !supportsArrayGenericWindow(method)) return error.UnsupportedSyntax;
        const owner: ArrayLikeOwner = .{ .callable = receiver.callable };
        return self.arrayGenericWindow(owner, method, try self.readArrayLikeLength(owner), args);
    }

    /// Methods whose positional algorithms are generic across ordinary
    /// array-like objects and function objects. Each traversal is charged;
    /// wide length does not commit to a wide traversal.
    fn arrayGenericWindow(self: *Parser, owner: ArrayLikeOwner, method: ArrayMember, length: u64, args: []const Value) Error!Value {
        const first: Value = if (args.len != 0) args[0] else .undefined;
        const second: Value = if (args.len > 1) args[1] else .undefined;
        return switch (method) {
            .map, .filter, .reduce, .reduceRight, .every, .some, .forEach, .find, .findIndex, .findLast, .findLastIndex => self.arrayCallbacks(owner, method, length, args),
            .at => self.arrayAt(owner, length, first),
            .includes, .indexOf, .lastIndexOf => self.arraySearch(owner, method, length, first, second, args.len),
            .join => self.arrayJoin(owner, length, first),
            .slice => self.arraySlice(owner, length, first, second),
            .push, .pop, .shift, .unshift, .reverse, .fill, .copyWithin => self.genericArrayMutation(owner, method, length, args),
            .splice, .toSpliced => self.arraySplice(owner, method == .toSpliced, true, length, args),
            .toReversed, .with => self.arrayDenseCopy(owner, method, length, first, second),
            else => error.UnsupportedSyntax,
        };
    }

    fn arrayMember(self: *Parser, receiver: heap.Ref, method: ArrayMember, args: []const Value) Error!Value {
        try self.checkStack();
        if (method == .concat) return self.arrayConcat(receiver, args);
        const objects = &self.state.objects;
        if (method == .keys or method == .values or method == .entries) return self.makeArrayIterator(receiver, switch (method) {
            .keys => .keys,
            .values => .values,
            .entries => .entries,
            else => unreachable,
        });
        const is_array = try objects.kind(receiver) == .array;
        const generic_mutation = if (!is_array) true else switch (method) {
            .push, .pop, .shift, .unshift, .reverse, .fill, .copyWithin, .sort => !try objects.plainArrayMutation(receiver) or !try self.plainIndexedPrototype(receiver) or arrayMutationMayChangeDescriptors(method, args),
            else => false,
        };
        const length = if (is_array)
            try objects.length(receiver)
        else blk: {
            switch (method) {
                .at, .indexOf, .lastIndexOf, .includes, .slice, .join, .map, .filter, .reduce, .reduceRight, .every, .some, .forEach, .find, .findIndex, .findLast, .findLastIndex, .toSpliced, .toReversed, .with, .toSorted, .flat, .flatMap, .push, .pop, .shift, .unshift, .reverse, .fill, .copyWithin, .splice, .sort => {},
                else => return error.UnsupportedSyntax,
            }
            const n = try self.readArrayLikeLength(.{ .object = receiver });
            if (n > array_like_index.max_array_length) return self.arrayGenericWindow(.{ .object = receiver }, method, n, args);
            break :blk @as(u32, @intCast(n));
        };
        const object_owner: ArrayLikeOwner = .{ .object = receiver };
        const actual_growth_overflows = is_array and (method == .push or method == .unshift) and
            @as(u64, length) + args.len > array_like_index.max_array_length;
        if (generic_mutation or actual_growth_overflows) switch (method) {
            .push, .pop, .shift, .unshift, .reverse, .fill, .copyWithin => return self.genericArrayMutation(object_owner, method, length, args),
            else => {},
        };
        const first: Value = if (args.len > 0) args[0] else .undefined;
        const second: Value = if (args.len > 1) args[1] else .undefined;
        switch (method) {
            .keys, .values, .entries => unreachable,
            .splice, .toSpliced => return self.arraySplice(object_owner, method == .toSpliced, generic_mutation, length, args),
            .toReversed, .with => return self.arrayDenseCopy(object_owner, method, length, first, second),
            .sort, .toSorted => return self.arraySort(receiver, method == .toSorted, generic_mutation, length, first),
            .flat, .flatMap => return self.arrayFlat(receiver, method, length, first, second),
            .map, .filter, .reduce, .reduceRight, .every, .some, .forEach, .find, .findIndex, .findLast, .findLastIndex => return self.arrayCallbacks(.{ .object = receiver }, method, length, args),
            .at => return self.arrayAt(.{ .object = receiver }, length, first),
            .indexOf, .includes, .lastIndexOf => return self.arraySearch(.{ .object = receiver }, method, length, first, second, args.len),
            .slice => return self.arraySlice(.{ .object = receiver }, length, first, second),
            .concat => unreachable,
            .join, .toString => {
                if (method == .toString and try objects.get(receiver, try heap.Key.fromAscii("join")) != null)
                    return error.UnsupportedSyntax;
                return self.arrayJoin(.{ .object = receiver }, length, if (method == .toString) .undefined else first);
            },
            .push, .unshift => {
                const extra: u32 = @intCast(args.len);
                const new_length = std.math.add(u32, length, extra) catch return error.InvalidArrayLength;
                if (method == .unshift and extra != 0) {
                    var i = length;
                    while (i != 0) {
                        i -= 1;
                        try self.charge(true);
                        try self.putElement(receiver, i + extra, try self.arrayElement(receiver, i));
                    }
                }
                const from = if (method == .push) length else 0;
                for (args, 0..) |item, i| try objects.put(receiver, .{ .index = from + @as(u32, @intCast(i)) }, item);
                try objects.setLength(receiver, new_length);
                return .{ .number = @floatFromInt(new_length) };
            },
            .pop, .shift => {
                if (length == 0) return .undefined;
                const value = (try self.arrayElement(receiver, if (method == .pop) length - 1 else 0)) orelse .undefined;
                if (method == .shift) {
                    var i: u32 = 1;
                    while (i < length) : (i += 1) {
                        try self.charge(true);
                        try self.putElement(receiver, i - 1, try self.arrayElement(receiver, i));
                    }
                }
                try objects.setLength(receiver, length - 1);
                return value;
            },
            .reverse => {
                for (0..length / 2) |pair| {
                    try self.charge(true);
                    const i: u32 = @intCast(pair);
                    const j = length - i - 1;
                    const a = try self.arrayElement(receiver, i);
                    const b = try self.arrayElement(receiver, j);
                    if (a == null and b != null) {
                        try self.putElement(receiver, j, null);
                        try self.putElement(receiver, i, b);
                    } else {
                        try self.putElement(receiver, i, b);
                        try self.putElement(receiver, j, a);
                    }
                }
                return .{ .object = receiver };
            },
            .fill => {
                const third: Value = if (args.len > 2) args[2] else .undefined;
                const begin = try self.arrayClamp(second, length);
                const finish = if (third == .undefined) length else try self.arrayClamp(third, length);
                var i = begin;
                while (i < finish) : (i += 1) {
                    try self.charge(true);
                    try objects.put(receiver, .{ .index = i }, first);
                }
                return .{ .object = receiver };
            },
            .copyWithin => {
                const target = try self.arrayClamp(first, length);
                const begin = try self.arrayClamp(second, length);
                const third: Value = if (args.len > 2) args[2] else .undefined;
                const finish = if (third == .undefined) length else try self.arrayClamp(third, length);
                const count = @min(finish -| begin, length - target);
                const backward = begin < target and target - begin < count;
                for (0..count) |i| {
                    try self.charge(true);
                    const offset: u32 = if (backward) count - @as(u32, @intCast(i)) - 1 else @intCast(i);
                    try self.putElement(receiver, target + offset, try self.arrayElement(receiver, begin + offset));
                }
                return .{ .object = receiver };
            },
        }
    }

    fn genericElement(self: *Parser, receiver: heap.Ref, index: u32, value: ?Value) Error!void {
        return self.writeArrayElement(.{ .object = receiver }, index, value);
    }

    fn genericLength(self: *Parser, receiver: heap.Ref, length: u32) Error!void {
        return self.writeArrayLength(.{ .object = receiver }, length);
    }

    fn arrayStorageOwner(self: *Parser, source: ArrayLikeOwner) Error!heap.Ref {
        return switch (source) {
            .object => |ref| ref,
            .callable => |ref| (try self.reflectFunctionProperties(ref)) orelse return error.UnsupportedSyntax,
        };
    }

    fn writeArrayKey(self: *Parser, source: ArrayLikeOwner, key: heap.Key, value: Value) Error!void {
        const actual = source.receiver();
        const owner = try self.arrayStorageOwner(source);
        if (!try self.reflectSet(ordinaryStorageReference(actual, owner, key), value, actual))
            return self.raiseNativeException(.TypeError);
    }

    fn writeArrayElement(self: *Parser, source: ArrayLikeOwner, index: u64, value: ?Value) Error!void {
        const key = try arrayLikeIndexKey(index);
        if (value) |present| return self.writeArrayKey(source, key, present);
        const owner = try self.arrayStorageOwner(source);
        if (try self.boxedStringOwn(owner, key) or !try self.deleteOwn(owner, key))
            return self.raiseNativeException(.TypeError);
    }

    fn writeArrayLength(self: *Parser, source: ArrayLikeOwner, length: u64) Error!void {
        return self.writeArrayKey(source, try heap.Key.fromAscii("length"), .{ .number = @floatFromInt(length) });
    }

    fn genericArrayMutation(self: *Parser, source: ArrayLikeOwner, method: ArrayMember, length: u64, args: []const Value) Error!Value {
        const first: Value = if (args.len > 0) args[0] else .undefined;
        const second: Value = if (args.len > 1) args[1] else .undefined;
        const third: Value = if (args.len > 2) args[2] else .undefined;
        switch (method) {
            .push, .unshift => {
                const extra: u64 = @intCast(args.len);
                const new_length = array_like_index.grow(length, extra) orelse return self.raiseNative(.TypeError);
                if (method == .unshift and extra != 0) {
                    var i = length;
                    while (i != 0) {
                        i -= 1;
                        try self.charge(true);
                        try self.writeArrayElement(source, i + extra, try self.readArrayElement(source, i));
                    }
                }
                const offset = if (method == .push) length else 0;
                for (args, 0..) |value, i| {
                    try self.charge(true);
                    try self.writeArrayElement(source, offset + @as(u64, @intCast(i)), value);
                }
                try self.writeArrayLength(source, new_length);
                return .{ .number = @floatFromInt(new_length) };
            },
            .pop, .shift => {
                if (length == 0) {
                    try self.writeArrayLength(source, 0);
                    return .undefined;
                }
                const removed = (try self.readArrayElement(source, if (method == .pop) length - 1 else 0)) orelse .undefined;
                if (method == .shift) {
                    var i: u64 = 1;
                    while (i < length) : (i += 1) {
                        try self.charge(true);
                        try self.writeArrayElement(source, i - 1, try self.readArrayElement(source, i));
                    }
                }
                try self.writeArrayElement(source, length - 1, null);
                try self.writeArrayLength(source, length - 1);
                return removed;
            },
            .reverse => {
                var lower: u64 = 0;
                while (lower < length / 2) : (lower += 1) {
                    try self.charge(true);
                    const upper = length - lower - 1;
                    const left = try self.readArrayElement(source, lower);
                    const right = try self.readArrayElement(source, upper);
                    if (left == null and right != null) {
                        try self.writeArrayElement(source, lower, right);
                        try self.writeArrayElement(source, upper, null);
                    } else if (left != null and right == null) {
                        try self.writeArrayElement(source, lower, null);
                        try self.writeArrayElement(source, upper, left);
                    } else if (left != null) {
                        try self.writeArrayElement(source, lower, right);
                        try self.writeArrayElement(source, upper, left);
                    }
                }
            },
            .fill => {
                const begin = try self.arrayClampWide(second, length);
                const finish = if (third == .undefined) length else try self.arrayClampWide(third, length);
                var i = begin;
                while (i < finish) : (i += 1) {
                    try self.charge(true);
                    try self.writeArrayElement(source, i, first);
                }
            },
            .copyWithin => {
                const target = try self.arrayClampWide(first, length);
                const begin = try self.arrayClampWide(second, length);
                const finish = if (third == .undefined) length else try self.arrayClampWide(third, length);
                const count = @min(finish -| begin, length - target);
                const backward = begin < target and target - begin < count;
                var i: u64 = 0;
                while (i < count) : (i += 1) {
                    try self.charge(true);
                    const offset = if (backward) count - i - 1 else i;
                    try self.writeArrayElement(source, target + offset, try self.readArrayElement(source, begin + offset));
                }
            },
            else => unreachable,
        }
        return source.receiver();
    }

    fn arraySplice(self: *Parser, source: ArrayLikeOwner, copy: bool, previously_generic: bool, length: u64, args: []const Value) Error!Value {
        const first: Value = if (args.len > 0) args[0] else .undefined;
        const begin = try self.arrayClampWide(first, length);
        const available = length - begin;
        const deleting: u64 = switch (args.len) {
            0 => 0,
            1 => available,
            else => @intFromFloat(@min(@max(try self.arrayInteger(args[1]), 0), @as(f64, @floatFromInt(available)))),
        };
        const items = if (args.len > 2) args[2..] else &[_]Value{};
        const insert: u64 = @intCast(items.len);
        const objects = &self.state.objects;
        const new_len = array_like_index.grow(length - deleting, insert) orelse return self.raiseNative(.TypeError);
        const result_len = if (copy) new_len else deleting;
        if (result_len > array_like_index.max_array_length) return self.raiseNative(.RangeError);
        const result: ArrayDestination = if (copy)
            .{ .ref = try objects.create(.array), .fresh = true }
        else
            try self.readArrayDestination(source, @intCast(deleting));
        // Live coercion and species getters may alter writable bits or
        // change the actual prototype before any indexed splice mutation.
        if (copy) {
            var i: u64 = 0;
            while (i < new_len) : (i += 1) {
                try self.charge(true);
                const value: Value = if (i < begin)
                    (try self.readArrayElement(source, i)) orelse .undefined
                else if (i < begin + insert)
                    items[@intCast(i - begin)]
                else
                    (try self.readArrayElement(source, i - insert + deleting)) orelse .undefined;
                try self.defineArrayDestination(result, @intCast(i), value);
            }
        } else {
            try self.copyArrayWindow(result, source, begin, begin + deleting);
            try self.setArrayDestinationLength(result, @intCast(deleting));
            const generic = previously_generic or source != .object or new_len > array_like_index.max_array_length or
                !try objects.plainArrayMutation(source.object) or !try self.plainIndexedPrototype(source.object);
            const remaining = length - begin - deleting;
            if (insert != deleting) {
                var step: u64 = 0;
                while (step < remaining) : (step += 1) {
                    try self.charge(true);
                    const offset = if (insert > deleting) remaining - step - 1 else step;
                    const value = try self.readArrayElement(source, begin + deleting + offset);
                    if (generic) {
                        try self.writeArrayElement(source, begin + insert + offset, value);
                    } else try self.putElement(source.object, @intCast(begin + insert + offset), value);
                }
            }
            if (generic and new_len < length) {
                var i = length;
                while (i > new_len) {
                    i -= 1;
                    try self.charge(true);
                    try self.writeArrayElement(source, i, null);
                }
            }
            for (items, 0..) |value, n| {
                const index = begin + @as(u64, @intCast(n));
                if (generic) {
                    try self.writeArrayElement(source, index, value);
                } else try self.putElement(source.object, @intCast(index), value);
            }
            if (generic) {
                try self.writeArrayLength(source, new_len);
            } else try objects.setLength(source.object, @intCast(new_len));
        }
        return .{ .object = result.ref };
    }

    fn arrayDenseCopy(self: *Parser, source: ArrayLikeOwner, method: ArrayMember, length: u64, first: Value, second: Value) Error!Value {
        const index: ?u64 = if (method == .with)
            array_like_index.at(try self.arrayInteger(first), length) orelse return self.raiseNative(.RangeError)
        else
            null;
        if (length > array_like_index.max_array_length) return self.raiseNative(.RangeError);
        const result = try self.state.objects.create(.array);
        var i: u64 = 0;
        while (i < length) : (i += 1) {
            try self.charge(true);
            const from = if (method == .toReversed) length - i - 1 else i;
            const value = if (index == i) second else (try self.readArrayElement(source, from)) orelse .undefined;
            try self.state.objects.put(result, .{ .index = @intCast(i) }, value);
        }
        return .{ .object = result };
    }

    fn arraySortLess(self: *Parser, a: Value, b: Value, comparator: Value) Error!bool {
        try self.charge(true);
        if (a == .undefined and b == .undefined) return false;
        if (a == .undefined or b == .undefined) return b == .undefined;
        if (comparator == .callable) {
            const args = [_]Value{ a, b };
            const decision = try self.callFunction(comparator.callable, &args, .undefined);
            if (decision == .bigint or decision == .callable) {
                _ = try self.raiseNative(.TypeError);
                unreachable;
            }
            return try self.convertedNumber(decision) < 0;
        }
        return (try stringOrder(try self.jsString(a), try self.jsString(b))) == .lt;
    }

    fn arraySort(self: *Parser, receiver: heap.Ref, copy: bool, use_generic: bool, length: u32, comparator: Value) Error!Value {
        if (comparator != .undefined and comparator != .callable) return self.raiseNative(.TypeError);
        // Precollect before running a comparator; a comparator is allowed to
        // mutate the receiver. Reordering does not read a changed element.
        const max_sort_values = 64;
        var values: [max_sort_values]Value = undefined;
        var present: usize = 0;
        for (0..length) |n| {
            try self.charge(true);
            const value = try self.arrayElement(receiver, @intCast(n));
            if (value != null or copy) {
                if (present == values.len) return error.PropertyLimit;
                values[present] = value orelse .undefined;
                present += 1;
            }
        }
        // Stable bounded insertion sort avoids delegated or opaque comparison.
        for (values[0..present], 0..) |value, i| {
            var j = i;
            while (j > 0 and try self.arraySortLess(value, values[j - 1], comparator)) : (j -= 1)
                values[j] = values[j - 1];
            values[j] = value;
        }
        const result = if (copy) try self.state.objects.create(.array) else receiver;
        const generic = !copy and use_generic;
        for (values[0..present], 0..) |value, i| {
            if (generic) {
                try self.genericElement(result, @intCast(i), value);
            } else try self.putElement(result, @intCast(i), value);
        }
        if (!copy) {
            for (present..length) |i| {
                try self.charge(true);
                if (generic) {
                    try self.genericElement(result, @intCast(i), null);
                } else try self.putElement(result, @intCast(i), null);
            }
        }
        return .{ .object = result };
    }

    fn flattenItem(self: *Parser, result: ArrayDestination, value: Value, count: *u32, nesting: usize, depth: f64) Error!void {
        try self.charge(true);
        if (depth > 0 and value == .object and try self.state.objects.kind(value.object) == .array) {
            try self.checkStack();
            if (nesting >= max_depth) return error.DepthLimit;
            const length = try self.state.objects.length(value.object);
            for (0..length) |i| {
                try self.charge(true);
                if (try self.arrayElement(value.object, @intCast(i))) |inner| {
                    try self.flattenItem(result, inner, count, nesting + 1, depth - 1);
                }
            }
        } else {
            try self.defineArrayDestination(result, count.*, value);
            count.* += 1;
        }
    }

    fn arrayFlat(self: *Parser, receiver: heap.Ref, method: ArrayMember, length: u32, first: Value, second: Value) Error!Value {
        if (method == .flatMap and first != .callable) return self.raiseNative(.TypeError);
        const depth = if (method == .flatMap or first == .undefined) 1 else @max(0, try self.arrayInteger(first));
        const result = try self.createSpeciesArray(receiver, 0);
        var count: u32 = 0;
        for (0..length) |i| {
            try self.charge(true);
            const element = (try self.arrayElement(receiver, @intCast(i))) orelse continue;
            const args = [_]Value{ element, .{ .number = @floatFromInt(i) }, .{ .object = receiver } };
            const value = if (method == .flatMap) try self.callFunction(first.callable, &args, second) else element;
            try self.flattenItem(result, value, &count, 0, depth);
        }
        return .{ .object = result.ref };
    }

    fn arrayAt(self: *Parser, source: ArrayLikeOwner, length: u64, first: Value) Error!Value {
        const index = array_like_index.at(try self.arrayInteger(first), length) orelse return .undefined;
        return (try self.readArrayElement(source, index)) orelse .undefined;
    }

    fn arraySearch(self: *Parser, source: ArrayLikeOwner, method: ArrayMember, length: u64, first: Value, second: Value, argc: usize) Error!Value {
        const not_found: Value = if (method == .includes) .{ .boolean = false } else .{ .number = -1 };
        if (length == 0) return not_found;
        const end: f64 = @floatFromInt(length);
        const backward = method == .lastIndexOf;
        const n: f64 = if (backward and argc < 2) end - 1 else try self.arrayInteger(second);
        var index = array_like_index.firstSearch(n, length, backward) orelse return not_found;
        while (index < length) {
            try self.charge(true);
            const value = try self.readArrayElement(source, index);
            if (value != null or method == .includes) {
                const element: Value = value orelse .undefined;
                const equal = if (method == .includes and element == .number and first == .number and
                    std.math.isNan(element.number) and std.math.isNan(first.number))
                    true
                else
                    (try self.bin(.eq, element, first)).boolean;
                if (equal) return if (method == .includes) .{ .boolean = true } else .{ .number = @floatFromInt(index) };
            }
            if (backward) {
                if (index == 0) break;
                index -= 1;
            } else index += 1;
        }
        return not_found;
    }

    fn readArrayDestination(self: *Parser, source: ArrayLikeOwner, length: u32) Error!ArrayDestination {
        return switch (source) {
            .object => |ref| self.createSpeciesArray(ref, length),
            .callable => self.createPlainArrayDestination(length),
        };
    }

    fn copyArrayWindow(self: *Parser, result: ArrayDestination, source: ArrayLikeOwner, begin: u64, finish: u64) Error!void {
        if (begin >= finish) return;
        if (source == .object and finish <= array_like_index.max_array_length) {
            _ = try self.appendArrayRange(result, source.object, @intCast(begin), @intCast(finish), 0);
            return;
        }
        var index = begin;
        while (index < finish) : (index += 1) {
            try self.charge(true);
            if (try self.readArrayElement(source, index)) |value|
                try self.defineArrayDestination(result, @intCast(index - begin), value);
        }
    }

    fn arraySlice(self: *Parser, source: ArrayLikeOwner, length: u64, first: Value, second: Value) Error!Value {
        const begin = try self.arrayClampWide(first, length);
        const finish = if (second == .undefined) length else try self.arrayClampWide(second, length);
        const width = finish -| begin;
        if (width > array_like_index.max_array_length) return self.raiseNative(.RangeError);
        const result = try self.readArrayDestination(source, @intCast(width));
        try self.copyArrayWindow(result, source, begin, finish);
        try self.setArrayDestinationLength(result, @intCast(width));
        return .{ .object = result.ref };
    }

    fn arrayJoin(self: *Parser, source: ArrayLikeOwner, length: u64, first: Value) Error!Value {
        const separator = if (first == .undefined) try String.init(",") else try self.jsString(first);
        var output: String = .{};
        var i: u64 = 0;
        while (i < length) : (i += 1) {
            try self.charge(true);
            if (i != 0) try output.append(separator.slice());
            const element = (try self.readArrayElement(source, i)) orelse continue;
            if (element == .undefined or element == .null) continue;
            const text = try self.jsString(element);
            try output.append(text.slice());
        }
        return .{ .string = output };
    }

    fn arrayCallbacks(self: *Parser, source: ArrayLikeOwner, method: ArrayMember, length: u64, args: []const Value) Error!Value {
        if (args.len == 0 or args[0] != .callable) return self.raiseNative(.TypeError);
        const ref = args[0].callable;
        if (ref.epoch != 0) {
            if (isBoundFunction(ref)) {
                _ = try self.boundFunction(ref);
            } else _ = try self.getClosure(ref);
        }
        const reducing = method == .reduce or method == .reduceRight;
        const backward = method == .reduceRight or method == .findLast or method == .findLastIndex;
        const visits_holes = method == .find or method == .findIndex or method == .findLast or method == .findLastIndex;
        const second: Value = if (args.len > 1) args[1] else .undefined;
        var accumulated: ?Value = if (reducing and args.len > 1) second else null;
        if (method == .map and length > array_like_index.max_array_length) return self.raiseNative(.RangeError);
        const result = if (method == .map or method == .filter)
            try self.readArrayDestination(source, if (method == .map) @intCast(length) else 0)
        else
            null;
        var written: u32 = 0;
        var offset: u64 = 0;
        while (offset < length) : (offset += 1) {
            try self.charge(true);
            const i = if (backward) length - offset - 1 else offset;
            const present = try self.readArrayElement(source, i);
            if (!visits_holes and present == null) continue;
            const value: Value = present orelse .undefined;
            const index: Value = .{ .number = @floatFromInt(i) };
            const receiver = source.receiver();
            if (reducing) {
                if (accumulated) |accumulator| {
                    const arguments = [_]Value{ accumulator, value, index, receiver };
                    accumulated = try self.callFunction(ref, &arguments, .undefined);
                } else accumulated = value;
                continue;
            }
            const arguments = [_]Value{ value, index, receiver };
            const returned = try self.callFunction(ref, &arguments, second);
            switch (method) {
                .map => try self.defineArrayDestination(result.?, @intCast(i), returned),
                .filter => if (returned.truthy()) {
                    try self.defineArrayDestination(result.?, written, value);
                    written += 1;
                },
                .every => if (!returned.truthy()) return .{ .boolean = false },
                .some => if (returned.truthy()) return .{ .boolean = true },
                .find, .findLast => if (returned.truthy()) return value,
                .findIndex, .findLastIndex => if (returned.truthy()) return index,
                .forEach => {},
                else => unreachable,
            }
        }
        return switch (method) {
            .map, .filter => .{ .object = result.?.ref },
            .every => .{ .boolean = true },
            .some => .{ .boolean = false },
            .find, .findLast, .forEach => .undefined,
            .findIndex, .findLastIndex => .{ .number = -1 },
            .reduce, .reduceRight => if (accumulated) |value| value else self.raiseNative(.TypeError),
            else => unreachable,
        };
    }

    fn applyArguments(self: *Parser, list: Value, storage: *[max_args]Value) Error![]const Value {
        if (list == .undefined or list == .null) return storage[0..0];
        if (list != .object and list != .callable) return self.raiseNativeException(.TypeError);
        const n = if (list == .object) try self.arrayLikeLength(list.object) else blk: {
            const value = try self.ordinaryCallableMember(list.callable, try heap.Key.fromAscii("length"), true);
            const len = try self.ordinaryNumber(value);
            break :blk @min(@max(@trunc(len), 0), 9007199254740991);
        };
        if (n > storage.len) return error.ArgumentLimit;
        const count: usize = @intFromFloat(n);
        for (storage[0..count], 0..) |*arg, index|
            arg.* = if (list == .object)
                (try self.arrayElement(list.object, @intCast(index))) orelse .undefined
            else
                try self.ordinaryCallableMember(list.callable, .{ .index = @intCast(index) }, false);
        return storage[0..count];
    }

    fn arrayMethodLength(method: ArrayMember) f64 {
        return switch (method) {
            .pop, .shift, .reverse, .toString, .toReversed, .flat, .keys, .values, .entries => 0,
            .slice, .copyWithin, .splice, .toSpliced, .with => 2,
            else => 1,
        };
    }

    const MemberReceiver = struct { value: Value, super_read: bool = false };

    fn valuePostfix(self: *Parser, base: Value, active: bool) Error!Value {
        return self.valuePostfixWithReceiver(base, active, null);
    }

    fn valuePostfixWithReceiver(self: *Parser, base: Value, executing: bool, initial_this: ?MemberReceiver) Error!Value {
        var receiver = base;
        var this_value = initial_this;
        var active = executing;
        var entered_optional = false;
        var is_method = false;
        self.member_this = null;
        while (self.tok.kind == .dot or self.tok.kind == .lbracket or self.tok.kind == .lparen or self.tok.kind == .optional_dot) {
            const optional = try self.eat(.optional_dot);
            if (optional) {
                entered_optional = true;
                try self.charge(active);
                if (active and (receiver == .null or receiver == .undefined)) {
                    active = false;
                    this_value = null;
                }
            }
            if (try self.eat(.lparen)) {
                var arguments: [max_args]Value = undefined;
                const args = try self.callArgs(&arguments, active);
                if (active) {
                    if (receiver != .callable) {
                        const reflect_object = if (self.state.reflect_namespace) |ref|
                            receiver == .object and ref.identity(receiver.object)
                        else
                            false;
                        return if (is_method or entered_optional or reflect_object or (this_value != null and this_value.?.super_read))
                            self.raiseNative(.TypeError)
                        else
                            error.InvalidOperands;
                    }
                    const ref = receiver.callable;
                    receiver = try self.callFunction(ref, args, if (this_value) |original| original.value else .undefined);
                }
                this_value = null;
                is_method = false;
                continue;
            }
            this_value = null;
            is_method = try self.memberStep(&receiver, &this_value, optional, entered_optional, active);
        }
        if (entered_optional and self.tok.kind == .template_start) return error.InvalidSyntax;
        self.member_this = if (active) this_value else null;
        return if (active) receiver else .undefined;
    }

    /// Reads the member that follows `receiver`. True when a call that follows
    /// is an ordinary method call; the caller makes it, so that the frame of
    /// this function is gone before script code runs.
    noinline fn memberStep(self: *Parser, receiver: *Value, this_value: *?MemberReceiver, optional: bool, entered_optional: bool, active: bool) Error!bool {
        if (!optional and self.tok.kind == .dot and (!active or (receiver.* == .string and self.state.string_prototype == null))) {
            const location = self.mark();
            _ = try self.advance();
            if (std.meta.stringToEnum(StringMember, self.tok.bytes)) |method| {
                _ = try self.advance();
                if (method == .length or self.tok.kind == .lparen) {
                    receiver.* = try self.stringMember(receiver.*, method, active);
                    return false;
                }
            }
            self.rewind(location);
        }
        try self.charge(active);
        const key = if (optional and self.tok.kind != .lbracket) blk: {
            if (self.tok.kind == .template_start) return error.InvalidSyntax;
            const name = try self.advance();
            break :blk try optionalPropertyIdentifier(name);
        } else try self.nextPropertyKey(active);
        if (active and receiver.* == .bigint and !self.parser_dom_syntax) {
            const proto = try self.bigIntPrototype();
            const member = try self.propertyGet(.{ .object = proto, .key = key, .primitive_receiver = receiver.* });
            this_value.* = .{ .value = receiver.* };
            receiver.* = member;
            return true;
        }
        if (active and receiver.* == .string and self.state.string_prototype != null) {
            if (try stringOwnDescriptor(receiver.*.string, key)) |own| {
                if (try self.eat(.lparen)) {
                    var buf: [max_args]Value = undefined;
                    _ = try self.callArgs(&buf, true);
                    return self.raiseNativeException(.TypeError);
                }
                receiver.* = own.value;
                return false;
            }
            const member = try self.propertyGet(.{ .object = self.state.string_prototype.?, .key = key, .primitive_receiver = receiver.* });
            this_value.* = .{ .value = receiver.* };
            receiver.* = member;
            return true;
        }
        if (active and (receiver.* == .number or receiver.* == .boolean or receiver.* == .object)) {
            if (receiver.* == .object and self.isStaleClickEvent(receiver.*.object)) return error.HostRejected;
            const boxed = if (receiver.* == .object) try self.state.objects.boxedPrimitive(receiver.*.object) else receiver.*;
            const root: ?heap.Ref = if (boxed) |primitive| live: {
                if (receiver.* != .object) break :live self.observedWrapperPrototype(primitive);
                if (!try self.usesLiveWrapperLookup(receiver.*.object, primitive)) break :live null;
                _ = try self.wrapperPrototype(primitive);
                break :live receiver.*.object;
            } else null;
            if (root) |owner| {
                const member = try self.propertyGet(.{ .object = owner, .key = key, .primitive_receiver = if (receiver.* == .object) null else receiver.* });
                this_value.* = .{ .value = receiver.* };
                receiver.* = member;
                return true;
            }
        }
        if (active and receiver.* == .callable and !self.parser_dom_syntax) {
            const op = receiver.*.callable.methodAs(StaticBuiltin, CallableRef.static_native_base);
            const is_call_helper = key == .name and
                (std.mem.eql(u8, key.name.slice(), "call") or std.mem.eql(u8, key.name.slice(), "apply"));
            if ((op == .Number or op == .Boolean) and
                (self.state.static_functions[@backingInt(op.?)] != null or (!key.isLength() and !is_call_helper)))
            {
                const member = try self.ordinaryCallableMember(receiver.*.callable, key, true);
                this_value.* = .{ .value = receiver.* };
                receiver.* = member;
                return true;
            }
        }
        if (active and receiver.* == .callable and
            (!self.parser_dom_syntax or receiver.*.callable.methodAs(date_time.Operation, CallableRef.date_native_base) != null) and
            (isBoundFunction(receiver.*.callable) or receiver.*.callable.methodAs(date_time.Operation, CallableRef.date_native_base) != null or
                receiver.*.callable.methodAs(RegExpOp, CallableRef.regexp_native_base) != null or
                receiver.*.callable.methodAs(bigint_intrinsic.Op, CallableRef.bigint_native_base) != null or
                receiver.*.callable.methodAs(FunctionOp, CallableRef.function_native_base) != null or
                receiver.*.callable.methodAs(ByteOp, CallableRef.byte_native_base) != null or
                (key == .symbol and (key.symbol == @backingInt(SymbolName.hasInstance) or key.symbol == @backingInt(SymbolName.species))) or
                (key == .name and (std.mem.eql(u8, key.name.slice(), "bind") or
                    std.mem.eql(u8, key.name.slice(), "toString") or
                    (self.state.function_owners[@backingInt(FunctionOp.proto)] != null and
                        (std.mem.eql(u8, key.name.slice(), "call") or std.mem.eql(u8, key.name.slice(), "apply")))))))
        {
            const method = try self.ordinaryCallableMember(receiver.*.callable, key, false);
            this_value.* = .{ .value = receiver.* };
            receiver.* = method;
            return true;
        }
        if (active and (receiver.* == .symbol or (receiver.* == .callable and receiver.*.callable.methodAs(SymbolOp, CallableRef.symbol_native_base) != null and
            !(key == .name and (std.mem.eql(u8, key.name.slice(), "call") or std.mem.eql(u8, key.name.slice(), "apply"))))))
        {
            const target = if (receiver.* == .symbol) try self.symbolPrototype() else try self.symbolProperties(receiver.*.callable.methodAs(SymbolOp, CallableRef.symbol_native_base).?);
            const location: Property = .{ .object = target, .key = key };
            const member = if (try self.locateProperty(location, false)) |found|
                if (!found.accessor) found.value else if (found.getter == .undefined) .undefined else try self.callFunction(found.getter.callable, &.{}, receiver.*)
            else if (receiver.* == .symbol)
                (try self.standardMember(location)) orelse .undefined
            else
                .undefined;
            this_value.* = .{ .value = receiver.* };
            receiver.* = member;
            return true;
        }
        if (active and receiver.* == .string and key == .symbol and key.symbol == @backingInt(SymbolName.iterator)) {
            this_value.* = .{ .value = receiver.* };
            receiver.* = if (self.state.string_prototype) |proto|
                try self.propertyGet(.{ .object = proto, .key = key, .primitive_receiver = receiver.* })
            else
                iteratorCallable(.stringIterator);
            return false;
        }
        if (active and receiver.* == .callable and isClassCallable(receiver.*.callable)) {
            const class_member = try self.classStaticMember(receiver.*.callable, key, receiver.*);
            const pristine_call_path = self.state.function_owners[@backingInt(FunctionOp.proto)] == null and
                key == .name and (std.mem.eql(u8, key.name.slice(), "call") or std.mem.eql(u8, key.name.slice(), "apply"));
            if (class_member != null or !pristine_call_path) {
                // An absent static own member is an ordinary inherited
                // access, including when a getter reads it on its receiver.*.
                const member = if (class_member) |own| own else try self.ordinaryCallableMember(receiver.*.callable, key, false);
                if (self.tok.kind == .lparen) this_value.* = .{ .value = receiver.* };
                receiver.* = member;
                return true;
            }
        }
        if (self.tok.kind == .lparen) {
            // Computed and optional calls on pristine primitive strings
            // use the same intrinsics as direct dot calls. The live
            // prototype branch above still owns any overrides.
            if (active and receiver.* == .string and key == .name) {
                const method = std.meta.stringToEnum(StringMember, key.name.slice());
                if (method == null and !entered_optional) return error.UnsupportedSyntax;
                _ = try self.advance();
                var arguments: [max_args]Value = undefined;
                const args = try self.callArgs(&arguments, true);
                if (method == null or method.? == .length) return self.raiseNativeException(.TypeError);
                receiver.* = try self.stringIntrinsic(method.?, receiver.*, args);
                return false;
            }
            if (active and receiver.* == .callable) {
                if (receiver.*.callable.methodAs(ObjectIntrinsic, CallableRef.object_native_base)) |ctor| {
                    if (ctor == .Object or ctor == .Array) constructor_member: {
                        if (key == .name and (std.mem.eql(u8, key.name.slice(), "call") or
                            std.mem.eql(u8, key.name.slice(), "apply"))) break :constructor_member;
                        const owner = try self.constructorProperties(ctor);
                        const loc: Property = .{ .object = owner, .key = key };
                        const method = if (try self.locateProperty(loc, false)) |present|
                            if (!present.accessor) present.value else if (present.getter == .undefined)
                                .undefined
                            else
                                try self.callFunction(present.getter.callable, &.{}, receiver.*)
                        else
                            (try self.standardMember(loc)) orelse .undefined;
                        this_value.* = .{ .value = receiver.* };
                        receiver.* = method;
                        return true;
                    }
                }
            }
            if (active and key == .name) primitive: {
                const unboxed = if (receiver.* == .object)
                    (try self.state.objects.boxedPrimitive(receiver.*.object)) orelse break :primitive
                else
                    receiver.*;
                const kind: BoxConstructor = switch (unboxed) {
                    .number => .Number,
                    .boolean => .Boolean,
                    .string => .String,
                    else => break :primitive,
                };
                if (receiver.* == .object and self.observedWrapperPrototype(unboxed) != null)
                    break :primitive;
                const method_name = key.name.slice();
                if (kind == .Number) {
                    if (std.meta.stringToEnum(number_decimal.Mode, method_name)) |method| {
                        if (receiver.* == .object and try self.state.objects.get(receiver.*.object, key) != null)
                            return error.UnsupportedSyntax;
                        _ = try self.advance();
                        var primitive_args: [max_args]Value = undefined;
                        const args = try self.callArgs(&primitive_args, true);
                        receiver.* = try self.numberDecimalMethod(receiver.*, method, args);
                        return false;
                    }
                }
                if (std.meta.stringToEnum(BoxMethod, method_name)) |method| {
                    if (receiver.* == .object and try self.state.objects.get(receiver.*.object, key) != null)
                        return error.UnsupportedSyntax;
                    _ = try self.advance();
                    var primitive_args: [max_args]Value = undefined;
                    const args = try self.callArgs(&primitive_args, true);
                    receiver.* = try self.primitiveBoxMethod(kind, receiver.*, method, args);
                    return false;
                }
                if (receiver.* == .object and kind == .String) {
                    if (std.meta.stringToEnum(StringMember, method_name)) |method| {
                        if (method == .length or try self.state.objects.get(receiver.*.object, key) != null)
                            return error.UnsupportedSyntax;
                        _ = try self.advance();
                        var storage: [max_args]Value = undefined;
                        const args = try self.callArgs(&storage, true);
                        receiver.* = try self.stringIntrinsic(method, receiver.*, args);
                        return false;
                    }
                }
            }
            if (active and receiver.* == .object and key == .name and
                std.mem.eql(u8, key.name.slice(), "toString"))
            {
                if (try self.state.objects.errorClass(receiver.*.object)) |class| if (class == .Test262Error or !self.errorRealmObserved()) {
                    if (try self.state.objects.get(receiver.*.object, key) != null) return error.UnsupportedSyntax;
                    _ = try self.advance();
                    var arguments: [max_args]Value = undefined;
                    _ = try self.callArgs(&arguments, true);
                    const converted = try self.errorString(receiver.*.object, class);
                    receiver.* = .{ .string = converted };
                    return false;
                };
            }
            if (active and receiver.* == .object) {
                const ref = receiver.*.object;
                const member: ?Value = if (self.domBrand(ref)) |owner|
                    try self.domMember(owner, key)
                else receiver_method: {
                    const located = try self.locateProperty(.{ .object = ref, .key = key }, false);
                    break :receiver_method if (located) |present| try self.getLocated(present, ref) else try self.standardMember(.{ .object = ref, .key = key });
                };
                // The materialized Math namespace uses ordinary
                // method Get/Call for its aliases and computed keys.
                // Keep the legacy refusal for unadmitted receivers.
                const ordinary_math = if (self.state.math_namespace) |math| math.identity(ref) else false;
                if ((entered_optional or ordinary_math) and (member == null or member.? != .callable)) {
                    _ = try self.advance();
                    var arguments: [max_args]Value = undefined;
                    _ = try self.callArgs(&arguments, true);
                    return self.raiseNativeException(.TypeError);
                }
                if (member) |value| {
                    if (value != .callable) return error.UnsupportedSyntax;
                    this_value.* = .{ .value = receiver.* };
                    receiver.* = value;
                    return true;
                }
            }
            if (active and receiver.* == .callable and key == .name and
                (std.mem.eql(u8, key.name.slice(), "hasOwnProperty") or
                    std.mem.eql(u8, key.name.slice(), "propertyIsEnumerable")))
            {
                if (try self.reflectFunctionProperties(receiver.*.callable)) |owner| {
                    const location: Property = .{ .object = owner, .key = key };
                    const method = if (try self.locateProperty(location, false)) |prop|
                        if (!prop.accessor) prop.value else if (prop.getter == .undefined)
                            .undefined
                        else
                            try self.callFunction(prop.getter.callable, &.{}, receiver.*)
                    else
                        (try self.standardMember(location)) orelse return error.UnsupportedSyntax;
                    this_value.* = .{ .value = receiver.* };
                    receiver.* = method;
                    return true;
                }
            }
            if (active and receiver.* == .callable and receiver.*.callable.errorClass() == .Error and
                key == .name and std.mem.eql(u8, key.name.slice(), "isError"))
            {
                const owner = (try self.reflectFunctionProperties(receiver.*.callable)).?;
                const own = (try self.locateProperty(.{ .object = owner, .key = key }, true)) orelse return error.UnsupportedSyntax;
                const member = if (!own.accessor) own.value else if (own.getter == .undefined) .undefined else try self.callFunction(own.getter.callable, &.{}, receiver.*);
                this_value.* = .{ .value = receiver.* };
                receiver.* = member;
                return true;
            }
            if (active and receiver.* == .callable and
                receiver.*.callable.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base) == .ctor and
                !(key == .name and (std.mem.eql(u8, key.name.slice(), "call") or std.mem.eql(u8, key.name.slice(), "apply"))))
            {
                const owner = (try self.reflectFunctionProperties(receiver.*.callable)).?;
                const member = try self.propertyGet(.{ .object = owner, .key = key, .primitive_receiver = receiver.* });
                this_value.* = .{ .value = receiver.* };
                receiver.* = member;
                return true;
            }
            if (active and receiver.* == .callable and
                receiver.*.callable.methodAs(CollectionOp, CallableRef.collection_native_base) == .Map and
                key == .name and std.mem.eql(u8, key.name.slice(), "groupBy"))
            {
                const owner = (try self.reflectFunctionProperties(receiver.*.callable)).?;
                const member = try self.propertyGet(.{ .object = owner, .key = key });
                this_value.* = .{ .value = receiver.* };
                receiver.* = member;
                return true;
            }
            if (active and receiver.* == .callable and receiver.*.callable.epoch != 0 and !isClassCallable(receiver.*.callable)) {
                // Only materialize when a callable's shape has actually
                // been touched. Ordinary direct callbacks need no heap
                // allocation to use inherited call/apply.
                _ = try self.getClosure(receiver.*.callable);
                if (self.callable_properties[receiver.*.callable.index]) |owner| {
                    if (try self.locateProperty(.{ .object = owner, .key = key }, true)) |own| {
                        const method = if (!own.accessor)
                            own.value
                        else if (own.getter == .undefined)
                            .undefined
                        else
                            try self.callFunction(own.getter.callable, &.{}, receiver.*);
                        this_value.* = .{ .value = receiver.* };
                        receiver.* = method;
                        return true;
                    }
                }
            }
            if (active and receiver.* == .callable and key == .name and
                (std.mem.eql(u8, key.name.slice(), "call") or std.mem.eql(u8, key.name.slice(), "apply")))
            {
                const ref = receiver.*.callable;
                _ = try self.advance();
                var arguments: [max_args]Value = undefined;
                const args = try self.callArgs(&arguments, true);
                const this_arg: Value = if (args.len > 0) args[0] else .undefined;
                if (std.mem.eql(u8, key.name.slice(), "apply")) {
                    var storage: [max_args]Value = undefined;
                    const list = try self.applyArguments(if (args.len > 1) args[1] else .undefined, &storage);
                    receiver.* = try self.callFunction(ref, list, this_arg);
                } else receiver.* = try self.callFunction(ref, if (args.len > 0) args[1..] else args, this_arg);
                return false;
            }
            if (active and entered_optional and (receiver.* == .null or receiver.* == .undefined)) return self.raiseNativeException(.TypeError);
            if (active) return if (receiver.* == .object or receiver.* == .string) error.UnsupportedSyntax else error.InvalidOperands;
            _ = try self.advance();
            var arguments: [max_args]Value = undefined;
            _ = try self.callArgs(&arguments, false);
        } else if (active) {
            this_value.* = .{ .value = receiver.* };
            if (receiver.* == .object) {
                const ref = receiver.*.object;
                receiver.* = try self.propertyGet(.{ .object = ref, .key = key });
            } else if (receiver.* == .callable and key == .name) {
                const shape = if (self.virtualConstructorProperty(receiver.*.callable, key))
                    null
                else
                    try self.reflectFunctionProperties(receiver.*.callable);
                if (shape) |own| {
                    // The real Function.prototype chain is not represented
                    // by this own-property storage; use only real own hits.
                    const location: Property = .{ .object = own, .key = key };
                    if (try self.locateProperty(location, true)) |part| {
                        receiver.* = if (!part.accessor) part.value else if (part.getter == .undefined) .undefined else try self.callFunction(part.getter.callable, &.{}, receiver.*);
                    } else if (key.isLength() or std.mem.eql(u8, key.name.slice(), "name")) {
                        // Function.prototype has configurable empty name
                        // and zero length while only these names are admitted.
                        receiver.* = if (key.isLength()) .{ .number = 0 } else .{ .string = .{} };
                    } else if (std.mem.eql(u8, key.name.slice(), "prototype") and
                        nonConstructibleIntrinsic(receiver.*.callable))
                    {
                        receiver.* = .undefined;
                    } else return error.UnsupportedSyntax;
                    return false;
                }
                if (receiver.*.callable.errorClass()) |class| {
                    if (key.isLength()) {
                        receiver.* = .{ .number = if (class == .SuppressedError) 3 else if (class == .AggregateError) 2 else 1 };
                    } else if (std.mem.eql(u8, key.name.slice(), "name")) {
                        receiver.* = .{ .string = try String.init(@tagName(class)) };
                    } else return error.UnsupportedSyntax;
                    return false;
                }
                if (receiver.*.callable.methodAs(ObjectIntrinsic, CallableRef.object_native_base)) |native| {
                    if (key.isLength()) {
                        receiver.* = .{ .number = if (native == .toString or native == .toLocaleString or native == .valueOf) 0 else 1 };
                    } else if (std.mem.eql(u8, key.name.slice(), "name")) {
                        receiver.* = .{ .string = try String.init(@tagName(native)) };
                    } else if (std.mem.eql(u8, key.name.slice(), "prototype")) {
                        receiver.* = if (native == .Object or native == .Array)
                            .{ .object = try self.prototypeRoot(if (native == .Object) .ordinary else .array) }
                        else
                            .undefined;
                    } else return error.UnsupportedSyntax;
                    return false;
                }
                if (receiver.*.callable.methodAs(BoxedValueOf, CallableRef.boxed_value_native_base) != null) {
                    if (key.isLength()) {
                        receiver.* = .{ .number = 0 };
                    } else if (std.mem.eql(u8, key.name.slice(), "name")) {
                        receiver.* = .{ .string = try String.init("valueOf") };
                    } else if (std.mem.eql(u8, key.name.slice(), "prototype")) {
                        receiver.* = .undefined;
                    } else return error.UnsupportedSyntax;
                    return false;
                }
                if (receiver.*.callable.methodAs(IteratorIntrinsic, CallableRef.iterator_native_base) != null or
                    receiver.*.callable.methodAs(DisposalOp, CallableRef.disposal_native_base) != null)
                {
                    const owner = (try self.reflectFunctionProperties(receiver.*.callable)).?;
                    receiver.* = try self.propertyGet(.{ .object = owner, .key = key, .primitive_receiver = receiver.* });
                    return false;
                }
                if (receiver.*.callable.methodAs(ArrayMember, CallableRef.array_native_base)) |native| {
                    if (key.isLength()) {
                        receiver.* = .{ .number = arrayMethodLength(native) };
                    } else if (std.mem.eql(u8, key.name.slice(), "name")) {
                        receiver.* = .{ .string = try String.init(@tagName(native)) };
                    } else return error.UnsupportedSyntax;
                    return false;
                }
                if (receiver.*.callable.methodAs(CollectionOp, CallableRef.collection_native_base)) |native| {
                    const meta = collectionMetadata(native);
                    if (key.isLength()) {
                        receiver.* = .{ .number = meta.length };
                    } else if (std.mem.eql(u8, key.name.slice(), "name")) {
                        receiver.* = .{ .string = try String.init(meta.name) };
                    } else if (std.mem.eql(u8, key.name.slice(), "prototype") and native.constructorKind() != null) {
                        receiver.* = .{ .object = try self.collectionPrototype(native.constructorKind().?) };
                    } else return error.UnsupportedSyntax;
                    return false;
                }
                const func = (try self.getClosure(receiver.*.callable)).function;
                if (key.isLength()) {
                    receiver.* = .{ .number = @floatFromInt(func.formal_length) };
                } else if (std.mem.eql(u8, key.name.slice(), "name")) {
                    receiver.* = .{ .string = try String.init(func.name) };
                } else return error.UnsupportedSyntax;
            } else if ((receiver.* == .number or receiver.* == .boolean) and key == .name) {
                if (primitiveCallable(receiver.* == .number, key.name.slice())) |method|
                    receiver.* = .{ .callable = method }
                else if (entered_optional) receiver.* = .undefined else return error.InvalidOperands;
            } else if (receiver.* == .string and key == .name and !key.isLength()) {
                if (std.meta.stringToEnum(StringMember, key.name.slice())) |method|
                    receiver.* = intrinsicString(method)
                else if (entered_optional) receiver.* = .undefined else return error.InvalidOperands;
            } else if (receiver.* == .string and key == .index) {
                const unit = string_units.charAt(receiver.*.string.slice(), key.index) catch return error.InvalidString;
                receiver.* = if (unit) |u| .{ .string = try String.fromCanonical(u.slice()) } else .undefined;
            } else if (receiver.* == .string and key.isLength()) {
                const len = string_units.length(receiver.*.string.slice()) catch return error.InvalidString;
                receiver.* = .{ .number = @floatFromInt(len) };
            } else if (entered_optional and (receiver.* == .null or receiver.* == .undefined)) {
                return self.raiseNativeException(.TypeError);
            } else if (entered_optional and receiver.* != .callable) {
                receiver.* = .undefined;
            } else return error.InvalidOperands;
        }
        return false;
    }

    fn callArgs(self: *Parser, args: *[max_args]Value, active: bool) Error![]const Value {
        var count: usize = 0;
        if (self.tok.kind != .rparen) {
            while (true) {
                const expanding = try self.patternRest();
                if (!expanding and count == args.len) return error.ArgumentLimit;
                const argument = try self.expression(1, active);
                if (expanding) {
                    if (active) {
                        var storage: String = undefined;
                        var sequence = try self.makeEnumeration(&argument, .values, &storage);
                        while (try self.nextEnumeration(&sequence)) |item| {
                            if (count == args.len) return error.ArgumentLimit;
                            args[count] = item;
                            count += 1;
                        }
                    }
                } else {
                    args[count] = argument;
                    count += 1;
                }
                if (!try self.eat(.comma) or self.tok.kind == .rparen) break;
            }
        }
        _ = try self.need(.rparen);
        return args[0..count];
    }

    fn stringMember(self: *Parser, base: Value, member: StringMember, active: bool) Error!Value {
        try self.charge(active);
        var arg_buf: [max_args]Value = undefined;
        const args = if (member == .length)
            &[_]Value{}
        else blk: {
            _ = try self.need(.lparen);
            break :blk try self.callArgs(&arg_buf, active);
        };
        if (!active) return .undefined;
        if (base != .string) return error.InvalidOperands;
        return self.stringIntrinsic(member, base, args);
    }

    fn intrinsicString(method: StringMember) Value {
        return .{ .callable = CallableRef.method(StringMember, method.canonical(), CallableRef.string_native_base) };
    }

    fn stringArgument(self: *Parser, value: Value) Error!String {
        if (value == .object and (self.state.collections[value.object.slot] != null or
            try self.hasCollectionTagPrototype(value.object))) return error.UnsupportedSyntax;
        const primitive = try self.hostedOrdinaryPrimitive(value, .string);
        if (primitive == .callable) return error.UnsupportedSyntax;
        return self.jsString(primitive);
    }

    fn ordinaryNumber(self: *Parser, value: Value) Error!f64 {
        if (value == .object and (self.state.collections[value.object.slot] != null or
            try self.hasCollectionTagPrototype(value.object))) return error.UnsupportedSyntax;
        const primitive = try self.hostedOrdinaryPrimitive(value, .number);
        if (primitive == .callable) return error.UnsupportedSyntax;
        if (primitive == .bigint) return self.raiseNativeException(.TypeError);
        return try toNumber(primitive);
    }

    fn stringProtocolMember(method: StringMember) ?string_protocol.Operation {
        return switch (method) {
            .split => .split,
            .replace => .replace,
            .replaceAll => .replaceAll,
            .match => .match,
            .matchAll => .matchAll,
            .search => .search,
            else => null,
        };
    }

    fn stringProtocolGet(self: *Parser, value: Value, key: heap.Key) Error!Value {
        return switch (value) {
            .object => |ref| self.propertyGet(.{ .object = ref, .key = key }),
            .callable => |owner| self.ordinaryCallableMember(owner, key, false),
            else => unreachable, // Protocols are looked up only on objects.
        };
    }

    fn observesStringProtocols(self: *const Parser) bool {
        // Constructing or obtaining a well-known Symbol observes this
        // realm's Symbol prototype. Pristine search arguments cannot have
        // any such override and keep the existing literal fast path.
        return self.state.symbol_prototype != null;
    }

    fn stringIsRegExp(self: *Parser, value: Value) Error!bool {
        if (value != .object and value != .callable) return false;
        if (self.observesStringProtocols()) {
            const matcher = try self.stringProtocolGet(value, .{ .symbol = @backingInt(SymbolName.match) });
            if (matcher != .undefined) return matcher.truthy();
        }
        return self.regexpBrand(value);
    }

    fn stringProtocolCall(self: *Parser, op: string_protocol.Operation, receiver: Value, args: []const Value) Error!?Value {
        if (!self.observesStringProtocols()) return null;
        const search: Value = if (args.len > 0) args[0] else .undefined;
        // The current ECMAScript algorithms intentionally skip every
        // primitive (including non-null values) rather than boxing it to
        // seek a Symbol method. An actual wrapper remains an Object.
        if (search != .object and search != .callable) return null;
        if (op.requiresGlobalFlags() and try self.stringIsRegExp(search)) {
            const flags = try self.stringProtocolGet(search, try heap.Key.fromAscii("flags"));
            if (flags == .undefined or flags == .null) return self.raiseNativeException(.TypeError);
            const text = try self.stringArgument(flags);
            if (!string_protocol.hasGlobalFlag(text.slice())) return self.raiseNativeException(.TypeError);
        }
        const name: SymbolName = switch (op) {
            .split => .split,
            .replace, .replaceAll => .replace,
            .match => .match,
            .matchAll => .matchAll,
            .search => .search,
        };
        // GetMethod performs exactly one ordinary Get and distinguishes
        // absence/null from a non-callable sentinel before conversions.
        const callable = try self.stringProtocolGet(search, .{ .symbol = @backingInt(name) });
        if (callable == .undefined or callable == .null) return null;
        if (callable != .callable) return self.raiseNativeException(.TypeError);
        const extra: Value = if (args.len > 1) args[1] else .undefined;
        const input = [_]Value{ receiver, extra };
        return try self.callFunction(callable.callable, input[0..if (op.hasSecondArgument()) 2 else 1], search);
    }

    fn stringIntrinsic(self: *Parser, method: StringMember, receiver: Value, args: []const Value) Error!Value {
        if (method == .valueOf or method == .toString)
            return self.primitiveBoxMethod(.String, receiver, if (method == .valueOf) .valueOf else .toString, args);
        if (receiver == .undefined or receiver == .null) return self.raiseNative(.TypeError);
        const protocol = stringProtocolMember(method);
        // A branded RegExp must not fall through to String's literal
        // replacement/split implementation while its Symbol methods are out.
        if (protocol != null and args.len > 0 and try self.regexpBrand(args[0]))
            return error.UnsupportedSyntax;
        if (protocol) |op| if (try self.stringProtocolCall(op, receiver, args)) |value| return value;
        const text = try self.stringArgument(receiver);
        if (protocol) |op| if (op.requiresNativeFallback()) return error.UnsupportedSyntax;
        if (method.html()) |wrapper| return self.createHtml(wrapper, text.slice(), args);
        return self.stringMethod(text, method, args);
    }

    // Receiver coercion has completed. Only the four attribute-bearing
    // methods now perform ToString, even if their first argument was absent.
    noinline fn createHtml(self: *Parser, wrapper: HtmlWrapper, contents: []const u8, args: []const Value) Error!Value {
        const attribute: String = if (wrapper.attribute != null)
            try self.stringArgument(if (args.len != 0) args[0] else .undefined)
        else
            .{};
        var output: String = .{};
        output.len = try wrapper.write(contents, attribute.slice(), &output.buf, &self.budget);
        return .{ .string = output };
    }

    fn stringMethod(self: *Parser, text: String, member: StringMember, args: []const Value) Error!Value {
        const base: Value = .{ .string = text };
        const raw = text.slice();
        if (member == .toString or member == .valueOf) return base;
        const first: Value = if (args.len > 0) args[0] else .undefined;
        switch (member) {
            .toLowerCase, .toUpperCase => {
                if (raw.len > self.budget) return error.WorkLimit;
                self.budget -= raw.len;
                var output: String = .{};
                output.len = unicode_case.convert(raw, &output.buf, if (member == .toLowerCase) .lower else .upper) catch |failure| switch (failure) {
                    error.InvalidEncoding => return error.InvalidString,
                    error.Bounds => return error.StringLimit,
                };
                return .{ .string = output };
            },
            .isWellFormed => return .{ .boolean = std.unicode.utf8ValidateSlice(raw) },
            .toWellFormed => {
                if (std.unicode.utf8ValidateSlice(raw)) return base;
                var result = base.string;
                std.unicode.wtf8ToUtf8Lossy(result.buf[0..result.len], raw) catch return error.InvalidString;
                return .{ .string = result };
            },
            .padStart, .padEnd => {
                const n = try self.ordinaryNumber(first);
                const units = string_units.length(raw) catch return error.InvalidString;
                const goal = if (std.math.isNan(n) or n < 0) 0 else @trunc(n);
                if (goal <= @as(f64, @floatFromInt(units))) return base;
                const fill: Value = if (args.len > 1) args[1] else .undefined;
                const pad = if (fill == .undefined) try String.init(" ") else try self.stringArgument(fill);
                if (pad.len == 0) return base;
                if (goal > max_string) return error.StringLimit;
                const count = @as(usize, @intFromFloat(goal)) - units;
                var original: [max_string]u16 = undefined;
                const pad_count = std.unicode.wtf8ToWtf16Le(&original, pad.slice()) catch return error.InvalidString;
                var expanded: [max_string]u16 = undefined;
                for (expanded[0..count], 0..) |*slot, i| {
                    try self.charge(true);
                    slot.* = original[i % pad_count];
                }
                var encoded: String = .{};
                encoded.len = string_units.fromUtf16Le(&encoded.buf, expanded[0..count]) catch |err| switch (err) {
                    error.OutputLimit => return error.StringLimit,
                    error.InvalidUtf8 => return error.InvalidString,
                };
                if (member == .padStart) {
                    try encoded.append(raw);
                    return .{ .string = encoded };
                }
                var result = base.string;
                try result.append(encoded.slice());
                return .{ .string = result };
            },
            .at, .charAt, .charCodeAt, .codePointAt => {
                const units = string_units.length(raw) catch return error.InvalidString;
                const i = (stringIndex(try self.ordinaryNumber(first), units, member == .at)) orelse
                    return switch (member) {
                        .charAt => .{ .string = .{} },
                        .charCodeAt => .{ .number = std.math.nan(f64) },
                        else => .undefined,
                    };
                return switch (member) {
                    .at, .charAt => blk: {
                        const unit = (string_units.charAt(raw, i) catch return error.InvalidString) orelse unreachable;
                        break :blk .{ .string = try String.fromCanonical(unit.slice()) };
                    },
                    .charCodeAt => .{ .number = @floatFromInt((string_units.unitAt(raw, i) catch return error.InvalidString) orelse unreachable) },
                    .codePointAt => .{ .number = @floatFromInt((string_units.pointAt(raw, i) catch return error.InvalidString) orelse unreachable) },
                    else => unreachable,
                };
            },
            .concat => {
                var joined = base.string;
                for (args) |arg| {
                    try self.charge(true);
                    const append = try self.stringArgument(arg);
                    try joined.append(append.slice());
                }
                return .{ .string = joined };
            },
            .repeat => {
                const n = try self.ordinaryNumber(first);
                const count = if (std.math.isNan(n)) 0 else @trunc(n);
                if (count < 0 or !std.math.isFinite(count)) return self.raiseNative(.RangeError);
                if (raw.len == 0 or count == 0) return .{ .string = .{} };
                if (count > @as(f64, @floatFromInt(max_string / raw.len))) return error.StringLimit;
                var result: String = .{};
                for (0..@as(usize, @intFromFloat(count))) |_| {
                    try self.charge(true);
                    try result.append(raw);
                }
                return .{ .string = result };
            },
            else => {},
        }
        if (member == .trim or member == .trimStart or member == .trimEnd or member == .trimLeft or member == .trimRight) {
            const clean = switch (member) {
                .trim => trimNumber(raw),
                .trimStart, .trimLeft => trimStart(raw),
                .trimEnd, .trimRight => trimEnd(raw),
                else => unreachable,
            };
            return .{ .string = try String.fromCanonical(clean) };
        }
        var hay_storage: [max_string]u16 = undefined;
        const hay_len = std.unicode.wtf8ToWtf16Le(&hay_storage, raw) catch return error.InvalidString;
        const hay = hay_storage[0..hay_len];
        if (member == .length) return .{ .number = @floatFromInt(hay.len) };
        const second: Value = if (args.len > 1) args[1] else .undefined;
        if (member == .split) return self.splitString(hay, first, second);
        if (member == .replace or member == .replaceAll) return self.replaceString(hay, first, second, member == .replaceAll);
        if (member == .substr) {
            const begin = stringPosition(try self.ordinaryNumber(first), hay.len, true, false);
            const count = if (second == .undefined) hay.len - begin else stringPosition(try self.ordinaryNumber(second), hay.len - begin, false, false);
            return .{ .string = try fromUnits(hay[begin..][0..count]) };
        }
        if (member == .slice or member == .substring) {
            const is_slice = member == .slice;
            var begin = stringPosition(try self.ordinaryNumber(first), hay.len, is_slice, false);
            var end = if (second == .undefined) hay.len else stringPosition(try self.ordinaryNumber(second), hay.len, is_slice, false);
            if (end < begin) {
                if (is_slice) end = begin else std.mem.swap(usize, &begin, &end);
            }
            var result: String = .{};
            result.len = string_units.fromUtf16Le(&result.buf, hay[begin..end]) catch |err| switch (err) {
                error.OutputLimit => return error.StringLimit,
                error.InvalidUtf8 => return error.InvalidString,
            };
            return .{ .string = result };
        }
        if ((member == .includes or member == .startsWith or member == .endsWith) and try self.stringIsRegExp(first))
            return self.raiseNative(.TypeError);
        const term = try self.stringArgument(first);
        var needle_storage: [max_string]u16 = undefined;
        const needle_len = std.unicode.wtf8ToWtf16Le(&needle_storage, term.slice()) catch return error.InvalidString;
        const needle = needle_storage[0..needle_len];
        const pos = if (member == .endsWith and second == .undefined)
            hay.len
        else
            stringPosition(try self.ordinaryNumber(second), hay.len, false, member == .lastIndexOf);
        if (member == .startsWith or member == .endsWith) {
            if (member == .endsWith and needle.len > pos) return .{ .boolean = false };
            const offset = if (member == .startsWith) pos else pos - needle.len;
            return .{ .boolean = try self.stringMatches(hay, needle, offset) };
        }
        var index: ?usize = null;
        if (needle.len <= hay.len) {
            const last = hay.len - needle.len;
            if (member == .lastIndexOf) {
                var i = @min(pos, last);
                while (true) : (i -= 1) {
                    if (try self.stringMatches(hay, needle, i)) {
                        index = i;
                        break;
                    }
                    if (i == 0) break;
                }
            } else if (pos <= last) {
                for (pos..last + 1) |i| {
                    if (try self.stringMatches(hay, needle, i)) {
                        index = i;
                        break;
                    }
                }
            }
        }
        if (member == .includes) return .{ .boolean = index != null };
        return .{ .number = if (index) |i| @floatFromInt(i) else -1 };
    }

    fn fromUnits(units: []const u16) Error!String {
        var result: String = .{};
        result.len = string_units.fromUtf16Le(&result.buf, units) catch |err| switch (err) {
            error.OutputLimit => return error.StringLimit,
            error.InvalidUtf8 => return error.InvalidString,
        };
        return result;
    }

    fn appendUnits(out: *String, units: []const u16) Error!void {
        const tail = try fromUnits(units);
        try out.append(tail.slice());
    }

    fn splitString(self: *Parser, text: []const u16, separator: Value, limit_arg: Value) Error!Value {
        const limit: u32 = if (limit_arg == .undefined) std.math.maxInt(u32) else @bitCast(toInt32(try self.ordinaryNumber(limit_arg)));
        // ToUint32(limit), then ToString(separator), precede the
        // zero-limit shortcut; separator conversion can still throw.
        const sep = try self.stringArgument(separator);
        const result = try self.state.objects.create(.array);
        if (limit == 0) return .{ .object = result };
        if (separator == .undefined) {
            try self.state.objects.put(result, .{ .index = 0 }, .{ .string = try fromUnits(text) });
            return .{ .object = result };
        }
        var sep_buf: [max_string]u16 = undefined;
        const sep_len = std.unicode.wtf8ToWtf16Le(&sep_buf, sep.slice()) catch return error.InvalidString;
        const delim = sep_buf[0..sep_len];
        if (delim.len == 0) {
            for (0..@min(limit, text.len)) |i| {
                try self.charge(true);
                try self.state.objects.put(result, .{ .index = @intCast(i) }, .{ .string = try fromUnits(text[i..][0..1]) });
            }
            return .{ .object = result };
        }
        var cursor: usize = 0;
        var segment: usize = 0;
        var count: u32 = 0;
        while (cursor < text.len and delim.len <= text.len - cursor) {
            try self.charge(true);
            if (try self.stringMatches(text, delim, cursor)) {
                try self.state.objects.put(result, .{ .index = count }, .{ .string = try fromUnits(text[segment..cursor]) });
                count += 1;
                if (count == limit) return .{ .object = result };
                cursor += delim.len;
                segment = cursor;
            } else cursor += 1;
        }
        try self.state.objects.put(result, .{ .index = count }, .{ .string = try fromUnits(text[segment..]) });
        return .{ .object = result };
    }

    fn appendSubstitution(self: *Parser, out: *String, text: []const u16, offset: usize, size: usize, substitution: []const u16) Error!void {
        var begin: usize = 0;
        var cursor: usize = 0;
        while (cursor + 1 < substitution.len) {
            try self.charge(true);
            if (std.mem.littleToNative(u16, substitution[cursor]) != '$') {
                cursor += 1;
                continue;
            }
            const insert: []const u16 = switch (std.mem.littleToNative(u16, substitution[cursor + 1])) {
                '$' => substitution[cursor..][0..1],
                '&' => text[offset..][0..size],
                '`' => text[0..offset],
                0x27 => text[offset + size ..],
                else => {
                    cursor += 1;
                    continue;
                },
            };
            try appendUnits(out, substitution[begin..cursor]);
            try appendUnits(out, insert);
            cursor += 2;
            begin = cursor;
        }
        try appendUnits(out, substitution[begin..]);
    }

    fn replaceString(self: *Parser, text: []const u16, search: Value, replace: Value, all: bool) Error!Value {
        const target = try self.stringArgument(search);
        var needle_buf: [max_string]u16 = undefined;
        const n = std.unicode.wtf8ToWtf16Le(&needle_buf, target.slice()) catch return error.InvalidString;
        const needle = needle_buf[0..n];
        var replacement_buf: [max_string]u16 = undefined;
        const replacement_len = if (replace == .callable) 0 else str: {
            const replacement = try self.stringArgument(replace);
            break :str std.unicode.wtf8ToWtf16Le(&replacement_buf, replacement.slice()) catch return error.InvalidString;
        };
        var out: String = .{};
        var cursor: usize = 0;
        var emitted: usize = 0;
        while (cursor <= text.len and n <= text.len - cursor) {
            try self.charge(true);
            if (!try self.stringMatches(text, needle, cursor)) {
                cursor += 1;
                continue;
            }
            try appendUnits(&out, text[emitted..cursor]);
            if (replace == .callable) {
                const args = [_]Value{
                    .{ .string = target },
                    .{ .number = @floatFromInt(cursor) },
                    .{ .string = try fromUnits(text) },
                };
                const value = try self.callFunction(replace.callable, &args, .undefined);
                const replacement = try self.stringArgument(value);
                try out.append(replacement.slice());
            } else try self.appendSubstitution(&out, text, cursor, n, replacement_buf[0..replacement_len]);
            emitted = cursor + n;
            if (!all) break;
            cursor += @max(n, 1);
        }
        try appendUnits(&out, text[emitted..]);
        return .{ .string = out };
    }

    fn stringMatches(self: *Parser, hay: []const u16, needle: []const u16, at: usize) Error!bool {
        if (needle.len > hay.len - at) return false;
        for (hay[at..][0..needle.len], needle) |a, b| {
            try self.charge(true);
            if (a != b) return false;
        }
        return true;
    }

    fn noteArgumentsReference(self: *Parser, name: []const u8) void {
        if (self.validating and std.mem.eql(u8, name, "arguments")) self.validating_arguments_reference = true;
    }

    fn formalArguments(func: *const Declarations.Function) bool {
        for (func.parameter_names[0..func.parameter_name_count]) |name| {
            if (std.mem.eql(u8, name, "arguments")) return true;
        }
        return false;
    }

    fn bodyFunctionShadowsArguments(self: *const Parser, func: *const Declarations.Function) bool {
        for (self.declarations.functions[0..self.declarations.function_count]) |nested| {
            if (nested.declaration and nested.owner == func.scope and std.mem.eql(u8, nested.name, "arguments")) return true;
        }
        return false;
    }

    fn allocArgumentCell(self: *Parser, value: Value) Error!u16 {
        if (self.cell_count == max_cells) return error.CallableLimit;
        const id = self.cell_count;
        self.cell_count += 1;
        self.cells[id] = .{ .value = value, .initialized = true };
        return id;
    }

    fn readBoundOrImplicitArgument(self: *Parser, name: []const u8) Error!Value {
        if (self.implicitArgumentsName(name)) return self.implicitArgumentValue();
        return self.bindingValue(self.findBinding(name));
    }

    fn implicitArgumentValue(self: *Parser) Error!Value {
        if (self.arguments_lexical_cell) |id| return self.cells[id].value;
        const view = self.arguments_view orelse return error.UnsupportedSyntax;
        if (view.binding) |id| return self.cells[id].value;
        return self.materializeArguments();
    }

    fn ensureImplicitArgumentCell(self: *Parser) Error!u16 {
        if (self.arguments_lexical_cell) |id| return id;
        const view = self.arguments_view orelse return error.UnsupportedSyntax;
        if (view.binding) |id| return id;
        const id = try self.allocArgumentCell(try self.materializeArguments());
        self.arguments_view.?.binding = id;
        return id;
    }

    fn setImplicitArgumentValue(self: *Parser, value: Value) Error!void {
        if (self.arguments_lexical_cell) |id| {
            self.cells[id].value = value;
            return;
        }
        const view = self.arguments_view orelse return error.UnsupportedSyntax;
        if (view.binding) |id| {
            self.cells[id].value = value;
        } else {
            self.arguments_view.?.binding = try self.allocArgumentCell(value);
        }
    }

    fn implicitArgumentsName(self: *const Parser, name: []const u8) bool {
        if (self.function_scope == 0 or !std.mem.eql(u8, name, "arguments")) return false;
        if (self.arguments_view == null and !self.arguments_lexical_missing) return self.findBinding(name) == null;
        return self.state.findRange(name, self.arguments_local_floor, self.state.len) == null;
    }

    fn mappedFormal(view: ArgumentsView, index: usize) ?usize {
        const func = view.function;
        if (func.strict or func.non_simple_parameters or index >= @min(func.param_count, view.actual.len))
            return null;
        const name = func.params[index].name;
        for (func.params[index + 1 .. func.param_count]) |later| {
            if (std.mem.eql(u8, name, later.name)) return null;
        }
        return view.parameters[index];
    }

    fn materializeArguments(self: *Parser) Error!Value {
        const view = self.arguments_view orelse return error.UnsupportedSyntax;
        if (view.materialized) |object| return .{ .object = object };
        const object = try self.state.objects.createArguments();
        try self.applyOwnDescriptor(object, try heap.Key.fromAscii("length"), .{
            .value = .{ .number = @floatFromInt(view.actual.len) },
            .writable = true,
            .configurable = true,
        });
        for (view.actual, 0..) |value, index| {
            try self.defineArrayDestination(.{ .ref = object, .fresh = false }, @intCast(index), value);
        }
        try self.applyOwnDescriptor(object, .{ .symbol = @backingInt(SymbolName.iterator) }, .{
            .value = intrinsicArray(.values),
            .writable = true,
            .configurable = true,
        });
        const callee = try heap.Key.fromAscii("callee");
        if (view.function.strict or view.function.non_simple_parameters) {
            const poison = FunctionOp.callable(.throw_type);
            try self.applyOwnDescriptor(object, callee, .{ .getter = poison, .setter = poison });
        } else {
            try self.applyOwnDescriptor(object, callee, .{
                .value = .{ .callable = view.callee },
                .writable = true,
                .configurable = true,
            });
        }
        var map: ArgumentMap = .{ .owner = object };
        var mapped = false;
        for (view.actual, 0..) |_, index| {
            const formal = mappedFormal(view, index) orelse continue;
            map.cells[index] = try self.lift(formal);
            mapped = true;
        }
        if (mapped) self.argument_maps[object.slot] = map;
        self.arguments_view.?.materialized = object;
        return .{ .object = object };
    }

    fn staticArgumentsOwnRead(self: *const Parser, view: ArgumentsView) Error!bool {
        var look = self.tokens;
        if (self.tok.kind == .dot)
            return std.mem.eql(u8, (try look.next()).bytes, "length") and (try look.next()).kind != .lparen;
        if (self.tok.kind != .lbracket) return false;
        const index = try look.next();
        if (index.kind != .num) return false;
        if ((try look.next()).kind != .rbracket) return false;
        const suffix = (try look.next()).kind;
        if (suffix == .lparen or suffix == .optional_dot) return false;
        const n = std.fmt.parseInt(u32, index.bytes, 10) catch return false;
        return n < view.actual.len;
    }

    fn argumentsProperty(self: *Parser) Error!Value {
        if (self.arguments_view) |view| {
            if (view.binding == null and view.materialized == null and try self.staticArgumentsOwnRead(view))
                return self.virtualArgumentsIndex(view);
        }
        return self.valuePostfix(try self.implicitArgumentValue(), true);
    }

    fn virtualArgumentsIndex(self: *Parser, view: ArgumentsView) Error!Value {
        if (self.tok.kind != .dot and self.tok.kind != .lbracket) return error.UnsupportedSyntax;
        const key = try self.nextPropertyKey(true);
        if (key.isLength()) return self.valuePostfix(.{ .number = @floatFromInt(view.actual.len) }, true);
        if (key != .index) return error.UnsupportedSyntax;
        const index = key.index;
        if (index >= view.actual.len) return self.valuePostfix(.undefined, true);
        if (mappedFormal(view, index)) |formal|
            return self.valuePostfix(try self.bindingValue(formal), true);
        return self.valuePostfix(view.actual[index], true);
    }

    fn stringMetadata(path: []const u8) Error!?Value {
        if (!std.mem.startsWith(u8, path, "String.")) return null;
        const tail = path["String.".len..];
        if (std.mem.eql(u8, tail, "length")) return .{ .number = 1 };
        if (std.mem.eql(u8, tail, "name")) return .{ .string = try String.init("String") };
        const prefix_name = "prototype.";
        const is_prototype = std.mem.startsWith(u8, tail, prefix_name);
        const method_path = if (is_prototype) tail[prefix_name.len..] else tail;
        const dot = std.mem.indexOfScalar(u8, method_path, '.') orelse return null;
        const method_name = method_path[0..dot];
        const member = method_path[dot + 1 ..];
        if (!is_prototype) {
            if (!(std.mem.eql(u8, method_name, "fromCharCode") or std.mem.eql(u8, method_name, "fromCodePoint") or
                std.mem.eql(u8, method_name, "raw"))) return null;
            if (std.mem.eql(u8, member, "name")) return .{ .string = try String.init(method_name) };
            if (std.mem.eql(u8, member, "length")) return .{ .number = 1 };
            return null;
        }
        const method = std.meta.stringToEnum(StringMember, method_name) orelse return null;
        if (method == .length) return null;
        if (std.mem.eql(u8, member, "name")) return .{ .string = try String.init(@tagName(method.canonical())) };
        if (std.mem.eql(u8, member, "length")) return .{ .number = method.arity() };
        return null;
    }

    fn builtinMetadata(path: []const u8) Error!?Value {
        if (try stringMetadata(path)) |info| return info;
        if (std.mem.eql(u8, path, "Array.length") or std.mem.eql(u8, path, "Array.isArray.length"))
            return .{ .number = 1 };
        if (std.mem.eql(u8, path, "Array.of.length")) return .{ .number = 0 };
        if (std.mem.eql(u8, path, "Array.from.length")) return .{ .number = 1 };
        if (std.mem.eql(u8, path, "Array.from.name")) return .{ .string = try String.init("from") };
        const numeric_prefix = "Number.prototype.";
        if (std.mem.startsWith(u8, path, numeric_prefix)) {
            const tail = path[numeric_prefix.len..];
            const dot = std.mem.indexOfScalar(u8, tail, '.') orelse return null;
            const name = std.meta.stringToEnum(number_decimal.Mode, tail[0..dot]) orelse return null;
            const member = tail[dot + 1 ..];
            if (std.mem.eql(u8, member, "name")) return .{ .string = try String.init(@tagName(name)) };
            if (std.mem.eql(u8, member, "length")) return .{ .number = 1 };
            return null;
        }
        if (std.mem.eql(u8, path, "Math.sumPrecise.length")) return .{ .number = 1 };
        if (std.mem.eql(u8, path, "Math.sumPrecise.name")) return .{ .string = try String.init("sumPrecise") };
        if (std.mem.lastIndexOfScalar(u8, path, '.')) |last| {
            const intrinsic = path[0..last];
            const member = path[last + 1 ..];
            if (std.meta.stringToEnum(Builtin, intrinsic)) |op| {
                if (std.mem.startsWith(u8, intrinsic, "Math.") or std.mem.startsWith(u8, intrinsic, "Number.") or
                    op == .Number or op == .parseFloat or op == .parseInt or op == .isNaN or op == .isFinite)
                {
                    if (std.mem.eql(u8, member, "name")) {
                        const leaf_start = if (std.mem.indexOfScalar(u8, intrinsic, '.')) |first| first + 1 else 0;
                        return .{ .string = try String.init(intrinsic[leaf_start..]) };
                    }
                    if (std.mem.eql(u8, member, "length")) return .{ .number = switch (op) {
                        .@"Math.pow", .@"Math.imul", .@"Math.atan2", .@"Math.max", .@"Math.min", .parseInt, .@"Number.parseInt" => 2,
                        else => 1,
                    } };
                }
            }
        }
        if (std.mem.eql(u8, path, "Number.prototype.toString.length")) return .{ .number = 1 };
        if (std.mem.eql(u8, path, "Number.prototype.valueOf.length")) return .{ .number = 0 };
        if (std.mem.eql(u8, path, "Number.prototype.toString.name")) return .{ .string = try String.init("toString") };
        if (std.mem.eql(u8, path, "Number.prototype.valueOf.name")) return .{ .string = try String.init("valueOf") };
        const prefix_name = "Array.prototype.";
        if (!std.mem.startsWith(u8, path, prefix_name)) return null;
        const tail = path[prefix_name.len..];
        const dot = std.mem.indexOfScalar(u8, tail, '.') orelse return null;
        const method = std.meta.stringToEnum(ArrayMember, tail[0..dot]) orelse return null;
        const member = tail[dot + 1 ..];
        if (std.mem.eql(u8, member, "name")) return .{ .string = try String.init(@tagName(method)) };
        if (!std.mem.eql(u8, member, "length")) return null;
        return .{ .number = switch (method) {
            .pop, .shift, .reverse, .toString, .toReversed, .flat => 0,
            .slice, .copyWithin, .splice, .toSpliced, .with => 2,
            else => 1,
        } };
    }

    fn staticMemberLookahead(self: *const Parser) Error!?[]const u8 {
        if (self.tok.kind != .dot) return null;
        var look = self.tokens;
        const member = try look.next();
        return if (identifierName(member)) member.bytes else null;
    }

    fn prototypeMemberLookahead(self: *const Parser) Error!?[]const u8 {
        if (self.tok.kind != .dot) return null;
        var look = self.tokens;
        const prototype = try look.next();
        if (prototype.kind != .name or !std.mem.eql(u8, prototype.bytes, "prototype")) return null;
        if ((try look.next()).kind != .dot) return null;
        const token = try look.next();
        return if (identifierName(token)) token.bytes else null;
    }

    fn stringPrototypeMember(self: *Parser, initial: []const u8) Error!?StringMember {
        if (self.findBinding(initial) != null or self.declarations.findFunction(initial) != null or
            !std.mem.eql(u8, initial, "String")) return null;
        const member = (try self.prototypeMemberLookahead()) orelse return null;
        const method = std.meta.stringToEnum(StringMember, member) orelse return null;
        if (method == .length) return null;
        for (0..4) |_| _ = try self.advance();
        return method;
    }

    const PrimitivePrototypeMember = struct { callable: Value, receiver: Value };

    fn primitivePrototypeMember(self: *Parser, initial: []const u8) Error!?PrimitivePrototypeMember {
        if (self.findBinding(initial) != null or self.declarations.findFunction(initial) != null) return null;
        const is_number = std.mem.eql(u8, initial, "Number");
        if (!is_number and !std.mem.eql(u8, initial, "Boolean")) return null;
        const member = (try self.prototypeMemberLookahead()) orelse return null;
        const receiver: Value = if (is_number) .{ .number = 0 } else .{ .boolean = false };
        const ref = primitiveCallable(is_number, member) orelse return null;
        for (0..4) |_| _ = try self.advance();
        return .{ .callable = .{ .callable = ref }, .receiver = receiver };
    }

    fn primitiveCallable(is_number: bool, member: []const u8) ?CallableRef {
        if (std.mem.eql(u8, member, "valueOf"))
            return CallableRef.method(BoxedValueOf, if (is_number) .Number else .Boolean, CallableRef.boxed_value_native_base);
        if (is_number)
            return CallableRef.method(NumberMember, std.meta.stringToEnum(NumberMember, member) orelse return null, CallableRef.number_native_base);
        if (std.mem.eql(u8, member, "toString")) return .{ .index = CallableRef.boolean_native_base, .epoch = 0 };
        return null;
    }

    fn mathIntrinsic(self: *Parser, op: MathMember, args: []const Value) Error!Value {
        if (op == .random) return error.UnsupportedSyntax; // The deterministic VM grants no entropy source.
        var name: [max_name]u8 = undefined;
        const path = std.fmt.bufPrint(&name, "Math.{s}", .{@tagName(op)}) catch unreachable;
        return (try self.builtin(path, args)) orelse unreachable;
    }

    fn mathCallable(op: MathMember) Value {
        return .{ .callable = CallableRef.method(MathMember, op, CallableRef.math_native_base) };
    }

    fn mathNamespace(self: *Parser) Error!Value {
        if (self.state.math_namespace) |ref| return .{ .object = ref };
        const ref = try self.state.objects.create(.ordinary);
        // Order is observable in Object.getOwnPropertyNames. This member
        // inventory is the pinned Chromium/ES ordinary string-key surface.
        inline for (.{ "abs", "acos", "acosh", "asin", "asinh", "atan", "atanh", "atan2", "ceil", "cbrt", "expm1", "clz32", "cos", "cosh", "exp", "floor", "f16round", "fround", "hypot", "imul", "log", "log1p", "log2", "log10", "max", "min", "pow", "random", "round", "sign", "sin", "sinh", "sqrt", "sumPrecise", "tan", "tanh", "trunc" }) |name| {
            try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii(name), mathCallable(@field(MathMember, name)));
        }
        inline for (.{ "E", "LN10", "LN2", "LOG10E", "LOG2E", "PI", "SQRT1_2", "SQRT2" }) |name| {
            const constant = numberConstant("Math." ++ name).?;
            try self.applyOwnDescriptor(ref, try heap.Key.fromAscii(name), .{ .value = constant });
        }
        try self.defineObjectTag(ref, "Math");
        self.state.math_namespace = ref;
        return .{ .object = ref };
    }

    fn staticMember(initial: []const u8, name: []const u8) ?StaticBuiltin {
        var path: [max_name]u8 = undefined;
        const qualified = std.fmt.bufPrint(&path, "{s}.{s}", .{ initial, name }) catch return null;
        return std.meta.stringToEnum(StaticBuiltin, qualified);
    }

    fn globalStaticMember(name: []const u8) ?StaticBuiltin {
        if (std.mem.eql(u8, name, "parseInt")) return .@"Number.parseInt";
        if (std.mem.eql(u8, name, "parseFloat")) return .@"Number.parseFloat";
        if (std.mem.eql(u8, name, "isNaN")) return .isNaN;
        if (std.mem.eql(u8, name, "isFinite")) return .isFinite;
        return null;
    }

    fn staticCallable(op: StaticBuiltin) Value {
        return .{ .callable = CallableRef.method(StaticBuiltin, op, CallableRef.static_native_base) };
    }

    fn staticReference(self: *Parser, op: StaticBuiltin, active: bool) Error!Value {
        if (try self.eat(.lparen)) {
            var storage: [max_args]Value = undefined;
            const args = try self.callArgs(&storage, active);
            // Legacy direct-call fuel is unchanged; indirect function
            // dispatch has its own charge.
            const value = if (active) try self.staticCall(op, .undefined, args) else .undefined;
            return self.valuePostfix(value, active);
        }
        return self.valuePostfix(staticCallable(op), active);
    }

    fn staticCall(self: *Parser, op: StaticBuiltin, receiver: Value, args: []const Value) Error!Value {
        // Known function shapes stay visible, but these operations need
        // Symbol keys or asynchronous iteration, neither of which is admitted.
        if (op == .@"Array.fromAsync") return error.UnsupportedSyntax;
        if (op == .@"Array.of" and receiver == .callable and nativeObjectOrArray(receiver.callable) != .Array)
            return self.arrayOfConstruct(receiver.callable, args);
        if (op == .@"Array.from" and receiver == .callable and nativeObjectOrArray(receiver.callable) != .Array) {
            return self.arrayFrom(if (args.len > 0) args[0] else .undefined, if (args.len > 1) args[1] else .undefined, if (args.len > 2) args[2] else .undefined, receiver.callable);
        }
        return (try self.builtin(@tagName(op), args)) orelse unreachable;
    }

    fn ordinaryConstructibleOrNone(self: *Parser, ctor: CallableRef) Error!?CallableRef {
        var target = ctor;
        for (0..max_call_depth) |_| {
            if (!isBoundFunction(target)) break;
            try self.charge(true);
            target = (try self.boundFunction(target)).target;
        } else return error.DepthLimit;
        if (target.methodAs(StaticBuiltin, CallableRef.static_native_base) == .String) return error.UnsupportedSyntax;
        if (nonConstructibleIntrinsic(target)) return null;
        if (target.epoch != 0 and !isClassCallable(target)) {
            const function = (try self.getClosure(target)).function;
            if (function.arrow or function.method) return null;
        }
        return ctor;
    }

    noinline fn arrayOfConstruct(self: *Parser, ctor: CallableRef, args: []const Value) Error!Value {
        if (try self.ordinaryConstructibleOrNone(ctor) == null) return self.makeArray(args, false);
        const result = try self.constructArrayDestination(ctor, &.{.{ .number = @floatFromInt(args.len) }});
        for (args, 0..) |arg, index| {
            try self.defineArrayDestination(result, @intCast(index), arg);
        }
        try self.setArrayDestinationLength(result, @intCast(args.len));
        return .{ .object = result.ref };
    }

    fn materializedStaticOwner(self: *const Parser, initial: []const u8) ?heap.Ref {
        if (std.mem.eql(u8, initial, "Object")) return self.state.object_functions[@backingInt(ObjectIntrinsic.Object)];
        if (std.mem.eql(u8, initial, "Array")) return self.state.object_functions[@backingInt(ObjectIntrinsic.Array)];
        if (std.mem.eql(u8, initial, "JSON")) return self.state.json_namespace;
        return null;
    }

    fn virtualConstructorProperty(self: *const Parser, ref: CallableRef, key: heap.Key) bool {
        if (ref.errorClass()) |class|
            return key == .name and self.state.error_functions[@backingInt(class)] == null and
                (key.isLength() or std.mem.eql(u8, key.name.slice(), "name"));
        const ctor = ref.methodAs(ObjectIntrinsic, CallableRef.object_native_base) orelse return false;
        if (ctor != .Object and ctor != .Array) return false;
        return key == .name and self.state.object_functions[@backingInt(ctor)] == null and
            (key.isLength() or std.mem.eql(u8, key.name.slice(), "name") or std.mem.eql(u8, key.name.slice(), "prototype"));
    }

    fn constructorProperties(self: *Parser, ctor: ObjectIntrinsic) Error!heap.Ref {
        const slot = &self.state.object_functions[@backingInt(ctor)];
        if (slot.*) |owner| return owner;
        const owner = try self.nativeFunctionProperties(slot, @tagName(ctor), 1);
        const proto = try self.prototypeRoot(if (ctor == .Object) .ordinary else .array);
        try self.applyOwnDescriptor(owner, try heap.Key.fromAscii("prototype"), .{ .value = .{ .object = proto } });
        if (ctor == .Object) {
            // Ordinary string key order measured from the Chromium oracle.
            inline for (.{ "assign", "getOwnPropertyDescriptor", "getOwnPropertyDescriptors", "getOwnPropertyNames", "getOwnPropertySymbols", "hasOwn", "is", "preventExtensions", "seal", "create", "defineProperties", "defineProperty", "freeze", "getPrototypeOf", "setPrototypeOf", "isExtensible", "isFrozen", "isSealed", "keys", "entries", "fromEntries", "values", "groupBy" }) |name| {
                const op = @field(StaticBuiltin, "Object." ++ name);
                try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii(name), staticCallable(op));
            }
        } else {
            inline for (.{ "isArray", "from", "fromAsync", "of" }) |name| {
                const op = @field(StaticBuiltin, "Array." ++ name);
                try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii(name), staticCallable(op));
            }
            try self.applyOwnDescriptor(owner, .{ .symbol = @backingInt(SymbolName.species) }, .{
                .getter = intrinsicObject(.arraySpeciesGetter),
                .configurable = true,
            });
        }
        return owner;
    }

    fn jsonNamespace(self: *Parser) Error!Value {
        if (self.state.json_namespace) |owner| return .{ .object = owner };
        const owner = try self.state.objects.create(.ordinary);
        try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii("parse"), staticCallable(.@"JSON.parse"));
        try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii("stringify"), staticCallable(.@"JSON.stringify"));
        try self.defineObjectTag(owner, "JSON");
        self.state.json_namespace = owner;
        return .{ .object = owner };
    }

    const RegExpOp = regexp_vm.Operation;

    fn regexpCallable(op: RegExpOp) Value {
        return .{ .callable = CallableRef.method(RegExpOp, op, CallableRef.regexp_native_base) };
    }

    fn regexpBoundaryError(err: regexp_slot.Error) Error {
        return switch (err) {
            error.InvalidPattern => error.InvalidSyntax,
            error.UnsupportedPattern, error.UnsupportedFlags, error.UnsupportedSubject, error.PatternLimit, error.NestingLimit => error.UnsupportedSyntax,
            error.AlreadyInitialized, error.InvalidWrapperKind, error.MissingRegExpSlot, error.InvalidObjectRef => error.InvalidObjectRef,
            error.WorkLimit => error.WorkLimit,
            error.ObjectLimit => error.ObjectLimit,
            error.PropertyLimit => error.PropertyLimit,
            error.InvalidPropertyKey => error.InvalidPropertyKey,
            error.InvalidArrayLength => error.InvalidArrayLength,
            error.PropertyNotWritable => error.PropertyNotWritable,
            error.IncompatibleDescriptor => error.IncompatibleDescriptor,
            error.ObjectNotExtensible => error.ObjectNotExtensible,
            error.AccessorReadRequired => error.AccessorReadRequired,
        };
    }

    fn regexpLiteral(self: *Parser, tok: Token, active: bool) Error!Value {
        if (!self.regexp_syntax) return error.UnsupportedSyntax;
        const delimiter = std.mem.lastIndexOfScalar(u8, tok.bytes, '/') orelse return error.InvalidSyntax;
        if (delimiter == 0) return error.InvalidSyntax;
        const body = tok.bytes[1..delimiter];
        const flags = tok.bytes[delimiter + 1 ..];
        regexp_vm.flagsSupported(flags) catch |err| return switch (err) {
            error.InvalidFlags => error.InvalidSyntax,
            error.UnsupportedFlags => error.UnsupportedSyntax,
        };
        if (self.validating) {
            _ = regexp_ascii.compile(body, flags) catch |err| return regexpBoundaryError(err);
        }
        if (!active) return self.valuePostfix(.undefined, false);
        const value = try self.createRegExp(body, flags, false);
        return self.valuePostfix(value, true);
    }

    noinline fn regexpPrototype(self: *Parser) Error!heap.Ref {
        if (self.state.regexp_prototype) |owner| return owner;
        const objects = &self.state.objects;
        // Seed actual prototype values/getters, never recognize method names
        // on arbitrary heap objects. Preflight the stored getter descriptors.
        const getter_count = @typeInfo(RegExpOp).@"enum".field_names.len - 4;
        if (getter_count > heap.max_properties - objects.property_count) return error.PropertyLimit;
        const owner = try objects.create(.ordinary);
        try objects.seedIntrinsic(owner, try heap.Key.fromAscii("constructor"), regexpCallable(.ctor));
        inline for (@typeInfo(RegExpOp).@"enum".field_names) |field| {
            const op = @field(RegExpOp, field);
            if (op != .ctor) {
                const key = try heap.Key.fromAscii(field);
                if (op.isAccessor()) {
                    try self.applyOwnDescriptor(owner, key, .{ .getter = regexpCallable(op), .configurable = true });
                } else try objects.seedIntrinsic(owner, key, regexpCallable(op));
            }
        }
        self.state.regexp_prototype = owner;
        return owner;
    }

    fn regexpFunctionOwner(self: *Parser, op: RegExpOp) Error!heap.Ref {
        if (!self.regexp_syntax) return error.UnsupportedSyntax;
        const slot = &self.state.regexp_functions[@backingInt(op)];
        if (slot.*) |owner| return owner;
        if (op != .ctor) return self.nativeFunctionProperties(slot, op.name(), op.arity());
        const proto = try self.regexpPrototype();
        const owner = try self.nativeFunctionProperties(slot, op.name(), op.arity());
        try self.applyOwnDescriptor(owner, try heap.Key.fromAscii("prototype"), .{ .value = .{ .object = proto } });
        return owner;
    }

    fn createRegExp(self: *Parser, body: []const u8, flags: []const u8, dynamic: bool) Error!Value {
        if (!self.regexp_syntax) return error.UnsupportedSyntax;
        if (dynamic) regexp_vm.flagsSupported(flags) catch |err| return switch (err) {
            error.InvalidFlags => self.raiseNative(.SyntaxError),
            error.UnsupportedFlags => error.UnsupportedSyntax,
        };
        const prepared = RegExpSlots.prepare(body, flags, &self.budget) catch |err| {
            if (dynamic and err == error.InvalidPattern) return self.raiseNative(.SyntaxError);
            return regexpBoundaryError(err);
        };
        const objects = &self.state.objects;
        const fresh_prototype = self.state.regexp_prototype == null;
        const objects_needed: usize = if (fresh_prototype) 2 else 1;
        const property_count: usize = 1 + (if (fresh_prototype) @typeInfo(RegExpOp).@"enum".field_names.len - 4 else 0);
        if (objects_needed > heap.max_objects - objects.object_count) return error.ObjectLimit;
        if (property_count > heap.max_properties - objects.property_count) return error.PropertyLimit;
        if (objects_needed + property_count > self.budget) return error.WorkLimit;
        self.budget -= objects_needed + property_count;
        const prototype = try self.regexpPrototype();
        const ref = try objects.create(.ordinary);
        try objects.setPrototype(ref, .{ .object = prototype });
        try self.applyOwnDescriptor(ref, try heap.Key.fromAscii("lastIndex"), .{
            .value = .{ .number = 0 },
            .writable = true,
        });
        self.state.regexp_slots.installPrepared(objects, ref, &prepared) catch |err| return regexpBoundaryError(err);
        return .{ .object = ref };
    }

    fn regexpBrand(self: *Parser, value: Value) Error!bool {
        if (!self.regexp_syntax or value != .object or self.state.regexp_prototype == null) return false;
        return self.state.regexp_slots.contains(&self.state.objects, value.object) catch |err| return regexpBoundaryError(err);
    }

    fn requireRegExp(self: *Parser, value: Value) Error!heap.Ref {
        if (!try self.regexpBrand(value)) return self.raiseNativeException(.TypeError);
        return value.object;
    }

    // Ordinary Get using the existing property graph, including getters and
    // dynamic callable owners. No property or receiver name can skip hooks.
    fn regexpGet(self: *Parser, receiver: Value, name: []const u8) Error!Value {
        const key = try heap.Key.fromAscii(name);
        return switch (receiver) {
            .object => |object| self.propertyGet(.{ .object = object, .key = key }),
            .callable => |callable| self.ordinaryCallableMember(callable, key, false),
            else => self.raiseNative(.TypeError),
        };
    }

    fn regexpString(self: *Parser, value: Value) Error!String {
        return self.stringArgument(value) catch |err| switch (err) {
            error.SymbolTypeError => self.raiseNativeException(.TypeError),
            else => err,
        };
    }

    fn regexpSetLastIndex(self: *Parser, ref: heap.Ref, key: heap.Key, index: usize) Error!void {
        // A brand-checked RegExp starts with a nonconfigurable own data
        // property. It cannot become an accessor or be removed, but user
        // code may revoke writability, even during lastIndex coercion.
        // RegExpBuiltinExec's Set throws in both strict and sloppy callers.
        try self.charge(true);
        self.putOwn(ref, key, .{ .number = @floatFromInt(index) }) catch |err| switch (err) {
            error.PropertyNotWritable => return self.raiseNativeException(.TypeError),
            else => return err,
        };
    }

    noinline fn regexpBuiltinExec(self: *Parser, ref: heap.Ref, subject: *const String) Error!Value {
        const key = try heap.Key.fromAscii("lastIndex");
        const last = try self.propertyGet(.{ .object = ref, .key = key });
        const integer = self.arrayInteger(last) catch |err| switch (err) {
            error.SymbolTypeError => return self.raiseNativeException(.TypeError),
            else => return err,
        };
        const cursor = array_like_index.length(integer);
        // Resolve the record only after observable conversion. Never borrow
        // an object/heap pointer across valueOf or @@toPrimitive reentry.
        const original = self.state.regexp_slots.original(&self.state.objects, ref) catch |err|
            return regexpBoundaryError(err);
        const stateful = original.flags.global or original.flags.sticky;
        const raw = subject.slice();
        const search: regexp_ascii.Search = .{
            .start = if (!stateful) 0 else if (cursor > raw.len) raw.len + 1 else @intCast(cursor),
            .anchored = original.flags.sticky,
        };
        const matched = self.state.regexp_slots.findMatch(&self.state.objects, ref, raw, search, &self.budget) catch |err|
            return regexpBoundaryError(err);
        if (stateful) try self.regexpSetLastIndex(ref, key, if (matched) |m| m.overall.end else 0);
        const result = matched orelse return .null;
        return regexp_vm.ResultArray(Value, String, Error).create(&self.state.objects, subject, &result, original.flags.has_indices, &self.budget);
    }

    fn isRegExpReceiverObject(value: Value) bool {
        return value == .object or value == .callable;
    }

    noinline fn regexpInvoke(self: *Parser, op: RegExpOp, receiver: Value, args: []const Value) Error!Value {
        if (!self.regexp_syntax) return error.UnsupportedSyntax;
        if (!self.native_dispatch_depth.enter()) return self.raiseNative(.RangeError);
        defer self.native_dispatch_depth.leave();
        const first: Value = if (args.len > 0) args[0] else .undefined;
        switch (op) {
            .ctor => {
                // First independent constructor scope: strings or undefined
                // only; RegExp cloning, object protocol and subclassing are out.
                const flags: Value = if (args.len > 1) args[1] else .undefined;
                if ((first != .undefined and first != .string) or
                    (flags != .undefined and flags != .string)) return error.UnsupportedSyntax;
                return self.createRegExp(if (first == .string) first.string.slice() else "", if (flags == .string) flags.string.slice() else "", true);
            },
            .exec => {
                const ref = try self.requireRegExp(receiver);
                const subject = try self.regexpString(first);
                return self.regexpBuiltinExec(ref, &subject);
            },
            .@"test" => {
                if (!isRegExpReceiverObject(receiver)) return self.raiseNative(.TypeError);
                const subject = try self.regexpString(first);
                const exec = try self.regexpGet(receiver, "exec");
                const result = if (exec == .callable)
                    try self.callFunction(exec.callable, &.{.{ .string = subject }}, receiver)
                else
                    try self.regexpBuiltinExec(try self.requireRegExp(receiver), &subject);
                // Never substitute a Boolean matcher for the default exec.
                // It allocates a real Array and shares ordinary call effects.
                if (result == .null) return .{ .boolean = false };
                if (!isRegExpReceiverObject(result)) return self.raiseNative(.TypeError);
                return .{ .boolean = true };
            },
            .flags => {
                if (!isRegExpReceiverObject(receiver)) return self.raiseNative(.TypeError);
                var out: String = .{};
                for ([_]RegExpOp{ .hasIndices, .global, .ignoreCase, .multiline, .dotAll, .unicode, .unicodeSets, .sticky }, "dgimsuvy") |flag, letter| {
                    if ((try self.regexpGet(receiver, @tagName(flag))).truthy()) try out.append(&.{letter});
                }
                return .{ .string = out };
            },
            .toString => {
                if (!isRegExpReceiverObject(receiver)) return self.raiseNative(.TypeError);
                const source = try self.regexpString(try self.regexpGet(receiver, "source"));
                const flags = try self.regexpString(try self.regexpGet(receiver, "flags"));
                var text = try String.init("/");
                try text.append(source.slice());
                try text.append("/");
                try text.append(flags.slice());
                return .{ .string = text };
            },
            .source, .hasIndices, .global, .ignoreCase, .multiline, .dotAll, .unicode, .unicodeSets, .sticky => {
                const prototype = self.state.regexp_prototype;
                if (receiver == .object and prototype != null and receiver.object.identity(prototype.?)) {
                    if (op == .source) return .{ .string = try String.init("(?:)") };
                    return .undefined;
                }
                const ref = try self.requireRegExp(receiver);
                const original = self.state.regexp_slots.original(&self.state.objects, ref) catch |err|
                    return regexpBoundaryError(err);
                return switch (op) {
                    .source => .{ .string = try String.init(if (original.len == 0) "(?:)" else original.body()) },
                    .hasIndices => .{ .boolean = original.flags.has_indices },
                    .global => .{ .boolean = original.flags.global },
                    .ignoreCase => .{ .boolean = original.flags.ignore_case },
                    .multiline => .{ .boolean = original.flags.multiline },
                    .sticky => .{ .boolean = original.flags.sticky },
                    else => .{ .boolean = false },
                };
            },
        }
    }

    fn dateCallable(op: date_time.Operation) Value {
        return .{ .callable = CallableRef.method(date_time.Operation, op, CallableRef.date_native_base) };
    }

    fn datePrototype(self: *Parser) Error!heap.Ref {
        if (self.state.date_prototype) |known| return known;
        // An ordinary object with no DateValue slot: calling a Date method
        // on this prototype, or on Object.create(prototype), is a TypeError.
        const ref = try self.state.objects.create(.ordinary);
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("constructor"), dateCallable(.Date));
        inline for (@typeInfo(date_time.Operation).@"enum".field_names) |name| {
            const op = @field(date_time.Operation, name);
            if (op != .Date and op != .UTC and op != .parse and op != .toPrimitive)
                try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii(name), dateCallable(op));
        }
        try self.applyOwnDescriptor(ref, .{ .symbol = @backingInt(SymbolName.toPrimitive) }, .{
            .value = dateCallable(.toPrimitive),
            .configurable = true,
        });
        self.state.date_prototype = ref;
        return ref;
    }

    fn dateFunctionOwner(self: *Parser, op: date_time.Operation) Error!heap.Ref {
        const slot = &self.state.date_functions[@backingInt(op)];
        if (slot.*) |known| return known;
        const owner = try self.nativeFunctionProperties(slot, if (op == .toPrimitive) "[Symbol.toPrimitive]" else @tagName(op), op.length());
        if (op == .Date) {
            try self.applyOwnDescriptor(owner, try heap.Key.fromAscii("prototype"), .{ .value = .{ .object = try self.datePrototype() } });
            try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii("parse"), dateCallable(.parse));
            try self.state.objects.seedIntrinsic(owner, try heap.Key.fromAscii("UTC"), dateCallable(.UTC));
        }
        return owner;
    }

    fn constructDate(self: *Parser, target: CallableRef, args: []const Value, new_target: CallableRef) Error!Value {
        // Zero arguments need an authorized clock. Multiple components use
        // local time, not UTC. Strings share the deterministic parse path.
        if (args.len != 1) return error.UnsupportedSyntax;
        const explicit = args[0];
        const time = blk: {
            if (explicit == .object) {
                if (try self.state.objects.dateValue(explicit.object)) |branded| break :blk branded;
            }
            const primitive = if (explicit == .object)
                (try self.symbolPrimitiveOverride(explicit, "default")) orelse
                    try self.ordinaryPrimitiveWithoutSymbol(explicit, .number)
            else
                explicit;
            if (primitive == .string) break :blk try parseDateString(primitive.string);
            if (primitive == .callable) return error.UnsupportedSyntax;
            if (primitive == .bigint) return self.raiseNative(.TypeError);
            break :blk date_time.Time.clip(try toNumber(primitive));
        };
        const parent = try self.explicitConstructionPrototype(target, new_target);
        const ref = try self.state.objects.createDate(time);
        if (parent) |explicit_parent| try self.state.objects.setPrototype(ref, .{ .object = explicit_parent });
        return .{ .object = ref };
    }

    fn parseDateString(text: String) Error!date_time.Time {
        return switch (date_iso.parse(text.slice())) {
            .utc_epoch_ms => |ms| .{ .epoch_ms = ms },
            .invalid_iso => .invalid,
            .held_local_time, .held_other_form => error.UnsupportedSyntax,
        };
    }

    fn dateCall(self: *Parser, op: date_time.Operation, receiver: Value, args: []const Value) Error!Value {
        if (op == .Date) return error.UnsupportedSyntax; // Ordinary Date() uses the clock.
        if (op == .parse) {
            const first: Value = if (args.len == 0) .undefined else args[0];
            return .{ .number = (try parseDateString(try self.stringArgument(first))).number() };
        }
        if (op == .UTC) {
            var fields: date_time.Inputs = .{};
            for (args[0..@min(args.len, 7)], 0..) |arg, index|
                fields.set(@fromBackingInt(@intCast(index)), try self.ordinaryNumber(arg));
            return .{ .number = date_time.utc(fields, true).number() };
        }
        const first: Value = if (args.len != 0) args[0] else .undefined;
        if (op == .toPrimitive) {
            if (receiver != .object and receiver != .callable) return self.raiseNative(.TypeError);
            if (receiver == .callable) return error.UnsupportedSyntax;
            if (first != .string) return self.raiseNative(.TypeError);
            const hint = first.string.slice();
            if (std.mem.eql(u8, hint, "number")) return self.ordinaryPrimitiveWithoutSymbol(receiver, .number);
            if (std.mem.eql(u8, hint, "string") or std.mem.eql(u8, hint, "default"))
                return self.ordinaryPrimitiveWithoutSymbol(receiver, .string);
            return self.raiseNative(.TypeError);
        }
        if (receiver != .object) return self.raiseNative(.TypeError);
        const handle = receiver.object;
        const before = (try self.state.objects.dateValue(handle)) orelse return self.raiseNative(.TypeError);
        if (op == .getTime or op == .valueOf) return .{ .number = before.number() };
        if (op == .toString) {
            if (before == .invalid) return .{ .string = try String.init("Invalid Date") };
            // Never answer an ambient/local-time method with UTC text or
            // accidentally inherit Object.prototype.toString.
            return error.UnsupportedSyntax;
        }
        if (op == .setTime) {
            const time = date_time.Time.clip(try self.ordinaryNumber(first));
            try self.state.objects.setDateValue(handle, time);
            return .{ .number = time.number() };
        }
        if (op == .toISOString) {
            var buffer: [27]u8 = undefined;
            const text = date_time.iso(before, &buffer) orelse return self.raiseNative(.RangeError);
            return .{ .string = try String.init(text) };
        }
        if (op.setterFields()) |names| {
            // Read the old slot before any observable argument conversion.
            // A conversion can call another setter on this same Date.
            var numbers: [4]f64 = undefined;
            const count = @min(names.len, @max(args.len, 1));
            for (numbers[0..count], 0..) |*out, i|
                out.* = try self.ordinaryNumber(if (i < args.len) args[i] else .undefined);
            const milliseconds = switch (before) {
                .epoch_ms => |n| n,
                .invalid => if (op == .setUTCFullYear) 0 else return .{ .number = std.math.nan(f64) },
            };
            var fields = date_time.split(milliseconds).input();
            for (names[0..count], numbers[0..count]) |field, value| fields.set(field, value);
            const time = date_time.utc(fields, false);
            try self.state.objects.setDateValue(handle, time);
            return .{ .number = time.number() };
        }
        const milliseconds = switch (before) {
            .epoch_ms => |n| n,
            .invalid => return .{ .number = std.math.nan(f64) },
        };
        const fields = date_time.split(milliseconds);
        const result: i64 = switch (op) {
            .getUTCDate => fields.date,
            .getUTCDay => fields.weekday,
            .getUTCFullYear => fields.year,
            .getUTCHours => fields.hours,
            .getUTCMilliseconds => fields.milliseconds,
            .getUTCMinutes => fields.minutes,
            .getUTCMonth => fields.month,
            .getUTCSeconds => fields.seconds,
            else => unreachable,
        };
        return .{ .number = @floatFromInt(result) };
    }

    fn numberIntrinsic(self: *Parser, method: NumberMember, receiver: Value, args: []const Value) Error!Value {
        if (method == .toString) return self.primitiveBoxMethod(.Number, receiver, .toString, args);
        if (method == .toLocaleString) {
            // Own native identity/brand is observable even though the
            // Intl number formatter has not been admitted to this VM.
            const brand = if (receiver == .object) try self.state.objects.boxedPrimitive(receiver.object) else receiver;
            if (brand == null or brand.? != .number) return self.raiseNative(.TypeError);
            return error.UnsupportedSyntax;
        }
        return self.numberDecimalMethod(receiver, switch (method) {
            .toFixed => .toFixed,
            .toExponential => .toExponential,
            .toPrecision => .toPrecision,
            .toString, .toLocaleString => unreachable,
        }, args);
    }

    fn nativeConstructorMember(self: *Parser, initial: []const u8, active: bool) Error!?Value {
        if (active and self.tok.kind == .dot) {
            if (self.findBinding(initial)) |i| {
                const base = try self.bindingValue(i);
                if (base == .object) if (self.state.collections[base.object.slot]) |col| {
                    if (col.brand.weak()) {
                        const key = try self.nextPropertyKey(true);
                        return try self.propertyGet(.{ .object = base.object, .key = key });
                    }
                };
                if (base == .symbol) {
                    const key = try self.nextPropertyKey(true);
                    const proto = try self.symbolPrototype();
                    return try self.propertyGet(.{ .object = proto, .key = key, .primitive_receiver = base });
                }
            }
        }
        if (self.findBinding(initial) != null or self.declarations.findFunction(initial) != null) return null;
        if (!self.parser_dom_syntax and std.mem.eql(u8, initial, "BigInt")) return bigIntCallable(.ctor);
        if (std.mem.eql(u8, initial, "Symbol") and self.tok.kind == .dot) {
            const first = try self.nextPropertyKey(active);
            if (!active) {
                if (self.tok.kind == .dot) _ = try self.nextPropertyKey(false);
                return .undefined;
            }
            const owner = try self.symbolProperties(.Symbol);
            const first_value = try self.propertyGet(.{ .object = owner, .key = first });
            if (self.tok.kind == .dot and first_value == .object) {
                const key = try self.nextPropertyKey(true);
                return try self.propertyGet(.{ .object = first_value.object, .key = key });
            }
            return first_value;
        }
        if (weakCollectionKind(initial)) |kind| {
            const member = (try self.prototypeMemberLookahead()) orelse return null;
            for (0..4) |_| _ = try self.advance();
            if (!active) return .undefined;
            return try self.propertyGet(.{ .object = try self.collectionPrototype(kind), .key = try heap.Key.fromAscii(member) });
        }
        if (globalStaticMember(initial)) |op| return staticCallable(op);
        if (try self.staticMemberLookahead()) |member| {
            if (staticMember(initial, member)) |op| {
                for (0..2) |_| _ = try self.advance();
                if (active) if (self.materializedStaticOwner(initial)) |owner| {
                    return try self.propertyGet(.{ .object = owner, .key = try heap.Key.fromAscii(member) });
                };
                return staticCallable(op);
            }
        }
        if (std.mem.eql(u8, initial, "Object")) {
            const member = (try self.prototypeMemberLookahead()) orelse return null;
            const op = std.meta.stringToEnum(ObjectIntrinsic, member) orelse return null;
            if (op == .Object or op == .Array) return null;
            for (0..4) |_| _ = try self.advance();
            if (!active) return intrinsicObject(op);
            const proto = try self.prototypeRoot(.ordinary);
            return try self.propertyGet(.{ .object = proto, .key = try heap.Key.fromAscii(member) });
        }
        if (std.mem.eql(u8, initial, "Math")) {
            const member = (try self.staticMemberLookahead()) orelse return null;
            const op = std.meta.stringToEnum(MathMember, member) orelse return null;
            for (0..2) |_| _ = try self.advance();
            if (active) if (self.state.math_namespace) |ref| {
                return try self.propertyGet(.{ .object = ref, .key = try heap.Key.fromAscii(member) });
            };
            return mathCallable(op);
        }
        if (std.mem.eql(u8, initial, "Array")) {
            const member = (try self.prototypeMemberLookahead()) orelse return null;
            const op = std.meta.stringToEnum(ArrayMember, member) orelse return null;
            for (0..4) |_| _ = try self.advance();
            if (!active) return intrinsicArray(op);
            const proto = try self.prototypeRoot(.array);
            return try self.propertyGet(.{ .object = proto, .key = try heap.Key.fromAscii(member) });
        }
        if (try self.stringPrototypeMember(initial)) |method| return intrinsicString(method);
        if (try self.primitivePrototypeMember(initial)) |member| return member.callable;
        return null;
    }

    fn reference(self: *Parser, initial: []const u8, active: bool) Error!Value {
        self.noteArgumentsReference(initial);
        if (active and self.implicitArgumentsName(initial))
            return self.argumentsProperty();
        if (active) {
            if (self.findBinding(initial)) |i| return self.valuePostfix(try self.bindingValue(i), true);
            if (self.declarations.findFunction(initial)) |func| {
                const ref = try self.closure(func, true);
                return self.valuePostfix(.{ .callable = ref }, true);
            }
        }
        return self.globalReference(initial, active);
    }

    noinline fn globalReference(self: *Parser, initial: []const u8, active: bool) Error!Value {
        if (active) {
            if (std.meta.stringToEnum(uri.Operation, initial)) |operation|
                return self.valuePostfix(.{ .callable = CallableRef.method(uri.Operation, operation, CallableRef.uri_native_base) }, true);
            if (std.mem.eql(u8, initial, "Symbol"))
                return self.valuePostfix(symbolIntrinsic(.Symbol), true);
            if (std.mem.eql(u8, initial, "Reflect"))
                return self.valuePostfix(try self.reflectNamespace(), true);
            if (!self.parser_dom_syntax and std.mem.eql(u8, initial, "BigInt"))
                return self.valuePostfix(bigIntCallable(.ctor), true);
            if (std.meta.stringToEnum(CollectionKind, initial)) |kind|
                return self.valuePostfix(collectionIntrinsic(kind.constructor()), true);
            if (std.mem.eql(u8, initial, "Function") and !self.parser_dom_syntax)
                return self.valuePostfix(FunctionOp.callable(.ctor), true);
            if (std.mem.eql(u8, initial, "Iterator")) return self.valuePostfix(iteratorCallable(.ctor), true);
            if (std.mem.eql(u8, initial, "DisposableStack")) return self.valuePostfix(disposalCallable(.ctor), true);
            if (byteGlobal(initial)) |op| return self.valuePostfix(op.callable(), true);
            if (std.mem.eql(u8, initial, "Date")) return self.valuePostfix(dateCallable(.Date), true);
            if (self.regexp_syntax and std.mem.eql(u8, initial, "RegExp"))
                return self.valuePostfix(regexpCallable(.ctor), true);
            const ctor: ?ObjectIntrinsic = if (std.mem.eql(u8, initial, "Object")) .Object else if (std.mem.eql(u8, initial, "Array")) .Array else null;
            if (ctor) |native| {
                var look = self.tokens;
                const optional_member = if (self.tok.kind == .dot) (try look.next()).bytes else "";
                if (self.tok.kind != .dot or std.mem.eql(u8, optional_member, "prototype") or
                    std.mem.eql(u8, optional_member, "length") or std.mem.eql(u8, optional_member, "name") or
                    std.mem.eql(u8, optional_member, "call") or std.mem.eql(u8, optional_member, "apply") or
                    self.state.object_functions[@backingInt(native)] != null)
                    return self.valuePostfix(intrinsicObject(native), true);
            }
            if (std.meta.stringToEnum(heap.ErrorClass, initial)) |class| {
                if (class == .Test262Error and !self.hasTest262Errors()) return error.MissingBinding;
                return self.valuePostfix(.{ .callable = CallableRef.errorConstructor(class) }, true);
            }
            if (self.tok.kind == .optional_dot) {
                if (boxedConstructor(initial)) |kind| {
                    const op: StaticBuiltin = switch (kind) {
                        .String => .String,
                        .Number => .Number,
                        .Boolean => .Boolean,
                        .Object => unreachable,
                    };
                    return self.valuePostfix(staticCallable(op), true);
                }
                if (numberConstant(initial)) |constant| return self.valuePostfix(constant, true);
                if (globalStaticMember(initial) == null and !std.mem.eql(u8, initial, "Math") and
                    !std.mem.eql(u8, initial, "JSON")) return self.raiseNative(.ReferenceError);
            }
            if (!self.parser_dom_syntax and std.mem.eql(u8, initial, "String")) {
                if (try self.staticMemberLookahead()) |member| {
                    if (std.mem.eql(u8, member, "prototype"))
                        return self.valuePostfix(staticCallable(.String), true);
                }
            }
            if (!self.parser_dom_syntax and (std.mem.eql(u8, initial, "Number") or std.mem.eql(u8, initial, "Boolean"))) {
                const op: StaticBuiltin = if (std.mem.eql(u8, initial, "Number")) .Number else .Boolean;
                // Preserve the direct invocation and numeric-constant fast
                // paths. All other first-class reads share callable identity.
                if (self.tok.kind != .dot and self.tok.kind != .lparen)
                    return self.valuePostfix(staticCallable(op), true);
                if (try self.staticMemberLookahead()) |member| {
                    if (self.state.static_functions[@backingInt(op)] != null or op == .Boolean or
                        (staticMember(initial, member) == null and !wrapper_intrinsics.numberConstantName(member)))
                        return self.valuePostfix(staticCallable(op), true);
                }
            }
            if (self.tok.kind == .lbracket and !std.mem.eql(u8, initial, "JSON") and !std.mem.eql(u8, initial, "Math"))
                return error.MissingBinding;
        }
        if (std.mem.eql(u8, initial, "JSON") and active and
            (self.state.json_namespace != null or self.tok.kind != .dot))
            return self.valuePostfix(try self.jsonNamespace(), true);
        if (try self.staticMemberLookahead()) |name| {
            if (staticMember(initial, name)) |op| {
                if (active) if (self.materializedStaticOwner(initial)) |owner|
                    return self.valuePostfix(
                        if (std.mem.eql(u8, initial, "JSON")) .{ .object = owner } else intrinsicObject(if (std.mem.eql(u8, initial, "Object")) .Object else .Array),
                        true,
                    );
                for (0..2) |_| _ = try self.advance();
                return self.staticReference(op, active);
            }
        }
        if (globalStaticMember(initial)) |op| return self.staticReference(op, active);
        if (std.mem.eql(u8, initial, "Math")) {
            if (active and (self.state.math_namespace != null or self.tok.kind != .dot))
                return self.valuePostfix(try self.mathNamespace(), true);
            if (try self.staticMemberLookahead()) |name| {
                if (std.meta.stringToEnum(MathMember, name)) |op| {
                    for (0..2) |_| _ = try self.advance();
                    if (try self.eat(.lparen)) {
                        // Keep the direct-call budget identical to the
                        // built-in path. Indirect callable dispatch has
                        // its own additional operation charge.
                        var arguments: [max_args]Value = undefined;
                        const args = try self.callArgs(&arguments, active);
                        const result = if (active) try self.mathIntrinsic(op, args) else .undefined;
                        return self.valuePostfix(result, active);
                    }
                    return self.valuePostfix(mathCallable(op), active);
                }
                // Keep known constants in the lazy path. Any other named
                // member belongs to the same ordinary object as bracket
                // access, so missing properties and inherited getters have
                // ordinary semantics rather than becoming a host path.
                var qualified: [16]u8 = undefined;
                const path = std.fmt.bufPrint(&qualified, "Math.{s}", .{name}) catch null;
                if (path) |full| {
                    if (numberConstant(full)) |value| {
                        for (0..2) |_| _ = try self.advance();
                        return self.valuePostfix(if (active) value else .undefined, active);
                    }
                }
                return self.valuePostfix(if (active) try self.mathNamespace() else .undefined, active);
            }
        }
        if (try self.primitivePrototypeMember(initial)) |member| {
            if (try self.eat(.lparen)) {
                var arguments: [max_args]Value = undefined;
                const args = try self.callArgs(&arguments, active);
                const result = if (active) try self.callFunction(member.callable.callable, args, member.receiver) else .undefined;
                return self.valuePostfix(result, active);
            }
            return self.valuePostfix(member.callable, active);
        }
        if (try self.stringPrototypeMember(initial)) |method| {
            if (try self.eat(.lparen)) {
                var arguments: [max_args]Value = undefined;
                const args = try self.callArgs(&arguments, active);
                const result = if (active)
                    try self.stringIntrinsic(method, .{ .object = try self.stringPrototype() }, args)
                else
                    .undefined;
                return self.valuePostfix(result, active);
            }
            return self.valuePostfix(intrinsicString(method), active);
        }
        if (active and std.mem.eql(u8, initial, "String") and self.findBinding(initial) == null and
            self.declarations.findFunction(initial) == null and self.tok.kind == .dot)
        {
            var look = self.tokens;
            const proto = try look.next();
            if (proto.kind == .name and std.mem.eql(u8, proto.bytes, "prototype"))
                return self.valuePostfix(staticCallable(.String), true);
        }
        var path_buf: [max_name]u8 = undefined;
        @memcpy(path_buf[0..initial.len], initial);
        var len = initial.len;
        while (try self.eat(.dot)) {
            const part = self.tok;
            if (part.bytes.len == 0 or std.ascii.isDigit(part.bytes[0])) return error.InvalidSyntax;
            for (part.bytes) |c| if (!nameContinue(c)) return error.InvalidSyntax;
            const suffix = (try self.advance()).bytes;
            if (suffix.len + 1 > path_buf.len - len) return error.NameLimit;
            path_buf[len] = '.';
            @memcpy(path_buf[len + 1 ..][0..suffix.len], suffix);
            len += suffix.len + 1;
        }
        if (!try self.eat(.lparen)) {
            if (!active) return self.valuePostfix(.undefined, false);
            const path = path_buf[0..len];
            if (try builtinMetadata(path)) |value| return self.valuePostfix(value, true);
            if (len != initial.len and numberConstant(path) == null) return error.UnsupportedSyntax;
            return numberConstant(path) orelse error.MissingBinding;
        }
        if (active and len == initial.len and std.mem.eql(u8, initial, "Test262Error") and
            self.findBinding(initial) == null and self.declarations.findFunction(initial) == null and
            !self.hasTest262Errors()) return error.MissingBinding;
        if (active and self.findBinding(initial) == null and self.declarations.findFunction(initial) == null and
            (std.mem.eql(u8, path_buf[0..len], "compareArray") or std.mem.eql(u8, path_buf[0..len], "assert.compareArray") or
                std.mem.eql(u8, path_buf[0..len], "assert.throws")))
        {
            const host = self.host orelse return error.HostRejected;
            if (host.fixture_heap_verdict == null) return error.HostRejected;
        }
        var args: [max_args]Value = undefined;
        const values = try self.callArgs(&args, active);
        if (!active) return self.valuePostfix(.undefined, false);
        const path = path_buf[0..len];
        if (try self.builtin(path, values)) |result| return self.valuePostfix(result, active);
        const host = self.host orelse return error.HostRejected;
        for (values) |value| {
            if (value == .object or value == .callable or value == .symbol) return error.HostRejected;
            if (value == .string and !std.unicode.utf8ValidateSlice(value.string.slice()) and
                !(host.inspect_js_code_units and host.call_with_view != null)) return error.HostRejected;
        }
        const result = if (host.call_with_view) |call|
            call(host.ctx, path, values, .{ .store = &self.state.bigints }) orelse return error.HostRejected
        else blk: {
            for (values) |value| if (value == .bigint) return error.HostRejected;
            const call = host.call orelse return error.HostRejected;
            break :blk call(host.ctx, path, values) orelse return error.HostRejected;
        };
        if (result == .bigint or result == .object or result == .callable or result == .symbol) return error.HostRejected;
        if (result == .string and (result.string.len > max_string or !std.unicode.utf8ValidateSlice(result.string.slice()))) return error.InvalidString;
        return self.valuePostfix(result, active);
    }
};

const StaticBuiltin = enum {
    String,
    Number,
    Boolean,
    @"Object.assign",
    @"Object.getOwnPropertyDescriptor",
    @"Object.getOwnPropertyDescriptors",
    @"Object.getOwnPropertyNames",
    @"Object.getOwnPropertySymbols",
    @"Object.is",
    @"Object.preventExtensions",
    @"Object.seal",
    @"Object.freeze",
    @"Object.isExtensible",
    @"Object.isFrozen",
    @"Object.isSealed",
    @"Object.keys",
    @"Object.entries",
    @"Object.values",
    @"Object.fromEntries",
    @"Object.groupBy",
    @"Object.defineProperty",
    @"Object.defineProperties",
    @"Object.create",
    @"Object.getPrototypeOf",
    @"Object.setPrototypeOf",
    @"Object.hasOwn",
    @"Array.isArray",
    @"Array.of",
    @"Array.from",
    @"Array.fromAsync",
    @"Number.isFinite",
    @"Number.isInteger",
    @"Number.isNaN",
    @"Number.isSafeInteger",
    @"Number.parseInt",
    @"Number.parseFloat",
    @"String.fromCharCode",
    @"String.fromCodePoint",
    @"String.raw",
    @"JSON.parse",
    @"JSON.stringify",
    isNaN,
    isFinite,

    fn name(op: StaticBuiltin) []const u8 {
        const path = @tagName(op);
        const index = std.mem.indexOfScalar(u8, path, '.') orelse return path;
        return path[index + 1 ..];
    }

    fn arity(op: StaticBuiltin) f64 {
        return switch (op) {
            .@"Array.of" => 0,
            .@"Object.defineProperty", .@"JSON.stringify" => 3,
            .@"Object.assign", .@"Object.getOwnPropertyDescriptor", .@"Object.is", .@"Object.groupBy", .@"Object.defineProperties", .@"Object.create", .@"Object.setPrototypeOf", .@"Object.hasOwn", .@"Number.parseInt", .@"JSON.parse" => 2,
            else => 1,
        };
    }
};

const MathMember = enum {
    abs,
    acos,
    acosh,
    asin,
    asinh,
    atan,
    atan2,
    atanh,
    cbrt,
    ceil,
    clz32,
    cos,
    cosh,
    exp,
    expm1,
    f16round,
    floor,
    fround,
    hypot,
    imul,
    log,
    log10,
    log1p,
    log2,
    max,
    min,
    pow,
    random,
    round,
    sign,
    sin,
    sinh,
    sqrt,
    sumPrecise,
    tan,
    tanh,
    trunc,

    fn arity(method: MathMember) f64 {
        return switch (method) {
            .random => 0,
            .atan2, .hypot, .imul, .max, .min, .pow => 2,
            else => 1,
        };
    }
};

const NumberMember = enum { toString, toFixed, toExponential, toPrecision, toLocaleString };

fn stringIndex(n: f64, len: usize, relative: bool) ?usize {
    const integer = if (std.math.isNan(n)) 0 else @trunc(n);
    const end: f64 = @floatFromInt(len);
    const offset = if (relative and integer < 0) end + integer else integer;
    if (offset < 0 or offset >= end) return null;
    return @intFromFloat(offset);
}

fn stringPosition(n: f64, len: usize, relative: bool, nan_at_end: bool) usize {
    if (std.math.isNan(n)) return if (nan_at_end) len else 0;
    const end: f64 = @floatFromInt(len);
    const integer = @trunc(n);
    const offset = if (relative and integer < 0) end + integer else integer;
    if (offset <= 0) return 0;
    if (offset >= end) return len;
    return @intFromFloat(offset);
}

// Bounded ECMAScript primitive conversions. No object coercion or arbitrary
// properties are consulted: this VM only represents primitive values.
const spaceWidth = number_text.spaceWidth;
const trimStart = number_text.trimStart;
const trimNumber = number_text.trimNumber;
const trimEnd = number_text.trimEnd;
const decimalPrefix = number_text.decimalPrefix;
const floatFromText = number_text.floatFromText;
const numberFromString = number_text.numberFromString;

fn toNumber(value: Value) Error!f64 {
    return switch (value) {
        .undefined => std.math.nan(f64),
        .null => 0,
        .boolean => |v| if (v) 1 else 0,
        .number => |v| v,
        .string => |s| numberFromString(s.slice()),
        .symbol => error.SymbolTypeError,
        .bigint, .object, .callable => unreachable,
    };
}

fn toString(value: Value) Error!String {
    switch (value) {
        .string => |s| return s,
        .undefined => return String.init("undefined"),
        .null => return String.init("null"),
        .bigint => return error.BigIntTypeError,
        .symbol => return error.SymbolTypeError,
        .object, .callable => return error.UnsupportedSyntax,
        .boolean => |v| return String.init(if (v) "true" else "false"),
        .number => |n| {
            if (std.math.isNan(n)) return String.init("NaN");
            if (std.math.isInf(n)) return String.init(if (n < 0) "-Infinity" else "Infinity");
            if (n == 0) return String.init("0");
            var buf: [max_string]u8 = undefined;
            if (@abs(n) >= 1e-6 and @abs(n) < 1e21)
                return String.init(std.fmt.bufPrint(&buf, "{d}", .{n}) catch return error.StringLimit);
            const sci = std.fmt.bufPrint(&buf, "{e}", .{n}) catch return error.StringLimit;
            const exp = std.mem.indexOfScalar(u8, sci, 'e') orelse return error.InvalidOperands;
            if (sci[exp + 1] == '-' or sci[exp + 1] == '+') return String.init(sci);
            var normalized = try String.init(sci[0 .. exp + 1]);
            try normalized.append("+");
            try normalized.append(sci[exp + 1 ..]);
            return normalized;
        },
    }
}

/// ECMAScript Number::toString decimal spelling for bounded host bindings.
pub fn formatDecimalNumber(value: f64) Error!String {
    return toString(.{ .number = value });
}

fn finiteNumberRadix(n: f64, radix: u8) Error!String {
    if (radix == 10 or !std.math.isFinite(n) or n == 0) return toString(.{ .number = n });
    // This bounded writer proves nondecimal integer formatting only.
    if (@trunc(n) != n or @abs(n) > 9007199254740991) return error.UnsupportedSyntax;
    var word: u64 = @intFromFloat(@abs(n));
    const digits = "0123456789abcdefghijklmnopqrstuvwxyz";
    var buf: [64]u8 = undefined;
    var start = buf.len;
    while (word != 0) {
        start -= 1;
        buf[start] = digits[word % radix];
        word /= radix;
    }
    if (n < 0) {
        start -= 1;
        buf[start] = '-';
    }
    return String.init(buf[start..]);
}

const toInt32 = number_text.toInt32;

fn parseInteger(input: []const u8, default_radix: i32) f64 {
    return number_text.parseInteger(max_string, input, default_radix);
}

fn numberConstant(name: []const u8) ?Value {
    const Constant = struct { []const u8, f64 };
    for ([_]Constant{
        .{ "NaN", std.math.nan(f64) },                       .{ "Infinity", std.math.inf(f64) },
        .{ "Number.NaN", std.math.nan(f64) },                .{ "Number.POSITIVE_INFINITY", std.math.inf(f64) },
        .{ "Number.NEGATIVE_INFINITY", -std.math.inf(f64) }, .{ "Number.EPSILON", std.math.floatEps(f64) },
        .{ "Number.MAX_VALUE", std.math.floatMax(f64) },     .{ "Number.MIN_VALUE", std.math.floatTrueMin(f64) },
        .{ "Number.MAX_SAFE_INTEGER", 9007199254740991 },    .{ "Number.MIN_SAFE_INTEGER", -9007199254740991 },
        .{ "Math.E", std.math.e },                           .{ "Math.PI", std.math.pi },
        .{ "Math.LN2", std.math.ln2 },                       .{ "Math.LN10", std.math.ln10 },
        .{ "Math.LOG2E", std.math.log2e },                   .{ "Math.LOG10E", std.math.log10e },
        .{ "Math.SQRT2", std.math.sqrt2 },                   .{ "Math.SQRT1_2", std.math.sqrt1_2 },
    }) |entry| if (std.mem.eql(u8, name, entry[0])) return .{ .number = entry[1] };
    return null;
}

fn numberPow(x: f64, y: f64) f64 {
    if (std.math.isNan(y) or (@abs(x) == 1 and std.math.isInf(y))) return std.math.nan(f64);
    return std.math.pow(f64, x, y);
}

fn sameValue(a: Value, b: Value) bool {
    if (a == .number and b == .number)
        return (std.math.isNan(a.number) and std.math.isNan(b.number)) or
            @as(u64, @bitCast(a.number)) == @as(u64, @bitCast(b.number));
    return Value.equal(a, b);
}

const Builtin = enum {
    Number,
    Boolean,
    String,
    parseInt,
    parseFloat,
    isNaN,
    isFinite,
    @"Number.parseInt",
    @"Number.parseFloat",
    @"Number.isNaN",
    @"Number.isFinite",
    @"Number.isInteger",
    @"Number.isSafeInteger",
    @"Object.is",
    @"Math.abs",
    @"Math.ceil",
    @"Math.floor",
    @"Math.trunc",
    @"Math.round",
    @"Math.sign",
    @"Math.fround",
    @"Math.min",
    @"Math.max",
    @"Math.pow",
    @"Math.sqrt",
    @"Math.cbrt",
    @"Math.clz32",
    @"Math.imul",
    @"Math.f16round",
    @"Math.hypot",
    @"Math.exp",
    @"Math.expm1",
    @"Math.log",
    @"Math.log1p",
    @"Math.log2",
    @"Math.log10",
    @"Math.acos",
    @"Math.acosh",
    @"Math.asin",
    @"Math.asinh",
    @"Math.atan",
    @"Math.atanh",
    @"Math.atan2",
    @"Math.cos",
    @"Math.cosh",
    @"Math.sin",
    @"Math.sinh",
    @"Math.tan",
    @"Math.tanh",
};

/// Scale before squaring so finite large or subnormal operands do not cause
/// a spurious overflow or underflow. All arguments have passed ToNumber's
/// exceptional-type check before this routine; Infinity outranks NaN.
fn numberHypot(args: []const Value) Error!f64 {
    var scale: f64 = 0;
    var nan = false;
    for (args) |arg| {
        const x = @abs(try toNumber(arg));
        if (std.math.isInf(x)) return x;
        if (std.math.isNan(x)) nan = true else scale = @max(scale, x);
    }
    if (nan) return std.math.nan(f64);
    if (scale == 0) return 0;
    var sum: f64 = 0;
    var correction: f64 = 0;
    for (args) |arg| {
        const t = try toNumber(arg) / scale;
        const term = t * t - correction;
        const next = sum + term;
        correction = (next - sum) - term;
        sum = next;
    }
    return @sqrt(sum) * scale;
}

fn invokeBuiltin(path: []const u8, args: []const Value) Error!?Value {
    const op = std.meta.stringToEnum(Builtin, path) orelse return null;
    const first: Value = if (args.len > 0) args[0] else .undefined;
    const second: Value = if (args.len > 1) args[1] else .undefined;
    switch (op) {
        .Number => return .{ .number = if (args.len == 0) 0 else try toNumber(first) },
        .Boolean => return .{ .boolean = first.truthy() },
        .String => return .{ .string = if (args.len == 0) try String.init("") else try toString(first) },
        .parseInt, .@"Number.parseInt" => {
            const s = try toString(first);
            return .{ .number = parseInteger(s.slice(), toInt32(try toNumber(second))) };
        },
        .parseFloat, .@"Number.parseFloat" => {
            const s = try toString(first);
            const input = trimStart(s.slice());
            return .{ .number = floatFromText(input[0..decimalPrefix(input)]) };
        },
        .isNaN => return .{ .boolean = std.math.isNan(try toNumber(first)) },
        .isFinite => return .{ .boolean = std.math.isFinite(try toNumber(first)) },
        .@"Number.isNaN" => return .{ .boolean = first == .number and std.math.isNan(first.number) },
        .@"Number.isFinite" => return .{ .boolean = first == .number and std.math.isFinite(first.number) },
        .@"Number.isInteger", .@"Number.isSafeInteger" => return .{ .boolean = first == .number and std.math.isFinite(first.number) and @trunc(first.number) == first.number and
            (op == .@"Number.isInteger" or @abs(first.number) <= 9007199254740991) },
        .@"Object.is" => return .{ .boolean = sameValue(first, second) },
        .@"Math.min", .@"Math.max" => {
            const min = op == .@"Math.min";
            var result: f64 = if (min) std.math.inf(f64) else -std.math.inf(f64);
            for (args) |arg| {
                const n = try toNumber(arg);
                if (std.math.isNan(n)) return .{ .number = n };
                if ((if (min) n < result else n > result) or
                    (n == 0 and result == 0 and std.math.signbit(n) == min)) result = n;
            }
            return .{ .number = result };
        },
        .@"Math.hypot" => return .{ .number = try numberHypot(args) },
        else => {},
    }
    const n = try toNumber(first);
    return .{ .number = switch (op) {
        .@"Math.abs" => @abs(n),
        .@"Math.ceil" => @ceil(n),
        .@"Math.floor" => @floor(n),
        .@"Math.trunc" => @trunc(n),
        .@"Math.round" => if (!std.math.isFinite(n) or n == 0) n else blk: {
            const lo = @floor(n);
            const y = if (n - lo < 0.5) lo else lo + 1;
            break :blk if (y == 0) std.math.copysign(@as(f64, 0), n) else y;
        },
        .@"Math.sign" => if (n == 0 or std.math.isNan(n)) n else if (n < 0) -1 else 1,
        .@"Math.fround" => @as(f32, @floatCast(n)),
        .@"Math.pow" => numberPow(n, try toNumber(second)),
        .@"Math.sqrt" => @sqrt(n),
        .@"Math.cbrt" => std.math.cbrt(n),
        .@"Math.clz32" => @floatFromInt(@clz(@as(u32, @bitCast(toInt32(n))))),
        .@"Math.imul" => @floatFromInt(toInt32(n) *% toInt32(try toNumber(second))),
        .@"Math.f16round" => byte_store.decodeBinary16(byte_store.encodeBinary16(n)),
        .@"Math.exp" => @exp(n),
        .@"Math.expm1" => std.math.expm1(n),
        .@"Math.log" => @log(n),
        .@"Math.log1p" => std.math.log1p(n),
        .@"Math.log2" => @log2(n),
        .@"Math.log10" => @log10(n),
        .@"Math.acos" => std.math.acos(n),
        .@"Math.acosh" => std.math.acosh(n),
        .@"Math.asin" => std.math.asin(n),
        .@"Math.asinh" => std.math.asinh(n),
        .@"Math.atan" => std.math.atan(n),
        .@"Math.atanh" => std.math.atanh(n),
        .@"Math.atan2" => std.math.atan2(n, try toNumber(second)),
        .@"Math.cos" => @cos(n),
        .@"Math.cosh" => std.math.cosh(n),
        .@"Math.sin" => @sin(n),
        .@"Math.sinh" => std.math.sinh(n),
        .@"Math.tan" => std.math.tan(n),
        .@"Math.tanh" => std.math.tanh(n),
        else => unreachable,
    } };
}

// ECMA-262 Abstract Equality stops at the represented primitive types.
fn looseEqual(a: Value, b: Value) Error!bool {
    if (std.meta.activeTag(a) == std.meta.activeTag(b)) return Value.equal(a, b);
    if (a == .null or a == .undefined or b == .null or b == .undefined)
        return (a == .null or a == .undefined) and (b == .null or b == .undefined);
    return try toNumber(a) == try toNumber(b);
}

fn stringOrder(a: String, b: String) Error!std.math.Order {
    // UTF-8 byte order differs from JS UTF-16 code-unit order around
    // supplementary code points. Each UTF-16 unit fits the bounded buffer.
    var left: [max_string]u16 = undefined;
    var right: [max_string]u16 = undefined;
    const len_left = std.unicode.wtf8ToWtf16Le(&left, a.slice()) catch return error.InvalidString;
    const len_right = std.unicode.wtf8ToWtf16Le(&right, b.slice()) catch return error.InvalidString;
    for (left[0..@min(len_left, len_right)], right[0..@min(len_left, len_right)]) |x, y| {
        const cmp = std.math.order(std.mem.littleToNative(u16, x), std.mem.littleToNative(u16, y));
        if (cmp != .eq) return cmp;
    }
    return std.math.order(len_left, len_right);
}

fn binary(op: Kind, a: Value, b: Value) Error!Value {
    switch (op) {
        .eq => return .{ .boolean = Value.equal(a, b) },
        .neq => return .{ .boolean = !Value.equal(a, b) },
        .loose_eq => return .{ .boolean = (try looseEqual(a, b)) },
        .loose_neq => return .{ .boolean = !(try looseEqual(a, b)) },
        .plus => if (a == .string or b == .string) {
            var left = try toString(a);
            const right = try toString(b);
            try left.append(right.slice());
            return .{ .string = left };
        },
        .less, .greater, .le, .ge => if (a == .string and b == .string) {
            const order = try stringOrder(a.string, b.string);
            return .{ .boolean = switch (op) {
                .less => order == .lt,
                .greater => order == .gt,
                .le => order != .gt,
                .ge => order != .lt,
                else => unreachable,
            } };
        },
        else => {},
    }
    const x = try toNumber(a);
    const y = try toNumber(b);
    return switch (op) {
        .plus => .{ .number = x + y },
        .minus => .{ .number = x - y },
        .mul => .{ .number = x * y },
        .div => .{ .number = x / y },
        .rem => .{ .number = if (y == 0 or std.math.isInf(x) or std.math.isNan(x) or std.math.isNan(y)) std.math.nan(f64) else if (std.math.isInf(y)) x else @rem(x, y) },
        .power => .{ .number = numberPow(x, y) },
        .bit_and => .{ .number = @floatFromInt(toInt32(x) & toInt32(y)) },
        .bit_or => .{ .number = @floatFromInt(toInt32(x) | toInt32(y)) },
        .bit_xor => .{ .number = @floatFromInt(toInt32(x) ^ toInt32(y)) },
        .shl, .shr, .ushr => .{ .number = blk: {
            const lhs = toInt32(x);
            const shift: u5 = @truncate(@as(u32, @bitCast(toInt32(y))));
            break :blk switch (op) {
                .shl => @floatFromInt(lhs << shift),
                .shr => @floatFromInt(lhs >> shift),
                .ushr => @floatFromInt(@as(u32, @bitCast(lhs)) >> shift),
                else => unreachable,
            };
        } },
        .less => .{ .boolean = x < y },
        .greater => .{ .boolean = x > y },
        .le => .{ .boolean = x <= y },
        .ge => .{ .boolean = x >= y },
        else => error.UnsupportedSyntax,
    };
}

test "failed scripts cannot move a committed binding and successful retry is clean" {
    var state: State = .{};
    try std.testing.expectEqual(@as(f64, 5), (try state.run("let seen = 5; seen", null)).number);
    try std.testing.expectError(error.MissingBinding, state.run("seen = 91; unknown", null));
    try std.testing.expectEqual(@as(f64, 5), state.get("seen").?.number);
    try std.testing.expectError(error.InvalidSyntax, state.run("let candidate = 3; if (true) {", null));
    try std.testing.expectEqual(@as(?Value, null), state.get("candidate"));
    try std.testing.expectEqual(@as(f64, 7), (try state.run("seen = seen + 2; seen", null)).number);
}

test "inner declarations are scoped and never modify same-name outer bindings" {
    var state: State = .{};
    const result = try state.run("let a = 3; { const a = 7; let b = a; } a", null);
    try std.testing.expectEqual(@as(f64, 3), result.number);
    try std.testing.expect(state.get("b") == null);
    try std.testing.expectError(error.DuplicateBinding, state.run("{let x; const x = 1;}", null));
    try std.testing.expectError(error.MissingBinding, state.run("{let a = a;}", null));
    try std.testing.expectError(error.MissingBinding, state.run("{a; let a = 4;}", null));
    try std.testing.expectError(error.MissingBinding, state.run("{a = 2; let a = 4;}", null));
    try std.testing.expectEqual(@as(f64, 3), state.get("a").?.number);
}

const TestSink = struct {
    calls: usize = 0,
    fn callback(ctx: *anyopaque, name: []const u8, args: []const Value) ?Value {
        const self: *TestSink = @ptrCast(@alignCast(ctx));
        if (!std.mem.eql(u8, name, "fixture.join") or args.len != 2 or args[0] != .string or args[1] != .boolean)
            return null;
        self.calls += 1;
        return if (args[1].boolean) args[0] else .null;
    }
};

test "dotted typed host calls, syntax preflight and short circuit never invoke skipped effects" {
    var state: State = .{};
    var sink: TestSink = .{};
    const host: Host = .{ .ctx = &sink, .call = TestSink.callback };
    try std.testing.expectError(error.InvalidSyntax, state.run("fixture.join('open',true); if (true) {", host));
    try std.testing.expectEqual(@as(usize, 0), sink.calls);
    try std.testing.expectError(error.DuplicateBinding, state.run("fixture.join('open', true); {let n; let n;}", host));
    try std.testing.expectEqual(@as(usize, 0), sink.calls);
    const result = try state.run("false && fixture.join('skip',true); if (false) { fixture.join('skip',true); } else { fixture.join('open',true); }", host);
    try std.testing.expectEqualStrings("open", result.string.slice());
    try std.testing.expectEqual(@as(usize, 1), sink.calls);
    try std.testing.expectError(error.HostRejected, state.run("fixture.missing('open',true);", host));
    try std.testing.expectError(error.HostRejected, state.run("fixture.join('open',1);", host));
    try std.testing.expectError(error.InvalidOperands, state.run("{let fixture = null; fixture.join('open',true);}", host));
    try std.testing.expectError(error.MissingBinding, state.run("{fixture.join('open',true); let fixture;}", host));
    try std.testing.expectEqual(@as(usize, 1), sink.calls);
}

test "explicit execution fuel fails without committing earlier assignments" {
    var state: State = .{};
    _ = try state.run("let x = 1", null);
    try std.testing.expectError(error.WorkLimit, state.runBudget("x = 2; x + 3", null, 3));
    try std.testing.expectEqual(@as(f64, 1), state.get("x").?.number);
    const retry = try state.runBudget("x = 2; x + 3", null, 6);
    try std.testing.expectEqual(@as(f64, 5), retry.number);
    const skipped = try state.runBudget("false && (9 + 8 + 7)", null, 3);
    try std.testing.expect(!skipped.boolean);
}

test "leading-dot decimals share exponent rules without accepting a standalone dot" {
    var state: State = .{};
    try std.testing.expectEqual(@as(f64, 7.25), (try state.run("7. + .25", null)).number);
    try std.testing.expectEqual(@as(f64, 25.0), (try state.run(".25e+2", null)).number);
    try std.testing.expectError(error.InvalidSyntax, state.run(".", null));
    try std.testing.expectError(error.InvalidSyntax, state.run(".25e-", null));
}

test "escaped line terminators consume LF CRLF and CR without inserting bytes" {
    var state: State = .{};
    for ([_][]const u8{ "'ab\\\ncd'", "'ab\\\r\ncd'", "'ab\\\rcd'" }) |source| {
        const value = try state.run(source, null);
        try std.testing.expectEqualStrings("abcd", value.string.slice());
    }
    try std.testing.expectError(error.InvalidString, state.run("'ab\ncd'", null));
    try std.testing.expectError(error.InvalidString, state.run("'ab\rcd'", null));
}

test "Unicode line continuation elides raw U+2028 and U+2029 but preserves unescaped literals" {
    var state: State = .{};
    for ([_][]const u8{
        "'ab" ++ "\\" ++ "\u{2028}" ++ "cd'",
        "\"ab" ++ "\\" ++ "\u{2029}" ++ "cd\"",
    }) |source| {
        const value = try state.run(source, null);
        try std.testing.expectEqualStrings("abcd", value.string.slice());
    }
    const literal = try state.run("'a\u{2028}b\u{2029}c'", null);
    try std.testing.expectEqualStrings("a\u{2028}b\u{2029}c", literal.string.slice());
}

test "decimal separators are only allowed between digits within each component" {
    var state: State = .{};
    try std.testing.expectEqual(@as(f64, 1000), (try state.run("1_000", null)).number);
    try std.testing.expectEqual(@as(f64, 1250), (try state.run("1_2.5_0e+0_2", null)).number);
    try std.testing.expectEqual(@as(f64, 250), (try state.run(".2_5e+0_3", null)).number);
    try std.testing.expectEqual(@as(f64, 0.1), (try state.run("0.1_0", null)).number);
    for ([_][]const u8{ "1_", "1__0", "1_.2", "1._2", "1.2_", "1e_2", "1e+_2", "1e2_", "1e2__3" }) |source| {
        try std.testing.expectError(error.InvalidSyntax, state.run(source, null));
    }
    try std.testing.expectError(error.InvalidSyntax, state.run("0_1", null));
}

test "typeof distinguishes unresolvable reference from TDZ and compound evaluation" {
    var state: State = .{};
    const result = try state.run("typeof ((neverDeclared));", null);
    try std.testing.expectEqualStrings("undefined", result.string.slice());
    try std.testing.expectError(error.MissingBinding, state.run("typeof hidden; let hidden = 0;", null));
    try std.testing.expectError(error.MissingBinding, state.run("typeof (neverDeclared + 1);", null));
    const else_typed = try state.run("let truth = true; typeof truth;", null);
    try std.testing.expectEqualStrings("boolean", else_typed.string.slice());
}

test "void yields undefined but still evaluates the operand" {
    var state: State = .{};
    try std.testing.expectEqual(Value.undefined, try state.run("void (2 * 3);", null));
    try std.testing.expectError(error.MissingBinding, state.run("void missing;", null));
}

test "radix integers round ties to even and preserve separator boundaries" {
    var state: State = .{};
    try std.testing.expectEqual(@as(f64, 15 + 15 + 15), (try state.run("0B11_11 + 0o1_7 + 0X0_f;", null)).number);
    try std.testing.expectEqual(@as(f64, 9007199254740992), (try state.run("0x20000000000001;", null)).number);
    try std.testing.expectEqual(@as(f64, 9007199254740996), (try state.run("0x20000000000003;", null)).number);
    try std.testing.expectEqual(@as(f64, 18014398509481984), (try state.run("0x3fffffffffffff;", null)).number);
    for ([_][]const u8{ "0b_10;", "0b102;", "0o9;", "0x;", "0x3__4;", "0x3_g;", "0x1_n;", "0x1na;", "1.0n;", "08n;" }) |source|
        try std.testing.expectError(error.InvalidSyntax, state.run(source, null));
}

test "primitive numeric intrinsics distinguish signed zero and reject invalid strings" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        \\Object.is(Math.round(-0.5), -0) && Object.is(Math.min(0,-0), -0) &&
        \\Object.is(Math.max(-0,0), 0) && Object.is(Math.fround(-0),-0) &&
        \\Object.is(Math.pow(1, Infinity), NaN) && Object.is(Math.trunc(NaN), NaN)
    , null)).boolean);
    try std.testing.expect((try state.run(
        \\Number('\uFEFF\u00A0 0xFF\u2029') === 255 &&
        \\Number('0b101') === 5 && Number('0o10') === 8 &&
        \\Number.isNaN(Number('+0xFF')) && Number.isNaN(Number('1_2')) &&
        \\Number.isNaN(Number('\u180E')) && !Number.isFinite('2') && isFinite('2')
    , null)).boolean);
}

test "parseFloat and parseInt consume only a valid prefix; lexical bindings shadow intrinsics" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        \\parseFloat('  -.5e+2junk') === -50 &&
        \\parseFloat('4e-?') === 4 && parseFloat('3_2') === 3 &&
        \\parseInt('  -0x1f!', 0) === -31 && parseInt('F!', 16) === 15 &&
        \\parseInt('1o',25) === 49 && Object.is(parseInt('-0'), -0) &&
        \\Number.isNaN(parseInt('101', 1)) && Object.is(Number.MIN_VALUE, 5e-324) &&
        \\String(1e21) === '1e+21' && String(1e-7) === '1e-7'
    , null)).boolean);
    try std.testing.expectError(error.InvalidOperands, state.run("let Math = 3; Math.round(1)", null));
    try std.testing.expectError(error.MissingBinding, state.run("typeof NaN; let NaN = 3;", null));
    try std.testing.expectEqualStrings("number", (try state.run("typeof Infinity", null)).string.slice());
}

test "primitive operators follow JavaScript coercion, UTF-16 ordering and power grammar" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        \\+true === 1 && Object.is(-null, -0) && +' 0x12 ' === 18 &&
        \\null == undefined && !(null == 0) && '1' == true && !('true' == true) &&
        \\3 + '1' === '31' && 5 - true === 4 && 2 * '6' === 12 && '8' / 2 === 4 &&
        \\'\uD83D\uDE00' < '\uE000' && '\uE000' > '\uD83D\uDE00' &&
        \\(6 & 3) === 2 && (2 ^ 6) === 4 && (1 | 2) === 3 && ~'1' === -2 &&
        \\(1 << 33) === 2 && (-1 >>> 0) === 4294967295 && (-8 >> true) === -4 &&
        \\2 ** 3 ** 2 === 512 && (2 ** -2) === 0.25 && (-2) ** 2 === 4
    , null)).boolean);
    try std.testing.expectError(error.InvalidSyntax, state.run("-2 ** 2", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("false && -2 ** 2", null));
    try std.testing.expect((try state.run("let update_value = '2'; ++update_value === 3 && update_value-- === 3 && update_value === 2", null)).boolean);
    try std.testing.expectError(error.ImmutableBinding, state.run("const fixed_update = 1; fixed_update++;", null));
    try std.testing.expectError(error.MissingBinding, state.run("typeof absent_update++", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("update_value /*\n*/ ++", null));
}

test "script var is hoisted out of inactive blocks and retains lexical early errors" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        \\let initial = hidden; if(false) {var hidden = 9;}
        \\{var exposed = 3, second = exposed + 4;} var exposed;
        \\let result = 0; {let exposed = 99; result = exposed;}
        \\typeof initial === 'undefined' && hidden === undefined && exposed === 3 && second === 7 && result === 99
    , null)).boolean);
    try std.testing.expectEqual(@as(f64, 8), (try state.run("var exposed = 8; exposed", null)).number);
    try std.testing.expectError(error.DuplicateBinding, state.run("{let conflict; {var conflict;}}", null));
    try std.testing.expectError(error.DuplicateBinding, state.run("{var collision;} const collision = 1;", null));
    try std.testing.expectError(error.MissingBinding, state.run("var rollback = 9; missing", null));
    try std.testing.expect(state.get("rollback") == null);
}

test "token trivia separates restricted postfix update and supports grouped prefix references" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        "var x=1\u{2028}++\u{00a0}((x)); x /*\u{2029}*/ --x; // end\u{2028}x === 1;",
        null,
    )).boolean);
    try std.testing.expect((try state.run("x\n+ 2 === 3;", null)).boolean);
    try std.testing.expectError(error.InvalidSyntax, state.run("x\n++\n++\nx", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("++(x + 1)", null));
}

test "legacy numeric and escape grammar is bounded by directive prologue strictness" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        \\00077 === 63 && 09.5 === 9.5 && 08e1 === 80 &&
        \\"\377" === "\u00ff" && "\400" === " 0" && "\08" === "\x008" && "\9" === "9"
    , null)).boolean);
    try std.testing.expect((try state.run(
        \\"use\x20strict"; 077 === 63
    , null)).boolean);
    try std.testing.expect((try state.run(
        \\"use strict"; "\0" === "\x00"
    , null)).boolean);
    for ([_][]const u8{ "'use strict'; 077", "'directive'\n'use strict'\n08", "'use strict'; '\\8'", "'use strict'; '\\08'", "00_0", "09_9", "01.2", "'\\x0G'", "'\\u12'" }) |source| {
        try std.testing.expectError(error.InvalidSyntax, state.run(source, null));
    }
    try std.testing.expect((try state.run("debugger; true", null)).boolean);
    try std.testing.expectError(error.InvalidSyntax, state.run("var debugger = 1;", null));
    try std.testing.expect((try state.run(
        \\"use strict"; "\u{1f600}" === "\ud83d\ude00" && "\q" === "q"
    , null)).boolean);
    try std.testing.expectError(error.InvalidSyntax, state.run("'\\u{110000}'", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("const case = 1;", null));
    try std.testing.expectError(error.UnsupportedSyntax, state.run("with (value) {}", null));
}

test "engine diagnostic establishes actual failure phase rather than error-name inference" {
    var state: State = .{};
    var phase: ?FailurePhase = null;
    try std.testing.expectError(error.InvalidSyntax, state.runBudgetWithPhase("'use strict'; 077", null, default_steps, &phase));
    try std.testing.expectEqual(FailurePhase.parse, phase.?);
    try std.testing.expectError(error.MissingBinding, state.runBudgetWithPhase("missing", null, default_steps, &phase));
    try std.testing.expectEqual(FailurePhase.runtime, phase.?);
    _ = try state.runBudgetWithPhase("077", null, default_steps, &phase);
    try std.testing.expect(phase == null);
}

test "arbitrary precision values have exact signed semantics" {
    var state: State = .{};
    var decimal: [bigint_decimal_capacity]u8 = undefined;
    const large = try state.run("0x1_0000_0000_0000_0000_0000_0000_0000_0000n * -3n", null);
    try std.testing.expectEqualStrings("-1020847100762815390390123822295304634368", try state.formatBigInt(large, &decimal));
    try std.testing.expect((try state.run(
        "let n=123456789012345678901234567890n; -7n / 3n === -2n && -7n % 3n === -1n && " ++
            "-7n >> 1n === -4n && -7n << -1n === -4n && ~0n === -1n && " ++
            "9007199254740993n > 9007199254740992 && 1n < 1.1 && -1n > -1.1 && " ++
            "123n == ' 123 ' && 1n != null && Object.is(0n, -0n) && BigInt('0x1f') === 31n && " ++
            "'ABC' + 17n === 'ABC17' && ++n === 123456789012345678901234567891n",
        null,
    )).boolean);
    try std.testing.expectError(error.BigIntRangeError, state.run("2n ** (-1n)", null));
    try std.testing.expectError(error.BigIntRangeError, state.run("2n / 0n", null));
    try std.testing.expectError(error.BigIntTypeError, state.run("2n + 2", null));
    try std.testing.expectError(error.BigIntTypeError, state.run("1n >>> 2n", null));
    try std.testing.expectError(error.BigIntTypeError, state.run("Math.abs(1n)", null));
    try std.testing.expectError(error.BigIntTypeError, state.run("+1n", null));
}

test "transactions preserve BigInts on exhaustion and discard dead storage on commit" {
    var state: State = .{};
    var decimal: [bigint_decimal_capacity]u8 = undefined;
    const old = try state.run("let saved=12345678901234567890n; saved", null);
    const before_epoch = state.bigints.epoch;
    const before_limbs = state.bigints.len;
    // Keep every value reachable: dead ones are reclaimed during the turn.
    const opening = "saved=77n;var held=[];";
    const retained = "held.push(1n<<4095n);";
    var exhausting: [opening.len + 40 * retained.len]u8 = undefined;
    @memcpy(exhausting[0..opening.len], opening);
    for (0..40) |i| @memcpy(exhausting[opening.len + i * retained.len ..][0..retained.len], retained);
    try std.testing.expectError(error.BigIntLimit, state.run(&exhausting, null));
    try std.testing.expectEqual(before_epoch, state.bigints.epoch);
    try std.testing.expectEqual(before_limbs, state.bigints.len);
    try std.testing.expectEqualStrings("12345678901234567890", try state.formatBigInt(old, &decimal));
    try std.testing.expectEqual(before_epoch, state.bigints.epoch);
    const statement = "1n<<1023n;";
    const end = 80 * statement.len;
    var script: [end + 5]u8 = undefined;
    for (0..80) |i| @memcpy(script[i * statement.len ..][0..statement.len], statement);
    @memcpy(script[end..][0..5], "saved");
    const current = try state.run(&script, null);
    try std.testing.expectEqualStrings("12345678901234567890", try state.formatBigInt(current, &decimal));
    try std.testing.expectEqual(before_limbs, state.bigints.len);
    try std.testing.expectError(error.StaleBigInt, state.formatBigInt(old, &decimal));
    try std.testing.expectError(error.BigIntLimit, state.run("1n << 4096n", null));
    const boundary = try state.run("1n << 4095n", null);
    try std.testing.expectEqual(@as(usize, 1233), (try state.formatBigInt(boundary, &decimal)).len);
}

test "ordinary host callbacks cannot receive transaction BigInts" {
    const Stub = struct {
        fn call(_: *anyopaque, _: []const u8, _: []const Value) ?Value {
            @panic("VM-owned BigInt crossed the ordinary host boundary");
        }
    };
    var unused: u8 = 0;
    var state: State = .{};
    try std.testing.expectError(error.HostRejected, state.run("fixture.record(123n)", .{ .ctx = &unused, .call = Stub.call }));
}

test "width wrapping uses finite ToIndex and primitive ToBigInt semantics" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        "BigInt.asIntN(8, 255n) === -1n && BigInt.asUintN(8, -2n) === 254n && " ++
            "BigInt.asIntN(8, -129n) === 127n && BigInt.asIntN(8, -128n) === -128n && " ++
            "BigInt.asUintN(0, 99n) === 0n && BigInt.asUintN(8.9, '257') === 1n && " ++
            "BigInt.asIntN(5000, -7n) === -7n && BigInt.asUintN(5000, 7n) === 7n",
        null,
    )).boolean);
    try std.testing.expect((try state.run(
        "let range = false; let type = false; " ++
            "try { BigInt.asUintN(-1, 0n); } catch (e) { range = e instanceof RangeError; } " ++
            "try { BigInt.asIntN(8, 3); } catch (e) { type = e instanceof TypeError; } range && type;",
        null,
    )).boolean);
    try std.testing.expectError(error.BigIntLimit, state.run("BigInt.asUintN(5000, -7n)", null));
}

test "bounded math builtins cover signed results and exceptional conversions" {
    var state: State = .{};
    const samples = [_]struct { input: []const u8, expected: f64 }{
        .{ .input = "Math.clz32(4294967297)", .expected = 31 },
        .{ .input = "Math.imul(65535, 65535)", .expected = -131071 },
        .{ .input = "Math.sqrt(-0)", .expected = -0.0 },
        .{ .input = "Math.cbrt(-0)", .expected = -0.0 },
        .{ .input = "Math.f16round(1.00048828125)", .expected = 1 },
        .{ .input = "Math.f16round(-0.000000001)", .expected = -0.0 },
        .{ .input = "Math.hypot(3, 4)", .expected = 5 },
        .{ .input = "Math.hypot(5e-324, 5e-324)", .expected = 5e-324 },
        .{ .input = "Math.hypot(NaN, Infinity)", .expected = std.math.inf(f64) },
        .{ .input = "Math.hypot(-0, -0)", .expected = 0.0 },
    };
    for (samples) |sample| {
        const found = try state.run(sample.input, null);
        try std.testing.expect(sameValue(found, .{ .number = sample.expected }));
    }
    try std.testing.expectError(error.BigIntTypeError, state.run("Math.imul(3, 2n)", null));
    try std.testing.expectError(error.BigIntTypeError, state.run("Math.hypot(Infinity, 3, 2n)", null));
    try std.testing.expect(std.math.isFinite((try state.run("Math.hypot(1e308, 1e308)", null)).number));
}

test "native exp and log variants preserve domain and tiny deltas" {
    var state: State = .{};
    const samples = [_]struct { input: []const u8, expected: f64 }{
        .{ .input = "Math.exp(-Infinity)", .expected = 0 },
        .{ .input = "Math.log(-0)", .expected = -std.math.inf(f64) },
        .{ .input = "Math.expm1(-0)", .expected = -0.0 },
        .{ .input = "Math.log1p(-0)", .expected = -0.0 },
        .{ .input = "Math.expm1(1e-30)", .expected = 1e-30 },
        .{ .input = "Math.log1p(-1e-30)", .expected = -1e-30 },
        .{ .input = "Math.log1p(-2)", .expected = std.math.nan(f64) },
        .{ .input = "Math.log2(0.125)", .expected = -3 },
        .{ .input = "Math.log10('1000')", .expected = 3 },
    };
    for (samples) |sample| {
        const found = try state.run(sample.input, null);
        try std.testing.expect(sameValue(found, .{ .number = sample.expected }));
    }
    try std.testing.expectError(error.BigIntTypeError, state.run("Math.log2(2n)", null));
}

test "primitive string methods use UTF-16 offsets and distinguish relative and clamped indexes" {
    var state: State = .{};
    const found = try state.run("const sample = '😍ababa'; sample.lastIndexOf('ba', NaN) === 5 && sample.indexOf('a') === 2 && sample.length === 7", null);
    try std.testing.expect(found == .boolean and found.boolean);
}

test "string member dispatch targets only represented primitives and preserves the transaction" {
    var state: State = .{};
    _ = try state.run("let saved = 'prior';", null);
    try std.testing.expectError(error.InvalidString, state.run("saved = 'changed'; '\xed\xa0\x80';", null));
    try std.testing.expectEqualStrings("prior", state.get("saved").?.string.slice());
    const output = try state.run("String('  😍ab  ').trim().slice(0,-1) + ('abc'.substring(2,1))", null);
    try std.testing.expectEqualStrings("😍ab", output.string.slice());
    try std.testing.expectError(error.UnsupportedSyntax, state.run("'a'.constructor()", null));
    try std.testing.expectError(error.MissingBinding, state.run("typeof ((unresolvable)).length", null));
    const branded = try state.run("let caught=false;try{'abc'.indexOf('b',1n);}catch(e){caught=e instanceof TypeError;}caught;", null);
    try std.testing.expect(branded == .boolean and branded.boolean);
}

test "large failed scan is fuel-budgeted and rolls back earlier assignments" {
    var state: State = .{};
    _ = try state.run("let saved = 4;", null);
    const long_text: [200]u8 = @splat('a');
    const term = @as([52]u8, @splat('a')) ++ "b";
    try std.testing.expectError(error.WorkLimit, state.runBudget("saved = 5; '" ++ long_text ++ "'.includes('" ++ term ++ "');", null, 96));
    try std.testing.expectEqual(4, state.get("saved").?.number);
}

test "primitive assignment is right associative, snapshots compound left values and respects grouping" {
    var state: State = .{};
    const output = try state.run("let a=2; let b=3; a += (a = b *= 4); (a) **= 2; a+b;", null);
    try std.testing.expectEqual(208, output.number);
    const result = try state.run("let x=5n; x <<= 3n; x ^= 4n; x -= 2n; String(x);", null);
    try std.testing.expectEqualStrings("42", result.string.slice());
}

test "logical assignments skip effects and writes to immutable short-circuited bindings" {
    var state: State = .{};
    const result = try state.run("const a=0; const b=1; const c=false; a &&= missing(); b ||= missing(); c ??= missing();", null);
    try std.testing.expect(result == .boolean and !result.boolean);
    _ = try state.run("let published=5;", null);
    try std.testing.expectError(error.ScriptThrow, state.run("published=9; a ||= (published=10);", null));
    try std.testing.expectEqual(5, state.get("published").?.number);
    try std.testing.expectError(error.InvalidSyntax, state.run("published=9; a &&= (1 + );", null));
    try std.testing.expectEqual(5, state.get("published").?.number);
}

test "compound reads unresolved or TDZ left binding before right host effects" {
    var state: State = .{};
    try std.testing.expectError(error.MissingBinding, state.run("missing += hook.read();", null));
    try std.testing.expectError(error.ScriptThrow, state.run("x &&= hook.read(); let x;", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("'str'.length += 1;", null));
}

test "logical assignment dispatches selected host exactly once; inactive and parse-invalid paths are inert" {
    var state: State = .{};
    var sink: TestSink = .{};
    const host: Host = .{ .ctx = &sink, .call = TestSink.callback };
    const result = try state.run("let a = true; let b = false; a ||= fixture.join('wrong',true); b &&= fixture.join('wrong',true); b ||= fixture.join('right',true);", host);
    try std.testing.expectEqualStrings("right", result.string.slice());
    try std.testing.expectEqual(1, sink.calls);
    try std.testing.expectError(error.InvalidSyntax, state.run("a &&= fixture.join('unpublished',true); b ||= (1 + );", host));
    try std.testing.expectEqual(1, sink.calls);
    try std.testing.expectError(error.MissingBinding, state.run("not_declared += fixture.join('wrong',true);", host));
    try std.testing.expectEqual(1, sink.calls);
}

test "nullish binary grammar rejects both mixed chain directions before any host evaluation" {
    var state: State = .{};
    var sink: TestSink = .{};
    const host: Host = .{ .ctx = &sink, .call = TestSink.callback };
    for ([_][]const u8{ "0 && 0 ?? true", "0 || 0 ?? true", "0 ?? 0 && true", "0 ?? 0 || true" }) |source| {
        var phase: ?FailurePhase = null;
        var text = try String.init("fixture.join('never',true); ");
        try text.append(source);
        try std.testing.expectError(error.InvalidSyntax, state.runBudgetWithPhase(text.slice(), host, default_steps, &phase));
        try std.testing.expectEqual(FailurePhase.parse, phase.?);
        try std.testing.expectEqual(0, sink.calls);
    }
    try std.testing.expectEqual(0, (try state.run("false && (null ?? 3) ? 99 : (0 ?? fixture.join('never',true))", host)).number);
    try std.testing.expectEqual(42, (try state.run("(undefined ?? null ?? 42) || 0", host)).number);
    try std.testing.expectEqual(6, (try state.run("null ?? (0 || 6)", host)).number);
    try std.testing.expectEqual(0, sink.calls);
}

test "classic loops preserve head binding scope and distinguish break from continue updates" {
    var state: State = .{};
    const result = try state.run(
        "let i=99; let ticks=0; let acc=0; for (let i=0;i<6;i+=(++ticks>0?1:0)) {if (i===2) continue; if(i===4) break; acc+=i;} acc*100 + ticks*10 + (i===99?1:0);",
        null,
    );
    try std.testing.expectEqual(441, result.number);
}

test "while and do-while honor condition order and consume abrupt controls only in inner loop" {
    var state: State = .{};
    const result = try state.run(
        "let a=0; let b=0; do {a++; if(a===1) continue; while(true){b++;break;} if(a===3) break;} while(a<9); a*10+b;",
        null,
    );
    try std.testing.expectEqual(32, result.number);
}

test "loop exhaustion refuses to commit prior state and parse-invalid inactive branches stay inert" {
    var state: State = .{};
    _ = try state.run("let saved=8;", null);
    try std.testing.expectError(error.WorkLimit, state.runBudget("saved=9; for (;;);", null, 40));
    try std.testing.expectEqual(8, state.get("saved").?.number);
    try std.testing.expectError(error.InvalidSyntax, state.run("while(false) { (1+); }", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("break;", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("{continue;}", null));
    try std.testing.expectError(error.UnsupportedSyntax, state.run("for(;;) break outer;", null));
}

test "switch searches past default and falls through without reevaluating selectors" {
    var state: State = .{};
    var sink: TestSink = .{};
    const host: Host = .{ .ctx = &sink, .call = TestSink.callback };
    const result = try state.run("let a=0; switch ('first') { default: a=99; case fixture.join('first',true): a+=1; case fixture.join('not-called',true): a+=2; } a;", host);
    try std.testing.expectEqual(3, result.number);
    try std.testing.expectEqual(1, sink.calls);
    const fallback = try state.run("let trace=''; switch ('none') {case (trace += 'a'): break; default: trace+='b'; case (trace += 'c'): trace += 'd';} trace;", null);
    try std.testing.expectEqualStrings("acbd", fallback.string.slice());
}

test "switch strict matching distinguishes Number and BigInt, matches signed zero, and misses NaN" {
    var state: State = .{};
    const result = try state.run("let n=0; switch (2n) {case 2: n=99;break; case 2n: n+=2;break;} switch(-0){case 0: n+=3;break;} switch(NaN){case NaN: n=99;break; default:n+=7;} n;", null);
    try std.testing.expectEqual(12, result.number);
}

test "switch consumes break but preserves continuation for its enclosing loop" {
    var state: State = .{};
    const result = try state.run("let n=0; for(let i=0;i<4;i++){switch(i){case 0: continue; case 2: break; default:n+=10;} n++;} n;", null);
    try std.testing.expectEqual(23, result.number);
    try std.testing.expectError(error.InvalidSyntax, state.run("switch(0){default:continue;}", null));
}

test "switch scope begins after discriminant and spans selectors and fallthrough bodies" {
    var state: State = .{};
    const result = try state.run("let x=1;let seen=0;switch(x){case 1:let x=4;case 2:seen=x;break;} seen*10+x;", null);
    try std.testing.expectEqual(41, result.number);
    try std.testing.expectError(error.MissingBinding, state.run("switch(x){case x:let x=9;}", null));
    try std.testing.expectError(error.DuplicateBinding, state.run("switch(0){case 1:let y; default:const y=2;}", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("switch(0){default:; default:;}", null));
}

test "hoisted functions use a fresh lexical frame and do not inherit caller locals" {
    var state: State = .{};
    const value = try state.run("let outer=2; let answer=caller(7); function caller(outer){return add(3)+outer;} function add(n){var local=n+outer;return local;} answer;", null);
    try std.testing.expectEqual(12, value.number);
    try std.testing.expect(state.get("local") == null);
    try std.testing.expect(state.get("caller") == null);
    try std.testing.expectError(error.HostRejected, state.run("caller(1)", null));
}

test "defaults are sequential with TDZ and body locals begin after the parameter phase" {
    var state: State = .{};
    const result = try state.run("let outer=8; function f(a=outer,b=a+2,){var outer=99;return b;} f();", null);
    try std.testing.expectEqual(10, result.number);
    try std.testing.expectError(error.ScriptThrow, state.run("function later(a=b,b=3){return a;} later();", null));
    try std.testing.expectError(error.ScriptThrow, state.run("function self(a=a){return a;} self();", null));
    try std.testing.expectError(error.DuplicateBinding, state.run("function conflicted(a){let a;} conflicted(1);", null));
}

test "return leaves nested loop and switch before any subsequent host callback" {
    var state: State = .{};
    var sink: TestSink = .{};
    const host: Host = .{ .ctx = &sink, .call = TestSink.callback };
    const result = try state.run("function f(x){do {switch(x){case 1:return 12;}}while(fixture.join('never',true)); fixture.join('never',true); } f(1);", host);
    try std.testing.expectEqual(12, result.number);
    try std.testing.expectEqual(0, sink.calls);
    const no_result = try state.run("function bare(){return\nfixture.join('never',true);} bare();", host);
    try std.testing.expect(no_result == .undefined);
    try std.testing.expectEqual(0, sink.calls);
}

test "recursion is bounded by the actual lexical call frame and rolls back mutations" {
    var state: State = .{};
    _ = try state.run("let count=0;", null);
    const value = try state.run("function factorial(a){if(a<2)return 1; return a*factorial(a-1);} factorial(3);", null);
    try std.testing.expectEqual(6, value.number);
    try std.testing.expectError(error.DepthLimit, state.run("function spin(){count++;return spin();} spin();", null));
    try std.testing.expectEqual(0, state.get("count").?.number);
    const status = try state.run("function kind(a,b=5){return a+b;} typeof ((kind)) === 'function' && kind.length === 1 && kind(2) === 7;", null);
    try std.testing.expect(status == .boolean and status.boolean);
}

fn repeat(comptime text: []const u8, comptime count: usize) []const u8 {
    var out: []const u8 = "";
    for (0..count) |_| out = out ++ text;
    return out;
}

const StackProbe = struct {
    state: *State,
    source: []const u8,
    result: Error!Value = .undefined,
    phase: ?FailurePhase = null,

    fn body(self: *StackProbe) void {
        self.result = self.state.runBudgetWithPhase(self.source, null, default_steps, &self.phase);
    }

    fn start(self: *StackProbe, stack_size: usize) !void {
        const thread = try std.Thread.spawn(.{ .stack_size = stack_size }, body, .{self});
        thread.join();
    }

    /// Runs `source` on a thread with a stack of `stack_size` bytes.
    fn on(state: *State, source: []const u8, stack_size: usize) !Error!Value {
        var probe: StackProbe = .{ .state = state, .source = source };
        try probe.start(stack_size);
        return probe.result;
    }
};

test "a refusal for lack of stack leaves no failure phase of an earlier run" {
    // Windows gives a thread at least the program's own stack.
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    var state: State = .{};
    var probe: StackProbe = .{ .state = &state, .source = "let let", .phase = null };
    try probe.start(native_stack.execution + native_stack.reserve + (3 << 20));
    try std.testing.expectError(error.InvalidSyntax, probe.result);
    try std.testing.expectEqual(.parse, probe.phase.?);
    try probe.start(1 << 20);
    try std.testing.expectError(error.DepthLimit, probe.result);
    try std.testing.expectEqual(null, probe.phase);
}

test "where the stack is unknown no script starts" {
    const all = std.math.maxInt(usize);
    try std.testing.expectEqual(all, native_stack.floorAbove(null));
    try std.testing.expectEqual(4096 + native_stack.reserve, native_stack.floorAbove(4096));
    // Linux: an unlimited stack still ends where other mappings may begin.
    const top = 1 << 30;
    try std.testing.expectEqual(top - (8 << 20), native_stack.firstThreadBottom(top, 8 << 20).?);
    try std.testing.expectEqual(top - (64 << 20), native_stack.firstThreadBottom(top, std.math.maxInt(u64)).?);
    try std.testing.expectEqual(null, native_stack.firstThreadBottom(0, 8 << 20));
}

test "a Linux thread that cannot read its mappings runs no script" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: State = .{};
    const size = native_stack.execution + native_stack.reserve + (3 << 20);
    try std.testing.expectEqual(3, (try try StackProbe.on(&state, "1+2", size)).number);
    const files = try std.posix.getrlimit(.NOFILE);
    // No file can be opened now, `/proc/self/maps` included.
    try std.posix.setrlimit(.NOFILE, .{ .cur = 0, .max = files.max });
    const refused = StackProbe.on(&state, "1+2", size);
    try std.posix.setrlimit(.NOFILE, files);
    try std.testing.expectError(error.DepthLimit, try refused);
}

test "a script stops with DepthLimit before the native stack of any thread ends" {
    const shallow = "function f(n){ return n<1 ? 0 : 1+f(n-1); } count=9; f(2)";
    const recursive = [_][]const u8{
        "count++; function f(){ return 1+f(); } f()",
        "count++; function f(){ return [1].map(()=>f()); } f()",
        "count++; const o={valueOf(){ return 1+o; }}; 1+o",
        "count++; const o={toString(){ return `${o}`; }}; `${o}`",
        "count++; const o={get x(){ return this.x; }}; o.x",
        "count++; class A { constructor(){ this.a=new A(); } } new A()",
        "count++; function f(a=f()){ } f()",
        "count++; const o={toJSON(){ return JSON.stringify(o); }}; JSON.stringify(o)",
        "count++; JSON.parse('[1]',function g(k,v){ return JSON.parse('[1]',g); })",
        "count++; function f(){ [3,2,1].sort(()=>f()); } f()",
        "count++; function f(){ try { f(); } finally { f(); } } f()",
        "count++; function f(){ return Reflect.apply(f,null,[]); } f()",
    };
    const least = native_stack.execution + native_stack.reserve;
    var state: State = .{};
    _ = try state.run("let count=0;", null);
    // Windows commits the size asked for, but reserves at least the program's own.
    const exact = @import("builtin").os.tag != .windows;
    // Too small to start in, then from hardly enough to more than enough.
    if (exact) try std.testing.expectError(error.DepthLimit, try StackProbe.on(&state, shallow, 1 << 20));
    const value = try try StackProbe.on(&state, shallow, least + (3 << 20));
    try std.testing.expectEqual(2, value.number);
    _ = try state.run("count=0;", null);
    // Deep in syntax or data alone; whether these fit depends on the stack.
    const nested = comptime [_][]const u8{
        repeat("(", 14) ++ "0" ++ repeat(")", 14),
        repeat("[", 14) ++ repeat("]", 14) ++ ".length",
        repeat("`${", 9) ++ "0" ++ repeat("}`", 9),
        repeat("{", 20) ++ "0" ++ repeat("}", 20),
        repeat("0?0:", 14) ++ "0",
        repeat("!", 28) ++ "0",
        repeat("function f(){ ", 12) ++ "0" ++ repeat("}", 12),
        "let " ++ repeat("[", 14) ++ "a" ++ repeat("]", 14) ++ "=" ++ repeat("[", 14) ++ "1" ++ repeat("]", 14) ++ "; a",
        "JSON.parse('" ++ repeat("[", 18) ++ repeat("]", 18) ++ "').length",
        "JSON.stringify(JSON.parse('" ++ repeat("[", 9) ++ repeat("]", 9) ++ "')).length",
        "JSON.parse('" ++ repeat("[", 9) ++ repeat("]", 9) ++ "').flat(9).length",
        "JSON.parse('" ++ repeat("[", 9) ++ repeat("]", 9) ++ "',(k,v)=>v).length",
        "/" ++ repeat("(", 32) ++ "a" ++ repeat(")", 32) ++ "/.test('a')",
        "[1].values()" ++ repeat(".map(v=>v)", 16) ++ ".next().value",
    };
    var size: usize = least;
    while (size <= least + (12 << 20)) : (size += 1 << 20) {
        for (recursive) |source| {
            errdefer std.debug.print("{d}: {s}\n", .{ size, source });
            _ = (try StackProbe.on(&state, source, size)) catch |err| {
                // On a large stack the bounded heap may be full first.
                if (err != error.DepthLimit and err != error.ObjectLimit) return err;
                try std.testing.expect(err == error.DepthLimit or !exact or size > least + (3 << 20));
                try std.testing.expectEqual(0, state.get("count").?.number);
                continue;
            };
            return error.TestUnexpectedResult;
        }
        for (nested) |source| {
            var fresh: State = .{};
            errdefer std.debug.print("{d}: {s}\n", .{ size, source });
            _ = (try StackProbe.on(&fresh, source, size)) catch |err| {
                try std.testing.expectEqual(error.DepthLimit, err);
                try std.testing.expect(size < least + (12 << 20));
            };
        }
    }
}

test "strict directives are scoped to the function body and reject non-simple lists" {
    var state: State = .{};
    const result = try state.run("function strict(){'use strict';return 1;} 077 + strict();", null);
    try std.testing.expectEqual(64, result.number);
    try std.testing.expectError(error.InvalidSyntax, state.run("function strict(){'use strict';return 077;}", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("function strict(a=7){'use strict'}", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("function strict(a,a){'use strict'}", null));
    const duplicate = try state.run("function choose(a,a){return a;} choose(1,2);", null);
    try std.testing.expectEqual(2, duplicate.number);
}

test "try uses lexical catch and propagates primitive throw across call frames" {
    var vm: State = .{};
    const value = try vm.run(
        "let outside=8; function f(){throw 'result';} " ++
            "try{outside=1+f();}catch(outside){if(outside==='result') outside='shadow';} outside;",
        null,
    );
    try std.testing.expectEqual(@as(f64, 8), value.number);
}

test "finally preserves pending completion unless it completes abruptly" {
    var vm: State = .{};
    const value = try vm.run(
        "let side=0;function r(){try{return 4;}finally{side+=1;}} " ++
            "function t(){try{return 0;}finally{throw 2;}} " ++
            "let total=r();try{t();}catch(e){total+=e;}total+side;",
        null,
    );
    try std.testing.expectEqual(@as(f64, 7), value.number);
    try std.testing.expectEqual(@as(f64, 9), (try vm.run(
        "function override(){try{throw 2;}finally{return 9;}} override();",
        null,
    )).number);
}

test "try controls unwind loops and retain nested caught throw payloads" {
    var vm: State = .{};
    const value = try vm.run(
        "let n=0;for(let i=0;i<4;i++){try{continue;}finally{n++;if(i===1)break;}} " ++
            "try{try{throw 7;}finally{try{throw 3;}catch(x){n+=x;}}}catch(x){n+=x;}n;",
        null,
    );
    try std.testing.expectEqual(@as(f64, 12), value.number);
}

test "uncaught throw rolls back; budgets and host rejection are never catchable" {
    var vm: State = .{};
    _ = try vm.run("let x=4;", null);
    try std.testing.expectError(error.ScriptThrow, vm.run("try{x=5;throw 1n;}finally{x=8;}", null));
    try std.testing.expectEqual(@as(f64, 4), vm.get("x").?.number);
    try std.testing.expectError(error.WorkLimit, vm.runBudget("try{while(true){}}catch{x=9;}finally{x=9;}", null, 50));
    try std.testing.expectError(error.HostRejected, vm.run("try{absentHost();}catch{x=9;}", null));
    try std.testing.expectEqual(@as(f64, 4), vm.get("x").?.number);
}

test "throw restricted production and catch lexical early errors precede any effects" {
    var vm: State = .{};
    try std.testing.expectError(error.InvalidSyntax, vm.run("throw /*\n*/ 1;", null));
    try std.testing.expectError(error.InvalidSyntax, vm.run("try{}", null));
    try std.testing.expectError(error.DuplicateBinding, vm.run("try{}catch(a){let a=1;}", null));
    try std.testing.expectEqual(@as(f64, 3), (try vm.run(
        "var x=3;try{throw 4;}catch(x){var x=5;} x;",
        null,
    )).number);
}

test "array holes and explicit undefined differ across large sparse indexes and lengths" {
    var vm: State = .{};
    const x = try vm.run(
        "const a=[,undefined,]; a[4294967294]=8;a[4294967295]=9; " ++
            "a.length===4294967295 && !(0 in a) && (1 in a) && a[1]===undefined && a[4294967294]===8 && a[4294967295]===9;",
        null,
    );
    try std.testing.expect(x.boolean);
    const shrunk = try vm.run("a.length=1; a.length===1 && !(1 in a) && a[4294967295]===9;", null);
    try std.testing.expect(shrunk.boolean);
}

test "ordinary object own properties alias with reference identity, computed keys, and shallow writes" {
    var vm: State = .{};
    const x = try vm.run(
        "const key='named';const int=3;const a={[key]:{int}, '01':1, 1:2, constructor:7};" ++
            "const alias=a; alias.named.int+=5; a.one ??=9; " ++
            "Object.is(a,alias) && a !== {} && a.named.int===8 && a['01']===1 && a[1]===2 && a.one===9 && a.constructor===7;",
        null,
    );
    try std.testing.expect(x.boolean);
}

test "property writes capture receiver and key before the right side and roll back on failure" {
    var vm: State = .{};
    _ = try vm.run("let a={v:1};let alias=a;let i=0;", null);
    const x = try vm.run(
        "a[i=i+1] = (a={replacement:true}).replacement; alias[1]===true && a[1]===undefined && i===1;",
        null,
    );
    try std.testing.expect(x.boolean);
    try std.testing.expectError(error.ScriptThrow, vm.run("alias.v=5;alias.l=[2,4];throw 9;", null));
    try std.testing.expect((try vm.run("alias.v===1 && !Object.hasOwn(alias,'l');", null)).boolean);
}

test "heap BigInt properties survive transaction compaction and preserve aliasing" {
    var vm: State = .{};
    _ = try vm.run("const a={b:18446744073709551617n};a.self=a;", null);
    _ = try vm.run("a.b+=2n;", null);
    try std.testing.expect((try vm.run("a.self===a && a.b===18446744073709551619n;", null)).boolean);
}

test "heap limits are explicit and no object capability reaches either host callback" {
    const Protected = struct {
        fn call(ctx: *anyopaque, _: []const u8, values: []const Value, _: View) ?Value {
            const count: *usize = @ptrCast(@alignCast(ctx));
            count.* += 1;
            if (values.len != 0) return values[0];
            return .{ .object = .{ .slot = 0, .epoch = 1 } };
        }
    };
    var count: usize = 0;
    const host: Host = .{ .ctx = &count, .call_with_view = Protected.call };
    var vm: State = .{};
    try std.testing.expectError(error.HostRejected, vm.run("host.send([]);", host));
    try std.testing.expectEqual(@as(usize, 0), count);
    try std.testing.expectError(error.HostRejected, vm.run("host.receive();", host));
    try std.testing.expectEqual(@as(usize, 1), count);
    try std.testing.expectError(error.ObjectLimit, vm.run("for(let i=0; i<25; i++) {let tmp=[];}", null));
    try std.testing.expectEqual(@as(u16, 0), vm.objects.object_count);
    try std.testing.expectError(error.PropertyLimit, vm.run("const a=[];for(let i=0;i<129;i++) {a[i]=i;}", null));
    try std.testing.expectEqual(@as(u16, 0), vm.objects.property_count);
}

test "blocked object coercions, method dispatch and magic proto writes cannot become host effects" {
    var vm: State = .{};
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("let a={};a.__proto__=null;", null));
    try std.testing.expectEqual(@as(f64, 0), (try vm.run("Number([]);", null)).number);
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("let a=[];a.toLocaleString();", null));
    const x = try vm.run("let a={['__proto__']:123};a.__proto__===123 && Object.hasOwn(a,'__proto__');", null);
    try std.testing.expect(x.boolean);
}

test "delete preserves array length and refuses nonconfigurable length in strict mode" {
    var vm: State = .{};
    const x = try vm.run(
        "const a=[1,2]; const o={x:undefined}; (delete a[0]) && !(0 in a) && a.length===2 " ++
            "&& !delete a.length && !!Object.hasOwn(o,'x') && delete o.x && !Object.hasOwn(o,'x');",
        null,
    );
    try std.testing.expect(x.boolean);
    try std.testing.expectError(error.InvalidOperands, vm.run("'use strict';delete a.length;", null));
    try std.testing.expectError(error.InvalidSyntax, vm.run("'use strict';delete (a);", null));
}

test "ordinary Error constructor brands and throws an actual record" {
    var vm: State = .{};
    const value = try vm.run(
        "const sentinel={code:7}; let ok=false; " ++
            "try{throw new TypeError('denied',{cause:sentinel});}" ++
            "catch(e){ok=e.name==='TypeError' && e.message==='denied' && e.cause===sentinel && e.toString()==='TypeError: denied';}" ++
            "ok && (new Error()).message==='' && !Object.hasOwn(Error(),'message') && String(new RangeError(2))==='RangeError: 2';",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "legacy Test262Error is confined to isolation and an entered throw cannot pass" {
    var state: State = .{};
    var ctx: u8 = 0;
    const harness: Host = .{ .ctx = &ctx, .test262_errors = true };
    try std.testing.expectError(error.MissingBinding, state.run("new Test262Error('test only');", null));
    try std.testing.expect((try state.run("if(false) throw new Test262Error('unreached'); true;", harness)).boolean);
    try std.testing.expectError(error.ScriptThrow, state.run("if(true) throw new Test262Error('did not pass');", harness));
    try std.testing.expect((try state.run(
        "let good=false;try{throw new Test262Error('denied');}" ++
            "catch(e){good=e.name===undefined && e.message==='denied' && e.toString()==='Test262Error: denied';} good;",
        harness,
    )).boolean);
}

test "array lookup covers tagged equality, holes, NaN and explicit optional positions" {
    var vm: State = .{};
    const result = try vm.run(
        "const z={};const a=[,undefined,NaN,z,1,1]; " ++
            "a.at(-1)===1 && a.at(-7)===undefined && a.indexOf(undefined)===1 && " ++
            "a.indexOf(NaN)===-1 && a.includes(NaN) && Array(1).includes(undefined) && " ++
            "a.lastIndexOf(1)===5 && a.lastIndexOf(1,undefined)===-1 && a.indexOf(z)===3;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "array methods construct and copy sparse results without flattening records or mutating input" {
    var vm: State = .{};
    const result = try vm.run(
        "const a=new Array(3); const o={v:1}; a[1]=o; " ++
            "const b=a.slice(-2).concat(Array.of(9),o); " ++
            "b.length===4 && b[0]===o && !(1 in b) && b[2]===9 && b[3]===o && a.length===3 && !(0 in a);",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "array mutations preserve aliases, hole shape and overlap order" {
    var vm: State = .{};
    const result = try vm.run(
        "const a=[1,,3]; const b=a; a.unshift(8); a.push(9); " ++
            "let valid=(a.shift()===8 && a.pop()===9 && a.reverse()===b && !(1 in b)); " ++
            "a.copyWithin(1,0,2); a.fill(7,2); " ++
            "valid && a.join(':')==='3:3:7' && a.toString()==='3,3,7';",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "borrowed array lookups support own-data array-like records without crossing the host seam" {
    var vm: State = .{};
    const value = try vm.run(
        "const object={length:3,1:undefined,2:5}; " ++
            "typeof Array.prototype.at==='function' && typeof Array==='function' && " ++
            "Array.prototype.indexOf.call(object,undefined)===1 && " ++
            "Array.prototype.at.call(object,-1)===5 && Array.prototype.join.call(object,':')==='::5';",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "failed greedy mutation and unsupported dispatch are transactional" {
    var vm: State = .{};
    _ = try vm.run("const a=[1,2,3];", null);
    try std.testing.expectError(error.ScriptThrow, vm.run("a.shift(); a.fill(8); throw 9;", null));
    try std.testing.expectEqualStrings("1,2,3", (try vm.run("a.join();", null)).string.slice());
    try std.testing.expectError(error.WorkLimit, vm.runBudget("a.length=10000; a.reverse();", null, 100));
    try std.testing.expectEqual(@as(f64, 3), (try vm.run("a.length;", null)).number);
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("a.push=1; a.push(5);", null));
}

test "disabled fixture global cannot evaluate an argument in the real host" {
    const Callback = struct {
        fn run(ctx: *anyopaque, _: []const u8, _: []const Value) ?Value {
            const count: *usize = @ptrCast(@alignCast(ctx));
            count.* += 1;
            return .undefined;
        }
    };
    var vm: State = .{};
    var count: usize = 0;
    const host: Host = .{ .ctx = &count, .call = Callback.run };
    try std.testing.expectError(error.MissingBinding, vm.run("new Test262Error(host.write());", host));
    try std.testing.expectError(error.MissingBinding, vm.run("Test262Error(host.write());", host));
    try std.testing.expectEqual(@as(usize, 0), count);
}

test "first-class closure identity and shared lexical cells survive return and shadow caller locals" {
    var vm: State = .{};
    const result = try vm.run(
        "function counter(seed){let n=seed;return {inc:()=>++n,read:function(){return n;}};} " ++
            "function run(n,f){return f();} const a=counter(1), b=counter(10);" ++
            "const alias=a.inc;alias===a.inc && a.inc!==b.inc && run(99,alias)===2 && a.read()===2 && b.read()===10 && a.inc()===3;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "callables from prior transactions cannot access recycled source or local callback capabilities" {
    const Callback = struct {
        fn run(_: *anyopaque, _: []const u8, _: []const Value) ?Value {
            return .undefined;
        }
    };
    var vm: State = .{};
    var ctx: u8 = 0;
    const host: Host = .{ .ctx = &ctx, .call = Callback.run };
    try std.testing.expectError(error.HostRejected, vm.run("host.write(()=>7);", host));
    _ = try vm.run("const saved=[()=>1];", null);
    try std.testing.expectError(error.ExpiredCallable, vm.run("saved[0]();", null));
}

test "function expressions recurse by internal name and strict this is caller-selected" {
    var vm: State = .{};
    const result = try vm.run(
        "const f=function inside(n){return n<2?1:n*inside(n-1);}; " ++
            "const user={n:3, run:function(){'use strict';return (()=>this.n)();}};" ++
            "f(4)===24 && typeof inside==='undefined' && user.run()===3 && " ++
            "(function(){'use strict';return this;})()===undefined;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "let loop callback captures get a different cell per iteration" {
    var vm: State = .{};
    const result = try vm.run(
        "let out=[]; for(let i=0;i<3;i++)out.push(()=>i);out[0]()===0 && out[1]()===1 && out[2]()===2;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "array callbacks snapshot length and observe mutations with correct hole treatment" {
    var vm: State = .{};
    const result = try vm.run(
        "const from=[1,,3,4]; const thisArg={delta:2}; const out=from.map(function(x,i,a){ " ++
            "if(i===0){a[1]=8;delete a[2];a.push(9);} return this.delta+x;},thisArg); " ++
            "out.length===4 && out[0]===3 && out[1]===10 && !(2 in out) && out[3]===6 && from[4]===9 && " ++
            "from.findIndex(x=>x===undefined)===2 && from.findLastIndex(x=>x<9)===3;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "array early exits, reducers and callback throw behavior stay internal to the VM" {
    var vm: State = .{};
    const result = try vm.run(
        "const a=[1,2,,3];let visits=0;const f=a.filter(x=>x>1);const skip=a.some(x=>{visits++;return x===2;}); " ++
            "const sum=a.reduce((acc,v,i,self)=>acc+v+i+self.length,0); let thrown=false;" ++
            "try{a.forEach(x=>{if(x===2)throw 7;});}catch(e){thrown=e===7;}" ++
            "f.length===2 && f[0]===2 && f[1]===3 && skip && visits===2 && sum===22 && " ++
            "a.reduceRight((acc,v)=>acc-v)===0 && a.every(x=>x>0) && thrown;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "canonical UTF-16 preserves isolated halves, joins pairs and never leaks to ordinary host" {
    var state: State = .{};
    const result = try state.run("var h = '\\uD83D'; var l = '\\u{DC1D}'; " ++
        "(h+l)==='🐝' && '\\uD83D\\uDC1D'==='🐝' && h.length===1 && " ++
        "'🐝'.charAt(0)===h && '🐝'[1]===l && '🐝'.at(-1)===l && " ++
        "'🐝'.slice(0,1)===h && '🐝'.substring(1,2)===l && '🐝'.indexOf(l)===1 && " ++
        "'🐝'.concat(h,l)==='🐝🐝' && h.codePointAt(0)===55357 && " ++
        "'🐝'.codePointAt(0)===128029 && '🐝'.codePointAt(1)===56349 && 'あ'<h;", null);
    try std.testing.expect(result == .boolean and result.boolean);
    const isolated = try state.run("h", null);
    try std.testing.expectError(error.InvalidString, isolated.string.utf8());
    try std.testing.expectError(error.InvalidString, String.init("\xed\xa0\x80"));
    const Guard = struct {
        fn receive(ctx: *anyopaque, _: []const u8, _: []const Value) ?Value {
            const seen: *bool = @ptrCast(@alignCast(ctx));
            seen.* = true;
            return .undefined;
        }
    };
    var seen = false;
    try std.testing.expectError(error.HostRejected, state.run("externalSink(h);", .{ .ctx = &seen, .call = Guard.receive }));
    try std.testing.expect(!seen);
    _ = try state.run("externalSink(h + l);", .{ .ctx = &seen, .call = Guard.receive });
    try std.testing.expect(seen);
}

test "String static construction and well-formed projection operate on real code units" {
    var state: State = .{};
    const flags = try state.run(
        \\String.fromCharCode(65537, -65535, NaN) === '\u0001\u0001\u0000' &&
        \\String.fromCharCode(55357, 56349) === '🐝' &&
        \\String.fromCodePoint(128029) === '🐝' &&
        \\!String.fromCodePoint(0xD800).isWellFormed() &&
        \\String.fromCharCode(0xD800).toWellFormed() === '�' &&
        \\('🐝' + '\uD800').toWellFormed() === '🐝�';
    , null);
    try std.testing.expect(flags == .boolean and flags.boolean);
    const caught = try state.run(
        \\var ok = 0;
        \\try { String.fromCodePoint(3.5); } catch (err) { if (err instanceof RangeError) ok += 1; }
        \\try { String.fromCharCode(2n); } catch (err) { if (err instanceof TypeError) ok += 1; }
        \\ok === 2;
    , null);
    try std.testing.expect(caught == .boolean and caught.boolean);
}

test "String padding truncates and joins surrogate units without altering empty fills" {
    var state: State = .{};
    const result = try state.run(
        \\'é'.padStart(4, '🐝') === '🐝\uD83Dé' &&
        \\'\uD83D'.padEnd(2, '\uDC1D') === '🐝' &&
        \\'a'.padEnd(4) === 'a   ' && 'a'.padStart(Infinity, '') === 'a' &&
        \\'abc'.padEnd(-1) === 'abc';
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "fixture array comparisons see holes and SameValue but expose no heap object" {
    const callback = struct {
        fn verdict(ctx: *anyopaque, passed: bool) bool {
            const counter: *usize = @ptrCast(@alignCast(ctx));
            counter.* += 1;
            return passed;
        }
    }.verdict;
    var state: State = .{};
    var n: usize = 0;
    const host: Host = .{ .ctx = &n, .fixture_heap_verdict = callback };
    try std.testing.expectError(error.HostRejected, state.run("assert.compareArray([], []);", null));
    const value = try state.run(
        "var datum={kind:3}; assert.compareArray([,NaN,1n,datum],[undefined,NaN,1n,datum]); assert.sameValue(datum,datum); assert.notSameValue(datum,{}); " ++
            "compareArray([0],[-0])===false && compareArray([],[])===true;",
        host,
    );
    try std.testing.expect(value == .boolean and value.boolean and n == 3);
    try std.testing.expectError(error.HostRejected, state.run("assert.compareArray([0],[-0]);", host));
    try std.testing.expectEqual(@as(usize, 4), n);
}
test "function-body declarations hoist with lexical captures and sibling recursion" {
    var vm: State = .{};
    const result = try vm.run(
        "function outer(x){return one(4);function one(n){return n===0?x:two(n-1);}function two(n){return one(n-1);}}outer(7);",
        null,
    );
    try std.testing.expectEqual(@as(f64, 7), result.number);
}

test "direct arguments reads match mapped sloppy parameters and strict unmapped arguments" {
    var vm: State = .{};
    const result = try vm.run(
        "function sloppy(n){n=9;return arguments.length===2 && arguments[0]===9 && arguments[1]===3;}" ++
            "function strict(n){'use strict';n=9;return arguments[0]===2;} " ++
            "sloppy(2,3) && strict(2) && Array.prototype.map.length===1 && Array.prototype.filter.name==='filter';",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "sloppy array callback treats callable thisArg as the supplied object identity" {
    var vm: State = .{};
    const result = try vm.run(
        "const receiver=function(){};[1].some(function(){return this===receiver;},receiver);",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "combined wrapper, String built-in and callable identities use genuine semantics" {
    var state: State = .{};
    const v = try state.run(
        "const f=x=>x+1, n=new Number(65); const error=new TypeError('x');" ++
            "Object(f)===f && (f instanceof Object) && error instanceof Error && !(error instanceof RangeError) && " ++
            "String.fromCharCode(n)==='A' && [n].map(x=>f(+x))[0]===66;",
        null,
    );
    try std.testing.expect(v.boolean);
}

test "sloppy observable primitive this is a fresh native wrapper per invocation" {
    var vm: State = .{};
    const value = try vm.run(
        "const wrappers=[1,2].map(function(){const lexical=()=>this;return lexical();},false);" ++
            "wrappers[0]!==wrappers[1] && wrappers[0].valueOf()===false && " ++
            "[1].every(function(){return this.valueOf()===101 && typeof this==='object';},101) && " ++
            "[1].every(function(){return this.valueOf()==='abc' && this.length===3;},'abc') && " ++
            "[1].some(function(){'use strict';return this===false;},false);",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "an unused sloppy thisArg does not exhaust object storage" {
    var vm: State = .{};
    const value = try vm.run(
        "const inputs=[];for(let n=0;n<48;n++)inputs.push(n);" ++
            "inputs.reduce((sum,v)=>sum+v,0)===1128 && inputs.every(function(v){return v>=0;},true);",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "array copy-by-change densifies holes but splice preserves them" {
    var vm: State = .{};
    const result = try vm.run(
        "const a=[,1,,3];const b=a.toReversed();const c=a.toSpliced(1,1,8,9);" ++
            "const d=a.with(-1,7);const removed=a.splice(0,2,5);" ++
            "(0 in b) && (3 in b) && b[0]===3 && b[3]===undefined && " ++
            "c.length===5 && (0 in c) && c[1]===8 && c[2]===9 && c[4]===3 && " ++
            "d[3]===7 && (0 in d) && removed.length===2 && !(0 in removed) && removed[1]===1 && a[0]===5 && !(1 in a) && a[2]===3;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "sort is stable, notices neither newly gathered values nor holes during comparisons" {
    var vm: State = .{};
    const result = try vm.run(
        "const first={n:1,i:'a'}, second={n:1,i:'b'};const a=[second,,first,{n:0}];" ++
            "const sorted=a.toSorted((x,y)=>x.n-y.n);const inplace=a.sort((x,y)=>x.n-y.n);" ++
            "const lexical=[2,10,1].sort();sorted[1]===second && sorted[2]===first && " ++
            "(3 in sorted) && sorted[3]===undefined && !(3 in a) && a===inplace && lexical.join() === '1,10,2';",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "flat handles actual nested arrays, and flatMap flattens exactly one level" {
    var vm: State = .{};
    const result = try vm.run(
        "const flat=[1,,[2,,[3]]].flat(2);const mapped=[1,,2].flatMap(x=>[[x],x]);" ++
            "flat.join()==='1,2,3' && mapped.length===4 && Array.isArray(mapped[0]) && mapped[2][0]===2 && mapped[3]===2;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "borrowed array iteration reads virtual String code units, not code points" {
    var vm: State = .{};
    const result = try vm.run(
        "const chars=Array.prototype.map.call('A😀',c=>c.charCodeAt(0));" ++
            "chars.length===3 && chars[0]===65 && chars[1]===55357 && chars[2]===56832 && " ++
            "Array.prototype.filter.call(new String('ab'),x=>x==='b').join()==='b';",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "isolated assert.throws tests actual exact brands and does not turn fuel refusal into a pass" {
    const Verdict = struct {
        fn callback(ctx: *anyopaque, pass: bool) bool {
            const calls: *usize = @ptrCast(@alignCast(ctx));
            calls.* += 1;
            return pass;
        }
    };
    var vm: State = .{};
    var calls: usize = 0;
    const profile: Host = .{ .ctx = &calls, .fixture_heap_verdict = Verdict.callback };
    _ = try vm.run("assert.throws(TypeError,()=>[1].map(7));assert.throws(TypeError,()=>Array.prototype.reduce.call(null,()=>1));", profile);
    try std.testing.expectEqual(@as(usize, 2), calls);
    try std.testing.expectError(error.HostRejected, vm.run("assert.throws(Error,()=>{throw new TypeError();});", profile));
    try std.testing.expectEqual(@as(usize, 3), calls);
    try std.testing.expectError(error.WorkLimit, vm.runBudget("assert.throws(Error,()=>{while(true){}});", profile, 50));
    try std.testing.expectEqual(@as(usize, 3), calls);
    try std.testing.expectError(error.HostRejected, vm.run("assert.throws(TypeError,()=>{throw new TypeError();});", null));
    const value = try vm.run("const A=TypeError; const e=A('bad'); typeof A==='function' && A.name==='TypeError' && e.name==='TypeError';", null);
    try std.testing.expect(value.boolean);
}

test "own data descriptor defaults, partial updates, copy independence and own-only observation" {
    var vm: State = .{};
    const result = try vm.run(
        "let o={base:1};const original=Object.getOwnPropertyDescriptor(o,'base');" ++
            "const result=Object.defineProperty(o,'new',{});" ++
            "Object.defineProperty(o,'base',{value:2});" ++
            "const a=Object.getOwnPropertyDescriptor(o,'new');" ++
            "const b=Object.getOwnPropertyDescriptor(o,'base');" ++
            "original.value=100;" ++
            "result===o && a.value===undefined && !a.writable && !a.enumerable && !a.configurable " ++
            "&& o.base===2 && b.value===2 && b.writable && b.enumerable && b.configurable " ++
            "&& Object.getOwnPropertyDescriptor(o,'toString')===undefined && !Object.hasOwn(a,'get') " ++
            "&& Object.prototype.propertyIsEnumerable.call(o,'base') && !Object.prototype.propertyIsEnumerable.call(o,'new');",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "ordinary nonwritable writes and nonconfigurable deletes differ in strict/sloppy mode" {
    var vm: State = .{};
    const result = try vm.run(
        "let o={};Object.defineProperty(o,'x',{value:4});" ++
            "const assignment=(o.x=9);const removed=delete o.x;" ++
            "function strictSet(){'use strict';o.x=13;}" ++
            "function strictDelete(){'use strict';delete o.x;}" ++
            "let s=false;let d=false;try{strictSet();}catch(e){s=e.name==='TypeError';}" ++
            "try{strictDelete();}catch(e){d=e.name==='TypeError';}" ++
            "assignment===9 && !removed && s && d && o.x===4;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "descriptor transition boundaries use ECMAScript SameValue without mutation on failure" {
    var vm: State = .{};
    const result = try vm.run(
        "let o={};Object.defineProperty(o,'n',{value:NaN});Object.defineProperty(o,'n',{value:NaN});" ++
            "Object.defineProperty(o,'z',{value:-0,writable:true});Object.defineProperty(o,'z',{value:-0,writable:false});" ++
            "let failed=0;try{Object.defineProperty(o,'z',{value:0});}catch(e){if(e.name==='TypeError')failed+=1;}" ++
            "try{Object.defineProperty(o,'z',{writable:true});}catch(e){if(e.name==='TypeError')failed+=1;}" ++
            "try{Object.defineProperty(o,'z',{enumerable:true});}catch(e){if(e.name==='TypeError')failed+=1;}" ++
            "try{Object.defineProperty(o,'z',{configurable:true});}catch(e){if(e.name==='TypeError')failed+=1;}" ++
            "Object.defineProperty(o,'p',{value:4,configurable:'yes'});Object.defineProperty(o,'p',{enumerable:true});" ++
            "const p=Object.getOwnPropertyDescriptor(o,'p');const z=Object.getOwnPropertyDescriptor(o,'z');" ++
            "failed===4 && Object.is(z.value,-0) && !z.writable && !z.enumerable && !z.configurable " ++
            "&& p.value===4 && !p.writable && p.enumerable && p.configurable && delete o.p && !Object.hasOwn(o,'p');",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "descriptor scope refuses accessors and array exotics with transactional rollback" {
    var vm: State = .{};
    _ = try vm.run("let ordinary={x:1};let a=[1];", null);
    try std.testing.expectError(error.ScriptThrow, vm.run("ordinary.x=2;Object.defineProperty(ordinary,'x',{get:4});", null));
    try std.testing.expectError(error.ScriptThrow, vm.run("Object.defineProperty(a,'length',{configurable:true});", null));
    try std.testing.expect((try vm.run("ordinary.x===1 && a.length===1;", null)).boolean);
}

test "ordinary prototype chains preserve inherited data, native identity, and owner attributes" {
    var vm: State = .{};
    const result = try vm.run(
        "const proto={x:1};Object.defineProperty(proto,'readonly',{value:2}); " ++
            "const obj=Object.create(proto); obj.readonly=9; obj.x=3; " ++
            "proto.isPrototypeOf(obj) && Object.getPrototypeOf(obj)===proto && Object.getPrototypeOf(proto)===Object.prototype && " ++
            "obj.readonly===2 && !Object.hasOwn(obj,'readonly') && ('readonly' in obj) && obj.hasOwnProperty('x') && " ++
            "obj.propertyIsEnumerable('x') && !obj.propertyIsEnumerable('readonly') && Object.getPrototypeOf(Object.prototype)===null;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "prototype mutation rejects cycles, non-extensible changes, and Object prototype changes" {
    var vm: State = .{};
    const result = try vm.run(
        "const a={},b={};Object.setPrototypeOf(a,b);let count=0;" ++
            "try{Object.setPrototypeOf(b,a);}catch(e){if(e.name==='TypeError')count++;}" ++
            "Object.preventExtensions(a);Object.setPrototypeOf(a,b);" ++
            "try{Object.setPrototypeOf(a,null);}catch(e){if(e.name==='TypeError')count++;}" ++
            "try{Object.setPrototypeOf(Object.prototype,{});}catch(e){if(e.name==='TypeError')count++;}" ++
            "const naked=Object.create(null);naked.__proto__=4;" ++
            "count===3 && Object.getPrototypeOf(a)===b && Object.getPrototypeOf(naked)===null && " ++
            "naked.__proto__===4 && !('toString' in naked);",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "array methods are genuine native callable identities that can be borrowed or stored" {
    var vm: State = .{};
    const result = try vm.run(
        "const proto=Array.prototype, data=Object.create({1:7});data.length=3;" ++
            "data.findIndex=proto.findIndex;const f=proto.indexOf;const ar=[1];" ++
            "Object.getPrototypeOf(ar)===proto && Array.isArray(proto) && ar.indexOf===f && " ++
            "data.findIndex(v=>v===7)===1 && f.call(data,7)===1 && f.apply(data,[7])===1 && " ++
            "proto.indexOf.name==='indexOf' && !proto.propertyIsEnumerable('indexOf');",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "Object.create descriptors find inherited fields and new properties keep their specified attributes" {
    var vm: State = .{};
    const value = try vm.run(
        "const data=Object.create({value:7,writable:true});" ++
            "const o=Object.create(null,{x:data});o.x=9;" ++
            "o.x===9 && !Object.getOwnPropertyDescriptor(o,'x').enumerable && Object.getPrototypeOf(o)===null;",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "Array.from distinguishes iterator code points from indexed UTF16 and snapshots only array-likes" {
    var vm: State = .{};
    const value = try vm.run(
        "const str=Array.from('X😀', (v,i)=>v+i);const object=Object.create({1:5});object.length=2;" ++
            "const arr=[1,2];const out=Array.from(arr,(v,i)=>{if(i===0)arr.push(3);return v*2;});" ++
            "const like=Array.from(object,function(v,i){object.length=0;return i===0?this.delta:v;},{delta:7});" ++
            "str.length===2 && str[1]==='😀1' && out.join()==='2,4,6' && like.join()==='7,5' && " ++
            "Array.from(Array(2)).hasOwnProperty(0);",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "Object values and entries enumerate own keys in integer and insertion order" {
    var vm: State = .{};
    const value = try vm.run(
        "const o=Object.create({hiddenFromOwn:1});o.b=2;o[10]=3;o[1]=4;o.a=5; " ++
            "Object.defineProperty(o,'nonenum',{value:7});const values=Object.values(o), entries=Object.entries(o);" ++
            "values.join()==='4,3,2,5' && entries[0][0]==='1' && entries[2][0]==='b' && entries[3][1]===5 && " ++
            "Object.values('aβ').join()==='a,β' && Object.entries([,9])[0][0]==='1';",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "intrinsic instanceof checks actual prototypes rather than Array brand" {
    var vm: State = .{};
    const value = try vm.run(
        "const actual=[];const imitation=Object.create(Array.prototype);const naked=Object.create(null);" ++
            "actual instanceof Array && imitation instanceof Array && !Array.isArray(imitation) && " ++
            "!(Array.prototype instanceof Array) && !(naked instanceof Object) && (Array.prototype instanceof Object);",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "literal split uses UTF-16 units, explicit limits and real own-array holes" {
    var state: State = .{};
    const actual = try state.run(
        \\const cells = '🐝'.split('');
        \\const stripes = 'a--b--'.split('--');
        \\const borrowed = String.prototype.split.call(1232, '2', 2);
        \\cells.length===2 && cells[0]==='\uD83D' && cells[1]==='\uDC1D' &&
        \\stripes.length===3 && stripes[0]==='a' && stripes[1]==='b' && stripes[2]==='' &&
        \\borrowed.length===2 && borrowed[0]==='1' && borrowed[1]==='3' &&
        \\''.split('').length===0 && ''.split('x').length===1 &&
        \\'x'.split(undefined,0).length===0;
    , null);
    try std.testing.expect(actual == .boolean and actual.boolean);
}

test "literal replacements use UTF-16 positions, exact substitutions and VM callback values" {
    var state: State = .{};
    const actual = try state.run(
        \\let trace='';
        \\const got = '🐝aa'.replaceAll('a', (part,pos,text) => { trace+=pos; return part+text.length; });
        \\got==='🐝a4a4' && trace==='23' && 'foo'.replace('o','[$`][$&][$\'][$$]')==="f[f][o][o][$]o" &&
        \\'ab'.replaceAll('','-')==='-a-b-' && 'ab'.replaceAll('a','$1$0$<v>')==='$1$0$<v>b' &&
        \\'🐝🐝'.replaceAll('\uDC1D','x')==='\uD83Dx\uD83Dx';
    , null);
    try std.testing.expect(actual == .boolean and actual.boolean);
}

test "default case conversion is culture independent and respects full Unicode mappings" {
    var state: State = .{};
    const result = try state.run(
        \\'ΟΣ ΣΑ AΣ́! İ'.toLowerCase()==='ος σα aς́! i̇' &&
        \\String.prototype.toUpperCase.call('Straße ﬃ 𐐨')==='STRASSE FFI 𐐀' &&
        \\'Ω🐝ab'.substr(-3,2)==='\uDC1Da';
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "String method metadata carries alias names and specified arities" {
    var state: State = .{};
    const result = try state.run("String.length===1 && typeof String.fromCharCode==='function' && typeof String.prototype.split==='function' && " ++
        "String.prototype.split.length===2 && String.prototype.trimLeft.name==='trimStart' && " ++
        "String.prototype.trimEnd.length===0 && String.prototype.substr.name==='substr' && String.fromCodePoint.length===1;", null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "Number decimal formatting coerces live own methods before nonfinite selection" {
    var vm: State = .{};
    const v = try vm.run(
        \\let count=0;
        \\let arg={n:2,valueOf:function(){count+=1;return this.n;}};
        \\let fallback={valueOf:function(){return this;},toString:function(){return "1";}};
        \\let abrupt={valueOf:function(){throw new Error("digits");}};
        \\let failed=false;
        \\try{NaN.toExponential(abrupt);}catch(e){failed=e.message==="digits";}
        \\NaN.toPrecision(arg)==="NaN" && count===1 && failed &&
        \\new Number(1.25).toFixed(fallback)==="1.3" && (123.456).toPrecision([2])==="1.2e+2";
    , null);
    try std.testing.expect(v == .boolean and v.boolean);
}

test "own accessor descriptors preserve callable identity, receiver, and a setter-free strict TypeError" {
    var vm: State = .{};
    const result = try vm.run(
        "const o={base:3};function get(){return this.base;}function set(input){this.base=input+1;}" ++
            "Object.defineProperty(o,'x',{get:get,set:set,enumerable:true});const d=Object.getOwnPropertyDescriptor(o,'x');" ++
            "o.x=7;let denied=false;try{Object.defineProperty(o,'x',{get:function(){return 0;}});}catch(e){denied=e.name==='TypeError';}" ++
            "Object.defineProperty(o,'x',{get:get});Object.defineProperty(o,'readonly',{get:get});" ++
            "function strictWrite(t){'use strict';t.readonly=1;}let caught=false;try{strictWrite(o);}catch(e){caught=e.name==='TypeError';}" ++
            "o.base===8&&o.x===8&&d.get===get&&d.set===set&&!d.hasOwnProperty('value')&&d.enumerable&&denied&&caught;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "configurable accessor to data conversions and descriptor getter observation use normal execution" {
    var vm: State = .{};
    const result = try vm.run(
        "const o={};const descriptors={};let count=0;function descriptor(){count+=1;return {value:6,configurable:true};}" ++
            "Object.defineProperty(descriptors,'key',{get:descriptor,enumerable:true});Object.defineProperties(o,descriptors);" ++
            "Object.defineProperty(o,'key',{get:function(){return 9;}});const accessor=o.key===9;" ++
            "Object.defineProperty(o,'key',{value:7});const d=Object.getOwnPropertyDescriptor(o,'key');" ++
            "count===1&&accessor&&o.key===7&&d.value===7&&!d.writable&&!d.hasOwnProperty('get');",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "inherited accessor preserves receiver and own check is side-effect free" {
    var state: State = .{};
    const result = try state.run(
        "let reads=0; const p={}; Object.defineProperty(p,'v',{get:function(){reads++;return this.data;},set:function(x){this.data=x;}}); " ++
            "const o=Object.create(p); o.v=18; const own=Object.hasOwn(o,'v'); const yes=('v' in o); " ++
            "reads===0 && !own && yes && o.v===18 && reads===1 && Object.getOwnPropertyDescriptor(p,'v').get!==undefined;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "Reflect ordinary get and set use the real target and explicit receiver" {
    try expectBool(
        "const p={base:1};const r={base:5};" ++
            "Object.defineProperty(p,'v',{get:function(){return this.base;},set:function(v){this.base=v;}});" ++
            "Reflect.get(p,'v')===1 && Reflect.get(p,'v',r)===5 && Reflect.set(p,'v',9,r) && r.base===9 && p.base===1;",
        true,
    );
}

test "Reflect ordinary internal refusals are false without swallowing abrupt conversion" {
    try expectBool(
        "const o={};Object.defineProperty(o,'x',{value:1});Reflect.preventExtensions(o);" ++
            "let abrupt=false;try{Reflect.defineProperty(o,'x',1);}catch(e){abrupt=e.name==='TypeError';}" ++
            "abrupt && !Reflect.set(o,'x',3) && !Reflect.defineProperty(o,'x',{value:2}) && !Reflect.deleteProperty(o,'x')" ++
            " && !Reflect.set(o,'new',7) && !Reflect.isExtensible(o) && Reflect.get(o,'x')===1;",
        true,
    );
}

fn expectBool(source: []const u8, expected: bool) !void {
    var vm: State = .{};
    const result = try vm.run(source, null);
    try std.testing.expect(result == .boolean and result.boolean == expected);
}

test "Reflect namespace properties are real mutable ordinary own properties" {
    try expectBool(
        "const copy=Reflect;const g=Reflect.get;const d=Object.getOwnPropertyDescriptor(Reflect,'get');" ++
            "const name=g({one:1},'one');Object.defineProperty(Reflect,'get',{value:function(){return 7;}});" ++
            "copy===Reflect && typeof Reflect==='object' && d.value===g && !d.enumerable && d.writable && d.configurable " ++
            "&& name===1 && Reflect.get({},'none')===7;",
        true,
    );
}

test "property key coercion invokes ordinary methods at the correct time" {
    try expectBool(
        "let seen=0;const key={toString:function(){seen+=1;return 'a';},valueOf:function(){seen+=10;return 'b';}};" ++
            "const o={a:3};const v=Reflect.get(o,key);let caught=false;" ++
            "try{Reflect.get(o,{toString:function(){throw new TypeError();}});}catch(e){caught=e.name==='TypeError';}" ++
            "caught && seen===1 && v===3;",
        true,
    );
}

test "Reflect methods expose genuine independently mutable own descriptors" {
    try expectBool(
        "const g=Reflect.get;const l=Object.getOwnPropertyDescriptor(g,'length');" ++
            "Object.defineProperty(g,'name',{value:'get-new'}); " ++
            "l.value===2&&!l.enumerable&&!l.writable&&l.configurable&&Reflect.get.name==='get-new' " ++
            "&& Reflect.has.name==='has'&&Reflect.get({x:1},'x')===1;",
        true,
    );
}

test "Map and Set SameValueZero distinguish string and object identity and normalize signed zero" {
    var vm: State = .{};
    const v = try vm.run(
        \\let k = {};
        \\let m = new Map([[NaN, 1], [-0, 2], [k, 3], ["0", 4]]);
        \\let s = new Set([NaN, NaN, -0, 0, k]);
        \\m.size === 4 && m.get(0/0) === 1 && m.get(0) === 2 && m.get(k) === 3 &&
        \\m.get({}) === undefined && m.get("0") === 4 && s.size === 3 && s.has(NaN) &&
        \\s.has(-0) && s.has(k) && !s.has({});
    , null);
    try std.testing.expect(v == .boolean and v.boolean);
}

test "Map forEach uses live order, preserves updated slots, and revisits re-added keys" {
    var vm: State = .{};
    const v = try vm.run(
        \\let m = new Map([[1, "a"], [2, "b"], [3, "c"]]);
        \\let out = "";
        \\let moved = false;
        \\m.forEach(function(v,k,s) {
        \\    out += v;
        \\    if (k === 1 && !moved) {
        \\        moved = true; s.delete(2); s.set(3,"C"); s.delete(1); s.set(1,"A");
        \\    }
        \\});
        \\out === "aCA" && m.size === 2;
    , null);
    try std.testing.expect(v == .boolean and v.boolean);
}

test "collection state rolls back and live BigInt key and value rebase between evaluations" {
    var vm: State = .{};
    _ = try vm.run("let m = new Map(); m.set(100000000000000001n, 200000000000000002n);", null);
    try std.testing.expectError(error.ScriptThrow, vm.run("m.clear(); throw new TypeError();", null));
    const v = try vm.run("m.get(100000000000000001n) === 200000000000000002n && m.size === 1;", null);
    try std.testing.expect(v == .boolean and v.boolean);
}

test "native collection methods require the correct internal brand" {
    var vm: State = .{};
    const v = try vm.run(
        \\let m = new Map();
        \\let s = new Set();
        \\let failures = 0;
        \\try { Map.prototype.get.call(s, 0); } catch(e) { if (e instanceof TypeError) failures += 1; }
        \\try { Set.prototype.clear.call({}); } catch(e) { if (e instanceof TypeError) failures += 1; }
        \\try { Map(); } catch(e) { if (e instanceof TypeError) failures += 1; }
        \\m.set("a", 1) === m && s.add("a") === s && failures === 3;
    , null);
    try std.testing.expect(v == .boolean and v.boolean);
}

test "for-of rechecks live array length, reads sparse holes, and preserves loop completion" {
    var vm: State = .{};
    const result = try vm.run(
        \\var a = [1,,3];
        \\var trace = "";
        \\for (const item of a) {
        \\    if (item === 1) a.push(4);
        \\    if (item === undefined) { trace += "_"; continue; }
        \\    trace += item;
        \\}
        \\trace === "1_34";
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "for-of iterates strings by code point and keeps lone UTF-16 units" {
    var vm: State = .{};
    const result = try vm.run(
        \\var out = [];
        \\for (let item of "a\uD83D\uDE00\uD800b") out.push(item);
        \\out.length === 4 && out[1].length === 2 && out[2].charCodeAt(0) === 55296;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "for-in combines ordered own and prototype properties without revealing a shadowed name" {
    var vm: State = .{};
    const result = try vm.run(
        \\var proto = {x:1, inherited:2};
        \\var o = Object.create(proto);
        \\o["2"] = 1;
        \\o["1"] = 1;
        \\Object.defineProperty(o,"x",{value:3, enumerable:false});
        \\o.last = 4;
        \\var trace = "";
        \\for (var key in o) {
        \\    trace += key + ",";
        \\    if (key === "1") delete o[2];
        \\}
        \\trace === "1,last,inherited," && key === "inherited";
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "for bindings create fresh per-iteration lexical closures and replay live member references" {
    var vm: State = .{};
    const result = try vm.run(
        \\var closures = [];
        \\for (let item of [2, 4, 6]) closures.push(function() { return item; });
        \\var out = [];
        \\var at = 0;
        \\for (out[at++] of [7,8]) {}
        \\closures[0]() === 2 && closures[1]() === 4 && closures[2]() === 6 &&
        \\at === 2 && out[0] === 7 && out[1] === 8;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "for-of rejects noniterables and preserves break and return boundaries" {
    var vm: State = .{};
    const result = try vm.run(
        \\function first(a) { for (const n of a) { return n; } return 9; }
        \\var got = 0;
        \\try { for (const n of {}) { got = 9; } } catch (e) { if (e instanceof TypeError) got = 1; }
        \\for (const n of [2,3]) { got += n; break; }
        \\for (var k in null) { got = 9; }
        \\first([5,6]) === 5 && first([]) === 9 && got === 3 && k === undefined;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "for lexical RHS resolves the new uninitialized binding, not a same-named outer binding" {
    var vm: State = .{};
    const result = try vm.run(
        \\let x = 5;
        \\let failures = 0;
        \\try { for (let x of [x]) {} } catch (e) { if (e instanceof ReferenceError) failures++; }
        \\try { for (const x in function(){ return x; }()) {} } catch (e) { if (e instanceof ReferenceError) failures++; }
        \\try { for (const x of [1]) { x = 4; } } catch (e) { if (e instanceof TypeError) failures++; }
        \\x === 5 && failures === 3;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "destructuring declaration consumes real iterator order with nesting defaults holes and rest" {
    var vm: State = .{};
    const result = try vm.run(
        \\var a = [1,,undefined,[7],8,9];
        \\let [head, , d = head + 4, [inner], ...tail] = a;
        \\const [x, y] = "\uD83D\uDE00b";
        \\head === 1 && d === 5 && inner === 7 && tail.length === 2 && tail[1] === 9 && x.length === 2 && y === "b";
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "destructuring object defaults remain ordered with computed exclusions and own enumerable rest" {
    var vm: State = .{};
    const result = try vm.run(
        \\var proto = { inherited: 6 };
        \\var source = Object.create(proto);
        \\Object.defineProperty(source,"hidden",{value:7,enumerable:false});
        \\source.left = 2;
        \\source.copy = 3;
        \\let key = "left";
        \\const { [key]: x, inherited, absent = x + inherited, ...rest } = source;
        \\x === 2 && inherited === 6 && absent === 8 && rest.copy === 3 && !("hidden" in rest) && !("left" in rest) && !("inherited" in rest);
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "destructuring assignment commits real values preserves original RHS and guards TDZ" {
    var vm: State = .{};
    const result = try vm.run(
        \\let a = 0, c = 0;
        \\let input = [5, { name: 7 }];
        \\let returned = ([a, { name: c }] = input);
        \\let raised = false;
        \\try { let [x = x] = []; } catch(e) { raised = e instanceof ReferenceError; }
        \\a === 5 && c === 7 && returned === input && raised;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "destructuring array rest is dense and copies undefined after the built-in iterator ends" {
    var vm: State = .{};
    const result = try vm.run(
        \\var [n = 8, ...rest] = [undefined,,3];
        \\var [a, b = 2, c = 3] = [];
        \\n === 8 && rest.length === 2 && (0 in rest) && rest[0] === undefined && a === undefined && b + c === 5;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "destructuring loop declarations bind new nested values and capture fresh iteration cells" {
    var vm: State = .{};
    const result = try vm.run(
        \\let funcs = [];
        \\for (let [x, { y = x + 1 }] of [[1,{}],[3,{}]]) {
        \\    funcs.push(function() { return x + y; });
        \\}
        \\let value = 0;
        \\for ([value] of [[9]]) {}
        \\let tk = "";
        \\for (const [first] in {abc: 1, def: 2}) tk += first;
        \\funcs[0]() === 3 && funcs[1]() === 7 && value === 9 && tk === "ad";
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "destructuring loop RHS head names remain in temporal dead zone" {
    var vm: State = .{};
    const result = try vm.run(
        \\let x = 2;
        \\let threw = false;
        \\try { for (const {x} of [{x:x}]) {} } catch (e) { threw = e instanceof ReferenceError; }
        \\x === 2 && threw;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "patterned formals run actual nested defaults and rest in declaration, expression, and arrow" {
    var vm: State = .{};
    const result = try vm.run(
        \\function f([a, {b = a + 1}, ...tail], {n = b} = {}, ...others) {
        \\  return a + b + n + tail[0] + others[0];
        \\}
        \\let expr = function(...[a,b]) { return a + b; };
        \\let arrow = ({a}, [b = a]) => a + b;
        \\f([3,{},6], undefined, 7) === 24 && f.length === 1 &&
        \\expr(5,7) === 12 && expr.length === 0 && arrow({a:4}, []) === 8 && arrow.length === 2;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "all nonsimple formals use unmapped arguments and later bindings are native TDZ" {
    var vm: State = .{};
    const result = try vm.run(
        \\function f(a, [b], ...tail) { a = 8; b = 9; return arguments[0] === 1 && arguments[1][0] === 2 && tail[0] === 3; }
        \\function fail([a = b] = [], b = 3) {}
        \\var raised = false;
        \\try { fail(); } catch (e) { raised = e instanceof ReferenceError; }
        \\raised && f(1,[2],3);
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "default initializer captures parameter cell, body var has independent shadow" {
    var vm: State = .{};
    const result = try vm.run(
        \\function separate([x = 1] = [], get = function() { return x; }) {
        \\  var x = x + 4;
        \\  return x === 5 && get() === 1;
        \\}
        \\function shared([x]) { var x; return x; }
        \\separate() && shared([6]) === 6;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "nonsimple formals reject duplicate names, rest initializer, trailing commas and own strict directives" {
    var state: State = .{};
    try std.testing.expectError(error.InvalidSyntax, state.run("function f([a],{a}) {}", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("function f(...a = []) {}", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("function f(...a,) {}", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("function f([a]) {'use strict';}", null));
    try std.testing.expectError(error.DuplicateBinding, state.run("function f({a}) {let a;}", null));
}

test "ordinary object methods accept patterned formals and do not bind their property name locally" {
    var vm: State = .{};
    const result = try vm.run(
        \\let m = 7;
        \\let obj = {n: 5, m([a], {b=a}={}, ...tail) {
        \\  return this.n + a + b + tail[0] + m;
        \\}};
        \\obj.m([2],undefined,3) === 19 && obj.m.length === 1 && obj.m.name === "m";
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "spread uses live Array and String iteration and call evaluation order" {
    var vm: State = .{};
    const result = try vm.run(
        \\var trace = "";
        \\function step(label, value) { trace += label; return value; }
        \\function verify(a, b, c, d, e, f) { return a === 0 && b === 1 && c === undefined && d === 3 && e.length === 2 && f === "z"; }
        \\const ok = verify(step("a",0), ...step("b",[1,,3]), ...step("c","\uD83D\uDE00"), step("d","z"),);
        \\const arr = [,...[], ...[1,,3], ... "", ... "xy",,];
        \\ok && trace === "abcd" && arr.length === 7 && !(0 in arr) && arr[1] === 1 &&
        \\(2 in arr) && arr[2] === undefined && arr[5] === "y" && !(6 in arr);
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "noniterable spread throws and bounded spread refuses atomically" {
    var vm: State = .{};
    _ = try vm.run("var saved = 2;", null);
    try std.testing.expectError(error.ArgumentLimit, vm.run("saved=3; Math.min(...[0,1,2,3,4,5,6,7,8]);", null));
    const res = try vm.run("var caught = false; try { [...null]; } catch(e) { caught = e instanceof TypeError; } saved===2 && caught;", null);
    try std.testing.expect(res == .boolean and res.boolean);
}

test "ordinary classes use actual prototype methods, receiver, length and property flags" {
    var vm: State = .{};
    const result = try vm.run(
        \\class Point {
        \\  constructor({x}, y=x) { this.x=x; this.y=y; }
        \\  sum() { return this.x+this.y; }
        \\  receiver() { return this; }
        \\}
        \\const p = new Point({x:4});
        \\const f = p.receiver;
        \\const d = Object.getOwnPropertyDescriptor(Point.prototype, "sum");
        \\const cp = Object.getOwnPropertyDescriptor(Point,"prototype");
        \\p.sum()===8 && p instanceof Point && Point.name==="Point" && Point.length===1 &&
        \\Object.getPrototypeOf(p)===Point.prototype && p.constructor===Point &&
        \\f.call(undefined)===undefined && f.call(3)===3 && d.enumerable===false &&
        \\d.configurable===true && d.writable===true && cp.writable===false && cp.configurable===false;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "derived default constructor forwards real args and uses derived prototype and inheritance" {
    var vm: State = .{};
    const result = try vm.run(
        \\class Base { constructor(n) {this.n=n;} inherited() {return this.n+1;} }
        \\class Child extends Base { local() {return this.inherited()+1;} }
        \\const child = new Child(5);
        \\const via = Reflect.construct(Base,[8],Child);
        \\child.local()===7 && child instanceof Child && child instanceof Base &&
        \\Object.getPrototypeOf(Child.prototype)===Base.prototype && Object.getPrototypeOf(Child)===Base &&
        \\via instanceof Child && via.local()===10 && Child.length===0;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "class binding TDZ, internal name, no bare call, constructor return and class expressions" {
    var vm: State = .{};
    const result = try vm.run(
        \\let count = 0;
        \\try { Ahead; } catch (e) { if (e instanceof ReferenceError) count++; }
        \\class Ahead {}
        \\try { Ahead(); } catch (e) { if (e instanceof TypeError) count++; }
        \\let C = class Local { self(){return Local;} };
        \\let saved = C;
        \\let instance = new C;
        \\C = Ahead;
        \\class Replaces { constructor(){return {ok: 7};} }
        \\let p = new (class { n(){return 3;} })();
        \\count===2 && instance.self()===saved && (new Replaces).ok===7 && p.n()===3;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "Object.assign observes own enumerability mutations and inherited setters in source order" {
    var state: State = .{};
    const v = try state.run(
        "let hits=0; let p={}; Object.defineProperty(p,'a',{set(v){this.b=v;hits++;}});" ++
            "const t=Object.create(p);const s={};Object.defineProperty(s,'a',{get(){Object.defineProperty(s,'z',{enumerable:true});return 8;},enumerable:true});" ++
            "Object.defineProperty(s,'z',{value:5,configurable:true}); const r=Object.assign(t,s,'q');" ++
            "r===t && t.b===8 && t.z===5 && hits===1 && t[0]==='q' && !Object.hasOwn(t,'a');",
        null,
    );
    try std.testing.expect(v.boolean);
}

test "Object.fromEntries creates data properties and Object.groupBy uses live default Array iteration" {
    var state: State = .{};
    const v = try state.run(
        "const a=Object.fromEntries([['__proto__',8],['x',1],['x',2]]);" ++
            "const input=[1,2,3];const groups=Object.groupBy(input,(v,i)=>{if(i===0)input.push(4);return v%2;});" ++
            "a.__proto__===8 && Object.getPrototypeOf(a)===Object.prototype && a.x===2 && " ++
            "Object.getPrototypeOf(groups)===null && groups[1].join(',')==='1,3' && groups[0].join(',')==='2,4';",
        null,
    );
    try std.testing.expect(v.boolean);
}

test "JSON reviver uses holder, post-order traversal and original primitive source text" {
    var state: State = .{};
    const v = try state.run(
        \\let order='';
        \\const value=JSON.parse('{"a":1e2,"b":[-0,true]}',function(k,v,ctx){
        \\  order+=k+':';
        \\  if(k==='a')return ctx.source + ':' + this.a;
        \\  if(k==='0')return ctx.source;
        \\  if(k==='1')return undefined;
        \\  return v;
        \\});
        \\value.a==='1e2:100' && value.b[0]==='-0' && !(1 in value.b) && order==='a:0:1:b::';
    , null);
    try std.testing.expect(v.boolean);
}

test "JSON boxed primitive conversions cannot overwrite the receiver tag in place" {
    var state: State = .{};
    const v = try state.run(
        \\JSON.stringify(new String('hello'))==='"hello"' && JSON.stringify(new Number(3))==='3' &&
        \\JSON.stringify(new Boolean(false))==='false';
    , null);
    try std.testing.expect(v.boolean);
}

test "static methods own descriptors, receive subclasses, and shadow class metadata" {
    var vm: State = .{};
    const result = try vm.run(
        \\class Base { static f({a}, [b=a]) { return a+b; } static receiver(){return this;} }
        \\class Derived extends Base { static name(){return 6;} static length(){return 7;} static(){return 9;} }
        \\let fn=Object.getOwnPropertyDescriptor(Base.f,"length");
        \\let m=Object.getOwnPropertyDescriptor(Base,"f");
        \\let keys=Object.getOwnPropertyNames(Base);
        \\Derived.f({a:3},[])===6 && Derived.receiver()===Derived && Derived.name()===6 &&
        \\Derived.length()===7 && (new Derived()).static()===9 && fn.value===2 && fn.writable===false &&
        \\m.enumerable===false && m.writable===true && keys.join()==="length,name,prototype,f,receiver";
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "URI intrinsic objects expose own metadata and work as ordinary function arguments" {
    var state: State = .{};
    const source =
        \\const alias = encodeURIComponent;
        \\const descriptor = Object.getOwnPropertyDescriptor(alias, "length");
        \\const absent = Object.getOwnPropertyDescriptor(alias, "prototype") === undefined;
        \\function invoke(f) { return f.call(null, "A /🐝"); }
        \\let nonconstructible = false;
        \\try { new alias("x"); } catch (e) { nonconstructible = e instanceof TypeError; }
        \\alias === encodeURIComponent && typeof encodeURIComponent === 'function' &&
        \\alias.name === "encodeURIComponent" && alias.length === 1 && descriptor.value === 1 &&
        \\descriptor.configurable && !descriptor.enumerable && !descriptor.writable && absent &&
        \\nonconstructible && invoke(alias) === "A%20%2F%F0%9F%90%9D";
    ;
    const result = try state.run(source, null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "URI coercion calls in hint order and observes catchable failures" {
    var state: State = .{};
    const source =
        \\let log = "";
        \\let input = { toString() { log += "s"; return {}; }, valueOf() { log += "v"; return "🐝/#"; }};
        \\let a = encodeURI(input);
        \\let b = decodeURI('%2f%23%e2%82%ac');
        \\let c = escape('🐝\uD800');
        \\let d = unescape('%ud83d%uDC1D%uD800');
        \\let caught = false;
        \\try { decodeURIComponent('%ED%A0%80'); } catch (e) { caught = e instanceof URIError; }
        \\log === "sv" && a === "%F0%9F%90%9D/#" && b === "%2f%23€" &&
        \\c === "%uD83D%uDC1D%uD800" && d === "🐝\uD800" && caught;
    ;
    const result = try state.run(source, null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "Set algebra preserves selected order, keyed equality and native collection iteration" {
    var left: State = .{};
    const first = try left.run(
        \\const a = new Set([2,-0,NaN,1]); const b = new Set([1,NaN,5]);
        \\const u = a.union(b), i = a.intersection(b), d = a.difference(b), x = a.symmetricDifference(b);
        \\const order = [...i]; const all=[...u];
        \\u instanceof Set && u.size === 5 && Object.is(all[1], 0) &&
        \\order[0]===1 && Object.is(order[1],NaN) && [...d].join() === "2,0" &&
        \\[...x].join() === "2,0,5" && a.isSupersetOf(i) && i.isSubsetOf(b) && !a.isDisjointFrom(b);
    , null);
    try std.testing.expect(first == .boolean and first.boolean);
    var right: State = .{};
    const second = try right.run(
        \\const a = new Set([2,-0,NaN,1]);
        \\const both = [...a.union(new Map([[7,'yes'],[1,'no']]))];
        \\const aIt = a.keys(); aIt.next(); a.delete(0); a.add(8);
        \\both[4] === 7 && Object.is(aIt.next().value,NaN);
    , null);
    try std.testing.expect(second == .boolean and second.boolean);
}

test "Set-like protocol normalizes sizes, captures getters and closes early iterators" {
    var state: State = .{};
    const result = try state.run(
        \\let trace=""; const a=new Set([1,2]);
        \\const other={has(){return false;}, keys(){trace+="k";return {
        \\  next(){trace+="n";return {value:1,done:false};},"return":function(){trace+="c";return {};}
        \\};}};
        \\Object.defineProperty(other,"size",{get:function(){trace+="s";return {valueOf(){trace+="v";return 1;}};}});
        \\const disjoint=a.isDisjointFrom(other);
        \\let bad=false;try { a.union({size:-1, has(){}, keys(){}}); } catch(e){bad=e instanceof RangeError;}
        \\disjoint === false && trace === "svknc" && bad;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "Map insertion methods validate callback, normalize negative zero and respect re-entry" {
    var state: State = .{};
    const result = try state.run(
        \\const m=new Map();
        \\const result=m.getOrInsertComputed(-0,k=>{
        \\    if (!Object.is(k,+0)) throw new Error("wrong zero");
        \\    m.set(0,10); m.set("later",20); return 30;
        \\});
        \\let bad=false;try{m.getOrInsertComputed(0,null);}catch(e){bad=e instanceof TypeError;}
        \\const keys=[...m]; const stored=m.getOrInsert(0,99);
        \\bad && result===30 && stored===30 && m.size===2 &&
        \\Object.is(keys[0][0],0) && keys[0][1]===30 && keys[1][0]==="later";
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "String.raw reads raw length once, accesses each value in order and skips excess substitutions" {
    var state: State = .{};
    const result = try state.run(
        \\let trace='';
        \\const raw={};const template={};
        \\Object.defineProperty(template,'raw',{get:function(){trace+='R';return raw;}});
        \\Object.defineProperty(raw,'length',{get:function(){trace+='L';return 2.8;}});
        \\Object.defineProperty(raw,'0',{get:function(){trace+='0';return 'x';}});
        \\Object.defineProperty(raw,'1',{get:function(){trace+='1';return 'y';}});
        \\const substitution={toString(){trace+='S';return '-';}};
        \\const unused={toString(){throw new TypeError();}};
        \\String.raw(template,substitution,unused)==='x-y' &&
        \\trace==='RL0S1' && String.raw({raw:'🐝'})==='🐝';
    , null);
    try std.testing.expect(result.boolean);
}

test "Object.prototype.toString uses receiver brands independent of constructor names" {
    var state: State = .{};
    const result = try state.run(
        \\const tag=Object.prototype.toString;
        \\const arr=[];Object.setPrototypeOf(arr,null);
        \\tag.call(arr)==='[object Array]' && tag.call(null)==='[object Null]' &&
        \\tag.call(Object(1n))==='[object BigInt]' && tag.call(new TypeError('x'))==='[object Error]' &&
        \\tag.call(function(){})==='[object Function]' && ({constructor:Array}).toString()==='[object Object]' &&
        \\encodeURI(new Error('x'))==='Error:%20x';
    , null);
    try std.testing.expect(result.boolean);
    // A JavaScript display tag is not the internal collection brand.
    var tagged_state: State = .{};
    const tagged = try tagged_state.run("const inherited=Object.create(Map.prototype);" ++
        "let rejected=false;try{inherited.get('key')}catch(e){rejected=e instanceof TypeError;}" ++
        "Object.prototype.toString.call(inherited)==='[object Map]'&&rejected;", null);
    try std.testing.expect(tagged.boolean);
}

test "Object.prototype.valueOf preserves receiver identity and distinct wrapper methods" {
    var vm: State = .{};
    const result = try vm.run(
        "const method=Object.prototype.valueOf;const o={x:1};" ++
            "const wrapper=new Object('bees');const unbox=wrapper.valueOf;" ++
            "const inherited=Object.create({valueOf:function(){return 9;}});" ++
            "function ordinary(){}" ++
            "o.valueOf()===o&&method.call(o)===o&&method.call(ordinary)===ordinary&&" ++
            "method.call(wrapper)===wrapper&&unbox!==method&&unbox.call(wrapper)==='bees'&&" ++
            "inherited.valueOf()===9&&method.name==='valueOf'&&method.length===0&&method.prototype===undefined;",
        null,
    );
    try std.testing.expect(result == .boolean and result.boolean);
    const bad = try vm.run("let rejected=false;try{Object.prototype.valueOf.call(null);}catch(e){rejected=e instanceof TypeError;}rejected;", null);
    try std.testing.expect(bad == .boolean and bad.boolean);
}

test "sequence expressions preserve operand order and keep argument separator grammar" {
    var vm: State = .{};
    const result = try vm.run(
        "let seq=0;function f(a,b){return a*100+b;}function g(){return seq=seq+1,seq=seq*2;}" ++
            "const a=[(seq=1,seq+4),6];const o={key:7};" ++
            "const n=f((seq=seq+1,8),9);const x=o[(seq=seq+1,'key')];const y=g();" ++
            "a.length===2&&a[0]===5&&a[1]===6&&n===809&&x===7&&y===8&&seq===8;",
        null,
    );
    try std.testing.expect(result == .boolean and result.boolean);
    const loop = try vm.run(
        "let i=0,j=0,r=0;for(i=0,j=1;r=i,i<3;i++,j+=2){r+=99;}" ++
            "if(false){i=9,j=9;}switch((r=3,j)){case (r=4,7):r++;break;}i===3&&j===7&&r===5;",
        null,
    );
    try std.testing.expect(loop == .boolean and loop.boolean);
    const abrupt = try vm.run(
        "let seen=0;let rejected=false;function fail(){throw 7;}" ++
            "try{seen=1,fail(),seen=2;}catch(e){rejected=e===7;}" ++
            "try{throw seen+=3,9;}catch(e){rejected=rejected&&e===9;}seen===4&&rejected;",
        null,
    );
    try std.testing.expect(abrupt == .boolean and abrupt.boolean);
    try std.testing.expectError(error.InvalidSyntax, vm.run("(1,);", null));
}

test "own-property predicates read exotic own descriptors without invoking accessors" {
    var vm: State = .{};
    const result = try vm.run(
        "const has=Object.prototype.hasOwnProperty;const enumerable=Object.prototype.propertyIsEnumerable;" ++
            "const a=[,7];const box=Object('abc');let reads=0;" ++
            "const own={};Object.defineProperty(own,'getter',{get:function(){reads++;return 4;},enumerable:true});" ++
            "const inherited=Object.create(own);" ++
            "has.call(a,'length')&&!enumerable.call(a,'length')&& !has.call(a,0)&&has.call(a,1)&&" ++
            "has.call('abc','length')&&!enumerable.call('abc','length')&&enumerable.call(box,'1')&&" ++
            "Object.hasOwn('abc',1)&&!Object.hasOwn(1,'length')&&!Object.hasOwn(true,'valueOf')&&" ++
            "Object.hasOwn(own,'getter')&&own.propertyIsEnumerable('getter')&&!Object.hasOwn(inherited,'getter')&&reads===0;",
        null,
    );
    try std.testing.expect(result == .boolean and result.boolean);
    const order = try vm.run(
        "let called=0;const key={toString:function(){called++;return 'a';}};" ++
            "let rejected=0;try{Object.hasOwn(null,key);}catch(e){if(e instanceof TypeError)rejected++;}" ++
            "try{Object.prototype.hasOwnProperty.call(null,key);}catch(e){if(e instanceof TypeError)rejected++;}" ++
            "try{Object.prototype.propertyIsEnumerable.call(null,key);}catch(e){if(e instanceof TypeError)rejected++;}" ++
            "called===2&&rejected===3;",
        null,
    );
    try std.testing.expect(order == .boolean and order.boolean);
}

test {
    _ = @import("string_html_test.zig");
    _ = @import("template_literal_test.zig");
}

test "string prototype methods are native function values, brand-aware and non-constructible" {
    var vm: State = .{};
    const result = try vm.run(
        "const char='x'.charAt; const alias=String.prototype.trimLeft; const canonical=String.prototype.trimStart;" ++
            "const name=Object.getOwnPropertyDescriptor(char,'name');const length=Object.getOwnPropertyDescriptor(char,'length');" ++
            "let caught=0;try{new String.prototype.charAt();}catch(e){if(e instanceof TypeError)caught++;}" ++
            "try{String.prototype.valueOf.call(1);}catch(e){if(e instanceof TypeError)caught++;}" ++
            "try{char(0);}catch(e){if(e instanceof TypeError)caught++;}" ++
            "try{Reflect.construct(function(){},[],char);}catch(e){if(e instanceof TypeError)caught++;}" ++
            "caught===4&&char===String.prototype.charAt&&alias===canonical&&name.value==='charAt'&&length.value===1&&" ++
            "!name.writable&&!name.enumerable&&name.configurable&&char.prototype===undefined&&" ++
            "String.prototype.toString()===''&&String.prototype.slice(0)===''&&" ++
            "char.apply({toString:function(){return 'abc';}},[1])==='b';",
        null,
    );
    try std.testing.expect(result == .boolean and result.boolean);
}

test "string algorithms coerce inputs in spec order and do not convert irrelevant arguments" {
    var vm: State = .{};
    const result = try vm.run(
        "let order='';const from={toString(){order+='r';return 'abc';}};" ++
            "const needle={toString(){order+='s';return 'a';}};const at={valueOf(){order+='p';return 0;}};" ++
            "const seen=Reflect.apply(String.prototype.includes,from,[needle,at]);" ++
            "const fill={toString(){order+='f';return '.';}};const noPad=String.prototype.padEnd.call(from,1,fill);" ++
            "const noSplit=String.prototype.split.call(from,needle,0);" ++
            "let count=0;try{'x'.repeat(-1);}catch(e){if(e instanceof RangeError)count++;}" ++
            "try{''.repeat(Infinity);}catch(e){if(e instanceof RangeError)count++;}" ++
            "seen&&noPad==='abc'&&noSplit.length===0&&count===2&&order==='rsprrs';",
        null,
    );
    try std.testing.expect(result == .boolean and result.boolean);
}

test "Math native identity and live descriptor operations share known namespace properties" {
    var vm: State = .{};
    const result = try vm.run(
        "const f=Math.abs;const m=Math;const d=Object.getOwnPropertyDescriptor(f,'length');" ++
            "const p=Object.getOwnPropertyDescriptor(m,'PI');const a=Object.getOwnPropertyNames(m);" ++
            "let rejected=false;try{new Math.abs();}catch(e){rejected=e instanceof TypeError;}" ++
            "rejected&&f===m.abs&&f(-5)===5&&Object.prototype.toString.call(m)==='[object Math]'&&" ++
            "typeof m.random==='function'&&m.random.length===0&&m.hypot.length===2&&f.hasOwnProperty('length')&&" ++
            "!f.propertyIsEnumerable('length')&&!d.writable&&!d.enumerable&&d.configurable&&" ++
            "p.value===Math.PI&&!p.writable&&!p.enumerable&&!p.configurable&&a.length===45&&a[16]==='f16round';",
        null,
    );
    try std.testing.expect(result == .boolean and result.boolean);
}

test "Array Number and Boolean detached intrinsics carry real native identity and brands" {
    var vm: State = .{};
    const result = try vm.run(
        "const s=[].slice;const n=Number.prototype.toFixed;const b=Boolean.prototype.valueOf;" ++
            "const d=Object.getOwnPropertyDescriptor(s,'length');let rejected=0;" ++
            "try{n.call('1',2);}catch(e){if(e instanceof TypeError)rejected++;}" ++
            "try{b.call(1);}catch(e){if(e instanceof TypeError)rejected++;}" ++
            "try{new Array.prototype.slice();}catch(e){if(e instanceof TypeError)rejected++;}" ++
            "s===Array.prototype.slice&&s.call({length:1,0:'a'},0)[0]==='a'&&d.value===2&&d.configurable&&" ++
            "n===(1).toFixed&&b===true.valueOf&&rejected===3&&n.call(new Number(1.25),2)==='1.25'&&" ++
            "b.call(new Boolean(false))===false&&Boolean.prototype.toString()==='false';",
        null,
    );
    try std.testing.expect(result == .boolean and result.boolean);
}

test "generic array length and position coercion follow observable order and keep sparse properties" {
    var vm: State = .{};
    const result = try vm.run(
        "let events='';const length={valueOf(){events+='l';return 2.9;}};" ++
            "const pos={valueOf(){events+='p';return -1;}};" ++
            "const source=Object.create({1:21});source.length=length;" ++
            "const last=Array.prototype.at.call(source,pos);" ++
            "const result=Array.prototype.map.call(source,function(item){return item+1;});" ++
            "const text=Array.prototype.slice.call('ab',1)[0];" ++
            "last===21&&events==='lpl'&&result.length===2&&!(0 in result)&&result[1]===22&&text==='b';",
        null,
    );
    try std.testing.expect(result == .boolean and result.boolean);
}

test "shared static intrinsic identities and live metadata on admitted namespaces" {
    var vm: State = .{};
    const result = try vm.run(
        "const C=Object;const keys=C.keys;const d=Object.getOwnPropertyDescriptor(keys,'length');" ++
            "const prop=Object.getOwnPropertyDescriptor(C,'keys');" ++
            "const f=Object.prototype.hasOwnProperty;const a=Array.isArray;const from=String.fromCodePoint;" ++
            "let failed=0;try{new Object.keys({});}catch(e){if(e instanceof TypeError)failed++;}" ++
            "try{new Number.parseInt('4');}catch(e){if(e instanceof TypeError)failed++;}" ++
            "keys({a:1})[0]==='a'&&keys===Object.keys&&prop.value===keys&&!prop.enumerable&&" ++
            "prop.configurable&&prop.writable&&d.value===1&&d.configurable&&!d.writable&&!d.enumerable&&" ++
            "Number.parseInt===parseInt&&Number.parseFloat===parseFloat&&from(65)==='A'&&a([])&&" ++
            "f.length===1&&f.call({a:1},'a')&&failed===2;",
        null,
    );
    try std.testing.expect(result == .boolean and result.boolean);
}

test "JSON namespace methods preserve identity when borrowed or reflected" {
    var vm: State = .{};
    const result = try vm.run(
        "const parse=JSON.parse;const j=JSON;const stringify=j.stringify;" ++
            "const details=Object.getOwnPropertyDescriptor(parse,'length');" ++
            "Object.defineProperty(parse,'name',{value:'reader'});" ++
            "j.parse===parse&&parse.name==='reader'&&details.value===2&&" ++
            "Object.prototype.toString.call(j)==='[object JSON]'&&" ++
            "parse.call(null,'4')===4&&stringify([])==='[]';",
        null,
    );
    try std.testing.expect(result == .boolean and result.boolean);
}

test "generic Array mutations use setters, holes, and abrupt deletion with JavaScript order" {
    var vm: State = .{};
    const first = try vm.run(
        "let seen='';const parent={};" ++
            "Object.defineProperty(parent,'2',{set:function(v){seen+=v;},configurable:true});" ++
            "const o=Object.create(parent);o[0]='a';o.length=2;" ++
            "const next=Array.prototype.push.call(o,'p');const pop=Array.prototype.pop.call(o);" ++
            "next===3&&pop===undefined&&o.length===2&&!Object.hasOwn(o,2)&&seen==='p';",
        null,
    );
    try std.testing.expect(first == .boolean and first.boolean);
    const second = try vm.run(
        "const q={1:'a',3:'b',length:4};const del=Array.prototype.splice.call(q,0,2,'x');" ++
            "const shifted=Array.prototype.shift.call(q);" ++
            "del.length===2&&!(0 in del)&&del[1]==='a'&&shifted==='x'&&q.length===2&&!(0 in q)&&q[1]==='b'&&!(2 in q);",
        null,
    );
    try std.testing.expect(second == .boolean and second.boolean);
    const third = try vm.run(
        "const locked={0:'a',length:2};Object.defineProperty(locked,'1',{value:'b',configurable:false});" ++
            "let rejected=false;try{Array.prototype.shift.call(locked);}catch(e){rejected=e instanceof TypeError;}" ++
            "rejected&&locked[0]==='b'&&locked[1]==='b'&&locked.length===2;",
        null,
    );
    try std.testing.expect(third == .boolean and third.boolean);
}

test "String exotic key order and immutable UTF-16 own indices" {
    var vm: State = .{};
    const result = try vm.run(
        "const s=new String('😀');s[8]='tail';s.a=5;" ++
            "const d=Object.getOwnPropertyDescriptors(s);const fixed=Reflect.defineProperty(s,0,{value:'\\uD83D'});" ++
            "fixed&&!Reflect.defineProperty(s,0,{value:'x'})&&!Reflect.deleteProperty(s,0)&&" ++
            "d[0].value.charCodeAt(0)===0xD83D&&d[1].value.charCodeAt(0)===0xDE00&&d.length.value===2&&" ++
            "Object.getOwnPropertyNames(s).join(',')==='0,1,8,length,a'&&Object.keys(s).join(',')==='0,1,8,a';",
        null,
    );
    try std.testing.expect(result == .boolean and result.boolean);
}

test "Array exotic uses two length coercions and preserves mutations from an abrupt setter" {
    var vm: State = .{};
    const result = try vm.run(
        "const a=[1,2,3];let n=0;let bad=0;" ++
            "try{Object.defineProperty(a,'length',{value:{valueOf(){return ++n;}}});}catch(e){if(e instanceof RangeError)bad++;}" ++
            "Object.defineProperty(a,1,{set(v){throw new TypeError();}});" ++
            "try{a.fill(9);}catch(e){if(e instanceof TypeError)bad++;}" ++
            "n===2&&bad===2&&a.length===3&&a[0]===9&&a[2]===3;",
        null,
    );
    try std.testing.expect(result == .boolean and result.boolean);
}

test "Classic function constructor live prototype, default fallback and overriding return" {
    var vm: State = .{};
    const result = try vm.run(
        "const F=function(x){this.x=x;if(x===9)return {override:true};};" ++
            "const first=new F(2);F.prototype={tag:'second'};" ++
            "const second=new F(3);const returned=new F(9);" ++
            "F.name==='F'&&first.x===2&&!(first instanceof F)&&second.tag==='second'&&" ++
            "second.x===3&&(second instanceof F)&&returned.override;",
        null,
    );
    try std.testing.expect(result == .boolean and result.boolean);
}

test "optional chains preserve property receivers and skip the remainder only on nullish bases" {
    var state: State = .{};
    const result = try state.run(
        "const a={f(){return this.mark;},mark:42};let n=0; (a?.f)?.()===42 && " ++
            "a?.f()===42 && null?.[++n].z(++n)===undefined && n===0 && (true ?.30 : false)===0.3;",
        null,
    );
    try std.testing.expect(result.boolean);
    try std.testing.expectError(error.InvalidSyntax, state.run("a?.f = 7;", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("a?.f`x`;", null));
}

test "logical assignments throw language brands and infer names without evaluating skipped operands" {
    var state: State = .{};
    const result = try state.run(
        "let a=1; a&&=function(){};let b; b??=class{}; const c=0;let caught=0; " ++
            "try{c||=7;}catch(e){if(e instanceof TypeError)caught++;} " ++
            "try{missing &&= 1;}catch(e){if(e instanceof ReferenceError)caught++;} " ++
            "a.name==='a' && b.name==='b' && c===0 && caught===2;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "symbol identity and registry survive committed runs but roll back failed allocations" {
    var state: State = .{};
    const outcome = try state.run("let s=Symbol.for('stable'); s===Symbol.for('stable') && s!==Symbol('stable');", null);
    try std.testing.expect(outcome.boolean);
    const prior = state.symbol_count;
    try std.testing.expectError(error.ScriptThrow, state.run("Symbol.for('discarded'); throw new Error();", null));
    try std.testing.expectEqual(prior, state.symbol_count);
    const after = try state.run("s===Symbol.for('stable') && Symbol.keyFor(s)==='stable';", null);
    try std.testing.expect(after.boolean);
    try std.testing.expectEqual(prior, state.symbol_count);
}

test "symbol property reflection does not expose symbol keys as strings" {
    var state: State = .{};
    const outcome = try state.run(
        "const a=Symbol('a');const b=Symbol('b');const target={k:1};target[b]=2;target[4]=3;target[a]=4;" ++
            "const keys=Reflect.ownKeys(target);const symbols=Object.getOwnPropertySymbols(target);" ++
            "keys.length===4 && keys[0]==='4' && keys[1]==='k' && keys[2]===b && keys[3]===a && " ++
            "symbols.length===2 && symbols[0]===b && symbols[1]===a && Object.keys(target).length===2 && " ++
            "Object.assign({},target)[a]===4;",
        null,
    );
    try std.testing.expect(outcome.boolean);
}

test "object literal accessors keep symbolic names, paired descriptors and definition order" {
    var state: State = .{};
    const v = try state.run(
        \\let reads=0;
        \\let o={base:5,set item(v){this.base=v;},get item(){reads++;return this.base;},
        \\  get [Symbol.iterator](){return this.base;}};
        \\const d=Object.getOwnPropertyDescriptor(o,'item');
        \\const sym=Object.getOwnPropertyDescriptor(o,Symbol.iterator);
        \\o.item=9;
        \\const fresh={get item(){reads++;return 1;},item:4};
        \\o.item===9 && fresh.item===4 && reads===1 && d.get.name==='get item' &&
        \\d.set.name==='set item' && sym.get.name==='get [Symbol.iterator]' &&
        \\sym.get.call(o)===9 && d.enumerable && d.configurable;
    , null);
    try std.testing.expect(v.boolean);
    try std.testing.expectError(error.InvalidSyntax, state.run("({get wrong(x){}});", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("({set wrong(...x){}});", null));
}

test "object iterable consumers close only on entry or key processing abrupt completion" {
    var state: State = .{};
    const v = try state.run(
        \\let closed=0;
        \\const original={};
        \\const pair={get 0(){throw original;},get 1(){closed+=10;}};
        \\const input={ [Symbol.iterator]:function(){return {
        \\next(){return {value:pair,done:false};},
        \\return(){closed++;throw 'must not replace the first error';}
        \\};}};
        \\let preserved=false;
        \\try { Object.fromEntries(input); } catch(err){preserved=err===original;}
        \\const grouped={ [Symbol.iterator]:function(){return {
        \\next(){throw original;}, return(){closed+=10; return {};}};} };
        \\try { Object.groupBy(grouped,(x)=>x); } catch(err){preserved=preserved&&err===original;}
        \\const normal=Object.fromEntries(new Map([[1,'first'],[2,'second']]));
        \\preserved && closed===1 && normal[1]==='first' && normal[2]==='second';
    , null);
    try std.testing.expect(v.boolean);
}

test "legacy accessor definitions and lookups use true symbol keys and ordinary descriptors" {
    var state: State = .{};
    const v = try state.run(
        \\const key=Symbol('entry'); let reads=0;
        \\const getter=function(){reads++;return this.n;};
        \\const setter=function(v){this.n=v;};
        \\const proto={};
        \\proto.__defineGetter__(key,getter);
        \\proto.__defineSetter__(key,setter);
        \\const child=Object.create(proto);
        \\const untouched=child.__lookupGetter__(key)===getter&&child.__lookupSetter__(key)===setter&&reads===0;
        \\child[key]=8;
        \\const desc=Object.getOwnPropertyDescriptor(proto,key);
        \\const got=child[key];
        \\Object.defineProperty(child,key,{value:3});
        \\untouched&&desc.get===getter&&desc.set===setter&&desc.enumerable&&desc.configurable&&
        \\got===8&&reads===1&&child[key]===3&&child.__lookupGetter__(key)===undefined;
    , null);
    try std.testing.expect(v.boolean);
}

test "legacy accessor validation precedes key coercion and definition respects integrity" {
    var state: State = .{};
    const v = try state.run(
        \\const define=Object.prototype.__defineSetter__;
        \\let coercions=0; let errors=0;
        \\const key={toString(){coercions++;return 'x';}};
        \\try {define.call(undefined,key,()=>{});}catch(e){if(e instanceof TypeError)errors++;}
        \\try {define.call({},key,0);}catch(e){if(e instanceof TypeError)errors++;}
        \\const frozen=Object.freeze({x:3});
        \\try {define.call(frozen,key,()=>{});}catch(e){if(e instanceof TypeError)errors++;}
        \\errors===3&&coercions===1&&frozen.x===3;
    , null);
    try std.testing.expect(v.boolean);
}

test "array cursor uses live array-like length, Get and final exhaustion" {
    var state: State = .{};
    const result = try state.run(
        \\const source={length:3,0:'a',get 1(){throw 8;}};
        \\const values=Array.prototype.values.call(source);
        \\const keys=Array.prototype.keys.call(source);
        \\const first=values.next().value==='a';
        \\let abrupt=false;
        \\try {values.next();}catch(e){abrupt=e===8;}
        \\const missing=values.next();
        \\const ended=values.next();
        \\source[3]='new';source.length=4;
        \\first&&abrupt&&!missing.done&&missing.value===undefined&&ended.done&&values.next().done&&
        \\keys.next().value===0&&keys.next().value===1&&keys.next().value===2&&keys.next().value===3;
    , null);
    try std.testing.expect(result.boolean);
}

test "array iterator prototype and alias are actual owned intrinsic identities" {
    var state: State = .{};
    const result = try state.run(
        \\const values=Array.prototype.values;
        \\const i=[1][Symbol.iterator]();
        \\const p=Object.getPrototypeOf(i);
        \\const d=Object.getOwnPropertyDescriptor(p,Symbol.toStringTag);
        \\let rejected=false;
        \\try{p.next.call(Object.create(p));}catch(e){rejected=e instanceof TypeError;}
        \\values===Array.prototype[Symbol.iterator]&&i[Symbol.iterator]()===i&&
        \\Object.getPrototypeOf([].entries())===p&&Object.getPrototypeOf([].keys())===p&&
        \\Object.prototype.toString.call(i)==='[object Array Iterator]'&&d.value==='Array Iterator'&&
        \\!d.writable&&!d.enumerable&&d.configurable&&rejected;
    , null);
    try std.testing.expect(result.boolean);
}

test "constructor members evaluate keys, accessors and arguments before construction" {
    var state: State = .{};
    const result = try state.run(
        \\const effects=[];
        \\function Build(n){this.n=n;}
        \\const holder={get type(){effects.push('get');return Build;}};
        \\const key={toString(){effects.push('key');return 'type';}};
        \\function arg(){effects.push('arg');return 7;}
        \\const created=new holder[key](arg());
        \\let rejected=false;
        \\try{new Array.prototype[Symbol.iterator](arg());}catch(e){rejected=e instanceof TypeError;}
        \\created.n===7&&rejected&&effects.join()==='key,get,arg,arg';
    , null);
    try std.testing.expect(result.boolean);
}

test "ordinary iterable consumers share native array iterator position" {
    var state: State = .{};
    const result = try state.run(
        \\const cursor=[9,8,7].values();
        \\const first=cursor.next().value;
        \\const groups=Object.groupBy(cursor,x=>x%2);
        \\const shifted=Array.from([4,5].entries(),p=>p[0]+p[1]);
        \\first===9&&groups[0][0]===8&&groups[1][0]===7&&cursor.next().done&&shifted.join()==='4,6';
    , null);
    try std.testing.expect(result.boolean);
}

test "Map iterator alias uses real ordered pair cursor and observes deletion" {
    var state: State = .{};
    const v = try state.run(
        \\const m=new Map([[1,6],[2,7]]);
        \\const i=m[Symbol.iterator]();
        \\const first=i.next().value;
        \\m.delete(2);m.set(2,8);
        \\const second=i.next().value;
        \\const tagged=Object.prototype.toString.call(i);
        \\const alias=Map.prototype[Symbol.iterator]===Map.prototype.entries;
        \\const proto=Map.prototype;delete proto[Symbol.iterator];
        \\let rejected=false;try {Object.fromEntries(m);}catch(e){rejected=e instanceof TypeError;}
        \\first[0]===1&&first[1]===6&&second[0]===2&&second[1]===8&&i.next().done&&
        \\alias&&i[Symbol.iterator]()===i&&tagged==='[object Map Iterator]'&&rejected&&Array.from(m).length===0;
    , null);
    try std.testing.expect(v.boolean);
}

test "Set iterator alias shares values method and real prototype identity" {
    var state: State = .{};
    const v = try state.run(
        \\const s=new Set([1,2,3]);
        \\const i=s[Symbol.iterator]();
        \\const x=i.next().value;
        \\s.delete(2);s.add(2);
        \\const rest=Array.from(i);
        \\const p=Object.getPrototypeOf(i);
        \\const d=Object.getOwnPropertyDescriptor(p,Symbol.toStringTag);
        \\x===1&&rest.join()==='3,2'&&i.next().done&&Set.prototype.keys===Set.prototype.values&&
        \\Set.prototype.values===Set.prototype[Symbol.iterator]&&
        \\Object.getPrototypeOf(p)===Object.getPrototypeOf(Object.getPrototypeOf([].values()))&&
        \\d.value==='Set Iterator'&&!d.writable&&!d.enumerable&&d.configurable;
    , null);
    try std.testing.expect(v.boolean);
}

test "String iterator advances by canonical code point and keeps standalone surrogate halves" {
    var state: State = .{};
    const v = try state.run(
        \\const s=String.prototype[Symbol.iterator];
        \\const a=s.call({toString(){return 'a\uD83D\uDE00\uD800x\uDC00';}});
        \\const one=a.next(), pair=a.next(), hi=a.next(), x=a.next(), lo=a.next(), end=a.next();
        \\one.value==='a'&&pair.value.length===2&&pair.value.codePointAt(0)===128512&&hi.value.charCodeAt(0)===55296&&
        \\x.value==='x'&&lo.value.charCodeAt(0)===56320&&end.done&&a.next().done&&
        \\s.name==='[Symbol.iterator]'&&s.length===0&&a[Symbol.iterator]()===a;
    , null);
    try std.testing.expect(v.boolean);
}

test "Object locale dispatch uses live inherited getter and passes original receiver and zero args" {
    var vm: State = .{};
    const value = try vm.run(
        "'use strict';let reads=0;let p={get toString(){reads++;return function(){return this.amount+arguments.length}}};" ++
            "let target=Object.create(p);target.amount=41;target.toLocaleString(1,2)*10+reads;",
        null,
    );
    try std.testing.expectEqual(@as(f64, 411), value.number);
}

test "Object locale dispatch keeps genuine exceptions, exact nonconstructor status, and distinct own builtins" {
    var vm: State = .{};
    const value = try vm.run(
        "let f=Object.prototype.toLocaleString;let ok=0;" ++
            "for(let v of [null,undefined,Object.create(null),{toString:7}]){try{f.call(v)}catch(e){if(e instanceof TypeError)ok++}}" ++
            "try{new Object.prototype.toLocaleString()}catch(e){if(e instanceof TypeError)ok++}" ++
            "let a={toString:f};try{f.call(a)}catch(e){if(e instanceof RangeError)ok++}ok;",
        null,
    );
    try std.testing.expectEqual(@as(f64, 6), value.number);
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("[1].toLocaleString();", null));
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("Object(1n).toLocaleString();", null));
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("Object.prototype.toLocaleString.call(true);", null));
}

test "generic Object locale dispatch reaches live Array join including fallback" {
    var vm: State = .{};
    const result = try vm.run(
        "let a=[1,2], n=0;let p=Object.create(Array.prototype);" ++
            "Object.defineProperty(p,'join',{get:function(){n++;return function(){return this===a&&arguments.length===0}}});" ++
            "Object.setPrototypeOf(a,p);let f=Object.prototype.toLocaleString;let one=f.call(a,3);" ++
            "Object.defineProperty(a,'join',{value:0});one&&n===1&&f.call(a)==='[object Array]';",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "Iterator join distinguishes separator coercion, next acquisition, and close" {
    var vm: State = .{};
    const value = try vm.run(
        "let order='';let it={get next(){order+='n';return function(){return {done:true}}},return(){order+='r';return {}}};" ++
            "try{Iterator.prototype.join.call(it,{toString(){order+='s';throw 7}})}catch(e){order+=e}order;",
        null,
    );
    try std.testing.expectEqualStrings("sr7", value.string.slice());
}

test "Iterator join consumes nullish slots and closes only on content conversion" {
    var vm: State = .{};
    const value = try vm.run(
        "let a=['α',null,3n,undefined].values().join('β');let n=0;" ++
            "let it={next(){return {done:false,value:Symbol()}},return(){n++;return {}}};" ++
            "let r;try{Iterator.prototype.join.call(it)}catch(e){r=a+'|'+n+':'+e.name}r",
        null,
    );
    try std.testing.expectEqualStrings("αββ3β|1:TypeError", value.string.slice());
}

test "Iterator join bounded native dispatch restores its counter on nested calls" {
    var depth: NativeDispatchDepth = .{};
    for (0..max_call_depth) |_| try std.testing.expect(depth.enter());
    try std.testing.expect(!depth.enter());
    depth.leave();
    try std.testing.expect(depth.enter());
    for (0..max_call_depth) |_| depth.leave();
    try std.testing.expectEqual(@as(usize, 0), depth.active);

    var vm: State = .{};
    const value = try vm.run(
        "let inner=['a','b'].values();let x=[{toString(){return inner.join('-')}}].values().join('|');" ++
            "x+':'+[1,2].values().join('.')",
        null,
    );
    try std.testing.expectEqualStrings("a-b:1.2", value.string.slice());
}

test "Iterator join leaves implementation and budget refusal uncatchable" {
    var vm: State = .{};
    const clean = try vm.run(
        "try{Iterator.prototype.join.call(function(){})}catch(e){e instanceof TypeError}",
        null,
    );
    try std.testing.expect(clean.boolean);
    try std.testing.expectError(error.WorkLimit, vm.runBudget(
        "let step={value:undefined,done:false};let it={next(){return step},return(){return {}}};" ++
            "try{Iterator.prototype.join.call(it,'')}catch(e){'incorrect JS throw'}",
        null,
        650,
    ));
    try std.testing.expectError(error.ObjectLimit, vm.run(
        "let it={next(){return {value:undefined,done:false}},return(){return {}}};" ++
            "try{Iterator.prototype.join.call(it,'')}catch(e){'incorrect JS throw'}",
        null,
    ));
}

test "Iterator includes validates without coercion and observes skipped values" {
    var vm: State = .{};
    const value = try vm.run(
        "let effects='',i=0;let it={get next(){effects+='n';return function(){i++;return {get value(){effects+='v';return i},done:i>2}}},return(){effects+='r';return {}}};" ++
            "let f=Iterator.prototype.includes;try{f.call(it,2,{valueOf(){effects+='c';return 0}})}catch(e){effects+=e.name}" ++
            "let match=f.call(it,2,1);match&&effects==='rTypeErrornvvr';",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "Iterator includes shares SameValueZero and drains Infinity without close" {
    var vm: State = .{};
    const value = try vm.run(
        "let a=[NaN,-0,2n].values();let one=a.includes(NaN)&&a.includes(0)&&a.includes(2n);" ++
            "let i=0,r=0;let it={next(){i++;return {value:1,done:i>2}},return(){r++;return {}}};" ++
            "let missed=Iterator.prototype.includes.call(it,1,Infinity);one&&!missed&&i===3&&r===0;",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "Iterator concat survives transactions and lazily drains ordered captured openers" {
    var vm: State = .{};
    _ = try vm.run("let a=[1,2], b=[3];let c=Iterator.concat(a,b);", null);
    const first = try vm.run("c.next().value", null);
    try std.testing.expectEqual(@as(f64, 1), first.number);
    try std.testing.expectError(error.ScriptThrow, vm.run("c.next();throw 9", null));
    const rest = try vm.run("c.join(':')", null);
    try std.testing.expectEqualStrings("2:3", rest.string.slice());
}

test "Iterator concat unstarted return never opens and started return closes once" {
    var vm: State = .{};
    const v = try vm.run(
        "let n=0;let i={next(){return {value:1}},return(){n+=4;return {}}};let a={};a[Symbol.iterator]=function(){n++;return i};" ++
            "let x=Iterator.concat(a);x.return();let y=Iterator.concat(a);y.next();y.return();y.return();n",
        null,
    );
    try std.testing.expectEqual(@as(f64, 5), v.number);
}

test "Iterator dispose retrieves inherited return once with the exact live receiver" {
    var vm: State = .{};
    const result = try vm.run(
        "let hits=0;let p={get return(){if(this===it)hits++;return function(){if(this===it)hits+=2;if(arguments.length===0)hits+=4;return false}},get next(){throw 12}};" ++
            "let it=Object.create(p);let v=Iterator.prototype[Symbol.dispose].call(it,91);v===undefined&&hits===7",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "Iterator dispose restores guarded dispatch after native nesting and a script throw" {
    var vm: State = .{};
    const result = try vm.run(
        "let f=Iterator.prototype[Symbol.dispose],hits=0;let inner={return(){hits++;throw 5}};" ++
            "let outer={return(){return f.call(inner)}};try{f.call(outer)}catch(e){if(e===5)hits+=2};" ++
            "inner.return=function(){hits+=4;return false};f.call(outer);hits===7",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "Iterator flatMap carries stable inner ownership across transactions" {
    var vm: State = .{};
    const first = try vm.run(
        "var f=[4,5].values().flatMap((v,i)=>[v,v+i+1]);f.next().value",
        null,
    );
    try std.testing.expectEqual(@as(f64, 4), first.number);
    try std.testing.expectError(error.MissingBinding, vm.run("f.next();missingName", null));
    const second = try vm.run("f.next().value", null);
    try std.testing.expectEqual(@as(f64, 5), second.number);
}

test "Iterator flatMap closes active inner before outer and preserves first script throw" {
    var vm: State = .{};
    const result = try vm.run(
        "let l='',p={next(){return {value:1}},return(){l+='o';throw 3}},q={next(){return {value:2}},return(){l+='i';throw 7}};" ++
            "let f=Iterator.prototype.flatMap.call(p,()=>q);f.next();let err;try{f.return()}catch(e){err=e};l==='io'&&err===7&&f.return().done",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "Iterator zip longest keeps captured padding and live column progress across transactions" {
    var vm: State = .{};
    const first = try vm.run(
        "var z=Iterator.zip([[1,2],[3]],{mode:'longest',padding:[8,9]});z.next().value.join(':')",
        null,
    );
    try std.testing.expectEqualStrings("1:3", first.string.slice());
    try std.testing.expectError(error.MissingBinding, vm.run("z.next();missingName", null));
    const last = try vm.run("z.next().value.join(':')+':'+z.next().done", null);
    try std.testing.expectEqualStrings("2:9:true", last.string.slice());
}

test "Iterator zip strict unequal tail checks done without value" {
    var vm: State = .{};
    const result = try vm.run(
        "let n=0;let b={next(){return {get value(){throw 7}}},return(){n++;return {}}};" ++
            "let z=Iterator.zip([[],b],{mode:'strict'});let why;try{z.next()}catch(e){why=e.name};why+':'+n+':'+z.next().done",
        null,
    );
    try std.testing.expectEqualStrings("TypeError:1:true", result.string.slice());
}

test "object literal prototype setter defines only a fresh prototype edge" {
    var vm: State = .{};
    const result = try vm.run(
        "let n=0;let r={x:7};let o={['__proto__']:4,__proto__:r};let p={__proto__:(n++,2)};let q={__proto__:null};" ++
            "o.x===7&&o.__proto__===4&&Object.getPrototypeOf(o)===r&&n===1&&Object.getPrototypeOf(p)===Object.prototype&&" ++
            "!Object.hasOwn(p,'__proto__')&&Object.getPrototypeOf(q)===null&&!Object.hasOwn(q,'__proto__')",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "object literal duplicate prototype setter fails initial validation in dead code" {
    var vm: State = .{};
    var phase: ?FailurePhase = null;
    var sink: TestSink = .{};
    const host: Host = .{ .ctx = &sink, .call = TestSink.callback };
    try std.testing.expectError(error.InvalidSyntax, vm.runBudgetWithPhase(
        "fixture.join('never',true);if(false){({__proto__:null,'__proto__':null})}",
        host,
        default_steps,
        &phase,
    ));
    try std.testing.expectEqual(@as(?FailurePhase, .parse), phase);
    try std.testing.expectEqual(0, sink.calls);
}

test "ordinary computed method retains its canonical name and live receiver" {
    var vm: State = .{};
    const result = try vm.run(
        "let n=0,s=Symbol('tag');let a={[(n++,s)](){return this.x}};let b={x:8,run:a[s]};delete a[s];" ++
            "n===1&&b.run()===8&&b.run.name==='[tag]'&&!Object.hasOwn(b.run,'prototype')",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "ordinary computed method does not generalize super writes or inherited setter writes" {
    var vm: State = .{};
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("let x={['m'](){super.m=1}};", null));
    const result = try vm.run(
        "let n=0;let p={x:6,set m(v){n++}};let o={__proto__:p,['m'](){return this.x}};" ++
            "Object.getPrototypeOf(o)===p&&n===0&&o.m()===6",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "ordinary literal super keeps the home and exact getter and call receiver" {
    var vm: State = .{};
    const v = try vm.run(
        "let a={get x(){return this.n},m(){return this.n+1}};let o={__proto__:a,['m'](x=super.x){return x+':'+(super.m)()}};" ++
            "let b={n:8,m:o.m};b.m()",
        null,
    );
    try std.testing.expectEqualStrings("8:9", v.string.slice());
}

test "ordinary literal super reads live base before observable computed key coercion" {
    var vm: State = .{};
    const v = try vm.run(
        "let a={x:1},b={x:2},c={x:3};let o={__proto__:a,m(){return super[(Object.setPrototypeOf(o,b),key)]}};" ++
            "let key={toString(){Object.setPrototypeOf(o,c);return 'x'}};o.m()",
        null,
    );
    try std.testing.expectEqual(@as(f64, 2), v.number);
}

test "ordinary literal super leaves separate method scopes unavailable" {
    var vm: State = .{};
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("let o={m(){super()}};", null));
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("let o={m(){return (()=>super.x)()}};", null));
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("let o={m(){return delete super.x}};", null));
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("class A{m(){return super.x}}", null));
}

test "ordinary native errors share stable realm prototypes and inherited constructor descriptors" {
    var vm: State = .{};
    const result = try vm.run(
        "let e=new TypeError('x');let p=TypeError.prototype;let d=Object.getOwnPropertyDescriptor(p,'constructor');" ++
            "e.constructor===TypeError&&Object.getPrototypeOf(e)===p&&Object.getPrototypeOf(p)===Error.prototype&&" ++
            "!Object.hasOwn(e,'constructor')&&d.value===TypeError&&d.writable&&!d.enumerable&&d.configurable",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "observable ordinary error roots respect live prototype members without changing the error brand" {
    var vm: State = .{};
    const result = try vm.run(
        "let e=new TypeError('x');let p=TypeError.prototype;p.constructor=17;p.name='Changed';" ++
            "e.constructor===17&&e.toString()==='Changed: x'&&e instanceof Error&&e instanceof TypeError&&" ++
            "Object.prototype.toString.call(p)==='[object Object]'",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "AggregateError initializes message then live inherited cause then iterator" {
    var vm: State = .{};
    const result = try vm.run(
        "let log='',m={toString(){log+='m';return 'message'}},p={get cause(){log+='c';return undefined}};" ++
            "let o={__proto__:p},i={get [Symbol.iterator](){log+='i';return function(){return [1,2].values()}}};" ++
            "let e=new AggregateError(i,m,o);log+':'+Object.hasOwn(e,'cause')+':'+e.errors.join(',')",
        null,
    );
    try std.testing.expectEqualStrings("mci:true:1,2", result.string.slice());
}

test "AggregateError snapshots a fresh errors array and leaves abrupt iterator return untouched" {
    var vm: State = .{};
    const result = try vm.run(
        "let n=0,r={};r[Symbol.iterator]=function(){return {next(){throw 7},return(){n++;return {}}}};" ++
            "try{AggregateError(r)}catch(e){if(e===7)n++};let a=[1],x=AggregateError(a);a[0]=2;" ++
            "n===1&&x.errors!==a&&x.errors[0]===1&&x.constructor===AggregateError&&x instanceof Error",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "Error.isError uses internal native brand and does not access mutable shape" {
    var vm: State = .{};
    const result = try vm.run(
        "let n=0,e=new Error(),fake={__proto__:Error.prototype};Object.defineProperty(e,'constructor',{get(){n++;throw 4}});" ++
            "fake[Symbol.toStringTag]='Error';Error.isError(e)&&Error.isError(new AggregateError([]))&&" ++
            "!Error.isError(fake)&&!Error.isError(Error.prototype)&&!Error.isError(Error)&&n===0",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "Error.isError callable remains real nonconstructor and live static getter stays separate" {
    var vm: State = .{};
    const result = try vm.run(
        "let f=Error.isError;let rejected=false;try{new f()}catch(e){rejected=e instanceof TypeError};" ++
            "Object.defineProperty(Error,'isError',{get(){return function(){return this===Error?42:0}}});" ++
            "rejected&&f.name==='isError'&&f.length===1&&f(new TypeError)&&Error.isError()===42",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "ordinary Error observes message before live inherited cause and installs own nonenumerable fields" {
    var vm: State = .{};
    const result = try vm.run(
        "let l='',m={toString(){l+='m';return 'bad'}},p={get cause(){l+=this===o?'c':'X';return undefined}},o={__proto__:p};" ++
            "let e=new TypeError(m,o),c=Object.getOwnPropertyDescriptor(e,'cause');" ++
            "l==='mc'&&e.message==='bad'&&e.cause===undefined&&Object.hasOwn(e,'cause')&&" ++
            "c.writable&&c.configurable&&!c.enumerable&&Object.keys(e).length===0&&Error.isError(e)",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "ordinary Error abrupt message conversion never observes cause and cause is not coerced" {
    var vm: State = .{};
    const result = try vm.run(
        "let n=0,o={get cause(){n++;return 8}},m={toString(){throw 9}};let err;try{Error(m,o)}catch(e){err=e};" ++
            "let c={toString(){n++;throw 10}},e=new RangeError(undefined,{cause:c});" ++
            "err===9&&n===0&&!Object.hasOwn(e,'message')&&e.cause===c",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "Iterator zipKeyed keeps canonical keys and live own descriptor selection" {
    var vm: State = .{};
    const result = try vm.run(
        "let s=Symbol('s'),p={get first(){delete p.skip;return [1]},skip:[9],['__proto__']:[5],[s]:[7]};" ++
            "let r=Iterator.zipKeyed(p).next().value,d=Object.getOwnPropertyDescriptor(r,'__proto__');" ++
            "Object.getPrototypeOf(r)===null&&r.first===1&&!Object.hasOwn(r,'skip')&&d.value===5&&" ++
            "d.writable&&d.enumerable&&d.configurable&&r[s]===7",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "Iterator zipKeyed retains keyed padding and produces fresh objects across transactions" {
    var vm: State = .{};
    const first = try vm.run(
        "var z=Iterator.zipKeyed({a:[1],b:[3,4]},{mode:'longest',padding:{a:7,b:8}});var first=z.next().value;first.a+':'+first.b",
        null,
    );
    try std.testing.expectEqualStrings("1:3", first.string.slice());
    try std.testing.expectError(error.MissingBinding, vm.run("z.next();missingName", null));
    const second = try vm.run("let r=z.next().value; (r!==first)+':'+r.a+':'+r.b+':'+z.next().done", null);
    try std.testing.expectEqualStrings("true:7:4:true", second.string.slice());
}

test "concat reads live spreadability once, and preserves sparse inherited positions" {
    var state: State = .{};
    const result = try state.run(
        \\let trace='';
        \\let proto={1:'inherited'};
        \\let like={__proto__:proto,0:'own',get length(){trace+='L';return 3}};
        \\let a=[1];Object.defineProperty(a,Symbol.isConcatSpreadable,{value:false});
        \\Object.defineProperty(like,Symbol.isConcatSpreadable,{get(){trace+='S';return true}});
        \\let out=a.concat(like,9);
        \\trace==='SL'&&out.length===5&&out[0]===a&&out[1]==='own'&&out[2]==='inherited'&&!(3 in out)&&out[4]===9;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "concat generic receiver skips constructor and checks spreadable before length" {
    var state: State = .{};
    const result = try state.run(
        \\let trace='';let item={get constructor(){throw 7},get length(){trace+='L';return 0}};
        \\Object.defineProperty(item,Symbol.isConcatSpreadable,{get(){trace+='S';return false}});
        \\let out=Array.prototype.concat.call(item,7);
        \\trace==='S'&&out.length===2&&out[0]===item&&out[1]===7;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "concat retains ordinary callable singleton identity after checking live own spreadability" {
    var state: State = .{};
    const result = try state.run(
        \\const f=function(){}; const a=[].concat(f); let n=0;
        \\Object.defineProperty(f,Symbol.isConcatSpreadable,{get(){n++;return this!==f}});
        \\const b=[].concat(f);
        \\n===1&&a.length===1&&b.length===1&&a[0]===f&&b[0]===f;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "concat refuses genuinely spreadable callables, not the ordinary false default" {
    var state: State = .{};
    try std.testing.expectError(error.UnsupportedSyntax, state.run(
        \\const f=function(){}; Object.defineProperty(f,Symbol.isConcatSpreadable,{value:true});
        \\[].concat(f);
    , null));
}

test "concat callable inherits live Object.prototype spreadability and own undefined shadows it" {
    var state: State = .{};
    const result = try state.run(
        \\const f=function(){},g=function(){}; let seen=0;
        \\Object.defineProperty(Object.prototype,Symbol.isConcatSpreadable,{get(){if(this===f)seen++;return false}});
        \\Object.defineProperty(g,Symbol.isConcatSpreadable,{value:undefined});
        \\const a=[];
        \\Object.defineProperty(a,Symbol.isConcatSpreadable,{value:true});
        \\const r=a.concat(f,g);
        \\seen===1&&r.length===2&&r[0]===f&&r[1]===g;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "concat directly preserves supported intrinsic callable arguments and consults their live own descriptors" {
    var state: State = .{};
    const result = try state.run(
        \\const f=Math.abs; const r=[].concat(Array,f); let n=0;
        \\Object.defineProperty(f,Symbol.isConcatSpreadable,{get(){n++;return this!==f}});
        \\const s=[].concat(f);
        \\r.length===2&&r[0]===Array&&r[1]===f&&s.length===1&&s[0]===f&&n===1;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "concat sees Error constructor spreadability inherited by genuine native errors" {
    var state: State = .{};
    const result = try state.run(
        \\let n=0;
        \\Object.defineProperty(Error,Symbol.isConcatSpreadable,{get(){n++;return this!==TypeError}});
        \\const s=[].concat(TypeError);
        \\s.length===1&&s[0]===TypeError&&n===1;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "concat virtual Array.prototype constructor shadows the real lower Object.prototype" {
    var state: State = .{};
    const result = try state.run(
        \\Object.defineProperty(Object.prototype,'constructor',{get(){throw 7}});
        \\const a=[1];const out=a.concat(2);
        \\out.length===2&&out[0]===1&&out[1]===2;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "array species slice-coercion-before-species" {
    var state: State = .{};
    const result = try state.run(
        \\let n='';const a=[8,9],start={valueOf(){n+='S';return 0}},end={valueOf(){n+='E';return 1}};Object.defineProperty(a,'constructor',{get(){n+='C';return {get [Symbol.species](){n+='P';return null}}}});const r=a.slice(start,end);n==='SECP'&&r.length===1&&r[0]===8
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "array species map-validates-callback-before-ctor" {
    var state: State = .{};
    const result = try state.run(
        \\let n=0;const a=[1];Object.defineProperty(a,'constructor',{get(){n++;throw 8}});let ok=false;try{a.map(1)}catch(e){ok=e.name==='TypeError'}ok&&n===0
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "array species flat-depth-before-species" {
    var state: State = .{};
    const result = try state.run(
        \\let n='';const a=[[7]],depth={valueOf(){n+='D';return 1}};Object.defineProperty(a,'constructor',{get(){n+='C';return undefined}});const r=a.flat(depth);n==='DC'&&r[0]===7
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "array species splice-species-mutation-switches-real-writes" {
    var state: State = .{};
    const result = try state.run(
        \\const a=[1,2,3];Object.defineProperty(a,'constructor',{get(){Object.defineProperty(a,0,{writable:false});return undefined}});let ok=false;try{a.splice(0,1)}catch(e){ok=e.name==='TypeError'}ok&&a[0]===1
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "array species change-by-copy-does-not-read-species" {
    var state: State = .{};
    const result = try state.run(
        \\let n=0;const a=[1,2];Object.defineProperty(a,'constructor',{get(){n++;throw 8}});const r=a.toSpliced(0,1);n===0&&r.length===1&&r[0]===2
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "DisposableStack captures live methods, moves ownership and calls in LIFO order once" {
    var state: State = .{};
    const result = try state.run(
        \\let log='',reads=0;const s=new DisposableStack();
        \\const r={get [Symbol.dispose](){reads++;return function(){if(this===r)log+='u'}}};
        \\s.use(r);s.adopt('a',v=>{log+=v});s.defer(()=>{log+='d'});
        \\const t=s.move();s.dispose();
        \\Object.defineProperty(r,Symbol.dispose,{value:function(){throw 8}});
        \\t[Symbol.dispose]();t.dispose();
        \\s.disposed&&t.disposed&&reads===1&&log==='dau'&&t instanceof DisposableStack&&
        \\DisposableStack.prototype[Symbol.dispose]===DisposableStack.prototype.dispose;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "DisposableStack premarks disposed and creates genuine nested suppression with exact values" {
    var state: State = .{};
    const result = try state.run(
        \\const s=new DisposableStack();let log='',caught;
        \\s.defer(()=>{if(s.disposed)log+='1';throw 1});
        \\s.defer(()=>{log+='2';s.dispose();throw 2});
        \\s.defer(()=>{log+='3';throw 3});
        \\try{s.dispose()}catch(e){caught=e}
        \\log==='321'&&caught instanceof SuppressedError&&caught.error===1&&
        \\caught.suppressed instanceof SuppressedError&&caught.suppressed.error===2&&caught.suppressed.suppressed===3;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "DisposableStack branding rejects prototypes and preserves one abrupt completion verbatim" {
    var state: State = .{};
    const result = try state.run(
        \\const s=new DisposableStack();let a,b;
        \\try{DisposableStack.prototype.dispose.call(Object.create(s))}catch(e){a=e instanceof TypeError}
        \\const marker={};s.defer(()=>{throw marker});try{s.dispose()}catch(e){b=e}
        \\a&&b===marker&&s.disposed&&s.dispose()===undefined;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test {
    _ = @import("owned_dom.zig");
}

test "intrinsic prototype references mutate live inherited array indices while preserving local shadowing" {
    const state = try std.testing.allocator.create(State);
    defer std.testing.allocator.destroy(state);
    state.* = .{};
    const value = try state.run(
        "let values=[1,,3];Array['prototype'][1]=7;" ++
            "const got=values.reduce((sum,v)=>sum+v,0);" ++
            "const root=Array.prototype;const same=root[1]===7;delete Array.prototype[1];" ++
            "Object.prototype[1]=5;const generic=Array.prototype.map.call({length:3},v=>v*2)[1];" ++
            "delete Object['prototype'][1];" ++
            "const own=(function(Array){Array.prototype[1]=9;return Array.prototype[1];})({prototype:{}});" ++
            "got===11&&same&&generic===10&&own===9&&!Object.prototype.hasOwnProperty('1')&&!(1 in values);",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "array pattern elision skips iterator value but unfinished ownership closes" {
    var state: State = .{};
    const result = try state.run(
        "var trace='';const input={[Symbol.iterator](){return {" ++
            "next(){trace+='n';return {get done(){trace+='d';return false},get value(){trace+='v';return 7}}}," ++
            "return(){trace+='r';return {}}}}};let [,x]=input; x===7&&trace==='ndndvr';",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "array pattern preserves a consumer throw over its iterator close" {
    var state: State = .{};
    const result = try state.run(
        "var calls=0;const marker={};const input={[Symbol.iterator](){return {" ++
            "next(){return {done:false,value:undefined}},get return(){calls++;throw 8}}}};" ++
            "function init(){throw marker} var caught;try{let [x=init()]=input;}catch(err){caught=err}" ++
            "caught===marker&&calls===1;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "RegExpVm ordinary complete scripts preserve matcher and runtime observations" {
    const cases = @import("regexp_ascii_vm_cases.zig");
    for (cases.ordinary) |source| {
        var state: State = .{};
        const result = try state.run(source, null);
        try std.testing.expect(result == .boolean and result.boolean);
    }
}

test "RegExpVm a committed literal retains its owned matcher across source lifetimes" {
    var state: State = .{};
    _ = try state.run("let carried = /(work|word)/i;", null);
    const next = "let r = carried.exec('WORD'); r[0]==='WORD' && r[1]==='WORD' && r.index===0;";
    const result = try state.run(next, null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test {
    _ = @import("bigint_intrinsic.zig");
    _ = @import("bigint_intrinsic_cases.zig");
    _ = @import("bigint_reclaim_cases.zig");
}

test "every VM field that can hold a value is a BigInt root" {
    try std.testing.expectEqualStrings("", comptime bigint_reclaim.unvisited(Value, State, &bigint_reclaim.state_roots));
    try std.testing.expectEqualStrings("", comptime bigint_reclaim.unvisited(Value, Parser, &bigint_reclaim.parser_roots));
}
