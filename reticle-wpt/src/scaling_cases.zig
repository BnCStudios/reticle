//! Runs one point of the scaling plan: makes the input, then times what the package does with it.

const std = @import("std");
const media = @import("media");
const html = @import("html");
const css = @import("css");
const layout = @import("layout");
const render = @import("render");
const engine = @import("engine");
const js = @import("js");
const plan = @import("scaling_plan.zig");
const inputs = @import("scaling_inputs.zig");
const Guard = @import("scaling_guard.zig").Guard;

const Allocator = std.mem.Allocator;

pub const Outcome = enum {
    ok,
    /// The package gave an error of its own.
    rejected,
    /// It went on, but left out a part of the input.
    capped,
    timeout,
    oom,
};

pub const Result = struct {
    outcome: Outcome = .ok,
    /// The error, or what was left out.
    detail: []const u8 = "",
    time_ns: u64 = 0,
    repeats: u32 = 0,
    peak_bytes: usize = 0,
    /// What the package made: nodes, pixels, rules. Shows that it did not stop early.
    work: u64 = 0,
};

/// Called when the input is there, just before the first run.
pub const Ready = struct {
    ctx: *anyopaque,
    call: *const fn (ctx: *anyopaque) void,
};

pub const Bench = struct {
    guard: *Guard,
    /// For inputs, which do not count.
    arena: Allocator,
    ready: ?Ready = null,
    result: Result = .{},

    const enough_ns = 200 * std.time.ns_per_ms;
    const max_repeats = 101;

    /// Runs `function(self, allocator, args...)` until the median means something or the time of the
    /// point is over. It returns the work.
    pub fn time(self: *Bench, comptime function: anytype, args: anytype) !void {
        if (self.ready) |ready| ready.call(ready.ctx);
        var times: [max_repeats]u64 = undefined;
        var total: u64 = 0;
        var count: usize = 0;
        defer if (count > 0) {
            self.result.time_ns = median(times[0..count]);
            self.result.repeats = @intCast(count);
        };
        // Making the input takes from the time too.
        var has_time = self.guard.hasTime();
        while (has_time and (count == 0 or (total < enough_ns and count < max_repeats))) {
            const started = self.guard.nowNs();
            const work: anyerror!u64 = @call(.auto, function, .{ self, self.guard.allocator() } ++ args);
            times[count] = self.guard.nowNs() -| started;
            total += times[count];
            count += 1;
            has_time = self.guard.hasTime();
            self.result.work = try work;
        }
    }

    fn cap(self: *Bench, what: []const u8) void {
        self.result.outcome = .capped;
        self.result.detail = what;
    }
};

/// Sorts the times.
pub fn median(times: []u64) u64 {
    std.mem.sortUnstable(u64, times, {}, std.sort.asc(u64));
    const low = times[(times.len - 1) / 2];
    return low + (times[times.len / 2] - low) / 2;
}

pub fn run(bench: *Bench, id: []const u8, n: u64) Allocator.Error!Result {
    const case = plan.find(id).?;
    inline for (runners) |entry| {
        if (std.mem.eql(u8, entry[0], case.id)) {
            entry[1](bench, n) catch |err| {
                // Until the first run, only the input can fail. Its writers have one error for all.
                if (bench.result.repeats == 0 and (err == error.OutOfMemory or err == error.WriteFailed)) {
                    bench.result.outcome = .oom;
                    bench.result.detail = "while making the input";
                } else {
                    bench.result.outcome = if (err == error.OutOfMemory) .oom else .rejected;
                    if (bench.result.detail.len == 0) bench.result.detail = @errorName(err);
                }
            };
            break;
        }
    } else unreachable;
    // A package may take a failed allocation for something else, or go on without what it wanted.
    if (bench.guard.ran_out_of_time) {
        bench.result.outcome = .timeout;
        bench.result.detail = if (bench.result.repeats == 0) "while making the input" else "";
    } else if (bench.guard.ran_out_of_memory) {
        bench.result.outcome = .oom;
        bench.result.detail = "";
    }
    bench.result.peak_bytes = bench.guard.peak;
    return bench.result;
}

