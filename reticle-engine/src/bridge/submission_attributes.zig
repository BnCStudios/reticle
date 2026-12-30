//! Where and how a form is sent, as `<form>` and its buttons show it: HTML, "attributes for form
//! submission".

const documents = @import("documents.zig");
const members = @import("members.zig");
const reflection = @import("reflection.zig");
const Value = @import("js").Value;

const Call = members.Call;
const accessor = members.accessor;
const flag = reflection.flag;
const oneOf = reflection.oneOf;
const shown = reflection.shown;
const wordOf = reflection.wordOf;

const url_encoded = "application/x-www-form-urlencoded";
const encodings: []const []const u8 = &.{ url_encoded, "multipart/form-data", "text/plain" };
const methods: []const []const u8 = &.{ "get", "post", "dialog" };

pub const form: []const members.Member = &.{
    shown("acceptCharset", "accept-charset"),
    accessor("action", Destination("action").get, reflection.Text("action").set),
    oneOf("autocomplete", "autocomplete", &.{ "on", "off" }, "on"),
    oneOf("enctype", "enctype", encodings, url_encoded),
    oneOf("encoding", "enctype", encodings, url_encoded),
    oneOf("method", "method", methods, "get"),
    flag("noValidate", "novalidate"),
    shown("target", "target"),
};

/// What a button says goes before what the form says, so nothing is not the same as the usual.
pub const button: []const members.Member = &.{
    accessor("formAction", Destination("formaction").get, reflection.Text("formaction").set),
    wordOf("formEnctype", "formenctype", encodings, "", url_encoded),
    wordOf("formMethod", "formmethod", methods, "", "get"),
    flag("formNoValidate", "formnovalidate"),
    shown("formTarget", "formtarget"),
    members.getter("willValidate", willValidate),
};

fn willValidate(it: *Call) !Value {
    return members.boolean(@import("../validation.zig").willValidate(it.dom(), it.id));
}

/// Without an address it is that of the document.
fn Destination(comptime attribute: []const u8) type {
    return struct {
        fn get(it: *Call) !Value {
            const raw = it.dom().getAttribute(it.id, attribute) orelse "";
            if (raw.len == 0) return try it.string(documents.urlOf(it.bridge, it.dom().documentOf(it.id)));
            const url = try documents.resolveAt(it.bridge, it.id, raw) orelse return try it.string(raw);
            defer it.bridge.allocator.free(url);
            return try it.string(url);
        }
    };
}
