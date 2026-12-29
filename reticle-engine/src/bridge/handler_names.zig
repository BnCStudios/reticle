//! The event handlers that there are, and what has each: HTML, "GlobalEventHandlers" and
//! "WindowEventHandlers", with those that Chrome has for the events of other standards.

const std = @import("std");

pub const Name = enum(u8) {
    // Everything has these.
    onabort,
    onanimationcancel,
    onanimationend,
    onanimationiteration,
    onanimationstart,
    onauxclick,
    onbeforeinput,
    onbeforematch,
    onbeforetoggle,
    onblur,
    oncancel,
    oncanplay,
    oncanplaythrough,
    onchange,
    onclick,
    onclose,
    oncommand,
    oncontentvisibilityautostatechange,
    oncontextlost,
    oncontextmenu,
    oncontextrestored,
    oncopy,
    oncuechange,
    oncut,
    ondblclick,
    ondrag,
    ondragend,
    ondragenter,
    ondragleave,
    ondragover,
    ondragstart,
    ondrop,
    ondurationchange,
    onemptied,
    onended,
    onerror,
    onfocus,
    onformdata,
    ongotpointercapture,
    oninput,
    oninvalid,
    onkeydown,
    onkeypress,
    onkeyup,
    onload,
    onloadeddata,
    onloadedmetadata,
    onloadstart,
    onlostpointercapture,
    onmousedown,
    onmouseenter,
    onmouseleave,
    onmousemove,
    onmouseout,
    onmouseover,
    onmouseup,
    onmousewheel,
    onpaste,
    onpause,
    onplay,
    onplaying,
    onpointercancel,
    onpointerdown,
    onpointerenter,
    onpointerleave,
    onpointermove,
    onpointerout,
    onpointerover,
    onpointerrawupdate,
    onpointerup,
    onprogress,
    onratechange,
    onreset,
    onresize,
    onscroll,
    onscrollend,
    onscrollsnapchange,
    onscrollsnapchanging,
    onsecuritypolicyviolation,
    onseeked,
    onseeking,
    onselect,
    onselectionchange,
    onselectstart,
    onslotchange,
    onstalled,
    onsubmit,
    onsuspend,
    ontimeupdate,
    ontoggle,
    ontransitioncancel,
    ontransitionend,
    ontransitionrun,
    ontransitionstart,
    onvolumechange,
    onwaiting,
    onwebkitanimationend,
    onwebkitanimationiteration,
    onwebkitanimationstart,
    onwebkittransitionend,
    onwheel,
    // The window has these, and the body and a frameset for it.
    onafterprint,
    onbeforeprint,
    onbeforeunload,
    onhashchange,
    onlanguagechange,
    onmessage,
    onmessageerror,
    onoffline,
    ononline,
    onpagehide,
    onpageshow,
    onpopstate,
    onrejectionhandled,
    onstorage,
    onunhandledrejection,
    onunload,
    // Only the document has these.
    onreadystatechange,
    onvisibilitychange,

    /// In the markup and in script.
    pub fn property(name: Name) [:0]const u8 {
        return @tagName(name);
    }

    pub fn isIn(name: Name, set: Set) bool {
        const at = @backingInt(name);
        const for_window = at >= @backingInt(Name.onafterprint) and at < @backingInt(Name.onreadystatechange);
        const for_document = at >= @backingInt(Name.onreadystatechange);
        return switch (set) {
            .element => !for_window and !for_document,
            .document => !for_window,
            .window => !for_document,
            .body => for_window or switch (name) {
                .onblur, .onerror, .onfocus, .onload, .onresize, .onscroll => true,
                else => false,
            },
        };
    }

    /// Web IDL, [LegacyLenientThis]: does nothing for a `this` that cannot have it.
    pub fn isLenient(name: Name) bool {
        return switch (name) {
            .onmouseenter, .onmouseleave, .onreadystatechange => true,
            else => false,
        };
    }

    fn event(comptime name: Name) []const u8 {
        return switch (name) {
            .onwebkitanimationend => "webkitAnimationEnd",
            .onwebkitanimationiteration => "webkitAnimationIteration",
            .onwebkitanimationstart => "webkitAnimationStart",
            .onwebkittransitionend => "webkitTransitionEnd",
            else => @tagName(name)["on".len..],
        };
    }
};

/// Whose handlers. Those in `.body` are for the window.
pub const Set = enum { element, document, window, body };

const all = std.enums.values(Name);

pub const max_length = length: {
    var most: usize = 0;
    for (all) |name| most = @max(most, @tagName(name).len);
    break :length most;
};

const by_event = std.StaticStringMap(Name).initComptime(entries: {
    var entries: [all.len]struct { []const u8, Name } = undefined;
    for (all, &entries) |name, *entry| entry.* = .{ name.event(), name };
    break :entries entries;
});

/// The names in `set`.
pub fn of(comptime set: Set) []const Name {
    comptime {
        var names: []const Name = &.{};
        for (all) |name| if (name.isIn(set)) {
            names = names ++ .{name};
        };
        return names;
    }
}

/// The handler for the attribute or the property `text`.
pub fn ofAttribute(text: []const u8) ?Name {
    if (!std.mem.startsWith(u8, text, "on")) return null;
    return std.meta.stringToEnum(Name, text);
}

/// The handler for events of this type.
pub fn ofEvent(type_name: []const u8) ?Name {
    return by_event.get(type_name);
}

/// What the functions of a property have to know.
pub const Accessor = struct {
    name: Name,
    /// Whether they are those of the window, which script can call without an object.
    of_window: bool,
};

const accessors = accessors: {
    var made: [2][all.len]Accessor = undefined;
    for (&made, 0..) |*row, i| {
        for (all, row) |name, *accessor| accessor.* = .{ .name = name, .of_window = i == 1 };
    }
    const kept = made;
    break :accessors kept;
};

/// The same for every use, at an address that stays.
pub fn accessorAt(name: Name, of_window: bool) *const Accessor {
    return &accessors[@intFromBool(of_window)][@backingInt(name)];
}
