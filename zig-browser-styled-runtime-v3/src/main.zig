const std = @import("std");
const paint = @import("painter");
const transport = @import("transport");
const initial_origin = @import("programmatic_origin.zig");
const file_control_origin = @import("file_control_origin.zig");
const oracle = @import("browser_tree");
const response_document_input = @import("response_document_input.zig");

fn htmlReference(source: []const u8, attribute: bool, utf8: *[8]u8) ?paint.CharacterReference {
    const match = oracle.character_refs.consumeReference(source, if (attribute) .attribute else .data, utf8) orelse return null;
    return .{ .consumed = match.consumed, .utf8_len = match.utf8_len };
}
const scripted = @import("scripted_page");
const stable = @import("stable_page");
const journey = @import("journey_http.zig");
const owned_journey = @import("owned_journey.zig");
const pending_replay = @import("pending_responsive_replay.zig");
const pending_opaque = @import("pending_opaque_host.zig");

pub fn main(init: std.process.Init) u8 {
    // One sequential stream owns all diagnostics, even if stderr is
    // redirected to a regular file. A second positional writer starts at
    // offset zero and can overwrite the actionable certification receipt.
    var buffer: [256]u8 = undefined;
    var stderr = std.Io.File.stderr().writerStreaming(init.io, &buffer);
    run(init, &stderr.interface) catch |err| {
        if (err == error.InvalidPort or err == error.InvalidViewportArgument) {
            stderr.interface.writeAll("usage: zig-styled-browser PORT|snapshot [--document-path PATH] [--http-html-bytes] [--capture-css-imports] [--capture-origin HTTPS_ORIGIN [--capture-font-face|--capture-font-face-italic FAMILY WEIGHT ROUTE WOFF2_SHA SFNT_SHA WOFF2_FILE SFNT_FILE]... [--capture-unavailable-local-font FAMILY ORACLE_SHA] [--capture-tailwind-stock-fonts INTER_REG INTER_BOLD MONO_REG MONO_BOLD [--capture-tailwind-stock-italic INTER_ITALIC]] [--capture-react-stock-fonts NOTO_REG NOTO_BOLD LIBERATION_MONO DEJAVU_MONO] [--capture-vercel-stock-fonts SERIF_REG SERIF_BOLD MONO_REG MONO_BOLD] [--capture-image-input SOURCE_SHA --expect-image-unavailable PATH | --expect-image-svg PATH SHA256 BYTES] [--expand-captured-css-budget] [--capture-sheet ROOT_RELATIVE_PATH]... [--capture-foreign-sheet HTTPS_URL SHA256]...] [--certify-static [--fixed-first-frame | --sticky-scroll-snapshot] [--container-first-frame | --linked-container-first-frame] [--standards-body-flow [--recover-static-html [--parser-live-dom] | --static-xhtml] [--font-regular FILE [--font-bold FILE] [--stock-ordinary-default-serif] [--font-punctuation-fallback FILE] [--wpt-ahem-css FILE --wpt-ahem-font FILE]]]] [--fixture-block-flow] [--reduced-motion reduce|no-preference] [--preferred-color-scheme light|dark] [--viewport WIDTH HEIGHT] [--scroll Y] | [--scripted | --stable] [--activate REVISION ID]... | PORT --document-path PATH --captured-scripted ORIGIN HTML_SHA HREF CSS_SHA [--stylesheet HREF CSS_SHA]... [--activate REVISION ID]... | PORT --local-journey [--revalidate-local | --http-html-bytes] --font-regular FILE [--font-bold FILE] [--owned-passive-default-serif DIGEST_PINNED_FONT_FILE]\n       zig-styled-browser inspect-document inert|inline-dom|inline-writes < HTML\n") catch {};
        } else {
            stderr.interface.print("zig-styled-browser: {s}\n", .{@errorName(err)}) catch {};
        }
        stderr.interface.flush() catch {};
        return if (err == error.InvalidPort or err == error.InvalidViewportArgument) 2 else 1;
    };
    return 0;
}

