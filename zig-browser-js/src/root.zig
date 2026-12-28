//! Bounded, pure-Zig ES2020+ JavaScript engine.
//!
//! Provides a standalone lexer, arena-backed AST parser, bytecode compiler,
//! budgeted stack VM with lexical closures and prototype chains, microtask
//! queue, standard library builtins, and host binding API.
//!
//! Module map, `src/`:
//! Entry points
//!   root.zig                      `Engine`, the interface for other packages
//!   freestanding.zig              root of the freestanding check
//!   tests.zig                     list of the test files in tests/
//!
//! Source to bytecode
//!   lexer.zig                     tokens
//!   ast.zig                       syntax tree
//!   parser.zig                    `parse`, parser state, token helpers
//!   parser/scopes.zig             declared names, binding names, private names
//!   parser/statements.zig         statements, declarations, directives, loop heads
//!   parser/patterns.zig           destructuring patterns, assignment targets
//!   parser/functions.zig          parameters, function bodies, arrows
//!   parser/classes.zig            classes, member heads, property keys
//!   parser/expressions.zig        operators, calls, member access
//!   parser/modules.zig            `parseModule`: import and export declarations
//!   parser/literals.zig           primary expressions, templates, array and object literals
//!   bytecode.zig                  opcodes, constants, chunks
//!   compiler.zig                  `compile`, compiler state, emitting code
//!   compiler/names.zig            declaring variables and lexical names
//!   compiler/statements.zig       statements
//!   compiler/control.zig          scopes, loops, jumps, `finally`
//!   compiler/functions.zig        closures, function bodies
//!   compiler/patterns.zig         destructuring, iterator handling
//!   compiler/classes.zig          classes, fields, private names
//!   compiler/expressions.zig      expressions, assignment
//!   compiler/modules.zig          the code of a module
//!   compiler/optional_chain.zig   `?.`
//!
//! Values and heap
//!   heap.zig                      `Heap`: every allocation of a heap object, heap limits
//!   heap/cells.zig                the memory of the heap: cells to mark and sweep
//!   heap/trace.zig                `Tracer`: what a value leads to
//!   value.zig                     `Value`, symbols, proxies, errors; names of all value types
//!   value/string.zig              `JsString`, its UTF-16 units
//!   value/property.zig            properties, attributes, descriptors
//!   value/object.zig              `JsObject`, property search
//!   value/key_index.zig           where the keys of an object with many properties are
//!   value/keyed_list.zig          the entries of Map, Set, WeakMap and WeakSet, found by key
//!   value/array.zig               `JsArray`, holes
//!   value/function.zig            script and native functions
//!   value/collections.zig         Map, Set, WeakMap, WeakSet data
//!   value/suspended.zig           generators, async frames, promises, reactions
//!   value/buffers.zig             ArrayBuffer, DataView, typed array data
//!   value/host_types.zig          RegExp, URL and text coding data
//!   value/env.zig                 variables of a scope
//!   value/internal.zig            state that a built-in keeps in its objects; use it for new built-ins
//!
//! Running
//!   vm.zig                        `Vm`: fields, start and end, prototypes, host calls
//!   realm.zig                     `Realm`: a global object with its built-ins, one for each window
//!   vm/interpreter.zig            the instruction loop, operand stack, handlers
//!   vm/budget.zig                 instruction budget, charged searches
//!   vm/collect.zig                freeing what is not used: safe points, roots, `Vm.callHolding`
//!   vm/units.zig                  the code of each script, freed with its last function
//!   vm/calls.zig                  calls, construction, `arguments`
//!   vm/instances.zig              `new.target` for constructors written in Zig
//!   vm/classes.zig                class members, `super`, private names
//!   vm/properties.zig             get, set, has, delete
//!   vm/objects.zig                own properties and prototypes of every kind of value
//!   vm/copy_props.zig             spread, rest, defining data properties
//!   vm/descriptors.zig            property descriptors as objects of script
//!   vm/integrity.zig              extensible, sealed and frozen objects
//!   vm/proxy.zig                  proxy traps and their invariants
//!   vm/iteration.zig              the iterator protocol
//!   vm/globals.zig                the global object and the variables that are its properties
//!   vm/eval.zig                   `eval`, functions from text, loading compiled code
//!   vm/with_scope.zig             variables that are properties in a `with` statement
//!   vm/convert.zig                conversions between types
//!   vm/operators.zig              arithmetic, comparison, `instanceof`
//!   vm/text.zig                   charged work on strings
//!   vm/errors.zig                 throwing errors of the engine
//!   vm/origins.zig                which script or module the running code belongs to
//!   vm/muting.zig                 which uncaught exceptions the page may not see
//!   vm/promises.zig               settling promises, microtasks
//!   vm/generators.zig             generators
//!   vm/async_functions.zig        async functions
//!   vm/async_generators.zig       async generators
//!
//! Modules
//!   modules.zig                   `Module`, what an embedder makes and gets, `import.meta`
//!   modules/entries.zig           requests, imports and exports, as declared
//!   modules/loading.zig           getting the modules that a module needs from the embedder
//!   modules/dynamic_import.zig    `import()`
//!   modules/resolving.zig         finding exports
//!   modules/linking.zig           connecting modules
//!   modules/evaluating.zig        running modules in order, top-level `await`
//!   modules/references.zig        variables of other modules
//!   modules/namespaces.zig        namespace objects
//!
//! Built-ins, one file per family
//!   builtins.zig                  order of installation
//!   builtins/install.zig          defining methods, getters, constructors
//!   builtins/common.zig           helpers for native functions
//!   builtins/array_buffers.zig    ArrayBuffer, DataView
//!   builtins/array_changes.zig    Array methods that change an array or return a changed copy
//!   builtins/arrays.zig           Array and its other methods
//!   builtins/bigint.zig           BigInt
//!   builtins/code_from_strings.zig `eval`, constructors of functions
//!   builtins/collection_constructors.zig  constructors of Map, Set, WeakMap, WeakSet
//!   builtins/collection_iterators.zig  iterators over Map and Set, `size`
//!   builtins/collections.zig      Map, Set
//!   builtins/console.zig          console
//!   builtins/date.zig             Date
//!   builtins/errors.zig           Error and its subclasses
//!   builtins/function_prototype.zig  Function.prototype
//!   builtins/generators.zig       generator and async generator methods
//!   builtins/globals.zig          global constants, parseInt, parseFloat, isNaN, isFinite
//!   builtins/iterator_helpers.zig Iterator, its methods and Iterator Helpers
//!   builtins/iterator_joins.zig   `Iterator.concat`, `zip`, `zipKeyed`
//!   builtins/iterator_records.zig stepping and closing iterators as the standard does
//!   builtins/iterators.zig        `Symbol.iterator` methods, array iterators
//!   builtins/json.zig             JSON
//!   builtins/locales.zig          language tags given to built-ins
//!   builtins/math.zig             Math
//!   builtins/keyed.zig            charged use of the entries of Map, Set, WeakMap and WeakSet
//!   builtins/lazy.zig             built-ins that are made when first needed
//!   builtins/number.zig           Number, Boolean
//!   builtins/object.zig           Object
//!   builtins/object_legacy.zig    `__proto__`, `__defineGetter__` and the like
//!   builtins/promise.zig          Promise
//!   builtins/reflection.zig       Proxy, Reflect
//!   builtins/regexp.zig           RegExp, its flags, `exec`
//!   builtins/regexp_statics.zig   what the last match leaves on RegExp, such as `RegExp.$1`
//!   builtins/regexp_symbols.zig   RegExp.prototype[Symbol.match] and the like, `matchAll` iterators
//!   builtins/replacement.zig      `$1` and the like in replacements
//!   builtins/set_operations.zig   `union` and the other Set methods that take a set
//!   builtins/string.zig           String
//!   builtins/string_iterator.zig  String Iterator
//!   builtins/string_patterns.zig  match, matchAll, replace, replaceAll, search
//!   builtins/structured_clone.zig structuredClone
//!   builtins/symbol.zig           Symbol
//!   builtins/temporal.zig         Temporal, what its classes share
//!   builtins/temporal/duration.zig Temporal.Duration
//!   builtins/temporal/fields.zig  fields, getters and calendar of Temporal's dates and times
//!   builtins/temporal/instant.zig Temporal.Instant
//!   builtins/temporal/options.zig options objects of Temporal
//!   builtins/temporal/plain_date.zig Temporal.PlainDate
//!   builtins/temporal/plain_date_time.zig Temporal.PlainDateTime
//!   builtins/temporal/plain_time.zig Temporal.PlainTime
//!   builtins/temporal/relative_to.zig where a duration starts
//!   builtins/temporal/text.zig    text of Temporal's dates and times
//!   builtins/temporal/time_zone.zig time zones given to Temporal
//!   builtins/text_coding.zig      TextEncoder, TextDecoder
//!   builtins/typed_arrays.zig     typed arrays
//!   builtins/unicode_text.zig     letter case, normalize, localeCompare
//!   builtins/unscopables.zig      what `with` does not take from an Array
//!   builtins/uri.zig              encodeURI, decodeURI and the like
//!   builtins/url.zig              URL, URLSearchParams
//!   builtins/weak_collections.zig WeakMap, WeakSet
//!
//! Libraries without a `Vm`
//!   bigint.zig                    BigInt arithmetic
//!   dates/civil.zig               days and dates of the Gregorian calendar
//!   dates/clock.zig               real time from the embedder
//!   dates/date_format.zig         text of a Date
//!   dates/date_parse.zig          `Date.parse`
//!   dates/duration.zig            durations of Temporal and their text
//!   dates/iso_text.zig            dates and times of Temporal from text
//!   dates/plain.zig               arithmetic with dates and times without a time zone
//!   dates/time_value.zig          the time of a Date, the local time zone
//!   dates/units.zig               units of Temporal, rounding
//!   numbers.zig                   numbers from and to text, remainder, power
//!   unicode.zig                   identifiers, letter case, normalization
//!   unicode/                      data of the Unicode Character Database
//!   random.zig                    `Math.random`, unpredictable bytes from the embedder
//!   regexp.zig                    limits, flags, matches; maps the files in regexp/
//!   url.zig                       URL and query parsing
//!   url/record.zig                addresses, their parts and changes to these, as the URL Standard has them
//!   url/host.zig                  names and numbers of hosts
//!   url/idna.zig                  names of hosts outside of ASCII

