//! Resource, form, and accessibility tree extractors over `tree.Document`.

const std = @import("std");
const tree = @import("tree.zig");

pub const StyleKind = enum {
    inline_style,
    external_stylesheet,
};

pub const StyleRef = struct {
    kind: StyleKind,
    /// Inline CSS text for `.inline_style`, or `href` attribute for `.external_stylesheet`.
    value: []const u8,
    media: ?[]const u8 = null,
};

pub const ScriptRef = struct {
    src: ?[]const u8 = null,
    inline_code: ?[]const u8 = null,
    script_type: ?[]const u8 = null,
    is_defer: bool = false,
    is_async: bool = false,
};

pub const ImageRef = struct {
    src: []const u8,
    alt: []const u8 = "",
    width: ?[]const u8 = null,
    height: ?[]const u8 = null,
};

pub const LinkRef = struct {
    href: []const u8,
    text: []const u8,
    rel: ?[]const u8 = null,
};

pub const FormControl = struct {
    tag: []const u8,
    control_type: ?[]const u8 = null,
    name: ?[]const u8 = null,
    value: ?[]const u8 = null,
    placeholder: ?[]const u8 = null,
    checked: bool = false,
    disabled: bool = false,
    required: bool = false,
    options: []const []const u8 = &.{},
};

pub const FormInfo = struct {
    action: ?[]const u8 = null,
    method: []const u8 = "get",
    enctype: ?[]const u8 = null,
    controls: []const FormControl = &.{},
};

pub const A11yNode = struct {
    role: []const u8,
    name: []const u8,
    node_id: tree.NodeId,
    depth: u32,
    href: ?[]const u8 = null,
    disabled: bool = false,
    checked: bool = false,
    value: ?[]const u8 = null,
};

pub const PageInfo = struct {
    arena: std.heap.ArenaAllocator,
    base_href: ?[]const u8 = null,
    title: ?[]const u8 = null,
    charset: ?[]const u8 = null,
    viewport: ?[]const u8 = null,
    description: ?[]const u8 = null,
    styles: []const StyleRef = &.{},
    scripts: []const ScriptRef = &.{},
    images: []const ImageRef = &.{},
    links: []const LinkRef = &.{},
    forms: []const FormInfo = &.{},
    a11y: []const A11yNode = &.{},

    pub fn deinit(self: *PageInfo) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

fn trimAscii(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\n\r\x0c");
}

fn containsTokenIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    var it = std.mem.tokenizeAny(u8, haystack, " \t\n\r\x0c");
    while (it.next()) |tok| {
        if (std.ascii.eqlIgnoreCase(tok, needle)) return true;
    }
    return false;
}

fn isButtonType(kind: []const u8) bool {
    return std.ascii.eqlIgnoreCase(kind, "button") or
        std.ascii.eqlIgnoreCase(kind, "submit") or
        std.ascii.eqlIgnoreCase(kind, "reset");
}

fn a11yRoleForElement(doc: *const tree.Document, id: tree.NodeId) ?[]const u8 {
    const node = doc.get(id);
    if (node.kind != .element or node.namespace != .html) return null;
    if (doc.getAttr(id, "role")) |explicit| {
        if (explicit.len > 0) return explicit;
    }
    const tag = node.tag;
    if (std.mem.eql(u8, tag, "a") and doc.hasAttr(id, "href")) return "link";
    if (std.mem.eql(u8, tag, "button")) return "button";
    if (std.mem.eql(u8, tag, "h1") or std.mem.eql(u8, tag, "h2") or
        std.mem.eql(u8, tag, "h3") or std.mem.eql(u8, tag, "h4") or
        std.mem.eql(u8, tag, "h5") or std.mem.eql(u8, tag, "h6")) return "heading";
    if (std.mem.eql(u8, tag, "img")) return "img";
    if (std.mem.eql(u8, tag, "nav")) return "navigation";
    if (std.mem.eql(u8, tag, "main")) return "main";
    if (std.mem.eql(u8, tag, "header")) return "banner";
    if (std.mem.eql(u8, tag, "footer")) return "contentinfo";
    if (std.mem.eql(u8, tag, "form")) return "form";
    if (std.mem.eql(u8, tag, "ul") or std.mem.eql(u8, tag, "ol")) return "list";
    if (std.mem.eql(u8, tag, "li")) return "listitem";
    if (std.mem.eql(u8, tag, "table")) return "table";
    if (std.mem.eql(u8, tag, "tr")) return "row";
    if (std.mem.eql(u8, tag, "th")) return "columnheader";
    if (std.mem.eql(u8, tag, "td")) return "cell";
    if (std.mem.eql(u8, tag, "select")) return "combobox";
    if (std.mem.eql(u8, tag, "textarea")) return "textbox";
    if (std.mem.eql(u8, tag, "input")) {
        const t = doc.getAttr(id, "type") orelse "text";
        if (std.ascii.eqlIgnoreCase(t, "checkbox")) return "checkbox";
        if (std.ascii.eqlIgnoreCase(t, "radio")) return "radio";
        if (isButtonType(t)) return "button";
        if (std.ascii.eqlIgnoreCase(t, "hidden")) return null;
        return "textbox";
    }
    return null;
}