fn run(init: std.process.Init, diagnostics: *std.Io.Writer) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2 or args[1].len == 0) return error.InvalidPort;
    if (std.mem.eql(u8, args[1], "inspect-image-sources")) return @import("inspect_image_sources.zig").run(init, args[2..]);
    if (std.mem.eql(u8, args[1], "inspect-document")) return @import("inspect_document.zig").run(init, args[2..]);
    if (args.len >= 5 and std.mem.eql(u8, args[2], "--document-path") and
        std.mem.eql(u8, args[4], "--captured-scripted"))
        return runCapturedScripted(init, args[1], args[3], args[5..]);
    if (std.mem.eql(u8, args[1], "scroll-fixture")) return @import("scroll_fixture.zig").run(init, args[2..]);
    if (std.mem.eql(u8, args[1], "linked-scroll-fixture")) return @import("linked_scroll_fixture.zig").run(init, args[2..]);
    if (std.mem.eql(u8, args[1], "linked-scroll-pair")) return @import("linked_scroll_pair.zig").run(init, args[2..], diagnostics);
    var options = paint.default_options;
    var saw_viewport = false;
    var saw_scroll = false;
    var use_scripted_view = false;
    var document_path: ?[]const u8 = null;
    var http_html_bytes = false;
    var capture_origin: ?transport.CaptureOrigin = null;
    var capture_origin_raw: ?[]const u8 = null;
    const Absence = struct { family: []const u8, evidence_sha: []const u8 };
    var capture_absence: ?Absence = null;
    var stock_profile: paint.StockProfile = .tailwind;
    var archive_noto_italic_path: ?[]const u8 = null;
    var archive_inter_italic_path: ?[]const u8 = null;
    var stock_font_paths: ?[4][]const u8 = null;
    const FontArgs = struct { family: []const u8, weight: u16, style: paint.CapturedFonts.Style, route: []const u8, woff_sha: [32]u8, sfnt_sha: [32]u8, woff_file: []const u8, sfnt_file: []const u8 };
    var font_args: [paint.CapturedFonts.max_faces]FontArgs = undefined;
    var font_count: usize = 0;
    var capture_routes: [paint.max_expanded_captured_linked_stylesheets][]const u8 = undefined;
    var capture_route_count: usize = 0;
    var image_digest: ?[32]u8 = null;
    var pending_responsive_routes: [paint.OfflineImageCapture.Batch.max_owners][]const u8 = undefined;
    var pending_responsive_count: usize = 0;
    var pending_literal_png_route: ?[]const u8 = null;
    var opaque_intent: ?*pending_opaque.Arguments = null;
    defer if (opaque_intent) |explicit| init.gpa.destroy(explicit);
    var image_routes: [paint.OfflineImageCapture.exact_react_terminal_route_count]paint.OfflineImageCapture.Route = undefined;
    var image_envelope: paint.OfflineImageCapture.Envelope = .ordinary;
    var react_archive_desktop_1024 = false;
    var image_route_count: usize = 0;
    var expanded_capture_css_budget = false;
    var capture_css_imports = false;
    var foreign_sheets: [paint.max_expanded_captured_linked_stylesheets]transport.ForeignStylesheet = undefined;
    var foreign_count: usize = 0;
    var motion: ?paint.MotionPreference = null;
    var color: ?paint.ColorPreference = null;
    var certify_static = false;
    var fixed_first_frame = false;
    var sticky_scroll_snapshot = false;
    var container_first_frame = false;
    var linked_container_first_frame = false;
    var standards_body_flow = false;
    var recover_static_html = false;
    var parser_live_dom = false;
    var use_static_xhtml = false;
    var font_regular: ?[]const u8 = null;
    var font_bold: ?[]const u8 = null;
    var stock_ordinary_default_serif = false;
    var passive_default_serif_file: ?[]const u8 = null;
    var font_punctuation_fallback: ?[]const u8 = null;
    var ahem_css: ?[]const u8 = null;
    var ahem_font: ?[]const u8 = null;
    var fixture_block_flow = false;
    var use_stable_view = false;
    var local_journey = false;
    var revalidate_local = false;
    var owned_routes: owned_journey.Routes = .{};
    var owned_form_value: ?paint.OwnedFormValue = null;
    var owned_form_edit_css_sha: ?[32]u8 = null;
    const form_submit = @import("owned_form_submit_session.zig");
    var owned_form_result: ?form_submit.Pin = null;
    const Activation = struct { generation: u32, id: []const u8 };
    var activations: [8]Activation = undefined;
    var count: usize = 0;
    var i: usize = 2;
    while (i < args.len) {
        if (std.mem.eql(u8, args[i], "--viewport") and !saw_viewport and i + 2 < args.len) {
            options.width = try number(u32, args[i + 1], error.InvalidViewportArgument);
            options.height = try number(u32, args[i + 2], error.InvalidViewportArgument);
            // Bound raster size and keep the projected content width positive.
            if (!(journey.ScrollViewport{ .width = options.width, .height = options.height }).valid())
                return error.InvalidViewportArgument;
            saw_viewport = true;
            i += 3;
        } else if (std.mem.eql(u8, args[i], "--scroll") and !saw_scroll and i + 1 < args.len) {
            options.scroll_y = try number(u32, args[i + 1], error.InvalidViewportArgument);
            if (options.scroll_y > 16_777_216) return error.InvalidViewportArgument;
            saw_scroll = true;
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--document-path") and document_path == null and i + 1 < args.len) {
            document_path = args[i + 1];
            i += 2;
        } else if (owned_form_value == null and i + 3 < args.len and
            (std.mem.eql(u8, args[i], "--owned-form-value") or std.mem.eql(u8, args[i], "--owned-form-edit")))
        {
            var digest: [32]u8 = undefined;
            if (args[i + 1].len != 64) return error.InvalidOwnedFormValueDigest;
            _ = std.fmt.hexToBytes(&digest, args[i + 1]) catch return error.InvalidOwnedFormValueDigest;
            const edit = std.mem.eql(u8, args[i], "--owned-form-edit");
            if (edit) {
                var css_digest: [32]u8 = undefined;
                if (args[i + 3].len != 64) return error.InvalidOwnedFormStylesheetDigest;
                _ = std.fmt.hexToBytes(&css_digest, args[i + 3]) catch return error.InvalidOwnedFormStylesheetDigest;
                owned_form_edit_css_sha = css_digest;
            }
            owned_form_value = .{ .document_sha256 = digest, .input_id = args[i + 2], .value = if (edit) "" else args[i + 3] };
            i += 4;
        } else if (std.mem.eql(u8, args[i], "--owned-form-result") and owned_form_result == null and i + 2 < args.len) {
            var digest: [32]u8 = undefined;
            if (args[i + 2].len != 64) return error.InvalidOwnedFormResultDigest;
            _ = std.fmt.hexToBytes(&digest, args[i + 2]) catch return error.InvalidOwnedFormResultDigest;
            owned_form_result = .{ .target = args[i + 1], .body_sha256 = digest };
            i += 3;
        } else if (std.mem.eql(u8, args[i], "--http-html-bytes") and !http_html_bytes) {
            http_html_bytes = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--capture-css-imports") and !capture_css_imports) {
            capture_css_imports = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--capture-origin") and capture_origin == null and i + 1 < args.len) {
            capture_origin = try transport.CaptureOrigin.parse(args[i + 1]);
            capture_origin_raw = args[i + 1];
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--capture-unavailable-local-font") and capture_absence == null and i + 2 < args.len) {
            capture_absence = .{ .family = args[i + 1], .evidence_sha = args[i + 2] };
            i += 3;
        } else if (std.mem.eql(u8, args[i], "--capture-react-stock-italic") and archive_noto_italic_path == null and i + 1 < args.len) {
            archive_noto_italic_path = args[i + 1];
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--capture-tailwind-stock-italic") and archive_inter_italic_path == null and i + 1 < args.len) {
            archive_inter_italic_path = args[i + 1];
            i += 2;
        } else if ((std.mem.eql(u8, args[i], "--capture-tailwind-stock-fonts") or std.mem.eql(u8, args[i], "--capture-react-stock-fonts") or std.mem.eql(u8, args[i], "--capture-vercel-stock-fonts")) and stock_font_paths == null and i + 4 < args.len) {
            if (std.mem.eql(u8, args[i], "--capture-react-stock-fonts")) stock_profile = .react;
            if (std.mem.eql(u8, args[i], "--capture-vercel-stock-fonts")) stock_profile = .vercel;
            stock_font_paths = .{ args[i + 1], args[i + 2], args[i + 3], args[i + 4] };
            i += 5;
        } else if ((std.mem.eql(u8, args[i], "--capture-font-face") or std.mem.eql(u8, args[i], "--capture-font-face-italic")) and i + 7 < args.len) {
            if (font_count == font_args.len) return error.FaceLimit;
            var woff_sha: [32]u8 = undefined;
            var sfnt_sha: [32]u8 = undefined;
            _ = std.fmt.hexToBytes(&woff_sha, args[i + 4]) catch return error.InvalidCaptureFontDigest;
            _ = std.fmt.hexToBytes(&sfnt_sha, args[i + 5]) catch return error.InvalidCaptureFontDigest;
            if (args[i + 4].len != 64 or args[i + 5].len != 64) return error.InvalidCaptureFontDigest;
            font_args[font_count] = .{ .family = args[i + 1], .weight = try number(u16, args[i + 2], error.InvalidCaptureFontWeight), .style = if (std.mem.endsWith(u8, args[i], "-italic")) .italic else .normal, .route = args[i + 3], .woff_sha = woff_sha, .sfnt_sha = sfnt_sha, .woff_file = args[i + 6], .sfnt_file = args[i + 7] };
            font_count += 1;
            i += 8;
        } else if (std.mem.eql(u8, args[i], "--capture-react-desktop-1024") and !react_archive_desktop_1024) {
            react_archive_desktop_1024 = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--capture-react-terminal-image-envelope") and image_envelope == .ordinary and image_route_count == 0) {
            image_envelope = .react_terminal_v1;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--trace-opaque-image-lease") and i + 2 < args.len) {
            const name = std.meta.stringToEnum(paint.OfflineImageCapture.PendingOnly.Kind, args[i + 1]) orelse return error.UnprovedOpaqueRoster;
            const route = args[i + 2];
            try pending_opaque.Arguments.validateOne(name, route);
            const roster_args = opaque_intent orelse start: {
                const heap = try init.gpa.create(pending_opaque.Arguments);
                heap.count = 0;
                opaque_intent = heap;
                break :start heap;
            };
            try roster_args.add(name, route);
            i += 3;
        } else if (std.mem.eql(u8, args[i], "--trace-literal-png-lease") and pending_literal_png_route == null and i + 1 < args.len) {
            if (!paint.OfflineImageCapture.rootResourcePath(args[i + 1]) or !std.mem.endsWith(u8, args[i + 1], ".png"))
                return error.UnprovedBackgroundImageRoute;
            pending_literal_png_route = args[i + 1];
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--trace-responsive-lease") and i + 1 < args.len) {
            if (!paint.OfflineImageCapture.rootResourcePath(args[i + 1]) or
                pending_responsive_count >= pending_responsive_routes.len)
                return error.UnprovedBackgroundImageRoute;
            for (pending_responsive_routes[0..pending_responsive_count]) |prior| {
                if (std.mem.eql(u8, prior, args[i + 1])) return error.UnprovedBackgroundImageRoute;
            }
            pending_responsive_routes[pending_responsive_count] = args[i + 1];
            pending_responsive_count += 1;
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--capture-image-input") and image_digest == null and i + 1 < args.len) {
            var digest: [32]u8 = undefined;
            if (args[i + 1].len != 64) return error.UnprovedBackgroundCaptureSource;
            _ = std.fmt.hexToBytes(&digest, args[i + 1]) catch return error.UnprovedBackgroundCaptureSource;
            image_digest = digest;
            i += 2;
        } else if ((std.mem.eql(u8, args[i], "--expect-image-svg") or std.mem.eql(u8, args[i], "--expect-image-png") or std.mem.eql(u8, args[i], "--expect-image-rgb8-png") or std.mem.eql(u8, args[i], "--expect-image-jpeg-header")) and i + 3 < args.len) {
            const route = args[i + 1];
            const is_jpeg_header = std.mem.eql(u8, args[i], "--expect-image-jpeg-header");
            const is_rgb8_png = std.mem.eql(u8, args[i], "--expect-image-rgb8-png");
            const is_png = is_rgb8_png or std.mem.eql(u8, args[i], "--expect-image-png");
            if (image_route_count == (if (image_envelope == .ordinary) @as(usize, paint.OfflineImageCapture.max_routes) else image_routes.len) or !paint.OfflineImageCapture.rootResourcePath(route))
                return error.UnprovedBackgroundImageRoute;
            for (image_routes[0..image_route_count]) |row| if (std.mem.eql(u8, route, row.path))
                return error.UnprovedBackgroundImageRoute;
            var digest: [32]u8 = undefined;
            if (args[i + 2].len != 64) return error.UnprovedBackgroundImageDigest;
            _ = std.fmt.hexToBytes(&digest, args[i + 2]) catch return error.UnprovedBackgroundImageDigest;
            const len = try number(u16, args[i + 3], error.UnprovedBackgroundImageOutcome);
            if (len == 0 or @as(usize, len) > (if (is_jpeg_header) paint.OfflineImageCapture.jpeg_header.max_bytes else paint.OfflineImageCapture.max_svg_bytes)) return error.UnprovedBackgroundImageOutcome;
            image_routes[image_route_count] = if (is_jpeg_header)
                .{ .path = route, .jpeg_header = .{ .sha256 = digest, .size = len } }
            else if (is_png)
                .{ .path = route, .png = .{ .sha256 = digest, .size = len }, .png_rgb8 = is_rgb8_png }
            else
                .{ .path = route, .svg = .{ .sha256 = digest, .size = len } };
            image_route_count += 1;
            i += 4;
        } else if ((std.mem.eql(u8, args[i], "--expect-picture-png-geometry") or
            std.mem.eql(u8, args[i], "--expect-picture-jpeg-geometry") or
            std.mem.eql(u8, args[i], "--expect-figure-rgb-geometry")) and i + 5 < args.len)
        {
            const route = args[i + 1];
            if (image_route_count == (if (image_envelope == .ordinary) @as(usize, paint.OfflineImageCapture.max_routes) else image_routes.len) or !paint.OfflineImageCapture.rootResourcePath(route))
                return error.UnprovedBackgroundImageRoute;
            for (image_routes[0..image_route_count]) |row| if (std.mem.eql(u8, route, row.path))
                return error.UnprovedBackgroundImageRoute;
            var digest: [32]u8 = undefined;
            if (args[i + 2].len != 64) return error.UnprovedBackgroundImageDigest;
            _ = std.fmt.hexToBytes(&digest, args[i + 2]) catch return error.UnprovedBackgroundImageDigest;
            const len = try number(u32, args[i + 3], error.UnprovedBackgroundImageOutcome);
            const width = try number(u16, args[i + 4], error.UnprovedBackgroundImageOutcome);
            const height = try number(u16, args[i + 5], error.UnprovedBackgroundImageOutcome);
            const figure = std.mem.eql(u8, args[i], "--expect-figure-rgb-geometry");
            const png = figure or std.mem.eql(u8, args[i], "--expect-picture-png-geometry");
            const max_axis: u16 = if (figure) 1536 else 1024;
            if (len == 0 or len > (if (png) @as(u32, 256 * 1024) else 65535) or
                width == 0 or width > max_axis or height == 0 or height > max_axis)
                return error.UnprovedBackgroundImageOutcome;
            image_routes[image_route_count] = .{ .path = route, .picture = .{
                .pin = .{ .sha256 = digest, .size = len },
                .mime = if (png) .png else .jpeg,
                .upright = .{ .width = width, .height = height },
                .figure_rgb = figure,
            } };
            image_route_count += 1;
            i += 6;
        } else if (std.mem.eql(u8, args[i], "--expect-image-unavailable") and i + 1 < args.len) {
            const route = args[i + 1];
            if (image_route_count == (if (image_envelope == .ordinary) @as(usize, paint.OfflineImageCapture.max_routes) else image_routes.len) or
                !paint.OfflineImageCapture.permitsRoute(image_envelope, route))
                return error.UnprovedBackgroundImageRoute;
            for (image_routes[0..image_route_count]) |row| if (std.mem.eql(u8, route, row.path))
                return error.UnprovedBackgroundImageRoute;
            image_routes[image_route_count] = .{ .path = route };
            image_route_count += 1;
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--expand-captured-css-budget") and !expanded_capture_css_budget) {
            expanded_capture_css_budget = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--capture-sheet") and i + 1 < args.len) {
            if (capture_route_count == capture_routes.len) return error.InvalidCaptureStylesheetRoute;
            const route = args[i + 1];
            try transport.validateCaptureStylesheetRoute(route);
            for (capture_routes[0..capture_route_count]) |prior| {
                if (std.mem.eql(u8, route, prior)) return error.DuplicateCaptureStylesheetRoute;
            }
            capture_routes[capture_route_count] = route;
            capture_route_count += 1;
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--capture-foreign-sheet") and i + 2 < args.len) {
            if (foreign_count == foreign_sheets.len) return error.InvalidCaptureStylesheetIdentity;
            const item = try transport.ForeignStylesheet.parse(args[i + 1], args[i + 2]);
            for (foreign_sheets[0..foreign_count]) |earlier| {
                if (item.aliases(earlier)) return error.DuplicateCaptureStylesheetRoute;
            }
            foreign_sheets[foreign_count] = item;
            foreign_count += 1;
            i += 3;
        } else if (std.mem.eql(u8, args[i], "--reduced-motion") and motion == null and i + 1 < args.len) {
            const value = args[i + 1];
            motion = if (std.mem.eql(u8, value, "reduce")) .reduce else if (std.mem.eql(u8, value, "no-preference"))
                .no_preference
            else
                return error.InvalidViewportArgument;
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--preferred-color-scheme") and color == null and i + 1 < args.len) {
            color = std.meta.stringToEnum(paint.ColorPreference, args[i + 1]) orelse return error.InvalidViewportArgument;
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--fixture-block-flow") and !fixture_block_flow) {
            fixture_block_flow = true;
            options.outer = 0;
            options.padding = 0;
            options.gap = 0;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--certify-static") and !certify_static) {
            certify_static = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--sticky-scroll-snapshot") and !sticky_scroll_snapshot) {
            sticky_scroll_snapshot = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--fixed-first-frame") and !fixed_first_frame) {
            fixed_first_frame = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--container-first-frame") and !container_first_frame) {
            container_first_frame = true;
        } else if (std.mem.eql(u8, args[i], "--linked-container-first-frame") and !linked_container_first_frame) {
            linked_container_first_frame = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--standards-body-flow") and !standards_body_flow) {
            standards_body_flow = true;
            options.outer = 0;
            options.padding = 0;
            options.gap = 0;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--recover-static-html") and !recover_static_html) {
            recover_static_html = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--parser-live-dom") and !parser_live_dom) {
            parser_live_dom = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--static-xhtml") and !use_static_xhtml) {
            use_static_xhtml = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--font-regular") and font_regular == null and i + 1 < args.len) {
            font_regular = args[i + 1];
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--font-bold") and font_bold == null and i + 1 < args.len) {
            font_bold = args[i + 1];
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--owned-passive-default-serif") and passive_default_serif_file == null and i + 1 < args.len) {
            passive_default_serif_file = args[i + 1];
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--stock-ordinary-default-serif") and !stock_ordinary_default_serif) {
            stock_ordinary_default_serif = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--font-punctuation-fallback") and font_punctuation_fallback == null and i + 1 < args.len) {
            font_punctuation_fallback = args[i + 1];
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--wpt-ahem-css") and ahem_css == null and i + 1 < args.len) {
            ahem_css = args[i + 1];
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--wpt-ahem-font") and ahem_font == null and i + 1 < args.len) {
            ahem_font = args[i + 1];
            i += 2;
        } else if (std.mem.eql(u8, args[i], "--scripted") and !use_scripted_view) {
            use_scripted_view = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--local-journey") and !local_journey) {
            local_journey = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--revalidate-local") and !revalidate_local) {
            revalidate_local = true;
            i += 1;
        } else if (i + 4 < args.len and (std.mem.eql(u8, args[i], "--owned-inline-route") or std.mem.eql(u8, args[i], "--owned-static-route"))) {
            try owned_routes.add(if (std.mem.eql(u8, args[i], "--owned-inline-route")) .inline_classic else .passive, args[i + 1 .. i + 5]);
            i += 5;
        } else if (i + 7 < args.len and std.mem.eql(u8, args[i], "--owned-classic-route")) {
            try owned_routes.addExternal(args[i + 1 .. i + 8]);
            i += 8;
        } else if (owned_routes.keyboard_profile == null and
            (std.mem.eql(u8, args[i], "--owned-keyboard") or std.mem.eql(u8, args[i], "--owned-keyboard-scroll")))
        {
            owned_routes.keyboard_profile = if (std.mem.eql(u8, args[i], "--owned-keyboard-scroll")) .scrolling else .flat;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--owned-auto-restore") and owned_routes.history_restoration == .manual) {
            owned_routes.history_restoration = .auto_scroll;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--owned-scroll") and !owned_routes.scroll_profile) {
            owned_routes.scroll_profile = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--owned-click-event") and !owned_routes.click_events) {
            owned_routes.click_events = true;
            i += 1;
        } else if (i + 3 < args.len and std.mem.eql(u8, args[i], "--owned-classic-script")) {
            try owned_routes.classicScript(args[i + 1 .. i + 4]);
            i += 4;
        } else if (i + 3 < args.len and std.mem.eql(u8, args[i], "--owned-parent-edge")) {
            try owned_routes.parentEdge(args[i + 1 .. i + 4]);
            i += 4;
        } else if (std.mem.eql(u8, args[i], "--stable") and !use_stable_view) {
            use_stable_view = true;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--activate") and i + 2 < args.len and count < activations.len) {
            activations[count] = .{ .generation = try number(u32, args[i + 1], error.InvalidViewportArgument), .id = args[i + 2] };
            count += 1;
            i += 3;
        } else return error.InvalidViewportArgument;
    }
    if (owned_form_result != null and owned_form_edit_css_sha == null) return error.UnsupportedOwnedFormValueScope;
    if (owned_form_value != null and
        (std.mem.eql(u8, args[1], "snapshot") or !certify_static or !fixed_first_frame or !standards_body_flow or
            document_path == null or capture_origin == null or capture_route_count != 1 or font_regular == null or
            saw_scroll or local_journey or use_stable_view or use_scripted_view or recover_static_html or parser_live_dom or
            use_static_xhtml or http_html_bytes or count != 0 or image_digest != null or capture_css_imports or
            container_first_frame or linked_container_first_frame or font_count != 0 or foreign_count != 0))
        return error.UnsupportedOwnedFormValueScope;

    // Alternate exact archived aperture, not a new live session or policy.
    if (react_archive_desktop_1024 and (stock_profile != .react or stock_font_paths == null or
        archive_noto_italic_path == null or image_envelope != .react_terminal_v1 or image_digest == null or
        !certify_static or !fixed_first_frame or !standards_body_flow or saw_scroll or options.scroll_y != 0 or
        options.width != 1024 or options.height != 800 or (color orelse .light) != .light or
        (motion orelse .no_preference) != .no_preference or local_journey or use_stable_view or use_scripted_view or
        recover_static_html or use_static_xhtml or http_html_bytes or count != 0))
        return error.InvalidArchiveFontFallbackArguments;
    if (owned_routes.keyboard_profile != null and (!local_journey or !owned_routes.scroll_profile or owned_routes.count == 0))
        return error.UnsupportedOwnedKeyboardScope;
    if (owned_routes.history_restoration == .auto_scroll and (!local_journey or !owned_routes.scroll_profile or owned_routes.count == 0))
        return error.UnsupportedOwnedScrollRestoration;
    if ((owned_routes.count != 0 or owned_routes.parent != null) and !local_journey) return error.InvalidViewportArgument;
    if (revalidate_local and (!local_journey or owned_routes.parent != null or
        (owned_routes.count != 0 and !owned_routes.allowsConditionalStyles()) or
        parser_live_dom or recover_static_html or use_static_xhtml or http_html_bytes or
        capture_origin != null or capture_route_count != 0 or foreign_count != 0 or image_digest != null))
        return error.InvalidRevalidatedJourneyScope;
    if ((owned_routes.parent != null or owned_routes.classic != null or owned_routes.click_events or owned_routes.scroll_profile) and owned_routes.count == 0) return error.InvalidViewportArgument;
    if (local_journey) {
        if (std.mem.eql(u8, args[1], "snapshot") or saw_scroll or use_scripted_view or use_stable_view or count != 0 or
            fixed_first_frame or fixture_block_flow or font_regular == null)
            return error.InvalidViewportArgument;
        certify_static = true;
        standards_body_flow = true;
        options.outer = 0;
        options.padding = 0;
        options.gap = 0;
    }
    const from_stdin = std.mem.eql(u8, args[1], "snapshot");
    if (parser_live_dom and (!from_stdin or !recover_static_html or document_path != null or
        font_regular != null or ahem_css != null or local_journey or capture_origin != null))
        return error.InvalidViewportArgument;
    const captured_recovery = recover_static_html and !from_stdin and http_html_bytes and capture_origin != null and
        document_path != null and capture_route_count != 0 and foreign_count == 0 and !expanded_capture_css_budget;
    if (capture_css_imports and !captured_recovery) return error.InvalidViewportArgument;
    if (http_html_bytes and (from_stdin or !certify_static or
        use_scripted_view or use_stable_view or (local_journey and owned_routes.count != 0) or count != 0 or use_static_xhtml))
        return error.InvalidViewportArgument;
    if (recover_static_html and use_static_xhtml) return error.InvalidViewportArgument;
    if ((recover_static_html or use_static_xhtml) and ((!from_stdin and !captured_recovery) or !standards_body_flow or
        !certify_static or fixed_first_frame or use_scripted_view or use_stable_view or count != 0))
        return error.InvalidViewportArgument;
    if (container_first_frame and (!std.mem.eql(u8, args[1], "snapshot") or !certify_static or !fixed_first_frame or
        !standards_body_flow or recover_static_html or use_static_xhtml or use_scripted_view or use_stable_view or
        count != 0 or ahem_css != null or local_journey))
        return error.InvalidViewportArgument;
    if (linked_container_first_frame and (from_stdin or !certify_static or !fixed_first_frame or !standards_body_flow or
        capture_origin == null or capture_route_count == 0 or foreign_count != 0 or use_scripted_view or use_stable_view or local_journey or
        recover_static_html or use_static_xhtml or container_first_frame or ahem_css != null or count != 0 or saw_scroll))
        return error.InvalidViewportArgument;
    if (use_scripted_view and use_stable_view) return error.InvalidViewportArgument;
    if ((motion != null or color != null or certify_static or fixture_block_flow) and (use_scripted_view or use_stable_view or count != 0)) return error.InvalidViewportArgument;
    if ((use_stable_view or use_scripted_view or count != 0) and (saw_viewport or saw_scroll)) return error.InvalidViewportArgument;
    // This invocation does not navigate a session: the transport rejects
    // fragments and redirects; it does not restore history or execute scripts.
    // Explicit scroll still belongs to the legacy profile unless an
    // independent immutable standards-body snapshot is selected.
    if (sticky_scroll_snapshot and (!saw_scroll or !standards_body_flow or !std.mem.eql(u8, args[1], "snapshot") or
        fixed_first_frame or recover_static_html or use_static_xhtml or container_first_frame or http_html_bytes or
        fixture_block_flow or local_journey or ahem_css != null)) return error.InvalidViewportArgument;
    if ((fixed_first_frame or standards_body_flow) and (!certify_static or (saw_scroll and !sticky_scroll_snapshot) or fixture_block_flow))
        return error.InvalidViewportArgument;
    if ((font_regular != null and !standards_body_flow) or (font_bold != null and font_regular == null))
        return error.InvalidViewportArgument;
    if (stock_ordinary_default_serif and
        (!from_stdin or !certify_static or !standards_body_flow or font_regular == null or font_bold == null or
            document_path != null or http_html_bytes or saw_scroll or fixed_first_frame or sticky_scroll_snapshot or
            recover_static_html or use_static_xhtml or container_first_frame or linked_container_first_frame or
            ahem_css != null or ahem_font != null or font_punctuation_fallback != null or passive_default_serif_file != null or
            capture_origin != null or capture_route_count != 0 or foreign_count != 0 or font_count != 0 or
            stock_font_paths != null or local_journey or use_scripted_view or use_stable_view or count != 0))
        return error.UncertifiedOrdinaryDefaultFont;
    if (font_punctuation_fallback != null and (!std.mem.eql(u8, args[1], "snapshot") or !certify_static or
        !standards_body_flow or fixed_first_frame or font_regular == null or (!recover_static_html and !use_static_xhtml) or ahem_font != null))
        return error.InvalidViewportArgument;
    if ((ahem_css == null) != (ahem_font == null)) return error.InvalidViewportArgument;
    if (ahem_css != null and (!std.mem.eql(u8, args[1], "snapshot") or !certify_static or
        !standards_body_flow or fixed_first_frame or font_regular == null))
        return error.InvalidViewportArgument;
    if (font_count != 0 and (from_stdin or capture_origin == null or !certify_static or !fixed_first_frame or !standards_body_flow or
        capture_route_count == 0 or font_regular != null or font_bold != null or ahem_css != null or font_punctuation_fallback != null or
        foreign_count != 0 or local_journey or use_static_xhtml or recover_static_html or container_first_frame))
        return error.InvalidViewportArgument;
    if (capture_absence != null and font_count == 0) return error.InvalidViewportArgument;
    if (passive_default_serif_file != null and
        (!local_journey or !owned_routes.allowsPassiveDefaultSerif() or font_regular == null or revalidate_local or
            http_html_bytes or font_count != 0 or stock_font_paths != null or capture_origin != null or
            ahem_css != null or font_punctuation_fallback != null or saw_scroll))
        return error.UncertifiedPassiveDefaultFont;
    if (archive_inter_italic_path != null and
        (archive_noto_italic_path != null or stock_font_paths == null or stock_profile != .tailwind or
            from_stdin or saw_scroll or options.scroll_y != 0 or options.width != 1280 or options.height != 800 or
            (color orelse .light) != .light or (motion orelse .no_preference) != .no_preference))
        return error.InvalidArchiveFontFallbackArguments;
    var stock_bytes: [4][]u8 = undefined;
    var acquired_stock: usize = 0;
    defer for (stock_bytes[0..acquired_stock]) |blob| init.gpa.free(blob);
    var stock_fonts: ?paint.StockCapture = null;
    if (stock_font_paths) |paths| {
        const origin = capture_origin_raw orelse return error.InvalidArchiveFontFallbackArguments;
        const exact_route = switch (stock_profile) {
            .tailwind => std.mem.eql(u8, origin, "https://tailwindcss.com") and
                std.mem.eql(u8, document_path orelse "", "/docs/installation/using-vite") and capture_route_count == 2,
            .vercel => std.mem.eql(u8, origin, "https://vercel.com") and
                std.mem.eql(u8, document_path orelse "", "/") and capture_route_count == 3 and
                std.mem.eql(u8, capture_routes[0], "/vc-ap-vercel-marketing/_next/static/immutable/chunks/087d227px4n79.css") and
                std.mem.eql(u8, capture_routes[1], "/vc-ap-vercel-marketing/_next/static/immutable/chunks/3eqwzhsa3sm_x.css") and
                std.mem.eql(u8, capture_routes[2], "/vc-ap-vercel-marketing/_next/static/immutable/chunks/3u82rwmj_1n8p.css") and
                linked_container_first_frame and options.width == 1280 and options.height == 800 and options.scroll_y == 0 and
                (color orelse .light) == .light and (motion orelse .no_preference) == .no_preference,
            .react => std.mem.eql(u8, origin, "https://react.dev") and
                std.mem.eql(u8, document_path orelse "", "/") and capture_route_count == 1 and
                std.mem.eql(u8, capture_routes[0], "/_next/static/css/60bf68a92a5cf55a.css") and
                options.width == (if (react_archive_desktop_1024) @as(u32, 1024) else 1280) and options.height == 800 and options.scroll_y == 0 and
                (color orelse .light) == .light and (motion orelse .no_preference) == .no_preference,
        };
        if (from_stdin or !exact_route or foreign_count != 0 or font_count != 0 or capture_absence != null or
            font_regular != null or font_bold != null or ahem_css != null or font_punctuation_fallback != null or
            recover_static_html or use_static_xhtml or local_journey or use_stable_view or use_scripted_view or
            capture_css_imports or !certify_static or !fixed_first_frame or !standards_body_flow)
            return error.InvalidArchiveFontFallbackArguments;
        for (paths, &stock_bytes) |path, *destination| {
            destination.* = try std.Io.Dir.cwd().readFileAlloc(init.io, path, init.gpa, .limited(1024 * 1024));
            acquired_stock += 1;
        }
        stock_fonts = try paint.StockCapture.initFor(stock_profile, .{ stock_bytes[0], stock_bytes[1], stock_bytes[2], stock_bytes[3] });
    }
    var captured_fonts = paint.CapturedFonts.init(init.gpa);
    defer captured_fonts.deinit();
    if (capture_absence) |proof| try captured_fonts.approveLocalAbsence(capture_origin_raw orelse return error.InvalidViewportArgument, proof.family, proof.evidence_sha);
    for (font_args[0..font_count]) |entry| {
        const origin = capture_origin_raw orelse unreachable;
        const woff = try std.Io.Dir.cwd().readFileAlloc(init.io, entry.woff_file, init.gpa, .limited(paint.CapturedFonts.max_compressed));
        defer init.gpa.free(woff);
        const sfnt = try std.Io.Dir.cwd().readFileAlloc(init.io, entry.sfnt_file, init.gpa, .limited(paint.CapturedFonts.max_sfnt));
        defer init.gpa.free(sfnt);
        try captured_fonts.pin(entry.family, entry.weight, entry.style, .{ .origin = origin, .path = entry.route, .woff2_sha256 = entry.woff_sha, .sfnt_sha256 = entry.sfnt_sha }, .{
            .origin = origin,
            .path = entry.route,
            .raw_woff2 = woff,
            .host_decoded_sfnt = sfnt,
        });
    }

    // The profile binds host-provided, content-verified local faces before
    // opening the document. No HTML, CSS or HTTP response can select a path.
    const regular_bytes = if (font_regular) |file| try std.Io.Dir.cwd().readFileAlloc(init.io, file, init.gpa, .limited(4 * 1024 * 1024)) else null;
    defer if (regular_bytes) |bytes| init.gpa.free(bytes);
    const bold_bytes = if (font_bold) |file| try std.Io.Dir.cwd().readFileAlloc(init.io, file, init.gpa, .limited(4 * 1024 * 1024)) else null;
    defer if (bold_bytes) |bytes| init.gpa.free(bytes);
    const css_bytes = if (ahem_css) |file| try std.Io.Dir.cwd().readFileAlloc(init.io, file, init.gpa, .limited(256)) else null;
    defer if (css_bytes) |bytes| init.gpa.free(bytes);
    const ahem_bytes = if (ahem_font) |file| try std.Io.Dir.cwd().readFileAlloc(init.io, file, init.gpa, .limited(64 * 1024)) else null;
    defer if (ahem_bytes) |bytes| init.gpa.free(bytes);
    const ahem = if (css_bytes) |bytes| try paint.AhemRegistration.init(bytes, ahem_bytes.?) else null;
    const punctuation_bytes = if (font_punctuation_fallback) |file| try std.Io.Dir.cwd().readFileAlloc(init.io, file, init.gpa, .limited(4 * 1024 * 1024)) else null;
    defer if (punctuation_bytes) |bytes| init.gpa.free(bytes);
    var fonts = if (stock_ordinary_default_serif)
        try paint.TrustedFonts.initOrdinaryStockSerif(regular_bytes.?, bold_bytes.?)
    else if (font_count != 0)
        paint.TrustedFonts.withCaptured(&captured_fonts)
    else if (stock_fonts) |*host|
        paint.TrustedFonts.withStock(host)
    else if (regular_bytes) |bytes|
        try paint.TrustedFonts.initWithFallback(bytes, bold_bytes, ahem_bytes, punctuation_bytes)
    else
        null;
    const serif_bytes = if (passive_default_serif_file) |file| try std.Io.Dir.cwd().readFileAlloc(init.io, file, init.gpa, .limited(1024 * 1024)) else null;
    defer if (serif_bytes) |bytes| init.gpa.free(bytes);
    const serif = if (serif_bytes) |bytes| try paint.preparePassiveDefaultSerif(bytes) else null;
    if (serif) |*lease| owned_routes.passive_default_serif = lease;
    var archived_italic: ?[]u8 = null;
    defer if (archived_italic) |bytes| init.gpa.free(bytes);
    if (archive_noto_italic_path) |path| {
        if (stock_fonts == null or stock_profile != .react) return error.InvalidArchiveFontFallbackArguments;
        archived_italic = try std.Io.Dir.cwd().readFileAlloc(init.io, path, init.gpa, .limited(1024 * 1024));
        if (fonts) |*set| try set.registerReactNotoItalic(archived_italic.?) else return error.InvalidArchiveFontFallbackArguments;
    }
    if (archive_inter_italic_path) |path| {
        // The validated stock Tailwind profile above pins the archive URL,
        // original CSS roster and existing reference flags. Font digest
        // and origin binding are verified by the same host-only provider.
        archived_italic = try std.Io.Dir.cwd().readFileAlloc(init.io, path, init.gpa, .limited(1024 * 1024));
        if (fonts) |*set| try set.registerStockItalic(archived_italic.?) else return error.InvalidArchiveFontFallbackArguments;
    }
    var owned: []u8 = undefined;
    const port: ?u16 = if (std.mem.eql(u8, args[1], "snapshot")) null else try number(u16, args[1], error.InvalidPort);
    var responsive_stage: ?paint.OfflineImageCapture.Stage = null;
    var responsive_indexes: [paint.OfflineImageCapture.Batch.max_owners]usize = undefined;
    if (pending_responsive_count != 0) {
        if (image_digest == null or image_envelope != .ordinary or http_html_bytes or saw_scroll or
            sticky_scroll_snapshot or parser_live_dom or react_archive_desktop_1024)
            return error.UnprovedBackgroundCaptureScope;
        for (pending_responsive_routes[0..pending_responsive_count], 0..) |selected, slot_at|
            responsive_indexes[slot_at] = try reserveImageRoute(&image_routes, &image_route_count, selected);
        if (pending_responsive_count == 1) responsive_stage = .{ .index = responsive_indexes[0] };
    }
    const pending_literal_png_index: ?usize = if (pending_literal_png_route) |literal| slot: {
        if (pending_responsive_count < 2 or pending_responsive_count >= paint.OfflineImageCapture.Batch.max_owners)
            return error.UnprovedBackgroundCaptureScope;
        for (image_routes[0..image_route_count]) |row| {
            if (std.mem.eql(u8, literal, row.path)) return error.UnprovedBackgroundImageRoute;
        }
        break :slot try reserveImageRoute(&image_routes, &image_route_count, literal);
    } else null;
    if ((image_digest == null) != (image_route_count == 0)) return error.UnprovedBackgroundCaptureScope;
    if (opaque_intent) |explicit| {
        if (image_digest == null or image_envelope != .ordinary or pending_responsive_count != 0 or
            pending_literal_png_index != null or http_html_bytes or saw_scroll or sticky_scroll_snapshot or
            parser_live_dom or react_archive_desktop_1024 or linked_container_first_frame)
            return error.UnprovedBackgroundCaptureScope;
        try explicit.checkDisjoint(image_routes[0..image_route_count], document_path orelse transport.fixture_path, capture_routes[0..capture_route_count]);
    }
    if (image_envelope == .react_terminal_v1 and (stock_fonts == null or stock_profile != .react or image_digest == null or
        image_route_count != paint.OfflineImageCapture.exact_react_terminal_route_count))
        return error.UnprovedBackgroundCaptureScope;
    if (image_digest != null) {
        if (port == null or capture_origin == null or capture_route_count == 0 or foreign_count != 0 or
            !certify_static or !fixed_first_frame or !standards_body_flow or options.scroll_y != 0 or
            recover_static_html or use_static_xhtml or container_first_frame or capture_css_imports or
            local_journey or use_stable_view or use_scripted_view or count != 0)
            return error.UnprovedBackgroundCaptureScope;
        for (image_routes[0..image_route_count]) |row| {
            if (std.mem.eql(u8, row.path, document_path orelse transport.fixture_path))
                return error.UnprovedBackgroundImageRoute;
            for (capture_routes[0..capture_route_count]) |sheet| if (std.mem.eql(u8, row.path, sheet))
                return error.UnprovedBackgroundImageRoute;
        }
    }
    var image_wire: ImageWire = .{ .io = init.io, .port = port orelse 0, .storage = init.arena.allocator(), .react_terminal = image_envelope == .react_terminal_v1 };
    var image_capture: ?paint.OfflineImageCapture.Capture = if (image_digest) |digest| .{
        .expected = digest,
        .origin = capture_origin_raw.?,
        .document_path = document_path orelse transport.fixture_path,
        .routes = image_routes[0..image_route_count],
        .envelope = image_envelope,
        .stage = if (responsive_stage) |*pending| pending else null,
        .pending_literal_png_index = pending_literal_png_index,
        .witness = .{ .ctx = &image_wire, .observe = ImageWire.observe, .observe_svg = ImageWire.observeSvg, .observe_png = ImageWire.observePng, .observe_picture_png = ImageWire.observePicturePng, .observe_jpeg = ImageWire.observeJpeg },
    } else null;
    if (port == null and document_path != null) return error.InvalidViewportArgument;
    if (expanded_capture_css_budget and capture_route_count + foreign_count == 0)
        return error.InvalidCaptureStylesheetIdentity;
    if ((capture_route_count != 0 or foreign_count != 0) and capture_origin == null) return error.InvalidCaptureOrigin;
    const capture_identity_limit: usize = if (expanded_capture_css_budget)
        paint.max_expanded_captured_linked_stylesheets
    else
        paint.max_captured_linked_stylesheets;
    if (capture_route_count + foreign_count > capture_identity_limit) return error.InvalidCaptureStylesheetIdentity;
    if (capture_origin) |origin| for (foreign_sheets[0..foreign_count]) |sheet| {
        if (sheet.hasOrigin(origin)) return error.InvalidCaptureStylesheetIdentity;
    };
    if (capture_origin != null and (port == null or document_path == null or !certify_static or
        use_scripted_view or use_stable_view or count != 0 or local_journey or (recover_static_html and !captured_recovery) or use_static_xhtml))
        return error.InvalidViewportArgument;
    // All invocation, profile, origin and route guards above have passed.
    // Invalid opt-in syntax and legacy/single commands own no Batch heap.
    const responsive_batch = if (pending_responsive_count > 1)
        try paint.OfflineImageCapture.Batch.acquire(init.gpa, responsive_indexes[0..pending_responsive_count])
    else
        null;
    defer if (responsive_batch) |group| init.gpa.destroy(group);
    if (image_capture) |*scope| scope.batch = responsive_batch;
    const path = document_path orelse transport.fixture_path;
    if (local_journey) {
        const Cache = @import("conditional_journey.zig").Store;
        const conditional = if (revalidate_local) cache: {
            const owner = try init.gpa.create(Cache);
            owner.* = .{};
            break :cache owner;
        } else null;
        defer if (conditional) |owner| {
            owner.deinit();
            init.gpa.destroy(owner);
        };
        var host: JourneyHost = .{
            .allocator = init.gpa,
            .io = init.io,
            .options = options,
            .prefs = .{
                .motion = motion orelse .no_preference,
                .color = color orelse .light,
                .body_geometry = .standards_block_fixture,
                .navigation_links = true,
            },
            .fonts = if (fonts) |*faces| faces else unreachable,
            .owned_routes = owned_routes,
            .http_html_bytes = http_html_bytes,
            .conditional = conditional,
        };
        return runJourney(&host, port.?, path);
    }
    var linked_css_byte_input: @TypeOf(@as(paint.Preferences, .{}).linked_css_byte_input) = .legacy;
    // This one-shot snapshot has no history, navigation, or URL fragments.
    // HTTP Refresh and authored refresh metadata may still invalidate that proof.
    var fragmentless_snapshot = fixed_first_frame and standards_body_flow;
    const html = if (port == null) blk: {
        var read_buffer: [4096]u8 = undefined;
        var stdin = std.Io.File.stdin().reader(init.io, &read_buffer);
        const byte_limit: usize = if (parser_live_dom) paint.parser_live_document_byte_limit else paint.document_byte_limit;
        owned = stdin.interface.allocRemaining(init.gpa, .limited(byte_limit + 1)) catch |err| switch (err) {
            error.StreamTooLong => return error.InputLimit,
            else => return err,
        };
        errdefer init.gpa.free(owned);
        if (owned.len > byte_limit) return error.InputLimit;
        break :blk owned;
    } else blk: {
        owned = try init.gpa.alloc(u8, paint.document_byte_limit);
        errdefer init.gpa.free(owned);
        if (!http_html_bytes) {
            if (owned_form_result != null) {
                const response = try transport.fetchDocumentWithMetadataAt(init.io, port.?, path, owned);
                try form_submit.validateStart(&response, owned_form_value.?.document_sha256);
                break :blk response.body;
            }
            if (!fragmentless_snapshot) break :blk try transport.fetchDocumentAt(init.io, port.?, path, owned);
            const response = try transport.fetchDocumentForInitialSnapshotAt(init.io, port.?, path, owned);
            fragmentless_snapshot = !response.refresh_present;
            break :blk response.body;
        }
        const response = try transport.fetchDocumentWithMetadataAt(init.io, port.?, path, owned);
        fragmentless_snapshot = fragmentless_snapshot and !response.refresh_present;
        const decoded = try response_document_input.decode(init.arena.allocator(), &response);
        linked_css_byte_input = decoded.cssEnvironment();
        diagnostics.print("HTML byte input: {s} via {s}; {d} response bytes, {d} UTF-8 bytes\n", .{
            @tagName(decoded.encoding), @tagName(decoded.provenance), response.body.len, decoded.utf8.len,
        }) catch {};
        // Flush the opt-in evidence, not the snapshot. Errors after this
        // point still leave stdout empty.
        diagnostics.flush() catch {};
        break :blk decoded.utf8;
    };
    defer init.gpa.free(owned);
    var snapshot: std.Io.Writer.Allocating = .init(init.gpa);
    defer snapshot.deinit();
    var assets: LocalStylesheets = .{ .io = init.io, .allocator = init.gpa, .port = port orelse 0, .document_path = path, .capture_origin = capture_origin, .normalize_recovered_capture_paths = captured_recovery, .capture_routes = capture_routes[0..capture_route_count], .foreign_sheets = foreign_sheets[0..foreign_count] };
    defer assets.deinit();
    var retained_css: ?pending_replay.ReplayCss = if (image_capture) |*captured| possible: {
        if (captured.stage == null and captured.batch == null) break :possible null;
        break :possible .{ .capture = captured, .ctx = &assets, .fetch = LocalStylesheets.load, .allocator = init.arena.allocator() };
    } else null;
    const loader: ?paint.StylesheetLoader = if (retained_css) |*cached|
        .{ .ctx = cached, .load = pending_replay.ReplayCss.load }
    else if (port != null) .{
        .ctx = &assets,
        .load = LocalStylesheets.load,
        .load_with_encoding = if (http_html_bytes) LocalStylesheets.loadWithEncoding else null,
        .load_anonymous_capture = if (foreign_count != 0) LocalStylesheets.loadForeign else null,
        .load_recovered_import = if (capture_css_imports) LocalStylesheets.loadImport else null,
    } else null;
    if (use_stable_view) {
        var page = try stable.Page.initWithStyles(init.gpa, html, loader);
        defer page.deinit();
        for (activations[0..count]) |action| try page.activate(action.generation, try number(u32, action.id, error.InvalidActionId));
        try snapshot.writer.writeAll(page.snapshot());
    } else if (use_scripted_view or count != 0) {
        var page = try scripted.Page.init(init.gpa, html);
        defer page.deinit();
        for (activations[0..count]) |action| try page.activate(action.generation, action.id);
        try paint.paintFrame(init.gpa, page.frame, scripted.view, page.generation, .{ .state = &page, .lookup = lookupHandler }, &snapshot.writer);
    } else {
        var receipt: paint.Certification = .{};
        const initial_selection: ?paint.InitialSelectionProof = initial: {
            if (!linked_container_first_frame or !certify_static or !fixed_first_frame or !fragmentless_snapshot or
                !standards_body_flow or recover_static_html or use_static_xhtml or options.scroll_y != 0)
                break :initial null;
            // This one-shot branch has no page/session object or retained
            // selection state. No typed range is initialized from script,
            // history/UI, or text controls. Both initial ranges are empty.
            const observed = initial_origin.proveQuietDocument(.{
                .cause = .host_instant_root_probe,
                .scripts_disabled = true,
                .fragment_present = false,
                .refresh_header_present = false,
                .fresh_no_focused_target = true,
                .host_pointer_outside = true,
                .dispatched_user_input = false,
                .live_or_resumable_session = false,
                .document_selection = .fresh_collapsed,
                .control_selection = .fresh_collapsed,
            }, html) catch break :initial null;
            break :initial paint.InitialSelectionProof{
                .source_sha256 = observed.source_sha256,
                .generation = 1,
                .document_ranges = switch (observed.document_selection) {
                    .unknown => .unknown,
                    .fresh_collapsed => .absent_or_collapsed,
                    .populated => .noncollapsed,
                },
                .control_ranges = switch (observed.control_selection) {
                    .unknown => .unknown,
                    .fresh_collapsed => .absent_or_collapsed,
                    .populated => .noncollapsed,
                },
            };
        };
        const initial_file_controls: ?paint.InitialFileControlProof = if (initial_selection) |state| controls: {
            // Native input-part admission still belongs to the separate
            // captured image path. An independent highlight observation
            // has no authority over any file/control inventory.
            if (image_capture == null) break :controls null;
            const measured = file_control_origin.observeKinds(paint.NativeInputParts, init.gpa, html, state.generation, .none_for_this_frame) catch break :controls null;
            break :controls .{
                .source_sha256 = measured.bytes_sha256,
                .generation = measured.generation,
                .html_input_count = measured.html_inputs,
                .file_input_count = measured.file_inputs,
                .observed_native_input_owners = measured.observed_native_input_owners,
                .lifetime = .one_shot_no_mutation,
            };
        } else null;
        const initial_connected_inputs: ?file_control_origin.Census = census: {
            if (!linked_container_first_frame or !certify_static or !fixed_first_frame or !fragmentless_snapshot or
                !standards_body_flow or recover_static_html or use_static_xhtml or options.scroll_y != 0)
                break :census null;
            // Host lifetime in this non-scripted branch, not a selection
            // witness. Both native selection observations stay unknown.
            initial_origin.verify(.{
                .cause = .host_instant_root_probe,
                .scripts_disabled = true,
                .fragment_present = false,
                .refresh_header_present = false,
                .fresh_no_focused_target = true,
                .host_pointer_outside = true,
                .dispatched_user_input = false,
                .live_or_resumable_session = false,
            }, html) catch break :census null;
            break :census file_control_origin.observeKinds(paint.NativeInputParts, init.gpa, html, 1, .none_for_this_frame) catch null;
        };
        const independent_no_file_owner: ?paint.IndependentNoFileOwner = if (initial_connected_inputs) |measured|
            if (measured.file_inputs == 0) .{
                .source_sha256 = measured.bytes_sha256,
                .generation = measured.generation,
                .connected_html_input_count = measured.html_inputs,
                .lifetime = .immutable_one_shot,
            } else null
        else
            null;
        const native_reset_census: ?paint.NativeResetCensus = if (initial_connected_inputs) |measured| .{
            .source_sha256 = measured.bytes_sha256,
            .generation = measured.generation,
            .connected_html_input_count = measured.html_inputs,
            .connected_search_input_count = measured.search_inputs,
            .connected_native_owner_mask = measured.observed_native_input_owners,
            .lifetime = .immutable_one_shot,
        } else null;
        const prefs: paint.Preferences = .{
            .owned_form_value = owned_form_value,
            .react_archive_desktop_1024 = react_archive_desktop_1024,
            .independent_no_file_owner = independent_no_file_owner,
            .native_reset_census = native_reset_census,
            .initial_selection = initial_selection,
            .initial_file_controls = initial_file_controls,
            .motion = motion orelse .no_preference,
            .color = color orelse .light,
            .scroll_behavior = if (fixed_first_frame or sticky_scroll_snapshot) .static_fixed_offset else .reject,
            .initial_pointer_outside = fixed_first_frame,
            // This CLI branch never restores history, accepts a fragment,
            // dispatches input. The live parser profile has no focus proof.
            .initial_focus = if (fixed_first_frame) .fresh_scripts_off else .unproved,
            .fragmentless_initial_snapshot = fragmentless_snapshot,
            .body_geometry = if (standards_body_flow) .standards_block_fixture else .legacy,
            .recovered_static_html = recover_static_html,
            .recovered_parser_live_dom = parser_live_dom,
            .recovered_static_xhtml = use_static_xhtml,
            .pinned_ahem = if (ahem) |*registration| registration else null,
            .capture_sheet_budget = capture_route_count != 0 or foreign_count != 0,
            .offline_images = if (image_capture) |*scope| scope else null,
            .reference_runtime = if (certify_static and standards_body_flow) .chromium_158_linux_headless_stock else .unspecified,
            .expanded_capture_css_budget = expanded_capture_css_budget,
            .authored_container_generation = if (container_first_frame) 1 else null,
            .linked_container_generation = if (linked_container_first_frame) 1 else null,
            .linked_css_byte_input = linked_css_byte_input,
            .html_character_reference = if (http_html_bytes and !fixed_first_frame and !recover_static_html) htmlReference else null,
            .archive_class_reference = if (stock_fonts != null and (stock_profile == .tailwind or stock_profile == .vercel)) htmlReference else null,
        };
        if (owned_form_edit_css_sha) |expected_css| {
            if (!fragmentless_snapshot) return error.UnsupportedOwnedFormValueScope;
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(html, &digest, .{});
            if (!std.mem.eql(u8, &digest, &owned_form_value.?.document_sha256))
                return error.InvalidOwnedFormValueDigest;
            const css_storage = try init.gpa.alloc(u8, paint.certified_stylesheet_byte_limit);
            defer init.gpa.free(css_storage);
            const route = capture_routes[0];
            const css = try transport.fetchCapturedStylesheetAt(init.io, port.?, path, capture_origin, route, css_storage);
            std.crypto.hash.sha2.Sha256.hash(css, &digest, .{});
            if (!std.mem.eql(u8, &digest, &expected_css)) return error.InvalidOwnedFormStylesheetDigest;
            const start = try journey.Path.absolute(path);
            const trusted_fonts = if (fonts) |*set| set else unreachable;
            if (owned_form_result) |result|
                return form_submit.run(init.gpa, init.io, port.?, start, html, route, css, expected_css, options, prefs, trusted_fonts, result);
            return @import("owned_form_edit.zig").run(init.gpa, init.io, start, html, route, css, options, prefs, trusted_fonts);
        }
        if (responsive_stage != null or responsive_batch != null or opaque_intent != null) {
            var buf: [8192]u8 = undefined;
            var stream = std.Io.File.stdout().writerStreaming(init.io, &buf);
            const input: pending_replay.Input = .{
                .allocator = init.gpa,
                .io = init.io,
                .port = port.?,
                .html = html,
                .options = options,
                .preferences = prefs,
                .loader = loader.?,
                .fonts = if (fonts) |*set| set else null,
                .output = &stream.interface,
            };
            if (opaque_intent) |explicit| return pending_opaque.run(input, explicit);
            if (responsive_batch != null) return @import("pending_responsive_batch.zig").run(input);
            return pending_replay.run(input);
        }
        const result = if (parser_live_dom)
            @import("parser_live_snapshot.zig").snapshot(init.gpa, html, options, prefs, &receipt, &snapshot.writer)
        else
            paint.snapshotWithTrustedFonts(init.gpa, html, options, prefs, loader, if (certify_static) &receipt else null, if (fonts) |*set| set else null, &snapshot.writer);
        result catch |err| {
            if (certify_static) {
                if (image_capture) |scope| if (scope.verified) {
                    var available: usize = 0;
                    for (scope.routes) |row| available += @intFromBool(row.bytes != null);
                    if (available == 0) {
                        diagnostics.print("Archive CSS images: {d} expected offline routes confirmed unavailable\n", .{scope.routes.len}) catch {};
                    } else {
                        const png_count = count_png: {
                            var seen: usize = 0;
                            for (scope.routes) |route| seen += @intFromBool(route.png != null and route.bytes != null);
                            break :count_png seen;
                        };
                        var jpeg_count: usize = 0;
                        for (scope.routes) |row| jpeg_count += @intFromBool(row.jpeg_header != null and row.bytes != null);
                        var rgb8_count: usize = 0;
                        for (scope.routes) |row| rgb8_count += @intFromBool(row.png_rgb8 and row.bytes != null);
                        if (rgb8_count != 0) {
                            diagnostics.print("Archive CSS images: {d} authenticated RGB8 PNG routes, {d} other authenticated routes, {d} confirmed unavailable routes\n", .{ rgb8_count, available - rgb8_count, scope.routes.len - available }) catch {};
                        } else if (jpeg_count != 0) {
                            diagnostics.print("Archive images: {d} authenticated SVGs, {d} authenticated indexed PNGs, {d} authenticated JPEG headers (paint not certified), {d} confirmed unavailable routes\n", .{ available - png_count - jpeg_count, png_count, jpeg_count, scope.routes.len - available }) catch {};
                        } else if (png_count == 0) {
                            diagnostics.print("Archive CSS images: {d} authenticated available SVGs, {d} confirmed unavailable routes\n", .{ available, scope.routes.len - available }) catch {};
                        } else {
                            diagnostics.print("Archive CSS images: {d} authenticated SVGs, {d} authenticated indexed PNGs, {d} confirmed unavailable routes\n", .{ available - png_count, png_count, scope.routes.len - available }) catch {};
                        }
                    }
                };
                if (font_count != 0) diagnostics.print("CSS capture fonts enrolled: {d} of {d} host-pinned faces before refusal\n", .{ captured_fonts.activeCount(), font_count }) catch {};
                if (stock_fonts) |*host| diagnostics.print("Archive stock fallback catalog: {d} of {d} exact unavailable descriptors\n", .{ host.enrolled(), host.expected() }) catch {};
                if (capture_absence != null) diagnostics.print("CSS known unavailable local aliases recorded: {d}\n", .{captured_fonts.unavailableCount()}) catch {};
                if (receipt.admitted_mask_definition) |definition| {
                    diagnostics.print("CSS linked SVG mask definition: node {d}, mode {s}, {d} linked of {d} source lists, {d} circle children, source tape {s}; used paint unproved\n", .{
                        definition.node, @tagName(definition.mode), definition.linked, definition.sheets, definition.circles, std.fmt.bytesToHex(definition.transcript, .lower),
                    }) catch {};
                }
                if (receipt.first_independent_passive_highlight) |highlight| {
                    diagnostics.print("CSS source-bound passive ::selection: normalized rule {d}, byte {d}, sha256 {s}; no active ranges\n", .{
                        highlight.rule.index, highlight.rule.offset, std.fmt.bytesToHex(highlight.source_sha256, .lower),
                    }) catch {};
                }
                if (receipt.first_independent_inactive_file_selector) |file_rule| {
                    if (independent_no_file_owner) |owner| diagnostics.print("CSS source-bound inactive ::file-selector-button: normalized rule {d}, byte {d}, sha256 {s}; no connected file among {d} HTML inputs\n", .{
                        file_rule.rule.index, file_rule.rule.offset, std.fmt.bytesToHex(file_rule.source_sha256, .lower), owner.connected_html_input_count,
                    }) catch {};
                }
                if (receipt.first_independent_dormant_search_decoration) |search_rule| {
                    if (native_reset_census) |owner| diagnostics.print("CSS source-bound dormant ::-webkit-search-decoration: normalized rule {d}, byte {d}, sha256 {s}; no connected search among {d} HTML inputs\n", .{
                        search_rule.rule.index, search_rule.rule.offset, std.fmt.bytesToHex(search_rule.source_sha256, .lower), owner.connected_html_input_count,
                    }) catch {};
                }
                if (native_reset_census) |owner| {
                    for (receipt.dormantTemporalResetTrace()) |reset| {
                        diagnostics.print("CSS source-bound dormant {s}: normalized rule {d}, byte {d}, sha256 {s}; no connected temporal control among {d} HTML inputs\n", .{
                            reset.target.selector(), reset.rule.index, reset.rule.offset, std.fmt.bytesToHex(reset.source_sha256, .lower), owner.connected_html_input_count,
                        }) catch {};
                    }
                    if (receipt.dormant_temporal_reset_count > receipt.dormantTemporalResetTrace().len) {
                        diagnostics.print("CSS source-bound dormant temporal reset trace prefix: {d} of {d} retained\n", .{
                            receipt.dormantTemporalResetTrace().len, receipt.dormant_temporal_reset_count,
                        }) catch {};
                    }
                    for (receipt.dormantSpinResetTrace()) |reset| {
                        diagnostics.print("CSS source-bound dormant {s}: normalized rule {d}, byte {d}, sha256 {s}; no connected number/temporal spin owner among {d} HTML inputs\n", .{
                            reset.target.selector(), reset.rule.index, reset.rule.offset, std.fmt.bytesToHex(reset.source_sha256, .lower), owner.connected_html_input_count,
                        }) catch {};
                    }
                    if (receipt.dormant_spin_reset_count > receipt.dormantSpinResetTrace().len) {
                        diagnostics.print("CSS source-bound dormant spin reset trace prefix: {d} of {d} retained\n", .{
                            receipt.dormantSpinResetTrace().len, receipt.dormant_spin_reset_count,
                        }) catch {};
                    }
                }
                if (receipt.first_ordinary_button_type_where) |button_rule| {
                    diagnostics.print("CSS retained ordinary input type :where(): normalized rule {d}, byte {d}, sha256 {s}; native button surface is separate\n", .{
                        button_rule.rule.index, button_rule.rule.offset, std.fmt.bytesToHex(button_rule.source_sha256, .lower),
                    }) catch {};
                }
                if (receipt.first_independent_scale_value) |scale_decl| {
                    diagnostics.print("CSS retained independent scale value: normalized rule {d}, byte {d}, sha256 {s}; transformed paint unproved\n", .{
                        scale_decl.rule.index, scale_decl.rule.offset, std.fmt.bytesToHex(scale_decl.source_sha256, .lower),
                    }) catch {};
                }
                if (receipt.first_dormant_touch_value) |touch_decl| {
                    diagnostics.print("CSS retained provisional dormant touch value: normalized rule {d}, byte {d}, sha256 {s}; not gesture authority\n", .{
                        touch_decl.rule.index, touch_decl.rule.offset, std.fmt.bytesToHex(touch_decl.source_sha256, .lower),
                    }) catch {};
                }
                if (receipt.first_scrollbar_none_value) |decl| {
                    diagnostics.print("CSS retained provisional scrollbar-width:none: normalized rule {d}, byte {d}, sha256 {s}; used scrollbox separate\n", .{
                        decl.rule.index, decl.rule.offset, std.fmt.bytesToHex(decl.source_sha256, .lower),
                    }) catch {};
                }
                writeDormantTouchOwner(diagnostics, &receipt);
                writeScrollbarNoneOwner(diagnostics, &receipt);
                if (receipt.first_independent_list_display) |list_decl| {
                    diagnostics.print("CSS retained independent display:list-item: normalized rule {d}, byte {d}, sha256 {s}; used marker is separate\n", .{
                        list_decl.rule.index, list_decl.rule.offset, std.fmt.bytesToHex(list_decl.source_sha256, .lower),
                    }) catch {};
                }
                if (receipt.blocked_post_definition_inline) |blocked| {
                    diagnostics.print("CSS next inline declaration block: ordinal {d}, {d} bytes, sha256 {s}\n", .{
                        blocked.ordinal, blocked.bytes, std.fmt.bytesToHex(blocked.sha, .lower),
                    }) catch {};
                }
                if (receipt.blocked) |block| {
                    diagnostics.print("CSS admission refused: normalized rule {d}, byte {d}: {s}\n", .{ block.rule.index, block.rule.offset, block.reason }) catch {};
                } else {
                    diagnostics.print("CSS admission did not certify the frame: {s}\n", .{@errorName(err)}) catch {};
                }
                if (receipt.rules_examined != 0) {
                    diagnostics.print("CSS admission progress: {d} rules admitted ({d} exact compact), {d} proven absent; {d} of {d} projected custom declarations retained\n", .{ receipt.rules_admitted, receipt.exact_compact_rules, receipt.rules_proven_absent, receipt.custom_declarations_retained, receipt.custom_declarations_examined }) catch {};
                }
                if (receipt.exact_archive_capacity) |capacity| {
                    diagnostics.print("CSS exact archive compiler storage: {d} rules, {d} selectors, {d} compounds\n", .{
                        capacity.rules, capacity.selectors, capacity.compounds,
                    }) catch {};
                }
                if (receipt.selector_type_branches_proven_absent != 0) {
                    diagnostics.print("CSS absent type-selector branches: {d}\n", .{receipt.selector_type_branches_proven_absent}) catch {};
                }
                if (receipt.selector_branches_pruned_for_initial_pointer != 0) {
                    diagnostics.print("CSS initial pointer proof: {d} selector branches pruned in admitted groups\n", .{receipt.selector_branches_pruned_for_initial_pointer}) catch {};
                }
            }
            return err;
        };
        if (certify_static) {
            writeDormantTouchOwner(diagnostics, &receipt);
            writeScrollbarNoneOwner(diagnostics, &receipt);
        }
    }

    // No partial document is published on CSS, layout, or paint failure.
    var buffer: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    try stdout.interface.writeAll(snapshot.written());
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
}