const Runner = struct { []const u8, *const fn (*Bench, u64) anyerror!void };

pub const runners = [_]Runner{
    .{ "media/png", png },
    .{ "media/jpeg", jpeg },
    .{ "media/jpeg-eighth", jpegEighth },
    .{ "media/png-zero-bomb", pngZeroBomb },
    .{ "media/png-overlong-stream", pngOverlongStream },
    .{ "media/data-uri", dataUri },
    .{ "media/header-fuzz", headerFuzz },
    .{ "media/png-chunk-flood", pngChunkFlood },
    .{ "html/document", htmlDocument },
    .{ "html/text-merge", htmlTextMerge },
    .{ "html/adoption-deep", htmlAdoptionDeep },
    .{ "html/adoption-flat", htmlAdoptionFlat },
    .{ "html/formatting-rebuild", htmlFormattingRebuild },
    .{ "html/entities", htmlEntities },
    .{ "html/nul-script", htmlNulScript },
    .{ "html/nul-rawtext", htmlNulRawtext },
    .{ "html/input-cap", htmlInputCap },
    .{ "css/simple-rules", cssSimpleRules },
    .{ "css/complex-selectors", cssComplexSelectors },
    .{ "css/root-properties", cssRootProperties },
    .{ "css/var-chain", cssVarChain },
    .{ "css/var-cycle", cssVarCycle },
    .{ "css/var-fan-out", cssVarFanOut },
    .{ "css/nested-media", cssNestedMedia },
    .{ "css/nested-calc", cssNestedCalc },
    .{ "layout/solve", layoutSolve },
    .{ "layout/nested-flex", nestedFlex },
    .{ "layout/nested-grid", nestedGrid },
    .{ "layout/nested-table", nestedTable },
    .{ "render/page", renderPage },
    .{ "render/layers", renderLayers },
    .{ "render/viewport", renderViewport },
    .{ "engine/page", enginePage },
    .{ "js/objects", jsObjects },
    .{ "js/strings", jsStrings },
    .{ "js/array-ops", jsArrayOps },
    .{ "js/json", jsJson },
    .{ "js/json-depth", jsJsonDepth },
    .{ "js/redos", jsRedos },
    .{ "js/closures", jsClosures },
    .{ "js/map-set-churn", jsMapSetChurn },
    .{ "js/infinite-loop", jsInfiniteLoop },
};

// Media.

fn sideOf(pixels: u64) u32 {
    return std.math.sqrt(pixels);
}

fn decodeImage(_: *Bench, a: Allocator, bytes: []const u8) !u64 {
    var surface = try media.decodeImage(a, bytes, .{});
    defer surface.deinit(a);
    return surface.pixelCount();
}

fn png(b: *Bench, n: u64) !void {
    const side = sideOf(n);
    // Over the limits the header is all that is read.
    const stream = if (side > 4096) try inputs.zeroZlib(b.arena, 1000) else try inputs.pictureZlib(b.arena, side);
    try b.time(decodeImage, .{try inputs.png(b.arena, .{ .side = side, .stream = stream })});
}

fn jpeg(b: *Bench, n: u64) !void {
    try b.time(decodeImage, .{try inputs.jpeg(b.arena, @intCast(sideOf(n)))});
}

fn decodeEighth(_: *Bench, a: Allocator, bytes: []const u8) !u64 {
    var surface = try media.decodeJpegScaled(a, bytes, .{}, .straight, .eighth);
    defer surface.deinit(a);
    return surface.pixelCount();
}

fn jpegEighth(b: *Bench, n: u64) !void {
    try b.time(decodeEighth, .{try inputs.jpeg(b.arena, @intCast(sideOf(n)))});
}

