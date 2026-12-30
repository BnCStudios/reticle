//! A slower network than there is, or none. The host makes its requests wait or fail.

const std = @import("std");
const Request = @import("request.zig").Request;

pub const Conditions = struct {
    is_offline: bool = false,
    latency_ms: u32 = 0,
    /// Bytes in a second, or 0 for all that there are.
    download: u64 = 0,
    upload: u64 = 0,

    /// How much longer an exchange takes with these.
    pub fn delay(self: Conditions, sent: usize, received: usize) u64 {
        return self.latency_ms +| time(sent, self.upload) +| time(received, self.download);
    }

    fn time(bytes: usize, speed: u64) u64 {
        return if (speed == 0) 0 else @as(u64, bytes) *| std.time.ms_per_s / speed;
    }
};

const max_latency_ms = std.time.ms_per_hour;
const max_speed = 1 << 40;

pub fn set(it: Request) ![]u8 {
    const wanted = read(it) orelse return it.invalid("offline, latency, downloadThroughput and uploadThroughput are required");
    try apply(it, wanted);
    return it.done();
}

/// What pages see of the network. The requests are those of `setRules`.
pub fn setState(it: Request) ![]u8 {
    const wanted = read(it) orelse return it.invalid("offline, latency, downloadThroughput and uploadThroughput are required");
    var conditions = it.engine.state.devtools.overrides.network;
    conditions.is_offline = wanted.is_offline;
    try apply(it, conditions);
    return it.done();
}

/// `Network.emulateNetworkConditionsByRule`, for one rule that is for every address.
pub fn setRules(it: Request) ![]u8 {
    const given = if (it.params) |params| params.get("matchedNetworkConditions") else null;
    if (given == null or given.? != .array) return it.invalid("matchedNetworkConditions: an array is required");
    const rules = given.?.array.items;
    if (rules.len > 1) return it.refuse("Only one rule for every address is supported");
    var wanted: Conditions = .{};
    if (rules.len == 1) {
        if (rules[0] != .object) return it.invalid("matchedNetworkConditions: an object is required");
        const rule: Request = .{ .engine = it.engine, .allocator = it.allocator, .id = it.id, .params = rules[0].object };
        if (rule.string("urlPattern")) |pattern| if (pattern.len > 0) return it.refuse("Only one rule for every address is supported");
        wanted = read(rule) orelse return it.invalid("latency, downloadThroughput and uploadThroughput are required");
    }
    try apply(it, wanted);
    const ids = [_][]const u8{"1"};
    return it.answer(.{ .ruleIds = ids[0..rules.len] });
}

fn read(it: Request) ?Conditions {
    const latency = it.float("latency") orelse return null;
    const download = it.float("downloadThroughput") orelse return null;
    const upload = it.float("uploadThroughput") orelse return null;
    if (!std.math.isFinite(latency) or !std.math.isFinite(download) or !std.math.isFinite(upload)) return null;
    return .{
        .is_offline = it.boolean("offline") orelse false,
        .latency_ms = @round(std.math.clamp(latency, 0, max_latency_ms)),
        .download = speedOf(download),
        .upload = speedOf(upload),
    };
}

/// Without a limit it is -1, or 0 as older clients say.
fn speedOf(given: f64) u64 {
    return if (given <= 0) 0 else @ceil(@min(given, max_speed));
}

/// The windows hear when the network comes or goes.
fn apply(it: Request, wanted: Conditions) !void {
    const st = it.engine.state;
    const before = st.devtools.overrides.network;
    st.devtools.overrides.network = wanted;
    if (before.is_offline != wanted.is_offline) try it.engine.noteNetwork(!wanted.is_offline);
}

test "slow exchanges take longer" {
    const slow: Conditions = .{ .latency_ms = 100, .download = 1000, .upload = 500 };
    try std.testing.expectEqual(100 + 2000 + 20, slow.delay(10, 2000));
    try std.testing.expectEqual(0, (Conditions{}).delay(10, 2000));
    try std.testing.expectEqual(std.math.maxInt(u64), (Conditions{ .download = 1 }).delay(0, std.math.maxInt(usize)) +| std.math.maxInt(u64));
}