fn writeDormantTouchOwner(diagnostics: *std.Io.Writer, receipt: *const paint.Certification) void {
    if (receipt.first_proved_dormant_touch) |owner| {
        diagnostics.print("CSS ordinary dormant touch owner: subject {d} byte {d}, computed display:none at {d} byte {d}, no used target\n", .{
            owner.subject, owner.subject_open, owner.suppressor, owner.suppressor_open,
        }) catch {};
    }
}

fn writeScrollbarNoneOwner(diagnostics: *std.Io.Writer, receipt: *const paint.Certification) void {
    if (receipt.proved_scrollbar_none) |used| if (used.first) |owner| {
        diagnostics.print("CSS ordinary scrollbar-width:none owner: subject {d} byte {d}, {s}, computed overflow {s}/{s}; no new input authority ({d} matched)\n", .{
            owner.subject, owner.subject_open, @tagName(owner.kind), @tagName(owner.axes.x), @tagName(owner.axes.y), used.matched,
        }) catch {};
    };
}

const JourneyHost = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    options: @TypeOf(paint.default_options),
    prefs: paint.Preferences,
    fonts: *const paint.TrustedFonts,
    owned_routes: owned_journey.Routes,
    http_html_bytes: bool = false,
    conditional: ?*@import("conditional_journey.zig").Store = null,

    fn prepare(self: *JourneyHost, path: []const u8, port: u16) !journey.Prepared {
        // Both profiles reacquire HTML without a validator. Stage a
        // stylesheet transaction only for an actual preparation, and
        // publish it at the Session commit point, not inside the loader.
        if (self.conditional) |cache| try cache.open(self.allocator, port, path);
        if (self.owned_routes.count != 0)
            return owned_journey.prepare(self.allocator, self.io, port, path, self.owned_routes, self.options, self.prefs, self.fonts, self.conditional);
        const bytes = try self.allocator.alloc(u8, paint.document_byte_limit);
        defer self.allocator.free(bytes);
        // The decoded view may borrow bytes; those remain live through
        // certification. Allocated UTF-8 dies with this single preparation.
        var arena: std.heap.ArenaAllocator = .init(self.allocator);
        defer arena.deinit();
        var effective = self.prefs;
        const html = if (self.http_html_bytes) decoded: {
            const response = try transport.fetchDocumentWithMetadataAt(self.io, port, path, bytes);
            const view = try response_document_input.passiveJourney(arena.allocator(), &response);
            effective.linked_css_byte_input = view.cssEnvironment();
            break :decoded view.utf8;
        } else try transport.fetchDocumentAt(self.io, port, path, bytes);
        var assets: LocalStylesheets = .{ .io = self.io, .allocator = self.allocator, .port = port, .document_path = path, .conditional = if (self.conditional) |cache| cache else null };
        defer assets.deinit();
        var snapshot: std.Io.Writer.Allocating = .init(self.allocator);
        defer snapshot.deinit();
        var receipt: paint.Certification = .{};
        try paint.snapshotWithTrustedFonts(self.allocator, html, self.options, effective, .{
            .ctx = &assets,
            .load = LocalStylesheets.load,
            .load_with_encoding = if (self.http_html_bytes) LocalStylesheets.loadWithEncoding else null,
        }, &receipt, self.fonts, &snapshot.writer);
        return owned_journey.prepareFrame(self.allocator, &snapshot, null, null);
    }
};

