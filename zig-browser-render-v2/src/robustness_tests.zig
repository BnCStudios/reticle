const std = @import("std");
const render = @import("render_v2");
const test_support = @import("test_support.zig");

const fnv1a64 = test_support.fnv1a64;
const makeChecker2x2Png = test_support.makeChecker2x2Png;
const sha256Pixels = test_support.sha256Pixels;

test "viewport bounds, malformed inputs, and FailingAllocator OOM sweep leave zero leaks" {
    const base = std.testing.allocator;

    try std.testing.expectError(error.InvalidViewport, render.renderPage(base, "<p>hi</p>", .{ .viewport_width = 0, .viewport_height = 100 }));
    try std.testing.expectError(error.InvalidViewport, render.renderPage(base, "<p>hi</p>", .{ .viewport_width = 5000, .viewport_height = 100 }));

    // Malformed CSS, broken data URI, and unclosed SVG must not panic or leak.
    var bad = try render.renderPage(base, "<style>{{{ broken</style><img src=\"data:image/png;base64,!!!\"><svg><rect", .{
        .viewport_width = 120,
        .viewport_height = 80,
    });
    bad.deinit();

    const small_html = "<div style=\"display:flex;background-color:#224466;width:80px;height:40px;\"><a href=\"/x\">Hi</a></div>";
    var fail_idx: usize = 0;
    while (fail_idx < 120) : (fail_idx += 1) {
        var failing = std.testing.FailingAllocator.init(base, .{ .fail_index = fail_idx });
        const alloc = failing.allocator();
        var rp = render.renderPage(alloc, small_html, .{
            .viewport_width = 96,
            .viewport_height = 64,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        rp.deinit();
        break;
    }
    try std.testing.expect(fail_idx < 120);
}

test "border-radius and linear-gradient pixel-hash determinism and FailingAllocator OOM sweep" {
    const base = std.testing.allocator;

    const html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #ffffff; }
        \\  #hero {
        \\    margin-top: 8px; margin-left: 8px; width: 100px; height: 56px;
        \\    border-radius: 12px 4px 16px 8px;
        \\    border-top-width: 2px; border-right-width: 2px; border-bottom-width: 2px; border-left-width: 2px;
        \\    border-color: #0f172a;
        \\    background-color: #334155;
        \\    background-image: linear-gradient(135deg, rgba(59, 130, 246, 0.9), #8b5cf6 60%, #ec4899);
        \\    opacity: 0.95;
        \\  }
        \\</style></head><body><div id="hero"></div></body></html>
    ;

    var run_a = try render.renderPage(base, html, .{ .viewport_width = 128, .viewport_height = 80 });
    defer run_a.deinit();
    var run_b = try render.renderPage(base, html, .{ .viewport_width = 128, .viewport_height = 80 });
    defer run_b.deinit();

    const hash_a = fnv1a64(run_a.framebuffer.pixels);
    const hash_b = fnv1a64(run_b.framebuffer.pixels);
    try std.testing.expectEqual(hash_a, hash_b);
    try std.testing.expectEqualSlices(u8, run_a.framebuffer.pixels, run_b.framebuffer.pixels);

    var fail_idx: usize = 0;
    while (fail_idx < 160) : (fail_idx += 1) {
        var failing = std.testing.FailingAllocator.init(base, .{ .fail_index = fail_idx });
        var rp = render.renderPage(failing.allocator(), html, .{
            .viewport_width = 64,
            .viewport_height = 48,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        rp.deinit();
        break;
    }
    try std.testing.expect(fail_idx < 160);
}

test "Track AE combined effects determinism, extreme/malformed resilience, and FailingAllocator OOM sweep" {
    const base = std.testing.allocator;

    const scene_html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #f8fafc; }
        \\  #card {
        \\    margin-top: 12px; margin-left: 12px; width: 72px; height: 48px;
        \\    border-radius: 12px;
        \\    border: 3px dotted #1e40af;
        \\    background-image: radial-gradient(circle at 35% 35%, #fef08a, #f97316 65%, #be123c);
        \\    box-shadow: 0px 4px 8px 1px rgba(15, 23, 42, 0.45), inset 2px 2px 4px 0px rgba(255, 255, 255, 0.5);
        \\    opacity: 0.85;
        \\  }
        \\</style></head><body><div id="card"></div></body></html>
    ;

    var run_a = try render.renderPage(base, scene_html, .{ .viewport_width = 104, .viewport_height = 80 });
    defer run_a.deinit();
    var run_b = try render.renderPage(base, scene_html, .{ .viewport_width = 104, .viewport_height = 80 });
    defer run_b.deinit();

    try std.testing.expectEqual(fnv1a64(run_a.framebuffer.pixels), fnv1a64(run_b.framebuffer.pixels));
    try std.testing.expectEqualSlices(u8, run_a.framebuffer.pixels, run_b.framebuffer.pixels);

    // Extreme and malformed inputs must not panic or leak.
    const hostile_html =
        \\<style>
        \\  #x {
        \\    width: 0px; height: 0px; border-radius: 99999px;
        \\    border: 999px dashed #000;
        \\    box-shadow: 99999px 99999px 9999px -9999px #000, inset 0 0 500px 500px rgba(0,0,0,0.5);
        \\    background-image: radial-gradient(ellipse 0px 0px at 500% -500%, #f00, #00f);
        \\    opacity: -5;
        \\  }
        \\</style><div id="x"></div>
    ;
    var hostile = try render.renderPage(base, hostile_html, .{ .viewport_width = 64, .viewport_height = 48 });
    hostile.deinit();

    // FailingAllocator OOM sweep across full Track AE pipeline (box-shadow blur + opacity layer + radial gradient + dotted border).
    var fail_idx: usize = 0;
    while (fail_idx < 260) : (fail_idx += 1) {
        var failing = std.testing.FailingAllocator.init(base, .{ .fail_index = fail_idx });
        var rp = render.renderPage(failing.allocator(), scene_html, .{
            .viewport_width = 64,
            .viewport_height = 48,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        rp.deinit();
        break;
    }
    try std.testing.expect(fail_idx < 260);
}

test "Track AQ: combined SHA-256 determinism, hostile/malformed inputs, and FailingAllocator OOM sweep" {
    const base = std.testing.allocator;
    const checker_png = try makeChecker2x2Png(base);
    defer base.free(checker_png);

    const scene_html =
        \\<!doctype html>
        \\<html><head><style>
        \\  body { margin: 0; background-color: #f1f5f9; position: relative; }
        \\  #card {
        \\    position: absolute; left: 10px; top: 10px; width: 60px; height: 40px;
        \\    border-radius: 8px;
        \\    background-color: #3b82f6;
        \\    background-image: url("checker.png");
        \\    background-size: 16px 16px;
        \\    transform-origin: center center;
        \\    transform: rotate(12deg) scale(1.05);
        \\    filter: brightness(1.1) drop-shadow(2px 3px 2px rgba(0,0,0,0.4));
        \\    z-index: 2;
        \\  }
        \\  #ov {
        \\    position: absolute; left: 20px; top: 18px; width: 40px; height: 24px;
        \\    background-color: #f43f5e;
        \\    mix-blend-mode: multiply;
        \\    z-index: 3;
        \\  }
        \\  #lbl { position: absolute; left: 8px; top: 56px; width: 64px; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-size: 12px; color: #111; text-decoration: underline; text-shadow: 1px 1px 1px #999; }
        \\</style></head><body>
        \\  <div id="card"></div>
        \\  <div id="ov"></div>
        \\  <div id="lbl">OVERFLOWING LABEL TEXT</div>
        \\</body></html>
    ;

    const resources = [_]render.ResourceEntry{
        .{ .url = "checker.png", .bytes = checker_png },
    };

    var run_a = try render.renderPage(base, scene_html, .{ .viewport_width = 96, .viewport_height = 80, .resources = &resources });
    defer run_a.deinit();
    var run_b = try render.renderPage(base, scene_html, .{ .viewport_width = 96, .viewport_height = 80, .resources = &resources });
    defer run_b.deinit();

    try std.testing.expectEqualSlices(u8, &sha256Pixels(run_a.framebuffer.pixels), &sha256Pixels(run_b.framebuffer.pixels));

    // Hostile / malformed CSS transforms, filters, blend modes, text shadows, and invalid URLs must not panic or leak.
    const hostile_html =
        \\<style>
        \\  #h {
        \\    width: 40px; height: 40px;
        \\    transform: scale(0) rotate(999999deg) skew(90deg, -90deg) matrix(1e30, 0, 0, 1e30, 1e30, 1e30);
        \\    transform-origin: -9999% 9999px;
        \\    filter: blur(9999px) brightness(-5) contrast(9999) grayscale(500%) drop-shadow(9999px -9999px 9999px #000);
        \\    mix-blend-mode: invalid-mode;
        \\    background-image: url("missing.png");
        \\    background-size: 0px 0px;
        \\    text-shadow: 9999px 9999px 9999px #000;
        \\    text-decoration: underline line-through overline 999px;
        \\    text-overflow: ellipsis;
        \\    overflow: hidden;
        \\  }
        \\</style><div id="h">HOSTILE</div>
    ;
    var hostile = try render.renderPage(base, hostile_html, .{ .viewport_width = 64, .viewport_height = 48 });
    _ = render.hitTestPage(&hostile.page, std.math.nan(f32), 10.0);
    _ = render.hitTestPage(&hostile.page, 10.0, std.math.inf(f32));
    hostile.deinit();

    // FailingAllocator OOM sweep across full Track AQ pipeline.
    var fail_idx: usize = 0;
    while (fail_idx < 400) : (fail_idx += 1) {
        var failing = std.testing.FailingAllocator.init(base, .{ .fail_index = fail_idx });
        var rp = render.renderPage(failing.allocator(), scene_html, .{
            .viewport_width = 64,
            .viewport_height = 56,
            .resources = &resources,
        }) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        rp.deinit();
        break;
    }
    try std.testing.expect(fail_idx < 400);
}
