//! What script has of a window whose document is of another origin: HTML, "cross-origin objects".
//!
//! It never has the window itself but a view of it, an object without properties of its own that finds the
//! few that are allowed when script asks for them. A view shows the window with its number, so what a check
//! forgets leads to the view and not into the document. The functions that a view gives belong to the
//! window that asks, and with them all that they return and throw.
//!
//! The element of a frame and all of the origin of its document have one view, which is `Frame.object` and
//! turns into the window itself when the frame shows a document of their origin. All others have another
//! one, `Frame.view`, or `Shared.page_view` for the window of the page, which always stays a view.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const documents = @import("documents.zig");
const dom_exception = @import("dom_exception.zig");
const frames = @import("frames.zig");
const host_fn_mod = @import("host_fn.zig");
const members = @import("members.zig");
const messages = @import("messages.zig");
const popups = @import("../engine/popups.zig");
const shared = @import("shared.zig");

const Bridge = @import("../bridge.zig").Bridge;
const JsObject = js_mod.value.JsObject;
const Names = js_mod.internal.Names;
const NodeId = dom_runtime_mod.NodeId;
const Property = js_mod.value.Property;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const Error = js_mod.Error;

const View = js_mod.internal.Slot(struct {
    /// The number of the window, or `none`.
    window: NodeId,
    /// Of a window of another page, or 0.
    popup: u64 = 0,
    location: ?*JsObject = null,

    pub const names: Names = .{ .get = get, .list = list, .change = .{ .set = set, .delete = delete } };
}, "Window");

/// The `location` of a view.
const LocationView = js_mod.internal.Slot(struct {
    of: *JsObject,

    pub const names: Names = .{ .get = getOfLocation, .list = listOfLocation, .change = .{ .set = setOfLocation, .delete = delete } };
}, "Location");

const Getter = enum { window, self, frames, parent, top, opener, closed, length, location };
const Method = enum { close, focus, blur, postMessage };
const Function = enum { window, self, frames, parent, top, opener, closed, length, location, close, focus, blur, postMessage, set_location, href, set_href, replace };

/// Those that a window has been given by views, so that it gets the same ones again.
pub const Functions = std.EnumArray(Function, ?*js_mod.value.JsNativeFn);

/// A view of the window with the number `window`, for scripts of any origin. It belongs to `holder`.
pub fn newView(holder: *Bridge, window: NodeId) !*JsObject {
    const vm = &holder.js.inner;
    const before = holder.enter();
    defer holder.leave(before);
    const object = try vm.heap.newObject(null);
    _ = try View.attach(vm, object, .{ .window = window });
    // Else its scripts of different origins could leave each other something there.
    object.extensible = false;
    return object;
}

pub fn isView(object: *JsObject) bool {
    return View.of(.{ .object = object }) != null;
}

/// Lets a view show another window.
pub fn turnTo(view: *JsObject, window: NodeId) void {
    View.of(.{ .object = view }).?.window = window;
}

/// What scripts of `asker` may have as `window`, which is no isolated world.
pub fn seenBy(asker: *Bridge, window: *Bridge) !*JsObject {
    if (asker.world != 0) return seenByWorld(asker, window);
    if (frames.isSameOrigin(asker, window)) return window.window_obj.?;
    if (window.parent) |holder| if (frames.holding(window)) |frame| return frameSeenBy(asker, holder, frame);
    const common = window.shared;
    if (window != common.page()) return newView(asker, dom_runtime_mod.none);
    if (common.page_view == null) common.page_view = try newView(window, window.dom.window_id);
    return common.page_view.?;
}

/// After so many it forgets those that are closed.
const many_popups = 32;

/// The window of another page.
pub fn seenPopup(asker: *Bridge, number: u64) !*JsObject {
    const views = &asker.shared.popup_views;
    if (asker.world == 0) if (views.get(number)) |known| return known;
    const view = try newView(asker, dom_runtime_mod.none);
    View.of(.{ .object = view }).?.popup = number;
    if (asker.world != 0) return view;
    if (views.count() >= many_popups) {
        var i = views.count();
        while (i > 0) {
            i -= 1;
            if (!isPopupOpen(asker, views.keys()[i])) views.swapRemoveAt(i);
        }
    }
    try views.put(asker.allocator, number, view);
    return view;
}

fn isPopupOpen(asker: *Bridge, number: u64) bool {
    const host = popups.hostOf(asker) orelse return false;
    return host.isOpen(host.ctx, number);
}

/// The number of the window of another page that the view shows, or 0.
fn popupOf(view: Value) u64 {
    return if (View.of(view)) |state| state.popup else 0;
}