const JourneyCommand = struct {
    command: enum { activate, click, back, forward, reload, current, scroll, wheel, resize, key },
    key: ?journey.keyboard.Key = null,
    revision: ?u64 = null,
    id: ?u32 = null,
    x: ?u32 = null,
    y: ?u32 = null,
    offset_y: ?i32 = null,
    delta_y: ?i32 = null,
    width: ?u32 = null,
    height: ?u32 = null,
};

fn executeJourneyCommand(host: *JourneyHost, session: *journey.Session, line: []const u8) !journey.View {
    const parsed = std.json.parseFromSlice(JourneyCommand, host.allocator, line, .{}) catch return error.InvalidJourneyCommand;
    defer parsed.deinit();
    const cmd = parsed.value;
    if ((cmd.command != .key and cmd.key != null) or (cmd.command != .scroll and cmd.offset_y != null) or
        (cmd.command != .wheel and cmd.delta_y != null) or
        (cmd.command != .resize and (cmd.width != null or cmd.height != null))) return error.InvalidJourneyCommand;
    const view = session.view() orelse return error.NotOpen;
    if (cmd.command == .current) {
        if (cmd.id != null or cmd.revision != null or cmd.x != null or cmd.y != null) return error.InvalidJourneyCommand;
        return view;
    }
    const revision = cmd.revision orelse return error.InvalidJourneyCommand;
    if (revision != view.revision) return error.StaleRevision;
    return switch (cmd.command) {
        .key => if (cmd.id != null or cmd.x != null or cmd.y != null)
            error.InvalidJourneyCommand
        else
            session.pressKey(revision, cmd.key orelse return error.InvalidJourneyCommand, host, JourneyHost.prepare),
        .resize => resized: {
            if (cmd.id != null or cmd.x != null or cmd.y != null) return error.InvalidJourneyCommand;
            const viewport: journey.ScrollViewport = .{
                .width = cmd.width orelse return error.InvalidJourneyCommand,
                .height = cmd.height orelse return error.InvalidJourneyCommand,
            };
            const changed = try session.resizeViewport(revision, viewport);
            // Future authorized navigations/reloads use the committed client
            // viewport. A refused candidate leaves both owners unchanged.
            host.options.width = viewport.width;
            host.options.height = viewport.height;
            break :resized changed;
        },
        .scroll => if (cmd.id != null or cmd.x != null or cmd.y != null)
            error.InvalidJourneyCommand
        else
            session.scrollTo(revision, cmd.offset_y orelse return error.InvalidJourneyCommand),
        .wheel => if (cmd.id != null)
            error.InvalidJourneyCommand
        else
            session.scrollWheel(revision, cmd.x orelse return error.InvalidJourneyCommand, cmd.y orelse return error.InvalidJourneyCommand, cmd.delta_y orelse return error.InvalidJourneyCommand),
        .activate => if (cmd.x != null or cmd.y != null)
            error.InvalidJourneyCommand
        else
            session.activate(revision, cmd.id orelse return error.InvalidJourneyCommand, host, JourneyHost.prepare),
        .click => if (cmd.id != null)
            error.InvalidJourneyCommand
        else
            session.click(revision, cmd.x orelse return error.InvalidJourneyCommand, cmd.y orelse return error.InvalidJourneyCommand, host, JourneyHost.prepare),
        .reload => if (cmd.id != null or cmd.x != null or cmd.y != null)
            error.InvalidJourneyCommand
        else
            session.reload(revision, host.owned_routes.history_restoration, host, JourneyHost.prepare),
        .back, .forward => if (cmd.id != null or cmd.x != null or cmd.y != null)
            error.InvalidJourneyCommand
        else if (host.owned_routes.count != 0)
            session.travelReload(if (cmd.command == .back) .back else .forward, host.owned_routes.history_restoration, host, JourneyHost.prepare)
        else
            session.travel(if (cmd.command == .back) .back else .forward),
        .current => unreachable,
    };
}

