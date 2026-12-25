//! Built-in ES2020+ standard library objects, prototypes, and global functions.

const array_buffers = @import("builtins/array_buffers.zig");
const arrays = @import("builtins/arrays.zig");
const bigint_builtins = @import("builtins/bigint.zig");
const code_from_strings = @import("builtins/code_from_strings.zig");
const collections = @import("builtins/collections.zig");
const console = @import("builtins/console.zig");
const errors = @import("builtins/errors.zig");
const function_prototype = @import("builtins/function_prototype.zig");
const generators = @import("builtins/generators.zig");
const globals = @import("builtins/globals.zig");
const iterators = @import("builtins/iterators.zig");
const json = @import("builtins/json.zig");
const lazy = @import("builtins/lazy.zig");
const number_mod = @import("builtins/number.zig");
const object = @import("builtins/object.zig");
const promise = @import("builtins/promise.zig");
const reflection = @import("builtins/reflection.zig");
const regexp_builtins = @import("builtins/regexp.zig");
const string = @import("builtins/string.zig");
const structured_clone = @import("builtins/structured_clone.zig");
const symbol = @import("builtins/symbol.zig");
const text_coding = @import("builtins/text_coding.zig");
const typed_arrays = @import("builtins/typed_arrays.zig");
const unicode_text = @import("builtins/unicode_text.zig");
const unscopables = @import("builtins/unscopables.zig");
const uri = @import("builtins/uri.zig");
const url_builtins = @import("builtins/url.zig");
const vm_mod = @import("vm.zig");
const weak_collections = @import("builtins/weak_collections.zig");

const Vm = vm_mod.Vm;

pub fn install(vm: *Vm) vm_mod.Error!void {
    try globals.install(vm);
    try uri.install(vm);
    try function_prototype.install(vm);
    try code_from_strings.install(vm);
    try object.install(vm);
    try arrays.install(vm);
    try string.install(vm);
    try unicode_text.install(vm);
    try number_mod.install(vm);
    try json.install(vm);
    try collections.install(vm);
    try promise.install(vm);
    try regexp_builtins.install(vm);
    try url_builtins.install(vm);
    try lazy.global(vm, "Date", .date);
    try errors.install(vm);
    try console.install(vm);
    try symbol.install(vm);
    try unscopables.install(vm);
    try iterators.install(vm);
    try text_coding.install(vm);
    try array_buffers.install(vm);
    try typed_arrays.install(vm);
    try weak_collections.install(vm);
    try reflection.install(vm);
    try generators.install(vm);
    try bigint_builtins.install(vm);
    try structured_clone.install(vm);
    try lazy.global(vm, "Temporal", .temporal);
}
