//! A count-sized, caller-owned document paint/action plane. Sparse
//! document-level effects stay with their individual owners. The fixed
//! Frame ABI may borrow these columns (or existing embedded arrays)
//! without accepting larger layout, capture or event scopes by itself.
const std = @import("std");
const layout = @import("layout");
const owners = @import("document_owners.zig");
pub const held = error.UnprovedFinalOwnerColumns;

pub fn Schema(comptime Box: type, comptime Span: type, comptime NameSpan: type, comptime Graphic: type, comptime Background: type) type {
    const Document = owners.View(Box);
    return struct {
        const Self = @This();

        pub const Counts = struct { rows: usize, lines: usize };

        pub const OwnerRow = struct {
            box: Box,
            label_span: Span,
            name: ?NameSpan = null,
            navigation: ?NameSpan = null,
            graphic: ?Graphic = null,
            background: ?Background = null,
        };

        pub const Text = struct {
            labels: []const u8,
            names: []const u8,
            navigation: []const u8,
        };

        /// Immutable slices are borrowed only during the same live Frame's
        /// render. No pointer enters a serialized/revisioned action token.
        pub const Read = struct {
            doc: Document,
            spans: []const Span,
            names: []const ?NameSpan,
            hrefs: []const ?NameSpan,
            svg: []const ?Graphic,
            backgrounds: []const ?Background,
            text: Text,

            pub fn borrow(boxes: []const Box, lines: []const layout.Line, spans: []const Span, names: []const ?NameSpan, hrefs: []const ?NameSpan, svg: []const ?Graphic, backgrounds: []const ?Background, words: Text, result: layout.Result) !Read {
                const doc = try Document.borrow(boxes, lines, result);
                const n = doc.boxes.len;
                if (spans.len < n or names.len < n or hrefs.len < n or svg.len < n or backgrounds.len < n) return held;
                return .{ .doc = doc, .spans = spans[0..n], .names = names[0..n], .hrefs = hrefs[0..n], .svg = svg[0..n], .backgrounds = backgrounds[0..n], .text = words };
            }

            // Sorting by source geometry ID + original slot establishes the
            // old lookup-by-ID's first winning owner, including unusual
            // repeated IDs. Then indexed lookup is constant for every
            // painter owner. Sorting does not change DOM or paint priority.
            pub fn bindLabels(r: Read, canon: []usize, temp: []usize) !void {
                if (canon.len != r.doc.boxes.len or temp.len != r.doc.boxes.len or overlapsScratch(canon, temp)) return held;
                for (temp, 0..) |*at, i| at.* = i;
                std.sort.heap(usize, temp, r.doc.boxes, lessId);
                var chosen: ?usize = null;
                var previous: ?u32 = null;
                for (temp) |at| {
                    const id = r.doc.boxes[at].geometry.id;
                    if (previous != id) {
                        chosen = at;
                        previous = id;
                    }
                    canon[at] = chosen orelse return held;
                }
            }

            pub fn visit(r: Read, slot: usize, canonical_label_slot: usize) !Material {
                const key = try r.doc.key(slot);
                if (canonical_label_slot > slot or r.doc.boxes[canonical_label_slot].geometry.id != key.geometry_id) return held;
                return .{
                    .key = key,
                    .box = &r.doc.boxes[slot],
                    .label_span = r.spans[canonical_label_slot],
                    .action_span = r.names[slot],
                    .href_span = r.hrefs[slot],
                    .svg = &r.svg[slot],
                    .background = &r.backgrounds[slot],
                    .text = r.text,
                };
            }

            /// Source-order candidate hit indices are separate from the
            /// sorted paint order. They retain offscreen action identities
            /// but have no geometry that a caller could substitute.
            pub fn activeSlots(r: Read, index: []usize) ![]const usize {
                if (index.len != r.doc.boxes.len) return held;
                var active: usize = 0;
                for (r.doc.boxes, 0..) |*box, slot| {
                    if (!box.geometry.actionable) continue;
                    index[active] = slot;
                    active += 1;
                }
                return index[0..active];
            }

            pub fn stableOrder(r: Read, index: []usize) ![]const usize {
                if (index.len != r.doc.boxes.len) return held;
                for (index, 0..) |*slot, i| slot.* = i;
                std.sort.heap(usize, index, r.doc.boxes, lessRank);
                return index;
            }
        };

        fn overlapsScratch(a: []usize, b: []usize) bool {
            if (a.len == 0 or b.len == 0) return false;
            const an = std.math.mul(usize, a.len, @sizeOf(usize)) catch return true;
            const bn = std.math.mul(usize, b.len, @sizeOf(usize)) catch return true;
            const x = @intFromPtr(a.ptr);
            const y = @intFromPtr(b.ptr);
            return if (x <= y) y - x < an else x - y < bn;
        }

        fn lessId(boxes: []const Box, a: usize, b: usize) bool {
            const l = boxes[a].geometry.id;
            const r = boxes[b].geometry.id;
            return l < r or (l == r and a < b);
        }

        fn lessRank(boxes: []const Box, a: usize, b: usize) bool {
            const l = boxes[a].paint_order;
            const r = boxes[b].paint_order;
            return l < r or (l == r and a < b);
        }

        pub const Material = struct {
            key: owners.Key,
            box: *const Box,
            label_span: Span,
            action_span: ?NameSpan,
            href_span: ?NameSpan,
            svg: *const ?Graphic,
            background: *const ?Background,
            text: Text,

            pub fn label(m: Material) ![]const u8 {
                return bytes(m.text.labels, m.label_span);
            }
            pub fn name(m: Material, fallback: []const u8) ![]const u8 {
                return if (m.action_span) |span| bytes(m.text.names, span) else fallback;
            }
            pub fn href(m: Material) !?[]const u8 {
                return if (m.href_span) |span| @as(?[]const u8, try bytes(m.text.navigation, span)) else null;
            }
        };

        /// A monotonic actual paint walk. Exact coverage follows from
        /// bounded sorted rank/slot, no repeated rank+slot, and matching
        /// total. Action labels/hrefs for that paint owner are not recovered
        /// from the text position or from a second DOM list.
        pub const Cursor = struct {
            visited: usize = 0,
            last_slot: ?usize = null,

            pub fn next(c: *Cursor, r: Read, slot: usize, canon: []const usize) !Material {
                if (c.visited >= r.doc.boxes.len or slot >= r.doc.boxes.len or canon.len != r.doc.boxes.len) return held;
                if (c.last_slot) |last| {
                    if (last >= r.doc.boxes.len or !lessRank(r.doc.boxes, last, slot)) return held;
                }
                const m = try r.visit(slot, canon[slot]);
                c.last_slot = slot;
                c.visited += 1;
                return m;
            }

            pub fn finish(c: Cursor, r: Read) !void {
                if (c.visited != r.doc.boxes.len) return held;
            }
        };

        /// Store is outside Frame specifically so embedded test/runtime
        /// Frames can continue value-copying. Exact per-phase owner budget
        /// is paid through the caller's monitored allocator, never its
        /// stack. Source, geometry, publication and image authority are not
        /// inferred from requesting this storage.
        pub const Store = struct {
            allocator: std.mem.Allocator,
            boxes: []Box,
            lines: []layout.Line,
            spans: []Span,
            names: []?NameSpan,
            hrefs: []?NameSpan,
            svg: []?Graphic,
            backgrounds: []?Background,
            rows_written: usize = 0,
            lines_written: usize = 0,
            sealed: bool = false,

            pub fn byteCost(n: Counts) !usize {
                const row = @sizeOf(Box) + @sizeOf(Span) + 2 * @sizeOf(?NameSpan) + @sizeOf(?Graphic) + @sizeOf(?Background);
                const rows = std.math.mul(usize, n.rows, row) catch return held;
                const lines = std.math.mul(usize, n.lines, @sizeOf(layout.Line)) catch return held;
                return std.math.add(usize, rows, lines) catch held;
            }

            pub noinline fn init(a: std.mem.Allocator, n: Counts, budget: usize) !Store {
                if (try byteCost(n) > budget) return held;
                const boxes = try a.alloc(Box, n.rows);
                errdefer a.free(boxes);
                const lines = try a.alloc(layout.Line, n.lines);
                errdefer a.free(lines);
                const spans = try a.alloc(Span, n.rows);
                errdefer a.free(spans);
                const names = try a.alloc(?NameSpan, n.rows);
                errdefer a.free(names);
                const hrefs = try a.alloc(?NameSpan, n.rows);
                errdefer a.free(hrefs);
                const svg = try a.alloc(?Graphic, n.rows);
                errdefer a.free(svg);
                const backgrounds = try a.alloc(?Background, n.rows);
                return .{ .allocator = a, .boxes = boxes, .lines = lines, .spans = spans, .names = names, .hrefs = hrefs, .svg = svg, .backgrounds = backgrounds };
            }

            pub fn push(w: *Store, row: *const OwnerRow, measured: []const layout.Line) !void {
                const slot = w.rows_written;
                if (w.sealed or slot == w.boxes.len or row.box.geometry.line_count != measured.len or
                    (measured.len != 0 and row.box.geometry.first_line != w.lines_written) or
                    measured.len > w.lines.len - w.lines_written) return held;
                for (measured) |line| {
                    if (line.node_id != row.box.geometry.id or line.byte_end < line.byte_start or line.byte_end > row.label_span.len)
                        return held;
                }
                w.boxes[slot] = row.box;
                w.spans[slot] = row.label_span;
                w.names[slot] = row.name;
                w.hrefs[slot] = row.navigation;
                w.svg[slot] = row.graphic;
                w.backgrounds[slot] = row.background;
                @memcpy(w.lines[w.lines_written..][0..measured.len], measured);
                w.rows_written += 1;
                w.lines_written += measured.len;
            }

            pub fn publish(w: *Store, text: Text, result: layout.Result) !Read {
                if (w.sealed or w.rows_written != result.boxes_written or w.lines_written != result.lines_written or
                    w.rows_written != w.boxes.len or w.lines_written != w.lines.len)
                    return held;
                for (w.spans, w.names, w.hrefs) |span, name, href| {
                    _ = try bytes(text.labels, span);
                    if (name) |a| _ = try bytes(text.names, a);
                    if (href) |a| _ = try bytes(text.navigation, a);
                }
                const r = try Read.borrow(w.boxes, w.lines, w.spans, w.names, w.hrefs, w.svg, w.backgrounds, text, result);
                w.sealed = true;
                return r;
            }

            pub fn deinit(s: *Store) void {
                const a = s.allocator;
                a.free(s.backgrounds);
                a.free(s.svg);
                a.free(s.hrefs);
                a.free(s.names);
                a.free(s.spans);
                a.free(s.lines);
                a.free(s.boxes);
                s.* = undefined;
            }
        };

        fn bytes(text: []const u8, span: anytype) ![]const u8 {
            const start = span.start;
            const count = span.len;
            if (start > text.len or count > text.len - start) return held;
            return text[start..][0..count];
        }
    };
}