fn writeJourneyView(w: *std.Io.Writer, view: journey.View) !void {
    try w.print("{{\"revision\":{d},\"path\":", .{view.revision});
    try std.json.Stringify.value(view.path, .{}, w);
    if (view.offset_y) |offset| try w.print(",\"offset_y\":{d},\"max_y\":{d}", .{ offset, view.max_y.? });
    if (view.keyboard_focus) |focus| {
        try w.writeAll(",\"focus_id\":");
        try std.json.Stringify.value(focus.owner(), .{}, w);
    }
    try w.print(",\"back\":{s},\"forward\":{s},\"frame\":", .{ if (view.back) "true" else "false", if (view.forward) "true" else "false" });
    try w.writeAll(view.frame_json);
    try w.writeAll("}\n");
    try w.flush();
}

fn runJourney(host: *JourneyHost, port: u16, path: []const u8) !void {
    if (host.owned_routes.count != 0) try host.owned_routes.validateStart(path);
    var session = journey.Session.init(host.allocator, port);
    defer session.deinit();
    var out_buffer: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(host.io, &out_buffer);
    const initial = try session.open(path, host, JourneyHost.prepare);
    if (host.conditional) |cache| cache.publish();
    try writeJourneyView(&stdout.interface, initial);
    var line_buffer: [1024]u8 = undefined;
    var stdin = std.Io.File.stdin().reader(host.io, &line_buffer);
    while (try stdin.interface.takeDelimiter('\n')) |line| {
        const state = executeJourneyCommand(host, &session, line) catch |err| {
            if (host.conditional) |cache| cache.deferDiscard();
            const still = session.view().?;
            try std.json.Stringify.value(.{ .@"error" = @errorName(err), .revision = still.revision, .path = still.path }, .{}, &stdout.interface);
            try stdout.interface.writeByte('\n');
            try stdout.interface.flush();
            continue;
        };
        if (host.conditional) |cache| cache.publish();
        try writeJourneyView(&stdout.interface, state);
    }
}