const Extractor = struct {
    doc: *const tree.Document,
    alloc: std.mem.Allocator,
    base_href: ?[]const u8 = null,
    title: ?[]const u8 = null,
    charset: ?[]const u8 = null,
    viewport: ?[]const u8 = null,
    description: ?[]const u8 = null,
    styles: std.ArrayListUnmanaged(StyleRef) = .empty,
    scripts: std.ArrayListUnmanaged(ScriptRef) = .empty,
    images: std.ArrayListUnmanaged(ImageRef) = .empty,
    links: std.ArrayListUnmanaged(LinkRef) = .empty,
    forms: std.ArrayListUnmanaged(FormInfo) = .empty,
    a11y: std.ArrayListUnmanaged(A11yNode) = .empty,

    fn walk(self: *Extractor, id: tree.NodeId, a11y_depth: u32) !void {
        if (id == tree.none) return;
        const node = self.doc.get(id);
        if (node.kind == .document_fragment) return;
        if (node.kind == .element and node.namespace == .html and std.mem.eql(u8, node.tag, "template")) {
            return;
        }

        var next_a11y_depth = a11y_depth;

        if (node.kind == .element and node.namespace == .html) {
            const tag = node.tag;

            if (std.mem.eql(u8, tag, "base") and self.base_href == null) {
                if (self.doc.getAttr(id, "href")) |h| {
                    self.base_href = try self.alloc.dupe(u8, trimAscii(h));
                }
            } else if (std.mem.eql(u8, tag, "title") and self.title == null) {
                const t = try self.doc.textContent(id, self.alloc);
                self.title = trimAscii(t);
            } else if (std.mem.eql(u8, tag, "meta")) {
                if (self.charset == null) {
                    if (self.doc.getAttr(id, "charset")) |cs| {
                        self.charset = try self.alloc.dupe(u8, trimAscii(cs));
                    } else if (self.doc.getAttr(id, "http-equiv")) |he| {
                        if (std.ascii.eqlIgnoreCase(trimAscii(he), "content-type")) {
                            if (self.doc.getAttr(id, "content")) |ct| {
                                self.charset = try self.alloc.dupe(u8, trimAscii(ct));
                            }
                        }
                    }
                }
                if (self.doc.getAttr(id, "name")) |nm| {
                    const name_t = trimAscii(nm);
                    if (std.ascii.eqlIgnoreCase(name_t, "viewport") and self.viewport == null) {
                        if (self.doc.getAttr(id, "content")) |c| {
                            self.viewport = try self.alloc.dupe(u8, trimAscii(c));
                        }
                    } else if (std.ascii.eqlIgnoreCase(name_t, "description") and self.description == null) {
                        if (self.doc.getAttr(id, "content")) |c| {
                            self.description = try self.alloc.dupe(u8, trimAscii(c));
                        }
                    }
                }
            } else if (std.mem.eql(u8, tag, "style")) {
                const css = try self.collectRawText(id);
                try self.styles.append(self.alloc, .{
                    .kind = .inline_style,
                    .value = css,
                    .media = if (self.doc.getAttr(id, "media")) |m| try self.alloc.dupe(u8, m) else null,
                });
            } else if (std.mem.eql(u8, tag, "link")) {
                if (self.doc.getAttr(id, "rel")) |rel| {
                    if (containsTokenIgnoreCase(rel, "stylesheet")) {
                        if (self.doc.getAttr(id, "href")) |href| {
                            try self.styles.append(self.alloc, .{
                                .kind = .external_stylesheet,
                                .value = try self.alloc.dupe(u8, trimAscii(href)),
                                .media = if (self.doc.getAttr(id, "media")) |m| try self.alloc.dupe(u8, m) else null,
                            });
                        }
                    }
                }
            } else if (std.mem.eql(u8, tag, "script")) {
                const src = if (self.doc.getAttr(id, "src")) |s| try self.alloc.dupe(u8, trimAscii(s)) else null;
                const code = if (src == null) try self.collectRawText(id) else null;
                const stype = if (self.doc.getAttr(id, "type")) |t| try self.alloc.dupe(u8, trimAscii(t)) else null;
                try self.scripts.append(self.alloc, .{
                    .src = src,
                    .inline_code = code,
                    .script_type = stype,
                    .is_defer = self.doc.hasAttr(id, "defer"),
                    .is_async = self.doc.hasAttr(id, "async"),
                });
            } else if (std.mem.eql(u8, tag, "img")) {
                if (self.doc.getAttr(id, "src")) |src| {
                    try self.images.append(self.alloc, .{
                        .src = try self.alloc.dupe(u8, trimAscii(src)),
                        .alt = if (self.doc.getAttr(id, "alt")) |a| try self.alloc.dupe(u8, a) else "",
                        .width = if (self.doc.getAttr(id, "width")) |w| try self.alloc.dupe(u8, trimAscii(w)) else null,
                        .height = if (self.doc.getAttr(id, "height")) |h| try self.alloc.dupe(u8, trimAscii(h)) else null,
                    });
                }
            } else if (std.mem.eql(u8, tag, "a")) {
                if (self.doc.getAttr(id, "href")) |href| {
                    const text = try self.doc.textContent(id, self.alloc);
                    try self.links.append(self.alloc, .{
                        .href = try self.alloc.dupe(u8, trimAscii(href)),
                        .text = trimAscii(text),
                        .rel = if (self.doc.getAttr(id, "rel")) |r| try self.alloc.dupe(u8, trimAscii(r)) else null,
                    });
                }
            } else if (std.mem.eql(u8, tag, "form")) {
                var controls: std.ArrayListUnmanaged(FormControl) = .empty;
                try self.collectFormControls(id, &controls, false);
                const raw_method = self.doc.getAttr(id, "method") orelse "get";
                const method = try self.alloc.alloc(u8, raw_method.len);
                for (raw_method, 0..) |c, i| method[i] = std.ascii.toLower(c);
                try self.forms.append(self.alloc, .{
                    .action = if (self.doc.getAttr(id, "action")) |a| try self.alloc.dupe(u8, trimAscii(a)) else null,
                    .method = method,
                    .enctype = if (self.doc.getAttr(id, "enctype")) |e| try self.alloc.dupe(u8, trimAscii(e)) else null,
                    .controls = try controls.toOwnedSlice(self.alloc),
                });
            }

            if (a11yRoleForElement(self.doc, id)) |role| {
                const name = try self.computeAccessibleName(id);
                const href = if (self.doc.getAttr(id, "href")) |h| try self.alloc.dupe(u8, trimAscii(h)) else null;
                const val = if (std.mem.eql(u8, tag, "textarea"))
                    try self.collectRawText(id)
                else if (self.doc.getAttr(id, "value")) |v|
                    try self.alloc.dupe(u8, v)
                else
                    null;

                try self.a11y.append(self.alloc, .{
                    .role = try self.alloc.dupe(u8, role),
                    .name = name,
                    .node_id = id,
                    .depth = a11y_depth,
                    .href = href,
                    .disabled = self.doc.hasAttr(id, "disabled"),
                    .checked = self.doc.hasAttr(id, "checked"),
                    .value = val,
                });
                next_a11y_depth = a11y_depth + 1;
            }
        }

        var child = node.first_child;
        while (child != tree.none) {
            try self.walk(child, next_a11y_depth);
            child = self.doc.get(child).next_sibling;
        }
    }

    fn collectRawText(self: *Extractor, id: tree.NodeId) ![]const u8 {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        var child = self.doc.get(id).first_child;
        while (child != tree.none) {
            const cn = self.doc.get(child);
            if (cn.kind == .text) {
                try out.appendSlice(self.alloc, cn.text);
            }
            child = cn.next_sibling;
        }
        return try out.toOwnedSlice(self.alloc);
    }

    fn computeAccessibleName(self: *Extractor, id: tree.NodeId) ![]const u8 {
        if (self.doc.getAttr(id, "aria-label")) |lbl| {
            const t = trimAscii(lbl);
            if (t.len > 0) return try self.alloc.dupe(u8, t);
        }
        const tag = self.doc.get(id).tag;
        if (std.mem.eql(u8, tag, "img")) {
            if (self.doc.getAttr(id, "alt")) |alt| {
                return try self.alloc.dupe(u8, trimAscii(alt));
            }
            return "";
        }
        if (std.mem.eql(u8, tag, "input")) {
            if (self.doc.getAttr(id, "placeholder")) |ph| {
                return try self.alloc.dupe(u8, trimAscii(ph));
            }
            if (self.doc.getAttr(id, "value")) |v| {
                return try self.alloc.dupe(u8, trimAscii(v));
            }
            if (self.doc.getAttr(id, "name")) |nm| {
                return try self.alloc.dupe(u8, trimAscii(nm));
            }
            return "";
        }
        if (std.mem.eql(u8, tag, "a") or std.mem.eql(u8, tag, "button") or
            (tag.len == 2 and tag[0] == 'h' and tag[1] >= '1' and tag[1] <= '6') or
            std.mem.eql(u8, tag, "li") or std.mem.eql(u8, tag, "th") or std.mem.eql(u8, tag, "td"))
        {
            const text = try self.doc.textContent(id, self.alloc);
            return trimAscii(text);
        }
        if (self.doc.getAttr(id, "title")) |t| {
            return try self.alloc.dupe(u8, trimAscii(t));
        }
        return "";
    }

    fn collectFormControls(
        self: *Extractor,
        id: tree.NodeId,
        controls: *std.ArrayListUnmanaged(FormControl),
        inside_select: bool,
    ) !void {
        const parent = self.doc.get(id);
        var child = parent.first_child;
        while (child != tree.none) {
            const cn = self.doc.get(child);
            if (cn.kind == .element and cn.namespace == .html) {
                const tag = cn.tag;
                const picker = std.mem.eql(u8, tag, "button") and std.mem.eql(u8, parent.tag, "select") and
                    !isButtonType(self.doc.getAttr(child, "type") orelse "");
                if (picker or std.mem.eql(u8, tag, "template") or (inside_select and std.mem.eql(u8, tag, "selectedcontent"))) {
                    // Skip the select's own button, inert contents and copies of controls from options.
                } else if (std.mem.eql(u8, tag, "input") or
                    std.mem.eql(u8, tag, "button") or
                    std.mem.eql(u8, tag, "select") or
                    std.mem.eql(u8, tag, "textarea"))
                {
                    var opts: std.ArrayListUnmanaged([]const u8) = .empty;
                    if (std.mem.eql(u8, tag, "select")) {
                        try self.collectSelectOptions(child, &opts);
                    }
                    const val = if (std.mem.eql(u8, tag, "textarea"))
                        try self.collectRawText(child)
                    else if (self.doc.getAttr(child, "value")) |v|
                        try self.alloc.dupe(u8, v)
                    else
                        null;

                    try controls.append(self.alloc, .{
                        .tag = try self.alloc.dupe(u8, tag),
                        .control_type = if (self.doc.getAttr(child, "type")) |t| try self.alloc.dupe(u8, trimAscii(t)) else null,
                        .name = if (self.doc.getAttr(child, "name")) |n| try self.alloc.dupe(u8, n) else null,
                        .value = val,
                        .placeholder = if (self.doc.getAttr(child, "placeholder")) |p| try self.alloc.dupe(u8, p) else null,
                        .checked = self.doc.hasAttr(child, "checked"),
                        .disabled = self.doc.hasAttr(child, "disabled"),
                        .required = self.doc.hasAttr(child, "required"),
                        .options = try opts.toOwnedSlice(self.alloc),
                    });
                    if (std.mem.eql(u8, tag, "select")) try self.collectFormControls(child, controls, true);
                } else {
                    try self.collectFormControls(child, controls, inside_select);
                }
            }
            child = cn.next_sibling;
        }
    }

    fn collectSelectOptions(
        self: *Extractor,
        select: tree.NodeId,
        opts: *std.ArrayListUnmanaged([]const u8),
    ) !void {
        var options: tree.SelectOptions = .{ .select = select };
        while (options.next(self.doc)) |child| {
            const txt = if (self.doc.getAttr(child, "value")) |v|
                try self.alloc.dupe(u8, v)
            else
                trimAscii(try self.doc.textContent(child, self.alloc));
            try opts.append(self.alloc, txt);
        }
    }
};

/// Extract metadata, resources, forms, and semantic/a11y tree from a parsed `Document`.
pub fn extract(allocator: std.mem.Allocator, doc: *const tree.Document) !PageInfo {
    var info = PageInfo{
        .arena = std.heap.ArenaAllocator.init(allocator),
    };
    errdefer info.deinit();

    var ex = Extractor{
        .doc = doc,
        .alloc = info.arena.allocator(),
    };
    try ex.walk(doc.root, 0);

    info.base_href = ex.base_href;
    info.title = ex.title;
    info.charset = ex.charset;
    info.viewport = ex.viewport;
    info.description = ex.description;
    info.styles = try ex.styles.toOwnedSlice(ex.alloc);
    info.scripts = try ex.scripts.toOwnedSlice(ex.alloc);
    info.images = try ex.images.toOwnedSlice(ex.alloc);
    info.links = try ex.links.toOwnedSlice(ex.alloc);
    info.forms = try ex.forms.toOwnedSlice(ex.alloc);
    info.a11y = try ex.a11y.toOwnedSlice(ex.alloc);
    return info;
}