const std = @import("std");

pub const parser = @import("parser.zig");
pub const compiler = @import("compiler.zig");
pub const value = @import("value.zig");
pub const vm = @import("vm.zig");
pub const modules = @import("modules.zig");
pub const regexp = @import("regexp.zig");
pub const bigint = @import("bigint.zig");
pub const json = @import("builtins/json.zig");
pub const structured_clone = @import("builtins/structured_clone.zig");
pub const letter_case = @import("builtins/unicode_text.zig");
pub const unicode = @import("unicode.zig");
pub const url = @import("url.zig");

/// For an embedder that adds objects of its own.
pub const internal = @import("value/internal.zig");
pub const instances = @import("vm/instances.zig");
pub const install = @import("builtins/install.zig");
pub const objects = @import("vm/objects.zig");
pub const integrity = @import("vm/integrity.zig");

pub const Value = value.Value;
pub const Realm = @import("realm.zig").Realm;
/// Visits what an embedder keeps; `vm.Host`.
pub const Tracer = @import("heap/trace.zig").Tracer;
pub const Limits = vm.Limits;
pub const Zone = @import("dates/time_value.zig").Zone;
pub const date_format = @import("dates/date_format.zig");
pub const Clock = @import("dates/clock.zig").Clock;
pub const Stop = vm.Stop;
pub const Since = @import("dates/clock.zig").Since;
pub const Entropy = @import("random.zig").Entropy;
pub const Slot = internal.Slot;
pub const Error = vm.Error;
pub const NativeFnPtr = value.NativeFnPtr;
pub const Thrower = @import("vm/muting.zig").Thrower;
pub const ScriptOrigin = @import("bytecode.zig").Origin;
pub const CodePolicy = vm.CodePolicy;

