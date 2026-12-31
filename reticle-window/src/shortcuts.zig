//! Which keys the browser takes for itself before the page gets them.
const keys = @import("keys.zig");
const vk = keys.vk;

pub const Action = union(enum) {
    new_tab,
    close_tab,
    reopen_tab,
    next_tab,
    previous_tab,
    /// Counted from zero.
    tab: u8,
    last_tab,
    address,
    back,
    forward,
    reload,
    find,
    find_next,
    find_previous,
    zoom_in,
    zoom_out,
    zoom_reset,
    quit,
};

/// Null for a key that belongs to the page. Command does on a Mac what Control does elsewhere.
pub fn of(key: keys.Key, is_mac: bool) ?Action {
    const m = key.modifiers;
    // Windows reports AltGr as Ctrl+Alt. That types characters.
    const primary = !m.alt and if (is_mac) m.meta and !m.ctrl else m.ctrl and !m.meta;
    if (primary) switch (key.vk) {
        'T' => return if (m.shift) .reopen_tab else .new_tab,
        'G' => return if (m.shift) .find_previous else .find_next,
        // Many keyboards have the plus sign on a key that needs Shift.
        vk.plus, vk.numpad_add => return .zoom_in,
        vk.minus, vk.numpad_subtract => return .zoom_out,
        vk.bracket_left => if (is_mac) return if (m.shift) .previous_tab else .back,
        vk.bracket_right => if (is_mac) return if (m.shift) .next_tab else .forward,
        // This also gets the page from the server again.
        'R' => return .reload,
        vk.page_up => if (!m.shift) return .previous_tab,
        vk.page_down => if (!m.shift) return .next_tab,
        else => if (!m.shift) switch (key.vk) {
            'W' => return .close_tab,
            'L' => return .address,
            'F' => return .find,
            'Q' => return .quit,
            '0', vk.numpad_0 => return .zoom_reset,
            '1'...'8' => return .{ .tab = key.vk - '1' },
            '9' => return .last_tab,
            else => {},
        },
    };
    if (m.ctrl and !m.alt and !m.meta and key.vk == vk.tab) return if (m.shift) .previous_tab else .next_tab;
    if (m.alt and !m.ctrl and !m.meta and !m.shift and !is_mac) switch (key.vk) {
        vk.left => return .back,
        vk.right => return .forward,
        'D' => return .address,
        else => {},
    };
    if (m.ctrl or m.alt or m.meta) return null;
    return switch (key.vk) {
        vk.f5 => .reload,
        vk.f3 => if (m.shift) .find_previous else .find_next,
        vk.browser_back => .back,
        vk.browser_forward => .forward,
        else => null,
    };
}