const TestBox = struct { geometry: layout.Box, source_node: u32, paint_order: i64 };
const TestSpan = struct { start: usize = 0, len: usize = 0 };
const TestName = struct { start: u16, len: u16 };
const Candidate = Schema(TestBox, TestSpan, TestName, u32, u32);

test "count-sized owner columns bind every source, passive and active slot above legacy capacity" {
    const a = std.testing.allocator;
    const n: Candidate.Counts = .{ .rows = 513, .lines = 1 };
    const budget = try Candidate.Store.byteCost(n);
    var bank = try Candidate.Store.init(a, n, budget);
    defer bank.deinit();
    const text: Candidate.Text = .{ .labels = "First last", .names = "Last view", .navigation = "/safe" };
    const out: layout.Result = .{ .boxes_written = n.rows, .lines_written = 1, .document_height = 8025 };
    try std.testing.expectError(held, bank.publish(text, out));
    const sample: layout.Rect = .{ .x = 4, .y = 6, .width = 9, .height = 11 };
    const shape: layout.Line = .{ .node_id = 513, .byte_start = 0, .byte_end = 4, .rect = sample };
    for (0..n.rows) |i| {
        const unique: u32 = @intCast(i + 1);
        const tail = i == n.rows - 1;
        const row: Candidate.OwnerRow = .{
            .box = .{ .source_node = unique, .paint_order = if (tail) -1 else 3, .geometry = .{ .id = unique, .rect = sample, .visible = if (tail) null else sample, .first_line = 0, .line_count = if (tail) 1 else 0, .actionable = tail } },
            .label_span = if (tail) .{ .start = 6, .len = 4 } else .{ .len = 5 },
            .name = if (tail) .{ .start = 0, .len = 9 } else null,
            .navigation = if (tail) .{ .start = 0, .len = 5 } else null,
            .graphic = if (tail) 616 else null,
        };
        if (tail) {
            var bad = shape;
            bad.node_id = 1;
            try std.testing.expectError(held, bank.push(&row, &.{bad}));
        }
        try bank.push(&row, if (tail) &.{shape} else &.{});
    }
    const view = try bank.publish(text, out);
    try std.testing.expectError(held, bank.publish(text, out));
    const order = try a.alloc(usize, n.rows);
    defer a.free(order);
    const canonical = try a.alloc(usize, n.rows);
    defer a.free(canonical);
    const active = try view.activeSlots(order);
    try std.testing.expectEqualSlices(usize, &.{512}, active);
    try view.bindLabels(canonical, order);
    const sorted = try view.stableOrder(order);
    try std.testing.expectEqual(@as(usize, 512), sorted[0]);
    var checked: Candidate.Cursor = .{};
    const tail = try checked.next(view, sorted[0], canonical);
    try std.testing.expectEqual(@as(u32, 513), tail.key.source_node);
    try std.testing.expectEqualStrings("last", try tail.label());
    try std.testing.expectEqualStrings("Last view", try tail.name(""));
    try std.testing.expectEqualStrings("/safe", (try tail.href()).?);
    try std.testing.expectEqual(@as(?u32, 616), tail.svg.*);
    try std.testing.expectError(held, checked.next(view, sorted[0], canonical));
    try std.testing.expectError(held, checked.finish(view));
    for (sorted[1..]) |at| _ = try checked.next(view, at, canonical);
    try checked.finish(view);
}

