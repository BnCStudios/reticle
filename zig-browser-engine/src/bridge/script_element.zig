//! The properties of `<script>` elements. Most show an attribute.

const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const members_mod = @import("members.zig");

const Bridge = bridge_mod.Bridge;
const Call = members_mod.Call;
const JsObject = js_mod.value.JsObject;
const Value = js_mod.Value;
const accessor = members_mod.accessor;
const boolean = members_mod.boolean;

pub const members: []const members_mod.Member = &.{
    accessor("src", source, Text("src").set),
    shown("type", "type"),
    accessor("noModule", Flag("nomodule").get, Flag("nomodule").set),
    shown("charset", "charset"),
    accessor("async", isAsync, setAsync),
    accessor("defer", Flag("defer").get, Flag("defer").set),
    accessor("crossOrigin", crossOrigin, setCrossOrigin),
    accessor("text", text, setText),
    accessor("referrerPolicy", referrerPolicy, Text("referrerpolicy").set),
    shown("event", "event"),
    shown("htmlFor", "for"),
    shown("integrity", "integrity"),
};

/// What HTML, SVG and MathML elements have alike.
pub const with_nonce: []const members_mod.Member = &.{accessor("nonce", nonce, setNonce)};

fn shown(comptime property: []const u8, comptime attribute: []const u8) members_mod.Member {
    return accessor(property, Text(attribute).get, Text(attribute).set);
}

fn Text(comptime attribute: []const u8) type {
    return struct {
        fn get(it: *Call) !Value {
            return try it.string(it.dom().getAttribute(it.id, attribute) orelse "");
        }

        fn set(it: *Call) !Value {
            try it.dom().setAttribute(it.id, attribute, try it.text(0));
            return .undefined;
        }
    };
}

fn Flag(comptime attribute: []const u8) type {
    return struct {
        fn get(it: *Call) !Value {
            return boolean(it.dom().hasAttribute(it.id, attribute));
        }

        fn set(it: *Call) !Value {
            if (it.arg(0).isTruthy()) {
                try it.dom().setAttribute(it.id, attribute, "");
            } else {
                _ = it.dom().removeAttribute(it.id, attribute);
            }
            return .undefined;
        }
    };
}

fn source(it: *Call) !Value {
    const raw = it.dom().getAttribute(it.id, "src") orelse return try it.shared("");
    const resolve = it.bridge.host.resolve_url orelse return try it.string(raw);
    const url = try resolve(it.bridge.host.ctx, raw) orelse return try it.string(raw);
    defer it.bridge.allocator.free(url);
    return try it.string(url);
}

/// HTML, "force async": what script makes is async until it is told otherwise.
fn isAsync(it: *Call) !Value {
    return boolean(!it.node().script.is_ordered or it.dom().hasAttribute(it.id, "async"));
}

fn setAsync(it: *Call) !Value {
    it.dom().getMut(it.id).?.script.is_ordered = true;
    return Flag("async").set(it);
}

fn crossOrigin(it: *Call) !Value {
    const given = it.dom().getAttribute(it.id, "crossorigin") orelse return .null_val;
    return try it.shared(if (std.ascii.eqlIgnoreCase(given, "use-credentials")) "use-credentials" else "anonymous");
}

fn setCrossOrigin(it: *Call) !Value {
    if (!it.arg(0).isNullish()) return Text("crossorigin").set(it);
    _ = it.dom().removeAttribute(it.id, "crossorigin");
    return .undefined;
}

fn referrerPolicy(it: *Call) !Value {
    const given = it.dom().getAttribute(it.id, "referrerpolicy") orelse "";
    for ([_][]const u8{
        "no-referrer",   "no-referrer-when-downgrade", "same-origin",                     "origin",
        "strict-origin", "origin-when-cross-origin",   "strict-origin-when-cross-origin", "unsafe-url",
    }) |known| if (std.ascii.eqlIgnoreCase(given, known)) return try it.shared(known);
    return try it.shared("");
}

fn nonce(it: *Call) !Value {
    return try it.string(it.dom().getNonce(it.id) orelse "");
}

fn setNonce(it: *Call) !Value {
    try it.dom().setNonce(it.id, try it.text(0));
    return .undefined;
}

fn text(it: *Call) !Value {
    const own = try it.dom().getChildText(it.bridge.allocator, it.id);
    defer it.bridge.allocator.free(own);
    return try it.string(own);
}

fn setText(it: *Call) !Value {
    try it.dom().setTextContent(it.id, try it.text(0));
    return .undefined;
}

/// `HTMLScriptElement.supports`.
pub fn addStatics(self: *Bridge, statics: *JsObject) !void {
    const vm = &self.js.inner;
    try statics.set(vm.heap.alloc(), "supports", .{ .native_fn = try vm.heap.newBuiltin("supports", supports, self, 1) });
}

fn supports(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm: *js_mod.vm.Vm = @ptrCast(@alignCast(vm_ptr));
    if (args.len == 0) return vm.throwJsError("TypeError", "Failed to execute 'supports' on 'HTMLScriptElement': 1 argument required, but only 0 present.");
    const kind = (try vm.valueToString(args[0])).bytes;
    return boolean(std.mem.eql(u8, kind, "classic") or std.mem.eql(u8, kind, "module"));
}
