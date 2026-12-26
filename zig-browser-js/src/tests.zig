//! Tests for zig-browser-js, one file per concern in `tests/`. `root.zig` imports them.

comptime {
    _ = @import("tests/async_generators.zig");
    _ = @import("tests/bigint.zig");
    _ = @import("tests/budget.zig");
    _ = @import("tests/builtins.zig");
    _ = @import("tests/collection_constructors.zig");
    _ = @import("tests/collection_iterators.zig");
    _ = @import("tests/iterator_helpers.zig");
    _ = @import("tests/embedder.zig");
    _ = @import("tests/date.zig");
    _ = @import("tests/eval.zig");
    _ = @import("tests/globals.zig");
    _ = @import("tests/function_prototype.zig");
    _ = @import("tests/json.zig");
    _ = @import("tests/keyed_collections.zig");
    _ = @import("tests/language.zig");
    _ = @import("tests/lazy.zig");
    _ = @import("tests/limits.zig");
    _ = @import("tests/memory.zig");
    _ = @import("tests/modules.zig");
    _ = @import("tests/new_target.zig");
    _ = @import("tests/object_model.zig");
    _ = @import("tests/promises.zig");
    _ = @import("tests/promise_protocol.zig");
    _ = @import("tests/proxies.zig");
    _ = @import("tests/reentrancy.zig");
    _ = @import("tests/references.zig");
    _ = @import("tests/regexp.zig");
    _ = @import("tests/regexp_matching.zig");
    _ = @import("tests/regexp_memory.zig");
    _ = @import("tests/regexp_methods.zig");
    _ = @import("tests/regexp_statics.zig");
    _ = @import("tests/regexp_unicode.zig");
    _ = @import("tests/safety.zig");
    _ = @import("tests/set_operations.zig");
    _ = @import("tests/slashes.zig");
    _ = @import("tests/temporal.zig");
    _ = @import("tests/temporal_plain.zig");
    _ = @import("tests/test262.zig");
    _ = @import("tests/text.zig");
    _ = @import("tests/patterns_generators_proxies.zig");
    _ = @import("tests/bigint_async_clone.zig");
    _ = @import("tests/url.zig");
    _ = @import("tests/with.zig");
    _ = @import("value/key_index.zig");
}