fn pngZeroBomb(b: *Bench, n: u64) !void {
    try b.time(decodeImage, .{try inputs.zeroPng(b.arena, sideOf(n))});
}

fn pngOverlongStream(b: *Bench, n: u64) !void {
    try b.time(decodeImage, .{try inputs.png(b.arena, .{ .side = 64, .stream = try inputs.zeroZlib(b.arena, n) })});
}

fn decodeUri(_: *Bench, a: Allocator, uri: []const u8) !u64 {
    var surface = try media.decodeDataUri(a, uri, .{});
    defer surface.deinit(a);
    return surface.pixelCount();
}

fn dataUri(b: *Bench, n: u64) !void {
    const stream = try inputs.zeroZlib(b.arena, inputs.rowsLen(64));
    const bare = try inputs.png(b.arena, .{ .side = 64, .stream = stream });
    const padding = try b.arena.alloc(u8, n - bare.len - 12);
    @memset(padding, 'x');
    const file = try inputs.png(b.arena, .{ .side = 64, .stream = stream, .padding = padding });
    std.debug.assert(file.len == n);
    const prefix = "data:image/png;base64,";
    const encoder = std.base64.standard.Encoder;
    const uri = try b.arena.alloc(u8, prefix.len + encoder.calcSize(file.len));
    @memcpy(uri[0..prefix.len], prefix);
    _ = encoder.encode(uri[prefix.len..], file);
    try b.time(decodeUri, .{uri});
}

fn fuzzHeaders(_: *Bench, a: Allocator, n: u64, seeds: []const []const u8) !u64 {
    var state: std.Random.DefaultPrng = .init(n);
    const random = state.random();
    var buffer: [1024]u8 = undefined;
    var refused: u64 = 0;
    for (0..n) |i| {
        const seed = seeds[i % seeds.len];
        const file = buffer[0 .. seed.len - random.uintLessThan(usize, 8) * @intFromBool(i % 5 == 0)];
        @memcpy(file, seed[0..file.len]);
        for (0..random.intRangeAtMost(usize, 1, 6)) |_| file[random.uintLessThan(usize, @min(file.len, 320))] = random.int(u8);
        if (media.probeHeader(file)) |_| {} else |_| refused += 1;
        // Few of the changed sizes are small, and the limits here are for headers, not for pixels.
        var surface = media.decodeImage(a, file, .{ .max_width = 512, .max_height = 512 }) catch |err| {
            if (err == error.OutOfMemory) return err;
            refused += 1;
            continue;
        };
        surface.deinit(a);
    }
    return refused;
}

fn headerFuzz(b: *Bench, n: u64) !void {
    const a = b.arena;
    const small_png = try inputs.zeroPng(a, 8);
    const small_jpeg = try inputs.jpeg(a, 8);
    const markers = try std.mem.concat(a, u8, &.{ &.{ 0xff, 0xd8 }, try inputs.repeat(a, "", "\xff\xe5\x00\x02", 100, ""), small_jpeg[2..] });
    try b.time(fuzzHeaders, .{ n, @as([]const []const u8, &.{ small_png, small_jpeg, markers }) });
}

fn pngChunkFlood(b: *Bench, n: u64) !void {
    const stream = try inputs.zeroZlib(b.arena, inputs.rowsLen(8));
    try b.time(decodeImage, .{try inputs.png(b.arena, .{ .side = 8, .stream = stream, .empty_chunks = n })});
}

// HTML.

fn parseHtml(_: *Bench, a: Allocator, text: []const u8) !u64 {
    var doc = try html.parse(a, text, .{});
    defer doc.deinit();
    return doc.nodes.items.len;
}

fn htmlDocument(b: *Bench, n: u64) !void {
    try b.time(parseHtml, .{try inputs.article(b.arena, n)});
}

fn htmlTextMerge(b: *Bench, n: u64) !void {
    try b.time(parseHtml, .{try inputs.repeat(b.arena, "<p>", "x</z>", n, "")});
}

