//! The fonts that pages may use: chooses faces by family, weight and slant,
//! loads them when they are first needed, and keeps the glyphs drawn so far.
//! Used from one thread.

const std = @import("std");
const ttf = @import("ttf.zig");
const shape = @import("shape.zig");
const glyph_mod = @import("glyph.zig");
const cache = @import("cache.zig");
const contrast = @import("contrast.zig");
const describe = @import("describe.zig");
const hint_metrics = @import("hint_metrics.zig");
const Program = @import("bytecode_glyph.zig").Program;
const Shaper = @import("shaper.zig").Shaper;

pub const max_faces = 8192;
/// Beyond this only fonts that start with another face get a number.
const max_choices = 1024;
/// How many families of a list are used.
const max_families = 8;
const max_remembered = 4096;
const max_remembered_list = 256;
const max_loaded_bytes = 512 << 20;
/// How many faces are searched for a character that the chosen ones lack.
const max_fallback_loads = 32;
const max_fallback_entries = 8192;
const max_widths = 4096;
/// How many sizes of a face keep what its instructions prepared.
const max_programs = 32;

/// Which families stand for the generic names, best first.
pub const Families = struct {
    serif: []const []const u8 = &.{},
    sans_serif: []const []const u8 = &.{},
    monospace: []const []const u8 = &.{},
    cursive: []const []const u8 = &.{},
    fantasy: []const []const u8 = &.{},
    system_ui: []const []const u8 = &.{},
    /// Searched first for characters that the chosen fonts lack.
    fallback: []const []const u8 = &.{},
    /// Whether names like `ui-serif` are generic, which they only are on Apple systems.
    apple_names: bool = false,
    /// For a list of which no font is installed.
    standard: []const []const u8 = &.{},
    /// Which families, best first, to use for one that is not installed.
    stand_ins: []const struct { []const u8, []const []const u8 } = &.{},
    /// Whether fonts that were not asked for by name use `Use.whole`.
    whole_pixels: bool = false,

    fn generic(self: *const Families, name: []const u8) ?[]const []const u8 {
        inline for (.{
            .{ "serif", self.serif },
            .{ "sans-serif", self.sans_serif },
            .{ "monospace", self.monospace },
            .{ "cursive", self.cursive },
            .{ "fantasy", self.fantasy },
            .{ "system-ui", self.system_ui },
        }) |entry| if (std.ascii.eqlIgnoreCase(name, entry[0])) return entry[1];
        if (self.apple_names) inline for (.{
            .{ "ui-monospace", self.monospace },
            .{ "ui-serif", self.serif },
            .{ "ui-sans-serif", self.system_ui },
            .{ "-apple-system", self.system_ui },
            .{ "BlinkMacSystemFont", self.system_ui },
        }) |entry| if (std.ascii.eqlIgnoreCase(name, entry[0])) return entry[1];
        return null;
    }
};

/// Reads whole font files for the library.
pub const Loader = struct {
    ctx: *anyopaque,
    load: *const fn (ctx: *anyopaque, allocator: std.mem.Allocator, path: []const u8) error{ OutOfMemory, Unreadable }![]u8,
};

pub const Source = union(enum) {
    /// Must outlive the library.
    bytes: []const u8,
    path: []const u8,
};

pub const Face = struct {
    description: describe.Description,
    source: Source,
    member: u32,
    state: union(enum) { idle, broken, ready: *Loaded } = .idle,
};