test "canonical first label survives repeated geometry identity and allocator rolls back every column" {
    const a = std.testing.allocator;
    const n: Candidate.Counts = .{ .rows = 2, .lines = 0 };
    const budget = try Candidate.Store.byteCost(n);
    try std.testing.expectError(held, Candidate.Store.init(a, n, budget - 1));
    const allocation_rows: Candidate.Counts = .{ .rows = 2, .lines = 1 };
    const all_budget = try Candidate.Store.byteCost(allocation_rows);
    for (0..7) |at| {
        var fail = std.testing.FailingAllocator.init(a, .{ .fail_index = at });
        try std.testing.expectError(error.OutOfMemory, Candidate.Store.init(fail.allocator(), allocation_rows, all_budget));
        try std.testing.expectEqual(fail.allocated_bytes, fail.freed_bytes);
    }
    var bank = try Candidate.Store.init(a, n, budget);
    defer bank.deinit();
    const zero: layout.Rect = .{ .x = 0, .y = 0, .width = 0, .height = 0 };
    var row: Candidate.OwnerRow = .{ .box = .{ .source_node = 3, .paint_order = 4, .geometry = .{
        .id = 7,
        .rect = zero,
        .visible = null,
        .first_line = 0,
        .line_count = 0,
        .actionable = false,
    } }, .label_span = .{ .len = 1 } };
    try bank.push(&row, &.{});
    row.box.source_node = 9;
    row.label_span.start = 1;
    try bank.push(&row, &.{});
    const view = try bank.publish(.{ .labels = "ab", .names = "", .navigation = "" }, .{ .boxes_written = 2, .lines_written = 0, .document_height = 0 });
    var slots: [2]usize = undefined;
    var order: [2]usize = undefined;
    try std.testing.expectError(held, view.bindLabels(&slots, &slots));
    try view.bindLabels(&slots, &order);
    try std.testing.expectEqual([2]usize{ 0, 0 }, slots);
    const later = try view.visit(1, slots[1]);
    try std.testing.expectEqual(@as(u32, 9), later.key.source_node);
    try std.testing.expectEqualStrings("a", try later.label());
}

