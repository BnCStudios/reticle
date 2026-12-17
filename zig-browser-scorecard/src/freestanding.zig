const scoreboard = @import("scoreboard");

export fn scoreboard_exact_head_parity_eligible() callconv(.c) u8 {
    const eval = scoreboard.evaluate(scoreboard.head_commit, &scoreboard.exact_head_matrix);
    return if (eval.chromium_parity_eligible) 1 else 0;
}

export fn scoreboard_exact_head_row_count() callconv(.c) u16 {
    const eval = scoreboard.evaluate(scoreboard.head_commit, &scoreboard.exact_head_matrix);
    return eval.total_rows;
}
