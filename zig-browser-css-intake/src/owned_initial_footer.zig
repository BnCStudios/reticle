//! Ordinary footer source binding for the fresh off-aperture frame scope.
//! Uses exact computed cascade, native track geometry and genuine glyphs;
//! it grants neither active fallback painting nor interaction authority.
const archive_trace = @import("archive_trace.zig").log;
const std = @import("std");
const cascade = @import("cascade");
const dom = @import("dom");
const layout = @import("layout");
const OfflineImageCapture = @import("offline_image_capture.zig");
const html_image = @import("html_image.zig");
const svg_shapes = @import("svg_symbols.zig");

pub fn Collector(comptime Intake: type) type {
    return struct {
        const hold = error.UnprovedInitialFooter;
        const s = Intake.Source;
        pub const flow = @import("footer_initial_flow.zig");
        const Context = Intake.Context;
        pub const Receipt = struct {
            slot: usize,
            source: u16,
            end: u16,
            used: flow.Used,
            frame_inline64: u32,
        };

        pub fn identify(doc: dom.Document, source: u16) ?[3]u16 {
            if (!dom.eq(doc.nodes[source].value, "div")) return null;
            const wrapper = s.scanChild(doc, source, "div") catch return null;
            const foot = s.scanChild(doc, wrapper, "footer") catch return null;
            const grid = s.scanChild(doc, foot, "div") catch return null;
            return .{ wrapper, foot, grid };
        }
        fn css(x: Context, source: u16, inherited: cascade.Computed) !cascade.Computed {
            return s.naturalShape(x.owned, x.scratch, x.doc, x.indexes, x.sheet, x.shell, source, inherited);
        }
        fn attr(x: Context, n: u16, k: []const u8) ?[]const u8 {
            return s.tailSvgAttribute(x.doc, x.indexes, n, k);
        }
        fn base(style: cascade.Style) bool {
            return Intake.rowStyleBase(style) and (style.position orelse .static) == .static and
                style.z_index == null and style.clip == null and style.clip_path == null and
                !Intake.hasBackgroundImage(style) and !style.hasCornerPaint() and
                (style.outline_style orelse .none) == .none and
                (style.backdrop_filter orelse .none) == .none and style.mix_blend_mode == null and
                style.contain == null and style.content_visibility == null and style.animation_effect != .possible and
                (style.overflow_x orelse .visible) == .visible and (style.overflow_y orelse .visible) == .visible;
        }
        fn normal(style: cascade.Style) bool {
            return base(style) and (style.display orelse .block) == .block and !Intake.hasPhysicalBorder(style);
        }
        fn before(v: ?cascade.MarginLength) !u32 {
            const resolved = try Intake.resolveMargin(v, 0, null);
            if (resolved < 0 or resolved > 128) return hold;
            return @as(u32, @intCast(resolved)) * 64;
        }
        fn nonVerticalMargin(style: cascade.Style) bool {
            return cascade.MarginLength.isZero(style.margin_left) and cascade.MarginLength.isZero(style.margin_right);
        }
        const Shaper = struct {
            x: Context,
            c: cascade.Computed,
            pub fn advance64(self: Shaper, bytes: []const u8) !u32 {
                if (std.mem.indexOf(u8, bytes, "©") != null) {
                    if (!Intake.usedFontFeatures(self.c).isNormal()) return hold;
                    const measure_prose = self.x.provider.measure_archive_nonbreaking_prose orelse return hold;
                    return (measure_prose(self.x.provider.ctx, .{ .text = bytes, .family = self.c.style.font_family, .font_px = self.c.font_px, .weight = Intake.weightFor(self.c) }) orelse return hold).width;
                }
                return (try Intake.Text.shape(self.x.provider, self.c, bytes)).width;
            }
        };
        fn positiveHref(x: Context, n: u16) !void {
            const href = attr(x, n, "href") orelse return hold;
            // URLs are retained as ordinary source anchors, not dispatched by
            // this initial static proof. Keep explicit inert URL grammar here.
            if (!(OfflineImageCapture.rootResourcePath(href) or (std.mem.startsWith(u8, href, "https://") and
                std.mem.indexOfAny(u8, href, "\r\n\t <>\"\\") == null))) return hold;
        }
        fn held(n: u16, gate: u8) error{UnprovedInitialFooter} {
            archive_trace("Footer exact source={d} gate={d}\n", .{ n, gate });
            return hold;
        }
        fn logo(x: Context, n: u16, c: cascade.Computed, w: u32, images: *const OfflineImageCapture.Capture) !flow.Size {
            try positiveHref(x, n);
            const imgs = try s.exactChildren(x.doc, n, &.{ "img", "img" });
            if (!normal(c.style) or (c.style.width == null or c.style.width.? != .fit_content) or !Intake.zeroIntrinsicPadding(c.style) or !Intake.zeroRowMargins(c.style))
                return held(n, 1);
            var shown: ?flow.Size = null;
            for (imgs) |img| {
                const src = attr(x, img, "src") orelse return held(img, 2);
                const alt = attr(x, img, "alt") orelse return held(img, 3);
                if (images.unavailableSrc(src) == null or alt.len != 0 or
                    !std.mem.eql(u8, attr(x, img, "loading") orelse return hold, "lazy") or
                    attr(x, img, "srcset") != null or attr(x, img, "sizes") != null) return held(img, 4);
                const iw = try html_image.attrsDimension(attr(x, img, "width") orelse return hold);
                const ih = try html_image.attrsDimension(attr(x, img, "height") orelse return hold);
                const ic = try css(x, img, c);
                if (ic.style.display == .none) continue;
                archive_trace("Footer original logo source={d} display={any} authorAxis={any}/{any} width/height={any}/{any} maxW={any} bg={any} CSS geometry-neutral={any}\n", .{ img, ic.style.display, ic.width_authored, ic.height_authored, ic.style.width, ic.style.height, ic.style.max_width, ic.style.background_color, normal(ic.style) });
                if (shown != null or !normal(ic.style) or !Intake.zeroIntrinsicPadding(ic.style) or !Intake.zeroRowMargins(ic.style) or
                    !ic.width_authored or !ic.height_authored or ic.style.width == null or ic.style.width.? != .px or
                    (ic.style.height == null or ic.style.height.? != .auto) or ic.style.max_width == null or ic.style.max_width.? != .percent or
                    ic.style.max_width.?.percent != 100 or ic.style.background_color != null)
                    return held(img, 5);
                shown = try flow.unresolvedReplacedGeometry(.{
                    .source = img,
                    .css_inline64 = ic.style.width.?.px * 64,
                    .preferred_inline = @intCast(iw),
                    .preferred_block = @intCast(ih),
                    .failed_or_unavailable = true,
                    .authored_auto_block = true,
                    .explicit_empty_alt = true,
                }, w);
            }
            return shown orelse held(n, 6);
        }
        fn firstColumn(x: Context, n: u16, c: cascade.Computed, w: u32, images: *const OfflineImageCapture.Capture) ![3]u32 {
            const kids = try s.exactChildren(x.doc, n, &.{ "a", "div", "div", "div", "div" });
            const brand_style = try css(x, kids[0], c);
            const used_logo = try logo(x, kids[0], brand_style, w, images);
            archive_trace("Footer logo retains genuine fitted slot={any} and later active fallback obligation\n", .{used_logo});
            var active_text: usize = 0;
            var anonymous_flex_items: usize = 0;
            var block = used_logo.block64;
            var content = used_logo.inline64;
            for (kids[1..]) |child| {
                const cc = try css(x, child, c);
                if (cc.style.display == .none) continue;
                const anonymous_inline = cc.style.display == .flex and base(cc.style) and
                    (cc.style.flex_direction orelse .row) == .row and (cc.style.flex_wrap orelse .nowrap) == .nowrap and
                    (cc.style.justify_content orelse .normal) == .normal and (cc.style.align_items orelse .normal) == .normal and
                    !Intake.hasPhysicalBorder(cc.style) and cc.style.column_gap == null and cc.style.row_gap == null;
                if ((!normal(cc.style) and !anonymous_inline) or !nonVerticalMargin(cc.style) or
                    !cascade.MarginLength.isZero(cc.style.margin_bottom) or cc.style.height != null or cc.style.width != null)
                    return held(child, 7);
                const pad = try Intake.rowPadding(cc.style);
                if (pad.left != 0 or pad.top != 0 or pad.bottom != 0 or pad.right * 64 >= w) return held(child, 8);
                const text = Intake.oneText(x.doc, child) catch return held(child, 9);
                const line = @import("bounded_long_prose.zig").place(Shaper{ .x = x, .c = cc }, text, w - pad.right * 64, try s.authoredStrut(cc)) catch |reason| {
                    archive_trace("Footer real block text source={d} bytes={d} font={d}/{d} reason={s}\n", .{ child, text.len, cc.font_px, Intake.weightFor(cc), @errorName(reason) });
                    return reason;
                };
                // The source has exactly one native anonymous flex text
                // item, not a regular block descendant or a synthesized
                // button. Its single fitting line contributes its own strut.
                if (anonymous_inline) {
                    if (line.count != 1 or pad.right != 0) return held(child, 11);
                    anonymous_flex_items += 1;
                }
                block += line.block64 + try before(cc.style.margin_top);
                for (line.lines[0..line.count]) |r| content = @max(content, r.width64 + pad.right * 64);
                active_text += 1;
            }
            if (active_text != 2 or anonymous_flex_items != 1) return held(n, 10);
            // The "uwu?" control remains real, alongside the single link.
            return .{ content, block, 2 };
        }
        fn literalBorder(st: cascade.Style) !u32 {
            const b = st.borders orelse return 0;
            for (b.edges, 0..) |edge, i| {
                if (i != 2 and edge.width != 0) return hold;
                if (i == 2 and edge.width > 1) return hold;
            }
            return b.edges[2].width * 64;
        }
        fn baseline(run: Intake.Text.Run, line: u32) !u32 {
            const asc: i64 = @intCast((run.face.ascent_64 + 32) / 64 * 64);
            const desc: i64 = @intCast((run.face.descent_64 + 32) / 64 * 64);
            const y = @divFloor(asc + @divFloor(@as(i64, line) - asc - desc, 2), 64) * 64;
            if (y < 0 or y > line) return hold;
            return @intCast(y);
        }
        fn rowBlock(x: Context, leaf: u16, child: cascade.Computed, parent: cascade.Computed, is_anonymous_line: bool) ![2]u32 {
            if (!base(child.style) or child.style.display != .inline_block or !Intake.zeroIntrinsicPadding(child.style) or
                !nonVerticalMargin(child.style) or child.style.width != null or child.style.height != null or
                ((child.style.vertical_align orelse .baseline) != .baseline)) return hold;
            const text = try Intake.oneText(x.doc, leaf);
            const shaped = try Intake.Text.shape(x.provider, child, text);
            const line = try s.authoredStrut(child);
            if (child.font_px > 24 or shaped.face.ascent_64 + shaped.face.descent_64 > 32 * 64 or line > 32 * 64) return hold;
            const y = try baseline(shaped, line);
            const rise = y + try before(child.style.margin_top);
            const fall = line - y + try before(child.style.margin_bottom) + try literalBorder(child.style);
            if (!is_anonymous_line) return .{ shaped.width, rise + fall };
            const host_line = try s.authoredStrut(parent);
            const host_base = try baseline(try Intake.Text.shape(x.provider, parent, "A"), host_line);
            return .{ shaped.width, @max(host_base, rise) + @max(host_line - host_base, fall) };
        }
        fn emAxis(value: []const u8, px: f64) !u32 {
            if (value.len < 3 or !std.mem.endsWith(u8, value, "em")) return hold;
            const n = std.fmt.parseFloat(f64, value[0 .. value.len - 2]) catch return hold;
            const lattice = @floor(n * px * 64);
            if (!std.math.isFinite(lattice) or lattice <= 0 or lattice > 32 * 64) return hold;
            return @intFromFloat(lattice);
        }
        fn socials(x: Context, row: u16, cr: cascade.Computed) ![3]u32 {
            if (!base(cr.style) or cr.style.display != .flex or (cr.style.flex_direction orelse .row) != .row or
                (cr.style.align_items orelse .normal) != .center or (cr.style.flex_wrap orelse .nowrap) != .nowrap or
                !Intake.zeroIntrinsicPadding(cr.style) or !nonVerticalMargin(cr.style) or !cascade.MarginLength.isZero(cr.style.margin_bottom))
                return hold;
            const links = try s.exactChildren(x.doc, row, &.{ "a", "a", "a", "a" });
            var w = cr.style.flexGridColumnGap() * 64 * @as(u32, @intCast(links.len - 1));
            var h: u32 = 0;
            for (links) |link| {
                try positiveHref(x, link);
                if ((attr(x, link, "aria-label") orelse return hold).len == 0) return hold;
                const cs = try css(x, link, cr);
                if (!base(cs.style) or !Intake.zeroIntrinsicPadding(cs.style) or !Intake.zeroRowMargins(cs.style) or Intake.hasPhysicalBorder(cs.style))
                    return hold;
                const svg = try s.scanChild(x.doc, link, "svg");
                const is = try css(x, svg, cs);
                if (!base(is.style) or is.style.overflow_x != null or is.style.overflow_y != null or
                    !Intake.zeroIntrinsicPadding(is.style) or !Intake.zeroRowMargins(is.style) or Intake.hasPhysicalBorder(is.style)) return hold;
                _ = try svg_shapes.viewBox(attr(x, svg, "viewBox") orelse return hold);
                w += try emAxis(attr(x, svg, "width") orelse return hold, is.font_px);
                h = @max(h, try emAxis(attr(x, svg, "height") orelse return hold, is.font_px));
                // A nested SVG viewport has the pinned UA overflow:hidden.
                // It can carry any genuine path contour but no external use,
                // foreignObject or CSS overrides of that outer aperture.
                for (x.doc.nodes[@as(usize, svg) + 1 ..], @as(usize, svg) + 1..) |leaf, at| {
                    if (!Intake.isDescendant(x.doc, at, svg)) break;
                    if (leaf.kind != .element or leaf.parent != svg or !dom.eq(leaf.value, "path") or
                        attr(x, @intCast(at), "href") != null) return hold;
                }
            }
            return .{ w, h + try before(cr.style.margin_top), links.len };
        }
        fn otherColumn(x: Context, n: u16, c: cascade.Computed, allow_social: bool) ![3]u32 {
            if (!base(c.style) or c.style.display != .flex or c.style.flex_direction != .column or
                (c.style.flex_wrap orelse .nowrap) != .nowrap or !Intake.zeroIntrinsicPadding(c.style) or
                c.style.column_gap != null or c.style.row_gap != null) return hold;
            var w: u32 = 0;
            var h: u32 = 0;
            var actions: u32 = 0;
            var found_social = false;
            var br_count: u8 = 0;
            for (x.doc.nodes[@as(usize, n) + 1 ..], @as(usize, n) + 1..) |child, i| {
                if (!Intake.isDescendant(x.doc, i, n)) break;
                if (child.parent != n) continue;
                if (child.kind != .element or !dom.eq(child.value, "div") or found_social or br_count == 16) return hold;
                const at: u16 = @intCast(i);
                const cs = try css(x, at, c);
                if (cs.style.display == .flex) {
                    if (!allow_social or br_count < 2) return hold;
                    const icons = try socials(x, at, cs);
                    w = @max(w, icons[0]);
                    h += icons[1];
                    actions += icons[2];
                    found_social = true;
                    continue;
                }
                if (normal(cs.style)) {
                    if (!Intake.zeroIntrinsicPadding(cs.style) or !Intake.zeroRowMargins(cs.style)) return hold;
                    const anchor = try s.scanChild(x.doc, at, "a");
                    try positiveHref(x, anchor);
                    const r = rowBlock(x, anchor, try css(x, anchor, cs), cs, true) catch |e| {
                        archive_trace("Footer ordinary nested line held source={d} host={d} reason={s}\n", .{ anchor, at, @errorName(e) });
                        return e;
                    };
                    w = @max(w, r[0]);
                    h += r[1];
                    actions += 1;
                } else {
                    if (!allow_social or br_count != 0) return hold;
                    const r = try rowBlock(x, at, cs, c, false);
                    w = @max(w, r[0]);
                    h += r[1];
                }
                br_count += 1;
            }
            if (br_count < 2 or found_social != allow_social) return hold;
            return .{ w, h, actions };
        }
        pub noinline fn measure(x: Context, source: u16, r: [3]u16, c: cascade.Computed, width64: u32, images: *const OfflineImageCapture.Capture, responsive: bool) !flow.Used {
            if (!normal(c.style) or !Intake.zeroIntrinsicPadding(c.style) or !nonVerticalMargin(c.style) or
                !cascade.MarginLength.isZero(c.style.margin_bottom) or c.style.width == null or c.style.width.? != .percent or
                c.style.width.?.percent != 100 or c.style.height != null)
                return hold;
            const wrapper = try css(x, r[0], c);
            const foot = try css(x, r[1], wrapper);
            const grid = try css(x, r[2], foot);
            if (!normal(wrapper.style) or !normal(foot.style) or !Intake.zeroIntrinsicPadding(foot.style) or
                !Intake.zeroRowMargins(wrapper.style) or !Intake.zeroRowMargins(foot.style) or !base(grid.style) or
                grid.style.display != .grid or grid.style.grid_template_rows != null or
                !Intake.zeroIntrinsicPadding(grid.style) or !Intake.marginIsAuto(grid.style.margin_left) or !Intake.marginIsAuto(grid.style.margin_right) or
                !cascade.MarginLength.isZero(grid.style.margin_top) or !cascade.MarginLength.isZero(grid.style.margin_bottom))
                return hold;
            const padding = try Intake.rowPadding(wrapper.style);
            const cap = try Intake.Text.cap(grid.style);
            const full = std.math.sub(u32, width64, (padding.left + padding.right) * 64) catch return hold;
            const inner = @min(full, cap);
            const authored_tracks = grid.style.grid_template_columns orelse return hold;
            const columns = try s.exactChildren(x.doc, r[2], &.{ "div", "div", "div", "div", "div" });
            const count = authored_tracks.expandedLen();
            if (count < 2 or count > columns.len or (!responsive and count != columns.len) or
                authored_tracks.auto_repeat != null or authored_tracks.subgrid)
                return hold;
            if (responsive and (!images.verified or images.envelope != .react_terminal_v1 or width64 != 1024 * 64 or
                grid.style.grid_auto_rows != null or grid.style.grid_auto_columns != null or
                (grid.style.grid_auto_flow orelse .row) != .row or (grid.style.align_content orelse .normal) != .normal or
                (grid.style.align_items orelse .normal) != .normal or (grid.style.justify_content orelse .normal) != .normal or
                (grid.style.justify_items orelse .normal) != .normal)) return hold;
            var tracks: [columns.len]layout.grid.Track = undefined;
            for (tracks[0..count], 0..) |*t, i| {
                const authored = authored_tracks.trackAt(i);
                if (authored.flex != layout.grid.scale or authored.unit != .px64 or authored.minimum != 0 or
                    authored.maximum != null or authored.minimum_is_auto or authored.auto_track or authored.min_content_track) return hold;
                t.* = .{ .flex = .{ .factor = authored.flex.?, .minimum = .{ .px_64 = 0 } } };
            }
            var track_hints: [columns.len]layout.grid.Slice = undefined;
            const gap = grid.style.flexGridColumnGap() * 64;
            _ = try layout.grid.sizeTracks(.{ .tracks = tracks[0..count], .available = inner, .gap = .{ .px_64 = gap }, .pinned_equal_flex_rounding = true }, track_hints[0..count]);
            var scratch_css = std.heap.ArenaAllocator.init(x.scratch);
            defer scratch_css.deinit();
            const computed = try scratch_css.allocator().alloc(cascade.Computed, columns.len);
            var grid_items: [columns.len]layout.grid.Item = undefined;
            for (columns, computed, &grid_items, 0..) |column, *cs, *item, ordinal| {
                cs.* = try css(x, column, grid);
                if (!base(cs.style) or !Intake.zeroIntrinsicPadding(cs.style) or !nonVerticalMargin(cs.style) or
                    !cascade.MarginLength.isZero(cs.style.margin_bottom) or cs.style.grid_row_start != null or cs.style.grid_row_end != null)
                    return hold;
                if (responsive and ((cs.style.order orelse 0) != 0 or (cs.style.align_self orelse .auto) != .auto or
                    (cs.style.justify_self orelse .auto) != .auto)) return hold;
                item.* = .{};
                if (cs.style.grid_column_start) |start| switch (start) {
                    .auto => {},
                    .span => |amount| if (amount != 1) return hold,
                    .line => |line| {
                        if (line == 0 or line > count or (!responsive and line != ordinal + 1)) return hold;
                        item.column_start = @as(usize, line) - 1;
                    },
                    else => return hold,
                };
                if (cs.style.grid_column_end) |end| if (end != .auto and (end != .span or end.span != 1)) return hold;
            }
            const placed = if (responsive) try layout.grid.locateGrowing(1, count, &grid_items, .row_sparse, .{ .rows = true }) else null;
            var measured: [columns.len]flow.Column = undefined;
            for (columns, computed, &measured, 0..) |column, cs, *m, ordinal| {
                const ix = if (placed) |p| p.cells[ordinal].column else ordinal;
                const hint = track_hints[ix];
                const record_result = if (ordinal == 0)
                    firstColumn(x, column, cs, hint.size, images)
                else
                    otherColumn(x, column, cs, ordinal + 1 == columns.len);
                const record = record_result catch |reason| {
                    archive_trace("Footer exact column held source={d} ordinal={d} available64={d} refusal={s}\n", .{ column, ordinal, hint.size, @errorName(reason) });
                    return reason;
                };
                m.* = .{
                    .source = column,
                    .parent = x.doc.nodes[column].parent orelse return hold,
                    .before64 = try before(cs.style.margin_top),
                    .natural_block64 = record[1],
                    .inline_support64 = record[0],
                    // The known text faces fit the admitted 30px line struts;
                    // reserve a signed full-em bleed for default glyph ink.
                    // SVG and failed logo have their own true local viewport.
                    .support = .{ .top64 = -32 * 64, .bottom64 = @as(i32, @intCast(record[1])) + 32 * 64 },
                    .action_count = @intCast(record[2]),
                };
            }
            const out = if (placed) |geometry|
                try flow.placeResponsive(r[2], geometry, track_hints[0..count], &measured, (grid.style.row_gap orelse 0) * 64, padding.top * 64, padding.bottom * 64)
            else
                try flow.place(.{ .grid_source = r[2], .layout_epoch = 1, .material_epoch = 1, .grid_inline64 = inner, .column_gap64 = gap, .padding_top64 = padding.top * 64, .padding_bottom64 = padding.bottom * 64, .tracks = &tracks, .columns = &measured });
            archive_trace("Footer exact owned ordinary flow source={d} geometry64={d}/{d} actions={d}\n", .{ source, out.row_block64, out.block64, out.action_count });
            return out;
        }
    };
}
