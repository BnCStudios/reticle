//! Runs the instructions of a TrueType font, which move the points of its
//! glyphs onto the pixels.
//!
//! Derived from skrifa's interpreter, Copyright 2023 Fontations Developers (see
//! LICENSE.skrifa beside this package's sources), which follows FreeType's.

const std = @import("std");
const state = @import("bytecode_state.zig");
const points = @import("bytecode_points.zig");

const Error = state.Error;
const Graphics = state.Graphics;
const Kept = state.Kept;

pub const Stage = enum(u8) { font, control_values, glyph };

pub const Definition = struct {
    stage: Stage = .font,
    start: u32 = 0,
    end: u32 = 0,
    key: i32 = 0,
    active: bool = false,
};

const Call = struct {
    stage: Stage,
    pc: usize,
    left: u32,
    definition: Definition,
};

/// Instructions, and points in loops, that one program may take.
const max_steps = 1_000_000;

pub const Memory = struct {
    stack: []i32,
    functions: []Definition,
    instructions: []Definition,
    cvt: []i32,
    storage: []i32,
};

pub const Machine = struct {
    code: [3][]const u8,
    memory: Memory,
    graphics: Graphics,
    /// How many ways the font can vary.
    axes: u16 = 0,
    stage: Stage = .font,
    current: Stage = .font,
    pc: usize = 0,
    calls: [32]Call = undefined,
    call_count: usize = 0,
    top: usize = 0,
    steps: usize = 0,
    /// Backward jumps and repeated calls, together.
    repeats: usize = 0,
    max_repeats: usize = 0,

    pub fn run(self: *Machine, stage: Stage) Error!void {
        self.stage = stage;
        self.current = stage;
        self.pc = 0;
        self.call_count = 0;
        self.top = 0;
        self.steps = 0;
        self.repeats = 0;
        const g = &self.graphics;
        const cvt = self.memory.cvt.len;
        const point_count = g.zones[Graphics.glyph_zone].points.len;
        self.max_repeats = if (point_count == 0) 300 + 22 * cvt else @max(50, point_count * 10) + @max(50, cvt / 10);
        g.reset();
        switch (stage) {
            .font => {},
            .control_values => g.compatible = false,
            .glyph => {
                if (g.kept.control & 2 != 0) g.kept = .{ .scale = g.kept.scale, .ppem = g.kept.ppem };
                g.compatible = g.kept.control & 4 == 0;
            },
        }
        while (self.decode()) |ins| {
            try self.spend(1);
            try self.execute(ins);
        }
        if (self.pc < self.code[@backingInt(self.current)].len) return error.Stopped;
    }

    pub fn spend(self: *Machine, steps: usize) Error!void {
        self.steps += steps;
        if (self.steps > max_steps) return error.Stopped;
    }

    fn repeat(self: *Machine, count: usize) Error!void {
        self.repeats += count;
        if (self.repeats > self.max_repeats) return error.Stopped;
    }

    const Instruction = struct { opcode: u8, operands: []const u8 = &.{}, words: bool = false };

    /// Null at the end of the code, and where an instruction is cut off.
    fn decode(self: *Machine) ?Instruction {
        const code = self.code[@backingInt(self.current)];
        if (self.pc >= code.len) return null;
        const opcode = code[self.pc];
        var start = self.pc + 1;
        const words = opcode == 0x41 or opcode >= 0xB8 and opcode <= 0xBF;
        const count: usize = switch (opcode) {
            0x40, 0x41 => blk: {
                if (start >= code.len) return null;
                start += 1;
                break :blk code[start - 1];
            },
            0xB0...0xBF => @as(usize, opcode & 7) + 1,
            else => 0,
        };
        const end = start + if (words) count * 2 else count;
        if (end > code.len) return null;
        self.pc = end;
        return .{ .opcode = opcode, .operands = code[start..end], .words = words };
    }

    pub fn push(self: *Machine, v: i32) Error!void {
        if (self.top >= self.memory.stack.len) return error.Stopped;
        self.memory.stack[self.top] = v;
        self.top += 1;
    }

    /// An empty stack gives zeros.
    pub fn pop(self: *Machine) i32 {
        if (self.top == 0) return 0;
        self.top -= 1;
        return self.memory.stack[self.top];
    }

    /// A number that is no index fits nowhere.
    pub fn popIndex(self: *Machine) usize {
        return std.math.cast(usize, self.pop()) orelse std.math.maxInt(usize);
    }

    fn execute(self: *Machine, ins: Instruction) Error!void {
        const g = &self.graphics;
        const kept = &g.kept;
        const op = ins.opcode;
        switch (op) {
            0x00...0x0D => try points.setVector(self, op),
            0x0E => {
                g.freedom = g.projection;
                g.vectorsChanged();
            },
            0x0F => try points.intersect(self),
            0x10...0x12 => g.rp[op - 0x10] = self.popIndex(),
            0x13...0x15 => g.zp[op - 0x13] = try self.popZone(),
            0x16 => g.zp = @splat(try self.popZone()),
            0x17 => {
                const n = self.pop();
                if (n < 0) return error.Stopped;
                g.loop = @intCast(@min(n, 0xFFFF));
            },
            0x18 => g.rounding.mode = .grid,
            0x19 => g.rounding.mode = .half_grid,
            0x1A => kept.min_distance = self.pop(),
            0x1B => try self.skipBranch(false),
            0x1C => try self.jump(true),
            0x1D => kept.cut_in = self.pop(),
            0x1E => kept.single_width_cut_in = self.pop(),
            0x1F => kept.single_width = state.mul(self.pop(), kept.scale),
            0x20 => {
                try self.push(if (self.top == 0) 0 else self.memory.stack[self.top - 1]);
            },
            0x21, 0x4F, 0x7E, 0x7F => _ = self.pop(),
            0x22 => self.top = 0,
            0x23 => {
                const a = self.pop();
                const b = self.pop();
                try self.push(a);
                try self.push(b);
            },
            0x24 => try self.push(@intCast(self.top)),
            0x25 => {
                const at = self.popPlace();
                try self.push(if (at) |i| self.memory.stack[i] else 0);
            },
            0x26 => if (self.popPlace()) |i| {
                const values = self.memory.stack[i..self.top];
                try self.spend(values.len / 16);
                std.mem.rotate(i32, values, 1);
            },
            0x27 => try points.alignPoints(self),
            0x29 => try points.untouch(self),
            0x2A => {
                const f = self.pop();
                const count = self.pop();
                if (count > 0) {
                    try self.repeat(@intCast(count));
                    try self.call(self.memory.functions, f, @intCast(count));
                }
            },
            0x2B => try self.call(self.memory.functions, self.pop(), 1),
            0x2C => try self.define(self.memory.functions),
            0x2D => try self.leave(),
            0x2E, 0x2F => try points.touchPoint(self, op),
            0x30, 0x31 => {
                const frozen = g.frozen();
                if (g.compatible) if (op & 1 != 0) {
                    g.done_x = true;
                } else {
                    g.done_y = true;
                };
                const z = &g.zones[Graphics.glyph_zone];
                try self.spend(z.points.len);
                if (!frozen) if (op & 1 != 0) z.interpolateUntouched(.x) else z.interpolateUntouched(.y);
            },
            0x32, 0x33 => try points.shiftPoints(self, op),
            0x34, 0x35 => try points.shiftContour(self, op),
            0x36, 0x37 => try points.shiftZone(self, op),
            0x38 => try points.shiftPixels(self),
            0x39 => try points.interpolate(self),
            0x3A, 0x3B => try points.moveStackIndirect(self, op),
            0x3C => try points.alignToReference(self),
            0x3D => g.rounding.mode = .double_grid,
            0x3E, 0x3F => try points.moveIndirect(self, op),
            0x40, 0x41, 0xB0...0xBF => try self.pushOperands(ins),
            0x42 => {
                const v = self.pop();
                const at = self.popIndex();
                if (at < self.memory.storage.len) self.memory.storage[at] = v;
            },
            0x43 => {
                const at = self.popIndex();
                try self.push(if (at < self.memory.storage.len) self.memory.storage[at] else 0);
            },
            0x44, 0x70 => {
                const v = self.pop();
                const at = self.popIndex();
                if (at < self.memory.cvt.len) self.memory.cvt[at] = if (op == 0x70) state.mul(v, kept.scale) else v;
            },
            0x45 => {
                const at = self.popIndex();
                try self.push(if (at < self.memory.cvt.len) self.memory.cvt[at] else 0);
            },
            0x46, 0x47 => try points.coordinate(self, op),
            0x48 => try points.setCoordinate(self),
            0x49, 0x4A => try points.distance(self, op),
            0x4B => try self.push(kept.ppem),
            0x4C => try self.push(kept.ppem *| 64),
            0x4D => kept.auto_flip = true,
            0x4E => kept.auto_flip = false,
            0x50...0x55, 0x5A, 0x5B, 0x60...0x63, 0x8B, 0x8C => {
                const b = self.pop();
                try self.push(try binary(op, self.pop(), b));
            },
            0x56, 0x57 => {
                const odd = g.rounding.apply(self.pop()) & 64 != 0;
                try self.push(@intFromBool(odd == (op == 0x56)));
            },
            0x58 => if (self.pop() == 0) try self.skipBranch(true),
            0x59, 0x6C...0x6F => {},
            0x5C => try self.push(@intFromBool(self.pop() == 0)),
            0x5D, 0x71, 0x72 => try points.deltaPoints(self, op),
            0x73...0x75 => self.deltaControlValues(op),
            0x5E => kept.delta_base = @truncate(@as(u32, @bitCast(self.pop()))),
            0x5F => kept.delta_shift = std.math.cast(u3, self.pop()) orelse return error.Stopped,
            0x64 => {
                const v = self.pop();
                try self.push(if (v < 0) 0 -% v else v);
            },
            0x65 => try self.push(0 -% self.pop()),
            0x66 => try self.push(state.floor(self.pop())),
            0x67 => try self.push(state.ceil(self.pop())),
            0x68...0x6B => try self.push(g.rounding.apply(self.pop())),
            0x76 => g.rounding.choose(.super, 0x4000, self.pop()),
            0x77 => g.rounding.choose(.super_45, 0x2D41, self.pop()),
            0x78 => try self.jump(self.pop() != 0),
            0x79 => try self.jump(self.pop() == 0),
            0x7A => g.rounding.mode = .off,
            0x7C => g.rounding.mode = .up,
            0x7D => g.rounding.mode = .down,
            0x80 => try points.flip(self),
            0x81, 0x82 => try points.flipRange(self, op == 0x81),
            // Which gaps between pixels to fill matters only without smoothing.
            0x85, 0x8D => _ = self.pop(),
            0x86, 0x87 => try points.setDualVector(self, op),
            0x88 => try self.information(),
            0x89 => try self.define(self.memory.instructions),
            0x8A => {
                const a = self.pop();
                const b = self.pop();
                const c = self.pop();
                try self.push(b);
                try self.push(a);
                try self.push(c);
            },
            0x8E => self.control(),
            0x91 => if (self.axes == 0) try self.unknown(op) else for (0..self.axes) |_| try self.push(0),
            0x92 => if (self.axes == 0) try self.unknown(op) else try self.push(17),
            0xC0...0xDF => try points.moveDirect(self, op),
            0xE0...0xFF => try points.moveIndirectRelative(self, op),
            else => try self.unknown(op),
        }
    }

    fn binary(op: u8, a: i32, b: i32) Error!i32 {
        return switch (op) {
            0x50 => @intFromBool(a < b),
            0x51 => @intFromBool(a <= b),
            0x52 => @intFromBool(a > b),
            0x53 => @intFromBool(a >= b),
            0x54 => @intFromBool(a == b),
            0x55 => @intFromBool(a != b),
            0x5A => @intFromBool(a != 0 and b != 0),
            0x5B => @intFromBool(a != 0 or b != 0),
            0x60 => a +% b,
            0x61 => a -% b,
            0x62 => if (b == 0) error.Stopped else state.mulDivDown(a, 64, b),
            0x63 => state.mulDiv(a, b, 64),
            0x8B => @max(a, b),
            0x8C => @min(a, b),
            else => unreachable,
        };
    }

    fn popZone(self: *Machine) Error!u1 {
        return std.math.cast(u1, self.pop()) orelse error.Stopped;
    }

    /// The place of the value that the top of the stack counts back to.
    fn popPlace(self: *Machine) ?usize {
        const back = self.popIndex();
        return if (back == 0 or back > self.top) null else self.top - back;
    }

    fn pushOperands(self: *Machine, ins: Instruction) Error!void {
        const size: usize = if (ins.words) 2 else 1;
        const count = ins.operands.len / size;
        if (count > self.memory.stack.len - self.top) return error.Stopped;
        for (self.memory.stack[self.top..][0..count], 0..) |*v, i| {
            v.* = if (ins.words) std.mem.readInt(i16, ins.operands[i * 2 ..][0..2], .big) else ins.operands[i];
        }
        self.top += count;
    }

    /// Goes on after the matching end, or else after the alternative.
    fn skipBranch(self: *Machine, to_else: bool) Error!void {
        var depth: usize = 1;
        while (true) {
            const ins = self.decode() orelse return error.Stopped;
            try self.spend(1);
            switch (ins.opcode) {
                0x58 => depth += 1,
                0x1B => if (to_else and depth == 1) return,
                0x59 => {
                    depth -= 1;
                    if (depth == 0) return;
                },
                else => {},
            }
        }
    }

    fn jump(self: *Machine, take: bool) Error!void {
        const offset = self.pop() -% 1;
        if (!take) return;
        if (offset < 0) {
            if (offset == -1) return error.Stopped;
            try self.repeat(1);
        }
        const target = @as(i64, @intCast(self.pc)) + offset;
        self.pc = std.math.cast(usize, target) orelse return error.Stopped;
    }

    fn call(self: *Machine, definitions: []const Definition, key: i32, count: u32) Error!void {
        const definition = find(definitions, key) orelse return error.Stopped;
        if (self.call_count == self.calls.len) return error.Stopped;
        self.calls[self.call_count] = .{ .stage = self.current, .pc = self.pc, .left = count, .definition = definition };
        self.call_count += 1;
        self.current = definition.stage;
        self.pc = definition.start;
    }

    fn unknown(self: *Machine, op: u8) Error!void {
        return self.call(self.memory.instructions, op, 1);
    }

    fn leave(self: *Machine) Error!void {
        if (self.call_count == 0) return error.Stopped;
        const last = &self.calls[self.call_count - 1];
        if (last.left > 1) {
            last.left -= 1;
            self.pc = last.definition.start;
        } else {
            self.call_count -= 1;
            self.current = last.stage;
            self.pc = last.pc;
        }
    }

    fn find(definitions: []const Definition, key: i32) ?Definition {
        if (std.math.cast(usize, key)) |i| if (i < definitions.len and definitions[i].active and definitions[i].key == key) return definitions[i];
        var i = definitions.len;
        while (i > 0) {
            i -= 1;
            if (definitions[i].active and definitions[i].key == key) return definitions[i];
        }
        return null;
    }

    fn define(self: *Machine, definitions: []Definition) Error!void {
        const key = self.pop();
        if (self.stage == .glyph) return error.Stopped;
        try self.spend(definitions.len);
        const slot = blk: {
            if (std.math.cast(usize, key)) |i| if (i < definitions.len and (!definitions[i].active or definitions[i].key == key)) break :blk i;
            var unused: ?usize = null;
            var i = definitions.len;
            while (i > 0) {
                i -= 1;
                if (!definitions[i].active) {
                    if (unused == null) unused = i;
                } else if (definitions[i].key == key) break :blk i;
            }
            break :blk unused orelse return error.Stopped;
        };
        const start = self.pc;
        while (self.decode()) |ins| {
            try self.spend(1);
            switch (ins.opcode) {
                0x2C, 0x89 => return error.Stopped,
                0x2D => {
                    definitions[slot] = .{ .stage = self.current, .start = @intCast(start), .end = @intCast(self.pc), .key = key, .active = true };
                    return;
                },
                else => {},
            }
        }
        return error.Stopped;
    }

    fn deltaControlValues(self: *Machine, op: u8) void {
        var pairs = self.popPairs();
        const wanted = self.deltaSize(op - 0x73) orelse return;
        while (pairs.next()) |pair| if (pair.at < self.memory.cvt.len and pair.argument & 0xF0 == wanted) {
            self.memory.cvt[pair.at] +%= self.deltaDistance(pair.argument);
        };
    }

    pub const Pairs = struct {
        values: []const i32,

        pub fn next(self: *Pairs) ?struct { at: usize, argument: i32 } {
            if (self.values.len < 2) return null;
            defer self.values.len -= 2;
            const last = self.values[self.values.len - 2 ..];
            return .{ .at = std.math.cast(usize, last[1]) orelse std.math.maxInt(usize), .argument = last[0] };
        }
    };

    pub fn popPairs(self: *Machine) Pairs {
        const wanted = self.popIndex();
        const count = @min(wanted, self.top / 2);
        const end = self.top;
        self.top -= count * 2;
        return .{ .values = self.memory.stack[self.top..end] };
    }

    /// What the high half of an argument must be at this size.
    pub fn deltaSize(self: *const Machine, range: u8) ?i32 {
        const kept = &self.graphics.kept;
        const step = kept.ppem - kept.delta_base - @as(i32, range) * 16;
        return if (step < 0 or step > 15) null else step << 4;
    }

    pub fn deltaDistance(self: *const Machine, argument: i32) i32 {
        const steps = (argument & 0xF) - 8;
        return (if (steps >= 0) steps + 1 else steps) * (@as(i32, 64) >> self.graphics.kept.delta_shift);
    }

    /// The font may turn its instructions off, reset what it set, or ask for
    /// free movement of its points.
    fn control(self: *Machine) void {
        const selector = self.pop();
        const value = self.pop();
        if (selector < 1 or selector > 3) return;
        const flag = @as(u8, 1) << @intCast(selector - 1);
        if (value != 0 and value != flag) return;
        if (self.stage == .control_values) {
            self.graphics.kept.control = self.graphics.kept.control & ~flag | @as(u8, @intCast(value));
        } else if (self.stage == .glyph and selector == 3) {
            self.graphics.compatible = value != 4;
        }
    }

    /// Answers as FreeType's version 40 with smooth text.
    fn information(self: *Machine) Error!void {
        const asked = self.pop();
        var answer: i32 = if (asked & 1 != 0) 40 else 0;
        if (asked & (1 << 3) != 0 and self.axes != 0) answer |= 1 << 10;
        for ([_]u5{ 6, 10, 11, 12 }) |bit| {
            if (asked & (@as(i32, 1) << bit) != 0) answer |= @as(i32, 1) << (bit + 7);
        }
        try self.push(answer);
    }
};
