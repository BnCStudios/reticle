const std = @import("std");
const tokenizer = @import("tokenizer.zig");
const document = @import("document.zig");
const elements = @import("elements.zig");
const tree_builder = @import("tree_builder.zig");

const none = document.none;
const Error = document.Error;
const isVoidElement = elements.isVoidElement;
const isFormattingTag = elements.isFormattingTag;
const isHeadingTag = elements.isHeadingTag;
const isTableSection = elements.isTableSection;
const isSpecialElement = elements.isSpecialElement;
const isWhitespaceOnly = elements.isWhitespaceOnly;
const StepResult = tree_builder.StepResult;
const Builder = tree_builder.Builder;

pub fn modeInBody(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .text => |raw| {
            const data = try self.withoutNulls(raw);
            if (data.len == 0) return .done;
            try self.reconstructActiveFormattingElements();
            try self.insertTextAt(self.appropriateInsertionLocation(null), data);
            if (!isWhitespaceOnly(data)) self.frameset_ok = false;
            return .done;
        },
        .comment, .processing_instruction => {
            try self.insertMiscAt(self.appropriateInsertionLocation(null), tok);
            return .done;
        },
        .doctype => return .done,
        .eof => {
            if (self.template_modes.items.len > 0) {
                return try self.modeInTemplate(tok, lex);
            }
            return .done;
        },
        .start_tag => |st| {
            const tag = st.name;

            if (std.mem.eql(u8, tag, "html")) {
                if (self.findOpenHtmlIndex("template") == null and self.doc.html_id != none) {
                    try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                }
                return .done;
            }
            if (std.mem.eql(u8, tag, "base") or std.mem.eql(u8, tag, "basefont") or
                std.mem.eql(u8, tag, "bgsound") or std.mem.eql(u8, tag, "link") or
                std.mem.eql(u8, tag, "meta") or std.mem.eql(u8, tag, "noframes") or
                std.mem.eql(u8, tag, "script") or std.mem.eql(u8, tag, "style") or
                std.mem.eql(u8, tag, "template") or std.mem.eql(u8, tag, "title"))
            {
                return try self.modeInHead(tok, lex);
            }
            if (std.mem.eql(u8, tag, "body")) {
                if (self.findOpenHtmlIndex("template") == null and self.doc.body_id != none) {
                    self.frameset_ok = false;
                    try self.mergeMissingAttrs(self.doc.body_id, st.attrs);
                }
                return .done;
            }
            if (std.mem.eql(u8, tag, "frameset")) {
                // Only an implied body can still give way to a frameset. The
                // second stack entry need not be a body in a fragment.
                if (!self.frameset_ok or self.stack.items.len < 2) return .done;
                const body = self.stack.items[1];
                if (!self.doc.isElementInNs(body, .html, "body")) return .done;
                if (self.doc.get(body).parent != none) self.doc.detachNode(body);
                self.stack.items.len = 1;
                return try self.modeAfterHead(tok, lex);
            }

            if (std.mem.eql(u8, tag, "address") or std.mem.eql(u8, tag, "article") or
                std.mem.eql(u8, tag, "aside") or std.mem.eql(u8, tag, "blockquote") or
                std.mem.eql(u8, tag, "center") or std.mem.eql(u8, tag, "details") or
                std.mem.eql(u8, tag, "dialog") or std.mem.eql(u8, tag, "dir") or
                std.mem.eql(u8, tag, "div") or std.mem.eql(u8, tag, "dl") or
                std.mem.eql(u8, tag, "fieldset") or std.mem.eql(u8, tag, "figcaption") or
                std.mem.eql(u8, tag, "figure") or std.mem.eql(u8, tag, "footer") or
                std.mem.eql(u8, tag, "header") or std.mem.eql(u8, tag, "hgroup") or
                std.mem.eql(u8, tag, "main") or std.mem.eql(u8, tag, "menu") or
                std.mem.eql(u8, tag, "nav") or std.mem.eql(u8, tag, "ol") or
                std.mem.eql(u8, tag, "p") or std.mem.eql(u8, tag, "search") or
                std.mem.eql(u8, tag, "section") or std.mem.eql(u8, tag, "summary") or
                std.mem.eql(u8, tag, "ul"))
            {
                if (self.hasInScope("p", .button)) self.closePElement();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                return .done;
            }

            if (isHeadingTag(tag)) {
                if (self.hasInScope("p", .button)) self.closePElement();
                const cur = self.doc.get(self.current());
                if (cur.kind == .element and cur.namespace == .html and isHeadingTag(cur.tag)) {
                    _ = self.popStack();
                }
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                return .done;
            }

            if (std.mem.eql(u8, tag, "pre") or std.mem.eql(u8, tag, "listing")) {
                if (self.hasInScope("p", .button)) self.closePElement();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                self.skip_line_feed = true;
                self.frameset_ok = false;
                return .done;
            }

            if (std.mem.eql(u8, tag, "form")) {
                const has_template = self.findOpenHtmlIndex("template") != null;
                if (self.form_id != none and !has_template) return .done;
                if (self.hasInScope("p", .button)) self.closePElement();
                const id = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                if (!has_template) self.form_id = id;
                return .done;
            }

            if (std.mem.eql(u8, tag, "li")) {
                self.frameset_ok = false;
                var idx = self.stack.items.len;
                while (idx > 0) {
                    idx -= 1;
                    const node = self.doc.get(self.stack.items[idx]);
                    if (node.namespace == .html and std.mem.eql(u8, node.tag, "li")) {
                        self.generateImpliedEndTags("li");
                        self.popUntilHtml("li");
                        break;
                    }
                    if (isSpecialElement(node) and
                        !(node.namespace == .html and (std.mem.eql(u8, node.tag, "address") or
                            std.mem.eql(u8, node.tag, "div") or
                            std.mem.eql(u8, node.tag, "p"))))
                    {
                        break;
                    }
                }
                if (self.hasInScope("p", .button)) self.closePElement();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                return .done;
            }

            if (std.mem.eql(u8, tag, "dd") or std.mem.eql(u8, tag, "dt")) {
                self.frameset_ok = false;
                var idx = self.stack.items.len;
                while (idx > 0) {
                    idx -= 1;
                    const node = self.doc.get(self.stack.items[idx]);
                    if (node.namespace == .html and (std.mem.eql(u8, node.tag, "dd") or std.mem.eql(u8, node.tag, "dt"))) {
                        self.generateImpliedEndTags(node.tag);
                        self.popUntilHtml(node.tag);
                        break;
                    }
                    if (isSpecialElement(node) and
                        !(node.namespace == .html and (std.mem.eql(u8, node.tag, "address") or
                            std.mem.eql(u8, node.tag, "div") or
                            std.mem.eql(u8, node.tag, "p"))))
                    {
                        break;
                    }
                }
                if (self.hasInScope("p", .button)) self.closePElement();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                return .done;
            }

            if (std.mem.eql(u8, tag, "button")) {
                if (self.hasInScope("button", .default)) {
                    self.generateImpliedEndTags(null);
                    self.popUntilHtml("button");
                }
                try self.reconstructActiveFormattingElements();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                self.frameset_ok = false;
                return .done;
            }

            if (std.mem.eql(u8, tag, "a")) {
                if (self.findActiveFormattingTag("a")) |a_idx| {
                    const old_a = self.active_formatting.items[a_idx].element.node_id;
                    try self.runAdoptionAgency("a");
                    if (self.findActiveFormattingNode(old_a)) |rem_idx| {
                        _ = self.active_formatting.orderedRemove(rem_idx);
                    }
                    if (self.stackIndexOf(old_a)) |s_idx| {
                        _ = self.stack.orderedRemove(s_idx);
                    }
                }
                try self.reconstructActiveFormattingElements();
                const id = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                try self.pushActiveFormattingElement(id, tag, st.attrs);
                return .done;
            }

            if (std.mem.eql(u8, tag, "nobr")) {
                try self.reconstructActiveFormattingElements();
                if (self.hasInScope("nobr", .default)) {
                    try self.runAdoptionAgency("nobr");
                    try self.reconstructActiveFormattingElements();
                }
                const id = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                try self.pushActiveFormattingElement(id, tag, st.attrs);
                return .done;
            }

            if (isFormattingTag(tag)) {
                try self.reconstructActiveFormattingElements();
                const id = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                try self.pushActiveFormattingElement(id, tag, st.attrs);
                return .done;
            }

            if (std.mem.eql(u8, tag, "applet") or std.mem.eql(u8, tag, "marquee") or std.mem.eql(u8, tag, "object")) {
                try self.reconstructActiveFormattingElements();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                try self.pushActiveFormattingMarker();
                self.frameset_ok = false;
                return .done;
            }

            if (std.mem.eql(u8, tag, "table")) {
                if (self.doc.mode != .quirks and self.hasInScope("p", .button)) self.closePElement();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                self.frameset_ok = false;
                self.mode = .in_table;
                return .done;
            }

            if (std.mem.eql(u8, tag, "area") or std.mem.eql(u8, tag, "br") or
                std.mem.eql(u8, tag, "embed") or std.mem.eql(u8, tag, "img") or
                std.mem.eql(u8, tag, "keygen") or std.mem.eql(u8, tag, "wbr"))
            {
                try self.reconstructActiveFormattingElements();
                _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                self.frameset_ok = false;
                return .done;
            }

            if (std.mem.eql(u8, tag, "input")) {
                try self.reconstructActiveFormattingElements();
                const id = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                const is_hidden = if (self.doc.getAttr(id, "type")) |t| std.ascii.eqlIgnoreCase(t, "hidden") else false;
                if (!is_hidden) self.frameset_ok = false;
                return .done;
            }

            if (std.mem.eql(u8, tag, "param") or std.mem.eql(u8, tag, "source") or std.mem.eql(u8, tag, "track")) {
                _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                return .done;
            }

            if (std.mem.eql(u8, tag, "hr")) {
                if (self.hasInScope("p", .button)) self.closePElement();
                _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                self.frameset_ok = false;
                return .done;
            }

            if (std.mem.eql(u8, tag, "textarea")) {
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                if (lex) |l| l.setContentMode(.rcdata, tag);
                self.skip_line_feed = true;
                self.original_mode = self.mode;
                self.frameset_ok = false;
                self.mode = .text;
                return .done;
            }

            if (std.mem.eql(u8, tag, "plaintext")) {
                if (self.hasInScope("p", .button)) self.closePElement();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                if (lex) |l| l.setContentMode(.plaintext, tag);
                self.frameset_ok = false;
                return .done;
            }

            if (std.mem.eql(u8, tag, "xmp") or std.mem.eql(u8, tag, "iframe") or
                std.mem.eql(u8, tag, "noembed") or (self.limits.scripting and std.mem.eql(u8, tag, "noscript")))
            {
                if (std.mem.eql(u8, tag, "xmp")) {
                    if (self.hasInScope("p", .button)) self.closePElement();
                    try self.reconstructActiveFormattingElements();
                    self.frameset_ok = false;
                } else if (std.mem.eql(u8, tag, "iframe")) {
                    self.frameset_ok = false;
                }
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                if (lex) |l| {
                    if (tokenizer.isRawtextTag(tag)) l.setContentMode(.rawtext, tag);
                }
                self.original_mode = self.mode;
                self.mode = .text;
                return .done;
            }

            if (std.mem.eql(u8, tag, "select")) {
                try self.reconstructActiveFormattingElements();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                self.frameset_ok = false;
                if (self.mode == .in_table or self.mode == .in_caption or
                    self.mode == .in_table_body or self.mode == .in_row or self.mode == .in_cell)
                {
                    self.mode = .in_select_in_table;
                } else {
                    self.mode = .in_select;
                }
                return .done;
            }

            if (std.mem.eql(u8, tag, "optgroup") or std.mem.eql(u8, tag, "option")) {
                if (self.currentIsHtml("option")) _ = self.popStack();
                try self.reconstructActiveFormattingElements();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                return .done;
            }

            if (std.mem.eql(u8, tag, "rb") or std.mem.eql(u8, tag, "rtc")) {
                if (self.hasInScope("ruby", .default)) self.generateImpliedEndTags(null);
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                return .done;
            }

            if (std.mem.eql(u8, tag, "rp") or std.mem.eql(u8, tag, "rt")) {
                if (self.hasInScope("ruby", .default)) self.generateImpliedEndTags("rtc");
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                return .done;
            }

            if (std.mem.eql(u8, tag, "math")) {
                try self.reconstructActiveFormattingElements();
                const adj_attrs = try self.adjustForeignAttrs(.mathml, st.attrs);
                const loc = self.appropriateInsertionLocation(null);
                const id = try self.createNode(.{
                    .kind = .element,
                    .namespace = .mathml,
                    .tag = tag,
                    .attrs = adj_attrs,
                    .self_closing = st.self_closing,
                });
                self.insertNodeAt(loc, id);
                if (!st.self_closing) try self.pushStack(id);
                return .done;
            }

            if (std.mem.eql(u8, tag, "svg")) {
                try self.reconstructActiveFormattingElements();
                const adj_attrs = try self.adjustForeignAttrs(.svg, st.attrs);
                const loc = self.appropriateInsertionLocation(null);
                const id = try self.createNode(.{
                    .kind = .element,
                    .namespace = .svg,
                    .tag = tag,
                    .attrs = adj_attrs,
                    .self_closing = st.self_closing,
                });
                self.insertNodeAt(loc, id);
                if (!st.self_closing) try self.pushStack(id);
                return .done;
            }

            if (std.mem.eql(u8, tag, "caption") or std.mem.eql(u8, tag, "col") or
                std.mem.eql(u8, tag, "colgroup") or std.mem.eql(u8, tag, "frame") or
                std.mem.eql(u8, tag, "head") or isTableSection(tag) or
                std.mem.eql(u8, tag, "td") or std.mem.eql(u8, tag, "th") or
                std.mem.eql(u8, tag, "tr"))
            {
                return .done;
            }

            try self.reconstructActiveFormattingElements();
            if (isVoidElement(tag)) {
                _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
            } else {
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
            }
            return .done;
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "template")) {
                return try self.modeInHead(tok, lex);
            }
            if (std.mem.eql(u8, name, "body")) {
                if (!self.hasInScope("body", .default)) return .done;
                self.mode = .after_body;
                return .done;
            }
            if (std.mem.eql(u8, name, "html")) {
                if (!self.hasInScope("body", .default)) return .done;
                self.mode = .after_body;
                return .reprocess;
            }
            if (std.mem.eql(u8, name, "address") or std.mem.eql(u8, name, "article") or
                std.mem.eql(u8, name, "aside") or std.mem.eql(u8, name, "blockquote") or
                std.mem.eql(u8, name, "button") or std.mem.eql(u8, name, "center") or
                std.mem.eql(u8, name, "details") or std.mem.eql(u8, name, "dialog") or
                std.mem.eql(u8, name, "dir") or std.mem.eql(u8, name, "div") or
                std.mem.eql(u8, name, "dl") or std.mem.eql(u8, name, "fieldset") or
                std.mem.eql(u8, name, "figcaption") or std.mem.eql(u8, name, "figure") or
                std.mem.eql(u8, name, "footer") or std.mem.eql(u8, name, "header") or
                std.mem.eql(u8, name, "hgroup") or std.mem.eql(u8, name, "listing") or
                std.mem.eql(u8, name, "main") or std.mem.eql(u8, name, "menu") or
                std.mem.eql(u8, name, "nav") or std.mem.eql(u8, name, "ol") or
                std.mem.eql(u8, name, "pre") or std.mem.eql(u8, name, "search") or
                std.mem.eql(u8, name, "section") or std.mem.eql(u8, name, "summary") or
                std.mem.eql(u8, name, "ul"))
            {
                if (!self.hasInScope(name, .default)) return .done;
                self.generateImpliedEndTags(null);
                self.popUntilHtml(name);
                return .done;
            }
            if (std.mem.eql(u8, name, "form")) {
                const has_template = self.findOpenHtmlIndex("template") != null;
                if (!has_template) {
                    const node_id = self.form_id;
                    self.form_id = none;
                    if (node_id == none or !self.hasNodeInDefaultScope(node_id)) return .done;
                    self.generateImpliedEndTags(null);
                    if (self.stackIndexOf(node_id)) |idx| _ = self.stack.orderedRemove(idx);
                } else {
                    if (!self.hasInScope("form", .default)) return .done;
                    self.generateImpliedEndTags(null);
                    self.popUntilHtml("form");
                }
                return .done;
            }
            if (std.mem.eql(u8, name, "p")) {
                if (!self.hasInScope("p", .button)) {
                    _ = try self.insertImplicitHtml("p");
                }
                self.closePElement();
                return .done;
            }
            if (std.mem.eql(u8, name, "li")) {
                if (!self.hasInScope("li", .list_item)) return .done;
                self.generateImpliedEndTags("li");
                self.popUntilHtml("li");
                return .done;
            }
            if (std.mem.eql(u8, name, "dd") or std.mem.eql(u8, name, "dt")) {
                if (!self.hasInScope(name, .default)) return .done;
                self.generateImpliedEndTags(name);
                self.popUntilHtml(name);
                return .done;
            }
            if (isHeadingTag(name)) {
                if (!self.hasHeadingInScope()) return .done;
                self.generateImpliedEndTags(null);
                while (self.stack.items.len > 0) {
                    const popped = self.stack.pop().?;
                    const pn = self.doc.get(popped);
                    if (pn.namespace == .html and isHeadingTag(pn.tag)) break;
                }
                return .done;
            }
            if (isFormattingTag(name)) {
                try self.runAdoptionAgency(name);
                return .done;
            }
            if (std.mem.eql(u8, name, "applet") or std.mem.eql(u8, name, "marquee") or std.mem.eql(u8, name, "object")) {
                if (!self.hasInScope(name, .default)) return .done;
                self.generateImpliedEndTags(null);
                self.popUntilHtml(name);
                self.clearActiveFormattingToLastMarker();
                return .done;
            }
            if (std.mem.eql(u8, name, "br")) {
                try self.reconstructActiveFormattingElements();
                const br_tag = try self.arenaAlloc().dupe(u8, "br");
                _ = try self.insertHtmlVoidElement(br_tag, &.{}, false);
                self.frameset_ok = false;
                return .done;
            }
            self.anyOtherEndTagInBody(name);
            return .done;
        },
    }
}
