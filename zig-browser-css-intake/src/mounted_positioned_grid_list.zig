//! Computed owner adapter for one native, positioned, intrinsic subgrid list.
//! The frame collector supplies native cascade/placement/material ports. This
//! module does not fetch, emit provisional bytes, or infer invisible content.
const std = @import("std");
const dom = @import("dom");
const cascade = @import("cascade");
const layout = @import("layout");
const font_contract = @import("browser_font_contract");
const static_svg_background = @import("static_svg_background.zig");
const live_positioned_grid_list = @import("positioned_grid_list_style_feed.zig");
const captured_grid_cell_text = @import("captured_cell_text.zig");
const captured_grid_list_plan = @import("positioned_grid_list_plan.zig");
const TextMetricsProvider = font_contract.TextMetricsProvider;
const FontRequest = font_contract.FontRequest;

pub fn mounted(comptime P: type) type {
    const Adapter = struct {
        const RenderOwnerContext = P.render_owner_context;
        const GeneratedBoxes = P.generated_boxes;
        const Frame = P.frame_type;
        const Span = P.span_type;
        const State = P.state_type;
        const compute = P.compute_style;
        const zeroRowMargins = P.zero_row_margins;
        const hasTranslation = P.has_translation;
        const resolveBorderEdges = P.resolve_border_edges;
        const rowPadding = P.row_padding;
        const weightFor = P.weight_for;
        const usedFontFeatures = P.used_font_features;
        const stickyViewportVisible = P.sticky_viewport_visible;
        const hasPhysicalBorder = P.has_physical_border;
        const zeroIntrinsicPadding = P.zero_intrinsic_padding;
        const hasBackgroundImage = P.has_background_image;
        const normalize = P.normalize_text;
        const isDescendant = P.is_descendant;
        const fixedHeight = P.fixed_height;
        const intersects = P.intersects_rects;

        /// No omitted transforms/paint effects can escape a row's source
        /// rank, nor can ancestor clipping invalidate its current aperture.
        fn plainPaint(style: cascade.Style) bool {
            return stickyViewportVisible(style) and style.clip == null and (style.clip_path orelse .none) == .none and
                style.scale == null and !hasTranslation(style) and style.contain == null and
                (style.container_type orelse .normal) == .normal and (style.content_visibility orelse .visible) == .visible and
                (style.isolation orelse .auto) != .isolate and (style.mix_blend_mode orelse .normal) == .normal and
                (style.filter orelse .none) == .none and style.neutral_filter == null and style.backdrop_filter == null and
                (style.opacity orelse 1) == 1 and style.z_index == null and
                (style.animation_effect orelse .none) == .none and style.initial_animation == null;
        }

        /// Registry adapter for ordinary native CSS. Calling this creates no
        /// layout/paint plan and may not make an unsupported owner renderable.
        const PositionedGridListNativeAdapter = struct {
            context: *const RenderOwnerContext,

            noinline fn cascadeAt(pointer: *const anyopaque, stable: std.mem.Allocator, i: u16, inherited: cascade.Computed) !live_positioned_grid_list.Facts {
                const self: *const PositionedGridListNativeAdapter = @ptrCast(@alignCast(pointer));
                const ctx = self.context;
                const prepared = ctx.prepared;
                const attrs = prepared.indexes[i].attrs;
                if (attrs.duplicate_href) return error.UnprovedPositionedGridListStyleFeed;
                var generated: GeneratedBoxes = .{};
                const actual = try compute(prepared.sheet, ctx.doc, prepared.indexes, i, inherited, stable, ctx.allocator, prepared.implied_shell, &generated, ctx.container_stage);
                return .{
                    .computed = actual,
                    .generated_or_marker = generated.active() or generated.pending_before != null or generated.pending_after != null or generated.first_letter != null or generated.placeholder != null,
                    .has_hyperlink = attrs.href != null,
                    .source_display_suppressed = attrs.hidden,
                };
            }

            noinline fn prepare(ctx: *const RenderOwnerContext, owned: std.mem.Allocator, i: usize, generation: u32, source_style: *const cascade.Computed, generated: *const GeneratedBoxes) !live_positioned_grid_list.Live {
                const guard = error.UnprovedPositionedGridListStyleFeed;
                const native_node = std.math.cast(u16, i) orelse return guard;
                const parent = ctx.doc.nodes[native_node].parent orelse return guard;
                const prepared = ctx.prepared;
                const capture = ctx.prefs.offline_images orelse return guard;
                if (!capture.verified or ctx.container_stage != null or !prepared.fixed_stock_interaction or
                    !prepared.fixed_capture_attributes or !prepared.trusted or
                    ctx.prefs.body_geometry != .standards_block_fixture or ctx.prefs.navigation_links or
                    ctx.options.scroll_y != 0 or ctx.prefs.initial_focus != .fresh_scripts_off or
                    (source_style.style.position orelse .static) != .relative or source_style.style.display != .grid)
                    return guard;
                const attrs = prepared.indexes[i].attrs;
                if (attrs.duplicate_href) return guard;
                const adapter: PositionedGridListNativeAdapter = .{ .context = ctx };
                return live_positioned_grid_list.prepare(owned, ctx.doc, native_node, parent, generation, .{
                    .computed = source_style.*,
                    .generated_or_marker = generated.active() or generated.pending_before != null or generated.pending_after != null or generated.first_letter != null or generated.placeholder != null,
                    .has_hyperlink = attrs.href != null,
                    .source_display_suppressed = attrs.hidden,
                }, .{ .ctx = &adapter, .compute = cascadeAt });
            }
        };

        /// Native material callback for the same computed, source-owned list.
        /// The Plan's two layout passes never consult Chromium or allocate an
        /// action. Unknown icon, markup, shaping or style leaves no partial plan.
        const PositionedGridListNativeMaterial = struct {
            const hold = error.UnprovedPositionedGridListMaterial;
            const Cell = struct {
                source: u16,
                row: u16,
                style: cascade.Computed,
                label: []const u8,
                wrapping: bool = false,
                graphic_source: ?u16 = null,
                graphic_width: u32 = 0,
                graphic_height: u32 = 0,
                measured: ?captured_grid_cell_text.Measured = null,
            };
            ctx: *const RenderOwnerContext,
            feed: *const live_positioned_grid_list.Live,
            allocator: std.mem.Allocator,
            fonts: TextMetricsProvider,
            cells: []Cell,

            fn edge(value: ?cascade.MarginLength) ?i32 {
                const specified = value orelse return 0;
                return switch (specified) {
                    .px => |px| if (@abs(px) <= 4096) px * 64 else null,
                    .px64 => |px| px,
                    else => null,
                };
            }

            fn blockEdges(style: cascade.Style, edges: layout.Insets, padding: layout.Insets) layout.OwnedSubgridRowFlow.Insets {
                _ = style;
                return .{ .start_64 = (edges.top + padding.top) * 64, .end_64 = (edges.bottom + padding.bottom) * 64 };
            }

            fn rowInline(style: cascade.Style, edges: layout.Insets, padding: layout.Insets) ?captured_grid_list_plan.Inline {
                const gap: ?u32 = switch (style.column_gap orelse .normal) {
                    .normal => null,
                    .px => |v| if (v <= layout.max_viewport_axis) v * 64 else return null,
                };
                return .{
                    .gap_64 = gap,
                    .start = .{ .margin_64 = edge(style.margin_left) orelse return null, .padding_64 = padding.left * 64, .border_64 = edges.left * 64 },
                    .end = .{ .margin_64 = edge(style.margin_right) orelse return null, .padding_64 = padding.right * 64, .border_64 = edges.right * 64 },
                };
            }

            noinline fn row(raw: *const anyopaque, outer: u16, inside: u16) ?captured_grid_list_plan.UsedRow {
                const self: *const PositionedGridListNativeMaterial = @ptrCast(@alignCast(raw));
                const o = (self.feed.read(outer, self.feed.generation) orelse return null).style;
                const q = (self.feed.read(inside, self.feed.generation) orelse return null).style;
                if (!zeroRowMargins(o) or hasTranslation(o) or hasTranslation(q) or
                    o.aspect_ratio != null or q.aspect_ratio != null or o.height != null or q.height != null or
                    o.box_shadow != null or q.box_shadow != null or o.outline_style != null or q.outline_style != null)
                    return null;
                const oc = o.color orelse return null;
                const qc = q.color orelse return null;
                const outer_ink = if (o.borders) |s| resolveBorderEdges(s, oc).widths() else layout.Insets{};
                const inner_ink = if (q.borders) |s| resolveBorderEdges(s, qc).widths() else layout.Insets{};
                const op = rowPadding(o) catch return null;
                const qp = rowPadding(q) catch return null;
                const center = switch (q.align_items orelse .normal) {
                    .center => true,
                    .normal, .stretch => false,
                    else => return null,
                };
                return .{
                    .outer_owner = outer,
                    .nested_owner = inside,
                    .outer = rowInline(o, outer_ink, op) orelse return null,
                    .inner = rowInline(q, inner_ink, qp) orelse return null,
                    .outer_block = blockEdges(o, outer_ink, op),
                    .inner_block = blockEdges(q, inner_ink, qp),
                    .inner_start_margin_64 = edge(q.margin_top) orelse return null,
                    .inner_end_margin_64 = edge(q.margin_bottom) orelse return null,
                    .center_block = center,
                };
            }

            fn request(cell: *const Cell) FontRequest {
                const styled = cell.style;
                return .{
                    .text = cell.label,
                    .family = styled.style.font_family,
                    .font_px = styled.font_px,
                    .weight = weightFor(styled),
                    .features = usedFontFeatures(styled),
                    .ligatures = styled.style.font_variant_ligatures orelse .normal,
                    .synthesis = font_contract.uprightSynthesis(&styled.style),
                    .letter_spacing_px = styled.style.letter_spacing orelse 0,
                };
            }

            fn cellAt(self: *const PositionedGridListNativeMaterial, id: u16) ?*Cell {
                for (self.cells) |*item| if (item.source == id) return item;
                return null;
            }

            noinline fn contributions(raw: *const anyopaque, id: u16) ?captured_grid_list_plan.MinMax {
                const self: *const PositionedGridListNativeMaterial = @ptrCast(@alignCast(raw));
                const exact = self.cellAt(id) orelse return null;
                if (exact.label.len == 0) return .{ .source = id, .min_64 = exact.graphic_width, .max_64 = exact.graphic_width };
                const size = captured_grid_cell_text.intrinsic(self.fonts, request(exact), exact.label, exact.wrapping) catch return null;
                return .{ .source = id, .min_64 = size.minimum_64, .max_64 = size.maximum_64 };
            }

            noinline fn measure(raw: *const anyopaque, id: u16, width_64: u32) ?layout.OwnedSubgridRowFlow.OwnedMeasurement {
                const self: *const PositionedGridListNativeMaterial = @ptrCast(@alignCast(raw));
                const exact = self.cellAt(id) orelse return null;
                const source_id: u32 = @as(u32, id) + 1;
                const row_id: u32 = @as(u32, exact.row) + 1;
                if (exact.label.len == 0) {
                    if (exact.graphic_width > width_64) return null;
                    return .{ .source = source_id, .direct_parent = row_id, .measured_at_64 = width_64, .used_inline_64 = exact.graphic_width, .height_64 = exact.graphic_height };
                }
                const w: captured_grid_cell_text.Alignment = switch (exact.style.style.text_align orelse .start) {
                    .start, .left => .start,
                    .right, .end => .end,
                    .center => .center,
                    else => return null,
                };
                const line_64 = P.authored_strut(exact.style) catch return null;
                const color = exact.style.style.color orelse return null;
                exact.measured = captured_grid_cell_text.measure(self.allocator, self.fonts, request(exact), source_id, row_id, self.feed.generation, exact.label, width_64, line_64, exact.wrapping, w, color) catch return null;
                return .{ .source = source_id, .direct_parent = row_id, .measured_at_64 = width_64, .used_inline_64 = width_64, .height_64 = exact.measured.?.block_64, .block_size_stretchable = true };
            }

            /// Called only after the current Style feed has bound every row source.
            /// HTML normalization is the existing native path, not a second parser.
            noinline fn prepare(ctx: *const RenderOwnerContext, live: *const live_positioned_grid_list.Live, allocator: std.mem.Allocator) !PositionedGridListNativeMaterial {
                const fonts = ctx.prefs.text_metrics orelse return hold;
                if (fonts.position_captured_latin_clusters == null) return hold;
                const brokers = ctx.prefs.offline_images orelse return hold;
                if (!brokers.verified) return hold;
                const shell = &live.bound;
                const cells = try allocator.alloc(Cell, shell.cells);
                for (shell.lanes[0..shell.count]) |lane| {
                    const from = lane.first_cell;
                    const through = from + shell.columns;
                    for (shell.sources[from..through], cells[from..through]) |id, *cell| {
                        const styles = live.readUnadorned(id, live.generation) orelse return hold;
                        const s = styles.style;
                        if (!stickyViewportVisible(s) or !zeroRowMargins(s) or !zeroIntrinsicPadding(s) or hasPhysicalBorder(s) or
                            s.height != null or s.box_shadow != null or s.outline_style != null or s.hasCornerPaint() or hasBackgroundImage(s) or
                            s.text_box_trim != null or (s.text_indent orelse 0) != 0 or (s.text_wrap_style orelse .auto) != .auto or
                            (s.text_decoration_line orelse .none) != .none or (s.text_transform orelse .none) != .none or (s.text_overflow orelse .clip) != .clip or
                            (s.overflow_wrap orelse .normal) != .normal or (s.text_align_last orelse .auto) != .auto)
                            return hold;
                        const whitespace_policy = switch (s.white_space orelse .normal) {
                            .normal, .nowrap => |actual| actual,
                            else => return hold,
                        };
                        var bytes: [256]u8 = undefined;
                        var text: Span = .{};
                        var icon: ?u16 = null;
                        for (ctx.doc.nodes[@as(usize, id) + 1 ..], @as(usize, id) + 1..) |kid, node| {
                            if (!isDescendant(ctx.doc, node, id)) break;
                            if (kid.parent != id) {
                                if (kid.kind == .text and dom.trim(kid.value).len == 0 and icon != null) continue;
                                return hold;
                            }
                            if (kid.kind == .text) {
                                try normalize(&bytes, &text, kid.value, .normal, ctx.attrs != null, ctx.prefs.html_character_reference);
                            } else {
                                if (icon != null or !dom.eq(kid.value, "span")) return hold;
                                icon = @intCast(node);
                            }
                        }
                        const label = bytes[0..text.len];
                        cell.* = .{ .source = id, .row = lane.inner, .style = styles, .label = &.{}, .wrapping = whitespace_policy == .normal and (s.text_wrap_mode orelse .wrap) == .wrap };
                        if (label.len != 0) {
                            if (icon != null or s.width != null) return hold;
                            cell.label = try allocator.dupe(u8, label);
                            continue;
                        }
                        const width = s.width orelse return hold;
                        if (width != .px or width.px == 0 or width.px > 128) return hold;
                        cell.graphic_width = width.px * 64;
                        if (icon) |node| {
                            const thumb = (live.readUnadorned(node, live.generation) orelse return hold).style;
                            const bg = thumb.background_image orelse return hold;
                            if (bg.pending_placement) return error.UnprovedBackgroundImageRoute;
                            const route = bg.external_root orelse return hold;
                            const bytes_actual = bg.hosted_svg orelse return hold;
                            const verified = brokers.availableSrc(route) orelse return hold;
                            const height = fixedHeight(thumb.height) orelse return hold;
                            if (!std.mem.eql(u8, bytes_actual, verified) or (thumb.display orelse .inline_box) != .inline_block or
                                (thumb.vertical_align orelse .baseline) != .middle or !stickyViewportVisible(thumb) or hasTranslation(thumb) or
                                thumb.width == null or thumb.width.? != .px or thumb.width.?.px != width.px or
                                height > 128 or height == 0 or hasPhysicalBorder(thumb) or !zeroIntrinsicPadding(thumb))
                                return hold;
                            // The same retained SVG source validates before any
                            // independent cell geometry or frame material publishes.
                            _ = try static_svg_background.readOwnedHostedSvg(verified);
                            cell.graphic_source = node;
                            cell.graphic_height = height * 64;
                        }
                    }
                }
                return .{ .ctx = ctx, .feed = live, .allocator = allocator, .fonts = fonts, .cells = cells };
            }

            fn provider(self: *const PositionedGridListNativeMaterial) captured_grid_list_plan.Provider {
                return .{ .ctx = self, .row = row, .contributions = contributions, .measure = measure };
            }
        };

        const MountedPositionedGridList = struct {
            const hold = error.UnprovedMountedPositionedGridList;
            feed: live_positioned_grid_list.Live,
            material: PositionedGridListNativeMaterial,
            owner: layout.OwnedGridNestedContent,
            measured: ?captured_grid_list_plan.Plan = null,
            allocator: std.mem.Allocator,
            slot: usize,

            noinline fn measure(raw: *const anyopaque, used: layout.OwnedGridNestedContent.Basis) ?layout.OwnedGridNestedContent.Used {
                const read: *const MountedPositionedGridList = @ptrCast(@alignCast(raw));
                const self: *MountedPositionedGridList = @constCast(read);
                if (used.source_id != self.owner.source_id or used.parent_id != self.owner.parent_id or
                    used.content_px64 == 0 or used.content_px64 != used.containing_px64) return null;
                if (self.measured == null) {
                    const computed = self.feed.read(self.feed.root, self.feed.generation) orelse return null;
                    const style = computed.style;
                    const stretch_columns = switch (style.justify_content orelse .normal) {
                        .normal, .stretch => true,
                        .start => false,
                        else => return null,
                    };
                    self.measured = captured_grid_list_plan.solve(self.allocator, &self.feed.bound, .{
                        .source = self.feed.root,
                        .generation = self.feed.generation,
                        .width_64 = used.content_px64,
                        .column_gap_64 = style.flexGridColumnGap() * 64,
                        .row_gap_64 = (style.row_gap orelse 0) * 64,
                        .stretch_auto_tracks = stretch_columns,
                    }, self.material.provider()) catch return null;
                }
                const bound = self.measured orelse return null;
                if (bound.scope.width_64 != used.content_px64 or bound.columns.extent_64 > used.content_px64)
                    return null;
                return .{ .inline_px64 = used.content_px64, .block_px64 = bound.block_extent_64 };
            }

            fn geometry(source_node: u16, origin_x: u32, origin_y: u32, relative: layout.OwnedSubgridRowFlow.Rect, opt: layout.Options) !layout.Box {
                const x = @as(i64, origin_x) + relative.x_64;
                const y = @as(i64, origin_y) + relative.y_64;
                if (x < 0 or y < 0 or x + relative.width_64 > @as(i64, opt.width) * 64 or
                    y + relative.height_64 > @as(i64, layout.max_document_height) * 64)
                    return hold;
                const hx: layout.HorizontalGeometry = .{ .x_px64 = @intCast(x), .width_px64 = relative.width_64, .content_px64 = relative.width_64 };
                const vy: layout.VerticalGeometry = .{ .y_64 = @intCast(y), .height_64 = relative.height_64 };
                const cover = hx.project(vy);
                const clip = layout.clipVertical(cover, vy.optional(), opt.height, opt.scroll_y);
                return .{ .id = @as(u32, source_node) + 1, .rect = cover, .precise = vy.optional(), .horizontal = if (hx.x_px64 % 64 != 0 or hx.width_px64 % 64 != 0) hx else null, .visible = if (clip) |shown| shown.rect else null, .visible_precise = if (clip) |shown| shown.precise else null, .first_line = 0, .line_count = 0, .actionable = false };
            }

            fn shellBox(frame: *Frame, box: layout.Box, style: cascade.Style, rank: i64) !usize {
                if (frame.result.boxes_written >= frame.boxes.len) return error.InputLimit;
                const tag = box.id;
                for (frame.boxes[0..frame.result.boxes_written]) |prior|
                    if (prior.source_node == tag or prior.geometry.id == tag) return hold;
                if (!plainPaint(style) or style.hasCornerPaint() or
                    (if (style.box_shadow) |shadow| shadow != .none else false) or style.outline_style != null or
                    (style.background_clip orelse .border_box) != .border_box or
                    (style.background_attachment orelse .scroll) != .scroll or
                    (style.text_decoration_line orelse .none) != .none)
                    return hold;
                const slot = frame.result.boxes_written;
                frame.boxes[slot] = .{ .geometry = box, .color = style.color, .source_node = tag, .control = false, .disabled = false, .paint_order = rank, .background_color = style.background_color, .border_edges = if (style.borders) |b| resolveBorderEdges(b, style.color orelse return hold) else null };
                frame.spans[slot] = .{};
                frame.svg_graphics[slot] = null;
                frame.background_svgs[slot] = null;
                frame.navigation_href_spans[slot] = null;
                frame.clipped_action_name_spans[slot] = null;
                frame.result.boxes_written += 1;
                return slot;
            }

            fn bindImageBorder(frame: *Frame, slot: usize, style: cascade.Style) !void {
                const material = style.border_image_source orelse return;
                if (material == .none) return;
                const image = material.bands;
                const slice = style.border_image_slice orelse return hold;
                const row = &frame.boxes[slot];
                if (slice != .number or row.geometry.horizontal != null or row.geometry.continuations != null or
                    (style.background_clip orelse .border_box) != .border_box or hasBackgroundImage(style))
                    return hold;
                const widths = (row.border_edges orelse return hold).widths();
                const border = if (row.geometry.precise) |p| p.snapRect(row.geometry.rect.x, row.geometry.rect.width) else row.geometry.rect;
                const margins = try cascade.BorderImageBands.edgeRects(image, .{
                    .x = @intCast(border.x),
                    .y = @intCast(border.y),
                    .width = border.width,
                    .height = border.height,
                }, .{ widths.top, widths.right, widths.bottom, widths.left }, slice.number);
                row.border_image = .{ .edges = margins, .color = .{ .r = image.ink[0], .g = image.ink[1], .b = image.ink[2] } };
            }

            /// Clip and materialize real native text, verified SVG and border-image
            /// painting only after the owned Grid is actually placed. The enclosing
            /// private Frame is discarded on any error, so no partial output escapes.
            pub noinline fn publish(self: *const MountedPositionedGridList, frame: *Frame, doc: dom.Document, opt: layout.Options) !void {
                if (self.slot >= frame.result.boxes_written or opt.scroll_y != 0) return hold;
                const result = self.measured orelse return hold;
                const root = frame.boxes[self.slot];
                const cx = if (root.geometry.horizontal) |h| h.x_px64 else root.geometry.rect.x * 64;
                const cy = root.geometry.precise orelse layout.VerticalGeometry.fromRect(root.geometry.rect);
                const width = if (root.geometry.horizontal) |h| h.content_px64 else root.geometry.rect.width * 64;
                if (root.source_node != self.owner.source_id or root.geometry.id != self.owner.source_id or
                    root.geometry.actionable or root.geometry.line_count != 0 or cy.height_64 != result.block_extent_64 or
                    result.scope.source != self.feed.root or width != result.scope.width_64 or
                    result.rows.len != self.feed.bound.count or result.cells.len != self.material.cells.len)
                    return hold;

                // Build the scope's actual visible one-plane envelope. This must
                // not reorder any untouched unrelated painter or action at the
                // conventional flat source tie. A real ancestor stays underneath.
                for (result.rows, self.feed.bound.lanes[0..self.feed.bound.count]) |row, lane| {
                    const area = try geometry(lane.inner, cx, cy.y_64, row.inner, opt);
                    if (area.visible) |visible| {
                        for (frame.boxes[0..frame.result.boxes_written], 0..) |old, slot| {
                            if (slot == self.slot or old.paint_order < root.paint_order) continue;
                            if (old.source_node > 0 and old.source_node <= doc.nodes.len and isDescendant(doc, self.feed.root, old.source_node - 1) and !old.geometry.actionable) continue;
                            if (old.geometry.visible) |clipped| if (intersects(visible, clipped))
                                return hold;
                        }
                    }
                }
                for (result.rows, self.feed.bound.lanes[0..self.feed.bound.count], result.action_sources) |row, lane, link| {
                    if (row.outer_owner != @as(u32, lane.row) + 1 or row.inner_owner != @as(u32, lane.inner) + 1 or link != lane.navigation_source)
                        return hold;
                    const outer_m = self.feed.read(lane.row, self.feed.generation) orelse return hold;
                    const inner_m = self.feed.read(lane.inner, self.feed.generation) orelse return hold;
                    if (hasBackgroundImage(outer_m.style) or hasBackgroundImage(inner_m.style)) return hold;
                    const outer = try geometry(lane.row, cx, cy.y_64, row.outer, opt);
                    const inner = try geometry(lane.inner, cx, cy.y_64, row.inner, opt);
                    const row_slot = try shellBox(frame, outer, outer_m.style, root.paint_order);
                    try bindImageBorder(frame, row_slot, outer_m.style);
                    const owner_slot = try shellBox(frame, inner, inner_m.style, root.paint_order);
                    try bindImageBorder(frame, owner_slot, inner_m.style);
                    const at = lane.first_cell;
                    const end = at + self.feed.bound.columns;
                    for (result.cells[at..end], self.material.cells[at..end]) |placed, actual| {
                        if (placed.source != @as(u32, actual.source) + 1 or actual.row != lane.inner)
                            return hold;
                        const cell = try geometry(actual.source, cx, cy.y_64, placed.rect, opt);
                        const slot = try shellBox(frame, cell, actual.style.style, root.paint_order);
                        if (actual.measured) |*words| {
                            // Keep independent exact outline support inside the
                            // owned row; this packet need not hide leaking glyphs.
                            for (words.lines) |ln| {
                                const ix = placed.rect.x_64 + ln.local_x_64;
                                const iy = placed.rect.y_64 + ln.baseline_64;
                                if (ix + ln.ink.left_64 < row.inner.x_64 or ix + ln.ink.right_64 > row.inner.x_64 + row.inner.width_64 or
                                    iy + ln.ink.top_64 < row.inner.y_64 or iy + ln.ink.bottom_64 > row.inner.y_64 + row.inner.height_64)
                                    return hold;
                            }
                            try captured_grid_cell_text.publish(frame, doc, slot, self.feed.generation, words);
                        } else if (actual.label.len != 0) return hold;
                        if (actual.graphic_source) |icon_node| {
                            const t = self.feed.readUnadorned(icon_node, self.feed.generation) orelse return hold;
                            const resource = (t.style.background_image orelse return hold).hosted_svg orelse return hold;
                            const icon = try geometry(icon_node, cx, cy.y_64, placed.rect, opt);
                            const bg = try static_svg_background.realizeHostedVertical64(t.style, icon, t.font_px, t.root_font_px orelse cascade.initial_font_px, resource);
                            const graphic = try shellBox(frame, icon, t.style, root.paint_order);
                            frame.background_svgs[graphic] = .{ .svg = .{ .graphic = try P.intern_svg(frame, &bg.picture), .rect = bg.rect, .vertical = bg.vertical } };
                        }
                    }
                }
            }

            /// Keep expensive computed State/Style aggregate copies out of
            /// the shared collector; only the real scoped owner invokes it.
            pub noinline fn collectIfEligible(ctx: *const RenderOwnerContext, frontier: anytype, current: usize, state: *State, style: *const cascade.Style, computed: *const cascade.Computed, pseudo: *const GeneratedBoxes) !bool {
                // Early return for old ordinary paths, before stack-heavy
                // calls taking computed CSS by value or the scoped arena.
                const images = ctx.prefs.offline_images orelse return false;
                if (!images.verified or images.pending_only == null) return false;
                if (P.hidden_visibility(style.*) or pseudo.active() or pseudo.first_letter != null or
                    hasPhysicalBorder(style.*) or hasBackgroundImage(style.*) or style.background_color != null or
                    style.box_shadow != null or style.outline_style != null or style.z_index != null or
                    style.border_image_source != null or hasTranslation(style.*) or !zeroIntrinsicPadding(style.*))
                    return false;
                const parent = state.owner orelse return hold;
                const mounted_owner = try attach(ctx, frontier, current, parent, computed, pseudo);
                const slot = try P.add_plan(ctx.plans, &frontier.count, current, state.*, false, style.*);
                if (slot != mounted_owner.slot) return hold;
                ctx.plans[slot].flow_parent = parent;
                state.computed = computed.*;
                state.owner = slot;
                state.positioned_parent = slot;
                ctx.states[current] = state.*;
                frontier.positioned_grid_list = mounted_owner;
                return true;
            }

            /// Borrow the already checked immutable cascade; the shared
            /// caller must never materialize Computed or State return slots.
            pub noinline fn bindDescendant(self: *const MountedPositionedGridList, doc: dom.Document, source: usize, state: *State, register: *State) !bool {
                if (source <= self.feed.root or source >= self.feed.subtreeEnd()) return false;
                const invalid = error.UnprovedPositionedGridListStyleFeed;
                if (source >= doc.nodes.len or !isDescendant(doc, source, self.feed.root)) return invalid;
                const exact: ?*const cascade.Computed = if (doc.nodes[source].kind == .element)
                    self.feed.borrow(std.math.cast(u16, source) orelse return invalid, self.feed.generation) orelse return invalid
                else
                    null;
                state.initial_material_owner = .positioned_grid_list;
                if (exact) |resolved| state.computed = resolved.*;
                register.* = state.*;
                return true;
            }

            /// The bounded owner has one reciprocal layout slot. The plan
            /// arena and all old Plan values remain the exact legacy shape;
            /// only this actual transaction binds an ordinary measure role.
            pub noinline fn bindNormalFlowBlock(self: *const MountedPositionedGridList, blocks: []layout.Block) !void {
                if (self.slot >= blocks.len or self.owner.role != .ordinary_in_flow) return hold;
                const target = &blocks[self.slot];
                const parent = target.flow_parent orelse return hold;
                if (parent >= self.slot or blocks[parent].id != self.owner.parent_id or
                    target.id != self.owner.source_id or target.owned_grid_nested_content != null or
                    @as(u32, self.feed.parent) + 1 != self.owner.parent_id or @as(u32, self.feed.root) + 1 != self.owner.source_id)
                    return hold;
                target.owned_grid_nested_content = &self.owner;
            }

            noinline fn attach(ctx: *const RenderOwnerContext, frontier: anytype, current: usize, parent_slot: usize, cs: *const cascade.Computed, pseudo: *const GeneratedBoxes) !*MountedPositionedGridList {
                if (parent_slot >= frontier.count or current >= ctx.doc.nodes.len or frontier.positioned_grid_list != null) return hold;
                const parent = ctx.doc.nodes[current].parent orelse return hold;
                if (ctx.plans[parent_slot].id != @as(u32, parent) + 1) return hold;
                var ancestor: ?u16 = parent;
                while (ancestor) |source| {
                    if (source >= current) return hold;
                    const previous = ctx.states[source];
                    if (previous.hidden or previous.paint_clipped or !plainPaint(previous.computed.style) or
                        (previous.computed.style.visibility orelse .visible) != .visible or
                        (previous.computed.style.text_decoration_line orelse .none) != .none)
                        return hold;
                    const outer = ctx.doc.nodes[source].parent;
                    if (outer) |next| if (next >= source) return hold;
                    ancestor = outer;
                }
                const images = ctx.prefs.offline_images orelse return hold;
                if (!images.verified or images.pending_only == null or !ctx.prefs.fragmentless_initial_snapshot) return hold;
                const tx = images.pending_only.?;
                if (tx.frame.revision != 1 or tx.frame.media_attempt != 1) return hold;
                const owned = ctx.prepared.proof_storage.allocator();
                const work = try owned.create(MountedPositionedGridList);
                work.allocator = owned;
                work.feed = try PositionedGridListNativeAdapter.prepare(ctx, owned, current, @intCast(tx.frame.revision), cs, pseudo);
                work.material = try PositionedGridListNativeMaterial.prepare(ctx, &work.feed, owned);
                work.measured = null;
                work.owner = .{ .role = .ordinary_in_flow, .parent_id = @as(u32, parent) + 1, .source_id = @as(u32, @intCast(current)) + 1, .ctx = work, .measure = measure };
                work.slot = frontier.count;
                return work;
            }
        };
    };
    return Adapter.MountedPositionedGridList;
}
