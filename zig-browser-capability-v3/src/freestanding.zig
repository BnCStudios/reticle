const boundary = @import("boundary");

export fn capability_boundary_check(session_id: u64, generation: u64) usize {
    const origin_session: boundary.OriginSession = .{
        .origin = "https://freestanding.local",
        .session_id = session_id,
        .document_generation = generation,
    };
    origin_session.validate() catch return 0;
    const digest = origin_session.digest();
    return digest.len;
}
