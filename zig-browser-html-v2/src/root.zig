//! Pure-Zig 0.17.1 real-web HTML5 tokenizer, entity decoder, bounded tree
//! builder, foreign content tables, and resource/form/accessibility extractor.

pub const entities = @import("entities.zig");
pub const foreign = @import("foreign.zig");
pub const tokenizer = @import("tokenizer.zig");
pub const tree = @import("tree.zig");
pub const extract = @import("extract.zig");

pub const Limits = tree.Limits;
pub const Document = tree.Document;
pub const Namespace = foreign.Namespace;
pub const PageInfo = extract.PageInfo;

pub const ParseResult = struct {
    doc: Document,
    page: PageInfo,

    pub fn deinit(self: *ParseResult) void {
        self.page.deinit();
        self.doc.deinit();
    }
};

pub fn parse(allocator: @import("std").mem.Allocator, html: []const u8, limits: Limits) tree.Error!Document {
    return tree.parse(allocator, html, limits);
}

pub fn parseAndExtract(allocator: @import("std").mem.Allocator, html: []const u8, limits: Limits) !ParseResult {
    var doc = try tree.parse(allocator, html, limits);
    errdefer doc.deinit();
    const page = try extract.extract(allocator, &doc);
    return .{ .doc = doc, .page = page };
}

test {
    _ = entities;
    _ = foreign;
    _ = tokenizer;
    _ = tree;
    _ = extract;
}
