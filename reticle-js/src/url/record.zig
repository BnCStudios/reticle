//! Addresses as the URL Standard has them (https://url.spec.whatwg.org/): what `a.href` and its
//! parts show, and what assigning to a part does.

const std = @import("std");
const host_mod = @import("host.zig");
const string = @import("../value/string.zig");

const Allocator = std.mem.Allocator;
const Text = std.ArrayListUnmanaged(u8);

/// As long as Chrome takes them.
pub const max_bytes: usize = 2 * 1024 * 1024;

pub const Error = error{ OutOfMemory, InvalidUrl };

pub const Part = enum { protocol, username, password, host, hostname, port, pathname, search, hash };

/// The "URL record". Its text lies in the arena that every function here gets, or is part of what the
/// address was made from.
pub const Record = struct {
    scheme: []const u8 = "",
    username: []const u8 = "",
    password: []const u8 = "",
    host: ?[]const u8 = null,
    port: ?u16 = null,
    /// Each segment has its slash before it, unless the path is opaque.
    path: []const u8 = "",
    has_opaque_path: bool = false,
    query: ?[]const u8 = null,
    fragment: ?[]const u8 = null,

    pub fn cloneBytes(self: Record) usize {
        return self.scheme.len + self.username.len + self.password.len + self.path.len +
            (if (self.host) |s| s.len else 0) + (if (self.query) |s| s.len else 0) + (if (self.fragment) |s| s.len else 0);
    }

    /// Detach the record from its input and the parser's temporary storage.
    pub fn clone(self: Record, arena: Allocator) error{OutOfMemory}!Record {
        var copy = self;
        inline for (.{ "scheme", "username", "password", "path" }) |name| {
            @field(copy, name) = try arena.dupe(u8, @field(self, name));
        }
        inline for (.{ "host", "query", "fragment" }) |name| {
            if (@field(self, name)) |text| @field(copy, name) = try arena.dupe(u8, text);
        }
        return copy;
    }

    pub fn isSpecial(self: *const Record) bool {
        return isSpecialScheme(self.scheme);
    }

    fn isFile(self: *const Record) bool {
        return std.mem.eql(u8, self.scheme, "file");
    }

    fn hasCredentials(self: *const Record) bool {
        return self.username.len > 0 or self.password.len > 0;
    }

    fn cannotHaveCredentials(self: *const Record) bool {
        return !self.hasHost() or self.isFile();
    }

    fn hasHost(self: *const Record) bool {
        return if (self.host) |known| known.len > 0 else false;
    }

    /// The whole address.
    pub fn href(self: *const Record, arena: Allocator) error{OutOfMemory}![]const u8 {
        var out: Text = .empty;
        try out.print(arena, "{s}:", .{self.scheme});
        if (self.host != null) {
            try out.appendSlice(arena, "//");
            if (self.hasCredentials()) {
                try out.appendSlice(arena, self.username);
                if (self.password.len > 0) try out.print(arena, ":{s}", .{self.password});
                try out.append(arena, '@');
            }
            try out.appendSlice(arena, try self.hostAndPort(arena));
        } else if (!self.has_opaque_path and std.mem.startsWith(u8, self.path, "//")) {
            // Else the path would be read as a host.
            try out.appendSlice(arena, "/.");
        }
        try out.appendSlice(arena, self.path);
        if (self.query) |query| try out.print(arena, "?{s}", .{query});
        if (self.fragment) |fragment| try out.print(arena, "#{s}", .{fragment});
        return out.items;
    }

    fn hostAndPort(self: *const Record, arena: Allocator) error{OutOfMemory}![]const u8 {
        const host = self.host orelse return "";
        return if (self.port) |port| try std.fmt.allocPrint(arena, "{s}:{d}", .{ host, port }) else host;
    }

    pub fn origin(self: *const Record, arena: Allocator) error{OutOfMemory}![]const u8 {
        if (std.mem.eql(u8, self.scheme, "blob")) {
            const inner = parse(arena, self.path, null) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else "null";
            return if (std.mem.eql(u8, inner.scheme, "http") or std.mem.eql(u8, inner.scheme, "https")) try inner.origin(arena) else "null";
        }
        // The standard leaves files open; this is what Chrome shows.
        if (self.isFile()) return "file://";
        if (!self.isSpecial()) return "null";
        return try std.fmt.allocPrint(arena, "{s}://{s}", .{ self.scheme, try self.hostAndPort(arena) });
    }

    /// What the property of that name shows.
    pub fn get(self: *const Record, arena: Allocator, part: Part) error{OutOfMemory}![]const u8 {
        return switch (part) {
            .protocol => try std.fmt.allocPrint(arena, "{s}:", .{self.scheme}),
            .username => self.username,
            .password => self.password,
            .host => try self.hostAndPort(arena),
            .hostname => self.host orelse "",
            .port => if (self.port) |port| try std.fmt.allocPrint(arena, "{d}", .{port}) else "",
            .pathname => self.path,
            .search => try marked(arena, '?', self.query),
            .hash => try marked(arena, '#', self.fragment),
        };
    }

    /// Assigns to the property of that name. What the part cannot be changes nothing, except that a
    /// host is taken without its port when only the port is wrong.
    pub fn set(self: *Record, arena: Allocator, part: Part, raw: []const u8) error{OutOfMemory}!void {
        if (raw.len > max_bytes) return;
        const text = try cleaned(arena, raw);
        switch (part) {
            .protocol => try self.change(arena, try std.mem.concat(arena, u8, &.{ text, ":" }), .scheme_start),
            .username => if (!self.cannotHaveCredentials()) {
                self.username = try encoded(arena, raw, .userinfo);
            },
            .password => if (!self.cannotHaveCredentials()) {
                self.password = try encoded(arena, raw, .userinfo);
            },
            .host => if (!self.has_opaque_path) try self.change(arena, text, .host),
            .hostname => if (!self.has_opaque_path) try self.change(arena, text, .hostname),
            .port => if (!self.cannotHaveCredentials()) {
                if (raw.len == 0) self.port = null else try self.change(arena, text, .port);
            },
            .pathname => if (!self.has_opaque_path) try self.change(arena, text, .path_start),
            .search => self.query = if (raw.len == 0) null else try encoded(arena, without(text, '?'), self.querySet()),
            .hash => self.fragment = if (raw.len == 0) null else try encoded(arena, without(text, '#'), .fragment),
        }
    }

    fn change(self: *Record, arena: Allocator, text: []const u8, state: State) error{OutOfMemory}!void {
        var parser: Parser = .{ .arena = arena, .url = self, .input = text, .base = null, .state = state, .override = state };
        parser.run() catch |err| if (err == error.OutOfMemory) return error.OutOfMemory;
    }

    fn querySet(self: *const Record) EncodeSet {
        return if (self.isSpecial()) .special_query else .query;
    }
};