/// An isolated world shares no object with the page, and has only a view of a window where it has not been.
fn seenByWorld(asker: *Bridge, shown: ?*Bridge) !*JsObject {
    const window = shown orelse return newView(asker, dom_runtime_mod.none);
    if (frames.isSameOrigin(asker, window)) if (shared.asIn(asker, window)) |own| return own.window_obj.?;
    return newView(asker, window.dom.window_id);
}

/// The same as `seenBy` for the window of a frame of `holder`.
fn frameSeenBy(asker: *Bridge, holder: *Bridge, frame: *frames.Frame) !*JsObject {
    if (asker.world != 0) return seenByWorld(asker, frame.window);
    if (frames.isSameOrigin(asker, holder)) return frame.object;
    if (frame.window) |window| if (frames.isSameOrigin(asker, window)) return window.window_obj.?;
    if (frame.view == null) frame.view = try newView(holder, frames.numberOf(frame));
    return frame.view.?;
}

/// The window of the script that runs.
fn askerOf(vm: *Vm) *Bridge {
    return @ptrCast(@alignCast(vm.realm.host.?.ctx));
}

/// The window with this number that is still there.
pub fn windowWith(asker: *Bridge, number: NodeId) ?*Bridge {
    for (asker.shared.bridges.items) |window| if (window.dom.window_id == number) return if (window.dom.is_closed) null else window;
    return null;
}

fn shownBy(asker: *Bridge, object: *const JsObject) ?*Bridge {
    const val: Value = .{ .object = @constCast(object) };
    // The view of a `location` can have become the window itself.
    const state = View.of(val) orelse return if (shared.ofWindow(asker, val)) |window| window.main() else null;
    return windowWith(asker, state.window);
}

fn refused(vm: *Vm) Error {
    const asker = askerOf(vm);
    const origin = try asker.current_origin.serialize(asker.allocator);
    defer asker.allocator.free(origin);
    const message = try std.fmt.allocPrint(asker.allocator, "Blocked a frame with origin \"{s}\" from accessing a cross-origin frame.", .{origin});
    defer asker.allocator.free(message);
    return vm.throwJsError("SecurityError", message);
}

fn functionOf(vm: *Vm, comptime which: Function) Error!Value {
    const asker = askerOf(vm);
    const place = asker.cross_origin.getPtr(which);
    if (place.* == null) {
        const name, const length = comptime switch (which) {
            .set_location, .set_href => .{ "set " ++ @tagName(which)["set_".len..], 1 },
            .postMessage, .replace => .{ @tagName(which), 1 },
            .close, .focus, .blur => .{ @tagName(which), 0 },
            else => .{ "get " ++ @tagName(which), 0 },
        };
        place.* = try vm.heap.newBuiltin(name, host_fn_mod.guarded(native(which)), asker, length);
    }
    return .{ .native_fn = place.*.? };
}

fn accessorProp(key: []const u8, get_fn: Value, set_fn: Value) Property {
    return .{ .key = key, .val = .undefined, .getter = get_fn, .setter = set_fn, .writable = false, .enumerable = false, .configurable = true };
}

fn dataProp(key: []const u8, val: Value, is_enumerable: bool) Property {
    return .{ .key = key, .val = val, .writable = false, .enumerable = is_enumerable, .configurable = true };
}

fn get(vm: *Vm, object: *const JsObject, key: []const u8) Error!?Property {
    if (std.meta.stringToEnum(Getter, key)) |known| switch (known) {
        inline else => |which| {
            const setter: Value = if (which == .location) try functionOf(vm, .set_location) else .undefined;
            return accessorProp(key, try functionOf(vm, @field(Function, @tagName(which))), setter);
        },
    };
    if (std.meta.stringToEnum(Method, key)) |known| switch (known) {
        inline else => |which| return dataProp(key, try functionOf(vm, @field(Function, @tagName(which))), false),
    };
    const asker = askerOf(vm);
    if (shownBy(asker, object)) |window| {
        const index: ?usize = if (key.len > 0 and std.ascii.isDigit(key[0]) and (key.len == 1 or key[0] != '0')) std.fmt.parseInt(u32, key, 10) catch null else null;
        if (index) |i| {
            try vm.chargeElements(window.frames.items.len);
            if (frames.at(window, i)) |frame| return dataProp(key, .{ .object = try frameSeenBy(asker, window, frame) }, true);
        } else if (key.len > 0) {
            try vm.chargeElements(window.frames.items.len);
            for (window.frames.items) |*frame| {
                if (!frame.in_shadow and std.mem.eql(u8, frames.nameOf(frame, window), key)) return dataProp(key, .{ .object = try frameSeenBy(asker, window, frame) }, false);
            }
        }
    }
    // So that a promise can be fulfilled with it.
    if (std.mem.eql(u8, key, "then")) return dataProp(key, .undefined, false);
    return refused(vm);
}

