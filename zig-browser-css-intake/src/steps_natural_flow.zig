//! Real text and PRE natural sizing at an already-settled source offer.
const std = @import("std");
const dom = @import("dom");
const css = @import("cascade");
const font = @import("browser_font_contract");
const bind = @import("source_owned_grid_flow.zig");
const nested = @import("nested_steps_owner.zig");
const desc = @import("owned_steps_description.zig");
const mixed = @import("mixed_steps_description.zig");
const tape = @import("measured_inline_tape.zig");
const plans = @import("steps_ordered_inline_plan.zig");
const collect = @import("mixed_collect.zig");
const generated = @import("owned_inline_generated.zig");
const code = @import("owned_steps_code.zig");
const own_copy = @import("owned_steps_copy_material.zig");
const code_geom = @import("step_code_track.zig");
const failed = error.UnprovedNaturalSteps;

pub fn WithHost(comptime Host: type) type {
    return struct {
        const Self = @This();
        pub const Reader = struct {
            doc: dom.Document,
            indexes: []const Host.Index,
            sheet: *const css.Program,
            shell: Host.Shell,
            arena: std.mem.Allocator,
            scratch: std.mem.Allocator,

            pub noinline fn at(raw: *const anyopaque, i: u16, inherited: *const css.Computed) !bind.Resolved {
                const self: *const Reader = @ptrCast(@alignCast(raw));
                return Host.resolve(self.sheet, self.doc, self.indexes, i, inherited.*, self.arena, self.scratch, self.shell);
            }
            fn chain(self: *const Reader, start: ?u16, out: []css.Element) ![]const css.Element {
                var node = start;
                var n: usize = 0;
                while (node) |i| : (node = self.doc.nodes[i].parent) {
                    const elm = self.indexes[i].element orelse continue;
                    if (n == out.len) return failed;
                    out[n] = elm;
                    n += 1;
                }
                return out[0..n];
            }
        };
        reader: *const Reader,
        root: *const bind.Resolved,
        fonts: font.TextMetricsProvider,

        fn request(c: css.Computed, text: []const u8) font.FontRequest {
            return .{
                .family = c.style.font_family,
                .font_px = c.font_px,
                .weight = Host.weightFor(c),
                .features = Host.usedFontFeatures(c),
                .ligatures = c.style.font_variant_ligatures orelse .normal,
                .text = text,
                .letter_spacing_px = c.style.letter_spacing orelse 0,
            };
        }

        fn shapeText(self: *const Self, c: css.Computed, text: []const u8, neutral: bool) ?desc.Shaped {
            const slots = std.unicode.utf8CountCodepoints(text) catch return null;
            var pens: [256]font.PositionedAsciiGlyph = undefined;
            if (slots == 0 or slots > pens.len) return null;
            const method = if (slots != text.len or std.mem.eql(u8, text, ".") or (neutral and (std.mem.eql(u8, text, " ") or std.mem.eql(u8, text, ","))))
                self.fonts.position_latin_prose
            else
                self.fonts.position_ascii;
            const face = (method orelse return null)(self.fonts.ctx, request(c, text), pens[0..slots]) orelse return null;
            var points = (std.unicode.Utf8View.init(text) catch return null).iterator();
            var width: u32 = 0;
            var quote: ?u16 = null;
            for (pens[0..slots]) |p| {
                const scalar = points.nextCodepoint() orelse return null;
                if (scalar == 0x2019) quote = p.substitute_glyph;
                width = std.math.add(u32, width, p.layout_advance_64) catch return null;
            }
            return .{ .face = face, .width = width, .genuine_quote = quote };
        }
        fn shapeDescription(raw: *const anyopaque, c: css.Computed, text: []const u8) ?desc.Shaped {
            const self: *const Self = @ptrCast(@alignCast(raw));
            return self.shapeText(c, text, false);
        }
        fn descWinner(raw: *const anyopaque, node: u16, parent: css.Computed) !desc.Winner {
            const self: *const Self = @ptrCast(@alignCast(raw));
            const actual = try Reader.at(self.reader, node, &parent);
            if (actual.generated) return error.UnprovedLinkedDescription;
            return .{ .node = actual.index, .computed = actual.computed, .href = self.reader.indexes[node].attrs.href };
        }
        fn lineHeight(c: css.Computed, face: font.FaceMetrics) !u32 {
            return (try Host.metricsWithLineHeight(c, face)).advanceY();
        }
        fn decode(_: *const anyopaque, raw: []const u8, out: []u8) ?[]const u8 {
            var l: usize = 0;
            var i: usize = 0;
            while (i < raw.len) : (l += 1) {
                if (l == out.len) return null;
                if (raw[i] == '&') {
                    const ent = (Host.asciiEntity(raw[i..]) catch return null) orelse return null;
                    out[l] = ent.byte;
                    i += ent.consumed;
                } else {
                    out[l] = raw[i];
                    i += 1;
                }
            }
            return out[0..l];
        }
        const Inline = struct {
            owner: *const Self,
            paragraph: u16 = 0,
            prose: css.Computed = .{},
            em: ?desc.Winner = null,
            codes: [8]struct { node: u16, style: css.Computed } = undefined,
            n: usize = 0,

            fn prepare(raw: *const anyopaque, paragraph: desc.Winner) !mixed.RunProvider {
                const self: *Inline = @ptrCast(@alignCast(@constCast(raw)));
                if (self.paragraph != 0) return failed;
                self.paragraph = paragraph.node;
                self.prose = paragraph.computed;
                return .{
                    .code_and_emphasis = .{ .ctx = self, .code = codeSpan, .emphasis = emSpan },
                    .shape = .{ .ctx = self, .at = shape },
                    .typeface = .{ .ctx = self, .at = typedShape },
                };
            }
            fn codeSpan(raw: *const anyopaque, source: u16) !collect.Source {
                const self: *Inline = @ptrCast(@alignCast(@constCast(raw)));
                const r = self.owner.reader;
                if (self.n == self.codes.len or r.doc.nodes[source].parent != self.paragraph) return failed;
                const elm = r.indexes[source].element orelse return failed;
                var storage: [64]css.Element = undefined;
                const ancestors = try r.chain(self.paragraph, &storage);
                const normal = try r.sheet.computeResolvedWithScratchForRender(elm, ancestors, r.indexes[source].attrs.style, self.prose, r.arena, r.scratch);
                const before = try r.sheet.computeGeneratedWithScratch(.before, elm, ancestors, normal, r.arena, r.scratch);
                const after = try r.sheet.computeGeneratedWithScratch(.after, elm, ancestors, normal, r.arena, r.scratch);
                const owned = try generated.collect(r.doc, self.paragraph, source, normal, before, after);
                self.codes[self.n] = .{ .node = source, .style = normal };
                self.n += 1;
                var bytes: [64]u8 = undefined;
                const decoded = decode(self, owned.pieces[1].part.authored.bytes, &bytes) orelse return failed;
                return .{ .node = source, .before = owned.pieces[0].part.before, .body = try r.arena.dupe(u8, decoded), .after = owned.pieces[2].part.after };
            }
            fn emSpan(raw: *const anyopaque, source: u16) !void {
                const self: *Inline = @ptrCast(@alignCast(@constCast(raw)));
                const r = self.owner.reader;
                if (self.em != null or r.doc.nodes[source].parent != self.paragraph or !dom.eq(r.doc.nodes[source].value, "em")) return failed;
                const actual = try Reader.at(r, source, &self.prose);
                const em: desc.Winner = .{ .node = actual.index, .computed = actual.computed };
                if (!mixed.permitsUaEmphasis(r.doc, self.paragraph, em, r.indexes[source].attrs.style != null, actual.generated)) return failed;
                self.em = em;
            }
            fn shape(raw: *const anyopaque, span: tape.Span, bytes: []const u8) ?tape.Metrics {
                const chosen = typedShape(raw, span, bytes) orelse return null;
                return chosen.metrics;
            }

            fn typedShape(raw: *const anyopaque, span: tape.Span, bytes: []const u8) ?plans.Shape {
                const self: *const Inline = @ptrCast(@alignCast(raw));
                const fonts = self.owner.fonts;
                if (span.kind == .emphasis) {
                    const em = self.em orelse return null;
                    if (em.node != span.source) return null;
                    const measured = (fonts.measure_tailwind_ua_italic orelse return null)(fonts.ctx, request(em.computed, bytes)) orelse return null;
                    const strut = Host.measuredAtomicStrut(Host.metricsWithLineHeight(em.computed, measured.face) catch return null) catch return null;
                    return .{
                        .face = measured.face.face_id,
                        .size = em.computed.font_px,
                        .family = .ua_emphasis_face,
                        .metrics = .{ .width = measured.width, .above = strut.above, .below = strut.below },
                    };
                }
                const c = if (span.kind == .body) self.prose else blk: {
                    for (self.codes[0..self.n]) |d| if (d.node == span.source) break :blk d.style;
                    return null;
                };
                const got = self.owner.shapeText(c, bytes, true) orelse return null;
                const strut = Host.measuredAtomicStrut(Host.metricsWithLineHeight(c, got.face) catch return null) catch return null;
                return .{
                    .face = got.face.face_id,
                    .size = c.font_px,
                    .family = if (span.kind == .body) .body_face else .code_face,
                    .metrics = .{ .width = got.width, .above = strut.above, .below = strut.below },
                };
            }
        };
        const ProseContribution = struct { block: u32, sources: desc.Sources };

        noinline fn prose(self: *const Self, node: u16, width: u32, ordered: ?mixed.RecordInto) !ProseContribution {
            const initial = try descWinner(self, node, self.root.computed);
            const resolve: desc.Resolve = .{ .ctx = self, .at = descWinner, .line = lineHeight };
            const shape: desc.Shaper = .{ .ctx = self, .at = shapeDescription };
            const author = desc.query(self.reader.doc, initial, width, resolve, shape) catch |err| {
                if (err != error.UnprovedLinkedDescription) return err;
                const in = try self.reader.scratch.create(Inline);
                defer self.reader.scratch.destroy(in);
                in.* = .{ .owner = self };
                const found = try mixed.queryRetainingPlan(self.reader.arena, self.reader.doc, initial, width, resolve, shape, .{ .ctx = in, .at = Inline.prepare }, ordered);
                if (found.source != node or found.inline_size != width) return failed;
                return .{ .block = found.natural_block, .sources = found.sources };
            };
            return .{ .block = author.result.natural_block, .sources = author.sources };
        }
        fn winner(raw: *const anyopaque, n: u16, p: css.Computed) !code.Winner {
            const self: *const Self = @ptrCast(@alignCast(raw));
            const r = try Reader.at(self.reader, n, &p);
            return .{ .node = r.index, .computed = r.computed, .generated = r.generated };
        }
        fn wideWinner(raw: *const anyopaque, n: u16, p: css.Computed) !code.Winner {
            const self: *const Self = @ptrCast(@alignCast(raw));
            const r = self.reader;
            return winner(raw, n, p) catch |err| {
                if (err != error.UncertifiedComputedValue or r.indexes[n].attrs.hidden) return err;
                const elm = r.indexes[n].element orelse return failed;
                var storage: [64]css.Element = undefined;
                const ancestors = try r.chain(r.doc.nodes[n].parent, &storage);
                const qualified = try r.sheet.computeWideBlock(elm, ancestors, r.indexes[n].attrs.style, p, r.arena, r.scratch);
                return .{ .node = n, .computed = qualified.geometry, .wide = qualified.ink, .generated = try Host.generated(r.sheet, elm, ancestors, qualified.geometry, r.scratch) };
            };
        }
        fn copyAttrs(raw: *const anyopaque, node: u16) ?[]const css.Attribute {
            const self: *const Self = @ptrCast(@alignCast(raw));
            return if (self.reader.indexes[node].element) |element| element.attributes else null;
        }
        fn resolveCopy(raw: *const anyopaque, node: u16, parent: *const css.Computed) !css.Computed {
            const self: *const Self = @ptrCast(@alignCast(raw));
            const actual = try Reader.at(self.reader, node, parent);
            if (actual.generated or actual.index != node or self.reader.indexes[node].attrs.hidden) return failed;
            return actual.computed;
        }
        fn attachCopy(raw: *const anyopaque, doc: dom.Document, header: *const code.Winner, button: *const code.Winner, used: code_geom.Rect) !own_copy.Source {
            const self: *const Self = @ptrCast(@alignCast(raw));
            if (doc.nodes.ptr != self.reader.doc.nodes.ptr or self.reader.indexes[button.node].attrs.disabled) return failed;
            const r = self.reader;
            const element = r.indexes[button.node].element orelse return failed;
            var chain_storage: [64]css.Element = undefined;
            const chain = try r.chain(doc.nodes[button.node].parent, &chain_storage);
            const exact = try r.sheet.computeExplicitWideForeground(element, chain, r.indexes[button.node].attrs.style, header.computed, r.arena, r.scratch);
            var original_layout = button.computed.style;
            original_layout.color = null;
            if (!std.meta.eql(original_layout, exact.geometry.style)) return failed;
            return own_copy.prepare(r.arena, doc, .{
                .ctx = self,
                .resolve = resolveCopy,
                .attributes = copyAttrs,
                .button_optics = .{ .source = button.node, .foreground = exact.foreground, .no_background_ink = exact.no_background_ink },
            }, header.node, &header.computed, button.node, &exact.geometry, used);
        }
        fn shapeCode(raw: *const anyopaque, c: css.Computed, bytes: []const u8) ?code.MeasuredText {
            const self: *const Self = @ptrCast(@alignCast(raw));
            if (c.style.white_space == .pre) {
                const got = (self.fonts.measure_tailwind_pre orelse return null)(self.fonts.ctx, request(c, bytes)) orelse return null;
                const strut = Host.measuredAtomicStrut(Host.metricsWithLineHeight(c, got.face) catch return null) catch return null;
                return .{ .width = got.width, .line_height = strut.above + strut.below };
            }
            const shaped = self.shapeText(c, bytes, false) orelse return null;
            return .{ .width = shaped.width, .line_height = lineHeight(c, shaped.face) catch return null };
        }

        /// Last actual phase attempted in the active natural-layout proof.
        /// This stack-borrowed witness is diagnostic only; it cannot authorize paint.
        pub const Progress = struct {
            pub const Phase = enum { owner_input, badge_inline, description_block, pre_block, used_grid, used_member, complete };
            phase: Phase = .owner_input,
            source: u32,
            accepted_contributions: usize = 0,
            code_leaf: ?code.Progress = null,
        };

        pub const Runtime = struct {
            prose_capture_allocator: ?std.mem.Allocator = null,
            reader: *const Reader,
            fonts: font.TextMetricsProvider,
            progress: *Progress,
            pub fn sizer(self: *const Runtime) bind.Sizer {
                return .{ .ctx = self, .measure = measure };
            }
            const Measured = struct {
                values: [nested.max_roster]nested.Contribution = undefined,
                used: [nested.max_roster]bool = @splat(false),
                n: usize = 0,
                fn at(raw: *const anyopaque, source: u16, width: u32) ?nested.Contribution {
                    const self: *Measured = @ptrCast(@alignCast(@constCast(raw)));
                    for (self.values[0..self.n], 0..) |v, i| if (v.source == source) {
                        if (self.used[i] or width != v.inline_size) return null;
                        self.used[i] = true;
                        return v;
                    };
                    return null;
                }
            };
            noinline fn measure(raw: *const anyopaque, doc: dom.Document, root: *const bind.Resolved, roster: *const nested.Roster, cascade: nested.Cascade, offered: *const bind.Proof, out: *bind.Natural) !void {
                const self: *const Runtime = @ptrCast(@alignCast(raw));
                if (doc.nodes.ptr != self.reader.doc.nodes.ptr or root.index != roster.owner or offered.owner != roster.owner or
                    !std.meta.eql(offered.parent, roster.parent) or offered.count != roster.len) return failed;
                const content: Self = .{ .reader = self.reader, .root = root, .fonts = self.fonts };
                var already: Measured = .{};
                for (roster.items(), offered.members[0..offered.count], 0..) |member, inline_box, i| {
                    self.progress.source = @as(u32, member.node) + 1;
                    self.progress.code_leaf = null;
                    self.progress.phase = switch (member.role) {
                        .badge => .badge_inline,
                        .description => .description_block,
                        .code => .pre_block,
                    };
                    const w = inline_box.used_width;
                    if (w == 0 or inline_box.source_id != @as(u32, member.node) + 1) return failed;
                    const h = switch (member.role) {
                        .badge => continue,
                        .description => desc_height: {
                            const order: ?mixed.RecordInto = if (self.prose_capture_allocator) |a|
                                .{ .allocator = a, .storage = &out.ordered_prose[i / 3] }
                            else
                                null;
                            const measured = try content.prose(member.node, w, order);
                            if (measured.sources.item != member.node or measured.sources.role(doc, member.node, measured.sources.heading) != .heading or
                                measured.sources.role(doc, member.node, measured.sources.wrapper) != .wrapper) return failed;
                            out.prose[i / 3] = measured.block;
                            out.prose_sources[i / 3] = measured.sources;
                            break :desc_height measured.block;
                        },
                        .code => pre: {
                            const win = try winner(&content, member.node, root.computed);
                            // Preserve the actual six bounded results in transaction
                            // storage. Do not borrow a scratch panel overwritten by
                            // another row, or publish even partially on error.
                            const panel = try self.reader.arena.create(code.Result);
                            var leaf: code.Progress = .{ .source = member.node };
                            code.queryWithOverlayScrollbarInto(doc, win, w, .{ .ctx = &content, .winner = winner, .row_winner = wideWinner, .active_copy = attachCopy, .shape = shapeCode, .decode_ascii = decode, .progress = &leaf }, panel) catch |err| {
                                self.progress.code_leaf = leaf;
                                return err;
                            };
                            const scroll = panel.scroll orelse return failed;
                            const copy = panel.absolute_control orelse return failed;
                            if (panel.source != member.node or panel.inline_size != w or panel.pre <= member.node or
                                copy >= doc.nodes.len or doc.nodes[copy].parent != panel.header) return failed;
                            out.panels[i / 3] = .{ .source = member.node, .pre = panel.pre, .copy = copy, .scroll_width = scroll.scroll_inline, .clip = .{ scroll.scrollport.x, scroll.scrollport.y, scroll.scrollport.w, scroll.scrollport.h }, .block = panel.block_size, .lines = panel.count, .material = panel };
                            break :pre panel.block_size;
                        },
                    };
                    if (h == 0 or already.n >= already.values.len) return failed;
                    already.values[already.n] = .{ .source = member.node, .inline_size = w, .block_size = h };
                    already.n += 1;
                    self.progress.accepted_contributions = already.n;
                }
                self.progress.source = @as(u32, root.index) + 1;
                self.progress.phase = .used_grid;
                const solve_tape = try self.reader.arena.create(@import("step_triplet_grid.zig").Replay);
                const used = try nested.queryRetainingSolve(roster, doc, .{ .owner = root.index, .parent = roster.parent, .inline_size = offered.width }, cascade, .{ .ctx = &already, .description = Measured.at, .code = Measured.at }, &out.members, solve_tape);
                if (used.auto_track != offered.leading or used.block_size == 0 or already.n != roster.len / 3 * 2) return failed;
                for (already.used[0..already.n]) |hit| if (!hit) return failed;
                for (out.members[0..roster.len], offered.members[0..roster.len]) |box, prior| {
                    self.progress.source = prior.source_id;
                    self.progress.phase = .used_member;
                    if (box.source_id != prior.source_id or box.area.x != prior.area_x or box.area.width != prior.area_width or
                        box.used.x != prior.used_x or box.used.width != prior.used_width or box.used.height == 0) return failed;
                }
                out.block = used.block_size;
                out.solve_tape = solve_tape;
                self.progress.source = @as(u32, root.index) + 1;
                self.progress.phase = .complete;
            }
        };
    };
}