fn marked(arena: Allocator, mark: u8, text: ?[]const u8) error{OutOfMemory}![]const u8 {
    const own = text orelse return "";
    return if (own.len == 0) "" else try std.fmt.allocPrint(arena, "{c}{s}", .{ mark, own });
}

fn without(text: []const u8, mark: u8) []const u8 {
    return if (text.len > 0 and text[0] == mark) text[1..] else text;
}

/// The address that `raw` stands for, seen from `base`.
pub fn parse(arena: Allocator, raw: []const u8, base: ?*const Record) Error!Record {
    if (raw.len > max_bytes) return error.InvalidUrl;
    var url: Record = .{};
    const text = try cleaned(arena, std.mem.trim(u8, raw, &space_and_controls));
    var parser: Parser = .{ .arena = arena, .url = &url, .input = text, .base = base };
    try parser.run();
    return url;
}

const space_and_controls = blk: {
    var out: [0x21]u8 = undefined;
    for (&out, 0..) |*c, i| c.* = i;
    break :blk out;
};

/// `text` without tabs and line ends, and well-formed.
fn cleaned(arena: Allocator, text: []const u8) error{OutOfMemory}![]const u8 {
    if (std.mem.indexOfAny(u8, text, "\t\n\r\xED") == null) return text;
    var out: Text = try .initCapacity(arena, text.len);
    for (text) |c| if (c != '\t' and c != '\n' and c != '\r') out.appendAssumeCapacity(c);
    string.replaceHalves(out.items);
    return out.items;
}

