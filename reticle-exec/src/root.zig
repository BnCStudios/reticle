//! One immutable page per VM, containing the entire fixed numeric vocabulary.
//! abi.zig defines the state and leaf calling convention. cache.zig owns the
//! budget and OS mappings. Only verified slots from emit/ become callable.
const cache = @import("cache.zig");
const abi = @import("abi.zig");

pub const KernelState = abi.KernelState;
pub const Op = abi.Op;
pub const Leaf = abi.Leaf;
pub const Cache = cache.Cache;
pub const Options = cache.Options;
pub const default_limit = cache.default_limit;
pub const hard_limit = cache.hard_limit;
pub const supported = cache.target != null;
pub const prohibitDynamicCode = cache.prohibitDynamicCode;

test {
    _ = @import("tests/encoding.zig");
    _ = @import("tests/verify.zig");
    _ = @import("tests/permissions.zig");
    _ = @import("tests/abi.zig");
    _ = @import("tests/failures.zig");
}