fn htmlAdoptionDeep(b: *Bench, n: u64) !void {
    const open = try inputs.repeat(b.arena, "", "<b><i>", n, "x");
    try b.time(parseHtml, .{try inputs.repeat(b.arena, open, "</b></i>", n, "")});
}

fn htmlAdoptionFlat(b: *Bench, n: u64) !void {
    try b.time(parseHtml, .{try inputs.repeat(b.arena, "", "<b><i>x</b></i>", n, "")});
}

fn htmlFormattingRebuild(b: *Bench, n: u64) !void {
    try b.time(parseHtml, .{try inputs.repeat(b.arena, "<p><b><i><u><s><em>x", "<p>x", n, "")});
}

fn htmlEntities(b: *Bench, n: u64) !void {
    try b.time(parseHtml, .{try inputs.repeat(b.arena, "<p>", "&amp;&mdash;&notin;&copy", n / 4, "")});
}

fn htmlNulScript(b: *Bench, n: u64) !void {
    try b.time(parseHtml, .{try inputs.repeat(b.arena, "<script>", "\x00", n, "</script>")});
}

fn htmlNulRawtext(b: *Bench, n: u64) !void {
    try b.time(parseHtml, .{try inputs.repeat(b.arena, "<style>", "\x00", n, "</style>")});
}

fn htmlInputCap(b: *Bench, n: u64) !void {
    try b.time(parseHtml, .{try inputs.repeat(b.arena, "<p>", "x", n - 3, "")});
}

// CSS.

/// A list with 200 items, every tenth with a paragraph in it.
fn listElements(a: Allocator) ![]css.Element {
    var out: std.ArrayList(css.Element) = .empty;
    try out.appendSlice(a, &.{ .{ .tag = "html" }, .{ .tag = "body", .parent = 0 }, .{ .tag = "ul", .parent = 1 } });
    var before: ?usize = null;
    for (0..200) |i| {
        const at = out.items.len;
        const classes = try a.alloc([]const u8, 2);
        for (classes, [2]usize{ i % 50, i * 7 }) |*class, k| class.* = try std.fmt.allocPrint(a, "c{d}", .{k});
        try out.append(a, .{ .tag = "li", .classes = classes, .parent = 2, .prev_sibling = before });
        if (before) |other| out.items[other].next_sibling = at;
        before = at;
        if (i % 10 == 0) try out.append(a, .{ .tag = "p", .classes = classes, .parent = at });
    }
    try css.selector.numberSiblings(a, out.items);
    return out.items;
}

const screen: css.MediaContext = .{ .viewport_width = 1280, .viewport_height = 800 };

/// Returns how many declarations the elements have. `property` is one that an item should have.
fn styleList(b: *Bench, a: Allocator, text: []const u8, elements: []const css.Element, property: []const u8) !u64 {
    var sheet = try css.parser.parseStylesheet(a, text, .{});
    defer sheet.deinit();
    const Cascade = css.cascade.Cascade;
    var styles: css.StyleSet = .init(a, try Cascade.init(a, &.{.{ .sheet = &sheet }}, screen, .{}));
    defer styles.deinit();
    try styles.beginPass();
    var computed: [300]*const css.StyleSet.Shared = undefined;
    var ancestors: [300]css.AncestorFilter = undefined;
    var work: u64 = 0;
    for (elements, 0..) |element, i| {
        ancestors[i] = if (element.parent) |p| ancestors[p].below(elements[p]) else .{};
        computed[i] = try styles.styleOf(elements, i, &ancestors[i], null, if (element.parent) |p| computed[p] else null);
        work += computed[i].style.properties.count();
    }
    if (property.len > 0 and computed[3].style.properties.get(property) == null) b.cap("the declaration is dropped");
    return work;
}

fn cssSimpleRules(b: *Bench, n: u64) !void {
    try b.time(styleList, .{ try inputs.rules(b.arena, n, false), try listElements(b.arena), "" });
}