pub fn isSpecialScheme(scheme: []const u8) bool {
    return special_ports.has(scheme);
}

const special_ports = std.StaticStringMap(?u16).initComptime(.{
    .{ "http", 80 }, .{ "https", 443 }, .{ "ws", 80 }, .{ "wss", 443 }, .{ "ftp", 21 }, .{ "file", null },
});

fn defaultPort(scheme: []const u8) ?u16 {
    return special_ports.get(scheme) orelse null;
}

/// The "percent-encode sets".
pub const EncodeSet = enum {
    control,
    fragment,
    query,
    special_query,
    path,
    userinfo,

    fn has(comptime self: EncodeSet, c: u8) bool {
        if (c < 0x20 or c > 0x7E) return true;
        const more = switch (self) {
            .control => "",
            .fragment => " \"<>`",
            .query => " \"#<>",
            .special_query => " \"#<>'",
            .path => " \"#<>?^`{}",
            .userinfo => " \"#<>?^`{}/:;=@[\\]|",
        };
        return std.mem.indexOfScalar(u8, more, c) != null;
    }

    const table = blk: {
        @setEvalBranchQuota(100_000);
        var out: std.EnumArray(EncodeSet, [256]bool) = undefined;
        for (std.enums.values(EncodeSet)) |set| for (0..256) |c| {
            out.getPtr(set)[c] = set.has(c);
        };
        break :blk out;
    };
};

/// `text` with the bytes of `set` as `%XX`.
pub fn encoded(arena: Allocator, text: []const u8, set: EncodeSet) error{OutOfMemory}![]const u8 {
    var out: Text = .empty;
    try appendEncoded(arena, &out, text, set);
    return out.items;
}

fn appendEncoded(arena: Allocator, out: *Text, text: []const u8, set: EncodeSet) error{OutOfMemory}!void {
    const is_encoded = EncodeSet.table.getPtrConst(set);
    try out.ensureUnusedCapacity(arena, text.len);
    for (text) |c| {
        if (is_encoded[c]) try out.print(arena, "%{X:0>2}", .{c}) else try out.append(arena, c);
    }
}

const State = enum {
    scheme_start,
    scheme,
    no_scheme,
    special_relative_or_authority,
    path_or_authority,
    relative,
    relative_slash,
    special_authority_slashes,
    special_authority_ignore_slashes,
    authority,
    host,
    hostname,
    port,
    file,
    file_slash,
    file_host,
    path_start,
    path,
    opaque_path,
    query,
    fragment,
};

