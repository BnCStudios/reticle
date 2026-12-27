//! Budgeted stack-based ES2020+ bytecode VM.
//!
//! Enforces fail-closed budgets (`max_instructions`, `max_call_depth`,
//! `max_heap_objects`, `max_string_bytes`, `max_microtasks`), supports
//! lexical closures, prototype chains, `try`/`catch`/`finally` unwinding,
//! `Promise` microtask queue draining, `console.log` capture, and host bindings.

const std = @import("std");
const async_functions = @import("vm/async_functions.zig");
const async_generators = @import("vm/async_generators.zig");
const budget_mod = @import("vm/budget.zig");
const builtins = @import("builtins.zig");
const bytecode = @import("bytecode.zig");
const calls = @import("vm/calls.zig");
const collect_mod = @import("vm/collect.zig");
const compiler = @import("compiler.zig");
const convert = @import("vm/convert.zig");
const copy_props = @import("vm/copy_props.zig");
const eval_mod = @import("vm/eval.zig");
const errors_mod = @import("vm/errors.zig");
const generators = @import("vm/generators.zig");
const globals = @import("vm/globals.zig");
const interpreter = @import("vm/interpreter.zig");
const iteration = @import("vm/iteration.zig");
const lazy = @import("builtins/lazy.zig");
const modules_mod = @import("modules.zig");
const muting = @import("vm/muting.zig");
const operators = @import("vm/operators.zig");
const parser = @import("parser.zig");
const promises = @import("vm/promises.zig");
const properties = @import("vm/properties.zig");
const proxy = @import("vm/proxy.zig");
const regexp = @import("regexp.zig");
const regexp_statics = @import("builtins/regexp_statics.zig");
const text = @import("vm/text.zig");
const time_value = @import("dates/time_value.zig");
const clock_mod = @import("dates/clock.zig");
const units_mod = @import("vm/units.zig");
const value = @import("value.zig");

const ArrayStringFrame = convert.ArrayStringFrame;
const CallFrame = calls.CallFrame;
const Microtask = promises.Microtask;

pub const CodePolicy = eval_mod.Policy;
pub const Value = value.Value;

pub const Limits = struct {
    /// Of one task of the host. The same page ends at the same place everywhere. Few
    /// here, for programs that only compute; an embedder that shows pages sets its own.
    max_instructions: usize = 500_000,
    /// What a page that was often stopped still gets for a task; `resetInstructionCount`.
    min_instructions: usize = 500_000,
    max_call_depth: usize = 64,
    max_stack_size: usize = 4096,
    /// How many jobs can wait at a time. What they do counts as instructions.
    max_microtasks: usize = 65_536,
    /// Of a Map or Set, as in Chrome. The limits of the heap come first for most.
    max_collection_entries: usize = 1 << 24,
    max_unhandled_rejections: usize = 256,
    max_console_bytes: usize = 256 * 1024,
    max_json_depth: usize = 64,
    max_json_bytes: usize = 2 * 1024 * 1024,
    initial_now_ms: i64 = 0,
    /// Lets `initial_now_ms` go on by itself. Without it time stands still.
    clock: ?clock_mod.Clock = null,
    time_zone: time_value.Zone = .{},
    heap: value.HeapLimits = .{},
    parser: parser.Limits = .{},
};

pub const Error = parser.Error || compiler.Error || value.HeapError || error{
    InstructionLimitExceeded,
    CallDepthExceeded,
    StackOverflow,
    StackUnderflow,
    MicrotaskLimitExceeded,
    JsException,
};

pub const SymbolRegistryEntry = struct {
    key: []const u8,
    sym: *value.JsSymbol,
};