fn cssComplexSelectors(b: *Bench, n: u64) !void {
    try b.time(styleList, .{ try inputs.rules(b.arena, n, true), try listElements(b.arena), "" });
}

fn cssRootProperties(b: *Bench, n: u64) !void {
    try b.time(styleList, .{ try inputs.rootProperties(b.arena, n), try listElements(b.arena), "width" });
}

fn resolveVars(_: *Bench, a: Allocator, properties: *const std.StringHashMap([]const u8)) !u64 {
    const text = try css.values.resolveVars(a, "var(--v0)", properties, .{});
    defer a.free(text);
    return text.len;
}

/// Properties that each name the next one, up to a last one that is a length.
fn varChain(a: Allocator, n: u64) !std.StringHashMap([]const u8) {
    var properties: std.StringHashMap([]const u8) = .init(a);
    for (0..n) |i| {
        const text = if (i + 1 == n) "1px" else try std.fmt.allocPrint(a, "var(--v{d}, 2px)", .{i + 1});
        try properties.put(try std.fmt.allocPrint(a, "--v{d}", .{i}), text);
    }
    return properties;
}

fn cssVarChain(b: *Bench, n: u64) !void {
    try b.time(resolveVars, .{&try varChain(b.arena, n)});
}

/// Properties of `:root` that each name the next one, `refs` times, and what the last one says.
fn varSheet(a: Allocator, n: u64, refs: usize, fallback: []const u8, last: []const u8) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try w.writeAll(":root{");
    for (0..n) |i| {
        try w.print("--v{d}:", .{i});
        for (0..refs) |_| if (i + 1 == n) {
            try w.writeAll(last);
            break;
        } else try w.print("var(--v{d}{s})", .{ i + 1, fallback });
        try w.writeByte(';');
    }
    try w.writeAll("}li{width:var(--v0,3px)}");
    return out.written();
}

fn cssVarCycle(b: *Bench, n: u64) !void {
    try b.time(styleList, .{ try varSheet(b.arena, n, 1, ",2px", "var(--v0)"), try listElements(b.arena), "width" });
    // The cascade drops a property that is in a cycle and one that is too deep alike, and the items
    // have a width either way. A chain of the same length has no cycle, so only its depth can stop it.
    const chain = try varChain(b.arena, n);
    _ = css.values.resolveVars(b.arena, chain.get("--v0").?, &chain, .{}) catch |err| switch (err) {
        error.VarDepthExceeded => b.cap("the depth limit comes before the cycle is found"),
        else => return err,
    };
}

fn cssVarFanOut(b: *Bench, n: u64) !void {
    // Four at each step, so 4^n in all. They come to nothing, as the text of a value has a limit.
    try b.time(styleList, .{ try varSheet(b.arena, n + 1, 4, "", "var(--none,)"), try listElements(b.arena), "" });
}

fn cssNestedMedia(b: *Bench, n: u64) !void {
    const open = try inputs.repeat(b.arena, "", "@media (min-width:1px){", n, "li{width:1px}");
    try b.time(styleList, .{ try inputs.repeat(b.arena, open, "}", n, ""), try listElements(b.arena), "width" });
}

fn parseLength(_: *Bench, _: Allocator, text: []const u8) !u64 {
    std.mem.doNotOptimizeAway(css.values.parseLength(text) orelse return error.NotALength);
    return 1;
}

fn cssNestedCalc(b: *Bench, n: u64) !void {
    const open = try inputs.repeat(b.arena, "", "calc(1px + ", n, "1px");
    try b.time(parseLength, .{try inputs.repeat(b.arena, open, ")", n, "")});
}

// Layout and painting.