/// The "basic URL parser". Where the standard gathers characters one by one, a state here takes the
/// whole piece at once.
const Parser = struct {
    arena: Allocator,
    url: *Record,
    input: []const u8,
    base: ?*const Record,
    state: State = .scheme_start,
    /// Where the parser started, if it only changes a part.
    override: ?State = null,
    /// One before the start counts as well, as the largest number.
    at: usize = 0,
    path: Text = .empty,

    fn run(self: *Parser) Error!void {
        while (true) {
            const c: ?u8 = if (self.at < self.input.len) self.input[self.at] else null;
            if (try self.step(c)) return;
            if (self.at == self.input.len) break;
            self.at +%= 1;
        }
        if (self.override == null or self.override.? == .path_start) self.url.path = self.path.items;
    }

    /// Looks at the same character again in another state.
    fn again(self: *Parser, state: State) void {
        self.at -%= 1;
        self.state = state;
    }

    fn rest(self: *const Parser) []const u8 {
        return self.input[@min(self.at, self.input.len)..];
    }

    fn isNext(self: *const Parser, c: u8) bool {
        return self.at + 1 < self.input.len and self.input[self.at + 1] == c;
    }

    fn isSlash(self: *const Parser, c: ?u8) bool {
        return c != null and (c.? == '/' or (c.? == '\\' and self.url.isSpecial()));
    }

    /// Where the piece from here ends that `/`, `?` or `#` ends.
    fn pieceEnd(self: *const Parser) usize {
        for (self.rest(), 0..) |c, i| if (c == '?' or c == '#' or self.isSlash(c)) return self.at + i;
        return self.input.len;
    }

    /// One step from `c`, null at the end. Returns true when a part is changed and done.
    fn step(self: *Parser, c: ?u8) Error!bool {
        const url = self.url;
        switch (self.state) {
            .scheme_start => {
                if (c != null and std.ascii.isAlphabetic(c.?)) {
                    self.again(.scheme);
                } else if (self.override == null) {
                    self.again(.no_scheme);
                } else return error.InvalidUrl;
            },
            .scheme => return try self.takeScheme(),
            .no_scheme => {
                const base = self.base orelse return error.InvalidUrl;
                if (base.has_opaque_path) {
                    if (c == null or c.? != '#') return error.InvalidUrl;
                    url.* = base.*;
                    try self.path.appendSlice(self.arena, base.path);
                    self.state = .fragment;
                } else self.again(if (base.isFile()) .file else .relative);
            },
            .special_relative_or_authority => {
                if (c != null and c.? == '/' and self.isNext('/')) {
                    self.at += 1;
                    self.state = .special_authority_ignore_slashes;
                } else self.again(.relative);
            },
            .path_or_authority => {
                if (c != null and c.? == '/') self.state = .authority else self.again(.path);
            },
            .relative => {
                const base = self.base.?;
                url.scheme = base.scheme;
                if (self.isSlash(c)) {
                    self.state = .relative_slash;
                    return false;
                }
                url.* = base.*;
                url.fragment = null;
                try self.path.appendSlice(self.arena, base.path);
                try self.followPath(c);
            },
            .relative_slash => {
                if (url.isSpecial() and self.isSlash(c)) {
                    self.state = .special_authority_ignore_slashes;
                } else if (self.isSlash(c)) {
                    self.state = .authority;
                } else {
                    const base = self.base.?;
                    url.username = base.username;
                    url.password = base.password;
                    url.host = base.host;
                    url.port = base.port;
                    self.again(.path);
                }
            },
            .special_authority_slashes => {
                if (c != null and c.? == '/' and self.isNext('/')) {
                    self.at += 1;
                    self.state = .special_authority_ignore_slashes;
                } else self.again(.special_authority_ignore_slashes);
            },
            .special_authority_ignore_slashes => {
                if (c == null or (c.? != '/' and c.? != '\\')) self.again(.authority);
            },
            .authority => {
                const text = self.input[@min(self.at, self.input.len)..self.pieceEnd()];
                self.state = .host;
                if (std.mem.lastIndexOfScalar(u8, text, '@')) |end| {
                    if (end + 1 == text.len) return error.InvalidUrl;
                    const colon = std.mem.indexOfScalar(u8, text[0..end], ':') orelse end;
                    url.username = try encoded(self.arena, text[0..colon], .userinfo);
                    if (colon < end) url.password = try encoded(self.arena, text[colon + 1 .. end], .userinfo);
                    self.at += end + 1;
                }
                self.at -%= 1;
            },
            .host, .hostname => return try self.takeHost(),
            .port => return try self.takePort(),
            .file => {
                url.scheme = "file";
                url.host = "";
                if (c != null and (c.? == '/' or c.? == '\\')) {
                    self.state = .file_slash;
                    return false;
                }
                const base = self.base orelse return self.goOn(.path);
                if (!base.isFile()) return self.goOn(.path);
                url.host = base.host;
                url.query = base.query;
                const has_drive = startsWithDrive(self.rest());
                if (!has_drive) try self.path.appendSlice(self.arena, base.path);
                try self.followPath(c);
            },
            .file_slash => {
                if (c != null and (c.? == '/' or c.? == '\\')) {
                    self.state = .file_host;
                    return false;
                }
                if (self.base) |base| if (base.isFile()) {
                    url.host = base.host;
                    if (!startsWithDrive(self.rest()) and base.path.len >= 3 and isDrive(base.path[1..3]) and base.path[2] == ':' and (base.path.len == 3 or base.path[3] == '/')) {
                        try self.path.appendSlice(self.arena, base.path[0..3]);
                    }
                };
                self.again(.path);
            },
            .file_host => {
                const end = self.pieceEnd();
                const text = self.input[@min(self.at, self.input.len)..end];
                if (self.override == null and isDrive(text)) return self.goOn(.path);
                const host = if (text.len == 0) "" else try host_mod.parse(self.arena, text, true);
                url.host = if (std.mem.eql(u8, host, "localhost")) "" else host;
                if (self.override != null) return true;
                self.at = end;
                self.again(.path_start);
            },
            .path_start => {
                if (url.isSpecial()) {
                    if (self.isSlash(c)) self.state = .path else self.again(.path);
                } else if (self.override == null and c != null and (c.? == '?' or c.? == '#')) {
                    self.takeMark(c.?);
                } else if (c != null) {
                    if (c.? == '/') self.state = .path else self.again(.path);
                } else if (self.override != null and url.host == null) {
                    try self.path.append(self.arena, '/');
                }
            },
            .path => try self.takeSegment(),
            .opaque_path => {
                const text = self.rest();
                const end = std.mem.indexOfAny(u8, text, "?#") orelse text.len;
                // A space at the end would be lost when the address is parsed again.
                const ends_in_space = end < text.len and end > 0 and text[end - 1] == ' ';
                try appendEncoded(self.arena, &self.path, text[0 .. end - @intFromBool(ends_in_space)], .control);
                if (ends_in_space) try self.path.appendSlice(self.arena, "%20");
                self.at += end;
                if (end < text.len) self.takeMark(text[end]);
            },
            .query => {
                const text = self.rest();
                const end = std.mem.indexOfScalar(u8, text, '#') orelse text.len;
                url.query = try encoded(self.arena, text[0..end], url.querySet());
                self.at += end;
                if (end < text.len) self.takeMark('#');
            },
            .fragment => {
                url.fragment = try encoded(self.arena, self.rest(), .fragment);
                self.at = self.input.len;
            },
        }
        return false;
    }

    fn goOn(self: *Parser, state: State) bool {
        self.again(state);
        return false;
    }

    fn takeMark(self: *Parser, mark: u8) void {
        if (mark == '?') self.url.query = "" else self.url.fragment = "";
        self.state = if (mark == '?') .query else .fragment;
    }

    /// Goes on from the path of the base, which is there already.
    fn followPath(self: *Parser, c: ?u8) Error!void {
        const next = c orelse return;
        if (next == '?' or next == '#') return self.takeMark(next);
        self.url.query = null;
        self.shorten();
        self.again(.path);
    }

    fn takeScheme(self: *Parser) Error!bool {
        const url = self.url;
        const text = self.rest();
        const end = for (text, 0..) |c, i| {
            if (!std.ascii.isAlphanumeric(c) and c != '+' and c != '-' and c != '.') break i;
        } else text.len;
        if (end == text.len or text[end] != ':') {
            if (self.override != null) return error.InvalidUrl;
            self.at = 0;
            self.again(.no_scheme);
            return false;
        }
        const scheme = try std.ascii.allocLowerString(self.arena, text[0..end]);
        if (self.override != null) {
            if (url.isSpecial() != isSpecialScheme(scheme)) return true;
            if (std.mem.eql(u8, scheme, "file") and (url.hasCredentials() or url.port != null)) return true;
            if (url.isFile() and !url.hasHost()) return true;
            url.scheme = scheme;
            if (defaultPort(scheme)) |known| if (url.port == known) {
                url.port = null;
            };
            return true;
        }
        url.scheme = scheme;
        self.at += end;
        if (url.isFile()) {
            self.state = .file;
        } else if (url.isSpecial()) {
            const is_like_base = if (self.base) |base| std.mem.eql(u8, base.scheme, scheme) else false;
            self.state = if (is_like_base) .special_relative_or_authority else .special_authority_slashes;
        } else if (self.isNext('/')) {
            self.at += 1;
            self.state = .path_or_authority;
        } else {
            url.has_opaque_path = true;
            self.state = .opaque_path;
        }
        return false;
    }

    fn takeHost(self: *Parser) Error!bool {
        const url = self.url;
        if (self.override != null and url.isFile()) return self.goOn(.file_host);
        const start = @min(self.at, self.input.len);
        var end = start;
        var in_brackets = false;
        while (end < self.input.len) : (end += 1) {
            const c = self.input[end];
            if (c == '?' or c == '#' or self.isSlash(c) or (c == ':' and !in_brackets)) break;
            if (c == '[') in_brackets = true else if (c == ']') in_brackets = false;
        }
        const text = self.input[start..end];
        const has_colon = end < self.input.len and self.input[end] == ':';
        if (text.len == 0) {
            if (has_colon or url.isSpecial()) return error.InvalidUrl;
            if (self.override != null and (url.hasCredentials() or url.port != null)) return error.InvalidUrl;
        }
        if (has_colon and self.override != null and self.override.? == .hostname) return error.InvalidUrl;
        url.host = try host_mod.parse(self.arena, text, url.isSpecial());
        self.at = end;
        if (has_colon) {
            self.state = .port;
            return false;
        }
        if (self.override != null) return true;
        return self.goOn(.path_start);
    }

    fn takePort(self: *Parser) Error!bool {
        const text = self.rest();
        const end = for (text, 0..) |c, i| {
            if (!std.ascii.isDigit(c)) break i;
        } else text.len;
        if (self.override == null and end < text.len and text[end] != '?' and text[end] != '#' and !self.isSlash(text[end])) return error.InvalidUrl;
        if (end > 0) {
            var port: u16 = 0;
            for (text[0..end]) |c| {
                port = std.math.mul(u16, port, 10) catch return error.InvalidUrl;
                port = std.math.add(u16, port, c - '0') catch return error.InvalidUrl;
            }
            self.url.port = if (port == defaultPort(self.url.scheme)) null else port;
        }
        if (self.override != null) return true;
        self.at += end;
        return self.goOn(.path_start);
    }

    fn takeSegment(self: *Parser) Error!void {
        const start = @min(self.at, self.input.len);
        // When only the path is changed, "?" and "#" belong to it.
        const end = if (self.override == null) self.pieceEnd() else for (self.input[start..], start..) |c, i| {
            if (self.isSlash(c)) break i;
        } else self.input.len;
        const text = self.input[start..end];
        const is_last = end == self.input.len or !self.isSlash(self.input[end]);
        if (isDots(text, 2)) {
            self.shorten();
            if (is_last) try self.path.append(self.arena, '/');
        } else if (isDots(text, 1)) {
            if (is_last) try self.path.append(self.arena, '/');
        } else {
            const is_drive = self.url.isFile() and self.path.items.len == 0 and isDrive(text);
            try self.path.append(self.arena, '/');
            if (is_drive) {
                try self.path.appendSlice(self.arena, &.{ text[0], ':' });
            } else try appendEncoded(self.arena, &self.path, text, .path);
        }
        self.at = end;
        if (is_last and end < self.input.len) self.takeMark(self.input[end]);
    }

    /// Drops the last segment of the path, but not the drive of a file.
    fn shorten(self: *Parser) void {
        const path = self.path.items;
        if (self.url.isFile() and path.len == 3 and isDrive(path[1..3]) and path[2] == ':') return;
        self.path.shrinkRetainingCapacity(std.mem.lastIndexOfScalar(u8, path, '/') orelse 0);
    }
};

/// A "Windows drive letter".
fn isDrive(text: []const u8) bool {
    return text.len == 2 and std.ascii.isAlphabetic(text[0]) and (text[1] == ':' or text[1] == '|');
}

fn startsWithDrive(text: []const u8) bool {
    if (text.len < 2 or !isDrive(text[0..2])) return false;
    return text.len == 2 or std.mem.indexOfScalar(u8, "/\\?#", text[2]) != null;
}

/// Whether `text` is `count` dots, of which each can be escaped.
fn isDots(text: []const u8, count: usize) bool {
    var left = text;
    for (0..count) |_| {
        if (std.mem.startsWith(u8, left, ".")) {
            left = left[1..];
        } else if (std.ascii.startsWithIgnoreCase(left, "%2e")) {
            left = left[3..];
        } else return false;
    }
    return left.len == 0;
}