fn append(vm: *Vm, out: *js_mod.value.JsArray, text: []const u8) Error!void {
    try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(text) });
}

fn list(vm: *Vm, object: *const JsObject, out: *js_mod.value.JsArray) Error!void {
    const count = if (shownBy(askerOf(vm), object)) |window| frames.count(window) else 0;
    try vm.chargeElements(count);
    var buf: [20]u8 = undefined;
    for (0..count) |i| try append(vm, out, std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable);
    for (std.enums.values(Getter)) |which| try append(vm, out, @tagName(which));
    for (std.enums.values(Method)) |which| try append(vm, out, @tagName(which));
    try append(vm, out, "then");
}

fn set(vm: *Vm, object: *JsObject, key: []const u8, val: Value) Error!void {
    if (!std.mem.eql(u8, key, "location")) return refused(vm);
    const popup = popupOf(.{ .object = object });
    if (popup != 0) return goTo(vm, .{ .popup = popup }, val, false);
    const window = shownBy(askerOf(vm), object) orelse return;
    try goTo(vm, .{ .window = window }, val, false);
}

fn delete(vm: *Vm, _: *JsObject, _: []const u8) Error!void {
    return refused(vm);
}

fn getOfLocation(vm: *Vm, _: *const JsObject, key: []const u8) Error!?Property {
    if (std.mem.eql(u8, key, "href")) return accessorProp(key, try functionOf(vm, .href), try functionOf(vm, .set_href));
    if (std.mem.eql(u8, key, "replace")) return dataProp(key, try functionOf(vm, .replace), false);
    if (std.mem.eql(u8, key, "then")) return dataProp(key, .undefined, false);
    return refused(vm);
}

fn listOfLocation(vm: *Vm, _: *const JsObject, out: *js_mod.value.JsArray) Error!void {
    for ([_][]const u8{ "href", "replace", "then" }) |name| try append(vm, out, name);
}

fn setOfLocation(vm: *Vm, object: *JsObject, key: []const u8, val: Value) Error!void {
    if (!std.mem.eql(u8, key, "href")) return refused(vm);
    const view = LocationView.of(.{ .object = object }).?.of;
    const popup = popupOf(.{ .object = view });
    if (popup != 0) return goTo(vm, .{ .popup = popup }, val, false);
    const window = shownBy(askerOf(vm), view) orelse return;
    try goTo(vm, .{ .window = window }, val, false);
}

fn locationOf(vm: *Vm, view: *JsObject) !*JsObject {
    const state = View.of(.{ .object = view }).?;
    if (state.location) |made| return made;
    const object = try vm.heap.newObject(null);
    // It goes with the view and not with the window that asks first.
    object.realm = view.realm;
    _ = try LocationView.attach(vm, object, .{ .of = view });
    object.extensible = false;
    state.location = object;
    return object;
}

/// One of the functions of a view. `this` can also be a window itself.
fn native(comptime which: Function) js_mod.NativeFnPtr {
    return struct {
        fn call(vm_p: *anyopaque, ctx: ?*anyopaque, this: Value, args: []const Value) anyerror!Value {
            const vm = host_fn_mod.vmFromOpaque(vm_p);
            const asker = host_fn_mod.bridgeFromCtx(ctx);
            const of_location = which == .href or which == .set_href or which == .replace;
            const view: Value = if (!of_location) this else if (LocationView.of(this)) |state| .{ .object = state.of } else .null_val;
            const window: ?*Bridge = if (View.of(view)) |state|
                windowWith(asker, state.window)
            else if (!of_location and this.isNullish())
                asker
            else if (!of_location)
                shared.ofWindow(asker, this) orelse return vm.throwJsError("TypeError", "Illegal invocation")
            else
                return vm.throwJsError("TypeError", "Illegal invocation");
            return run(vm, asker, view, window, args);
        }

        fn run(vm: *Vm, asker: *Bridge, view: Value, own: ?*Bridge, args: []const Value) anyerror!Value {
            const window = if (own) |known| known.main() else null;
            const popup = popupOf(view);
            switch (which) {
                .window, .self, .frames => return if (view.isNullish()) .{ .object = asker.window_obj.? } else view,
                .closed => return .{ .bool_val = window == null and !(popup != 0 and isPopupOpen(asker, popup)) },
                .length => return members.number(if (window) |known| frames.count(known) else 0),
                .parent => return if (popup != 0) view else if (window) |known| .{ .object = try seenBy(asker, known.parent orelse known) } else .null_val,
                .top => return if (popup != 0) view else if (window) |known| .{ .object = try seenBy(asker, known.shared.page()) } else .null_val,
                // What another page has as its opener is not known here.
                .opener => {
                    const known = window orelse return .null_val;
                    if (known.parent != null) return .null_val;
                    return if (popups.openerOf(known)) |number| .{ .object = try seenPopup(asker, number) } else .null_val;
                },
                // A frame closes with its element.
                .close => {
                    const from = shared.incumbent(asker);
                    if (popup != 0 and popups.mayAct(from, popup)) if (popups.hostOf(from)) |host| try host.act(host.ctx, popup, .close);
                    return .undefined;
                },
                .focus, .blur => return .undefined,
                .location => {
                    if (view == .object and isView(view.object)) return .{ .object = try locationOf(vm, view.object) };
                    return .{ .object = own.?.location_obj.? };
                },
                .postMessage => {
                    if (args.len == 0) return vm.throwJsError("TypeError", "Failed to execute 'postMessage' on 'Window': 1 argument required, but only 0 present.");
                    try messages.post(vm, shared.incumbent(asker), if (popup != 0) .{ .popup = popup } else .{ .window = window }, args);
                    return .undefined;
                },
                // Without a getter it would be undefined, and not throw as it has to.
                .href => return refused(vm),
                .replace => if (args.len == 0) return vm.throwJsError("TypeError", "Failed to execute 'replace' on 'Location': 1 argument required, but only 0 present."),
                .set_location, .set_href => {},
            }
            const place: Place = if (popup != 0) .{ .popup = popup } else .{ .window = window orelse return .undefined };
            try goTo(vm, place, host_fn_mod.assigned(args), which == .replace);
            return .undefined;
        }
    }.call;
}

