//! Complete-input ISO-2022-JP per the WHATWG decoder state machine.
//! A cursor restores only previously consumed bytes and never seeks outside
//! the caller's immutable input. Output policy is supplied by html_bytes.
const table = @import("jis_index.zig").jis0208;
pub const Token = @import("japanese_bytes.zig").Token;

const Graphic = enum { ascii, roman, katakana, jis_lead };
const State = union(enum) { graphic: Graphic, jis_trail, escape_start, escape_final };

pub const Cursor = struct {
    pos: usize = 0,
    state: State = .{ .graphic = .ascii },
    restore_graphic: Graphic = .ascii,
    lead: u8 = 0,
    consecutive_designation: bool = false,

    pub fn next(self: *Cursor, input: []const u8) ?Token {
        while (true) {
            const at_end = self.pos == input.len;
            const byte = if (at_end) 0 else input[self.pos];
            if (!at_end) self.pos += 1;
            switch (self.state) {
                .graphic => |set| {
                    if (at_end) return null;
                    if (byte == 0x1b) {
                        self.state = .escape_start;
                        continue;
                    }
                    self.consecutive_designation = false;
                    switch (set) {
                        .ascii, .roman => {
                            if (byte > 0x7f or byte == 0x0e or byte == 0x0f) return .invalid;
                            return .{ .scalar = if (set == .roman and byte == 0x5c) 0x00a5 else if (set == .roman and byte == 0x7e) 0x203e else byte };
                        },
                        .katakana => {
                            if (byte < 0x21 or byte > 0x5f) return .invalid;
                            return .{ .scalar = 0xff61 + @as(u21, byte - 0x21) };
                        },
                        .jis_lead => {
                            if (!jisGraphic(byte)) return .invalid;
                            self.lead = byte;
                            self.state = .jis_trail;
                        },
                    }
                },
                .jis_trail => {
                    if (!at_end and byte == 0x1b) {
                        self.state = .escape_start;
                        return .invalid;
                    }
                    self.state = .{ .graphic = .jis_lead };
                    if (at_end or !jisGraphic(byte)) return .invalid;
                    const ptr = @as(usize, self.lead - 0x21) * 94 + byte - 0x21;
                    if (ptr >= table.len or table[ptr] == 0) return .invalid;
                    return .{ .scalar = table[ptr] };
                },
                .escape_start => {
                    if (!at_end and (byte == '$' or byte == '(')) {
                        self.lead = byte;
                        self.state = .escape_final;
                        continue;
                    }
                    if (!at_end) self.pos -= 1;
                    return self.invalidEscape();
                },
                .escape_final => {
                    const new_set: ?Graphic = if (at_end) null else switch (self.lead) {
                        '(' => switch (byte) {
                            'B' => .ascii,
                            'J' => .roman,
                            'I' => .katakana,
                            else => null,
                        },
                        '$' => if (byte == '@' or byte == 'B') .jis_lead else null,
                        else => unreachable,
                    };
                    if (new_set) |set| {
                        const duplicate = self.consecutive_designation;
                        self.consecutive_designation = true;
                        self.restore_graphic = set;
                        self.state = .{ .graphic = set };
                        if (duplicate) return .invalid;
                    } else {
                        self.pos -= if (at_end) @as(usize, 1) else 2;
                        return self.invalidEscape();
                    }
                },
            }
        }
    }

    fn invalidEscape(self: *Cursor) Token {
        self.consecutive_designation = false;
        self.state = .{ .graphic = self.restore_graphic };
        return .invalid;
    }
};

fn jisGraphic(byte: u8) bool {
    return byte >= 0x21 and byte <= 0x7e;
}
