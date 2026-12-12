//! A derived view of an element in the same source-tree revision. Callers
//! finalize selector sibling references after indexing and keep the rows
//! alive for the lifetime of any selector proof.
const cascade = @import("cascade");
const dom = @import("dom");
const attrs = @import("source_attributes.zig");

pub const NodeInfo = struct {
    attrs: attrs.Attrs = .{},
    classes: [cascade.max_element_classes][]const u8 = undefined,
    element: ?cascade.Element = null,
    first_legend: ?usize = null,
};

pub fn styleTag(source: []const u8, doc: dom.Document, parsed: ?[]const NodeInfo, index: usize, decoded: ?*attrs.AttributeBuffer) !attrs.Opening {
    if (parsed) |nodes| return .{ .attrs = nodes[index].attrs, .after = 0 };
    if (decoded) |sink| {
        sink.used = 0;
        sink.decoded_used = 0;
    }
    return attrs.opening(source, doc.nodes[index].value, decoded);
}