pub const Loaded = struct {
    owned: ?[]u8,
    font: ttf.Font,
    tables: shape.Tables,
    /// Glyphs of the first characters, which are most of all text.
    ascii: [128]u16,
    styles: ?[]hint_metrics.Style = null,
    programs: std.AutoHashMapUnmanaged(u32, ?*Program) = .empty,
    /// The advances of glyphs whose widths the automatic hinter fitted.
    widths: std.AutoHashMapUnmanaged(struct { glyph: u16, size: u32 }, f32) = .empty,
    /// Whether every glyph has the same width, and whether all digits have.
    fixed_pitch: bool = false,
    even_digits: bool = false,
    /// Pairs looked up before, each at a place that follows from its glyphs.
    kerning: [kerning_places]KernedPair = @splat(.{}),
    ligature_starts: [256]struct { glyph: u16 = 0, starts: bool = false } = @splat(.{}),
    metrics: [@typeInfo(hint_metrics.Script).@"enum".field_names.len]?*hint_metrics.Metrics = @splat(null),

    pub fn glyphFor(self: *const Loaded, c: u21) u16 {
        return if (c < self.ascii.len) self.ascii[c] else self.font.glyphIndex(c);
    }

    fn isDigit(self: *const Loaded, glyph: u16) bool {
        return std.mem.findScalar(u16, self.ascii['0'..][0..10], glyph) != null;
    }

    fn digitsAreEven(self: *const Loaded) bool {
        var width: ?u16 = null;
        for (self.ascii['0'..][0..10]) |glyph| {
            if (glyph == 0) continue;
            const own = (self.font.horizontalMetrics(glyph) catch continue).advance_width;
            if (width != null and width.? != own) return false;
            width = own;
        }
        return true;
    }

    const kerning_places = 1024;
    const KernedPair = struct { left: u16 = 0, right: u16 = 0, units: i32 = 0 };

    /// Units by which `right` stands further away after `left`.
    pub fn kern(self: *Loaded, left: u16, right: u16) i32 {
        const pair = &self.kerning[(@as(usize, left) *% 37 +% right) % kerning_places];
        if (pair.left != left or pair.right != right) {
            pair.* = .{ .left = left, .right = right, .units = self.tables.kern(left, right) };
        }
        return pair.units;
    }

    pub fn startsLigature(self: *Loaded, glyph: u16) bool {
        const known = &self.ligature_starts[glyph % 256];
        if (known.glyph != glyph) known.* = .{ .glyph = glyph, .starts = self.tables.startsLigature(glyph) };
        return known.starts;
    }

    fn forgetPrograms(self: *Loaded, allocator: std.mem.Allocator) void {
        var it = self.programs.valueIterator();
        while (it.next()) |p| if (p.*) |program| program.destroy(allocator);
        self.programs.clearRetainingCapacity();
    }

    fn deinit(self: *Loaded, allocator: std.mem.Allocator) void {
        for (self.metrics) |m| if (m) |p| allocator.destroy(p);
        if (self.styles) |s| allocator.free(s);
        self.forgetPrograms(allocator);
        self.programs.deinit(allocator);
        self.widths.deinit(allocator);
        if (self.owned) |b| allocator.free(b);
        allocator.destroy(self);
    }
};

/// A face as text uses it.
pub const Use = struct {
    face: u16,
    bold: bool = false,
    oblique: bool = false,
    /// Placed on whole pixels and fitted by the font's own instructions, not
    /// the automatic hinter.
    whole: bool = false,
};

const Choice = struct {
    weight: u16,
    italic: bool,
    uses: [max_families]Use = @splat(.{ .face = 0 }),
    count: usize = 0,

    fn add(self: *Choice, use: Use) void {
        for (self.uses[0..self.count]) |known| if (std.meta.eql(known, use)) return;
        self.uses[self.count] = use;
        self.count += 1;
    }
};

var next_serial: std.atomic.Value(u32) = .init(1);

