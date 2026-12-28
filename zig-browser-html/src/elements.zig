const std = @import("std");
const foreign = @import("foreign.zig");
const document = @import("document.zig");

const Node = document.Node;

pub fn isVoidElement(tag: []const u8) bool {
    const void_tags = [_][]const u8{
        "area",  "base", "br",   "col",   "embed",  "hr",    "img",
        "input", "link", "meta", "param", "source", "track", "wbr",
    };
    for (void_tags) |v| {
        if (std.mem.eql(u8, tag, v)) return true;
    }
    return false;
}

pub fn isMetadataTag(tag: []const u8) bool {
    const tags = [_][]const u8{
        "base", "basefont", "bgsound", "link", "meta", "noframes", "noscript", "script", "style", "template", "title",
    };
    for (tags) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

pub fn isBlockClosingP(tag: []const u8) bool {
    const tags = [_][]const u8{
        "address", "article", "aside",  "blockquote", "center",     "details", "dialog",
        "dir",     "div",     "dl",     "fieldset",   "figcaption", "figure",  "footer",
        "form",    "h1",      "h2",     "h3",         "h4",         "h5",      "h6",
        "header",  "hgroup",  "hr",     "main",       "menu",       "nav",     "ol",
        "p",       "pre",     "search", "section",    "summary",    "table",   "ul",
    };
    for (tags) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

/// WHATWG HTML5 formatting element set (section 13.2.4.2).
pub fn isFormattingTag(tag: []const u8) bool {
    const tags = [_][]const u8{
        "a", "b", "big", "code", "em", "font", "i", "nobr", "s", "small", "strike", "strong", "tt", "u",
    };
    for (tags) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

/// WHATWG valid shadow host element names (autonomous custom elements or
/// built-in shadow-hostable HTML elements).
pub fn isValidShadowHostTag(tag: []const u8) bool {
    if (std.mem.indexOfScalar(u8, tag, '-') != null) {
        if (std.mem.eql(u8, tag, "annotation-xml") or
            std.mem.eql(u8, tag, "color-profile") or
            std.mem.eql(u8, tag, "font-face") or
            std.mem.eql(u8, tag, "font-face-src") or
            std.mem.eql(u8, tag, "font-face-uri") or
            std.mem.eql(u8, tag, "font-face-format") or
            std.mem.eql(u8, tag, "font-face-name") or
            std.mem.eql(u8, tag, "missing-glyph"))
        {
            return false;
        }
        return true;
    }
    const allowed = [_][]const u8{
        "article", "aside", "blockquote", "body",   "div",  "footer", "h1", "h2",      "h3",
        "h4",      "h5",    "h6",         "header", "main", "nav",    "p",  "section", "span",
    };
    for (allowed) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

pub fn isHeadingTag(tag: []const u8) bool {
    return tag.len == 2 and tag[0] == 'h' and tag[1] >= '1' and tag[1] <= '6';
}

pub fn isTableSection(tag: []const u8) bool {
    return std.mem.eql(u8, tag, "tbody") or
        std.mem.eql(u8, tag, "thead") or
        std.mem.eql(u8, tag, "tfoot");
}

pub fn isSpecialElement(node: *const Node) bool {
    if (node.kind != .element) return false;
    switch (node.namespace) {
        .html => {
            const tags = [_][]const u8{
                "address", "applet",     "area",     "article",    "aside",     "base",     "basefont",
                "bgsound", "blockquote", "body",     "br",         "button",    "caption",  "center",
                "col",     "colgroup",   "dd",       "details",    "dir",       "div",      "dl",
                "dt",      "embed",      "fieldset", "figcaption", "figure",    "footer",   "form",
                "frame",   "frameset",   "h1",       "h2",         "h3",        "h4",       "h5",
                "h6",      "head",       "header",   "hgroup",     "hr",        "html",     "iframe",
                "img",     "input",      "keygen",   "li",         "link",      "listing",  "main",
                "marquee", "menu",       "meta",     "nav",        "noembed",   "noframes", "noscript",
                "object",  "ol",         "p",        "param",      "plaintext", "pre",      "script",
                "search",  "section",    "select",   "source",     "style",     "summary",  "table",
                "tbody",   "td",         "template", "textarea",   "tfoot",     "th",       "thead",
                "title",   "tr",         "track",    "ul",         "wbr",       "xmp",
            };
            for (tags) |t| {
                if (std.mem.eql(u8, node.tag, t)) return true;
            }
            return false;
        },
        .other => return false,
        .mathml => return foreign.isMathMlTextIntegrationPoint(.mathml, node.tag) or std.mem.eql(u8, node.tag, "annotation-xml"),
        .svg => return std.mem.eql(u8, node.tag, "foreignObject") or
            std.mem.eql(u8, node.tag, "desc") or
            std.mem.eql(u8, node.tag, "title"),
    }
}

pub fn isImpliedEndTag(tag: []const u8) bool {
    const tags = [_][]const u8{
        "dd", "dt", "li", "optgroup", "option", "p", "rb", "rp", "rt", "rtc",
    };
    for (tags) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

pub fn isImpliedEndTagThorough(tag: []const u8) bool {
    if (isImpliedEndTag(tag)) return true;
    const extra = [_][]const u8{
        "caption", "colgroup", "tbody", "td", "tfoot", "th", "thead", "tr",
    };
    for (extra) |t| {
        if (std.mem.eql(u8, tag, t)) return true;
    }
    return false;
}

pub fn isWhitespaceOnly(s: []const u8) bool {
    for (s) |c| {
        if (c != ' ' and c != '\t' and c != '\n' and c != '\r' and c != '\x0c') return false;
    }
    return true;
}