fn solve(_: *Bench, a: Allocator, n: u64) !u64 {
    const fallback: layout.FallbackMeasurer = .{ .advance_ratio = 0.5 };
    const columns = [_]layout.TrackSize{ .{ .fr = 1 }, .{ .fr = 1 }, .{ .fr = 1 }, .{ .fr = 1 } };
    var tree: layout.LayoutTree = .init(a, 1280, 800);
    defer tree.deinit();
    const root = try tree.addNode(.document, .{ .width = .{ .px = 1280 } });
    var row: usize = 0;
    while (tree.nodes.items.len < n) : (row += 1) {
        const box = try tree.addNode(.element, if (row % 2 == 0)
            .{ .display = .flex, .column_gap = 4 }
        else
            .{ .display = .grid, .column_gap = 4, .row_gap = 4, .grid_template_columns = &columns });
        for (0..8) |_| {
            const item = try tree.addNode(.element, .{ .flex_grow = 1 });
            try tree.appendChild(item, try tree.addText("Some words", .{ .display = .inline_flow }));
            try tree.appendChild(box, item);
        }
        try tree.appendChild(root, box);
    }
    try layout.layoutTree(&tree, fallback.measurer());
    return tree.nodes.items.len;
}

fn layoutSolve(b: *Bench, n: u64) !void {
    try b.time(solve, .{n});
}

const Painted = struct { width: u32 = 1280, height: u32 = 800, least_nodes: u64 = 0, shadows: u64 = 0 };

fn paint(b: *Bench, a: Allocator, text: []const u8, how: Painted) !u64 {
    var page = try render.renderPage(a, text, .{ .viewport_width = how.width, .viewport_height = how.height });
    defer page.deinit();
    const made = page.page.tree.nodes.items.len;
    if (made < how.least_nodes) b.cap("boxes are missing");
    const shadows = page.page.shadows.items.len;
    if (shadows < how.shadows) b.cap(try std.fmt.allocPrint(b.arena, "only {d} shadows are painted", .{shadows}));
    return made;
}

fn nested(b: *Bench, n: u64, style: []const u8, open: []const u8, close: []const u8) !void {
    const start = try std.mem.concat(b.arena, u8, &.{ "<!doctype html><style>", style, "</style><body>" });
    const opened = try inputs.repeat(b.arena, start, open, n, "x");
    try b.time(paint, .{ try inputs.repeat(b.arena, opened, close, n, ""), Painted{ .least_nodes = n } });
}

fn nestedFlex(b: *Bench, n: u64) !void {
    // Rows and columns by turns, as in the frame of an application.
    try nested(b, n / 2, "div,main{display:flex;flex:1}main{flex-direction:column}", "<div><main>", "</main></div>");
}

fn nestedGrid(b: *Bench, n: u64) !void {
    try nested(b, n, "div{display:grid;grid-template-columns:auto 1fr}", "<div>", "</div>");
}

fn nestedTable(b: *Bench, n: u64) !void {
    // Each table is four elements deep.
    try nested(b, n / 4, "", "<table><tbody><tr><td>", "</table>");
}

fn renderPage(b: *Bench, n: u64) !void {
    try b.time(paint, .{ try inputs.page(b.arena, n), Painted{ .least_nodes = n * 8 / 10 } });
}

fn renderLayers(b: *Bench, n: u64) !void {
    try b.time(paint, .{ try inputs.layers(b.arena, n), Painted{ .least_nodes = n, .shadows = n } });
}

fn renderViewport(b: *Bench, n: u64) !void {
    const width: u32 = switch (n) {
        800 * 600 => 800,
        1920 * 1080 => 1920,
        else => 4096,
    };
    try b.time(paint, .{ try inputs.page(b.arena, 1_000), Painted{ .width = width, .height = @intCast(n / width) } });
}

fn browse(_: *Bench, a: Allocator, text: []const u8) !u64 {
    var browser = try engine.BrowserEngine.init(a, .{ .viewport_width = 1280, .viewport_height = 800 });
    defer browser.deinit();
    try browser.navigateHtml("https://app.example.test/", text);
    a.free(try browser.renderRgba(a));
    return (try browser.ensureLayout()).tree.nodes.items.len;
}