/// Whether scripts of `from` may send `window` to another address: HTML, "allowed by sandboxing to
/// navigate", and what Chrome asks of windows of other origins. That a person used the page is not known
/// of a frame.
pub fn mayNavigate(asker: *Bridge, target: *Bridge) bool {
    const from = asker.main();
    const window = target.main();
    if (from == window) return true;
    const is_top = window.parent == null;
    if (from.sandbox.navigation) {
        if (is_top) return !from.sandbox.top_navigation;
        var around = window.parent;
        while (around) |known| : (around = known.parent) if (known == from) return true;
        return false;
    }
    var around: ?*const Bridge = window;
    while (around) |known| : (around = known.parent) if (frames.isSameOrigin(from, known)) return true;
    return false;
}

/// A window of this page, or the number of one of another page.
const Place = union(enum) { window: *Bridge, popup: u64 };

/// Sends `window` to an absolute address. False when `from` may not do that.
pub fn sendTo(vm: *Vm, from: *Bridge, window: *Bridge, url: []const u8) !bool {
    if (!mayNavigate(from, window)) return false;
    const assign = window.host.location_assign orelse return false;
    assign(window.host.ctx, url, false, from) catch |err| {
        _ = try askerOf(vm).refused(err, .undefined);
    };
    return true;
}

fn goTo(vm: *Vm, place: Place, to: Value, is_replace: bool) Error!void {
    navigate(vm, place, to, is_replace) catch |err| return vm.mapNativeError(err);
}

fn navigate(vm: *Vm, place: Place, to: Value, is_replace: bool) !void {
    const asker = askerOf(vm);
    const text = (try vm.toUsvString(to)).bytes;
    const from = shared.incumbent(asker);
    const entry = shared.entry(asker);
    const base = try documents.baseOf(entry, entry.dom.root);
    defer asker.allocator.free(base);
    const url = try documents.resolve(entry, base, text, entry.encoding) orelse return dom_exception.throw(asker, "SyntaxError", "The string did not match the expected pattern.");
    defer asker.allocator.free(url);
    const window = switch (place) {
        .window => |known| known,
        .popup => |number| return navigatePopup(vm, from, number, url),
    };
    // Script can have closed it meanwhile.
    if (window.dom.is_closed) return;
    if (!mayNavigate(from, window)) return vm.throwJsError("SecurityError", "The current window does not have permission to navigate the target frame.");
    const assign = window.host.location_assign orelse return;
    assign(window.host.ctx, url, is_replace, from) catch |err| {
        _ = try asker.refused(err, .undefined);
    };
}

fn navigatePopup(vm: *Vm, from: *Bridge, number: u64, url: []const u8) !void {
    if (std.ascii.startsWithIgnoreCase(url, "javascript:")) return;
    popups.sendChecked(from, number, url) catch |err| switch (err) {
        error.SecurityError => return vm.throwJsError("SecurityError", "The current window does not have permission to navigate the target frame."),
        else => _ = try askerOf(vm).refused(err, .undefined),
    };
}
