const std = @import("std");
const nav = @import("navigation.zig");
const fixtures = @import("fixtures");
const eql = std.mem.eql;

const max_cases = 8;
const Policy = struct {
    transport: []const u8,
    unmapped_request: []const u8,
    live_network: bool,
    credentials: []const u8,
    allowlisted_origins: []const []const u8,
    session_namespace: []const []const u8,
};
const CaseStatus = struct {
    navigation_requests: []const []const u8,
    active_url: []const u8,
    origin: []const u8,
    title: []const u8,
    history_entries_added: usize,
    visible_session_marker: ?[]const u8 = null,
};
const BackStatus = struct {
    active_url: []const u8,
    origin: []const u8,
    visible_session_marker: []const u8,
};
const Case = struct {
    id: []const u8,
    session: []const u8,
    start: []const u8,
    follow_link_named: []const u8,
    seed_synthetic_state: ?std.json.Value = null,
    expected: CaseStatus,
    after_back: ?BackStatus = null,
};
const Route = struct {
    url: []const u8,
    status: u16,
    headers: struct {
        Location: ?[]const u8 = null,
        @"Content-Type": ?[]const u8 = null,
    },
    body: ?[]const u8,
};
const Manifest = struct {
    schema: u32,
    policy: Policy,
    routes: []const Route,
    cases: []const Case,
    every_case: struct {
        external_io_operations: usize,
        credential_provider_calls: usize,
        request_header_names_absent: []const []const u8,
    },
};

pub const Results = struct {
    cases_passed: usize = 0,
    request_events: usize = 0,
    external_io_operations: usize = 0,
    credential_provider_calls: usize = 0,
    back_steps: usize = 0,
};

pub fn run(allocator: std.mem.Allocator) !Results {
    if (fixtures.manifest.len > 32 * 1024) return error.ManifestTooLarge;
    const parsed = try std.json.parseFromSlice(Manifest, allocator, fixtures.manifest, .{});
    defer parsed.deinit();
    const spec = parsed.value;
    if (spec.routes.len > nav.max_routes or spec.cases.len == 0 or spec.cases.len > max_cases)
        return error.CorpusLimits;
    try checkPolicy(spec);
    var route_buffer: [nav.max_routes]nav.Route = undefined;
    const routes = route_buffer[0..spec.routes.len];
    for (spec.routes, routes) |entry, *out| {
        const body = if (entry.body) |name| try bodyByName(name) else null;
        if (entry.status == 200 and (body == null or std.ascii.eqlIgnoreCase(
            entry.headers.@"Content-Type" orelse return error.MissingContentType,
            "text/html; charset=utf-8",
        ) == false)) return error.InvalidResponse;
        out.* = .{ .url = entry.url, .status = entry.status, .body = body, .location = entry.headers.Location };
    }
    const router = try nav.Router.init(routes);
    var result: Results = .{};
    for (spec.cases, 0..) |entry, i| {
        if (entry.id.len == 0) return error.EmptyCaseId;
        for (spec.cases[0..i]) |prior| {
            if (eql(u8, prior.id, entry.id)) return error.DuplicateCase;
        }
        var markers: nav.MarkerStore = .{};
        if (entry.seed_synthetic_state) |seeds| try seed(&markers, seeds);
        var browser = nav.Navigator.init(router, try nav.Session.fromText(entry.session), &markers);
        const start_trace = try browser.navigate(entry.start);
        try compareTrace(spec, start_trace);
        const initial_len = (try browser.current()).history_len;
        const trace = try browser.follow(entry.follow_link_named);
        try compareTrace(spec, trace);
        const final = try browser.current();
        if (!listEqual(trace.slice(), entry.expected.navigation_requests) or
            !eql(u8, final.page.url, entry.expected.active_url) or
            !eql(u8, final.page.origin.url(), entry.expected.origin) or
            !eql(u8, final.page.doc.title, entry.expected.title) or
            final.history_len - initial_len != entry.expected.history_entries_added or
            !optionalEqual(final.visible_marker, entry.expected.visible_session_marker))
        {
            return error.UnexpectedCaseResult;
        }
        if (entry.after_back) |expected| {
            try browser.back();
            const back = try browser.current();
            if (!eql(u8, back.page.url, expected.active_url) or
                !eql(u8, back.page.origin.url(), expected.origin) or
                !optionalEqual(back.visible_marker, expected.visible_session_marker))
            {
                return error.UnexpectedBackResult;
            }
            result.back_steps += 1;
        }
        result.cases_passed += 1;
        result.request_events += start_trace.len + trace.len;
        result.external_io_operations += start_trace.io_operations + trace.io_operations;
        result.credential_provider_calls += start_trace.credential_provider_calls + trace.credential_provider_calls;
    }
    return result;
}

