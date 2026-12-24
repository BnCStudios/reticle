const std = @import("std");
const sizing = @import("sizing.zig");

const sanitizePos = sizing.sanitizePos;

pub const TextMetrics = struct {
    width: f32,
    ascent: f32,
    descent: f32,
    line_height: f32,
};

pub const TextMeasurer = struct {
    ctx: *const anyopaque,
    measure_fn: *const fn (ctx: *const anyopaque, text: []const u8, font_size: f32) TextMetrics,

    pub fn measure(self: TextMeasurer, text: []const u8, font_size: f32) TextMetrics {
        const fs = sanitizePos(font_size, 16.0);
        if (text.len == 0) {
            return .{
                .width = 0,
                .ascent = fs * 0.8,
                .descent = fs * 0.2,
                .line_height = fs * 1.25,
            };
        }
        return self.measure_fn(self.ctx, text, fs);
    }
};

pub const FallbackMeasurer = struct {
    advance_ratio: f32 = 0.6,

    pub fn measurer(self: *const FallbackMeasurer) TextMeasurer {
        return .{
            .ctx = @ptrCast(self),
            .measure_fn = measureImpl,
        };
    }

    fn measureImpl(ctx: *const anyopaque, text: []const u8, font_size: f32) TextMetrics {
        const self: *const FallbackMeasurer = @ptrCast(@alignCast(ctx));
        var count: usize = 0;
        var i: usize = 0;
        while (i < text.len) {
            const seq_len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
                i += 1;
                count += 1;
                continue;
            };
            if (i + seq_len > text.len) {
                count += 1;
                break;
            }
            i += seq_len;
            count += 1;
        }
        const width = @as(f32, @floatFromInt(count)) * font_size * self.advance_ratio;
        return .{
            .width = width,
            .ascent = font_size * 0.8,
            .descent = font_size * 0.2,
            .line_height = font_size * 1.25,
        };
    }
};

/// Comptime adapter bridging a `zig-browser-font-v1` Font (or any type exposing
/// `measureText(font, text, px_size_quarter_pt)`) into a `TextMeasurer`.
pub fn fontV1Measurer(
    comptime FontType: type,
    comptime measure_text_fn: anytype,
    font_ptr: *const FontType,
) TextMeasurer {
    const Wrapper = struct {
        fn call(ctx: *const anyopaque, text: []const u8, font_size: f32) TextMetrics {
            const f: *const FontType = @ptrCast(@alignCast(ctx));
            const qp_f = std.math.clamp(@round(font_size * 4.0), 4.0, 1024.0);
            const qp: u16 = @intFromFloat(qp_f);
            const m = measure_text_fn(f.*, text, qp);
            return .{
                .width = m.width,
                .ascent = m.ascent,
                .descent = -m.descent,
                .line_height = m.line_height,
            };
        }
    };
    return .{
        .ctx = @ptrCast(font_ptr),
        .measure_fn = Wrapper.call,
    };
}