pub const Vm = struct {
    backing: std.mem.Allocator,
    limits: Limits,
    heap: value.Heap,
    /// The `let`, `const` and classes of scripts. The end of every chain of scopes.
    global_env: *value.Env,
    /// `globalThis`, whose properties are the other global variables; `vm/globals.zig`.
    global_object: *value.JsObject,
    global_hints: globals.Hints = .{},
    has_long_scope: bool = false,
    /// How much `limits.max_instructions` is raised for a change that has begun.
    raised_by: usize = 0,
    chunks: std.ArrayListUnmanaged(bytecode.Chunk) = .empty,
    /// Which chunks belong together, and are freed together.
    units: units_mod.Units,
    /// What keeps objects alive while script runs, from the innermost outwards.
    frames: ?*const collect_mod.Frame = null,
    holds: ?*const collect_mod.Hold = null,
    /// How many running native functions may have values that nobody else knows of.
    blind: u32 = 1,
    /// What the last script returned, until the next one runs.
    last_result: Value = .undefined,
    kept_during_job: std.ArrayListUnmanaged(Value) = .empty,
    host: ?collect_mod.Host = null,
    stack: std.ArrayListUnmanaged(Value) = .empty,
    microtasks: std.ArrayListUnmanaged(Microtask) = .empty,
    modules: modules_mod.State = .{},
    module_loader: ?modules_mod.Loader = null,
    symbol_registry: std.ArrayListUnmanaged(SymbolRegistryEntry) = .empty,
    rejected_promises: std.ArrayListUnmanaged(*value.JsPromise) = .empty,
    unhandled_rejections: std.ArrayListUnmanaged(Value) = .empty,
    draining_microtasks: bool = false,
    /// How many at the start of `microtasks` are over.
    microtasks_done: usize = 0,
    /// How often a failure of the engine took all jobs off the list.
    microtask_drops: usize = 0,
    console_buf: std.ArrayListUnmanaged(u8) = .empty,
    instruction_count: usize = 0,
    /// Where `instruction_count` was when the task began.
    task_start: usize = 0,
    /// How many tasks used up their instructions.
    stopped_tasks: u6 = 0,
    /// Elements that native loops visited, not yet turned into instructions.
    element_debt: usize = 0,
    call_depth: usize = 0,
    /// What finished calls leave for the next ones, at most one per level of calls.
    spare_frames: std.ArrayListUnmanaged(CallFrame) = .empty,
    virtual_now_ms: i64 = 0,
    /// What comes on top of `virtual_now_ms`.
    since_now: clock_mod.Since = .{},
    thrown: ?Value = null,
    leaving: ?muting.Leaving = null,
    in_construct_call: bool = false,
    /// Whether script can turn text into code. Not unless the embedder says so.
    code_policy: ?CodePolicy = null,
    /// The value so far of the script that runs.
    completion: Value = .undefined,
    /// `%eval%`
    eval_fn: ?*value.JsNativeFn = null,
    /// What `new` was used on while a native constructor starts; `instances.zig`.
    new_target: Value = .undefined,
    /// `thrown` holds this while a generator leaves because of `return()`: its
    /// `finally` blocks run, its `catch` blocks do not.
    return_marker: *value.JsSymbol,
    /// `%ThrowTypeError%`
    throw_type_error: *value.JsNativeFn,
    missing: errors_mod.Missing = .{},
    /// The arrays passed to template tags, by the constant they come from.
    template_cache: std.AutoHashMapUnmanaged(*const bytecode.ConstVal, *value.JsArray) = .empty,
    array_string_frame: ?*const ArrayStringFrame = null,
    array_proto: *value.JsObject,
    string_proto: *value.JsObject,
    map_proto: *value.JsObject,
    set_proto: *value.JsObject,
    weak_map_proto: *value.JsObject,
    weak_set_proto: *value.JsObject,
    generator_proto: *value.JsObject,
    async_generator_proto: *value.JsObject,
    bigint_proto: *value.JsObject,
    promise_proto: *value.JsObject,
    regexp_proto: *value.JsObject,
    regexp_ctor: *value.JsNativeFn = undefined,
    last_match: regexp_statics.LastMatch = .{},
    regexp_string_iterator_proto: *value.JsObject = undefined,
    url_proto: *value.JsObject,
    url_search_params_proto: *value.JsObject,
    object_proto: *value.JsObject,
    function_proto: *value.JsObject,
    async_function_proto: *value.JsObject,
    generator_function_proto: *value.JsObject,
    async_generator_function_proto: *value.JsObject,
    symbol_proto: *value.JsObject,
    boolean_proto: *value.JsObject,
    number_proto: *value.JsObject,
    array_buffer_proto: *value.JsObject,
    data_view_proto: *value.JsObject,
    typed_array_proto: *value.JsObject,
    /// What `builtins/lazy.zig` made, and the prototypes it sets.
    lazy_made: lazy.Made = .initFill(null),
    date_proto: ?*value.JsObject = null,
    temporal_duration_proto: ?*value.JsObject = null,
    temporal_instant_proto: ?*value.JsObject = null,
    temporal_plain_date_proto: ?*value.JsObject = null,
    temporal_plain_date_time_proto: ?*value.JsObject = null,
    temporal_plain_time_proto: ?*value.JsObject = null,
    object_ctor: *value.JsNativeFn = undefined,
    array_ctor: *value.JsNativeFn = undefined,
    promise_ctor: *value.JsNativeFn = undefined,
    array_buffer_ctor: *value.JsNativeFn = undefined,
    typed_array_protos: std.EnumArray(value.TypedArrayKind, *value.JsObject),
    typed_array_ctors: std.EnumArray(value.TypedArrayKind, *value.JsNativeFn) = undefined,
    array_iterator_proto: *value.JsObject,
    string_iterator_proto: *value.JsObject,
    /// `%Iterator.prototype%`
    iterator_proto: *value.JsObject = undefined,
    iterator_ctor: *value.JsNativeFn = undefined,
    iterator_helper_proto: *value.JsObject = undefined,
    wrapped_iterator_proto: *value.JsObject = undefined,
    map_iterator_proto: *value.JsObject = undefined,
    set_iterator_proto: *value.JsObject = undefined,
    text_encoder_proto: *value.JsObject,
    text_decoder_proto: *value.JsObject,
    error_proto: *value.JsObject,
    type_error_proto: *value.JsObject,
    range_error_proto: *value.JsObject,
    reference_error_proto: *value.JsObject,
    syntax_error_proto: *value.JsObject,
    eval_error_proto: *value.JsObject,
    uri_error_proto: *value.JsObject,
    aggregate_error_proto: *value.JsObject,
    sym_iterator: *value.JsSymbol,
    sym_async_iterator: *value.JsSymbol,
    sym_to_string_tag: *value.JsSymbol,
    sym_to_primitive: *value.JsSymbol,
    sym_species: *value.JsSymbol,
    sym_has_instance: *value.JsSymbol,
    sym_is_concat_spreadable: *value.JsSymbol,
    sym_match: *value.JsSymbol,
    sym_match_all: *value.JsSymbol,
    sym_replace: *value.JsSymbol,
    sym_search: *value.JsSymbol,
    sym_split: *value.JsSymbol,
    sym_unscopables: *value.JsSymbol,

    pub const declareLets = interpreter.declareLets;
    pub const push = interpreter.push;
    pub const pop = interpreter.pop;
    pub const peek = interpreter.peek;
    pub const takeHandler = interpreter.takeHandler;
    pub const handlerFor = interpreter.handlerFor;
    pub const isReturning = interpreter.isReturning;
    pub const runChunk = interpreter.runChunk;
    pub const runCode = interpreter.runCode;
    pub const execInstruction = interpreter.execInstruction;

    pub const chargeBigInt = budget_mod.chargeBigInt;
    pub const noteElements = budget_mod.noteElements;
    pub const noteCollection = budget_mod.noteCollection;
    pub const chargeBytes = budget_mod.chargeBytes;
    pub const chargeScan = budget_mod.chargeScan;
    pub const chargeText = budget_mod.chargeText;
    pub const chargeSearch = budget_mod.chargeSearch;
    pub const chargeCompared = budget_mod.chargeCompared;
    pub const chargeValueSearch = budget_mod.chargeValueSearch;
    pub const comparedBytes = budget_mod.comparedBytes;
    pub const find = budget_mod.find;
    pub const findOwn = budget_mod.findOwn;
    pub const findOwnNear = budget_mod.findOwnNear;
    pub const findSymbol = budget_mod.findSymbol;
    pub const findOwnSymbol = budget_mod.findOwnSymbol;
    pub const findVar = budget_mod.findVar;
    pub const chargeVarSearch = budget_mod.chargeVarSearch;
    pub const noteScope = budget_mod.noteScope;
    pub const storeProp = budget_mod.storeProp;
    pub const newRegExp = budget_mod.newRegExp;
    pub const copyRegExp = budget_mod.copyRegExp;
    pub const execRegExp = budget_mod.execRegExp;
    pub const chargeElements = budget_mod.chargeElements;
    pub const begin = budget_mod.begin;
    pub const finish = budget_mod.finish;
    pub const callWithin = budget_mod.callWithin;
    pub const chargeBigIntFormat = budget_mod.chargeBigIntFormat;

    pub const valueToString = convert.valueToString;
    pub const joinArray = convert.joinArray;
    pub const bigIntData = convert.bigIntData;
    pub const toPrimitive = convert.toPrimitive;
    pub const toNumeric = convert.toNumeric;
    pub const toNumber = convert.toNumber;
    pub const toIntegerOrInfinity = convert.toIntegerOrInfinity;
    pub const toObject = convert.toObject;

    pub const unitsOf = text.unitsOf;
    pub const unitString = text.unitString;
    pub const concat = text.concat;
    pub const substring = text.substring;
    pub const wellFormed = text.wellFormed;
    pub const decodeUtf8 = text.decodeUtf8;
    pub const toUsvString = text.toUsvString;
    pub const indexOfText = text.indexOf;

    pub const instanceOf = operators.instanceOf;
    pub const ordinaryHasInstance = operators.ordinaryHasInstance;
    pub const arithmetic = operators.arithmetic;
    pub const compareRelational = operators.compareRelational;
    pub const bigIntUnary = operators.bigIntUnary;
    pub const orderText = operators.orderText;
    pub const strictEqualsCharged = operators.strictEqualsCharged;
    pub const looseEqualsCharged = operators.looseEqualsCharged;

    pub const elementAt = properties.elementAt;
    pub const isBareHole = properties.isBareHole;
    pub const getSymbolProperty = properties.getSymbolProperty;
    pub const getProperty = properties.getProperty;
    pub const getNamed = properties.getNamed;
    pub const KeyBuffer = properties.KeyBuffer;
    pub const keyText = properties.keyText;
    pub const propertyKey = properties.propertyKey;
    pub const createData = properties.createData;
    pub const elementIndex = properties.elementIndex;
    pub const getPropertyWithReceiver = properties.getPropertyWithReceiver;
    pub const setProperty = properties.setProperty;
    pub const setPropertyChecked = properties.setPropertyChecked;
    pub const hasProperty = properties.hasProperty;
    pub const deleteProperty = properties.deleteProperty;
    pub const ownKeys = properties.ownKeys;

    pub const copyOwnProps = copy_props.copyOwnProps;
    pub const copyOther = copy_props.copyOther;
    pub const defineData = copy_props.defineData;

    pub const proxyOperation = proxy.proxyOperation;
    pub const proxyGet = proxy.proxyGet;
    pub const proxySet = proxy.proxySet;
    pub const proxyHas = proxy.proxyHas;
    pub const proxyDeleteProperty = proxy.proxyDeleteProperty;
    pub const proxySetProto = proxy.proxySetProto;
    pub const proxyOwnKeys = proxy.proxyOwnKeys;

    pub const makePair = iteration.makePair;
    pub const makeArrayIterator = iteration.makeArrayIterator;
    pub const makeIndexIterator = iteration.makeIndexIterator;
    pub const getIterator = iteration.getIterator;
    pub const getAsyncIterator = iteration.getAsyncIterator;
    pub const iterateWith = iteration.iterateWith;
    pub const makeIterResult = iteration.makeIterResult;
    pub const openIterator = iteration.openIterator;
    pub const stepIterator = iteration.stepIterator;
    pub const closeIterator = iteration.closeIterator;
    pub const collectIterable = iteration.collectIterable;
    pub const collectWith = iteration.collectWith;
    pub const appendTo = iteration.appendTo;

    pub const throwJsError = errors_mod.throwJsError;
    pub const throwNamedError = errors_mod.throwNamedError;
    pub const throwUninit = errors_mod.throwUninit;
    pub const errorProtoForName = errors_mod.errorProtoForName;
    pub const isUnlistedErrorName = errors_mod.isUnlistedErrorName;
    pub const mapNativeError = errors_mod.mapNativeError;

    pub const isMuted = muting.isMuted;

    pub const hold = collect_mod.hold;
    pub const callHolding = collect_mod.callHolding;
    pub const keepDuringJob = collect_mod.keepDuringJob;
    pub const safePoint = collect_mod.safePoint;
    pub const collect = collect_mod.collect;

    pub const functionWithin = eval_mod.functionWithin;

    pub const callValue = calls.callValue;
    pub const callVisible = calls.callVisible;
    pub const constructVisible = calls.constructVisible;
    pub const constructValue = calls.constructValue;
    pub const constructValueWithNewTarget = calls.constructValueWithNewTarget;

    pub const unhandledRejections = promises.unhandledRejections;
    pub const clearUnhandledRejections = promises.clearUnhandledRejections;
    pub const resolvePromise = promises.resolvePromise;
    pub const settlePromise = promises.settlePromise;
    pub const enqueueMicrotask = promises.enqueueMicrotask;
    pub const drainMicrotasks = promises.drainMicrotasks;
    pub const isLastMicrotask = promises.isLastMicrotask;

    pub const stepGenerator = generators.stepGenerator;

    pub const stepAsyncFrame = async_functions.stepAsyncFrame;

    pub const enqueueAsyncGenRequest = async_generators.enqueueAsyncGenRequest;
    pub const resumeAsyncGenFromAwait = async_generators.resumeAsyncGenFromAwait;

    pub fn init(backing: std.mem.Allocator, limits: Limits) Error!Vm {
        var heap = try value.Heap.init(backing, limits.heap);
        var heap_moved = false;
        errdefer if (!heap_moved) heap.deinit();

        const global_env = try heap.newEnv(null);
        const object_proto = try heap.newObject(null);
        const global_object = try heap.newObject(object_proto);
        const function_proto = try heap.newObject(object_proto);
        const async_function_proto = try heap.newObject(function_proto);
        const generator_function_proto = try heap.newObject(function_proto);
        const async_generator_function_proto = try heap.newObject(function_proto);
        const array_proto = try heap.newObject(object_proto);
        const string_proto = try heap.newObject(object_proto);
        const map_proto = try heap.newObject(object_proto);
        const set_proto = try heap.newObject(object_proto);
        const weak_map_proto = try heap.newObject(object_proto);
        const weak_set_proto = try heap.newObject(object_proto);
        const generator_proto = try heap.newObject(object_proto);
        const async_generator_proto = try heap.newObject(object_proto);
        const bigint_proto = try heap.newObject(object_proto);
        const promise_proto = try heap.newObject(object_proto);
        const regexp_proto = try heap.newObject(object_proto);
        const url_proto = try heap.newObject(object_proto);
        const url_search_params_proto = try heap.newObject(object_proto);
        const symbol_proto = try heap.newObject(object_proto);
        const boolean_proto = try heap.newObject(object_proto);
        const number_proto = try heap.newObject(object_proto);
        const array_buffer_proto = try heap.newObject(object_proto);
        const data_view_proto = try heap.newObject(object_proto);
        const typed_array_proto = try heap.newObject(object_proto);
        var typed_array_protos: std.EnumArray(value.TypedArrayKind, *value.JsObject) = undefined;
        for (&typed_array_protos.values) |*proto| proto.* = try heap.newObject(typed_array_proto);
        const array_iterator_proto = try heap.newObject(try heap.newObject(object_proto));
        const string_iterator_proto = try heap.newObject(array_iterator_proto.proto);
        const text_encoder_proto = try heap.newObject(object_proto);
        const text_decoder_proto = try heap.newObject(object_proto);
        const error_proto = try heap.newObject(object_proto);
        const type_error_proto = try heap.newObject(error_proto);
        const range_error_proto = try heap.newObject(error_proto);
        const reference_error_proto = try heap.newObject(error_proto);
        const syntax_error_proto = try heap.newObject(error_proto);
        const eval_error_proto = try heap.newObject(error_proto);
        const uri_error_proto = try heap.newObject(error_proto);
        const aggregate_error_proto = try heap.newObject(error_proto);
        const sym_iterator = try heap.newSymbol("Symbol.iterator");
        const sym_async_iterator = try heap.newSymbol("Symbol.asyncIterator");
        const sym_to_string_tag = try heap.newSymbol("Symbol.toStringTag");
        const sym_to_primitive = try heap.newSymbol("Symbol.toPrimitive");
        const sym_species = try heap.newSymbol("Symbol.species");
        const sym_has_instance = try heap.newSymbol("Symbol.hasInstance");
        const sym_is_concat_spreadable = try heap.newSymbol("Symbol.isConcatSpreadable");
        const sym_match = try heap.newSymbol("Symbol.match");
        const sym_match_all = try heap.newSymbol("Symbol.matchAll");
        const sym_replace = try heap.newSymbol("Symbol.replace");
        const sym_search = try heap.newSymbol("Symbol.search");
        const sym_split = try heap.newSymbol("Symbol.split");
        const sym_unscopables = try heap.newSymbol("Symbol.unscopables");
        const return_marker = try heap.newSymbol(null);
        const throw_type_error = try heap.newBuiltin("", errors_mod.throwRestricted, null, 0);

        var vm = Vm{
            .backing = backing,
            .limits = limits,
            .heap = heap,
            .units = .{ .allocator = backing },
            .global_env = global_env,
            .global_object = global_object,
            .virtual_now_ms = limits.initial_now_ms,
            .since_now = .start(limits.clock),
            .array_proto = array_proto,
            .string_proto = string_proto,
            .map_proto = map_proto,
            .set_proto = set_proto,
            .weak_map_proto = weak_map_proto,
            .weak_set_proto = weak_set_proto,
            .generator_proto = generator_proto,
            .async_generator_proto = async_generator_proto,
            .bigint_proto = bigint_proto,
            .promise_proto = promise_proto,
            .regexp_proto = regexp_proto,
            .url_proto = url_proto,
            .url_search_params_proto = url_search_params_proto,
            .object_proto = object_proto,
            .function_proto = function_proto,
            .async_function_proto = async_function_proto,
            .generator_function_proto = generator_function_proto,
            .async_generator_function_proto = async_generator_function_proto,
            .symbol_proto = symbol_proto,
            .boolean_proto = boolean_proto,
            .number_proto = number_proto,
            .array_buffer_proto = array_buffer_proto,
            .data_view_proto = data_view_proto,
            .typed_array_proto = typed_array_proto,
            .typed_array_protos = typed_array_protos,
            .array_iterator_proto = array_iterator_proto,
            .string_iterator_proto = string_iterator_proto,
            .text_encoder_proto = text_encoder_proto,
            .text_decoder_proto = text_decoder_proto,
            .error_proto = error_proto,
            .type_error_proto = type_error_proto,
            .range_error_proto = range_error_proto,
            .reference_error_proto = reference_error_proto,
            .syntax_error_proto = syntax_error_proto,
            .eval_error_proto = eval_error_proto,
            .uri_error_proto = uri_error_proto,
            .aggregate_error_proto = aggregate_error_proto,
            .sym_iterator = sym_iterator,
            .sym_async_iterator = sym_async_iterator,
            .sym_to_string_tag = sym_to_string_tag,
            .sym_to_primitive = sym_to_primitive,
            .sym_species = sym_species,
            .sym_has_instance = sym_has_instance,
            .sym_is_concat_spreadable = sym_is_concat_spreadable,
            .sym_match = sym_match,
            .sym_match_all = sym_match_all,
            .sym_replace = sym_replace,
            .sym_search = sym_search,
            .sym_split = sym_split,
            .sym_unscopables = sym_unscopables,
            .return_marker = return_marker,
            .throw_type_error = throw_type_error,
        };
        heap_moved = true;
        errdefer vm.deinit();

        try globals.install(&vm);
        try builtins.install(&vm);
        vm.blind = 0;
        return vm;
    }

    pub fn deinit(self: *Vm) void {
        self.template_cache.deinit(self.backing);
        self.console_buf.deinit(self.backing);
        self.unhandled_rejections.deinit(self.backing);
        self.rejected_promises.deinit(self.backing);
        self.symbol_registry.deinit(self.backing);
        self.microtasks.deinit(self.backing);
        self.stack.deinit(self.backing);
        self.spare_frames.deinit(self.backing);
        self.chunks.deinit(self.backing);
        self.units.deinit();
        self.kept_during_job.deinit(self.backing);
        self.heap.deinit();
        self.* = undefined;
    }

    /// Whether script or a job is waiting for the host, or for what it called.
    pub fn isRunning(self: *const Vm) bool {
        return self.frames != null or self.call_depth > 0 or self.draining_microtasks;
    }

    /// To be called when the host starts a task. What script makes the host do belongs
    /// to the task of that script and has to keep to its budget.
    pub fn resetInstructionCount(self: *Vm) void {
        if (self.isRunning()) return;
        const max = self.limits.max_instructions;
        if (self.instruction_count >= max) self.stopped_tasks +|= 1;
        // A page can have hundreds of endless timers and scripts. Each time that one is
        // stopped the next task gets half as much, so that together they take little
        // longer than two do.
        const left = @max(max >> self.stopped_tasks, @min(max, self.limits.min_instructions));
        self.task_start = max - left;
        self.instruction_count = self.task_start;
    }

    /// Whether script used more than half of what it may do before the host gets control back.
    pub fn isTaskLong(self: *const Vm) bool {
        return self.instruction_count - self.task_start > (self.limits.max_instructions - self.task_start) / 2;
    }

    pub fn setNowMs(self: *Vm, ms: i64) void {
        self.virtual_now_ms = ms;
        self.since_now = .start(self.since_now.clock);
    }

    pub fn advanceNowMs(self: *Vm, delta_ms: i64) void {
        self.virtual_now_ms +|= delta_ms;
    }

    pub fn nowMs(self: *const Vm) i64 {
        return self.virtual_now_ms +| std.math.lossyCast(i64, self.since_now.ms());
    }

    pub fn consoleOutput(self: *const Vm) []const u8 {
        return self.console_buf.items;
    }

    pub fn appendConsoleLine(self: *Vm, line: []const u8) Error!void {
        if (self.console_buf.items.len + line.len + 1 > self.limits.max_console_bytes) return;
        if (self.console_buf.items.len > 0) {
            try self.console_buf.append(self.backing, '\n');
        }
        try self.console_buf.appendSlice(self.backing, line);
    }

    /// Make a built-in a global variable, which `for`-`in` does not list, or give a
    /// variable that a script declared another value, also a constant.
    pub fn setGlobal(self: *Vm, name: []const u8, val: Value) Error!void {
        if (self.global_env.findOwn(name)) |b| {
            b.val = val;
            b.is_uninit = false;
            return;
        }
        if (try globals.findOwn(self, name)) |p| if (!p.configurable and p.writable and !p.isAccessor()) {
            p.val = val;
            return;
        };
        _ = try self.global_object.defineProperty(self.heap.alloc(), name, .hidden(val));
    }

    /// The value of a global variable, but `undefined` for an accessor.
    pub fn getGlobal(self: *Vm, name: []const u8) Error!?Value {
        if (self.global_env.get(name)) |val| return val;
        const p = try self.find(self.global_object, name) orelse return null;
        return p.val;
    }

    pub fn defineHostFn(
        self: *Vm,
        name: []const u8,
        ctx: ?*anyopaque,
        func: value.NativeFnPtr,
    ) Error!void {
        const nf = try self.heap.newNativeFn(name, func, ctx);
        try self.global_object.set(self.heap.alloc(), name, .{ .native_fn = nf });
    }

    /// Run a script. An object it returns stays until the next one runs; to use it
    /// longer than that takes `hold`.
    pub fn eval(self: *Vm, source: []const u8) Error!Value {
        return try self.runScript(source, .{});
    }

    /// `eval` for a script of `origin`. With muted errors one in its syntax is thrown, so that `isMuted`
    /// tells of it as of the others.
    pub fn evalFrom(self: *Vm, source: []const u8, origin: bytecode.Origin) Error!Value {
        return self.runScript(source, origin) catch |err| switch (err) {
            error.InvalidSyntax, error.CompileError => {
                if (!origin.has_muted_errors) return err;
                const failure = self.throwJsError("SyntaxError", "Invalid or unexpected code");
                self.leaving = .{ .val = self.thrown orelse .undefined, .is_muted = true };
                return failure;
            },
            else => err,
        };
    }

    fn runScript(self: *Vm, source: []const u8, origin: bytecode.Origin) Error!Value {
        self.last_result = .undefined;
        self.safePoint();
        const shape = value.string.shapeOf(source);
        const fixed: ?[]u8 = if (shape.changed) try self.backing.alloc(u8, shape.len) else null;
        defer if (fixed) |bytes| self.backing.free(bytes);
        if (fixed) |bytes| value.string.writeText(bytes, source);
        const chunk = chunk: {
            var prog = try parser.parse(self.backing, fixed orelse source, self.limits.parser);
            defer prog.deinit();
            const added = try self.units.add(&self.chunks, self.heap.cells, &prog, .script);
            for (self.chunks.items[added.base..][0..added.len]) |*made| made.origin = origin;
            break :chunk added.base;
        };
        self.thrown = null;
        // A host function can run a script while another one waits.
        try self.push(self.completion);
        self.completion = .undefined;
        defer self.completion = self.stack.pop().?;
        self.last_result = try self.runChunk(chunk, self.global_env, .{ .object = self.global_object }, null);
        return self.last_result;
    }
};