test "real native flat document flows into counted Frame bank without losing the last logical owner" {
    const a = std.testing.allocator;
    const row_count: usize = 513;
    const opted = layout.Options{ .width = 96, .height = 96, .outer = 0, .padding = 0, .gap = 0 };
    const blocks = try a.alloc(layout.Block, row_count);
    defer a.free(blocks);
    const measured = try a.alloc(layout.Box, row_count);
    defer a.free(measured);
    for (blocks, 1..) |*block, id| block.* = .{ .id = @intCast(id), .text = "", .content_height = 4 };
    var no_lines: [0]layout.Line = .{};
    const result = try layout.layoutFlatDocument(a, blocks, opted, measured, &no_lines, .{
        .owners = row_count,
        .prepared_bytes = 20 * 1024 * 1024,
        .work = 30 * 1024 * 1024,
    });
    const n: Candidate.Counts = .{ .rows = result.boxes_written, .lines = result.lines_written };
    try std.testing.expectEqual(row_count, n.rows);
    try std.testing.expectEqual(@as(usize, 0), n.lines);
    var bank = try Candidate.Store.init(a, n, try Candidate.Store.byteCost(n));
    defer bank.deinit();
    for (measured) |box| try bank.push(&.{
        .box = .{ .geometry = box, .source_node = box.id, .paint_order = @as(i64, @intCast(box.id % 5)) },
        .label_span = .{},
    }, &.{});
    const native = try bank.publish(.{ .labels = "", .names = "", .navigation = "" }, result);
    try std.testing.expectEqual(@as(u32, 513), (try native.doc.key(512)).source_node);
    try std.testing.expectEqual(result.document_height, native.doc.extent.document_px);
    try std.testing.expect(native.doc.extent.document_px > opted.height);
    try std.testing.expect(native.doc.boxes[512].geometry.visible == null);
    const reference_order = try a.alloc(usize, n.rows);
    defer a.free(reference_order);
    const ordered = try a.alloc(usize, n.rows);
    defer a.free(ordered);
    try std.testing.expectEqualSlices(usize, try native.doc.presentation(opted).paintOrder(reference_order), try native.stableOrder(ordered));
}
