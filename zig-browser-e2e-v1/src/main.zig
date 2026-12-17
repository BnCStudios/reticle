const std = @import("std");
const loopback_fetch = @import("loopback_fetch");
const display_paint = @import("display_paint");
const replay_oracle = @import("replay_oracle");

pub fn main(init: std.process.Init) !void {
    var args_it = try init.minimal.args.iterateAllocator(init.gpa);
    defer args_it.deinit();

    _ = args_it.next();
    const port_arg = args_it.next() orelse return error.MissingPortArg;
    const path_arg = args_it.next() orelse return error.MissingPathArg;
    const max_body_arg = args_it.next();
    const max_redirects_arg = args_it.next();

    const port = try std.fmt.parseInt(u16, port_arg, 10);
    var bounds: loopback_fetch.FetchBounds = .{};
    if (max_body_arg) |raw| {
        bounds.max_body_bytes = try std.fmt.parseInt(usize, raw, 10);
    }
    if (max_redirects_arg) |raw| {
        bounds.max_redirects = try std.fmt.parseInt(u8, raw, 10);
    }

    var fetched: loopback_fetch.FetchResult = .{};
    try loopback_fetch.fetchLoopback(init.io, port, path_arg, bounds, &fetched);

    const frame = display_paint.paintDocument(fetched.final_status, fetched.bodySlice());
    var svg_buf: [display_paint.max_svg_bytes]u8 = undefined;
    const svg = try display_paint.exportSvg(&frame, &svg_buf);
    const live_svg_digest = display_paint.digestSvg(svg);

    var steps: [replay_oracle.max_trace_steps]replay_oracle.Step = undefined;
    const step_count = replay_oracle.buildSessionTrace(fetched.redirects_followed, &steps);
    var sbtr_buf: [replay_oracle.max_sbtr_bytes]u8 = undefined;
    const sbtr = try replay_oracle.encodeTrace(steps[0..step_count], &sbtr_buf);
    const summary = try replay_oracle.verifyColdReplay(sbtr, fetched.final_status, fetched.bodySlice());

    if (summary.frame_digest != frame.frame_digest or summary.svg_digest != live_svg_digest) {
        return error.LiveVsReplayMismatch;
    }

    var out_buf: [1024]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(init.io, &out_buf);
    const w = &stdout_writer.interface;
    try w.print(
        "status={d}\nredirects={d}\nfinal_path={s}\ninstances={d}\nsvg_bytes={d}\nsbtr_bytes={d}\nframe_digest={x:0>16}\nsvg_digest={x:0>16}\noracle=MATCH\n",
        .{
            fetched.final_status,
            fetched.redirects_followed,
            fetched.pathSlice(),
            frame.count,
            svg.len,
            sbtr.len,
            frame.frame_digest,
            live_svg_digest,
        },
    );
    try w.flush();
}
