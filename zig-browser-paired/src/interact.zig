//! Performs one interaction in one browser and observes the page it ends on.

const std = @import("std");
const collect_mod = @import("collect.zig");
const interactions = @import("interactions.zig");
const judge = @import("judge.zig");
const session = @import("session.zig");

const Collector = collect_mod.Collector;
const Interaction = interactions.Interaction;
const Outcome = collect_mod.Outcome;
const Session = session.Session;

pub const Pace = union(enum) {
    /// Navigation, scrolling and painting go on after an input is acknowledged,
    /// so the page itself has to say when they are done, within this time.
    asynchronous: std.Io.Duration,
    /// Every request is finished when it is answered, as in our engine.
    synchronous,

    fn limit(self: Pace) ?std.Io.Duration {
        return switch (self) {
            .asynchronous => |duration| duration,
            .synchronous => null,
        };
    }
};

pub const Actor = enum { human, agent };

/// Sends the page's input over CDP, each one after the last was acknowledged.
pub fn collect(arena: std.mem.Allocator, io: std.Io, s: *Session, item: *const Interaction, pace: Pace) !Outcome {
    var v: Visit = .{ .c = .{ .arena = arena, .io = io, .s = s, .still_within = pace.limit() }, .item = item, .pace = pace };
    v.run() catch |err| return v.c.stopped(item.slices(), err);
    return v.c.observe(item.slices(), &.{});
}

/// Opens the page and sends it nothing, to tell what input changes.
pub fn collectIdle(arena: std.mem.Allocator, io: std.Io, s: *Session, item: *const Interaction, pace: Pace) !Outcome {
    var v: Visit = .{ .c = .{ .arena = arena, .io = io, .s = s, .still_within = pace.limit() }, .item = item, .pace = pace };
    v.open() catch |err| return v.c.stopped(item.slices(), err);
    return v.c.observe(item.slices(), &.{});
}

/// Performs the task in our engine as one of its two actors and requires the
/// engine's trace to say that all input came from that actor.
pub fn collectAs(arena: std.mem.Allocator, io: std.Io, s: *Session, item: *const Interaction, actor: Actor) !Outcome {
    var v: Visit = .{ .c = .{ .arena = arena, .io = io, .s = s }, .item = item, .pace = .synchronous };
    v.runAs(actor) catch |err| return v.c.stopped(item.slices(), err);
    return v.c.observe(item.slices(), &.{});
}

/// Its parts are for callers that do something between them.
pub const Visit = struct {
    c: Collector,
    item: *const Interaction,
    pace: Pace,

    fn run(self: *Visit) !void {
        try self.open();
        for (self.item.steps) |step| try self.perform(step);
        try self.settle(try self.landing());
    }

    fn runAs(self: *Visit, actor: Actor) !void {
        try self.open();
        _ = try self.c.call("Tracing.start", session.NoParams{});
        switch (actor) {
            .human => for (self.item.steps) |step| {
                // An agent has no pointer to move, so the shared task leaves it out.
                if (step.input == .mouse and std.mem.eql(u8, step.input.mouse.type, "mouseMoved")) continue;
                try self.perform(step);
            },
            .agent => for (self.item.agent.?) |act| try self.performAct(act),
        }
        _ = try self.c.call("Tracing.end", session.NoParams{});
        try self.requireOrigin(actor);
    }

    pub fn open(self: *Visit) !void {
        const path = try self.item.path(self.c.arena);
        const url = try std.mem.concat(self.c.arena, u8, &.{ interactions.origin, path });
        const reply = try self.c.call("Page.navigate", .{ .url = url });
        if (session.stringAt(reply, &.{"errorText"})) |text| return self.c.refuse("Page.navigate: {s}", .{text});
        try self.settle(try self.at(path));
        // The log outlives documents, so the previous page's is still there.
        _ = try self.c.evaluate("sessionStorage.setItem(\"log\", \"\") || \"\"");
    }

    fn perform(self: *Visit, step: interactions.Step) !void {
        try self.send(step);
        if (step.leaves) try self.settle(try self.landing());
    }

    /// Returns when the input was acknowledged.
    pub fn send(self: *Visit, step: interactions.Step) !void {
        _ = switch (step.input) {
            .mouse => |params| try self.c.call("Input.dispatchMouseEvent", params),
            .key => |params| try self.c.call("Input.dispatchKeyEvent", params),
            .text => |text| try self.c.call("Input.insertText", .{ .text = text }),
        };
    }

    /// Every action is planned against a fresh observation, as the engine requires.
    fn performAct(self: *Visit, act: interactions.Act) !void {
        const c = &self.c;
        const selector = try std.fmt.allocPrint(c.arena, "#{s}", .{act.id});
        const found = try c.call("DOM.querySelector", .{ .selector = selector });
        const node = try collect_mod.integer(found, "nodeId");
        if (node == 0) return c.refuse("the agent found no {s}", .{selector});
        const seen = try c.call("Agent.observe", session.NoParams{});
        _ = try c.call("Agent.act", .{
            .documentId = session.stringAt(seen, &.{"documentId"}) orelse return error.BadReply,
            .revision = try collect_mod.integer(seen, "revision"),
            .nodeId = node,
            .action = @tagName(act.action),
            .text = if (act.action == .type) act.action.type else null,
            .key = if (act.action == .press) act.action.press else null,
        });
    }

    fn requireOrigin(self: *Visit, actor: Actor) !void {
        const trace = try self.c.call("Tracing.getTrace", session.NoParams{});
        const events = session.field(trace, "events") orelse return error.BadReply;
        if (events != .array) return error.BadReply;
        var inputs: usize = 0;
        for (events.array.items) |event| {
            if (!std.mem.eql(u8, session.stringAt(event, &.{"category"}) orelse return error.BadReply, "input")) continue;
            inputs += 1;
            const recorded = session.stringAt(event, &.{"origin"}) orelse "none";
            if (!std.mem.eql(u8, recorded, @tagName(actor))) {
                return self.c.refuse("the trace has input of origin {s} in the {t} run", .{ recorded, actor });
            }
        }
        if (inputs == 0) return self.c.refuse("the trace has no input in the {t} run", .{actor});
    }

    fn at(self: *Visit, path: []const u8) ![]const u8 {
        return std.fmt.allocPrint(self.c.arena, "location.pathname + location.search + location.hash === \"{s}\" && document.readyState === \"complete\"", .{path});
    }

    fn landing(self: *Visit) ![]const u8 {
        return if (self.item.lands) |path| self.at(path) else self.item.done;
    }

    /// Waits until the page says that `condition` holds and that two frames have
    /// begun since, so that the state it describes has been painted.
    fn settle(self: *Visit, condition: []const u8) !void {
        const deadline = self.pace.limit() orelse return;
        const expression = try std.fmt.allocPrint(self.c.arena,
            \\new Promise(function (done) {{
            \\  var held = !!({s});
            \\  requestAnimationFrame(function () {{ requestAnimationFrame(function () {{ done(held); }}); }});
            \\}})
        , .{condition});
        const start = self.c.now();
        while (true) {
            // Leaving the page drops the promise, which is an error reply here.
            switch (try self.c.s.call("Runtime.evaluate", .{ .expression = expression, .awaitPromise = true, .returnByValue = true })) {
                .failure => {},
                .result => |value| {
                    const held = session.field(session.field(value, "result") orelse .null, "value") orelse .null;
                    if (held == .bool and held.bool) return;
                },
            }
            if (self.c.since(start) >= deadline.toNanoseconds()) return self.c.refuse("the page never reached: {s}", .{condition});
        }
    }
};