fn bodyByName(name: []const u8) ![]const u8 {
    for ([_]struct { []const u8, []const u8 }{
        .{ "pages/alpha-start.html", fixtures.alpha_start },
        .{ "pages/alpha-details.html", fixtures.alpha_details },
        .{ "pages/beta-start.html", fixtures.beta_start },
    }) |entry| {
        if (eql(u8, name, entry[0])) return entry[1];
    }
    return error.UnmappedBody;
}

fn checkPolicy(spec: Manifest) !void {
    const policy = spec.policy;
    const every = spec.every_case;
    if (spec.schema != 1 or policy.live_network or !eql(u8, policy.transport, "fixture-only") or
        !eql(u8, policy.unmapped_request, "reject-without-io") or !eql(u8, policy.credentials, "disabled") or
        !listEqual(policy.allowlisted_origins, &.{ nav.Origin.alpha.url(), nav.Origin.beta.url() }) or
        !listEqual(policy.session_namespace, &.{ "session_id", "origin" }) or
        every.external_io_operations != 0 or every.credential_provider_calls != 0 or
        !listEqual(every.request_header_names_absent, &.{ "Authorization", "Proxy-Authorization", "Cookie" }))
    {
        return error.UnsupportedCorpusPolicy;
    }
}

fn compareTrace(spec: Manifest, trace: nav.Trace) !void {
    const expected = spec.every_case;
    if (trace.io_operations != expected.external_io_operations or
        trace.credential_provider_calls != expected.credential_provider_calls) return error.UnexpectedTrace;
    for (trace.request_header_names) |observed| {
        for (expected.request_header_names_absent) |absent| {
            if (std.ascii.eqlIgnoreCase(observed, absent)) return error.UnexpectedRequestHeader;
        }
    }
}

fn seed(store: *nav.MarkerStore, data: std.json.Value) !void {
    if (data != .object or data.object.count() > 2) return error.InvalidSeed;
    var sessions = data.object.iterator();
    while (sessions.next()) |session_item| {
        const session = try nav.Session.fromText(session_item.key_ptr.*);
        const origins_value = session_item.value_ptr.*;
        if (origins_value != .object or origins_value.object.count() > 2) return error.InvalidSeed;
        var origins = origins_value.object.iterator();
        while (origins.next()) |origin_item| {
            const name = origin_item.key_ptr.*;
            const origin: nav.Origin = if (eql(u8, name, nav.Origin.alpha.url())) .alpha else if (eql(u8, name, nav.Origin.beta.url())) .beta else return error.InvalidSeed;
            const payload = origin_item.value_ptr.*;
            if (payload != .object or payload.object.count() != 1) return error.InvalidSeed;
            const marker = payload.object.get("marker") orelse return error.InvalidSeed;
            if (marker != .string) return error.InvalidSeed;
            try store.seed(session, origin, marker.string);
        }
    }
}

fn optionalEqual(left: ?[]const u8, right: ?[]const u8) bool {
    if (left) |a| {
        if (right) |b| return eql(u8, a, b);
        return false;
    }
    return right == null;
}

fn listEqual(left: []const []const u8, right: []const []const u8) bool {
    if (left.len != right.len) return false;
    for (left, right) |a, b| {
        if (!eql(u8, a, b)) return false;
    }
    return true;
}

test "real corpus walks every referred page and checks trace and session boundaries" {
    const result = try run(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 4), result.cases_passed);
    try std.testing.expectEqual(@as(usize, 9), result.request_events);
    try std.testing.expectEqual(@as(usize, 1), result.back_steps);
    try std.testing.expectEqual(@as(usize, 0), result.external_io_operations);
    try std.testing.expectEqual(@as(usize, 0), result.credential_provider_calls);
}
