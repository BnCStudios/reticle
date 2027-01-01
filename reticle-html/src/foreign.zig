//! WHATWG HTML5 foreign content (SVG & MathML) tag/attribute case adjustment
//! tables and integration-point / HTML breakout predicates.

const std = @import("std");

pub const Namespace = enum {
    html,
    svg,
    mathml,
    /// Any other namespace, or none. Only XML has these.
    other,
};

pub const NameMap = struct {
    lower: []const u8,
    adjusted: []const u8,
};

/// Sorted WHATWG SVG tag-name case adjustment table (section 13.2.6.5).
pub const svg_tag_adjustments = [_]NameMap{
    .{ .lower = "altglyph", .adjusted = "altGlyph" },
    .{ .lower = "altglyphdef", .adjusted = "altGlyphDef" },
    .{ .lower = "altglyphitem", .adjusted = "altGlyphItem" },
    .{ .lower = "animatecolor", .adjusted = "animateColor" },
    .{ .lower = "animatemotion", .adjusted = "animateMotion" },
    .{ .lower = "animatetransform", .adjusted = "animateTransform" },
    .{ .lower = "clippath", .adjusted = "clipPath" },
    .{ .lower = "feblend", .adjusted = "feBlend" },
    .{ .lower = "fecolormatrix", .adjusted = "feColorMatrix" },
    .{ .lower = "fecomponenttransfer", .adjusted = "feComponentTransfer" },
    .{ .lower = "fecomposite", .adjusted = "feComposite" },
    .{ .lower = "feconvolvematrix", .adjusted = "feConvolveMatrix" },
    .{ .lower = "fediffuselighting", .adjusted = "feDiffuseLighting" },
    .{ .lower = "fedisplacementmap", .adjusted = "feDisplacementMap" },
    .{ .lower = "fedistantlight", .adjusted = "feDistantLight" },
    .{ .lower = "fedropshadow", .adjusted = "feDropShadow" },
    .{ .lower = "feflood", .adjusted = "feFlood" },
    .{ .lower = "fefunca", .adjusted = "feFuncA" },
    .{ .lower = "fefuncb", .adjusted = "feFuncB" },
    .{ .lower = "fefuncg", .adjusted = "feFuncG" },
    .{ .lower = "fefuncr", .adjusted = "feFuncR" },
    .{ .lower = "fegaussianblur", .adjusted = "feGaussianBlur" },
    .{ .lower = "feimage", .adjusted = "feImage" },
    .{ .lower = "femerge", .adjusted = "feMerge" },
    .{ .lower = "femergenode", .adjusted = "feMergeNode" },
    .{ .lower = "femorphology", .adjusted = "feMorphology" },
    .{ .lower = "feoffset", .adjusted = "feOffset" },
    .{ .lower = "fepointlight", .adjusted = "fePointLight" },
    .{ .lower = "fespecularlighting", .adjusted = "feSpecularLighting" },
    .{ .lower = "fespotlight", .adjusted = "feSpotLight" },
    .{ .lower = "fetile", .adjusted = "feTile" },
    .{ .lower = "feturbulence", .adjusted = "feTurbulence" },
    .{ .lower = "foreignobject", .adjusted = "foreignObject" },
    .{ .lower = "glyphref", .adjusted = "glyphRef" },
    .{ .lower = "lineargradient", .adjusted = "linearGradient" },
    .{ .lower = "radialgradient", .adjusted = "radialGradient" },
    .{ .lower = "textpath", .adjusted = "textPath" },
};