/// A deliberately separate, digest-pinned loopback event profile.
fn runCapturedScripted(init: std.process.Init, port_raw: []const u8, path: []const u8, args: []const []const u8) !void {
    if (args.len < 4 or (args.len - 4) % 3 != 0) return error.InvalidCapturedScriptedArguments;
    const port = try number(u16, port_raw, error.InvalidPort);
    const origin = try transport.CaptureOrigin.parse(args[0]);
    const html_sha = try captureScriptedSha(args[1]);
    var sheets: [scripted.max_sealed_stylesheets]scripted.SealedStylesheet.Entry = undefined;
    sheets[0] = .{ .href = args[2], .sha256 = try captureScriptedSha(args[3]), .bytes = &.{} };
    var sheet_count: usize = 1;
    const Activation = struct { generation: u32, id: []const u8 };
    var activations: [8]Activation = undefined;
    var activation_count: usize = 0;
    var offset: usize = 4;
    while (offset < args.len) : (offset += 3) {
        const flag = args[offset];
        if (std.mem.eql(u8, flag, "--stylesheet")) {
            if (activation_count != 0 or sheet_count == sheets.len) return error.InvalidCapturedScriptedArguments;
            sheets[sheet_count] = .{
                .href = args[offset + 1],
                .sha256 = try captureScriptedSha(args[offset + 2]),
                .bytes = &.{},
            };
            sheet_count += 1;
        } else if (std.mem.eql(u8, flag, "--activate")) {
            if (activation_count == activations.len) return error.InvalidCapturedScriptedArguments;
            activations[activation_count] = .{
                .generation = try number(u32, args[offset + 1], error.InvalidCapturedScriptedArguments),
                .id = args[offset + 2],
            };
            activation_count += 1;
        } else return error.InvalidCapturedScriptedArguments;
    }

    var canonical_buffers: [scripted.max_sealed_stylesheets][513]u8 = undefined;
    var canonical_routes: [scripted.max_sealed_stylesheets][]const u8 = undefined;
    for (sheets[0..sheet_count], 0..) |sheet, i| {
        const route = try transport.capturedStylesheetPath(path, origin, sheet.href, &canonical_buffers[i]);
        if (std.mem.eql(u8, path, route)) return error.InvalidCapturedScriptedArguments;
        for (canonical_routes[0..i]) |prior| {
            if (std.mem.eql(u8, prior, route)) return error.InvalidCapturedScriptedArguments;
        }
        canonical_routes[i] = route;
    }

    const html_buf = try init.gpa.alloc(u8, paint.document_byte_limit);
    defer init.gpa.free(html_buf);
    const captured = try transport.fetchDocumentForInitialSnapshotAt(init.io, port, path, html_buf);
    if (captured.refresh_present) return error.UnsupportedScriptedRefresh;
    var actual: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(captured.body, &actual, .{});
    if (!std.mem.eql(u8, &actual, &html_sha)) return error.StylesheetIntegrityMismatch;
    const css_buf = try init.gpa.alloc(u8, scripted.max_sealed_stylesheet_bytes);
    defer init.gpa.free(css_buf);
    var used: usize = 0;
    for (sheets[0..sheet_count]) |*sheet| {
        if (used == css_buf.len) return error.StylesheetLimit;
        const body = try transport.fetchCapturedStylesheetAt(init.io, port, path, origin, sheet.href, css_buf[used..]);
        if (body.len == 0) return error.StylesheetLimit;
        std.crypto.hash.sha2.Sha256.hash(body, &actual, .{});
        if (!std.mem.eql(u8, &actual, &sheet.sha256)) return error.StylesheetIntegrityMismatch;
        sheet.bytes = body;
        used += body.len;
    }
    const sealed = try scripted.SealedStylesheet.initMany(init.gpa, html_sha, sheets[0..sheet_count]);
    defer sealed.deinit();
    var page = try scripted.Page.initWithStyles(init.gpa, captured.body, &sealed);
    defer page.deinit();
    for (activations[0..activation_count]) |action| try page.activate(action.generation, action.id);

    var snapshot: std.Io.Writer.Allocating = .init(init.gpa);
    defer snapshot.deinit();
    try paint.paintFrame(init.gpa, page.frame, scripted.view, page.generation, .{ .state = &page, .lookup = lookupHandler }, &snapshot.writer);
    var out_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &out_buf);
    try stdout.interface.writeAll(snapshot.written());
    try stdout.interface.flush();
}