pub const Library = struct {
    pub const LineMetrics = struct { ascent: f32, descent: f32, line_gap: f32 };

    /// No other library of this process has it, not even one that lay at the same address.
    serial: u32,
    allocator: std.mem.Allocator,
    families: Families,
    loader: ?Loader,
    contrast: contrast.Tables,
    faces: std.ArrayList(Face) = .empty,
    choices: std.ArrayList(Choice) = .empty,
    /// Choices by weight, slant and list.
    selected: std.StringHashMapUnmanaged(u32) = .empty,
    paths: std.heap.ArenaAllocator.State = .{},
    loaded_bytes: usize = 0,
    fallbacks: std.AutoHashMapUnmanaged(FallbackKey, ?Found) = .empty,
    glyphs: cache.GlyphCache = .{ .max_entries = 8192, .max_bytes = 16 << 20 },
    /// The last mask that was too large to keep.
    large: glyph_mod.Mask = .{},
    /// Set by users that cannot return the error.
    out_of_memory: bool = false,

    pub const Options = struct {
        families: Families = .{},
        loader: ?Loader = null,
        /// Chrome's values where the system has no setting of its own.
        contrast: f32 = 0.2,
        gamma: f32 = 1.1875,
    };

    const FallbackKey = struct { choice: u32, character: u21 };

    pub const Found = struct { use: Use, glyph: u16 };

    pub fn init(allocator: std.mem.Allocator, options: Options) Library {
        return .{
            .serial = next_serial.fetchAdd(1, .monotonic),
            .allocator = allocator,
            .families = options.families,
            .loader = options.loader,
            .contrast = .init(options.contrast, options.gamma),
        };
    }

    pub fn deinit(self: *Library) void {
        for (self.faces.items) |face| switch (face.state) {
            .ready => |loaded| loaded.deinit(self.allocator),
            else => {},
        };
        self.forgetNames();
        self.selected.deinit(self.allocator);
        self.faces.deinit(self.allocator);
        self.choices.deinit(self.allocator);
        self.fallbacks.deinit(self.allocator);
        self.glyphs.deinit(self.allocator);
        self.large.deinit(self.allocator);
        self.paths.promote(self.allocator).deinit();
        self.* = undefined;
    }

    /// Reports what `out_of_memory` holds, once.
    pub fn checkMemory(self: *Library) error{OutOfMemory}!void {
        defer self.out_of_memory = false;
        if (self.out_of_memory) return error.OutOfMemory;
    }

    /// Adds every font of a file that is in memory for as long as the library.
    /// A font that cannot be read is left out.
    pub fn addBytes(self: *Library, bytes: []const u8) error{OutOfMemory}!void {
        for (0..ttf.memberCount(bytes)) |i| {
            const font = ttf.Font.parseMember(bytes, @intCast(i)) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => continue,
            };
            try self.addFace(.{ .description = describe.describe(.of(font)), .source = .{ .bytes = bytes }, .member = @intCast(i) });
        }
    }

    /// Adds a font that the loader reads when text first needs it. Not allowed
    /// once a font was selected.
    pub fn addPath(self: *Library, path: []const u8, member: u32, description: describe.Description) error{OutOfMemory}!void {
        var arena = self.paths.promote(self.allocator);
        defer self.paths = arena.state;
        const last = self.faces.getLastOrNull();
        // The fonts of one collection share the path.
        const known = if (last != null and last.?.source == .path and std.mem.eql(u8, last.?.source.path, path)) last.?.source.path else null;
        try self.addFace(.{ .description = description, .source = .{ .path = known orelse try arena.allocator().dupe(u8, path) }, .member = member });
    }

    fn addFace(self: *Library, face: Face) error{OutOfMemory}!void {
        std.debug.assert(self.choices.items.len == 0);
        if (self.faces.items.len < max_faces) try self.faces.append(self.allocator, face);
    }

    /// The number of a font for a CSS family list. It stays valid as long as
    /// the library.
    pub fn select(self: *Library, list: []const u8, weight: u16, italic: bool) error{OutOfMemory}!u32 {
        var buffer: [3 + max_remembered_list]u8 = undefined;
        const name: ?[]const u8 = if (list.len > max_remembered_list) null else blk: {
            std.mem.writeInt(u16, buffer[0..2], weight, .little);
            buffer[2] = @intFromBool(italic);
            @memcpy(buffer[3..][0..list.len], list);
            break :blk buffer[0 .. 3 + list.len];
        };
        if (name) |n| if (self.selected.get(n)) |known| return known;
        const choice = try self.choose(list, weight, italic);
        if (name) |n| {
            if (self.selected.count() >= max_remembered) self.forgetNames();
            try self.selected.ensureUnusedCapacity(self.allocator, 1);
            self.selected.putAssumeCapacity(try self.allocator.dupe(u8, n), choice);
        }
        return choice;
    }

    fn forgetNames(self: *Library) void {
        var names = self.selected.keyIterator();
        while (names.next()) |n| self.allocator.free(n.*);
        self.selected.clearRetainingCapacity();
    }

    fn choose(self: *Library, list: []const u8, weight: u16, italic: bool) error{OutOfMemory}!u32 {
        var c: Choice = .{ .weight = weight, .italic = italic };
        var names = std.mem.tokenizeScalar(u8, list, ',');
        while (names.next()) |raw| {
            const name = std.mem.trim(u8, raw, " \t\r\n\x0c\"'");
            const quoted = std.mem.findAny(u8, raw, "\"'") != null;
            const generic = if (quoted) null else self.families.generic(name);
            for (generic orelse &.{name}) |family| {
                c.add(self.match(family, weight, italic) orelse continue);
                break;
            }
            if (c.count == c.uses.len) break;
        }
        for (self.families.standard) |family| {
            if (c.count > 0) break;
            c.add(self.match(family, weight, italic) orelse continue);
        }
        for ([_][]const []const u8{ self.families.fallback, self.families.sans_serif }) |names_of| for (names_of) |family| {
            if (c.count > 0) break;
            c.add(self.unasked(self.match(family, weight, italic) orelse continue));
        };
        if (c.count == 0 and self.faces.items.len > 0) c.add(self.unasked(.{ .face = 0 }));
        for (self.choices.items, 0..) |known, i| {
            if (known.weight == weight and known.italic == italic and known.count == c.count and std.meta.eql(known.uses, c.uses)) return @intCast(i);
        }
        // A page can ask for endless combinations; their first faces are few.
        if (self.choices.items.len >= max_choices) for (self.choices.items, 0..) |known, i| {
            if (std.meta.eql(known.uses[0], c.uses[0])) return @intCast(i);
        };
        try self.choices.append(self.allocator, c);
        return @intCast(self.choices.items.len - 1);
    }

    /// The family, or one that can stand for it.
    fn match(self: *const Library, family: []const u8, weight: u16, italic: bool) ?Use {
        if (self.pick(family, weight, italic)) |use| return use;
        for (self.families.stand_ins) |entry| {
            if (!std.ascii.eqlIgnoreCase(entry[0], family)) continue;
            for (entry[1]) |other| if (self.pick(other, weight, italic)) |use| return use;
        }
        return null;
    }

    fn unasked(self: *const Library, use: Use) Use {
        var changed = use;
        changed.whole = self.families.whole_pixels;
        return changed;
    }

    const other_way = 1 << 16;

    /// The order in which CSS tries weights: light text first takes lighter
    /// faces and bold text bolder ones, but normal text first takes those up to 500.
    fn weightDistance(wanted: u16, weight: u16) u32 {
        const apart: u32 = @abs(@as(i32, weight) - wanted);
        if (weight == wanted) return 0;
        if (wanted >= 400 and wanted <= 500) {
            if (weight > wanted and weight <= 500) return apart;
            return apart + @as(u32, if (weight < wanted) other_way else 2 * other_way);
        }
        return apart + @as(u32, if ((weight < wanted) == (wanted < 400)) 0 else other_way);
    }

    /// The family's face that comes closest.
    fn pick(self: *const Library, family: []const u8, weight: u16, italic: bool) ?Use {
        var best: ?u16 = null;
        var best_distance: u32 = std.math.maxInt(u32);
        for (self.faces.items, 0..) |*face, i| {
            if (face.state == .broken or !face.description.named(family)) continue;
            const d = &face.description;
            const distance = weightDistance(weight, d.weight) + @as(u32, if (d.italic != italic) 4 * other_way else 0);
            if (distance < best_distance) {
                best = @intCast(i);
                best_distance = distance;
            }
        }
        const face = best orelse return null;
        const d = &self.faces.items[face].description;
        return .{ .face = face, .bold = weight >= 600 and d.weight < 600, .oblique = italic and !d.italic };
    }

    /// Null when the file cannot be read or is not a font we understand.
    pub fn loadedFace(self: *Library, index: u16) error{OutOfMemory}!?*Loaded {
        const face = &self.faces.items[index];
        switch (face.state) {
            .ready => |loaded| return loaded,
            .broken => return null,
            .idle => {},
        }
        var owned: ?[]u8 = null;
        errdefer if (owned) |b| self.allocator.free(b);
        const bytes = switch (face.source) {
            .bytes => |b| b,
            .path => |path| blk: {
                const loader = self.loader orelse return self.breakFace(face);
                owned = loader.load(loader.ctx, self.allocator, path) catch |err| switch (err) {
                    error.OutOfMemory => |e| return e,
                    error.Unreadable => return self.breakFace(face),
                };
                break :blk owned.?;
            },
        };
        const font = ttf.Font.parseMember(bytes, face.member) catch null;
        if (font == null or self.loaded_bytes + bytes.len > max_loaded_bytes) {
            if (owned) |b| self.allocator.free(b);
            owned = null;
            return self.breakFace(face);
        }
        const loaded = try self.allocator.create(Loaded);
        loaded.* = .{ .owned = owned, .font = font.?, .tables = .init(font.?), .ascii = undefined };
        for (&loaded.ascii, 0..) |*g, c| g.* = font.?.glyphIndex(@intCast(c));
        loaded.even_digits = loaded.digitsAreEven();
        if (font.?.lookupTable("post".*)) |post| loaded.fixed_pitch = (ttf.readU32(post, 12) catch 0) != 0;
        if (owned != null) self.loaded_bytes += bytes.len;
        face.state = .{ .ready = loaded };
        return loaded;
    }

    fn breakFace(_: *Library, face: *Face) ?*Loaded {
        face.state = .broken;
        return null;
    }

    /// The face and glyph for a character; the first face's empty box if no
    /// font has it. Null when there is no usable font at all.
    pub fn find(self: *Library, choice: u32, character: u21) error{OutOfMemory}!?Found {
        const uses = self.usesOf(choice);
        var first: ?Use = null;
        for (uses) |use| {
            const loaded = try self.loadedFace(use.face) orelse continue;
            const glyph = loaded.glyphFor(character);
            if (glyph != 0) return .{ .use = use, .glyph = glyph };
            if (first == null) first = use;
        }
        if (character >= 0x20 and choice < self.choices.items.len) {
            if (try self.findElsewhere(choice, character)) |found| return found;
        }
        return .{ .use = first orelse try self.anyFace() orelse return null, .glyph = 0 };
    }

    fn anyFace(self: *Library) error{OutOfMemory}!?Use {
        for (0..@min(self.faces.items.len, max_fallback_loads)) |i| {
            if (try self.loadedFace(@intCast(i)) != null) return .{ .face = @intCast(i) };
        }
        return null;
    }

    fn findElsewhere(self: *Library, choice: u32, character: u21) error{OutOfMemory}!?Found {
        const key: FallbackKey = .{ .choice = choice, .character = character };
        if (self.fallbacks.get(key)) |known| return known;
        const c = self.choices.items[choice];
        var loads: u32 = 0;
        const found: ?Found = blk: {
            // Upright faces of normal weight come first, even for bold text.
            const wanted: Use = .{ .face = 0, .bold = c.weight >= 600, .oblique = c.italic, .whole = self.families.whole_pixels };
            for (self.families.fallback) |family| {
                const use = self.match(family, 400, false) orelse continue;
                if (try self.glyphIn(use.face, wanted, character, &loads)) |found| break :blk found;
            }
            for ([_]bool{ true, false }) |plain| for (self.faces.items, 0..) |*face, i| {
                if (plain != face.description.isPlain()) continue;
                if (loads >= max_fallback_loads) break;
                if (try self.glyphIn(@intCast(i), wanted, character, &loads)) |found| break :blk found;
            };
            break :blk null;
        };
        if (self.fallbacks.count() >= max_fallback_entries) self.fallbacks.clearRetainingCapacity();
        try self.fallbacks.put(self.allocator, key, found);
        return found;
    }

    /// `wanted` with the face that has the glyph, slanted and thickened as needed.
    fn glyphIn(self: *Library, index: u16, wanted: Use, character: u21, loads: *u32) error{OutOfMemory}!?Found {
        const face = &self.faces.items[index];
        if (face.state == .idle) loads.* += 1;
        const loaded = try self.loadedFace(index) orelse return null;
        const glyph = loaded.glyphFor(character);
        if (glyph == 0) return null;
        var use = wanted;
        use.face = index;
        use.bold = wanted.bold and face.description.weight < 600;
        use.oblique = wanted.oblique and !face.description.italic;
        return .{ .use = use, .glyph = glyph };
    }

    fn usesOf(self: *const Library, choice: u32) []const Use {
        return if (choice < self.choices.items.len) self.choices.items[choice].uses[0..self.choices.items[choice].count] else &.{};
    }

    /// The first face that can be used.
    fn faceFor(self: *Library, choice: u32) error{OutOfMemory}!?*Loaded {
        for (self.usesOf(choice)) |use| if (try self.loadedFace(use.face)) |loaded| return loaded;
        const other = try self.find(choice, 'x') orelse return null;
        return self.loadedFace(other.use.face);
    }

    /// How high a lower case `x` is, in pixels. Null when the font does not say it.
    pub fn xHeight(self: *Library, choice: u32, size: f32) error{OutOfMemory}!?f32 {
        const loaded = try self.faceFor(choice) orelse return null;
        const height = loaded.font.xHeight() orelse return null;
        return @as(f32, @floatFromInt(height)) * size / @as(f32, @floatFromInt(loaded.font.head.units_per_em));
    }

    /// Whole pixels, as text lines are laid out. Null without a usable font.
    pub fn lineMetrics(self: *Library, choice: u32, size: f32) error{OutOfMemory}!?LineMetrics {
        const loaded = try self.faceFor(choice) orelse return null;
        const m = loaded.font.lineMetrics();
        const scale = size / @as(f32, @floatFromInt(loaded.font.head.units_per_em));
        return .{
            .ascent = @round(@as(f32, @floatFromInt(m.ascent)) * scale),
            .descent = @round(@as(f32, @floatFromInt(m.descent)) * scale),
            .line_gap = @round(@as(f32, @floatFromInt(m.line_gap)) * scale),
        };
    }

    /// Places the text's glyphs one after another, from the left.
    pub fn shaper(self: *Library, choice: u32, size: f32, text: []const u8) Shaper {
        return .{ .library = self, .choice = choice, .size = size, .text = text };
    }

    /// Valid until the next call. `offset` is in quarters of a pixel.
    pub fn mask(self: *Library, use: Use, glyph: u16, size: f32, offset: u2) error{OutOfMemory}!*const glyph_mod.Mask {
        const key: cache.Key = .{ .face = use.face, .glyph = glyph, .size = @bitCast(size), .offset = offset, .oblique = use.oblique, .bold = use.bold, .whole = use.whole };
        if (self.glyphs.get(key)) |known| return known;
        const loaded = try self.loadedFace(use.face) orelse return &empty;
        const program = if (use.whole) try self.programOf(loaded, size) else null;
        const hinting: glyph_mod.Hinting = if (program) |p| .{ .program = p } else .{ .automatic = try self.automatic(loaded, use, glyph) };
        var drawn = try glyph_mod.rasterize(self.allocator, loaded.font, glyph, hinting, .{
            .size = size,
            .offset = offset,
            .oblique = use.oblique,
            .bold = use.bold,
        });
        errdefer drawn.deinit(self.allocator);
        if (self.glyphs.fits(drawn)) return self.glyphs.put(self.allocator, key, drawn);
        self.large.deinit(self.allocator);
        self.large = drawn;
        return &self.large;
    }

    const empty: glyph_mod.Mask = .{};

    /// How far text goes on after the glyph.
    pub fn advance(self: *Library, use: Use, glyph: u16, size: f32) error{OutOfMemory}!f32 {
        const loaded = try self.loadedFace(use.face) orelse return 0;
        const units: f32 = if (loaded.font.horizontalMetrics(glyph)) |m| @floatFromInt(m.advance_width) else |_| 0;
        // Glyphs are sized in whole 1/64 pixels, and their advances with them.
        const designed = units * (@floor(size * 64.0) / 64.0 / @as(f32, @floatFromInt(loaded.font.head.units_per_em)));
        if (!use.whole) return designed;
        if (use.oblique) return @round(designed);
        if (try self.programOf(loaded, size)) |program| {
            const fitted = try program.advance(self.allocator, glyph) orelse 0;
            return if (fitted != 0) fitted else @round(designed);
        }
        if (units == 0 or size > glyph_mod.max_hinted_size or loaded.fixed_pitch or (loaded.even_digits and loaded.isDigit(glyph))) return glyph_mod.scaledAdvance(loaded.font, glyph, size);
        if (loaded.widths.count() >= max_widths) loaded.widths.clearRetainingCapacity();
        const width = try loaded.widths.getOrPut(self.allocator, .{ .glyph = glyph, .size = @bitCast(size) });
        if (!width.found_existing) {
            errdefer _ = loaded.widths.remove(width.key_ptr.*);
            width.value_ptr.* = try glyph_mod.fittedAdvance(self.allocator, loaded.font, glyph, try self.automatic(loaded, use, glyph), size);
        }
        return width.value_ptr.*;
    }

    fn automatic(self: *Library, loaded: *Loaded, use: Use, glyph: u16) error{OutOfMemory}!glyph_mod.Automatic {
        const style = try self.styleOf(loaded, glyph);
        return .{
            .metrics = try self.metricsOf(loaded, style.script),
            .non_base = style.non_base,
            .whole = use.whole,
            .italic = self.faces.items[use.face].description.italic,
        };
    }

    /// Null when the face has no instructions that work.
    fn programOf(self: *Library, loaded: *Loaded, size: f32) error{OutOfMemory}!?*Program {
        const key: u32 = @bitCast(size);
        if (loaded.programs.get(key)) |known| return known;
        if (loaded.programs.count() >= max_programs) loaded.forgetPrograms(self.allocator);
        try loaded.programs.ensureUnusedCapacity(self.allocator, 1);
        const program = try Program.create(self.allocator, loaded.font, size);
        loaded.programs.putAssumeCapacity(key, program);
        return program;
    }

    fn styleOf(self: *Library, loaded: *Loaded, glyph: u16) error{OutOfMemory}!hint_metrics.Style {
        const styles = loaded.styles orelse blk: {
            loaded.styles = try hint_metrics.styles(self.allocator, loaded.font, &loaded.tables);
            break :blk loaded.styles.?;
        };
        return if (glyph < styles.len) styles[glyph] else .{};
    }

    fn metricsOf(self: *Library, loaded: *Loaded, script: hint_metrics.Script) error{OutOfMemory}!*const hint_metrics.Metrics {
        const slot = &loaded.metrics[@backingInt(script)];
        if (slot.*) |m| return m;
        var arena: std.heap.ArenaAllocator = .init(self.allocator);
        defer arena.deinit();
        const measured = try hint_metrics.measure(arena.allocator(), loaded.font, script);
        const m = try self.allocator.create(hint_metrics.Metrics);
        m.* = measured;
        slot.* = m;
        return m;
    }
};