/// Sorted WHATWG SVG attribute-name case adjustment table (section 13.2.6.5).
pub const svg_attr_adjustments = [_]NameMap{
    .{ .lower = "attributename", .adjusted = "attributeName" },
    .{ .lower = "attributetype", .adjusted = "attributeType" },
    .{ .lower = "basefrequency", .adjusted = "baseFrequency" },
    .{ .lower = "baseprofile", .adjusted = "baseProfile" },
    .{ .lower = "calcmode", .adjusted = "calcMode" },
    .{ .lower = "clippathunits", .adjusted = "clipPathUnits" },
    .{ .lower = "diffuseconstant", .adjusted = "diffuseConstant" },
    .{ .lower = "edgemode", .adjusted = "edgeMode" },
    .{ .lower = "filterunits", .adjusted = "filterUnits" },
    .{ .lower = "glyphref", .adjusted = "glyphRef" },
    .{ .lower = "gradienttransform", .adjusted = "gradientTransform" },
    .{ .lower = "gradientunits", .adjusted = "gradientUnits" },
    .{ .lower = "kernelmatrix", .adjusted = "kernelMatrix" },
    .{ .lower = "kernelunitlength", .adjusted = "kernelUnitLength" },
    .{ .lower = "keypoints", .adjusted = "keyPoints" },
    .{ .lower = "keysplines", .adjusted = "keySplines" },
    .{ .lower = "keytimes", .adjusted = "keyTimes" },
    .{ .lower = "lengthadjust", .adjusted = "lengthAdjust" },
    .{ .lower = "limitingconeangle", .adjusted = "limitingConeAngle" },
    .{ .lower = "markerheight", .adjusted = "markerHeight" },
    .{ .lower = "markerunits", .adjusted = "markerUnits" },
    .{ .lower = "markerwidth", .adjusted = "markerWidth" },
    .{ .lower = "maskcontentunits", .adjusted = "maskContentUnits" },
    .{ .lower = "maskunits", .adjusted = "maskUnits" },
    .{ .lower = "numoctaves", .adjusted = "numOctaves" },
    .{ .lower = "pathlength", .adjusted = "pathLength" },
    .{ .lower = "patterncontentunits", .adjusted = "patternContentUnits" },
    .{ .lower = "patterntransform", .adjusted = "patternTransform" },
    .{ .lower = "patternunits", .adjusted = "patternUnits" },
    .{ .lower = "pointsatx", .adjusted = "pointsAtX" },
    .{ .lower = "pointsaty", .adjusted = "pointsAtY" },
    .{ .lower = "pointsatz", .adjusted = "pointsAtZ" },
    .{ .lower = "preservealpha", .adjusted = "preserveAlpha" },
    .{ .lower = "preserveaspectratio", .adjusted = "preserveAspectRatio" },
    .{ .lower = "primitiveunits", .adjusted = "primitiveUnits" },
    .{ .lower = "refx", .adjusted = "refX" },
    .{ .lower = "refy", .adjusted = "refY" },
    .{ .lower = "repeatcount", .adjusted = "repeatCount" },
    .{ .lower = "repeatdur", .adjusted = "repeatDur" },
    .{ .lower = "requiredextensions", .adjusted = "requiredExtensions" },
    .{ .lower = "requiredfeatures", .adjusted = "requiredFeatures" },
    .{ .lower = "specularconstant", .adjusted = "specularConstant" },
    .{ .lower = "specularexponent", .adjusted = "specularExponent" },
    .{ .lower = "spreadmethod", .adjusted = "spreadMethod" },
    .{ .lower = "startoffset", .adjusted = "startOffset" },
    .{ .lower = "stddeviation", .adjusted = "stdDeviation" },
    .{ .lower = "stitchtiles", .adjusted = "stitchTiles" },
    .{ .lower = "surfacescale", .adjusted = "surfaceScale" },
    .{ .lower = "systemlanguage", .adjusted = "systemLanguage" },
    .{ .lower = "tablevalues", .adjusted = "tableValues" },
    .{ .lower = "targetx", .adjusted = "targetX" },
    .{ .lower = "targety", .adjusted = "targetY" },
    .{ .lower = "textlength", .adjusted = "textLength" },
    .{ .lower = "viewbox", .adjusted = "viewBox" },
    .{ .lower = "viewtarget", .adjusted = "viewTarget" },
    .{ .lower = "xchannelselector", .adjusted = "xChannelSelector" },
    .{ .lower = "ychannelselector", .adjusted = "yChannelSelector" },
    .{ .lower = "zoomandpan", .adjusted = "zoomAndPan" },
};

fn lookupAdjusted(table: []const NameMap, lower: []const u8) []const u8 {
    var lo: usize = 0;
    var hi: usize = table.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        switch (std.mem.order(u8, table[mid].lower, lower)) {
            .eq => return table[mid].adjusted,
            .lt => lo = mid + 1,
            .gt => hi = mid,
        }
    }
    return lower;
}

