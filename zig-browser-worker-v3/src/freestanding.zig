const isolation = @import("isolation");

export fn worker_isolation_check(session_id: u64) u64 {
    var sup: isolation.WorkerSupervisor = .{};
    const slot = sup.spawn("https://freestanding.local", session_id, .{}) catch return 0;
    const task_id = sup.beginWork(slot, "https://freestanding.local", session_id, 1, 128) catch return 0;
    const nodes = [_]isolation.FrameNode{
        .{ .kind = .root, .parent = null },
        .{ .kind = .button, .parent = 0, .action_handle = 1 },
    };
    const committed = sup.commit(slot, .{
        .origin = "https://freestanding.local",
        .session_id = session_id,
        .capability_epoch = 1,
        .generation = 1,
        .task_id = task_id,
        .usage = .{ .bytes = 128, .nodes = 2, .steps = 16, .wall_ms = 4 },
        .nodes = &nodes,
    }, .none) catch return 0;
    sup.assertInvariants();
    return committed.generation;
}