pub const Engine = struct {
    inner: vm.Vm,

    pub fn init(allocator: std.mem.Allocator, limits: Limits) Error!Engine {
        return .{ .inner = try vm.Vm.init(allocator, limits) };
    }

    pub fn deinit(self: *Engine) void {
        self.inner.deinit();
        self.* = undefined;
    }

    pub fn eval(self: *Engine, source: []const u8) Error!Value {
        return try self.inner.eval(source);
    }

    /// Run a script that the embedder knows more of. `Vm.isMuted` tells the errors that the page may not see.
    pub fn evalFrom(self: *Engine, source: []const u8, origin: ScriptOrigin) Error!Value {
        return try self.inner.evalFrom(source, origin);
    }

    /// How modules are found. Without a loader there is no `import`.
    pub fn setModuleLoader(self: *Engine, loader: modules.Loader) void {
        self.inner.realm.module_loader = loader;
    }

    /// `modules.fromSource`; a syntax error is thrown. `host` is a number for the embedder's own use.
    pub fn makeModule(self: *Engine, source: []const u8, host: usize) Error!*modules.Module {
        return try modules.fromSource(&self.inner, source, host);
    }

    /// A module whose default export is the parsed `text`. An error in it is thrown.
    pub fn makeJsonModule(self: *Engine, text: []const u8, host: usize) Error!*modules.Module {
        return try modules.fromJson(&self.inner, text, host);
    }

    /// A module whose default export is `text`.
    pub fn makeTextModule(self: *Engine, text: []const u8, host: usize) Error!*modules.Module {
        return try modules.fromValue(&self.inner, try self.makeString(text), host);
    }

    /// Get everything that `module` imports. The promise is settled when it is there.
    pub fn loadRequested(self: *Engine, module: *modules.Module) Error!*value.JsPromise {
        return try modules.loadRequested(&self.inner, module);
    }

    /// The answer to a request of the loader.
    pub fn finishLoad(self: *Engine, load: *modules.Load, result: modules.Loaded) Error!void {
        try modules.finishLoad(&self.inner, load, result);
    }

    /// Connect `module` with the modules that it imports, which must be loaded.
    pub fn linkModule(self: *Engine, module: *modules.Module) Error!void {
        try modules.link(&self.inner, module);
    }

    /// Run a linked module, once. The promise is settled when it has finished.
    pub fn evaluateModule(self: *Engine, module: *modules.Module) Error!*value.JsPromise {
        return try modules.evaluate(&self.inner, module);
    }

    /// Decide whether `eval` and `Function` may turn text into code. They throw until this is called.
    pub fn setCodePolicy(self: *Engine, policy: ?CodePolicy) void {
        self.inner.realm.code_policy = policy;
    }

    pub fn drainMicrotasks(self: *Engine) Error!void {
        try self.inner.drainMicrotasks();
    }

    pub fn defineHostFn(
        self: *Engine,
        name: []const u8,
        ctx: ?*anyopaque,
        func: NativeFnPtr,
    ) Error!void {
        try self.inner.defineHostFn(name, ctx, func);
    }

    pub fn setGlobal(self: *Engine, name: []const u8, val: Value) Error!void {
        try self.inner.setGlobal(name, val);
    }

    pub fn getGlobal(self: *Engine, name: []const u8) Error!?Value {
        return try self.inner.getGlobal(name);
    }

    pub fn consoleOutput(self: *const Engine) []const u8 {
        return self.inner.consoleOutput();
    }

    pub fn resetInstructionCount(self: *Engine) void {
        self.inner.resetInstructionCount();
    }

    pub fn setNowMs(self: *Engine, ms: i64) void {
        self.inner.setNowMs(ms);
    }

    pub fn advanceNowMs(self: *Engine, delta_ms: i64) void {
        self.inner.advanceNowMs(delta_ms);
    }

    pub fn nowMs(self: *const Engine) i64 {
        return self.inner.nowMs();
    }

    pub fn lastException(self: *const Engine) ?Value {
        return self.inner.thrown;
    }

    pub fn unhandledRejections(self: *const Engine) []const Value {
        return self.inner.unhandledRejections();
    }

    pub fn clearUnhandledRejections(self: *Engine) void {
        self.inner.clearUnhandledRejections();
    }

    pub fn makeString(self: *Engine, bytes: []const u8) Error!Value {
        return .{ .string = try self.inner.heap.newString(bytes) };
    }

    pub fn makeObject(self: *Engine) Error!Value {
        return .{ .object = try self.inner.heap.newObject(self.inner.realm.object_proto) };
    }
};

test {
    _ = @import("tests.zig");
    _ = @import("unicode.zig");
    _ = @import("url.zig");
    _ = @import("value/key_index.zig");
    _ = @import("value/keyed_list.zig");
}