fn captureScriptedSha(raw: []const u8) ![32]u8 {
    if (raw.len != 64) return error.InvalidCapturedScriptedArguments;
    var digest: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&digest, raw) catch return error.InvalidCapturedScriptedArguments;
    return digest;
}

const LocalStylesheets = struct {
    io: std.Io,
    port: u16,
    document_path: []const u8,
    allocator: std.mem.Allocator,
    capture_origin: ?transport.CaptureOrigin = null,
    normalize_recovered_capture_paths: bool = false,
    capture_routes: []const []const u8 = &.{},
    foreign_sheets: []const transport.ForeignStylesheet = &.{},
    scratch: ?[]u8 = null,
    conditional: ?*@import("conditional_journey.zig").Store = null,

    fn deinit(self: *LocalStylesheets) void {
        if (self.scratch) |owned| self.allocator.free(owned);
    }

    fn buffer(self: *LocalStylesheets, remaining: usize) ![]u8 {
        // Intake passes only its unspent document aggregate; never exceed the widest cap.
        if (remaining > paint.certified_stylesheet_byte_limit) return error.StylesheetLimit;
        if (self.scratch == null) self.scratch = try self.allocator.alloc(u8, remaining);
        const scratch = self.scratch.?;
        if (remaining > scratch.len) return error.StylesheetLimit;
        return scratch[0..remaining];
    }

    fn loadForeign(ctx: *anyopaque, href: []const u8, remaining: usize) anyerror![]const u8 {
        const self: *LocalStylesheets = @ptrCast(@alignCast(ctx));
        for (self.foreign_sheets) |sheet| {
            if (try sheet.matches(href)) return sheet.fetch(self.io, self.port, try self.buffer(remaining));
        }
        return error.UnlistedCaptureStylesheet;
    }

    fn loadImport(ctx: *anyopaque, base: ?[]const u8, href: []const u8, remaining: usize) anyerror!paint.ImportSheet {
        const self: *LocalStylesheets = @ptrCast(@alignCast(ctx));
        const origin = self.capture_origin orelse return error.InvalidCaptureOrigin;
        const scratch = try self.buffer(remaining);
        var storage: [513]u8 = undefined;
        const path = try transport.capturedRecoveredStylesheetPath(base orelse self.document_path, origin, href, &storage);
        for (self.capture_routes) |allowed| {
            if (std.mem.eql(u8, path, allowed)) {
                return .{ .path = allowed, .body = try transport.fetchStylesheetAt(self.io, self.port, "/", allowed, scratch) };
            }
        }
        return error.UnlistedCaptureStylesheet;
    }

    fn load(ctx: *anyopaque, href: []const u8, remaining: usize) anyerror![]const u8 {
        const self: *LocalStylesheets = @ptrCast(@alignCast(ctx));
        return (try self.loadSameOrigin(href, remaining, false)).body;
    }

    fn loadWithEncoding(ctx: *anyopaque, href: []const u8, remaining: usize) anyerror!paint.StylesheetResponse {
        const self: *LocalStylesheets = @ptrCast(@alignCast(ctx));
        return self.loadSameOrigin(href, remaining, true);
    }

    fn loadSameOrigin(self: *LocalStylesheets, href: []const u8, remaining: usize, observe_encoding: bool) !paint.StylesheetResponse {
        const scratch = try self.buffer(remaining);
        if (self.conditional) |cache| {
            if (self.capture_origin != null or self.capture_routes.len != 0 or self.foreign_sheets.len != 0 or observe_encoding)
                return error.InvalidRevalidatedJourneyScope;
            var normalized: [513]u8 = undefined;
            const exact = try transport.capturedStylesheetPath(self.document_path, null, href, &normalized);
            return .{ .body = try cache.get(self.io, .stylesheet, exact, scratch) };
        }
        if (self.capture_routes.len == 0 and self.foreign_sheets.len == 0)
            return self.fetchSameOrigin(self.document_path, self.capture_origin, href, scratch, observe_encoding);
        var storage: [513]u8 = undefined;
        const path = if (self.normalize_recovered_capture_paths)
            try transport.capturedRecoveredStylesheetPath(self.document_path, self.capture_origin orelse return error.InvalidCaptureOrigin, href, &storage)
        else
            try transport.capturedStylesheetPath(self.document_path, self.capture_origin, href, &storage);
        for (self.capture_routes) |allowed| {
            if (std.mem.eql(u8, path, allowed))
                return self.fetchSameOrigin("/", null, path, scratch, observe_encoding);
        }
        return error.UnlistedCaptureStylesheet;
    }

    fn fetchSameOrigin(self: *LocalStylesheets, document_path: []const u8, origin: ?transport.CaptureOrigin, href: []const u8, scratch: []u8, observe_encoding: bool) !paint.StylesheetResponse {
        if (!observe_encoding)
            return .{ .body = try transport.fetchCapturedStylesheetAt(self.io, self.port, document_path, origin, href, scratch) };
        const response = try transport.fetchCapturedStylesheetWithEncodingAt(self.io, self.port, document_path, origin, href, scratch);
        return .{ .body = response.body, .explicit_utf8 = response.explicit_utf8 };
    }
};