fn enginePage(b: *Bench, n: u64) !void {
    try b.time(browse, .{try inputs.page(b.arena, n)});
}

// JavaScript, with the limits of a page.

fn evaluate(b: *Bench, a: Allocator, source: []const u8, limits: js.Limits) !u64 {
    var vm = try js.Engine.init(a, limits);
    defer vm.deinit();
    const value = vm.eval(source) catch |err| {
        if (err == error.JsException) if (vm.lastException()) |thrown| switch (thrown) {
            .err => |e| b.result.detail = try std.fmt.allocPrint(b.arena, "{s}: {s}", .{ e.name, e.message }),
            else => {},
        };
        return err;
    };
    return switch (value) {
        .number => |x| @intFromFloat(x),
        else => 0,
    };
}

const page_limits = (engine.EngineLimits{}).js;

fn script(b: *Bench, n: u64, comptime source: []const u8) !void {
    try b.time(evaluate, .{ try std.fmt.allocPrint(b.arena, "const N = {d};\n" ++ source, .{n}), page_limits });
}

fn jsObjects(b: *Bench, n: u64) !void {
    try script(b, n,
        \\const all = [];
        \\for (let i = 0; i < N; i++) all.push({{ id: i, name: 'n' + i, next: all[i - 1] }});
        \\let sum = 0;
        \\for (const o of all) sum += o.id + o.name.length;
        \\sum
    );
}

fn jsStrings(b: *Bench, n: u64) !void {
    try script(b, n,
        \\let text = '';
        \\for (let i = 0; i < N; i++) text += 'item ' + i + ';';
        \\text.split(';').map(s => s.slice(5)).join('').length
    );
}

fn jsArrayOps(b: *Bench, n: u64) !void {
    try script(b, n,
        \\const a = Array.from({{ length: N }}, (_, i) => (i * 7919) % 1000003);
        \\a.sort((x, y) => x - y);
        \\a.map(x => x + 1).filter(x => x % 2).reduce((s, x) => s + x, 0)
    );
}

fn jsJson(b: *Bench, n: u64) !void {
    try script(b, n,
        \\const row = '{{"id":12345,"name":"Ada","tags":["a","b",{{"deep":[1,2,3]}}]}}';
        \\const text = '[' + (row + ',').repeat(Math.floor(N / (row.length + 1)) - 1) + row + ']';
        \\JSON.stringify(JSON.parse(text)).length
    );
}

fn jsJsonDepth(b: *Bench, n: u64) !void {
    try script(b, n, "JSON.stringify(JSON.parse('['.repeat(N) + ']'.repeat(N))).length");
}

fn jsRedos(b: *Bench, n: u64) !void {
    try script(b, n, "Number(/(a+)+$/.test('a'.repeat(N) + '!'))");
}

fn jsClosures(b: *Bench, n: u64) !void {
    try script(b, n,
        \\let last = () => 0;
        \\const all = [];
        \\for (let i = 0; i < N; i++) {{ const before = last; last = () => i + (i % 100 ? before() : 0); all.push(last); }}
        \\let sum = 0;
        \\for (let i = 0; i < N; i += 50) sum += all[i]();
        \\sum
    );
}

fn jsMapSetChurn(b: *Bench, n: u64) !void {
    try script(b, n,
        \\const map = new Map(), set = new Set();
        \\for (let round = 0; round < 4; round++) {{
        \\  for (let i = 0; i < N; i++) {{ map.set('k' + i, {{ i, junk: [i, round] }}); set.add(i * round); }}
        \\  for (let i = round % 2; i < N; i += 2) {{ map.delete('k' + i); set.delete(i); }}
        \\}}
        \\map.size + set.size
    );
}

fn jsInfiniteLoop(b: *Bench, n: u64) !void {
    var limits = page_limits;
    limits.max_instructions = n;
    try b.time(evaluate, .{ @as([]const u8, "for (;;) {}"), limits });
}
