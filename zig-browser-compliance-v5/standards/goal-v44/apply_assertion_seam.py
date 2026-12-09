from pathlib import Path
import sys
v,h=map(Path,sys.argv[1:3])
s=v.read_text()
def inject(start,change):
    global s
    assert s.count(start)==1,start
    s=s.replace(start,change+start)
inject('    call: ?*const fn (*anyopaque, []const u8, []const Value) ?Value = null,', '''    // Test-profile-only narrow assertion callback. JS heap IDs never leave the VM.
    fixture_heap_verdict: ?*const fn (*anyopaque, bool) bool = null,
''')
inject('    fn builtin(self: *Parser, path: []const u8, args: []const Value) Error!?Value {','''    fn fixtureArraySame(self: *Parser, a: Value, b: Value) Error!bool {
        if (a != .object or b != .object) return error.UnsupportedSyntax;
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

''')
key='        const store = &self.state.bigints;\n        if (std.mem.eql(u8, path, "Array"))'
inject(key,'''        const compare_fixture = std.mem.eql(u8, path, "compareArray");
        const assert_fixture = std.mem.eql(u8, path, "assert.compareArray");
        const is_same = std.mem.eql(u8, path, "assert.sameValue");
        const not_same = std.mem.eql(u8, path, "assert.notSameValue");
        if ((is_same or not_same) and (first == .object or second == .object)) {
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
''')
key='        var args: [max_args]Value = undefined;\n        const values = try self.callArgs(&args, active);'
inject(key,'''        if (active and self.findBinding(initial) == null and self.declarations.findFunction(initial) == null and
            (std.mem.eql(u8, path_buf[0..len], "compareArray") or std.mem.eql(u8, path_buf[0..len], "assert.compareArray")))
        {
            const host = self.host orelse return error.HostRejected;
            if (host.fixture_heap_verdict == null) return error.HostRejected;
        }
''')
s+='''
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
    try std.testing.expect(value == .boolean and value.boolean and n==3);
    try std.testing.expectError(error.HostRejected, state.run("assert.compareArray([0],[-0]);", host));
    try std.testing.expectEqual(@as(usize,4), n);
}
'''
v.write_text(s)
s=h.read_text()
anchor='    fn call(ctx: *anyopaque,'
assert s.count(anchor)==1
s=s.replace(anchor,'''    fn heapVerdict(ctx: *anyopaque, passed: bool) bool {
        const self: *Harness = @ptrCast(@alignCast(ctx));
        self.assertions += 1;
        if (!passed) self.failed = true;
        return passed;
    }

'''+anchor)
s=s.replace(' .test262_errors = true }',' .test262_errors = true, .fixture_heap_verdict = Harness.heapVerdict }')
h.write_text(s)