fn number(comptime T: type, raw: []const u8, invalid: anyerror) !T {
    if (raw.len == 0) return invalid;
    for (raw) |ch| if (!std.ascii.isDigit(ch)) return invalid;
    return std.fmt.parseInt(T, raw, 10) catch return invalid;
}

fn lookupHandler(ctx: *const anyopaque, index: u32) ?[]const u8 {
    const page: *const scripted.Page = @ptrCast(@alignCast(ctx));
    const key = page.idForNode(index) orelse return null;
    return if (page.hasHandler(key)) key else null;
}

fn reserveImageRoute(routes: []paint.OfflineImageCapture.Route, count: *usize, selected: []const u8) !usize {
    for (routes[0..count.*], 0..) |row, index| {
        if (!std.mem.eql(u8, selected, row.path)) continue;
        if (row.jpeg_header == null) return error.UnprovedBackgroundCaptureScope;
        return index;
    }
    if (count.* >= paint.OfflineImageCapture.max_routes) return error.UnprovedBackgroundImageRoute;
    const index = count.*;
    routes[index] = .{ .path = selected };
    count.* += 1;
    return index;
}

const ImageWire = struct {
    io: std.Io,
    port: u16,
    storage: std.mem.Allocator,
    react_terminal: bool = false,

    fn observeSvg(ctx: *anyopaque, path: []const u8, count: usize) ![]const u8 {
        const self: *ImageWire = @ptrCast(@alignCast(ctx));
        const bytes = try self.storage.alloc(u8, count);
        errdefer self.storage.free(bytes);
        return transport.observeAvailableSvg(self.io, self.port, path, bytes);
    }

    fn observeJpeg(ctx: *anyopaque, path: []const u8, count: usize) ![]const u8 {
        const self: *ImageWire = @ptrCast(@alignCast(ctx));
        const bytes = try self.storage.alloc(u8, count);
        errdefer self.storage.free(bytes);
        return transport.observeAvailableJpeg(self.io, self.port, path, bytes);
    }

    fn observePng(ctx: *anyopaque, path: []const u8, count: usize) ![]const u8 {
        const self: *ImageWire = @ptrCast(@alignCast(ctx));
        const bytes = try self.storage.alloc(u8, count);
        errdefer self.storage.free(bytes);
        return transport.observeAvailablePng(self.io, self.port, path, bytes);
    }

    fn observePicturePng(ctx: *anyopaque, path: []const u8, count: usize) ![]const u8 {
        const self: *ImageWire = @ptrCast(@alignCast(ctx));
        const bytes = try self.storage.alloc(u8, count);
        errdefer self.storage.free(bytes);
        return transport.observeAvailablePicturePng(self.io, self.port, path, bytes);
    }

    fn observe(ctx: *anyopaque, path: []const u8) !paint.OfflineImageCapture.Status {
        const self: *ImageWire = @ptrCast(@alignCast(ctx));
        const loopback_path = if (self.react_terminal and !paint.OfflineImageCapture.rootResourcePath(path))
            paint.OfflineImageCapture.exactReactOptimizerAlias(path) orelse return error.UnprovedBackgroundImageRoute
        else
            path;
        return switch (try transport.observeMissingImage(self.io, self.port, loopback_path)) {
            .not_found => .not_found,
            .gone => .gone,
        };
    }
};
