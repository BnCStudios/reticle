//! Authenticated first-frame preview layout and paint. It is separate
//! from ordinary contained-column diagnostics, which never borrow this
//! archive's source or phase authority.
const archive_trace = @import("archive_trace.zig").log;

pub fn Bound(comptime I: type) type {
    return struct {
        const BodyFlow = I.BodyFlow;
        const BorderEdges = I.BorderEdges;
        const ExteriorPairFootprint = I.ExteriorPairFootprint;
        const FaceMetrics = I.FaceMetrics;
        const FontRequest = I.FontRequest;
        const Frame = I.Frame;
        const GeneratedBoxes = I.GeneratedBoxes;
        const ImpliedShell = I.ImpliedShell;
        const NodeInfo = I.NodeInfo;
        const OfflineImageCapture = I.OfflineImageCapture;
        const OwnedContainedColumn = I.OwnedContainedColumn;
        const Plan = I.Plan;
        const PositionedAsciiGlyph = I.PositionedAsciiGlyph;
        const Preferences = I.Preferences;
        const Span = I.Span;
        const State = I.State;
        const TextMetricsProvider = I.TextMetricsProvider;
        const addPlan = I.addPlan;
        const attachBlockSvgPictureWithFill = I.attachBlockSvgPictureWithFill;
        const cascade = I.cascade;
        const compute = I.compute;
        const computeScopedSubjectAffine = I.computeScopedSubjectAffine;
        const dom = I.dom;
        const fixedHeight = I.fixedHeight;
        const font_contract = I.font_contract;
        const hasBackgroundImage = I.hasBackgroundImage;
        const hasPhysicalBorder = I.hasPhysicalBorder;
        const hasTranslation = I.hasTranslation;
        const heightBound = I.heightBound;
        const hiddenVisibility = I.hiddenVisibility;
        const historyFreeHref = I.historyFreeHref;
        const intersects = I.intersects;
        const intro_card = I.intro_card;
        const intro_prose = I.intro_prose;
        const isAutoPositionInset = I.isAutoPositionInset;
        const isDescendant = I.isDescendant;
        const layout = I.layout;
        const mapFlexRow = I.mapFlexRow;
        const mapOutline = I.mapOutline;
        const marginIsAuto = I.marginIsAuto;
        const max_inline = I.max_inline;
        const metricsWithLineHeight = I.metricsWithLineHeight;
        const nonPercentMargin = I.nonPercentMargin;
        const paddingFor = I.paddingFor;
        const percentHeight = I.percentHeight;
        const percentagePaddingFor = I.percentagePaddingFor;
        const positioned = I.positioned;
        const resolveBorderEdges = I.resolveBorderEdges;
        const resolveMargin = I.resolveMargin;
        const rowPadding = I.rowPadding;
        const rowStyleBase = I.rowStyleBase;
        const sizeContainer = I.sizeContainer;
        const soleInlineGraphicChild = I.soleInlineGraphicChild;
        const stages = I.stages;
        const std = I.std;
        const stepAppendLabel = I.stepAppendLabel;
        const stepGlyphs = I.stepGlyphs;
        const stepPushLine = I.stepPushLine;
        const stickyViewportVisible = I.stickyViewportVisible;
        const stretchFor = I.stretchFor;
        const svgIntegerGeometry = I.svgIntegerGeometry;
        const svg_shapes = I.svg_shapes;
        const usedFontFeatures = I.usedFontFeatures;
        const weightFor = I.weightFor;
        const widthBound = I.widthBound;
        const zeroIntrinsicPadding = I.zeroIntrinsicPadding;
        const zeroRowMargins = I.zeroRowMargins;

        pub const OwnedContainedIntro = struct {
            const hold = error.UnsupportedContainedIntroSource;
            const max_text = 256;

            owner: u32,
            parent: u32,
            max_inline: u32,
            pad_inline_edge: u32,
            heading: Subject,
            heading_text: Text,
            heading_break: ?struct { source: u16, continuation: Text } = null,
            paragraph: Subject,
            paragraph_text: []const Text,
            code: [3]Subject,
            code_pad: layout.Insets,
            provider: TextMetricsProvider,
            inline_lanes: [2]intro_card.InlineContribution = undefined,
            code_span_tape: [7]intro_prose.Span = undefined,
            code_span_count: usize = 0,
            paragraph_links: ?[]const InlineLink = null,
            body_line: u32 = 0,
            title_line: u32 = 0,

            const Subject = struct { node: u16, computed: cascade.Computed };
            const Text = struct { node: u16, parent: u16, raw: []const u8 };
            pub const Run = struct { width: u32, face: FaceMetrics };
            const InlineLink = struct { source: u16, text: Text, href: []const u8, style: cascade.Style };
            const Pieces = struct { geometry: intro_card.Geometry, paragraph_lines: intro_prose.Para, heading_lines: [8]struct { start: usize, end: usize, width: u32 }, heading_line_count: usize };

            pub fn shape(provider: TextMetricsProvider, cs: cascade.Computed, bytes: []const u8) !Run {
                if (bytes.len == 0 or bytes.len > max_text or !usedFontFeatures(cs).isNormal() or
                    (cs.style.font_variant_ligatures orelse .normal) != .normal or (cs.style.letter_spacing orelse 0) != 0)
                    return hold;
                const request: FontRequest = .{ .text = bytes, .family = cs.style.font_family, .font_px = cs.font_px, .weight = weightFor(cs) };
                if (bytes.len == 1) {
                    const face = provider.resolve(provider.ctx, request) orelse return hold;
                    const advance = face.advance(bytes[0]);
                    if (advance == 0) return hold;
                    return .{ .width = advance, .face = face };
                }
                var slots: [max_text]PositionedAsciiGlyph = undefined;
                const special = font_contract.StockApostrophe.slots(bytes);
                const count = special orelse bytes.len;
                const position = (if (special != null) provider.position_archive_latin_prose else provider.position_ascii) orelse return hold;
                const face = position(provider.ctx, request, slots[0..count]) orelse {
                    if (special != null) return hold;
                    const measure = provider.measure_archive_regular_ligatures orelse return hold;
                    const width_only = measure(provider.ctx, request) orelse return hold;
                    if (width_only.width == 0) return hold;
                    return .{ .width = width_only.width, .face = width_only.face };
                };
                var sum: u32 = 0;
                var at: usize = 0;
                for (slots[0..count]) |slot| {
                    const apostrophe = special != null and std.mem.startsWith(u8, bytes[at..], font_contract.StockApostrophe.apostrophe);
                    if (slot.layout_advance_64 == 0 or (slot.substitute_glyph != 0) != apostrophe) return hold;
                    at += if (apostrophe) font_contract.StockApostrophe.apostrophe.len else 1;
                    sum = std.math.add(u32, sum, slot.layout_advance_64) catch return hold;
                }
                if (at != bytes.len) return hold;
                return .{ .width = sum, .face = face };
            }

            pub fn width(self: *const OwnedContainedIntro, role: intro_prose.Role, bytes: []const u8) !u32 {
                const cs = if (role == .inter_regular) self.paragraph.computed else self.code[0].computed;
                return (try shape(self.provider, cs, bytes)).width;
            }

            pub fn strut(self: *const OwnedContainedIntro, role: intro_prose.Role, line: u32) !intro_prose.Strut {
                const cs = if (role == .inter_regular) self.paragraph.computed else self.code[0].computed;
                const f = (try shape(self.provider, cs, "A")).face;
                const asc = ((f.ascent_64 + 32) / 64) * 64;
                const d = ((f.descent_64 + 32) / 64) * 64;
                if (asc + d > line) return hold;
                const above = asc + ((line - asc - d) / 128) * 64;
                return .{ .above = above, .below = line - above, .ascent = asc, .descent = d };
            }

            fn titleIntrinsic(self: *const OwnedContainedIntro) ![2]u32 {
                const raw = self.heading_text.raw;
                var maximum: u32 = 0;
                var longest: u32 = 0;
                var lines = std.mem.splitScalar(u8, raw, '\n');
                while (lines.next()) |section| {
                    maximum = @max(maximum, (try shape(self.provider, self.heading.computed, section)).width);
                    var start: usize = 0;
                    for (1..section.len + 1) |end| {
                        if (end != section.len and !intro_prose.softBoundary(section, end)) continue;
                        if (end == start) return hold;
                        longest = @max(longest, (try shape(self.provider, self.heading.computed, section[start..end])).width);
                        start = end + @intFromBool(end < section.len and section[end] == ' ');
                    }
                }
                return .{ longest, maximum };
            }

            /// Must receive actual settled content offer of the native DOM203 flex.
            /// Intrinsic measurements are live, never hydrated from Chromium.
            pub fn atWidth(self: *const OwnedContainedIntro, parent_content_inline: u32) !Pieces {
                const scope: intro_card.Scope = .{ .owner = self.owner, .parent = self.parent, .parent_content_inline = parent_content_inline, .max_inline = self.max_inline, .pad_inline_edge = self.pad_inline_edge };
                const cross = try intro_card.crossFit(scope, self.inline_lanes);
                var result: Pieces = undefined;
                result.paragraph_lines = try intro_prose.format(self, cross.children[1].width, self.body_line, self.code_pad.left * 64, self.code_pad.top * 64, (self.paragraph.computed.style.text_align orelse .start) == .center, self.code_span_tape[0..self.code_span_count]);
                const raw = self.heading_text.raw;
                result.heading_line_count = 0;
                var start: usize = 0;
                while (start < raw.len) {
                    if (result.heading_line_count == result.heading_lines.len) return hold;
                    var last: ?usize = null;
                    var w: u32 = 0;
                    const block_end = std.mem.indexOfScalarPos(u8, raw, start, '\n') orelse raw.len;
                    for (start + 1..block_end + 1) |end| {
                        if (end != block_end and !intro_prose.softBoundary(raw, end)) continue;
                        const candidate = try shape(self.provider, self.heading.computed, raw[start..end]);
                        if (candidate.width > cross.children[0].width) break;
                        last = end;
                        w = candidate.width;
                    }
                    const end = last orelse return hold;
                    result.heading_lines[result.heading_line_count] = .{ .start = start, .end = end, .width = w };
                    result.heading_line_count += 1;
                    start = end + @intFromBool(end < raw.len and (raw[end] == ' ' or raw[end] == '\n'));
                }
                result.geometry = try intro_card.bind(scope, self.inline_lanes, .{
                    .{ .source = @as(u32, self.heading.node) + 1, .parent = self.owner, .inline_used = cross.children[0].width, .block_used = @as(u32, @intCast(result.heading_line_count)) * self.title_line },
                    .{ .source = @as(u32, self.paragraph.node) + 1, .parent = self.owner, .inline_used = cross.children[1].width, .block_used = result.paragraph_lines.height },
                });
                return result;
            }

            pub fn neutral(s: cascade.Style) bool {
                return rowStyleBase(s) and (s.position orelse .static) == .static and s.clip == null and s.clip_path == null and
                    s.z_index == null and s.contain == null and s.isolation == null and s.content_visibility == null and
                    s.transform == null and s.translate == null and (s.direction orelse .ltr) == .ltr and
                    s.min_width == null and s.height == null and s.min_height == null and s.max_height == null and s.aspect_ratio == null and
                    s.box_sizing == .border_box and s.box_shadow == null and s.outline_style == null and !hasPhysicalBorder(s) and
                    !hasBackgroundImage(s) and s.animation_effect != .possible and !percentagePaddingFor(s).any() and
                    (s.mix_blend_mode orelse .normal) == .normal and (s.white_space orelse .normal) == .normal and
                    ((s.text_align orelse .start) == .start or s.text_align == .left or s.text_align == .center) and
                    (s.text_align_last orelse .auto) == .auto and s.text_box_trim == null and s.text_indent == null and
                    (s.text_transform orelse .none) == .none and (s.text_decoration_line orelse .none) == .none and
                    (s.flex_basis orelse .auto) == .auto and (s.flex_grow orelse 0) == 0 and (s.flex_shrink orelse 1) == 1 and
                    (s.align_self orelse .auto) == .auto and (s.order orelse 0) == 0 and stickyViewportVisible(s);
            }

            pub fn cap(s: cascade.Style) !u32 {
                const b = s.max_width orelse return hold;
                if (b != .px or b.px == 0 or b.px > 4096) return hold;
                return b.px * 64;
            }

            pub fn stableMargins(s: cascade.Style, signed: bool) bool {
                if (!cascade.MarginLength.isZero(s.margin_left) and !marginIsAuto(s.margin_left)) return false;
                if (!cascade.MarginLength.isZero(s.margin_right) and !marginIsAuto(s.margin_right)) return false;
                if (!signed and (!cascade.MarginLength.isZero(s.margin_top) or !cascade.MarginLength.isZero(s.margin_bottom))) return false;
                return true;
            }

            fn sourceAttrs(e: cascade.Element, code: bool) bool {
                if (!code) return e.attributes.len == 1 and dom.eq(e.attributes[0].name, "class");
                if (e.attributes.len != 2) return false;
                var found_class = false;
                var found_dir = false;
                for (e.attributes) |attr| {
                    if (dom.eq(attr.name, "class")) found_class = true else if (dom.eq(attr.name, "dir") and dom.eq(attr.value, "ltr")) found_dir = true else return false;
                }
                return found_class and found_dir;
            }

            fn subject(alloc: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, at: u16, inherited: cascade.Computed, code: bool) !Subject {
                var generated: GeneratedBoxes = .{};
                var cs = try compute(sheet, doc, indexes, at, inherited, alloc, scratch, shell, &generated, null);
                const el = indexes[at].element orelse return hold;
                if (generated.active() or generated.first_letter != null or indexes[at].attrs.hidden or !sourceAttrs(el, code) or !neutral(cs.style)) return hold;
                if (code and cs.style.color == null) cs.style.color = inherited.style.color orelse return hold;
                return .{ .node = at, .computed = cs };
            }

            pub fn sourceText(doc: dom.Document, at: usize, parent: u16) !Text {
                if (at >= doc.nodes.len) return hold;
                const node = doc.nodes[at];
                if (node.parent != parent or node.kind != .text or node.value.len == 0 or node.value.len > max_text) return hold;
                if (!intro_prose.completeSourceSpan(.inter_regular, node.value)) return hold;
                return .{ .node = @intCast(at), .parent = parent, .raw = node.value };
            }

            fn codeText(doc: dom.Document, at: usize, parent: u16) !Text {
                const node = doc.nodes[at];
                if (node.parent != parent or node.kind != .text or node.value.len > max_text or
                    !intro_prose.completeSourceSpan(.mono_regular, node.value)) return hold;
                return .{ .node = @intCast(at), .parent = parent, .raw = node.value };
            }
            fn introHeld(source: u16, step: u16) error{UnsupportedContainedIntroSource} {
                archive_trace("Contained intro shape held source={d} gate={d}\n", .{ source, step });
                return hold;
            }
            fn fourthProofHeld(gate: usize) error{UnsupportedContainedIntroSource} {
                archive_trace("Mixed authored intro hold gate={d}\n", .{gate});
                return hold;
            }
            pub noinline fn stage(owned: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, source: u16, parent: u16, cs: cascade.Computed, provider: TextMetricsProvider) !*OwnedContainedIntro {
                const host = cs.style;
                const el = indexes[source].element orelse return introHeld(source, 3);
                if (!sourceAttrs(el, false) or doc.nodes[source].parent != parent or !dom.eq(el.tag, "div") or !neutral(host) or
                    host.display != .flex or host.width != null or (host.flex_direction orelse .row) != .column or
                    (host.flex_wrap orelse .nowrap) != .nowrap or host.justify_content != .center or host.align_items != .center or
                    (host.row_gap orelse 0) != 0 or host.flexGridColumnGap() != 0 or !zeroRowMargins(host) or
                    host.background_color != null or host.hasCornerPaint()) return introHeld(source, 8);
                const pad = try rowPadding(host);
                if (pad.top != 0 or pad.bottom != 0 or pad.left != pad.right) return introHeld(source, 10);
                var roster: [2]u16 = undefined;
                var n: usize = 0;
                for (doc.nodes[@as(usize, source) + 1 ..], @as(usize, source) + 1..) |child, i| {
                    if (!isDescendant(doc, i, source)) break;
                    if (child.parent != source) continue;
                    if (child.kind != .element or n == roster.len) return introHeld(source, 16);
                    roster[n] = @intCast(i);
                    n += 1;
                }
                if (n != 2 or !dom.eq(doc.nodes[roster[0]].value, "h2") or !dom.eq(doc.nodes[roster[1]].value, "p")) return introHeld(source, 20);
                const h = try subject(owned, scratch, doc, indexes, sheet, shell, roster[0], cs, false);
                const p = try subject(owned, scratch, doc, indexes, sheet, shell, roster[1], cs, false);
                var htext = try sourceText(doc, @as(usize, roster[0]) + 1, roster[0]);
                var hnext = @as(usize, htext.node) + 1;
                var suffix: ?struct { source: u16, continuation: Text } = null;
                if (hnext != p.node) {
                    if (hnext + 2 >= doc.nodes.len or doc.nodes[hnext].parent != h.node or
                        doc.nodes[hnext].kind != .element or !dom.eq(doc.nodes[hnext].value, "br") or
                        !sourceAttrs(indexes[hnext].element orelse return hold, false)) return fourthProofHeld(29);
                    const authored_break = subject(owned, scratch, doc, indexes, sheet, shell, @intCast(hnext), h.computed, false) catch |err| {
                        archive_trace("Mixed actual BR node={d} role hold {s}\n", .{ hnext, @errorName(err) });
                        return err;
                    };
                    // A responsive hidden BR must not be treated as a forced line
                    // just because it was present in the HTML syntax.
                    if ((authored_break.computed.style.display orelse .inline_box) != .inline_box) return fourthProofHeld(33);
                    const after_break = try sourceText(doc, hnext + 1, h.node);
                    const left = std.mem.trimEnd(u8, htext.raw, " ");
                    const right = std.mem.trimStart(u8, after_break.raw, " ");
                    if (left.len == 0 or right.len == 0 or right.len + left.len + 1 > max_text) return fourthProofHeld(37);
                    const tape = try owned.alloc(u8, left.len + 1 + right.len);
                    @memcpy(tape[0..left.len], left);
                    tape[left.len] = '\n';
                    @memcpy(tape[left.len + 1 ..], right);
                    htext.raw = tape;
                    suffix = .{ .source = @intCast(hnext), .continuation = after_break };
                    hnext += 2;
                }
                if (hnext != p.node or h.computed.style.width == null or h.computed.style.width.? != .percent or h.computed.style.width.?.percent != 100 or
                    p.computed.style.width != null or !stableMargins(h.computed.style, true) or !stableMargins(p.computed.style, false) or
                    !zeroIntrinsicPadding(h.computed.style) or !zeroIntrinsicPadding(p.computed.style) or
                    h.computed.style.hasCornerPaint() or p.computed.style.hasCornerPaint() or
                    h.computed.style.background_color != null or p.computed.style.background_color != null or
                    h.computed.style.color == null or p.computed.style.color == null or
                    weightFor(h.computed) != 600 or weightFor(p.computed) != 400 or
                    !normalBlockStyle(h.computed.style) or !normalBlockStyle(p.computed.style)) return introHeld(source, 31);
                const after = try resolveMargin(h.computed.style.margin_bottom, 0, null);
                const before = try resolveMargin(h.computed.style.margin_top, 0, null);
                if (after < 0 or after > 512 or before < -512 or before > 0) return introHeld(source, 34);
                const stage_out = try owned.create(OwnedContainedIntro);
                stage_out.* = .{ .owner = @as(u32, source) + 1, .parent = @as(u32, parent) + 1, .max_inline = try cap(host), .pad_inline_edge = pad.left * 64, .heading = h, .heading_text = htext, .heading_break = if (suffix) |v| .{ .source = v.source, .continuation = v.continuation } else null, .paragraph = p, .paragraph_text = undefined, .code = undefined, .code_pad = .{}, .provider = provider };
                const texts = try owned.alloc(Text, 16);
                const combined = try owned.alloc(u8, max_text);
                var slot: usize = 0;
                var total: usize = 0;
                var start: usize = 0;
                var codes: usize = 0;
                var links: usize = 0;
                var linked: [3]InlineLink = undefined;
                var t: usize = 0;
                var at: usize = @as(usize, p.node) + 1;
                while (at < doc.nodes.len and isDescendant(doc, at, p.node)) : (at += 1) {
                    const q = doc.nodes[at];
                    if (q.parent != p.node or t == texts.len) return introHeld(source, 47);
                    switch (q.kind) {
                        .text => {
                            const plain = try sourceText(doc, at, p.node);
                            if (plain.raw.len > combined.len - total) return introHeld(source, 51);
                            @memcpy(combined[total..][0..plain.raw.len], plain.raw);
                            total += plain.raw.len;
                            texts[t] = plain;
                            t += 1;
                        },
                        .element => {
                            if (dom.eq(q.value, "a")) {
                                if (codes != 0 or links == linked.len or at + 1 >= doc.nodes.len or t == texts.len) return fourthProofHeld(83);
                                const anchor: u16 = @intCast(at);
                                const link = inlineLink(owned, scratch, doc, indexes, sheet, shell, anchor, p.computed) catch |err| {
                                    archive_trace("Actual mixed paragraph anchor={d} held {s}\n", .{ anchor, @errorName(err) });
                                    return err;
                                };
                                if (link.text.raw.len > combined.len - total) return fourthProofHeld(86);
                                @memcpy(combined[total..][0..link.text.raw.len], link.text.raw);
                                total += link.text.raw.len;
                                linked[links] = link;
                                links += 1;
                                texts[t] = link.text;
                                t += 1;
                                at += 1;
                                continue;
                            }
                            if (!dom.eq(q.value, "code") or links != 0 or codes == 3 or total == start or combined[total - 1] != ' ') return fourthProofHeld(96);
                            const code = try subject(owned, scratch, doc, indexes, sheet, shell, @intCast(at), p.computed, true);
                            const st = code.computed.style;
                            const cp = try rowPadding(st);
                            if ((st.display orelse .inline_box) != .inline_box or !zeroRowMargins(st) or st.width != null or st.max_width != null or
                                st.background_color == null or st.background_color.?.a == 0 or !st.hasCornerPaint() or
                                (st.vertical_align orelse .baseline) != .baseline or code.computed.font_px != p.computed.font_px or
                                weightFor(code.computed) != 400 or cp.left != cp.right or cp.top != cp.bottom) return introHeld(source, 65);
                            if (codes == 0) stage_out.code_pad = cp else if (!std.meta.eql(cp, stage_out.code_pad) or
                                !std.meta.eql(st.font_family, stage_out.code[0].computed.style.font_family) or
                                !std.meta.eql(st.line_height, stage_out.code[0].computed.style.line_height)) return introHeld(source, 68);
                            at += 1;
                            if (at >= doc.nodes.len or t == texts.len) return introHeld(source, 70);
                            const text = try codeText(doc, at, code.node);
                            stage_out.code_span_tape[slot] = .{ .role = .inter_regular, .text = combined[start..total] };
                            stage_out.code_span_tape[slot + 1] = .{ .role = .mono_regular, .text = text.raw };
                            stage_out.code[codes] = code;
                            texts[t] = text;
                            t += 1;
                            slot += 2;
                            codes += 1;
                            start = total;
                        },
                    }
                }
                // Spaces separated by a live inline code atom are not adjacent.
                // The full source tape (including the code) is validated by the
                // metrics fitter, never the inter-only backing buffer.
                if (start == total or combined[0] == ' ' or combined[total - 1] == ' ') return introHeld(source, 84);
                stage_out.code_span_tape[slot] = .{ .role = .inter_regular, .text = combined[start..total] };
                stage_out.code_span_count = slot + 1;
                stage_out.paragraph_text = texts[0..t];
                if (links != 0) stage_out.paragraph_links = try owned.dupe(InlineLink, linked[0..links]);
                const body_face = (try shape(provider, p.computed, "A")).face;
                const title_face = (try shape(provider, h.computed, "A")).face;
                if (body_face.face_id == title_face.face_id) return introHeld(source, 90);
                stage_out.body_line = (try metricsWithLineHeight(p.computed, body_face)).advanceY();
                stage_out.title_line = (try metricsWithLineHeight(h.computed, title_face)).advanceY();
                if (codes != 0) {
                    const code_face = (try shape(provider, stage_out.code[0].computed, "A")).face;
                    if (body_face.face_id == code_face.face_id or title_face.face_id == code_face.face_id or
                        (try metricsWithLineHeight(stage_out.code[0].computed, code_face)).advanceY() != stage_out.body_line) return introHeld(source, 96);
                }
                const h_i = try stage_out.titleIntrinsic();
                const p_i = try intro_prose.intrinsic(stage_out, stage_out.code_span_tape[0..stage_out.code_span_count], stage_out.code_pad.left * 64);
                stage_out.inline_lanes = .{
                    .{ .source = @as(u32, h.node) + 1, .parent = stage_out.owner, .min_content = h_i[0], .max_content = h_i[1], .max_inline = try cap(h.computed.style), .fill = true, .before = before * 64, .after = @as(u32, @intCast(after)) * 64 },
                    .{ .source = @as(u32, p.node) + 1, .parent = stage_out.owner, .min_content = p_i[0], .max_content = p_i[1], .max_inline = try cap(p.computed.style), .fill = false, .before = 0, .after = 0 },
                };
                return stage_out;
            }

            fn inlineLink(owned: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, anchor: u16, origin: cascade.Computed) !InlineLink {
                const node = indexes[anchor].element orelse return fourthProofHeld(149);
                var href: ?[]const u8 = null;
                for (node.attributes) |att| {
                    if (dom.eq(att.name, "href")) {
                        if (href != null or att.value.len <= 8 or !std.mem.startsWith(u8, att.value, "https://") or
                            !historyFreeHref(att.value)) return fourthProofHeld(154);
                        href = att.value;
                    } else if (dom.eq(att.name, "target")) {
                        if (!dom.eq(att.value, "_blank")) return fourthProofHeld(157);
                    } else if (dom.eq(att.name, "rel")) {
                        if (!dom.eq(att.value, "noopener")) return fourthProofHeld(159);
                    } else if (!dom.eq(att.name, "class")) return fourthProofHeld(160);
                }
                var generated: GeneratedBoxes = .{};
                const cs = try compute(sheet, doc, indexes, anchor, origin, owned, scratch, shell, &generated, null);
                const raw = cs.style;
                if (generated.active() or generated.first_letter != null or indexes[anchor].attrs.hidden or
                    (raw.display orelse .inline_box) != .inline_box or !zeroIntrinsicPadding(raw) or !zeroRowMargins(raw) or
                    raw.width != null or raw.hasCornerPaint() or raw.background_color != null or raw.color == null or
                    !try sameInlineLinkMetrics(origin, cs)) return fourthProofHeld(168);
                const edges = if (raw.borders) |computed| resolveBorderEdges(computed, raw.color.?) else BorderEdges{};
                if (edges.top.width != 0 or edges.right.width != 0 or edges.left.width != 0) return fourthProofHeld(171);
                if (edges.bottom.width != 0) {
                    if (edges.bottom.color) |ink| {
                        if (ink.a != 0) return fourthProofHeld(171);
                    } else if ((raw.borders orelse return hold).get(.bottom).color != .transparent) return fourthProofHeld(171);
                }
                var neutral_style = raw;
                neutral_style.borders = null;
                if (!neutral(neutral_style)) return fourthProofHeld(174);
                const text = try sourceText(doc, @as(usize, anchor) + 1, anchor);
                if (@as(usize, text.node) + 1 < doc.nodes.len and isDescendant(doc, @as(usize, text.node) + 1, anchor)) return fourthProofHeld(176);
                return .{ .source = anchor, .text = text, .href = href orelse return hold, .style = raw };
            }

            fn sameInlineLinkMetrics(origin: cascade.Computed, link: cascade.Computed) !bool {
                if (origin.font_px != link.font_px or weightFor(origin) != weightFor(link) or
                    !std.meta.eql(origin.style.font_family, link.style.font_family) or
                    !std.meta.eql(origin.style.line_height, link.style.line_height) or
                    origin.style.letter_spacing != link.style.letter_spacing or
                    !std.meta.eql(usedFontFeatures(origin), usedFontFeatures(link)) or origin.style.font_variant_ligatures != link.style.font_variant_ligatures)
                    return false;
                return true;
            }

            const LocalCard = struct {
                owner: u32,
                parent: u32,
                heading_source: u16,
                heading_text_source: u16,
                paragraph_source: u16,
                source_children: [3]u16,
                offer: layout.ContainedColumnOffer,
                pieces: Pieces,
            };

            /// The roster remains fully visible to subsequent traversal. This early
            /// native inline calculation has no block-axis sibling contribution,
            /// actual global y, viewport clip or paint authority.
            pub noinline fn bindLocal(self: *const OwnedContainedIntro, doc: dom.Document, plans: []const Plan, parent_slot: usize, body_source: usize, body_flow: BodyFlow) !LocalCard {
                const guard = error.UnsupportedContainedIntroPlacement;
                if (parent_slot >= plans.len or self.parent != plans[parent_slot].id) return guard;
                const owner_source: u16 = @intCast(self.owner - 1);
                const parent_source: u16 = @intCast(self.parent - 1);
                if (doc.nodes[owner_source].parent != parent_source or doc.nodes[self.heading.node].parent != owner_source or
                    doc.nodes[self.heading_text.node].parent != self.heading.node or doc.nodes[self.paragraph.node].parent != owner_source)
                    return guard;
                var children: [3]u16 = undefined;
                var seen: usize = 0;
                for (doc.nodes[@as(usize, parent_source) + 1 ..], @as(usize, parent_source) + 1..) |child, i| {
                    if (!isDescendant(doc, i, parent_source)) break;
                    if (child.parent != parent_source) continue;
                    if (child.kind != .element or !dom.eq(child.value, "div") or seen == children.len) return guard;
                    children[seen] = @intCast(i);
                    seen += 1;
                }
                if (seen != children.len or children[0] != owner_source) return guard;

                // Start at actual DOM203 plan and follow actual principal flow parents
                // instead of replacing the ancestry by full-viewport offers.
                var reverse: [12]usize = undefined;
                var n: usize = 0;
                var at = parent_slot;
                while (true) {
                    if (n == reverse.len) return guard;
                    reverse[n] = at;
                    n += 1;
                    const plan = plans[at];
                    if (plan.id == 0 or plan.id > doc.nodes.len) return guard;
                    const dom_parent = doc.nodes[plan.id - 1].parent orelse return guard;
                    if (plan.flow_parent) |next| {
                        if (next >= at or plans[next].id != @as(u32, dom_parent) + 1) return guard;
                        at = next;
                    } else {
                        if (dom_parent != body_source) return guard;
                        break;
                    }
                }
                const owner_slot = plans[parent_slot].flow_parent orelse return guard;
                const containment = plans[owner_slot].owned_contained_column orelse return guard;
                if (containment.source_child != parent_source or plans[parent_slot].owned_contained_member != plans[owner_slot].id)
                    return guard;
                var chain: [12]layout.Block = undefined;
                for (0..n) |i| {
                    const plan = plans[reverse[n - i - 1]];
                    const s = plan.style;
                    if (plan.block or plan.generated or plan.anonymous_body or plan.flex_item or plan.grid_template != null or
                        plan.grid_item != null or plan.columns != null or plan.navigation_href != null or plan.svg_picture != null or
                        plan.admitted_flex_owner != null or (s.position orelse .static) != .static or !stickyViewportVisible(s) or
                        (s.direction orelse .ltr) != .ltr or (s.float orelse .none) != .none or (s.clear orelse .none) != .none or
                        s.aspect_ratio != null or hasTranslation(s) or s.transform != null or s.translate != null or s.hasColumns() or
                        s.hasCornerPaint() or s.content_visibility != null or sizeContainer(s) or stretchFor(s).any() or
                        (!cascade.MarginLength.isZero(s.margin_left) and !marginIsAuto(s.margin_left) and s.margin_left.? != .px) or
                        (!cascade.MarginLength.isZero(s.margin_right) and !marginIsAuto(s.margin_right) and s.margin_right.? != .px) or
                        (s.width != null and s.width.? != .px and s.width.? != .percent) or percentagePaddingFor(s).any() or
                        (i + 2 < n and (s.display orelse .block) != .block) or
                        (i + 2 < n and (plan.paint_containment or plan.owned_contained_column != null or plan.owned_contained_member != null)))
                        return guard;
                    chain[i] = .{
                        .id = plan.id,
                        .text = "",
                        .flow_parent = if (i == 0) null else i - 1,
                        .content_width = if (s.width != null and s.width.? == .px) s.width.?.px else null,
                        .relative_width = if (s.width != null and s.width.? == .percent) s.width.?.percent else null,
                        .min_width = try widthBound(s.min_width),
                        .max_width = try widthBound(s.max_width),
                        .content_height = fixedHeight(s.height),
                        .relative_height = percentHeight(s.height),
                        .min_height = heightBound(s.min_height),
                        .max_height = heightBound(s.max_height),
                        .padding = paddingFor(s, 0) orelse .{},
                        .margin = .{ .left = nonPercentMargin(s.margin_left), .right = nonPercentMargin(s.margin_right) },
                        .auto_margin = .{ .left = marginIsAuto(s.margin_left), .right = marginIsAuto(s.margin_right) },
                        .box_sizing = if (s.box_sizing == .border_box) .border_box else .content_box,
                        .border_width = s.border_width orelse 0,
                        .border_edges = if (plan.border_edges) |edges| edges.widths() else null,
                        .flow_root = plan.flow_root,
                        .clip_contained_child_overflow = plan.paint_containment,
                        .flex_row = plan.flex_row,
                        .owned_contained_parent = plan.owned_contained_member,
                        .owned_contained_child = if (plan.owned_contained_column) |c| @as(u32, c.source_child) + 1 else null,
                    };
                }
                const offer = try layout.measureContainedColumnOffer(body_flow.width, chain[0..n]);
                if (offer.source != self.parent or offer.containing_source != plans[owner_slot].id) return guard;
                const pieces = try self.atWidth(offer.content_inline_64);
                if (pieces.heading_line_count == 0 or pieces.paragraph_lines.count == 0 or
                    pieces.geometry.contents[0].y != self.inline_lanes[0].before) return guard;
                return .{ .owner = self.owner, .parent = self.parent, .heading_source = self.heading.node, .heading_text_source = self.heading_text.node, .paragraph_source = self.paragraph.node, .source_children = children, .offer = offer, .pieces = pieces };
            }

            fn normalBlockStyle(s: cascade.Style) bool {
                return (s.display orelse .block) == .block;
            }
        };

        pub const OwnedContainedSiblings = struct {
            const hold = error.UnsupportedContainedSiblingSource;
            const max_rows = 32;

            const Tail = struct {
                source: u16,
                paragraph: OwnedContainedIntro.Subject,
                text: OwnedContainedIntro.Text,
                width: u32,
                prose_width: u32,
                block: u32,
                endings: [8]u16 = @splat(0),
                line_widths: [8]u32 = @splat(0),
                count: usize = 0,
                action: ?*const TailAction = null,
            };

            const TailVectorPath = struct {
                source: u16,
                d: []const u8,
                color: cascade.Color,
                opacity: f64,
                rule: svg_shapes.Rule,
                computed: cascade.Style,
            };
            const TailVector = struct {
                owner: u16,
                viewport: [2]u32,
                view_box: svg_shapes.Band,
                clips_to_viewport: bool,
                clip: ?struct { source: u16, rect: u16, bounds: svg_shapes.Band } = null,
                paths: []const TailVectorPath,
            };
            const TailAction = struct {
                carrier: u16,
                anchor: u16,
                label: OwnedContainedIntro.Text,
                href: []const u8,
                used: @import("contained_tail_cta.zig").Used,
                icons: [2]TailVector,
                style: cascade.Style,
            };
            const Row = struct {
                source: u16,
                geometry: @import("preformatted_row.zig").Row,
                has_terminal_break: bool,
            };
            const Editor = struct {
                child: u16,
                content_layout: u16,
                editor: u16,
                preview: u16,
                header: u16,
                filename: OwnedContainedIntro.Text,
                code: u16,
                rows: []const Row,
                code_block: u32,
                editor_border_block: u32,
                editor_outer_block: i32,
                editor_min_upper: ?u32,
                editor_min_exact: ?@import("contained_preview.zig").OwnedEditorMinimum = null,
                demo_before: i32,
                demo_after: i32,
                demo_max_inline: u32,
                authored_outer_inline: layout.ContainedCenteredInline,
                row: layout.FlexRow,
            };

            fn hasClass(el: cascade.Element, name: []const u8) bool {
                for (el.classes) |cl| if (std.mem.eql(u8, cl, name)) return true;
                return false;
            }

            fn syntaxClass(el: cascade.Element) bool {
                return el.classes.len == 1 and std.mem.startsWith(u8, el.classes[0], "sp-syntax-");
            }

            pub fn scanChild(doc: dom.Document, parent: u16, want: []const u8) !u16 {
                return @intCast(soleInlineGraphicChild(doc, parent, want) orelse return hold);
            }

            fn two(doc: dom.Document, parent: u16) ![2]u16 {
                var out: [2]u16 = undefined;
                var count: usize = 0;
                for (doc.nodes[@as(usize, parent) + 1 ..], @as(usize, parent) + 1..) |n, i| {
                    if (!isDescendant(doc, i, parent)) break;
                    if (n.parent != parent) continue;
                    if (n.kind != .element or !dom.eq(n.value, "div") or count == out.len) return hold;
                    out[count] = @intCast(i);
                    count += 1;
                }
                if (count != out.len) return hold;
                return out;
            }

            pub fn authoredStrut(cs: cascade.Computed) !u32 {
                const line_height = cs.style.line_height orelse return hold;
                const px = switch (line_height) {
                    .normal => return hold,
                    .number => |f| @floor(cs.font_px * 64) * f / 64,
                    .px => |v| v,
                };
                const used = @floor(px * 64);
                if (!std.math.isFinite(used) or used < 1 or used > 8192) return hold;
                return @intFromFloat(used);
            }

            pub fn naturalShape(owned: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, at: u16, inherited: cascade.Computed) !cascade.Computed {
                var generated: GeneratedBoxes = .{};
                const cs = computeScopedSubjectAffine(sheet, doc, indexes, at, inherited, owned, scratch, shell, &generated, null, .ordinary, null, false, .{ .inspect_archive_sparse_ring = true }) catch |err| {
                    const e = indexes[at].element;
                    archive_trace("Preview subject held native node={d} tag={s} sourceClass={s} err={s}\n", .{
                        at, doc.nodes[at].value, if (e != null and e.?.classes.len > 0) e.?.classes[0] else "", @errorName(err),
                    });
                    return err;
                };
                if (generated.active() or generated.first_letter != null or indexes[at].attrs.hidden) return hold;
                return cs;
            }

            fn unchangedTextAxis(s: cascade.Style) bool {
                return !hasTranslation(s) and !hiddenVisibility(s) and s.transform == null and s.translate == null and
                    (s.position orelse .static) == .static and s.contain == null and s.isolation == null and s.content_visibility == null and
                    !s.hasColumns() and !sizeContainer(s) and !hasPhysicalBorder(s) and
                    (s.float orelse .none) == .none and (s.clear orelse .none) == .none and !stretchFor(s).any() and
                    s.text_indent == null and s.text_box_trim == null and (s.direction orelse .ltr) == .ltr and
                    (s.vertical_align orelse .baseline) == .baseline and (s.opacity orelse 1) == 1 and
                    (s.text_transform orelse .none) == .none and (s.letter_spacing orelse 0) == 0 and
                    (s.font_variant_ligatures orelse .normal) == .normal and s.animation_effect != .possible;
            }

            fn tailHeld(gate: usize) error{UnsupportedContainedSiblingSource} {
                archive_trace("Actual tail structural guard {d}\n", .{gate});
                return hold;
            }
            pub noinline fn tail(owned: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, parent: u16, source: u16, inherited: cascade.Computed, provider: TextMetricsProvider, offered: u32) !Tail {
                if (doc.nodes[source].parent != parent) return tailHeld(2);
                const outer = try OwnedContainedIntro.subject(owned, scratch, doc, indexes, sheet, shell, source, inherited, false);
                const s = outer.computed.style;
                if (s.display != .flex or (s.flex_direction orelse .row) != .column or
                    (s.flex_wrap orelse .nowrap) != .nowrap or s.align_items != .center or s.justify_content != .center or
                    (s.row_gap orelse 0) != 0 or s.flexGridColumnGap() != 0 or s.width != null or !zeroRowMargins(s) or
                    s.background_color != null or s.hasCornerPaint()) return tailHeld(8);
                const pad = try rowPadding(s);
                if (pad.top != 0 or pad.bottom != 0 or pad.left != pad.right) return tailHeld(10);
                const node: u16 = source + 1;
                if (node >= doc.nodes.len or doc.nodes[node].parent != source or
                    doc.nodes[node].kind != .element or !dom.eq(doc.nodes[node].value, "p")) return tailHeld(13);
                const paragraph = try OwnedContainedIntro.subject(owned, scratch, doc, indexes, sheet, shell, node, outer.computed, false);
                const text_at = @as(usize, node) + 1;
                if (text_at >= doc.nodes.len or doc.nodes[text_at].parent != node or doc.nodes[text_at].kind != .text or
                    (text_at + 1 < doc.nodes.len and isDescendant(doc, text_at + 1, node))) return tailHeld(17);
                const raw = doc.nodes[text_at].value;
                const t = OwnedContainedIntro.sourceText(doc, text_at, node) catch special: {
                    if (raw.len == 0 or raw.len > OwnedContainedIntro.max_text or font_contract.StockApostrophe.slots(raw) == null) return tailHeld(20);
                    break :special OwnedContainedIntro.Text{ .node = @intCast(text_at), .parent = node, .raw = raw };
                };
                const has_action = text_at + 1 < doc.nodes.len and isDescendant(doc, text_at + 1, source);
                if (has_action and (doc.nodes[text_at + 1].parent != source or !dom.eq(doc.nodes[text_at + 1].value, "div"))) return tailHeld(24);
                const style = paragraph.computed.style;
                if (!OwnedContainedIntro.normalBlockStyle(style) or style.width != null or !OwnedContainedIntro.stableMargins(style, false) or
                    !zeroIntrinsicPadding(style) or style.background_color != null or style.color == null or style.hasCornerPaint() or
                    weightFor(paragraph.computed) != 400) return tailHeld(28);
                const offer = @min(offered, try OwnedContainedIntro.cap(s));
                if (offer <= 2 * pad.left * 64) return tailHeld(30);
                const all = OwnedContainedIntro.shape(provider, paragraph.computed, t.raw) catch |err| {
                    archive_trace("Actual tail source={d} whole native prose shape held {s}\n", .{ source, @errorName(err) });
                    return err;
                };
                const used = @min(@min(offer - 2 * pad.left * 64, try OwnedContainedIntro.cap(style)), all.width);
                if (used == 0 or t.raw[0] == ' ' or t.raw[t.raw.len - 1] == ' ' or std.mem.indexOf(u8, t.raw, "  ") != null) return tailHeld(33);
                var out: Tail = .{ .source = source, .paragraph = paragraph, .text = t, .width = used + 2 * pad.left * 64, .prose_width = used, .block = 0 };
                var begin: usize = 0;
                while (begin < t.raw.len) {
                    if (out.count == out.endings.len) return tailHeld(37);
                    var last: ?usize = null;
                    var width: u32 = 0;
                    for (begin + 1..t.raw.len + 1) |end| {
                        if (end != t.raw.len and t.raw[end] != ' ') continue;
                        const run = try OwnedContainedIntro.shape(provider, paragraph.computed, t.raw[begin..end]);
                        if (run.face.face_id != all.face.face_id) return tailHeld(43);
                        if (run.width > used) break;
                        last = end;
                        width = run.width;
                    }
                    const end = last orelse return tailHeld(48);
                    begin = end + @intFromBool(end != t.raw.len);
                    out.endings[out.count] = @intCast(end);
                    out.line_widths[out.count] = width;
                    out.count += 1;
                }
                const line = (try metricsWithLineHeight(paragraph.computed, all.face)).advanceY();
                if (line != try authoredStrut(paragraph.computed)) return tailHeld(55);
                out.block = @as(u32, @intCast(out.count)) * line;
                if (has_action) {
                    archive_trace("Actual tail source={d} native prose face={d} painted-lines={d} block={d} widths={any}\n", .{
                        source, all.face.face_id, out.count, out.block, out.line_widths[0..out.count],
                    });
                    const concrete = try measureTailAction(owned, scratch, doc, indexes, sheet, shell, source, @intCast(text_at + 1), outer.computed, provider, out);
                    out.block = @intCast(concrete.used.block);
                    out.action = concrete;
                }
                return out;
            }

            pub fn tailSvgAttribute(doc: dom.Document, indexes: []const NodeInfo, source: u16, name: []const u8) ?[]const u8 {
                _ = doc;
                const el = indexes[source].element orelse return null;
                var value: ?[]const u8 = null;
                for (el.attributes) |attr| if (dom.eq(attr.name, name)) {
                    if (value != null) return null;
                    value = attr.value;
                };
                return value;
            }

            fn measureTailVector(owned: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, source: u16, computed: cascade.Computed, clipped: bool) !TailVector {
                const element = indexes[source].element orelse return tailHeld(77);
                const viewport = try exactPreviewSvgSize(element, computed.style);
                const view = try svg_shapes.viewBox(tailSvgAttribute(doc, indexes, source, "viewBox") orelse return tailHeld(79));
                // Embedded, non-document-root SVG has a hidden UA viewport
                // unless the source computed style overrides that default.
                const ancestor = doc.nodes[source].parent orelse return hold;
                if (!dom.eq(doc.nodes[ancestor].value, "a")) return hold;
                const clips = (computed.style.overflow_x orelse .hidden) == .hidden and
                    (computed.style.overflow_y orelse .hidden) == .hidden and
                    tailSvgAttribute(doc, indexes, source, "overflow") == null;
                var out: TailVector = .{ .owner = source, .viewport = viewport, .view_box = view, .clips_to_viewport = clips, .paths = undefined };
                var inherited = computed;
                var raw_paths: [8]u16 = undefined;
                var paths_count: usize = 0;
                if (clipped) {
                    const host_children = try exactChildren(doc, source, &.{ "g", "defs" });
                    const group = host_children[0];
                    const defs = host_children[1];
                    const clip = try scanChild(doc, defs, "clipPath");
                    const rect = try scanChild(doc, clip, "rect");
                    const local = tailSvgAttribute(doc, indexes, group, "clip-path") orelse return tailHeld(90);
                    const id = tailSvgAttribute(doc, indexes, clip, "id") orelse return tailHeld(91);
                    if (id.len == 0 or id.len > 64 or local.len != id.len + 6 or
                        !std.mem.startsWith(u8, local, "url(#") or !std.mem.endsWith(u8, local, ")") or
                        !std.mem.eql(u8, local[5 .. local.len - 1], id) or
                        tailSvgAttribute(doc, indexes, clip, "clipPathUnits") != null)
                        return tailHeld(96);
                    for (id) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_' or c == '-')) return tailHeld(97);
                    for (indexes, 0..) |entry, node| {
                        if (node == clip) continue;
                        if (entry.element) |e| for (e.attributes) |attr| {
                            if (dom.eq(attr.name, "id") and std.mem.eql(u8, attr.value, id)) return tailHeld(101);
                        };
                    }
                    const rect_attrs = (indexes[rect].element orelse return tailHeld(104)).attributes;
                    for (rect_attrs) |attr| {
                        if (!dom.eq(attr.name, "width") and !dom.eq(attr.name, "height") and !dom.eq(attr.name, "fill")) return tailHeld(106);
                    }
                    if (view.x != 0 or view.y != 0 or @as(f64, @floatFromInt((try svgIntegerGeometry(rect_attrs, "width")) orelse return tailHeld(108))) != view.width or
                        @as(f64, @floatFromInt((try svgIntegerGeometry(rect_attrs, "height")) orelse return tailHeld(109))) != view.height)
                        return tailHeld(110);
                    const def_style = try naturalShape(owned, scratch, doc, indexes, sheet, shell, defs, computed);
                    const clip_style = try naturalShape(owned, scratch, doc, indexes, sheet, shell, clip, def_style);
                    const rect_style = try naturalShape(owned, scratch, doc, indexes, sheet, shell, rect, clip_style);
                    if (!previewConfinedInk(def_style.style) or !previewConfinedInk(clip_style.style) or
                        !previewConfinedInk(rect_style.style) or rect_style.style.width != null or rect_style.style.height != null)
                        return tailHeld(116);
                    inherited = try naturalShape(owned, scratch, doc, indexes, sheet, shell, group, computed);
                    if (!previewConfinedInk(inherited.style)) return tailHeld(118);
                    for (doc.nodes[@as(usize, group) + 1 ..], @as(usize, group) + 1..) |part, at| {
                        if (!isDescendant(doc, at, group)) break;
                        if (part.parent != group or part.kind != .element or !dom.eq(part.value, "path") or
                            paths_count == raw_paths.len) return hold;
                        raw_paths[paths_count] = @intCast(at);
                        paths_count += 1;
                    }
                    if (paths_count == 0) return hold;
                    out.clip = .{ .source = clip, .rect = rect, .bounds = view };
                } else {
                    raw_paths[0..2].* = try exactChildren(doc, source, &.{ "path", "path" });
                    paths_count = 2;
                }
                const stage = try owned.alloc(TailVectorPath, paths_count);
                for (raw_paths[0..paths_count], stage) |at, *record| {
                    var path_generated: GeneratedBoxes = .{};
                    const style = try computeScopedSubjectAffine(sheet, doc, indexes, at, inherited, owned, scratch, shell, &path_generated, null, .ordinary, null, false, .{ .inspect_archive_local_translation = !clipped });
                    if (path_generated.active() or path_generated.first_letter != null or indexes[at].attrs.hidden) return hold;
                    const d = tailSvgAttribute(doc, indexes, at, "d") orelse return tailHeld(126);
                    try svg_shapes.validatePath(d);
                    const path_attrs = (indexes[at].element orelse return tailHeld(128)).attributes;
                    for (path_attrs) |attr| {
                        if (!dom.eq(attr.name, "class") and !dom.eq(attr.name, "d") and !dom.eq(attr.name, "fill") and
                            !dom.eq(attr.name, "fill-rule") and !dom.eq(attr.name, "clip-rule")) return tailHeld(131);
                    }
                    if (style.style.clip_path != null or style.style.stroke_width != null or style.style.stroke != null or
                        (style.style.filter orelse .none) != .none or style.style.backdrop_filter != null or
                        style.style.animation_effect == .possible or (clipped and hasTranslation(style.style)) or
                        !dom.eq(tailSvgAttribute(doc, indexes, at, "fill") orelse return tailHeld(136), "currentColor"))
                        return tailHeld(137);
                    if (style.style.fill) |fill| if (fill != .current_color) return tailHeld(138);
                    const rule: svg_shapes.Rule = if (tailSvgAttribute(doc, indexes, at, "fill-rule")) |arg|
                        if (dom.eq(arg, "evenodd")) .evenodd else if (dom.eq(arg, "nonzero")) .nonzero else return tailHeld(140)
                    else
                        .nonzero;
                    const alpha = style.style.opacity orelse 1;
                    if (!std.math.isFinite(alpha) or alpha < 0 or alpha > 1) return tailHeld(144);
                    record.* = .{ .source = at, .d = d, .rule = rule, .color = style.style.color orelse inherited.style.color orelse computed.style.color orelse return tailHeld(145), .opacity = alpha, .computed = style.style };
                }
                out.paths = stage;
                return out;
            }

            noinline fn measureTailAction(owned: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, parent: u16, carrier: u16, inherited: cascade.Computed, provider: TextMetricsProvider, tail_record: Tail) !*const TailAction {
                const children = try exactChildren(doc, parent, &.{ "p", "div" });
                if (children[0] != tail_record.paragraph.node or children[1] != carrier) return tailHeld(153);
                const shell_style = try naturalShape(owned, scratch, doc, indexes, sheet, shell, carrier, inherited);
                const css = shell_style.style;
                if (css.display != .flex or css.justify_content != .center or
                    (css.flex_direction orelse .row) != .row or (css.flex_wrap orelse .nowrap) != .nowrap or
                    css.width == null or css.width.? != .percent or css.width.?.percent != 100 or
                    !listRowNeutral(css) or !previewConfinedInk(css)) return tailHeld(159);
                const anchor = try scanChild(doc, carrier, "a");
                const link = try naturalShape(owned, scratch, doc, indexes, sheet, shell, anchor, shell_style);
                const ls = link.style;
                archive_trace("Tail action actual source={d} display={any} shadows={any} height={any} width={any} box-sizing={any} direction={any} stroke={any} weight={d}\n", .{
                    anchor, ls.display, ls.box_shadow, ls.height, ls.width, ls.box_sizing, ls.flex_direction, ls.stroke, weightFor(link),
                });
                const href = tailSvgAttribute(doc, indexes, anchor, "href") orelse return tailHeld(163);
                // Outline is tested by the existing paint resolver. Keep the actual
                // authored outline/offset in the source style for other states.
                // Only a proven zero-alpha/zero-width static outline has no ink.
                var footprint_style = ls;
                if ((try mapOutline(ls, ls.color)) == null) footprint_style.outline_style = null;
                if (href.len < 2 or href[0] != '/' or href[1] == '/' or !historyFreeHref(href) or ls.display != .inline_flex or
                    ls.align_items != .center or ls.justify_content != .center or
                    (ls.flex_direction orelse .row) != .row or (ls.flex_wrap orelse .nowrap) != .nowrap or
                    ls.width != null or ls.height != null or
                    !cascade.MarginLength.isZero(ls.margin_left) or !cascade.MarginLength.isZero(ls.margin_right) or
                    !cascade.MarginLength.isZero(ls.margin_bottom) or hasPhysicalBorder(ls) or
                    !previewConfinedInk(footprint_style) or ls.box_sizing != .border_box or weightFor(link) != 700 or
                    (ls.pointer_events orelse .auto) != .auto or !ls.hasCornerPaint()) return tailHeld(171);
                var roster: [3]u16 = undefined;
                var n: usize = 0;
                for (doc.nodes[@as(usize, anchor) + 1 ..], @as(usize, anchor) + 1..) |node, at| {
                    if (!isDescendant(doc, at, anchor)) break;
                    if (node.parent != anchor) continue;
                    if (n == roster.len) return tailHeld(177);
                    roster[n] = @intCast(at);
                    n += 1;
                }
                if (n != 3 or !dom.eq(doc.nodes[roster[0]].value, "svg") or !dom.eq(doc.nodes[roster[2]].value, "svg")) return tailHeld(181);
                const label = try OwnedContainedIntro.sourceText(doc, roster[1], anchor);
                const run = try OwnedContainedIntro.shape(provider, link, label.raw);
                const first = try naturalShape(owned, scratch, doc, indexes, sheet, shell, roster[0], link);
                const last = try naturalShape(owned, scratch, doc, indexes, sheet, shell, roster[2], link);
                const leading = try previewEdges(first.style);
                const trailing = try previewEdges(last.style);
                if (leading.left != 0 or leading.top != 0 or leading.bottom != 0 or trailing.right != 0 or trailing.top != 0 or trailing.bottom != 0 or
                    !previewConfinedInk(first.style) or !previewConfinedInk(last.style)) return tailHeld(189);
                const lead_ink = try measureTailVector(owned, scratch, doc, indexes, sheet, shell, roster[0], first, true);
                const trail_ink = try measureTailVector(owned, scratch, doc, indexes, sheet, shell, roster[2], last, false);
                const pad = try rowPadding(ls);
                const geometry = try @import("contained_tail_cta.zig").place(.{
                    .tail_source = parent,
                    .paragraph_source = children[0],
                    .carrier_source = carrier,
                    .link_source = anchor,
                    .before_svg = roster[0],
                    .label_source = roster[1],
                    .after_svg = roster[2],
                    .inline_offer = @intCast(tail_record.width),
                    .paragraph_inline = @intCast(tail_record.prose_width),
                    .paragraph_block = @intCast(tail_record.block),
                    .link_before = (try resolveMargin(ls.margin_top, 0, null)) * 64,
                    .link_padding = .{ .top = @intCast(pad.top * 64), .right = @intCast(pad.right * 64), .bottom = @intCast(pad.bottom * 64), .left = @intCast(pad.left * 64) },
                    .leading_gap = leading.right,
                    .trailing_gap = trailing.left,
                    .label_inline = @intCast(run.width),
                    .label_strut = @intCast(try authoredStrut(link)),
                    .icons = .{ .{ @intCast(lead_ink.viewport[0] * 64), @intCast(lead_ink.viewport[1] * 64) }, .{ @intCast(trail_ink.viewport[0] * 64), @intCast(trail_ink.viewport[1] * 64) } },
                });
                const out = try owned.create(TailAction);
                out.* = .{ .carrier = carrier, .anchor = anchor, .label = label, .href = href, .used = geometry, .icons = .{ lead_ink, trail_ink }, .style = ls };
                archive_trace("Actual tail action owner={d} paragraph={any} link={any} glyphs={any}/{any} native block64={d}\n", .{
                    out.anchor, geometry.paragraph, geometry.link, geometry.before, geometry.after, geometry.block,
                });
                return out;
            }

            fn previewConfinedInk(s: cascade.Style) bool {
                const shadow_neutral = if (s.box_shadow) |shadow| shadow == .none or shadow == .inset else true;
                return shadow_neutral and (s.filter orelse .none) == .none and s.backdrop_filter == null and
                    !hasTranslation(s) and s.transform == null and s.translate == null and
                    ((s.position orelse .static) == .static or (s.position == .relative and
                        s.top == null and s.right == null and s.bottom == null and s.left == null)) and
                    s.z_index == null and (s.outline_style orelse .none) == .none and
                    s.animation_effect != .possible and (s.mix_blend_mode orelse .normal) == .normal;
            }

            fn sameCodeLine(cs: cascade.Computed, code: cascade.Computed, expected: u32) !bool {
                return unchangedTextAxis(cs.style) and previewConfinedInk(cs.style) and (cs.style.white_space orelse .pre) == .pre and
                    cs.font_px == code.font_px and weightFor(cs) == weightFor(code) and
                    std.meta.eql(cs.style.font_family, code.style.font_family) and
                    (try authoredStrut(cs)) == expected and usedFontFeatures(cs).isNormal() and
                    (cs.style.height == null or cs.style.height.? == .auto);
            }

            fn codeRow(owned: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, row: u16, base: cascade.Computed, strut: u32) !Row {
                const el = indexes[row].element orelse return hold;
                if (!dom.eq(el.tag, "div") or !OwnedContainedIntro.sourceAttrs(el, false) or !hasClass(el, "cm-line")) return hold;
                const cs = try naturalShape(owned, scratch, doc, indexes, sheet, shell, row, base);
                if (!try sameCodeLine(cs, base, strut) or !zeroRowMargins(cs.style) or
                    !OwnedContainedIntro.normalBlockStyle(cs.style) or cs.style.width != null or cs.style.min_height != null or cs.style.max_height != null)
                    return hold;
                const padding = rowPadding(cs.style) catch return hold;
                const geometry = @import("preformatted_row.zig").Row.measured(
                    strut,
                    padding.left,
                    padding.right,
                    padding.top,
                    padding.bottom,
                    percentagePaddingFor(cs.style).any(),
                ) catch return hold;
                var bracket = false;
                var text = false;
                var i: usize = @as(usize, row) + 1;
                while (i < doc.nodes.len and isDescendant(doc, i, row)) : (i += 1) {
                    const q = doc.nodes[i];
                    if (q.parent != row or bracket) return hold;
                    switch (q.kind) {
                        .text => {
                            if (std.mem.indexOfAny(u8, q.value, "\r\n\t") != null) return hold;
                            text = text or dom.trim(q.value).len != 0;
                        },
                        .element => {
                            const inner = indexes[i].element orelse return hold;
                            const sub = try naturalShape(owned, scratch, doc, indexes, sheet, shell, @intCast(i), cs);
                            if ((sub.style.display orelse .inline_box) != .inline_box or !zeroIntrinsicPadding(sub.style) or !zeroRowMargins(sub.style)) return hold;
                            if (dom.eq(inner.tag, "br")) {
                                if (inner.attributes.len != 0) return hold;
                                bracket = true;
                            } else {
                                if (!dom.eq(inner.tag, "span") or !syntaxClass(inner) or !OwnedContainedIntro.sourceAttrs(inner, false) or
                                    !try sameCodeLine(sub, base, strut) or i + 1 >= doc.nodes.len)
                                    return hold;
                                const label = doc.nodes[i + 1];
                                if (label.kind != .text or label.parent != @as(u16, @intCast(i)) or
                                    std.mem.indexOfAny(u8, label.value, "\r\n\t") != null) return hold;
                                // Preserve source entities/colour owner. This counts a
                                // line, not a surrogate decoded glyph or a paint event.
                                text = text or dom.trim(label.value).len != 0;
                                i += 1;
                            }
                        },
                    }
                }
                // An authored terminal BR still owns its preformatted line
                // strut even when there is no text to paint.
                if (!text and !bracket) return hold;
                return .{ .source = row, .geometry = geometry, .has_terminal_break = bracket };
            }

            // A shaped title inside an actual editor, not a host file path or
            // arbitrary prose. Bracketed route segment labels retain all glyphs.
            fn editorFilename(doc: dom.Document, parent: u16) !OwnedContainedIntro.Text {
                const at = @as(usize, parent) + 1;
                if (at >= doc.nodes.len or doc.nodes[at].kind != .text or doc.nodes[at].parent != parent) return hold;
                const raw = doc.nodes[at].value;
                if (raw.len == 0 or raw.len > 128) return hold;
                var parts = std.mem.splitScalar(u8, raw, '/');
                while (parts.next()) |part| {
                    if (part.len == 0 or part[0] == '.' or part[part.len - 1] == '.') return hold;
                    var i: usize = 0;
                    while (i < part.len) {
                        if (std.ascii.isAlphanumeric(part[i]) or part[i] == '_' or part[i] == '-' or part[i] == '.') {
                            i += 1;
                            continue;
                        }
                        if (i != 0 or part[i] != '[') return hold;
                        const close = std.mem.indexOfScalar(u8, part, ']') orelse return hold;
                        if (close < 2) return hold;
                        for (part[1..close]) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '_') return hold;
                        i = close + 1;
                        if (i < part.len and part[i] != '.') return hold;
                    }
                }
                return .{ .node = @intCast(at), .parent = parent, .raw = raw };
            }

            pub noinline fn editor(owned: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, parent: u16, source: u16, inherited: cascade.Computed, provider: TextMetricsProvider, offer: layout.ContainedColumnOffer, owner_row: layout.FlexRow, exact_pre_fragments: bool) !Editor {
                if (doc.nodes[source].parent != parent) return hold;
                const outer = try naturalShape(owned, scratch, doc, indexes, sheet, shell, source, inherited);
                var no_cap = outer.style;
                no_cap.max_width = null;
                if (outer.style.display != .flex or (outer.style.flex_direction orelse .row) != .column or
                    (outer.style.flex_wrap orelse .nowrap) != .nowrap or !OwnedContainedColumn.fullInlineAuto(no_cap) or
                    (outer.style.position orelse .static) != .static or (outer.style.direction orelse .ltr) != .ltr or
                    !stickyViewportVisible(outer.style) or outer.style.box_sizing != .border_box or
                    !zeroIntrinsicPadding(outer.style) or hasPhysicalBorder(outer.style) or hasTranslation(outer.style) or
                    outer.style.transform != null or outer.style.translate != null or
                    (outer.style.float orelse .none) != .none or (outer.style.clear orelse .none) != .none or
                    outer.style.hasColumns() or sizeContainer(outer.style) or stretchFor(outer.style).any() or
                    (outer.style.align_self orelse .auto) != .auto or
                    !cascade.MarginLength.isZero(outer.style.margin_top) or !cascade.MarginLength.isZero(outer.style.margin_bottom))
                    return hold;
                const allowance = try OwnedContainedIntro.cap(outer.style);
                const authored_outer_inline = layout.measureContainedCenteredInline(offer, owner_row, @as(u32, source) + 1, @as(u32, parent) + 1, allowance, .{ .left = marginIsAuto(outer.style.margin_left), .right = marginIsAuto(outer.style.margin_right) }) catch return hold;
                const pad = try scanChild(doc, source, "div");
                const pad_cs = try naturalShape(owned, scratch, doc, indexes, sheet, shell, pad, outer);
                const demo = try scanChild(doc, pad, "div");
                const demo_cs = try naturalShape(owned, scratch, doc, indexes, sheet, shell, demo, pad_cs);
                const joined = try scanChild(doc, demo, "div");
                const joined_cs = try naturalShape(owned, scratch, doc, indexes, sheet, shell, joined, demo_cs);
                if (joined_cs.style.display != .flex or joined_cs.style.align_items != .center or
                    (joined_cs.style.flex_wrap orelse .nowrap) != .nowrap or
                    ((joined_cs.style.flex_direction orelse .row) != .row and (joined_cs.style.flex_direction orelse .row) != .column)) return hold;
                const pair = try two(doc, joined);
                const left = try naturalShape(owned, scratch, doc, indexes, sheet, shell, pair[0], joined_cs);
                if (left.style.display != .flex or (left.style.flex_direction orelse .row) != .column or
                    (left.style.position orelse .static) != .static or !zeroIntrinsicPadding(left.style) or hasPhysicalBorder(left.style)) return hold;
                const left_children = try two(doc, pair[0]);
                const header = try naturalShape(owned, scratch, doc, indexes, sheet, shell, left_children[0], left);
                const title_node = try scanChild(doc, left_children[0], "h3");
                const title = try naturalShape(owned, scratch, doc, indexes, sheet, shell, title_node, header);
                const filename = try editorFilename(doc, title_node);
                if (std.mem.indexOfScalar(u8, filename.raw, ' ') != null or
                    isDescendant(doc, @as(usize, filename.node) + 1, left_children[0]) or
                    !OwnedContainedIntro.normalBlockStyle(title.style) or !OwnedContainedIntro.normalBlockStyle(header.style) or
                    !previewConfinedInk(header.style) or !previewConfinedInk(title.style) or
                    !zeroIntrinsicPadding(title.style) or !zeroIntrinsicPadding(header.style) or
                    !zeroRowMargins(header.style) or !unchangedTextAxis(title.style) or left_children[1] <= filename.node) return hold;
                const face = try OwnedContainedIntro.shape(provider, title, filename.raw);
                const label = (try metricsWithLineHeight(title, face.face)).advanceY();
                if (label != try authoredStrut(title)) return hold;
                const edges = header.style.borders orelse return hold;
                for (edges.edges, 0..) |edge, i| {
                    if (i == 2) continue;
                    if (edge.width != 0) return hold;
                }
                const title_margin_top = try resolveMargin(title.style.margin_top, 0, null);
                const title_margin_bottom = try resolveMargin(title.style.margin_bottom, 0, null);
                if (title_margin_top < 0 or title_margin_bottom < 0) return hold;
                var transparent = exact_pre_fragments and editorIntrinsicCarrier(left.style, true) and
                    editorIntrinsicCarrier(header.style, false) and title.style.width == null and
                    title.style.min_width == null and title.style.max_width == null and
                    (try resolveMargin(title.style.margin_left, 0, null)) >= 0 and
                    (try resolveMargin(title.style.margin_right, 0, null)) >= 0 and
                    (left.style.overflow_x orelse .visible) == .visible and (left.style.overflow_y orelse .visible) == .visible;
                var current = left_children[1];
                var inherited_code = try naturalShape(owned, scratch, doc, indexes, sheet, shell, current, left);
                const sandpack = indexes[current].element orelse return hold;
                if (transparent) transparent = editorIntrinsicCarrier(inherited_code.style, false);
                const containment = inherited_code.style.contain orelse return hold;
                if (!hasClass(sandpack, "sandpack") or !containment.content() or !previewConfinedInk(inherited_code.style)) return hold;
                for ([_][]const u8{ "sp-wrapper", "sp-stack", "sp-code-editor" }) |want| {
                    current = try scanChild(doc, current, "div");
                    const wrap = indexes[current].element orelse return hold;
                    if (!hasClass(wrap, want)) return hold;
                    inherited_code = try naturalShape(owned, scratch, doc, indexes, sheet, shell, current, inherited_code);
                    if (!previewConfinedInk(inherited_code.style)) return hold;
                    if (transparent) transparent = editorIntrinsicCarrier(inherited_code.style, false);
                }
                current = try scanChild(doc, current, "pre");
                var pre = try naturalShape(owned, scratch, doc, indexes, sheet, shell, current, inherited_code);
                if ((pre.style.white_space orelse .pre) != .pre) return hold;
                pre.style.white_space = .pre; // UA PRE default only when no author reset.
                current = try scanChild(doc, current, "code");
                const code = try naturalShape(owned, scratch, doc, indexes, sheet, shell, current, pre);
                const code_el = indexes[current].element orelse return hold;
                if (transparent) transparent = editorIntrinsicCarrier(pre.style, false) and editorIntrinsicCarrier(code.style, false);
                const pad_code = try rowPadding(code.style);
                const strut = try authoredStrut(code);
                if (!hasClass(code_el, "sp-pre-placeholder") or !try sameCodeLine(code, code, strut) or
                    !zeroRowMargins(code.style) or percentagePaddingFor(code.style).any() or
                    pad_code.left != 0 or pad_code.right != 0 or code.style.height != null) return hold;
                const rows = try owned.alloc(Row, max_rows);
                var count: usize = 0;
                var block: u32 = (pad_code.top + pad_code.bottom) * 64;
                for (doc.nodes[@as(usize, current) + 1 ..], @as(usize, current) + 1..) |child, i| {
                    if (!isDescendant(doc, i, current)) break;
                    if (child.parent != current) continue;
                    if (child.kind != .element or count == rows.len or (count != 0 and !rows[count - 1].has_terminal_break)) return hold;
                    rows[count] = try codeRow(owned, scratch, doc, indexes, sheet, shell, @intCast(i), code, strut);
                    block += rows[count].geometry.block_64;
                    count += 1;
                }
                if (count == 0 or rows[count - 1].has_terminal_break) return hold;
                const own_size = block + label + (@as(u32, @intCast(title_margin_top + title_margin_bottom)) + edges.edges[2].width) * 64;
                const label_width = face.width + @as(u32, @intCast(@max(0, try resolveMargin(title.style.margin_left, 0, null)) + @max(0, try resolveMargin(title.style.margin_right, 0, null)))) * 64;
                const inline_bound = editorInlineBound(doc, rows[0..count], provider, code, label_width, false);
                const exact_inline = if (transparent) editorInlineBound(doc, rows[0..count], provider, code, label_width, true) else null;
                const exact_min: ?@import("contained_preview.zig").OwnedEditorMinimum = if (exact_inline) |value|
                    .{ .editor_source = pair[0], .row_source = joined, .epoch = 1, .inline64 = value }
                else
                    null;
                const before = try resolveMargin(left.style.margin_top, 0, null);
                const after = try resolveMargin(left.style.margin_bottom, 0, null);
                return .{ .child = source, .content_layout = joined, .editor = pair[0], .preview = pair[1], .header = left_children[0], .filename = filename, .code = current, .rows = rows[0..count], .code_block = block, .editor_border_block = own_size, .editor_outer_block = @as(i32, @intCast(own_size)) + (before + after) * 64, .editor_min_upper = inline_bound, .editor_min_exact = exact_min, .demo_before = (try resolveMargin(demo_cs.style.margin_top, 0, null)) * 64, .demo_after = (try resolveMargin(demo_cs.style.margin_bottom, 0, null)) * 64, .demo_max_inline = allowance, .authored_outer_inline = authored_outer_inline, .row = try mapFlexRow(joined_cs.style) };
            }
            fn editorIntrinsicCarrier(style: cascade.Style, flex_item: bool) bool {
                const pad = rowPadding(style) catch return false;
                const border_inline = if (style.borders) |b| b.edges[1].width != 0 or b.edges[3].width != 0 else false;
                const nonzero_min = if (style.min_width) |m| m != .px or m.px != 0 else false;
                if (pad.left != 0 or pad.right != 0 or border_inline or nonzero_min or style.max_width != null or
                    style.text_indent != null or (style.direction orelse .ltr) != .ltr or hasTranslation(style) or
                    (style.width != null and (style.width.? != .percent or style.width.?.percent != 100))) return false;
                if (flex_item) return style.min_width == null and (style.flex_basis orelse .auto) == .auto and (style.flex_shrink orelse 1) == 1;
                return cascade.MarginLength.isZero(style.margin_left) and cascade.MarginLength.isZero(style.margin_right);
            }

            fn editorInlineBound(doc: dom.Document, rows: []const Row, provider: TextMetricsProvider, code: cascade.Computed, title: u32, comptime exact: bool) ?u32 {
                const measure = (if (exact) provider.archive_pre_fragment_inline_64 else provider.archive_pre_inline_upper) orelse return null;
                var maximum = title;
                for (rows) |row| {
                    var text: [196]u8 = undefined;
                    var count: usize = 0;
                    var exact_width: u32 = 0;
                    const r = @as(usize, row.source);
                    for (doc.nodes[r + 1 ..], r + 1..) |node, i| {
                        if (!isDescendant(doc, i, r)) break;
                        if (node.kind != .text) continue;
                        if (exact) count = 0;
                        var at: usize = 0;
                        while (at < node.value.len) {
                            var ch = node.value[at];
                            if (ch == '&') {
                                const entities = [_][]const u8{ "&lt;", "&gt;", "&amp;", "&quot;", "&#x27;", "&apos;" };
                                const chars = [_]u8{ '<', '>', '&', '"', '\'', '\'' };
                                var found = false;
                                for (entities, chars) |entity, c| if (std.mem.startsWith(u8, node.value[at..], entity)) {
                                    at += entity.len - 1;
                                    ch = c;
                                    found = true;
                                    break;
                                };
                                if (!found) return null;
                            }
                            if (ch > '~') {
                                const quote = if (std.mem.startsWith(u8, node.value[at..], "“")) "“" else if (std.mem.startsWith(u8, node.value[at..], "”")) "”" else return null;
                                if (quote.len > text.len - count) return null;
                                @memcpy(text[count..][0..quote.len], quote);
                                at += quote.len;
                                count += quote.len;
                                continue;
                            }
                            if (ch < ' ' or count == text.len) return null;
                            text[count] = ch;
                            count += 1;
                            at += 1;
                        }
                        if (exact and count != 0) {
                            const fragment = measure(provider.ctx, .{ .text = text[0..count], .family = code.style.font_family, .font_px = code.font_px, .weight = weightFor(code), .features = usedFontFeatures(code), .ligatures = code.style.font_variant_ligatures orelse .normal, .letter_spacing_px = code.style.letter_spacing orelse 0 }) orelse return null;
                            exact_width = std.math.add(u32, exact_width, fragment) catch return null;
                        }
                    }
                    const upper = if (exact) exact_width else if (count == 0) 0 else measure(provider.ctx, .{ .text = text[0..count], .family = code.style.font_family, .font_px = code.font_px, .weight = weightFor(code), .features = usedFontFeatures(code), .ligatures = code.style.font_variant_ligatures orelse .normal, .letter_spacing_px = code.style.letter_spacing orelse 0 }) orelse return null;
                    maximum = @max(maximum, upper + row.geometry.inline_start_64 + row.geometry.inline_end_64);
                }
                return maximum;
            }

            pub fn exactChildren(doc: dom.Document, parent: u16, comptime names: []const []const u8) ![names.len]u16 {
                var found: [names.len]u16 = undefined;
                var count: usize = 0;
                for (doc.nodes[@as(usize, parent) + 1 ..], @as(usize, parent) + 1..) |n, i| {
                    if (!isDescendant(doc, i, parent)) break;
                    if (n.parent != parent) continue;
                    if (count >= names.len or n.kind != .element or !dom.eq(n.value, names[count])) return hold;
                    found[count] = @intCast(i);
                    count += 1;
                }
                if (count != names.len) return hold;
                return found;
            }
            fn previewDefiniteFlexBasis(s: cascade.Style) bool {
                const width = s.width orelse return false;
                return s.box_sizing == .border_box and width == .percent and width.percent == 100 and
                    s.min_width == null and s.max_width == null and (s.flex_basis orelse .auto) == .auto and
                    (s.flex_shrink orelse 1) == 1 and (s.order orelse 0) == 0 and (s.direction orelse .ltr) == .ltr;
            }
            pub fn exactPreviewSvgSize(element: cascade.Element, style: cascade.Style) ![2]u32 {
                var out: [2]?u32 = .{ if (style.width) |w| if (w == .px) w.px else return hold else null, if (style.height) |h| if (h == .px) h.px else return hold else null };
                for (element.attributes) |attr| {
                    const index = if (dom.eq(attr.name, "width")) @as(usize, 0) else if (dom.eq(attr.name, "height")) @as(usize, 1) else continue;
                    if (out[index] != null) continue;
                    out[index] = std.fmt.parseInt(u32, attr.value, 10) catch return hold;
                }
                const w = out[0] orelse return hold;
                const h = out[1] orelse return hold;
                if (w == 0 or h == 0 or w > 128 or h > 128) return hold;
                return .{ w, h };
            }
            pub fn previewPx(value: anytype) !u32 {
                const q = value orelse return hold;
                if (q != .px or q.px == 0 or q.px > 4096) return hold;
                return @as(u32, @intCast(q.px)) * 64;
            }
            fn previewEdges(style: cascade.Style) !@import("contained_preview.zig").Edges {
                return .{
                    .top = (try resolveMargin(style.margin_top, 0, null)) * 64,
                    .right = (try resolveMargin(style.margin_right, 0, null)) * 64,
                    .bottom = (try resolveMargin(style.margin_bottom, 0, null)) * 64,
                    .left = (try resolveMargin(style.margin_left, 0, null)) * 64,
                };
            }
            const RepeatedMaterial = struct {
                source: u16,
                thumbnail_source: u16,
                thumbnail: *const svg_shapes.Picture,
                filter: cascade.OrderedDropShadow.Chain,
                ring_source: u16,
                control: *const svg_shapes.Picture,
                label: [2]OwnedContainedIntro.Text,
            };

            const RepeatedSource = struct {
                material: []const RepeatedMaterial,
                placements: []const @import("contained_preview_list.zig").UsedRow,
                inner_block: i32,
            };
            const NativePlaceholder = struct {
                input: u16,
                form: u16,
                label: u16,
                source_text: []const u8,
                glyphs: []const PositionedAsciiGlyph,
                color: cascade.Color,
                placed: @import("owned_search_placeholder.zig").Plan,
            };

            const SearchAsset = struct {
                source: @import("contained_video_assets.zig").Asset,
                ring: u16,
                icon: u16,
            };
            const NativeSearch = struct {
                root: u16,
                toolbar: u16,
                toolbar_filter: cascade.BackdropFilter,
                toolbar_ring: @FieldType(cascade.BoxShadow, "exterior"),
                toolbar_block_64: u32,
                toolbar_picture: *const svg_shapes.Picture,
                content: u16,
                form: @import("contained_search_source.zig").Owned,
                layout: @import("contained_search_preview.zig").Used,
                placeholder: NativePlaceholder,
                assets: []const SearchAsset,
                icon_path: []const u8,
                rows: []const @import("contained_preview_list.zig").UsedRow,
            };

            const ConferenceFresh = @import("contained_fresh_auto_aperture.zig");
            const ConferenceResource = struct { source: u16, path: []const u8 };
            const ConferenceDeferred = struct {
                placement: ConferenceFresh.Plan,
                source: u16,
                toolbar: u16,
                resources: []const ConferenceResource,
                form: u16,
                select: u16,
                list: u16,
                rows: usize,
            };
            const NativePreview = struct {
                joined: @import("contained_preview.zig").Used,
                outer_block_64: u32,
                joined_dx: i32,
                joined_dy: i32,
                overlay_source: u16,
                ring_source: u16,
                filter_source: u16,
                filter: ?cascade.OrderedDropShadow.Chain,
                panel_clip_source: u16,
                layers_editor: [2]cascade.ExteriorList.Layer,
                layers_panel: [2]cascade.ExteriorList.Layer,
                repeated: ?RepeatedSource = null,
                search: ?NativeSearch = null,
                deferred_conference: ?ConferenceDeferred = null,
            };

            pub fn inspectPreview(owned: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, inherited: cascade.Computed, measured: Editor, provider: TextMetricsProvider) !NativePreview {
                const outer = try naturalShape(owned, scratch, doc, indexes, sheet, shell, measured.child, inherited);
                const pad = try scanChild(doc, measured.child, "div");
                const pad_cs = try naturalShape(owned, scratch, doc, indexes, sheet, shell, pad, outer);
                const demo = try scanChild(doc, pad, "div");
                const demo_cs = try naturalShape(owned, scratch, doc, indexes, sheet, shell, demo, pad_cs);
                const joined = try naturalShape(owned, scratch, doc, indexes, sheet, shell, measured.content_layout, demo_cs);
                const card = try naturalShape(owned, scratch, doc, indexes, sheet, shell, measured.editor, joined);
                const wrap = try naturalShape(owned, scratch, doc, indexes, sheet, shell, measured.preview, joined);
                const children = try two(doc, measured.preview);
                const panel = try naturalShape(owned, scratch, doc, indexes, sheet, shell, children[0], wrap);
                const inner = try scanChild(doc, children[0], "div");
                const inside = try naturalShape(owned, scratch, doc, indexes, sheet, shell, inner, panel);
                const overlay_at = children[1];
                if (doc.nodes[overlay_at].parent != measured.preview) return hold;
                var overlay_boxes: GeneratedBoxes = .{};
                const overlay = computeScopedSubjectAffine(sheet, doc, indexes, overlay_at, wrap, owned, scratch, shell, &overlay_boxes, null, .ordinary, null, false, .{ .inspect_owned_identity_context = true }) catch |err| {
                    archive_trace("Preview typed overlay held node={d} err={s}\n", .{ overlay_at, @errorName(err) });
                    return err;
                };
                if (overlay_boxes.active() or overlay_boxes.first_letter != null or indexes[overlay_at].attrs.hidden) return hold;
                const overlay_transform = overlay.style.transform orelse return hold;
                if (!overlay_transform.identity_context or !overlay_transform.enabled) return hold;
                const child_exists = @as(usize, overlay_at) + 1 < doc.nodes.len and isDescendant(doc, @as(usize, overlay_at) + 1, overlay_at);
                // This records the CSS context rather than lowering to a zero shift.
                // There is still no paint/position admission in the enclosing preview.
                archive_trace("Preview identity obligations node={d} nearest-source-owner={d} owner-position={any} owner-overflow={any}/{any} context=stacking+containing normal- and fixed-positioned descendants-in-source={any}\n", .{
                    overlay_at, measured.preview, wrap.style.position, wrap.style.overflow_x, wrap.style.overflow_y, child_exists,
                });
                archive_trace("Preview identity overlay CSS position={any} inset={any}/{any}/{any}/{any} z={any} opacity={any} hit={any} animation={any}\n", .{
                    overlay.style.position, overlay.style.top,     overlay.style.right,          overlay.style.bottom,           overlay.style.left,
                    overlay.style.z_index,  overlay.style.opacity, overlay.style.pointer_events, overlay.style.animation_effect,
                });
                const body_row = try scanChild(doc, inner, "div");
                const body = try naturalShape(owned, scratch, doc, indexes, sheet, shell, body_row, inside);
                const items = try exactChildren(doc, body_row, &.{ "a", "a", "button" });
                const left = try naturalShape(owned, scratch, doc, indexes, sheet, shell, items[0], body);
                const label = try naturalShape(owned, scratch, doc, indexes, sheet, shell, items[1], body);
                const action = try naturalShape(owned, scratch, doc, indexes, sheet, shell, items[2], body);
                const lines = try exactChildren(doc, items[1], &.{ "h3", "p" });
                const title_cs = try naturalShape(owned, scratch, doc, indexes, sheet, shell, lines[0], label);
                const desc_cs = try naturalShape(owned, scratch, doc, indexes, sheet, shell, lines[1], label);
                const title = try OwnedContainedIntro.sourceText(doc, @as(usize, lines[0]) + 1, lines[0]);
                const desc = try OwnedContainedIntro.sourceText(doc, @as(usize, lines[1]) + 1, lines[1]);
                if (isDescendant(doc, @as(usize, title.node) + 1, lines[0]) or isDescendant(doc, @as(usize, desc.node) + 1, lines[1])) return hold;
                const tw = try OwnedContainedIntro.shape(provider, title_cs, title.raw);
                const dw = try OwnedContainedIntro.shape(provider, desc_cs, desc.raw);
                archive_trace("Preview current full label metrics64={d}/{d} face={d}/{d}; row gap={d}; iconWidth={any}; buttonWidth={any}\n", .{ tw.width, dw.width, tw.face.face_id, dw.face.face_id, body.style.flexGridColumnGap(), left.style.width, action.style.width });

                const fit = @import("contained_preview.zig");
                const around = try rowPadding(pad_cs.style);
                const panel_cap = try OwnedContainedIntro.cap(panel.style);
                const preview_pad = try rowPadding(wrap.style);
                const inner_pad = try rowPadding(inside.style);
                const label_gap = label.style.row_gap orelse 0;
                const left_w = try previewPx(left.style.width);
                const button_w = try previewPx(action.style.width);
                const button_h = try previewPx(action.style.height);
                const preview_width_upper = left_w + button_w + @max(tw.width, dw.width) +
                    64 * (preview_pad.left + preview_pad.right + inner_pad.left + inner_pad.right + 2 * body.style.flexGridColumnGap());
                const panel_h = try previewPx(panel.style.height);
                const surrounding_inline = (around.left + around.right) * 64;
                const join_width = std.math.sub(u32, measured.authored_outer_inline.border_inline_64, surrounding_inline) catch return hold;
                if (!previewDefiniteFlexBasis(joined.style) or !previewDefiniteFlexBasis(card.style) or !previewDefiniteFlexBasis(wrap.style) or
                    measured.row.wrap or measured.row.alignment != .center or measured.row.direction != .row or
                    joined.style.justify_content != null or hasPhysicalBorder(joined.style) or !zeroIntrinsicPadding(joined.style) or
                    !zeroIntrinsicPadding(card.style) or hasPhysicalBorder(card.style) or hasPhysicalBorder(wrap.style)) return hold;
                archive_trace("Preview actual source obligations offer64={d} editorUpper={any} previewUpper={d} struts={d}/{d} labelGap={d} thumbnailRatio={any} panelHeight={d} crop={any}/{any} phase={any} row={any}\n", .{
                    join_width, measured.editor_min_upper, preview_width_upper, try authoredStrut(title_cs), try authoredStrut(desc_cs), label_gap, left.style.aspect_ratio, panel_h, panel.style.overflow_x, panel.style.overflow_y, inside.style.content_visibility, measured.row,
                });
                const editor_min = measured.editor_min_upper orelse return error.UnprovedContainedPreviewIntrinsic;
                const dimensions = fit.flexPreview(.{
                    .joined_source = measured.content_layout,
                    .editor_source = measured.editor,
                    .wrap_source = measured.preview,
                    .panel_source = children[0],
                    .inner_source = inner,
                    .overlay_source = overlay_at,
                    .epoch = 1,
                    .offered_inline64 = @intCast(join_width),
                    .direction = if (measured.row.direction == .row) .row else .column,
                    .gap64 = @intCast((if (measured.row.direction == .row) measured.row.column_gap else measured.row.row_gap) * 64),
                    .editor_block64 = @intCast(measured.editor_border_block),
                    .editor_margin64 = try previewEdges(card.style),
                    .wrapper_margin64 = try previewEdges(wrap.style),
                    .wrapper_padding64 = .{ .top = @intCast(preview_pad.top * 64), .right = @intCast(preview_pad.right * 64), .bottom = @intCast(preview_pad.bottom * 64), .left = @intCast(preview_pad.left * 64) },
                    .panel_cap64 = @intCast(panel_cap),
                    .panel_block64 = @intCast(panel_h),
                    .editor_min64 = @intCast(editor_min),
                    .wrapper_min64 = @intCast(preview_width_upper),
                    .scope_proved = true,
                }) catch |err| {
                    archive_trace("Preview source-bound joined layout held {s}\n", .{@errorName(err)});
                    return err;
                };
                archive_trace("Preview source-bound joined layout x64 origin offset={d} editor={any} wrapper={any} panel={any} overlay={any} footerBox={d} buttonHeight={d}\n", .{
                    around.left * 64, dimensions.editor, dimensions.wrapper, dimensions.panel, dimensions.overlay, dimensions.joined_block64, button_h,
                });
                const thumbSvg = try scanChild(doc, items[0], "svg");
                var icon_generated: GeneratedBoxes = .{};
                const thumbInk = try computeScopedSubjectAffine(sheet, doc, indexes, thumbSvg, left, owned, scratch, shell, &icon_generated, null, .ordinary, null, false, .{ .inspect_owned_ordered_filter = true });
                if (icon_generated.active() or icon_generated.first_letter != null or indexes[thumbSvg].attrs.hidden) return hold;
                if (thumbInk.style.filter == null or thumbInk.style.filter.? != .ordered_drop_shadow) return hold;
                const chain = thumbInk.style.filter.?.ordered_drop_shadow;
                archive_trace("Preview SVG filter real owner={d} preceding owner={d} source-order={any}\n", .{ thumbSvg, items[0], chain.order() });
                const thumbPath = try scanChild(doc, thumbSvg, "path");
                _ = try naturalShape(owned, scratch, doc, indexes, sheet, shell, thumbPath, thumbInk);
                const thumb_size = try exactPreviewSvgSize(indexes[thumbSvg].element.?, thumbInk.style);
                const thumbnail_vector = attachBlockSvgPictureWithFill(owned, scratch, doc, indexes, thumbSvg, thumbInk, left.style.color, sheet, .{ .x = 0, .y = 0, .width = @floatFromInt(thumb_size[0]), .height = @floatFromInt(thumb_size[1]) }) catch |err| {
                    archive_trace("Preview actual thumbnail vector held svg={d} path={d} err={s}\n", .{ thumbSvg, thumbPath, @errorName(err) });
                    return err;
                };
                if (thumbnail_vector.count != 1 or thumbnail_vector.paths[0].rule != .evenodd) return hold;
                archive_trace("Preview attached thumbnail leaf owner={d} path={d} usedSize={any} viewBox={any} fill={any}\n", .{
                    thumbSvg, thumbPath, thumb_size, thumbnail_vector.view_box, thumbnail_vector.paths[0].paint,
                });
                const controlSvg = try exactChildren(doc, items[2], &.{ "svg", "svg" });
                const ringOwner = try naturalShape(owned, scratch, doc, indexes, sheet, shell, controlSvg[0], action);
                const heartOwner = try naturalShape(owned, scratch, doc, indexes, sheet, shell, controlSvg[1], action);
                const ring = try scanChild(doc, controlSvg[0], "circle");
                const heart = try scanChild(doc, controlSvg[1], "path");
                const ring_css = try naturalShape(owned, scratch, doc, indexes, sheet, shell, ring, ringOwner);
                _ = try naturalShape(owned, scratch, doc, indexes, sheet, shell, heart, heartOwner);
                const heart_size = try exactPreviewSvgSize(indexes[controlSvg[1]].element.?, heartOwner.style);
                const heart_vector = attachBlockSvgPictureWithFill(owned, scratch, doc, indexes, controlSvg[1], heartOwner, action.style.color, sheet, .{ .x = 0, .y = 0, .width = @floatFromInt(heart_size[0]), .height = @floatFromInt(heart_size[1]) }) catch |err| {
                    archive_trace("Preview actual Save vector held svg={d} path={d} err={s}\n", .{ controlSvg[1], heart, @errorName(err) });
                    return err;
                };
                if (heart_vector.count != 1 or heart_vector.paths[0].rule != .evenodd) return hold;
                archive_trace("Preview actual control vector owner={d} path={d} ringOwner={d} ring={d} ringCSSStroke={any} size={any} color={any}\n", .{
                    controlSvg[1], heart, controlSvg[0], ring, ring_css.style.stroke_width, heart_size, heart_vector.paths[0].paint,
                });
                // Structural obligations must be attested even when emitted
                // pixels lie outside this particular fixed first-frame aperture.
                const editor_shadow = card.style.box_shadow orelse return hold;
                const panel_shadow = panel.style.box_shadow orelse return hold;
                if (editor_shadow != .exterior_pair or panel_shadow != .exterior_pair or
                    !previewConfinedInk(pad_cs.style) or !previewConfinedInk(demo_cs.style) or !previewConfinedInk(joined.style) or
                    panel.style.overflow_x != .hidden or
                    panel.style.overflow_y != .auto or wrap.style.position != .relative or overlay.style.position != .absolute or child_exists or
                    overlay.style.opacity != 0 or overlay.style.pointer_events != .none or overlay.style.animation_effect == .possible or
                    !previewZeroInset(overlay.style.top) or !previewZeroInset(overlay.style.right) or
                    !previewZeroInset(overlay.style.bottom) or !previewZeroInset(overlay.style.left) or
                    inside.style.content_visibility != .auto or hasPhysicalBorder(panel.style) or
                    hasTranslation(card.style) or hasTranslation(wrap.style) or hasTranslation(panel.style) or
                    (thumbInk.style.opacity orelse 1) != 1 or (panel.style.opacity orelse 1) != 1 or
                    hasTranslation(thumbInk.style) or thumbInk.style.clip_path != null or panel.style.clip_path != null)
                    return hold;
                const outer_block = @as(i64, around.top + around.bottom) * 64 + measured.demo_before + measured.demo_after + dimensions.joined_block64;
                if (outer_block <= 0 or outer_block > layout.max_viewport_axis * 64 or measured.demo_before < 0)
                    return hold;
                return .{
                    .joined = dimensions,
                    .outer_block_64 = @intCast(outer_block),
                    .joined_dx = @intCast(around.left * 64),
                    .joined_dy = @as(i32, @intCast(around.top * 64)) + measured.demo_before,
                    .overlay_source = overlay_at,
                    .ring_source = ring,
                    .filter_source = thumbSvg,
                    .filter = chain,
                    .panel_clip_source = children[0],
                    .layers_editor = editor_shadow.exterior_pair,
                    .layers_panel = panel_shadow.exterior_pair,
                };
            }
            const SearchSourceReader = struct {
                doc: dom.Document,
                indexes: []const NodeInfo,
                len: usize,
                const WitnessNode = struct {
                    parent: ?u16,
                    element: bool,
                    value: []const u8,
                    attrs: []const cascade.Attribute,
                };

                pub fn node(r: SearchSourceReader, at: u16) error{UnprovedContainedSearchSource}!WitnessNode {
                    if (at >= r.len or at >= r.indexes.len) return error.UnprovedContainedSearchSource;
                    const item = r.doc.nodes[at];
                    return .{
                        .parent = item.parent,
                        .element = item.kind == .element,
                        .value = item.value,
                        .attrs = if (r.indexes[at].element) |element| element.attributes else &.{},
                    };
                }
            };

            pub fn conferenceImageSource(doc: dom.Document, indexes: []const NodeInfo, image: u16) ![]const u8 {
                const path = tailSvgAttribute(doc, indexes, image, "src") orelse return hold;
                if (path.len < 5 or path.len > 160 or path[0] != '/' or path[1] == '/') return hold;
                var it = std.mem.splitScalar(u8, path[1..], '/');
                while (it.next()) |part| {
                    if (part.len == 0 or dom.eq(part, "..") or dom.eq(part, ".")) return hold;
                    for (part) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '-' and ch != '_' and ch != '.') return hold;
                }
                return path;
            }

            /// Fourth demo is a real conference application, not the third
            /// source's list of CSS backgrounds. A roster proves source, never
            /// authorizes a fake image, a select replacement or skipped paint.
            noinline fn inspectConferenceVideoSource(
                owned: std.mem.Allocator,
                scratch: std.mem.Allocator,
                doc: dom.Document,
                indexes: []const NodeInfo,
                sheet: *const cascade.Program,
                shell: ImpliedShell,
                browser: cascade.Computed,
                clip_wrapper: cascade.Computed,
                frame: u16,
                toolbar: u16,
                viewport: u16,
                scrollport: u16,
                inner: u16,
                outer_pad_css: cascade.Computed,
                outer_demo_css: cascade.Computed,
                join_css: cascade.Computed,
                editor_css: cascade.Computed,
                editor_measurement: Editor,
                overlay_at: u16,
                prefs: Preferences,
                options: layout.Options,
            ) !NativePreview {
                const scope = try scanChild(doc, inner, "div");
                const app = try scanChild(doc, scope, "div");
                const top = try exactChildren(doc, app, &.{ "div", "div" });
                const cover_band = try exactChildren(doc, top[0], &.{ "div", "img" });
                const marker = try scanChild(doc, cover_band[0], "select");
                const event_options = try exactChildren(doc, marker, &.{ "option", "option" });
                const cover = try conferenceImageSource(doc, indexes, cover_band[1]);
                if (!std.mem.endsWith(u8, cover, ".svg")) return hold;
                var resource_roster: [OfflineImageCapture.max_routes]ConferenceResource = undefined;
                resource_roster[0] = .{ .source = cover_band[1], .path = cover };
                var chosen: ?u16 = null;
                for (event_options) |option| {
                    _ = try searchVideoText(doc, option);
                    const value = tailSvgAttribute(doc, indexes, option, "value") orelse return hold;
                    if (value.len == 0 or value.len > 64) return hold;
                    if (tailSvgAttribute(doc, indexes, option, "selected") != null) {
                        if (chosen != null) return hold;
                        chosen = option;
                    }
                }
                const first = chosen orelse return hold;
                const option_choice = tailSvgAttribute(doc, indexes, first, "value") orelse return hold;
                // Authenticate read-only state; neither change the event nor
                // replace its authored select CSS gradients.
                if (tailSvgAttribute(doc, indexes, marker, "aria-label") == null or
                    tailSvgAttribute(doc, indexes, marker, "style") == null or
                    tailSvgAttribute(doc, indexes, cover_band[1], "width") == null or
                    tailSvgAttribute(doc, indexes, cover_band[1], "height") == null) return hold;
                const suspense = try scanChild(doc, top[1], "div");
                const content = try scanChild(doc, suspense, "div");
                const pair = try exactChildren(doc, content, &.{ "form", "section" });
                const search_owner = @import("contained_search_source.zig");
                const form = try search_owner.bind(SearchSourceReader{ .doc = doc, .indexes = indexes, .len = doc.nodes.len }, content, pair[0], pair[1]);
                const list_zone = try exactChildren(doc, pair[1], &.{ "h2", "div" });
                const heading = try searchVideoText(doc, list_zone[0]);
                const list = list_zone[1];
                var count: usize = 0;
                var pictures: usize = 0;
                for (doc.nodes[@as(usize, list) + 1 ..], @as(usize, list) + 1..) |part, at| {
                    if (!isDescendant(doc, at, list)) break;
                    if (part.parent != list) continue;
                    if (part.kind != .element or !dom.eq(part.value, "div") or count == 32) return hold;
                    const row: u16 = @intCast(at);
                    const entries = try exactChildren(doc, row, &.{ "a", "a", "button" });
                    const thumb = try exactChildren(doc, entries[0], &.{ "div", "div" });
                    const badge = try scanChild(doc, thumb[1], "span");
                    const badge_svg: u16 = badge + 1;
                    if (badge_svg >= doc.nodes.len or doc.nodes[badge_svg].parent != badge or
                        doc.nodes[badge_svg].kind != .element or !dom.eq(doc.nodes[badge_svg].value, "svg")) return hold;
                    const logo = try exactChildren(doc, badge_svg, &.{ "circle", "g" });
                    const ellipses = try exactChildren(doc, logo[1], &.{ "ellipse", "ellipse", "ellipse" });
                    for (ellipses) |ellipse| {
                        if (tailSvgAttribute(doc, indexes, ellipse, "rx") == null or
                            tailSvgAttribute(doc, indexes, ellipse, "ry") == null) return hold;
                    }
                    var badge_tail: usize = @as(usize, badge_svg) + 1;
                    while (badge_tail < doc.nodes.len and isDescendant(doc, badge_tail, badge_svg)) : (badge_tail += 1) {}
                    if (badge_tail >= doc.nodes.len or doc.nodes[badge_tail].kind != .text or doc.nodes[badge_tail].parent != badge or
                        dom.trim(doc.nodes[badge_tail].value).len == 0 or
                        (badge_tail + 1 < doc.nodes.len and isDescendant(doc, badge_tail + 1, badge))) return hold;
                    const accessible = tailSvgAttribute(doc, indexes, entries[1], "href") orelse return hold;
                    if (!std.mem.eql(u8, accessible, tailSvgAttribute(doc, indexes, entries[0], "href") orelse return hold) or
                        !historyFreeHref(accessible) or !std.mem.startsWith(u8, accessible, "https://") or
                        !dom.eq(tailSvgAttribute(doc, indexes, entries[0], "aria-hidden") orelse "", "true") or
                        !dom.eq(tailSvgAttribute(doc, indexes, entries[0], "tabindex") orelse "", "-1")) return hold;
                    const captions = try exactChildren(doc, entries[1], &.{ "h3", "p" });
                    var portrait_count: usize = 0;
                    const portrait_list = thumb[0];
                    for (doc.nodes[@as(usize, portrait_list) + 1 ..], @as(usize, portrait_list) + 1..) |leaf, photo| {
                        if (!isDescendant(doc, photo, portrait_list)) break;
                        if (leaf.parent != portrait_list) return hold;
                        if (leaf.kind != .element or !dom.eq(leaf.value, "img") or portrait_count == 8) return hold;
                        const path = try conferenceImageSource(doc, indexes, @intCast(photo));
                        if (!std.mem.endsWith(u8, path, ".jpg") and !std.mem.endsWith(u8, path, ".png") and !std.mem.endsWith(u8, path, ".webp")) return hold;
                        const route_slot = 1 + pictures + portrait_count;
                        if (route_slot >= resource_roster.len) return error.UnprovedConferencePreloads;
                        resource_roster[route_slot] = .{ .source = @intCast(photo), .path = path };
                        portrait_count += 1;
                    }
                    if (portrait_count == 0) return hold;
                    pictures += portrait_count;
                    const button = try exactChildren(doc, entries[2], &.{ "svg", "svg" });
                    const ring = try scanChild(doc, button[0], "circle");
                    const icon = try scanChild(doc, button[1], "path");
                    try svg_shapes.validatePath(tailSvgAttribute(doc, indexes, icon, "d") orelse return hold);
                    count += 1;
                    archive_trace("Conference original row={d} portrait-roster-count={d} badge={d} captions={any} Save={d}/{d} action-source={d}\n", .{
                        row, portrait_count, badge, captions, ring, icon, entries[1],
                    });
                }
                if (count == 0 or pictures < count) return hold;
                archive_trace("Conference exact source frame={d} toolbar={d} panel={d} select={d}/{s} header-asset={s} form={d}/{d} heading={s} rows={d} portraits={d}; not painted\n", .{
                    frame, toolbar, scrollport, marker, option_choice, cover, form.form, form.input, heading, count, pictures,
                });
                var records = std.heap.ArenaAllocator.init(scratch);
                defer records.deinit();
                const record_storage = records.allocator();
                const viewport_css = try borrowChapterStyle(record_storage, owned, scratch, doc, indexes, sheet, shell, viewport, &browser);
                const scroll_css = try borrowChapterStyle(record_storage, owned, scratch, doc, indexes, sheet, shell, scrollport, viewport_css);
                const inner_css = try borrowChapterStyle(record_storage, owned, scratch, doc, indexes, sheet, shell, inner, scroll_css);
                const scope_css = try borrowChapterStyle(record_storage, owned, scratch, doc, indexes, sheet, shell, scope, inner_css);
                const app_css = try borrowChapterStyle(record_storage, owned, scratch, doc, indexes, sheet, shell, app, scope_css);
                const band_css = try borrowChapterStyle(record_storage, owned, scratch, doc, indexes, sheet, shell, top[0], app_css);
                const marker_css = try borrowChapterStyle(record_storage, owned, scratch, doc, indexes, sheet, shell, cover_band[0], band_css);
                const art_css = try borrowChapterStyle(record_storage, owned, scratch, doc, indexes, sheet, shell, cover_band[1], band_css);
                const after_css = try borrowChapterStyle(record_storage, owned, scratch, doc, indexes, sheet, shell, top[1], app_css);
                const suspense_css = try borrowChapterStyle(record_storage, owned, scratch, doc, indexes, sheet, shell, suspense, after_css);
                const content_css = try borrowChapterStyle(record_storage, owned, scratch, doc, indexes, sheet, shell, content, suspense_css);
                const band_shape = @import("contained_conference_band.zig");
                const width = art_css.style.width orelse return error.UnprovedConferenceBand;
                const bound_scope = &band_css.style;
                const marker_scope = &marker_css.style;
                const art_scope = &art_css.style;
                const fallback_w = std.fmt.parseUnsigned(u32, tailSvgAttribute(doc, indexes, cover_band[1], "width") orelse return hold, 10) catch return hold;
                const fallback_h = std.fmt.parseUnsigned(u32, tailSvgAttribute(doc, indexes, cover_band[1], "height") orelse return hold, 10) catch return hold;
                if (width != .percent or width.percent != 100 or (art_scope.height orelse .auto) != .auto or
                    art_scope.object_fit != .cover or fallback_w == 0 or fallback_h == 0 or
                    (art_scope.position orelse .static) != .static or hasTranslation(art_scope.*) or
                    hasPhysicalBorder(art_scope.*) or !zeroIntrinsicPadding(art_scope.*) or
                    bound_scope.display != .flex or (bound_scope.flex_direction orelse .row) != .row or
                    (bound_scope.flex_wrap orelse .nowrap) != .nowrap or bound_scope.align_items != .center or
                    bound_scope.position != .relative or bound_scope.overflow_x != .hidden or bound_scope.overflow_y != .hidden or
                    !previewConfinedInk(bound_scope.*) or hasPhysicalBorder(bound_scope.*) or
                    !zeroIntrinsicPadding(bound_scope.*) or marker_scope.position != .absolute or
                    !previewZeroInset(marker_scope.top) or !previewZeroInset(marker_scope.bottom) or
                    !previewZeroInset(marker_scope.left) or !previewZeroInset(marker_scope.right))
                {
                    archive_trace("Conference native cover CSS held band={d} art={d} effectiveOverflow={any}/{any} markerInset={any}/{any}/{any}/{any}, ratio={any} authored={d}/{d} width={any} height={any}\n", .{
                        top[0],                 cover_band[1],      bound_scope.overflow_x, bound_scope.overflow_y,
                        marker_scope.top,       marker_scope.right, marker_scope.bottom,    marker_scope.left,
                        art_scope.aspect_ratio, fallback_w,         fallback_h,             width,
                        art_scope.height,
                    });
                    return error.UnprovedConferenceBand;
                }
                if (art_scope.aspect_ratio) |value| {
                    if (value != .ratio or !value.ratio.content_basis or
                        @as(u64, value.ratio.wide) * fallback_h != @as(u64, fallback_w) * value.ratio.tall)
                        return error.UnprovedConferenceBand;
                }
                const after_pad = try rowPadding(after_css.style);
                if (!conferenceNormalBlock(after_css.style) or !conferenceNormalBlock(suspense_css.style) or
                    !conferenceNormalBlock(content_css.style) or after_pad.top != 0 or !zeroIntrinsicPadding(suspense_css.style) or
                    (try resolveMargin(bound_scope.margin_bottom, 0, null)) != 0 or
                    (try resolveMargin(after_css.style.margin_top, 0, null)) != 0 or
                    (try resolveMargin(suspense_css.style.margin_top, 0, null)) != 0 or
                    (try resolveMargin(bound_scope.margin_top, 0, null)) != 0 or
                    !conferenceNormalBlock(scope_css.style) or !conferenceNormalBlock(app_css.style) or
                    !zeroIntrinsicPadding(scope_css.style) or !zeroIntrinsicPadding(app_css.style) or
                    (try resolveMargin(scope_css.style.margin_top, 0, null)) != 0 or
                    (try resolveMargin(app_css.style.margin_top, 0, null)) != 0 or
                    inner_css.style.content_visibility != .auto or !zeroIntrinsicPadding(inner_css.style) or
                    scroll_css.style.overflow_x != .hidden or scroll_css.style.overflow_y != .auto)
                    return error.UnprovedConferenceBandFlow;
                const band_start = (try resolveMargin(inner_css.style.margin_top, 0, null)) * 64;
                const band_block = try previewPx(bound_scope.height);
                const after_margin = (try resolveMargin(content_css.style.margin_top, 0, null)) * 64;
                const source: band_shape.Source = .{
                    .scrollport = scrollport,
                    .band = top[0],
                    .marker_wrapper = cover_band[0],
                    .image = cover_band[1],
                    .after = top[1],
                    .band_parent = doc.nodes[top[0]].parent orelse return hold,
                    .after_parent = doc.nodes[top[1]].parent orelse return hold,
                    .marker_parent = doc.nodes[cover_band[0]].parent orelse return hold,
                    .image_parent = doc.nodes[cover_band[1]].parent orelse return hold,
                };
                const shape = try band_shape.blockExtent(source, band_start, @intCast(band_block), after_margin);
                archive_trace("Conference source-bound cover block64={d}..{d}, after-start64={d}, ratio-hint={d}/{d}, scrollport-block64={d}, asset={s} pending real response; no clipped scroll or paint claim\n", .{
                    shape.start, shape.end, shape.after_start, fallback_w, fallback_h, try previewPx(scroll_css.style.height), cover,
                });
                if (prefs.reference_runtime != .chromium_158_linux_headless_stock or
                    prefs.initial_focus != .fresh_scripts_off or !prefs.initial_pointer_outside or
                    !prefs.fragmentless_initial_snapshot or prefs.navigation_links or prefs.owned_root_scroll or
                    prefs.owned_link_revision != null or !I.exactReactInitial(prefs, options))
                    return error.UnsupportedContainedConferenceViewport;
                const observed = prefs.offline_images orelse return error.UnprovedConferencePreloads;
                if (!observed.verified) return error.UnprovedConferencePreloads;
                for (resource_roster[0 .. pictures + 1], 0..) |resource, ix| {
                    if (observed.unavailableSrc(resource.path) == null) return error.UnprovedConferencePreloads;
                    for (resource_roster[0..ix]) |prior| if (std.mem.eql(u8, prior.path, resource.path))
                        return error.UnprovedConferencePreloads;
                }
                // The initial skipped child contributes no intrinsic child size.
                // The 560px used scrollport and root extent still come from normal
                // authored constraints; this candidate is checked after layout.
                const chrome = &browser.style;
                const panel = &scroll_css.style;
                const canvas = &inner_css.style;
                const bar = try borrowChapterStyle(record_storage, owned, scratch, doc, indexes, sheet, shell, toolbar, &browser);
                if (chrome.position != .relative or chrome.overflow_x != .hidden or chrome.overflow_y != .hidden or
                    hasTranslation(chrome.*) or chrome.transform != null or chrome.clip_path != null or
                    hasPhysicalBorder(chrome.*) or !zeroIntrinsicPadding(chrome.*) or (chrome.opacity orelse 1) != 1 or
                    !previewConfinedInk(outer_pad_css.style) or !previewConfinedInk(outer_demo_css.style) or
                    !previewConfinedInk(join_css.style) or !previewConfinedInk(clip_wrapper.style) or
                    !previewConfinedInk(panel.*) or panel.clip_path != null or hasPhysicalBorder(panel.*) or !zeroIntrinsicPadding(panel.*) or
                    (panel.position orelse .static) != .static or !zeroRowMargins(canvas.*) and
                    (!cascade.MarginLength.isZero(canvas.margin_right) or !cascade.MarginLength.isZero(canvas.margin_left) or
                        !cascade.MarginLength.isZero(canvas.margin_bottom)) or
                    canvas.content_visibility != .auto or canvas.contain_intrinsic_height != null or canvas.contain_intrinsic_width != null or
                    canvas.contain != null or (canvas.position orelse .static) != .static or hasTranslation(canvas.*) or
                    canvas.height != null or canvas.width != null or canvas.min_height != null or canvas.min_width != null or
                    hasPhysicalBorder(canvas.*) or !zeroIntrinsicPadding(canvas.*) or (canvas.display orelse .block) != .block or
                    bar.style.position != .absolute or !previewZeroInset(bar.style.top) or
                    bar.style.overflow_x != .hidden or bar.style.overflow_y != .hidden or hasTranslation(bar.style) or
                    (bar.style.backdrop_filter orelse return hold) != .blur_saturate or try previewPx(bar.style.height) > try previewPx(panel.height))
                    return error.UnprovedFreshAutoAperture;
                const panel_h = try previewPx(panel.height);
                const any_effect = chrome.box_shadow orelse return hold;
                const editor_effect = editor_css.style.box_shadow orelse return hold;
                if (any_effect != .exterior_pair or editor_effect != .exterior_pair or
                    !previewDefiniteFlexBasis(join_css.style) or !previewDefiniteFlexBasis(editor_css.style) or !previewDefiniteFlexBasis(clip_wrapper.style) or
                    editor_measurement.row.wrap or editor_measurement.row.alignment != .center or editor_measurement.row.direction != .row or
                    !zeroIntrinsicPadding(join_css.style) or !zeroIntrinsicPadding(editor_css.style) or
                    hasPhysicalBorder(join_css.style) or hasPhysicalBorder(editor_css.style) or hasPhysicalBorder(clip_wrapper.style))
                    return error.UnprovedFreshAutoAperture;
                const around = try rowPadding(outer_pad_css.style);
                const wrap_pad = try rowPadding(clip_wrapper.style);
                const join_inline = std.math.sub(u32, editor_measurement.authored_outer_inline.border_inline_64, (around.left + around.right) * 64) catch return hold;
                const editor_min = editor_measurement.editor_min_upper orelse return error.UnprovedContainedPreviewIntrinsic;
                const fit = @import("contained_preview.zig");
                const used = try fit.flexPreview(.{
                    .joined_source = editor_measurement.content_layout,
                    .editor_source = editor_measurement.editor,
                    .wrap_source = editor_measurement.preview,
                    .panel_source = scrollport,
                    .inner_source = inner,
                    .overlay_source = overlay_at,
                    .epoch = 1,
                    .offered_inline64 = @intCast(join_inline),
                    .direction = .row,
                    .gap64 = @intCast(editor_measurement.row.column_gap * 64),
                    .editor_block64 = @intCast(editor_measurement.editor_border_block),
                    .editor_margin64 = try previewEdges(editor_css.style),
                    .wrapper_margin64 = try previewEdges(clip_wrapper.style),
                    .wrapper_padding64 = .{ .top = @intCast(wrap_pad.top * 64), .right = @intCast(wrap_pad.right * 64), .bottom = @intCast(wrap_pad.bottom * 64), .left = @intCast(wrap_pad.left * 64) },
                    .panel_cap64 = @intCast(try OwnedContainedIntro.cap(panel.*)),
                    .panel_block64 = @intCast(panel_h),
                    .editor_min64 = @intCast(editor_min),
                    .wrapper_min64 = @intCast((wrap_pad.left + wrap_pad.right) * 64),
                    .scope_proved = true,
                });
                const enclosing = @as(i64, around.top + around.bottom) * 64 + editor_measurement.demo_before + editor_measurement.demo_after + used.joined_block64;
                if (enclosing <= 0 or enclosing > layout.max_viewport_axis * 64 or editor_measurement.demo_before < 0) return hold;
                archive_trace("Conference fresh initial candidate canvas={d} panel={d} relative={any} fixed-root-block64={d} real-unavailable-preloads={d}; placement not validated\n", .{
                    inner, scrollport, used.panel, enclosing, pictures + 1,
                });
                return .{
                    .joined = used,
                    .outer_block_64 = @intCast(enclosing),
                    .joined_dx = @intCast(around.left * 64),
                    .joined_dy = @as(i32, @intCast(around.top * 64)) + editor_measurement.demo_before,
                    .overlay_source = overlay_at,
                    .ring_source = toolbar,
                    .filter_source = toolbar,
                    .filter = null,
                    .panel_clip_source = scrollport,
                    .layers_editor = editor_effect.exterior_pair,
                    .layers_panel = any_effect.exterior_pair,
                    .deferred_conference = .{
                        .placement = .{
                            .origin = frame,
                            .canvas = inner,
                            .scrollport = scrollport,
                            .canvas_parent = doc.nodes[inner].parent orelse return hold,
                            .viewport_width_px = options.width,
                            .viewport_height_px = options.height,
                            .panel_height64 = @intCast(panel_h),
                            .canvas_margin_top64 = band_start,
                            .actual_auto = true,
                            .independent_block = true,
                            .clips_descendant_effects = true,
                            .fresh_reference_request = true,
                        },
                        .source = frame,
                        .toolbar = toolbar,
                        .resources = try owned.dupe(ConferenceResource, resource_roster[0 .. pictures + 1]),
                        .form = form.form,
                        .select = marker,
                        .list = list,
                        .rows = count,
                    },
                };
            }

            fn conferenceNormalBlock(style: cascade.Style) bool {
                return (style.display orelse .block) == .block and (style.position orelse .static) == .static and
                    (style.overflow_x orelse .visible) == .visible and (style.overflow_y orelse .visible) == .visible and
                    style.contain == null and style.content_visibility == null and
                    (style.float orelse .none) == .none and (style.clear orelse .none) == .none and
                    !hasPhysicalBorder(style) and !hasTranslation(style);
            }

            /// Distinct demo browser: author toolbar, real scrollport, real form
            /// and ordered image actions. This is deliberately a live DOM closure
            /// gate, not a replacement for compute/layout/resource/paint ownership.
            const SearchCaptionFit = @import("search_caption_fit.zig");
            const SearchCaption = struct {
                label: u16,
                child: [2]u16,
                text: [2][]const u8,
                metrics: [2]CaptionMeasure,
                minimum: u32,
            };
            const CaptionMeasure = struct {
                provider: TextMetricsProvider,
                style: *const cascade.Computed,
                pub fn advance64(self: CaptionMeasure, text: []const u8) !u32 {
                    return (try OwnedContainedIntro.shape(self.provider, self.style.*, text)).width;
                }
            };
            fn safeCaption(s: cascade.Style) bool {
                return (s.display orelse .block) == .block and (s.position orelse .static) == .static and
                    (s.white_space orelse .normal) == .normal and (s.text_wrap_mode orelse .wrap) == .wrap and
                    (s.text_wrap_style orelse .auto) == .auto and (s.overflow_wrap orelse .normal) != .anywhere and
                    (s.text_align orelse .start) == .start and zeroIntrinsicPadding(s) and zeroRowMargins(s) and
                    unchangedTextAxis(s) and s.width == null and s.min_width == null and s.max_width == null and
                    (s.overflow_x orelse .visible) == .visible and (s.overflow_y orelse .visible) == .visible;
            }
            noinline fn inspectSearchVideoSource(
                owned: std.mem.Allocator,
                scratch: std.mem.Allocator,
                doc: dom.Document,
                indexes: []const NodeInfo,
                sheet: *const cascade.Program,
                shell: ImpliedShell,
                parent: cascade.Computed,
                browser_frame: u16,
                frame_children: [2]u16,
                overlay_at: u16,
                editor_record: Editor,
                provider: TextMetricsProvider,
                prefs: Preferences,
                options: layout.Options,
            ) !NativePreview {
                const toolbar = frame_children[0];
                const viewport_shell = frame_children[1];
                const panel_source = try scanChild(doc, viewport_shell, "div");
                const inner = try scanChild(doc, panel_source, "div");
                const body = exactChildren(doc, inner, &.{ "h1", "p", "div" }) catch {
                    const base_css = try naturalShape(owned, scratch, doc, indexes, sheet, shell, editor_record.child, parent);
                    const outer_pad = try scanChild(doc, editor_record.child, "div");
                    const pad_css = try naturalShape(owned, scratch, doc, indexes, sheet, shell, outer_pad, base_css);
                    const cap_at = try scanChild(doc, outer_pad, "div");
                    const cap_style = try naturalShape(owned, scratch, doc, indexes, sheet, shell, cap_at, pad_css);
                    const joint_css = try naturalShape(owned, scratch, doc, indexes, sheet, shell, editor_record.content_layout, cap_style);
                    const wrap_css = try naturalShape(owned, scratch, doc, indexes, sheet, shell, editor_record.preview, joint_css);
                    const browser_css = try naturalShape(owned, scratch, doc, indexes, sheet, shell, browser_frame, wrap_css);
                    const editor_css = try naturalShape(owned, scratch, doc, indexes, sheet, shell, editor_record.editor, joint_css);
                    return inspectConferenceVideoSource(owned, scratch, doc, indexes, sheet, shell, browser_css, wrap_css, browser_frame, toolbar, viewport_shell, panel_source, inner, pad_css, cap_style, joint_css, editor_css, editor_record, overlay_at, prefs, options);
                };
                const content = try scanChild(doc, body[2], "div");
                const pair = try exactChildren(doc, content, &.{ "form", "section" });
                const source = @import("contained_search_source.zig");
                const proof = try source.bind(SearchSourceReader{ .doc = doc, .indexes = indexes, .len = doc.nodes.len }, content, pair[0], pair[1]);
                const title_list = try exactChildren(doc, pair[1], &.{ "h2", "div" });
                const listing = title_list[1];
                const asset_contract = @import("contained_video_assets.zig");
                const assets = try owned.alloc(SearchAsset, 32);
                var row_sources: [32][5]u16 = undefined;
                var seen: usize = 0;
                for (doc.nodes[@as(usize, listing) + 1 ..], @as(usize, listing) + 1..) |item, at| {
                    if (!isDescendant(doc, at, listing)) break;
                    if (item.parent != listing) continue;
                    if (item.kind != .element or !dom.eq(item.value, "div") or seen == 32) return hold;
                    const row: u16 = @intCast(at);
                    const items = try exactChildren(doc, row, &.{ "a", "a", "button" });
                    if (@as(usize, items[0]) + 1 < doc.nodes.len and isDescendant(doc, @as(usize, items[0]) + 1, items[0])) return hold;
                    const labels = try exactChildren(doc, items[1], &.{ "h3", "p" });
                    const controls = try exactChildren(doc, items[2], &.{ "svg", "svg" });
                    const ring = try scanChild(doc, controls[0], "circle");
                    const icon = try scanChild(doc, controls[1], "path");
                    const outline_path = tailSvgAttribute(doc, indexes, icon, "d") orelse return hold;
                    try svg_shapes.validatePath(outline_path);
                    const asset = try asset_contract.bind(.{
                        .row = row,
                        .thumbnail = items[0],
                        .action = items[1],
                        .actual_thumb_parent = doc.nodes[items[0]].parent orelse return hold,
                        .actual_action_parent = doc.nodes[items[1]].parent orelse return hold,
                        .inline_source = tailSvgAttribute(doc, indexes, items[0], "style") orelse return hold,
                        .thumbnail_href = tailSvgAttribute(doc, indexes, items[0], "href") orelse return hold,
                        .action_href = tailSvgAttribute(doc, indexes, items[1], "href") orelse return hold,
                        .media_link_hidden_to_ax = dom.eq(tailSvgAttribute(doc, indexes, items[0], "aria-hidden") orelse "", "true"),
                        .thumbnail_tabindex_negative = dom.eq(tailSvgAttribute(doc, indexes, items[0], "tabindex") orelse "", "-1"),
                    });
                    archive_trace("Search-video live row={d} action={d} labels={any} real-assets-owner={d} href preserved, resource={s} ring={d}, unclipped-vector-source={d}\n", .{
                        row, asset.related_action, labels, asset.source, asset.local_path, ring, icon,
                    });
                    assets[seen] = .{ .source = asset, .ring = ring, .icon = icon };
                    row_sources[seen] = .{ row, items[0], items[1], items[2], labels[0] };
                    seen += 1;
                }
                if (seen == 0) return hold;
                archive_trace("Search-video source compound frame={d} toolbar={d} scrollport={d} content={d} form={d} explicit-label={d} vector={d} input={d} actual-image-rows={d}; measured owner/active capture pending\n", .{
                    browser_frame, toolbar, panel_source, inner, proof.form, proof.label, proof.svg_path, proof.input, seen,
                });
                var search_css: std.heap.ArenaAllocator = .init(scratch);
                defer search_css.deinit();
                const styles = search_css.allocator();
                const base = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, editor_record.child, &parent);
                const pad_owner = try scanChild(doc, editor_record.child, "div");
                const pad_cs = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, pad_owner, base);
                const cap_owner = try scanChild(doc, pad_owner, "div");
                const cap_cs = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, cap_owner, pad_cs);
                const joint = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, editor_record.content_layout, cap_cs);
                const editor_cs = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, editor_record.editor, joint);
                const wrap = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, editor_record.preview, joint);
                const browser = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, browser_frame, wrap);
                const toolbar_cs = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, toolbar, browser);
                const viewport_cs = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, viewport_shell, browser);
                const panel = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, panel_source, viewport_cs);
                const canvas = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, inner, panel);
                const bar_fx = toolbar_cs.style.backdrop_filter orelse return hold;
                const bar_shadow = toolbar_cs.style.box_shadow orelse return hold;
                if (bar_shadow != .exterior) return hold;
                const ring = bar_shadow.exterior;
                if (ring.source_slots < 2 or @popCount(ring.live_source_mask) != 1 or
                    ring.x.magnitude != 0 or ring.y.magnitude != 0 or ring.blur.magnitude != 0 or
                    ring.spread.unit != .px or ring.spread.magnitude <= 0 or ring.spread.magnitude > 64 or
                    ring.spread.magnitude != @trunc(ring.spread.magnitude) or ring.color.a == 0) return hold;
                if (browser.style.position != .relative or browser.style.overflow_x != .hidden or browser.style.overflow_y != .hidden or
                    toolbar_cs.style.position != .absolute or !previewZeroInset(toolbar_cs.style.top) or toolbar_cs.style.overflow_x != .hidden or
                    !isAutoPositionInset(toolbar_cs.style.bottom) or hasTranslation(toolbar_cs.style) or bar_fx != .blur_saturate or
                    panel.style.overflow_x != .hidden or panel.style.overflow_y != .auto or canvas.style.content_visibility != .auto)
                    return error.UnprovedContainedSearchViewport;
                const nav_plate = try scanChild(doc, toolbar, "div");
                const nav_css = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, nav_plate, toolbar_cs);
                const nav = try scanChild(doc, nav_plate, "div");
                const nav_row = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, nav, nav_css);
                const secure_icon: u16 = nav + 1;
                if (secure_icon >= doc.nodes.len or doc.nodes[secure_icon].parent != nav or !dom.eq(doc.nodes[secure_icon].value, "svg")) return hold;
                const secure_css = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, secure_icon, nav_row);
                const secure_size = try exactPreviewSvgSize(indexes[secure_icon].element.?, secure_css.style);
                const secure_ink = try attachBlockSvgPictureWithFill(owned, scratch, doc, indexes, secure_icon, secure_css.*, nav_row.style.color, sheet, .{
                    .x = 0,
                    .y = 0,
                    .width = @floatFromInt(secure_size[0]),
                    .height = @floatFromInt(secure_size[1]),
                });
                if (secure_ink.count != 1 or secure_ink.paths[0].rule != .evenodd) return hold;
                const nav_clip = try previewPx(toolbar_cs.style.height);
                const panel_h = try previewPx(panel.style.height);
                if (nav_clip > panel_h) return hold;
                const h1 = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, body[0], canvas);
                const subtitle = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, body[1], canvas);
                const contents_css = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, body[2], canvas);
                const column_css = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, content, contents_css);
                const form_css = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, proof.form, column_css);
                const label_css = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, proof.label, form_css);
                const holder_css = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, proof.holder, form_css);
                const icon_css = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, proof.icon, holder_css);
                const svg_css = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, proof.svg, icon_css);
                const input_generated = try styles.create(GeneratedBoxes);
                input_generated.* = .{ .owned_placeholder_form = proof.form };
                const input = try computeScopedSubjectAffine(sheet, doc, indexes, proof.input, holder_css.*, owned, scratch, shell, input_generated, null, .ordinary, null, false, .{});
                if (input_generated.active() or input_generated.first_letter != null or indexes[proof.input].attrs.hidden)
                    return error.UnprovedContainedPlaceholderOwner;
                const placeholder_style = input_generated.placeholder orelse return error.UnprovedContainedPlaceholderStyle;
                const input_h = try previewPx(input.style.height);
                const icon_width = try previewPx(svg_css.style.width);
                const svg_height_attr = tailSvgAttribute(doc, indexes, proof.svg, "height") orelse return hold;
                const svg_font_size = svg_css.font_px;
                if (!std.math.isFinite(svg_font_size) or svg_font_size <= 0 or svg_font_size > 128 or @floor(svg_font_size * 64) != svg_font_size * 64 or
                    !dom.eq(svg_height_attr, "1em") or svg_css.style.height != null) return hold;
                if (doc.nodes[proof.svg_path].parent != proof.svg) return hold;
                const icon_path = tailSvgAttribute(doc, indexes, proof.svg_path, "d") orelse return hold;
                try svg_shapes.validatePath(icon_path);
                if (label_css.style.position != .absolute or label_css.style.overflow_x != .hidden or label_css.style.overflow_y != .hidden or
                    label_css.style.clip != .empty_rect or holder_css.style.position != .relative or icon_css.style.position != .absolute or
                    icon_css.style.pointer_events != .none or !previewZeroInset(icon_css.style.left) or
                    !previewZeroInset(icon_css.style.top) or !previewZeroInset(icon_css.style.bottom) or icon_css.style.align_items != .center or
                    (input.style.position orelse .static) != .static or input.style.width == null or input.style.width.? != .percent or input.style.width.?.percent != 100 or
                    input.style.box_sizing != .border_box) return error.UnprovedContainedSearchFormStyle;
                const list_fit = @import("contained_preview_list.zig");
                const rows = try owned.alloc(list_fit.Row, seen);
                const row_placed = try owned.alloc(list_fit.UsedRow, seen);
                const responsive_caption = prefs.react_archive_desktop_1024 and I.exactReactInitial(prefs, options);
                const caption_sources: []SearchCaption = if (responsive_caption) try styles.alloc(SearchCaption, seen) else &.{};
                const sect = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, pair[1], column_css);
                const heading = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, title_list[0], sect);
                const listing_css = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, listing, sect);
                const lc = try mapFlexRow(listing_css.style);
                if (lc.direction != .column or lc.wrap or !listRowNeutral(listing_css.style)) return hold;
                const hed = try searchVideoText(doc, title_list[0]);
                const title_width = (try OwnedContainedIntro.shape(provider, heading.*, hed)).width;
                var max_label_path: u32 = title_width;
                for (row_sources[0..seen], rows, 0..) |sources, *input_row, ordinal| {
                    const row_css = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, sources[0], listing_css);
                    const row_axes = try mapFlexRow(row_css.style);
                    if (row_axes.direction != .row or row_axes.wrap or row_axes.alignment != .center or !listRowNeutral(row_css.style)) return hold;
                    const art = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, sources[1], row_css);
                    const label_node = sources[2];
                    const word = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, label_node, row_css);
                    const save = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, sources[3], row_css);
                    const captions = try exactChildren(doc, label_node, &.{ "h3", "p" });
                    const head = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, captions[0], word);
                    const detail = try borrowChapterStyle(styles, owned, scratch, doc, indexes, sheet, shell, captions[1], word);
                    if (!listFixedRowMember(art.style) or !listFixedRowMember(save.style) or !listRowNeutral(word.style) or
                        (word.style.flex_grow orelse 0) != 1 or (word.style.flex_basis orelse .auto) != .percent or
                        word.style.flex_basis.?.percent != 0 or word.style.flex_direction != .column or
                        art.style.overflow_x != .hidden or art.style.overflow_y != .hidden) return hold;
                    const head_text = try searchVideoText(doc, captions[0]);
                    const detail_text = try searchVideoText(doc, captions[1]);
                    const head_width = (try OwnedContainedIntro.shape(provider, head.*, head_text)).width;
                    const detail_width = (try OwnedContainedIntro.shape(provider, detail.*, detail_text)).width;
                    const minimum = if (responsive_caption) actual: {
                        if (!safeCaption(head.style) or !safeCaption(detail.style)) return error.UnprovedSearchCaption;
                        const metrics: [2]CaptionMeasure = .{ .{ .provider = provider, .style = head }, .{ .provider = provider, .style = detail } };
                        const width = @max(try SearchCaptionFit.minContent(metrics[0], head_text), try SearchCaptionFit.minContent(metrics[1], detail_text));
                        caption_sources[ordinal] = .{ .label = label_node, .child = captions, .text = .{ head_text, detail_text }, .metrics = metrics, .minimum = width };
                        break :actual width;
                    } else @max(head_width, detail_width);
                    const art_inline = try previewPx(art.style.width);
                    const ratio = art.style.aspect_ratio orelse return hold;
                    if (ratio != .ratio or ratio.ratio.content_basis or ratio.ratio.wide == 0 or ratio.ratio.tall == 0 or
                        ratio.ratio.wide > std.math.maxInt(u16) or ratio.ratio.tall > std.math.maxInt(u16)) return hold;
                    const area = @as(u64, art_inline) * ratio.ratio.tall;
                    if (@rem(area, ratio.ratio.wide) != 0) return hold;
                    const art_block = std.math.cast(i32, @divExact(area, ratio.ratio.wide)) orelse return hold;
                    const save_width = try previewPx(save.style.width);
                    const save_height = try previewPx(save.style.height);
                    max_label_path = @max(max_label_path, art_inline + save_width + minimum + 128 * row_axes.column_gap);
                    input_row.* = .{
                        .source = sources[0],
                        .art_source = sources[1],
                        .label_source = sources[2],
                        .button_source = sources[3],
                        .art_inline = @intCast(art_inline),
                        .art_ratio_wide = @intCast(ratio.ratio.wide),
                        .art_ratio_tall = @intCast(ratio.ratio.tall),
                        // Background artwork support is clipped to its whole art
                        // box; this is not a claim about decoded image dimensions.
                        .thumbnail_inline = @intCast(art_inline),
                        .thumbnail_block = art_block,
                        .label_max = @intCast(@max(head_width, detail_width)),
                        .label_struts = .{ @intCast(try authoredStrut(head.*)), @intCast(try authoredStrut(detail.*)) },
                        .label_gap = @intCast((word.style.row_gap orelse 0) * 64),
                        .action_inline = @intCast(save_width),
                        .action_block = @intCast(save_height),
                        .gap = @intCast(row_axes.column_gap * 64),
                    };
                }
                const around = try rowPadding(pad_cs.style);
                const wrap_pad = try rowPadding(wrap.style);
                const content_pad = try rowPadding(contents_css.style);
                const outer_min = (wrap_pad.left + wrap_pad.right + content_pad.left + content_pad.right) * 64 + max_label_path;
                const editor_min = editor_record.editor_min_upper orelse return error.UnprovedContainedPreviewIntrinsic;
                const join_inline = std.math.sub(u32, editor_record.authored_outer_inline.border_inline_64, (around.left + around.right) * 64) catch return hold;
                if (!previewDefiniteFlexBasis(joint.style) or !previewDefiniteFlexBasis(editor_cs.style) or !previewDefiniteFlexBasis(wrap.style) or
                    editor_record.row.wrap or editor_record.row.alignment != .center or editor_record.row.direction != .row or
                    !zeroIntrinsicPadding(joint.style) or !zeroIntrinsicPadding(editor_cs.style) or
                    hasPhysicalBorder(joint.style) or hasPhysicalBorder(editor_cs.style) or hasPhysicalBorder(wrap.style) or
                    hasPhysicalBorder(browser.style) or hasPhysicalBorder(panel.style))
                    return error.UnprovedContainedSearchViewport;
                const exact = if (prefs.react_archive_desktop_1024) (editor_record.editor_min_exact orelse return error.UnprovedContainedPreviewIntrinsic) else null;
                const used = try @import("contained_preview.zig").flexPreviewWithEditorMinimum(.{
                    .joined_source = editor_record.content_layout,
                    .editor_source = editor_record.editor,
                    .wrap_source = editor_record.preview,
                    .panel_source = panel_source,
                    .inner_source = inner,
                    .overlay_source = overlay_at,
                    .epoch = 1,
                    .offered_inline64 = @intCast(join_inline),
                    .direction = .row,
                    .gap64 = @intCast(editor_record.row.column_gap * 64),
                    .editor_block64 = @intCast(editor_record.editor_border_block),
                    .editor_margin64 = try previewEdges(editor_cs.style),
                    .wrapper_margin64 = try previewEdges(wrap.style),
                    .wrapper_padding64 = .{ .top = @intCast(wrap_pad.top * 64), .right = @intCast(wrap_pad.right * 64), .bottom = @intCast(wrap_pad.bottom * 64), .left = @intCast(wrap_pad.left * 64) },
                    .panel_cap64 = @intCast(try OwnedContainedIntro.cap(panel.style)),
                    .panel_block64 = @intCast(panel_h),
                    .editor_min64 = @intCast(editor_min),
                    .wrapper_min64 = @intCast(outer_min),
                    .scope_proved = true,
                }, exact);
                const list_inline = used.panel.w - @as(i32, @intCast((content_pad.left + content_pad.right) * 64));
                if (responsive_caption) for (caption_sources, rows) |cap, *row| {
                    const offer = list_inline - row.art_inline - row.action_inline - 2 * row.gap;
                    if (offer <= 0 or cap.label != row.label_source or doc.nodes[cap.child[0]].parent != cap.label or
                        doc.nodes[cap.child[1]].parent != cap.label or cap.minimum > @as(u32, @intCast(offer))) return error.UnprovedSearchCaption;
                    row.wrapped = .{ .source = cap.label, .epoch = 1, .offer = offer, .minimum = @intCast(cap.minimum), .bands = .{
                        try SearchCaptionFit.wrap(cap.metrics[0], cap.text[0], @intCast(offer)),
                        try SearchCaptionFit.wrap(cap.metrics[1], cap.text[1], @intCast(offer)),
                    } };
                };
                const headings = try list_fit.place(.{
                    .inner = inner,
                    .heading = title_list[0],
                    .list = listing,
                    .live_epoch = 1,
                    .measured_epoch = 1,
                    .inner_inline = list_inline,
                    .margins = .{},
                    .heading_strut = @intCast(try authoredStrut(heading.*)),
                    .heading_after = (try resolveMargin(heading.style.margin_bottom, 0, null)) * 64,
                    .gap = @intCast(lc.row_gap * 64),
                    .heading_max = @intCast(title_width),
                }, rows, row_placed);
                const form_pad = try rowPadding(form_css.style);
                const icon_pad = try rowPadding(icon_css.style);
                const in_pad = try rowPadding(input.style);
                const head_w = (try OwnedContainedIntro.shape(provider, h1.*, try searchVideoText(doc, body[0]))).width;
                const desc_w = (try OwnedContainedIntro.shape(provider, subtitle.*, try searchVideoText(doc, body[1]))).width;
                if (@max(head_w, desc_w) > @as(u32, @intCast(used.panel.w)) - (content_pad.left + content_pad.right) * 64) return hold;
                const fit = @import("contained_search_preview.zig");
                const sample: fit.Measurement = .{ .epoch = 1, .scrollport_source = panel_source, .panel_width = used.panel.w };
                const search = try fit.place(.{
                    .form = proof.form,
                    .label = proof.label,
                    .holder = proof.holder,
                    .icon_shell = proof.icon,
                    .svg = proof.svg,
                    .input = proof.input,
                    .section = proof.section,
                    .label_bound = true,
                    .label_ink_clipped = true,
                    .icon_pointer_inert = true,
                    .input_is_editable_text = true,
                }, sample, .{ .current_active = sample }, .{
                    .panel_width = used.panel.w,
                    .panel_height = used.panel.h,
                    .inner_margin_top = (try resolveMargin(canvas.style.margin_top, 0, null)) * 64,
                    .heading_height = @intCast(try authoredStrut(h1.*)),
                    .heading_after = (try resolveMargin(h1.style.margin_bottom, 0, null)) * 64,
                    .subheading_height = @intCast(try authoredStrut(subtitle.*)),
                    .subheading_after = (try resolveMargin(subtitle.style.margin_bottom, 0, null)) * 64,
                    .search_top_margin = (try resolveMargin(column_css.style.margin_top, 0, null)) * 64,
                    .section_remainder = headings.inner_block,
                    .content_bottom_padding = @intCast(content_pad.bottom * 64),
                    .content_left_padding = @intCast(content_pad.left * 64),
                    .content_right_padding = @intCast(content_pad.right * 64),
                    .label_inline = @intCast(try previewPx(label_css.style.width)),
                    .label_block = @intCast(try previewPx(label_css.style.height)),
                    .label_margin = .{ (try resolveMargin(label_css.style.margin_left, 0, null)) * 64, (try resolveMargin(label_css.style.margin_top, 0, null)) * 64 },
                    .form_top_padding = @intCast(form_pad.top * 64),
                    .form_bottom_padding = @intCast(form_pad.bottom * 64),
                    .form_after = (try resolveMargin(form_css.style.margin_bottom, 0, null)) * 64,
                    .input_height = @intCast(input_h),
                    .input_inline_leading_padding = @intCast(in_pad.left * 64),
                    .icon_inline_leading_padding = @intCast(icon_pad.left * 64),
                    .icon_size = .{ @intCast(icon_width), @intFromFloat(svg_font_size * 64) },
                }, 0);
                const placeholder = try measurePlaceholderInk(owned, doc, proof, placeholder_style.*, in_pad, search.input, provider);
                const editor_shadow = editor_cs.style.box_shadow orelse return hold;
                const browser_shadow = browser.style.box_shadow orelse return hold;
                if (editor_shadow != .exterior_pair or browser_shadow != .exterior_pair or
                    !previewConfinedInk(pad_cs.style) or !previewConfinedInk(cap_cs.style) or !previewConfinedInk(joint.style) or !previewConfinedInk(wrap.style) or
                    !previewConfinedInk(canvas.style) or panel.style.clip_path != null or (panel.style.opacity orelse 1) != 1)
                    return error.UnprovedContainedSearchViewport;
                const outer_block = @as(i64, around.top + around.bottom) * 64 + editor_record.demo_before + editor_record.demo_after + used.joined_block64;
                if (outer_block <= 0 or outer_block > layout.max_viewport_axis * 64 or editor_record.demo_before < 0) return hold;
                archive_trace("Search-video measured owner={d} panel={any} form={any} input={any} icon={any} activeBlock64={d} real-scroll-extent64={d} backdrop={any}\n", .{
                    browser_frame, used.panel, search.form, search.input, search.icon, search.inner_content_height, search.max_scroll, bar_fx,
                });
                return .{
                    .joined = used,
                    .outer_block_64 = @intCast(outer_block),
                    .joined_dx = @intCast(around.left * 64),
                    .joined_dy = @as(i32, @intCast(around.top * 64)) + editor_record.demo_before,
                    .overlay_source = overlay_at,
                    .ring_source = assets[0].ring,
                    .filter_source = panel_source,
                    .filter = null,
                    .panel_clip_source = panel_source,
                    .layers_editor = editor_shadow.exterior_pair,
                    .layers_panel = browser_shadow.exterior_pair,
                    .search = .{
                        .root = browser_frame,
                        .toolbar = toolbar,
                        .toolbar_filter = bar_fx,
                        .toolbar_ring = ring,
                        .toolbar_block_64 = nav_clip,
                        .toolbar_picture = secure_ink,
                        .content = inner,
                        .form = proof,
                        .layout = search,
                        .placeholder = placeholder,
                        .assets = assets[0..seen],
                        .icon_path = icon_path,
                        .rows = row_placed,
                    },
                };
            }

            // Source reuse/roster proof is unchanged. The computed
            // records have a bounded chapter-local lifetime, but they do
            // not all need to remain live on the process stack.
            noinline fn borrowChapterStyle(storage: std.mem.Allocator, owned: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, at: u16, inherited: *const cascade.Computed) !*const cascade.Computed {
                const result = try storage.create(cascade.Computed);
                result.* = try naturalShape(owned, scratch, doc, indexes, sheet, shell, at, inherited.*);
                return result;
            }

            fn measurePlaceholderInk(
                owned: std.mem.Allocator,
                doc: dom.Document,
                proof: @import("contained_search_source.zig").Owned,
                cs: cascade.Computed,
                pad: layout.Insets,
                input: @import("contained_preview.zig").Rect,
                provider: TextMetricsProvider,
            ) !NativePlaceholder {
                const err = error.UnprovedContainedPlaceholderOwner;
                if (doc.nodes[proof.input].parent != proof.holder or doc.nodes[proof.label].parent != proof.form or
                    !isDescendant(doc, proof.holder, proof.form) or proof.placeholder.len == 0 or proof.placeholder.len > 64 or
                    cs.font_px != 15 or weightFor(cs) != 400) return err;
                const glyphs = try owned.alloc(PositionedAsciiGlyph, proof.placeholder.len);
                const shape = provider.position_archive_placeholder_ink orelse return err;
                const face = shape(provider.ctx, .{
                    .text = proof.placeholder,
                    .font_px = cs.font_px,
                    .weight = weightFor(cs),
                    .family = cs.style.font_family,
                    .measure_positioned_inline_ink = true,
                }, glyphs) orelse return err;
                const ink = face.positioned_inline_ink orelse return err;
                const line = try metricsWithLineHeight(cs, face);
                const above = ((face.ascent_64 + 32) / 64) * 64;
                const below = ((face.descent_64 + 32) / 64) * 64;
                if (above + below > line.advanceY()) return err;
                const baseline = above + ((line.advanceY() - above - below) / 128) * 64;
                var advance: u32 = 0;
                for (glyphs) |g| {
                    if (g.layout_advance_64 == 0 or g.substitute_glyph != 0) return err;
                    advance += g.layout_advance_64;
                }
                const placed = try @import("owned_search_placeholder.zig").place(input, .{
                    .input_source = proof.input,
                    .owner_form = proof.form,
                    .label_source = proof.label,
                    .author_present = true,
                    .empty_value = true,
                    .shown = true,
                    .independently_shaped = true,
                    .line_block = @intCast(line.advanceY()),
                    .baseline = @intCast(baseline),
                    .advance = @intCast(advance),
                    .ink_above = @intCast(ink.above),
                    .ink_below = @intCast(ink.below),
                    .ink_right = @intCast(ink.right),
                    .left_pad = @intCast(pad.left * 64),
                    .right_pad = @intCast(pad.right * 64),
                });
                const color = cs.style.color orelse return err;
                archive_trace("Search generated placeholder actual input={d} label={d} style={any} line={any} inkHull={any} baseline={d}; empty value stays empty\n", .{
                    proof.input, proof.label, color, placed.line, placed.conservative_ink, placed.baseline,
                });
                return .{ .input = proof.input, .form = proof.form, .label = proof.label, .source_text = proof.placeholder, .glyphs = glyphs, .color = color, .placed = placed };
            }

            fn searchVideoText(doc: dom.Document, source: u16) ![]const u8 {
                const at = @as(usize, source) + 1;
                if (at >= doc.nodes.len or doc.nodes[at].kind != .text or doc.nodes[at].parent != source or
                    (at + 1 < doc.nodes.len and isDescendant(doc, at + 1, source))) return hold;
                const text = doc.nodes[at].value;
                if (text.len == 0 or text.len > 160 or text[0] == ' ' or text[text.len - 1] == ' ' or std.mem.indexOf(u8, text, "  ") != null)
                    return hold;
                for (text) |c| if (c < ' ' or c > '~') return hold;
                return text;
            }

            /// When an authored second demo is a real list, inspect its actual row
            /// roster through the same native CSS, text, SVG, and filter owners.
            /// No classification of current viewport relevance comes from here.
            pub noinline fn inspectRepeatedPreview(owned: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, parent: cascade.Computed, editor_record: Editor, provider: TextMetricsProvider, prefs: Preferences, options: layout.Options) !NativePreview {
                const base = try naturalShape(owned, scratch, doc, indexes, sheet, shell, editor_record.child, parent);
                const shell_id = try scanChild(doc, editor_record.child, "div");
                const shell_cs = try naturalShape(owned, scratch, doc, indexes, sheet, shell, shell_id, base);
                const pair_id = try scanChild(doc, shell_id, "div");
                const pair_cs = try naturalShape(owned, scratch, doc, indexes, sheet, shell, pair_id, shell_cs);
                const joined = try naturalShape(owned, scratch, doc, indexes, sheet, shell, editor_record.content_layout, pair_cs);
                const card = try naturalShape(owned, scratch, doc, indexes, sheet, shell, editor_record.editor, joined);
                const wrapper = try naturalShape(owned, scratch, doc, indexes, sheet, shell, editor_record.preview, joined);
                const wrapper_children = try two(doc, editor_record.preview);
                const overlay_at = wrapper_children[1];
                var overlay_boxes: GeneratedBoxes = .{};
                const overlay = try computeScopedSubjectAffine(sheet, doc, indexes, overlay_at, wrapper, owned, scratch, shell, &overlay_boxes, null, .ordinary, null, false, .{ .inspect_owned_identity_context = true });
                const transform = overlay.style.transform orelse return hold;
                if (!transform.identity_context or !transform.enabled or overlay_boxes.active() or overlay_boxes.first_letter != null or
                    indexes[overlay_at].attrs.hidden or (overlay.style.opacity orelse 1) != 0 or overlay.style.pointer_events != .none or
                    overlay.style.position != .absolute or overlay.style.animation_effect == .possible or
                    !previewZeroInset(overlay.style.top) or !previewZeroInset(overlay.style.right) or !previewZeroInset(overlay.style.bottom) or !previewZeroInset(overlay.style.left) or
                    (@as(usize, overlay_at) + 1 < doc.nodes.len and isDescendant(doc, @as(usize, overlay_at) + 1, overlay_at))) return hold;
                const panel_id = wrapper_children[0];
                if (exactChildren(doc, panel_id, &.{ "div", "div" })) |frame_children| {
                    return inspectSearchVideoSource(owned, scratch, doc, indexes, sheet, shell, parent, panel_id, frame_children, overlay_at, editor_record, provider, prefs, options);
                } else |_| {}
                const panel = try naturalShape(owned, scratch, doc, indexes, sheet, shell, panel_id, wrapper);
                const inner_id = try scanChild(doc, panel_id, "div");
                const inner = try naturalShape(owned, scratch, doc, indexes, sheet, shell, inner_id, panel);
                if (inner.style.content_visibility != .auto or panel.style.overflow_x != .hidden or panel.style.overflow_y != .auto) return hold;
                const margin_id = try scanChild(doc, inner_id, "div");
                const margin = try naturalShape(owned, scratch, doc, indexes, sheet, shell, margin_id, inner);
                const section_id = try scanChild(doc, margin_id, "section");
                const section = try naturalShape(owned, scratch, doc, indexes, sheet, shell, section_id, margin);
                const children = try exactChildren(doc, section_id, &.{ "h2", "div" });
                const title = try naturalShape(owned, scratch, doc, indexes, sheet, shell, children[0], section);
                const title_source = try OwnedContainedIntro.sourceText(doc, @as(usize, children[0]) + 1, children[0]);
                const measured_title = try OwnedContainedIntro.shape(provider, title, title_source.raw);
                const list = try naturalShape(owned, scratch, doc, indexes, sheet, shell, children[1], section);
                const list_row = try mapFlexRow(list.style);
                if (list_row.direction != .column or list_row.wrap or list_row.row_gap > 128) return hold;
                if (section.style.position != .relative or
                    !isAutoPositionInset(section.style.left) or !isAutoPositionInset(section.style.right) or
                    !isAutoPositionInset(section.style.top) or !isAutoPositionInset(section.style.bottom) or
                    !zeroRowMargins(section.style) or !zeroIntrinsicPadding(section.style) or hasPhysicalBorder(section.style) or
                    !listRowNeutral(list.style) or !zeroIntrinsicPadding(margin.style) or hasPhysicalBorder(margin.style) or
                    !zeroIntrinsicPadding(inner.style) or hasPhysicalBorder(inner.style)) return hold;
                const list_fit = @import("contained_preview_list.zig");
                const inputs = try owned.alloc(list_fit.Row, 32);
                const material = try owned.alloc(RepeatedMaterial, 32);
                const heading_block = try authoredStrut(title);
                const heading_after = try resolveMargin(title.style.margin_bottom, 0, null);
                if (heading_after < 0) return hold;
                const shell_edges = try previewEdges(margin.style);
                if (shell_edges.top < 0 or shell_edges.bottom < 0) return hold;
                const panel_h = try previewPx(panel.style.height);
                const list_id = children[1];
                var rows_seen: usize = 0;
                var intrinsic_inline: u32 = measured_title.width;
                for (doc.nodes[@as(usize, list_id) + 1 ..], @as(usize, list_id) + 1..) |node, i| {
                    if (!isDescendant(doc, i, list_id)) break;
                    if (node.parent != list_id) continue;
                    if (node.kind != .element or !dom.eq(node.value, "div") or rows_seen == 32) return hold;
                    const source: u16 = @intCast(i);
                    const line = try naturalShape(owned, scratch, doc, indexes, sheet, shell, source, list);
                    const horizontal = try mapFlexRow(line.style);
                    if (horizontal.direction != .row or horizontal.wrap or horizontal.alignment != .center or
                        !listRowNeutral(line.style)) return hold;
                    const members = try exactChildren(doc, source, &.{ "a", "a", "button" });
                    const art = try naturalShape(owned, scratch, doc, indexes, sheet, shell, members[0], line);
                    const text = try naturalShape(owned, scratch, doc, indexes, sheet, shell, members[1], line);
                    const button = try naturalShape(owned, scratch, doc, indexes, sheet, shell, members[2], line);
                    if (!listFixedRowMember(art.style) or !listFixedRowMember(button.style) or
                        art.style.display != .flex or art.style.height != null or art.style.min_height != null or art.style.max_height != null or
                        art.style.align_items != .center or art.style.justify_content != .center or
                        (art.style.flex_direction orelse .row) != .column or art.style.overflow_x != .hidden or
                        text.style.width != null or text.style.max_width != null or text.style.min_width != null or text.style.height != null or
                        (text.style.flex_grow orelse 0) != 1 or (text.style.flex_shrink orelse 1) != 1 or
                        (text.style.flex_basis orelse .auto) != .percent or text.style.flex_basis.?.percent != 0 or
                        text.style.display != .flex or text.style.flex_direction != .column or !listRowNeutral(text.style))
                        return hold;
                    const text_children = try exactChildren(doc, members[1], &.{ "h3", "p" });
                    const top = try naturalShape(owned, scratch, doc, indexes, sheet, shell, text_children[0], text);
                    const bottom = try naturalShape(owned, scratch, doc, indexes, sheet, shell, text_children[1], text);
                    const first = try OwnedContainedIntro.sourceText(doc, @as(usize, text_children[0]) + 1, text_children[0]);
                    const second = try OwnedContainedIntro.sourceText(doc, @as(usize, text_children[1]) + 1, text_children[1]);
                    const first_w = (try OwnedContainedIntro.shape(provider, top, first.raw)).width;
                    const second_w = (try OwnedContainedIntro.shape(provider, bottom, second.raw)).width;
                    if (isDescendant(doc, @as(usize, first.node) + 1, first.parent) or
                        isDescendant(doc, @as(usize, second.node) + 1, second.parent) or
                        !listRowNeutral(top.style) or !listRowNeutral(bottom.style)) return hold;
                    const ratio = art.style.aspect_ratio orelse return hold;
                    if (ratio != .ratio or ratio.ratio.content_basis or ratio.ratio.wide == 0) return hold;
                    const left = try previewPx(art.style.width);
                    const action_width = try previewPx(button.style.width);
                    const action_height = try previewPx(button.style.height);
                    intrinsic_inline = @max(intrinsic_inline, left + action_width + @max(first_w, second_w) + 128 * horizontal.column_gap);

                    const svg_node = try scanChild(doc, members[0], "svg");
                    var generated: GeneratedBoxes = .{};
                    const art_svg = try computeScopedSubjectAffine(sheet, doc, indexes, svg_node, art, owned, scratch, shell, &generated, null, .ordinary, null, false, .{ .inspect_owned_ordered_filter = true });
                    if (generated.active() or generated.first_letter != null or art_svg.style.filter == null or art_svg.style.filter.? != .ordered_drop_shadow)
                        return hold;
                    const view = try exactPreviewSvgSize(indexes[svg_node].element.?, art_svg.style);
                    const art_picture = try attachBlockSvgPictureWithFill(owned, scratch, doc, indexes, svg_node, art_svg, art.style.color, sheet, .{ .x = 0, .y = 0, .width = @floatFromInt(view[0]), .height = @floatFromInt(view[1]) });
                    if (art_picture.count != 1 or art_picture.paths[0].rule != .evenodd) return hold;
                    const rings = try exactChildren(doc, members[2], &.{ "svg", "svg" });
                    const ring_style = try naturalShape(owned, scratch, doc, indexes, sheet, shell, rings[0], button);
                    const ring_source = try scanChild(doc, rings[0], "circle");
                    _ = try naturalShape(owned, scratch, doc, indexes, sheet, shell, ring_source, ring_style);
                    if (ring_style.style.position != .absolute) return hold;
                    const control = try naturalShape(owned, scratch, doc, indexes, sheet, shell, rings[1], button);
                    const dimensions = try exactPreviewSvgSize(indexes[rings[1]].element.?, control.style);
                    const control_picture = try attachBlockSvgPictureWithFill(owned, scratch, doc, indexes, rings[1], control, button.style.color, sheet, .{ .x = 0, .y = 0, .width = @floatFromInt(dimensions[0]), .height = @floatFromInt(dimensions[1]) });
                    if (control_picture.count != 1 or control_picture.paths[0].rule != .evenodd) return hold;
                    if (ratio.ratio.wide > std.math.maxInt(u16) or ratio.ratio.tall > std.math.maxInt(u16)) return hold;
                    inputs[rows_seen] = .{
                        .source = source,
                        .art_source = members[0],
                        .label_source = members[1],
                        .button_source = members[2],
                        .art_inline = @intCast(left),
                        .art_ratio_wide = @intCast(ratio.ratio.wide),
                        .art_ratio_tall = @intCast(ratio.ratio.tall),
                        .thumbnail_inline = @intCast(view[0] * 64),
                        .thumbnail_block = @intCast(view[1] * 64),
                        .label_max = @intCast(@max(first_w, second_w)),
                        .label_struts = .{ @intCast(try authoredStrut(top)), @intCast(try authoredStrut(bottom)) },
                        .label_gap = @intCast((text.style.row_gap orelse 0) * 64),
                        .action_inline = @intCast(action_width),
                        .action_block = @intCast(action_height),
                        .gap = @intCast(horizontal.column_gap * 64),
                    };
                    material[rows_seen] = .{
                        .source = source,
                        .thumbnail_source = svg_node,
                        .thumbnail = art_picture,
                        .filter = art_svg.style.filter.?.ordered_drop_shadow,
                        .ring_source = ring_source,
                        .control = control_picture,
                        .label = .{ first, second },
                    };
                    rows_seen += 1;
                    archive_trace("Repeat actual preview node={d} row={d} labels64={d}/{d} thumbnail={d} stages={d} control={d}\n", .{
                        panel_id, source, first_w, second_w, svg_node, art_svg.style.filter.?.ordered_drop_shadow.len, rings[1],
                    });
                }
                if (rows_seen == 0) return hold;
                const wrapper_pad = try rowPadding(wrapper.style);
                const around = try rowPadding(shell_cs.style);
                const join_w = std.math.sub(u32, editor_record.authored_outer_inline.border_inline_64, (around.left + around.right) * 64) catch return hold;
                if (!previewDefiniteFlexBasis(joined.style) or !previewDefiniteFlexBasis(card.style) or !previewDefiniteFlexBasis(wrapper.style) or
                    editor_record.row.wrap or editor_record.row.alignment != .center or editor_record.row.direction != .row or
                    joined.style.justify_content != null or hasPhysicalBorder(joined.style) or !zeroIntrinsicPadding(joined.style) or
                    !zeroIntrinsicPadding(card.style) or hasPhysicalBorder(card.style) or hasPhysicalBorder(wrapper.style) or hasPhysicalBorder(panel.style))
                    return hold;
                const placed = try @import("contained_preview.zig").flexPreview(.{
                    .joined_source = editor_record.content_layout,
                    .editor_source = editor_record.editor,
                    .wrap_source = editor_record.preview,
                    .panel_source = panel_id,
                    .inner_source = inner_id,
                    .overlay_source = wrapper_children[1],
                    .epoch = 1,
                    .offered_inline64 = @intCast(join_w),
                    .direction = .row,
                    .gap64 = @intCast(editor_record.row.column_gap * 64),
                    .editor_block64 = @intCast(editor_record.editor_border_block),
                    .editor_margin64 = try previewEdges(card.style),
                    .wrapper_margin64 = try previewEdges(wrapper.style),
                    .wrapper_padding64 = .{ .top = @intCast(wrapper_pad.top * 64), .right = @intCast(wrapper_pad.right * 64), .bottom = @intCast(wrapper_pad.bottom * 64), .left = @intCast(wrapper_pad.left * 64) },
                    .panel_cap64 = @intCast(try OwnedContainedIntro.cap(panel.style)),
                    .panel_block64 = @intCast(panel_h),
                    .editor_min64 = @intCast(editor_record.editor_min_upper orelse return hold),
                    .wrapper_min64 = @as(i32, @intCast(intrinsic_inline + (wrapper_pad.left + wrapper_pad.right) * 64)) + shell_edges.left + shell_edges.right,
                    .scope_proved = true,
                });
                const placements = try owned.alloc(list_fit.UsedRow, rows_seen);
                const list_placed = try list_fit.place(.{
                    .inner = inner_id,
                    .heading = children[0],
                    .list = list_id,
                    .live_epoch = 1,
                    .measured_epoch = 1,
                    .inner_inline = placed.panel.w,
                    .margins = shell_edges,
                    .heading_strut = @intCast(heading_block),
                    .heading_max = @intCast(measured_title.width),
                    .heading_after = heading_after * 64,
                    .gap = @intCast(list_row.row_gap * 64),
                }, inputs[0..rows_seen], placements[0..rows_seen]);
                archive_trace("Repeat actual preview closure node={d} panel={any} row-count={d} active-content-block64={d}; no native paint publication\n", .{
                    panel_id, placed.panel, rows_seen, list_placed.inner_block,
                });
                for (placements[0..rows_seen]) |item| archive_trace(
                    "Repeat source row={d} art={any} icon={any} label={any} lines={any} button={any}\n",
                    .{ item.source, item.art, item.thumbnail, item.label, item.lines, item.button },
                );
                const editor_shadow = card.style.box_shadow orelse return hold;
                const panel_shadow = panel.style.box_shadow orelse return hold;
                if (editor_shadow != .exterior_pair or panel_shadow != .exterior_pair or
                    !previewConfinedInk(shell_cs.style) or !previewConfinedInk(pair_cs.style) or !previewConfinedInk(joined.style) or
                    wrapper.style.position != .relative or hasTranslation(card.style) or hasTranslation(wrapper.style) or
                    hasTranslation(panel.style) or panel.style.clip_path != null or (panel.style.opacity orelse 1) != 1)
                    return hold;
                const outer_block = @as(i64, around.top + around.bottom) * 64 + editor_record.demo_before + editor_record.demo_after + placed.joined_block64;
                if (outer_block <= 0 or outer_block > layout.max_viewport_axis * 64 or editor_record.demo_before < 0) return hold;
                return .{
                    .joined = placed,
                    .outer_block_64 = @intCast(outer_block),
                    .joined_dx = @intCast(around.left * 64),
                    .joined_dy = @as(i32, @intCast(around.top * 64)) + editor_record.demo_before,
                    .overlay_source = overlay_at,
                    .ring_source = material[0].ring_source,
                    .filter_source = material[0].thumbnail_source,
                    .filter = material[0].filter,
                    .panel_clip_source = panel_id,
                    .layers_editor = editor_shadow.exterior_pair,
                    .layers_panel = panel_shadow.exterior_pair,
                    .repeated = .{ .material = material[0..rows_seen], .placements = placements, .inner_block = list_placed.inner_block },
                };
            }

            fn listRowNeutral(s: cascade.Style) bool {
                return zeroRowMargins(s) and zeroIntrinsicPadding(s) and !hasPhysicalBorder(s) and
                    (s.order orelse 0) == 0 and (s.align_self orelse .auto) == .auto and
                    (s.direction orelse .ltr) == .ltr and s.transform == null and s.translate == null;
            }

            fn listFixedRowMember(s: cascade.Style) bool {
                return listRowNeutral(s) and s.width != null and
                    s.max_width == null and s.min_width == null and (s.flex_grow orelse 0) == 0 and
                    (s.flex_shrink orelse 1) == 1 and (s.flex_basis orelse .auto) == .auto;
            }

            pub fn previewZeroInset(v: ?cascade.Offset) bool {
                return if (v) |o| o == .px and o.px == 0 else false;
            }

            pub const Attached = struct {
                parent_source: u16,
                source_range: [2]u16,
                slot: [3]usize,
                intro: *const OwnedContainedIntro,
                local: OwnedContainedIntro.LocalCard,
                editor: Editor,
                tail_record: Tail,
                preview: NativePreview,

                pub fn register(plans: []Plan, count: *usize, state: State, parent: usize, source: u16, size: [2]u32, authored: cascade.Style, full_auto_margins_zero: bool) !usize {
                    const err = error.UnprovedContainedPreviewSource;
                    if (size[0] == 0 or size[0] % 64 != 0 or size[1] == 0 or size[1] > layout.max_viewport_axis * 64 or
                        authored.background_color != null or hasBackgroundImage(authored) or hasPhysicalBorder(authored) or
                        authored.box_shadow != null or authored.hasCornerPaint() or !zeroIntrinsicPadding(authored) or
                        (authored.position orelse .static) != .static or hasTranslation(authored) or authored.transform != null or
                        (authored.opacity orelse 1) != 1 or authored.filter != null or authored.z_index != null or
                        (!zeroRowMargins(authored) and !(full_auto_margins_zero and
                            marginIsAuto(authored.margin_left) and marginIsAuto(authored.margin_right) and
                            cascade.MarginLength.isZero(authored.margin_top) and cascade.MarginLength.isZero(authored.margin_bottom))))
                        return err;
                    var carrier = authored;
                    carrier.width = .{ .px = size[0] / 64 };
                    carrier.max_width = null;
                    carrier.min_width = null;
                    carrier.height = null;
                    carrier.min_height = null;
                    carrier.max_height = null;
                    carrier.display = .block;
                    if (full_auto_margins_zero) {
                        carrier.margin_left = null;
                        carrier.margin_right = null;
                    }
                    carrier.box_sizing = .border_box;
                    const slot = try addPlan(plans, count, source, state, false, carrier);
                    plans[slot].owned_preview_column_block64 = size[1];
                    plans[slot].flex_item = true;
                    plans[slot].admitted_flex_owner = parent;
                    return slot;
                }

                fn rectangle(origin: [2]u32, local: @import("contained_preview.zig").Rect) layout.ContainedFlexBoundary.Rect {
                    const x = @as(i64, origin[0]) + local.x;
                    const y = @as(i64, origin[1]) + local.y;
                    return .{ .left = x, .top = y, .right = x + local.w, .bottom = y + local.h };
                }

                fn requireOutside(box: layout.ContainedFlexBoundary.Rect, options: layout.Options) !void {
                    const h = @as(i64, options.height) * 64;
                    if (box.bottom > 0 and box.top < h) return error.UnprovedVisibleContainedPreviewPaint;
                }

                fn realShadowOutside(box: layout.ContainedFlexBoundary.Rect, layers: [2]cascade.ExteriorList.Layer, options: layout.Options) !void {
                    var effect: [2]ExteriorPairFootprint.Layer = undefined;
                    for (layers, &effect) |layer, *e| e.* = .{ .x = layer.x, .y = layer.y, .blur = layer.blur, .spread = layer.spread };
                    if (try ExteriorPairFootprint.visible(.{ .l = box.left, .t = box.top, .r = box.right, .b = box.bottom }, effect, options.width, options.height, options.scroll_y))
                        return error.UnprovedExteriorPairPaint;
                }

                pub noinline fn paint(self: *const Attached, out: *Frame, doc: dom.Document, plans: []const Plan, geometry: []const layout.Box, options: layout.Options) !void {
                    const err = error.UnprovedContainedPreviewPlacement;
                    if (options.scroll_y != 0) return err;
                    for (self.slot, self.local.source_children) |slot, source| {
                        if (slot >= plans.len or plans[slot].id != @as(u32, source) + 1 or doc.nodes[source].parent != self.parent_source or
                            geometry[slot].actionable or geometry[slot].line_count != 0) return err;
                    }
                    const first = OwnedContainedColumn.precise(geometry[self.slot[0]]);
                    const demo = OwnedContainedColumn.precise(geometry[self.slot[1]]);
                    const tail_box = OwnedContainedColumn.precise(geometry[self.slot[2]]);
                    const intro_geom = self.local.pieces.geometry;
                    if (first.right - first.left != intro_geom.card.width or first.bottom - first.top != intro_geom.card.height or
                        demo.right - demo.left != self.editor.authored_outer_inline.border_inline_64 or demo.bottom - demo.top != self.preview.outer_block_64 or
                        tail_box.right - tail_box.left != self.tail_record.width or tail_box.bottom - tail_box.top != self.tail_record.block) return err;

                    const origin: [2]u32 = .{ std.math.cast(u32, demo.left + self.preview.joined_dx) orelse return err, std.math.cast(u32, demo.top + self.preview.joined_dy) orelse return err };
                    const editor_box = rectangle(origin, self.preview.joined.editor);
                    const panel = rectangle(origin, self.preview.joined.panel);
                    const overlay = rectangle(origin, self.preview.joined.overlay);
                    // An actively painted filter is inside the authenticated hidden /
                    // auto clip, never dropped to make a successful visible capture.
                    // On this entry all unresolved materials must be outside its
                    // actual used viewport. If not, abort the full frame.
                    try requireOutside(demo, options);
                    try requireOutside(editor_box, options);
                    try requireOutside(panel, options);
                    try requireOutside(overlay, options);
                    if (self.tail_record.action == null) try requireOutside(tail_box, options);
                    if (self.tail_record.action) |action| {
                        // Verify the independent authored action and the physical
                        // clip/trailing source remain tied to their settled root.
                        if (doc.nodes[action.carrier].parent != self.tail_record.source or doc.nodes[action.anchor].parent != action.carrier or
                            !isDescendant(doc, action.icons[0].owner, action.anchor) or !isDescendant(doc, action.icons[1].owner, action.anchor) or
                            action.icons[0].clip == null or !isDescendant(doc, action.icons[0].clip.?.rect, action.icons[0].owner) or
                            action.used.block != self.tail_record.block) return err;
                        const attached = try @import("contained_tail_cta.zig").attach(.{
                            .expected_source = self.tail_record.source,
                            .actual_source = @intCast(plans[self.slot[2]].id - 1),
                            .expected_parent = self.parent_source,
                            .actual_parent = doc.nodes[self.tail_record.source].parent orelse return err,
                            .uses_current_source_revision = options.scroll_y == 0,
                            // Vectors are contained by their own authored clip or
                            // stock replaced viewport; link style independently
                            // proved inset-only/transparent-outline support.
                            .proved_support = action.icons[0].clip != null and
                                action.icons[0].clips_to_viewport and action.icons[1].clips_to_viewport,
                            .tail = .{
                                .x = std.math.cast(i32, tail_box.left) orelse return err,
                                .y = std.math.cast(i32, tail_box.top) orelse return err,
                                .w = std.math.cast(i32, tail_box.right - tail_box.left) orelse return err,
                                .h = std.math.cast(i32, tail_box.bottom - tail_box.top) orelse return err,
                            },
                            .viewport = .{
                                .x = 0,
                                .y = 0,
                                .w = @intCast(options.width * 64),
                                .h = @intCast(options.height * 64),
                            },
                        }, action.used);
                        if (attached.aperture != .no_intersection) return error.UnprovedVisibleContainedPreviewPaint;
                    }
                    try realShadowOutside(editor_box, self.preview.layers_editor, options);
                    try realShadowOutside(panel, self.preview.layers_panel, options);
                    const para = intro_geom.contents[1];
                    try requireOutside(.{ .left = first.left + para.x, .top = first.top + para.y, .right = first.left + para.x + para.width, .bottom = first.top + para.y + para.height }, options);

                    const heading = intro_geom.contents[0];
                    if (self.preview.deferred_conference) |conference| {
                        try requireOutside(.{
                            .left = first.left + heading.x,
                            .top = first.top + heading.y,
                            .right = first.left + heading.x + heading.width,
                            .bottom = first.top + heading.y + heading.height,
                        }, options);
                        const plan = conference.placement;
                        if (plan.origin != conference.source or plan.scrollport != self.preview.panel_clip_source or
                            !isDescendant(doc, conference.source, self.editor.preview) or !isDescendant(doc, plan.scrollport, conference.source) or
                            !isDescendant(doc, conference.toolbar, conference.source) or doc.nodes[plan.canvas].parent != plan.scrollport or
                            !isDescendant(doc, conference.form, plan.canvas) or !isDescendant(doc, conference.select, plan.canvas) or
                            !isDescendant(doc, conference.list, plan.canvas) or conference.rows == 0 or conference.resources.len <= conference.rows)
                            return err;
                        for (conference.resources) |resource| {
                            if (!isDescendant(doc, resource.source, plan.canvas) or resource.path.len == 0)
                                return error.UnprovedConferencePreloads;
                        }
                        const phase = try ConferenceFresh.certify(plan, .{
                            .panel = .{ .left = panel.left, .top = panel.top, .right = panel.right, .bottom = panel.bottom },
                            .viewport_width_px = options.width,
                            .viewport_height_px = options.height,
                            .scroll_y = options.scroll_y,
                            .canvas_has_previous_size = false,
                            .focused_inside = false,
                            .other_browser_relevance = false,
                        });
                        archive_trace("Conference native fresh skipped panel={any} initial-scroll-block64={d} exact-observed-preloads={d} no active scroll claim\n", .{
                            panel, phase.initial_panel_scroll_block64, conference.resources.len,
                        });
                        out.deferred_preview_count = std.math.add(u8, out.deferred_preview_count, 1) catch return err;
                        return;
                    }
                    if (self.preview.search) |widget| {
                        // The authored browser chrome clips descendant paint;
                        // unresolved backdrop/color/image/input paint never
                        // intersects this admitted revision's real aperture.
                        const first_heading: layout.ContainedFlexBoundary.Rect = .{
                            .left = first.left + heading.x,
                            .top = first.top + heading.y,
                            .right = first.left + heading.x + heading.width,
                            .bottom = first.top + heading.y + heading.height,
                        };
                        try requireOutside(first_heading, options);
                        if (!isDescendant(doc, widget.toolbar, widget.root) or !isDescendant(doc, widget.content, widget.root) or
                            !isDescendant(doc, widget.form.input, widget.content) or widget.icon_path.len == 0 or
                            widget.toolbar_picture.count == 0 or widget.toolbar_filter != .blur_saturate or
                            widget.rows.len == 0 or widget.rows.len != widget.assets.len) return err;
                        const ring_scope = @import("clipped_exterior_ring.zig");
                        const outer: ring_scope.Rect = .{ .l = panel.left, .t = panel.top, .r = panel.right, .b = panel.bottom };
                        const toolbar_box: ring_scope.Rect = .{ .l = panel.left, .t = panel.top, .r = panel.right, .b = panel.top + widget.toolbar_block_64 };
                        if (toolbar_box.b > panel.bottom) return err;
                        const pseudo = widget.placeholder;
                        if (pseudo.form != widget.form.form or pseudo.label != widget.form.label or pseudo.input != widget.form.input or
                            pseudo.glyphs.len != pseudo.source_text.len or !pseudo.placed.value_remains_empty) return err;
                        const inner: ring_scope.Rect = .{
                            .l = panel.left + pseudo.placed.conservative_ink.x,
                            .t = panel.top + pseudo.placed.conservative_ink.y,
                            .r = panel.left + pseudo.placed.conservative_ink.x + pseudo.placed.conservative_ink.w,
                            .b = panel.top + pseudo.placed.conservative_ink.y + pseudo.placed.conservative_ink.h,
                        };
                        if (try ring_scope.intersects(inner, .{ .l = 0, .t = 0, .r = @as(i64, options.width) * 64, .b = @as(i64, options.height) * 64 }))
                            return error.UnsupportedVisiblePlaceholder;
                        if (try ring_scope.support(toolbar_box, outer, @intFromFloat(widget.toolbar_ring.spread.magnitude), widget.toolbar_ring.color.a)) |ink| {
                            if (try ring_scope.intersects(ink, .{ .l = 0, .t = 0, .r = @as(i64, options.width) * 64, .b = @as(i64, options.height) * 64 }))
                                return error.UnprovedVisibleContainedPreviewPaint;
                        }
                        for (widget.assets, widget.rows) |asset, row| {
                            if (asset.source.parent != row.source or !isDescendant(doc, asset.source.source, widget.content) or
                                !isDescendant(doc, asset.ring, widget.content) or !isDescendant(doc, asset.icon, widget.content)) return err;
                        }
                        out.deferred_preview_count = std.math.add(u8, out.deferred_preview_count, 1) catch return err;
                        return;
                    }
                    if (self.preview.repeated) |list| {
                        // This records retained source and actual layout. It does
                        // not paint a clipped list into a different captured revision.
                        const heading_box: layout.ContainedFlexBoundary.Rect = .{
                            .left = first.left + heading.x,
                            .top = first.top + heading.y,
                            .right = first.left + heading.x + heading.width,
                            .bottom = first.top + heading.y + heading.height,
                        };
                        try requireOutside(heading_box, options);
                        if (list.material.len == 0 or list.material.len != list.placements.len or list.inner_block <= 0) return err;
                        for (list.material, list.placements) |ink, used| {
                            if (ink.source != used.source or !isDescendant(doc, ink.thumbnail_source, self.preview.panel_clip_source) or
                                !isDescendant(doc, ink.ring_source, self.preview.panel_clip_source) or
                                ink.thumbnail.count != 1 or ink.control.count != 1 or ink.filter.len == 0)
                                return err;
                            for (ink.label) |label| if (!isDescendant(doc, label.node, self.preview.panel_clip_source)) return err;
                        }
                        out.deferred_preview_count = std.math.add(u8, out.deferred_preview_count, 1) catch return err;
                        return;
                    }
                    if (out.owned_preview_replay != null) return err;
                    const at = out.result.boxes_written;
                    if (at >= out.boxes.len) return error.InputLimit;
                    const x = std.math.cast(u32, first.left + heading.x) orelse return err;
                    const y = std.math.cast(u32, first.top + heading.y) orelse return err;
                    const h = layout.HorizontalGeometry{ .x_px64 = x, .width_px64 = heading.width, .content_px64 = heading.width };
                    const v = layout.VerticalGeometry{ .y_64 = y, .height_64 = heading.height };
                    const r = h.project(v);
                    const clip = layout.clipVertical(r, v, options.height, options.scroll_y);
                    const marker = out.boxes[self.slot[0]];
                    const parent_slot = plans[self.slot[0]].admitted_flex_owner orelse return err;
                    const target = plans[parent_slot].flow_parent orelse return err;
                    if (plans[target].owned_contained_column == null or plans[parent_slot].owned_contained_member != plans[target].id)
                        return err;
                    const clip_host = OwnedContainedColumn.precise(geometry[target]);
                    // The actual containing host has one Css border edge above
                    // the padded clip. It must not further intersect heading ink.
                    if (x < clip_host.left or y < clip_host.top + 64 or @as(i64, x) + heading.width > clip_host.right or
                        @as(i64, y) + heading.height > clip_host.bottom) return err;
                    for (self.slot[0] + 1..geometry.len) |slot| {
                        if (out.boxes[slot].paint_order != marker.paint_order or out.boxes[slot].geometry.visible == null) continue;
                        const other = out.boxes[slot].geometry.rect;
                        if (intersects(other, r)) return error.UnprovedContainedPreviewPaintOrder;
                    }
                    out.boxes[at] = .{ .geometry = .{ .id = @as(u32, self.intro.heading.node) + 1, .rect = r, .visible = if (clip) |c| c.rect else null, .first_line = out.result.lines_written, .line_count = 0, .actionable = false, .horizontal = h, .precise = v, .visible_precise = if (clip) |c| c.precise else null }, .source_node = @as(u32, self.intro.heading.node) + 1, .paint_order = marker.paint_order, .color = self.intro.heading.computed.style.color orelse return err, .control = false, .disabled = false };
                    // The line closure uses actual stock shaper material and
                    // persistent glyph/subpixel positions, not sliced CSS strings.
                    const raw = self.intro.heading_text.raw;
                    const label = try stepAppendLabel(out, raw);
                    for (self.local.pieces.heading_lines[0..self.local.pieces.heading_line_count], 0..) |line, j| {
                        const text = raw[line.start..line.end];
                        var pens: [256]PositionedAsciiGlyph = undefined;
                        if (text.len < 2 or text.len > pens.len or line.width > heading.width) return err;
                        const cs = self.intro.heading.computed;
                        if (cs.style.text_align != .center) return err;
                        const shape_ascii = self.intro.provider.position_ascii orelse return err;
                        const face = shape_ascii(self.intro.provider.ctx, .{ .text = text, .family = cs.style.font_family, .font_px = cs.font_px, .weight = weightFor(cs) }, pens[0..text.len]) orelse return err;
                        const metrics = try metricsWithLineHeight(cs, face);
                        if (metrics.advanceY() != self.intro.title_line) return err;
                        const fixed_x = x + @divTrunc(heading.width - line.width, 2);
                        const fixed_y = y + @as(u32, @intCast(j)) * self.intro.title_line;
                        if (try stepGlyphs(out, label + line.start, fixed_x, pens[0..text.len]) != line.width) return err;
                        try stepPushLine(out, at, fixed_y, fixed_x, line.width, line.start, line.end, metrics);
                    }
                    out.spans[at] = .{ .start = label, .len = raw.len };
                    out.boxes[at].geometry.line_count = self.local.pieces.heading_line_count;
                    out.result.boxes_written = at + 1;
                    out.owned_preview_replay = .{
                        .owner_source = @as(u32, self.parent_source) + 1,
                        .child_sources = .{ @as(u32, self.local.source_children[0]) + 1, @as(u32, self.local.source_children[1]) + 1, @as(u32, self.local.source_children[2]) + 1 },
                        .host = demo,
                        .editor = editor_box,
                        .panel = panel,
                        .overlay = overlay,
                        .filter_source = @as(u32, self.preview.filter_source) + 1,
                        .filter = self.preview.filter orelse return err,
                        .compound_viewport = .{ options.width, options.height },
                        .overlay_source = @as(u32, self.preview.overlay_source) + 1,
                        .ring_source = @as(u32, self.preview.ring_source) + 1,
                        .source_range = self.source_range,
                        .first_frame_only = true,
                    };
                    archive_trace("React attached Frame owner={d} heading={any} panel={any} filter={d} paint revision considers cold viewport only\n", .{
                        self.parent_source, r, panel, self.preview.filter_source,
                    });
                }
            };
        };
    };
}