pub fn adjustSvgTagName(lower: []const u8) []const u8 {
    return lookupAdjusted(&svg_tag_adjustments, lower);
}

pub fn adjustSvgAttrName(lower: []const u8) []const u8 {
    return lookupAdjusted(&svg_attr_adjustments, lower);
}

pub fn adjustMathMlAttrName(lower: []const u8) []const u8 {
    if (std.mem.eql(u8, lower, "definitionurl")) return "definitionURL";
    return lower;
}

pub fn namespaceUri(ns: Namespace) []const u8 {
    return switch (ns) {
        .html => "http://www.w3.org/1999/xhtml",
        .svg => "http://www.w3.org/2000/svg",
        .mathml => "http://www.w3.org/1998/Math/MathML",
        .other => "",
    };
}

/// Only the qualified names in the HTML foreign-attribute adjustment table
/// acquire a namespace. Other names containing a colon remain unnamespaced.
pub fn attributeNamespace(name: []const u8) []const u8 {
    const xlink_names = [_][]const u8{
        "xlink:actuate", "xlink:arcrole", "xlink:href", "xlink:role",
        "xlink:show",    "xlink:title",   "xlink:type",
    };
    for (xlink_names) |known| {
        if (std.mem.eql(u8, name, known)) return "http://www.w3.org/1999/xlink";
    }
    if (std.mem.eql(u8, name, "xml:lang") or std.mem.eql(u8, name, "xml:space")) {
        return "http://www.w3.org/XML/1998/namespace";
    }
    if (std.mem.eql(u8, name, "xmlns") or std.mem.eql(u8, name, "xmlns:xlink")) {
        return "http://www.w3.org/2000/xmlns/";
    }
    return "";
}

/// WHATWG HTML5 foreign content HTML breakout tags (excluding `<font>`, which
/// breaks out only when carrying a `color`, `face`, or `size` attribute).
pub fn isHtmlBreakoutTag(tag: []const u8) bool {
    const tags = [_][]const u8{
        "b",       "big",   "blockquote", "body",   "br",     "center", "code", "dd",
        "div",     "dl",    "dt",         "em",     "embed",  "h1",     "h2",   "h3",
        "h4",      "h5",    "h6",         "head",   "hr",     "i",      "img",  "li",
        "listing", "menu",  "meta",       "nobr",   "ol",     "p",      "pre",  "ruby",
        "s",       "small", "span",       "strong", "strike", "sub",    "sup",  "table",
        "tt",      "u",     "ul",         "var",
    };
    for (tags) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

pub fn isMathMlTextIntegrationPoint(ns: Namespace, tag: []const u8) bool {
    if (ns != .mathml) return false;
    return std.mem.eql(u8, tag, "mi") or
        std.mem.eql(u8, tag, "mo") or
        std.mem.eql(u8, tag, "mn") or
        std.mem.eql(u8, tag, "ms") or
        std.mem.eql(u8, tag, "mtext");
}

pub fn isHtmlIntegrationPoint(ns: Namespace, tag: []const u8, encoding_attr: ?[]const u8) bool {
    switch (ns) {
        .svg => return std.mem.eql(u8, tag, "foreignObject") or
            std.mem.eql(u8, tag, "desc") or
            std.mem.eql(u8, tag, "title"),
        .mathml => {
            if (!std.mem.eql(u8, tag, "annotation-xml")) return false;
            const enc = encoding_attr orelse return false;
            return std.ascii.eqlIgnoreCase(enc, "text/html") or
                std.ascii.eqlIgnoreCase(enc, "application/xhtml+xml");
        },
        .html, .other => return false,
    }
}

test "foreign adjustment tables are strictly sorted" {
    for (1..svg_tag_adjustments.len) |i| {
        try std.testing.expect(
            std.mem.order(u8, svg_tag_adjustments[i - 1].lower, svg_tag_adjustments[i].lower) == .lt,
        );
    }
    for (1..svg_attr_adjustments.len) |i| {
        try std.testing.expect(
            std.mem.order(u8, svg_attr_adjustments[i - 1].lower, svg_attr_adjustments[i].lower) == .lt,
        );
    }
}
