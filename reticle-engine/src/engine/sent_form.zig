//! A form on its way, from the moment it is submitted until its answer is there. The document that sent
//! it can be gone by then, or be another one than the window goes to that gets the answer, so its address,
//! origin and policies travel along: `form-action` is asked again before each redirect.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const storage_mod = @import("storage");
const Asker = @import("askers.zig").Asker;
const csp_mod = @import("csp.zig");
const engine_mod = @import("../engine.zig");
const forms_mod = @import("../forms.zig");
const loads_mod = @import("loads.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const EngineState = engine_mod.EngineState;

pub const SentForm = struct {
    /// Has the texts and `origin`.
    arena: std.heap.ArenaAllocator,
    form: dom_runtime_mod.NodeId,
    method: dom_runtime_mod.forms.FormMethod,
    /// Absolute, with the entries of a form that is sent with `GET`.
    url: []const u8,
    body: []const u8,
    content_type: ?[]const u8,
    /// The number of the document that has the form.
    document: u64,
    /// What servers learn of it. The address is that of `asker`.
    from: loads_mod.From,
    origin: storage_mod.Origin,
    /// That document as it was then.
    asker: Asker,

    pub fn create(st: *EngineState, form: dom_runtime_mod.NodeId, prepared: *const forms_mod.PreparedSubmission) !*SentForm {
        var asker: Asker = try .of(st);
        errdefer asker.deinit(st.allocator);
        const self = try st.allocator.create(SentForm);
        errdefer st.allocator.destroy(self);
        self.* = .{
            .arena = .init(st.allocator),
            .form = form,
            .method = prepared.method,
            .url = "",
            .body = "",
            .content_type = null,
            .document = st.current_doc_id,
            .from = loads_mod.senderOf(st),
            .origin = undefined,
            .asker = asker,
        };
        errdefer self.arena.deinit();
        const arena = self.arena.allocator();
        self.from.url = asker.address;
        self.url = try arena.dupe(u8, prepared.url);
        self.body = try arena.dupe(u8, prepared.body);
        if (prepared.content_type) |text| self.content_type = try arena.dupe(u8, text);
        self.origin = try st.current_origin.clone(arena);
        return self;
    }

    pub fn destroy(self: *SentForm) void {
        const allocator = self.arena.child_allocator;
        self.asker.deinit(allocator);
        self.arena.deinit();
        allocator.destroy(self);
    }

    /// Whether the policies of the document that sent it let it go on to `url`. `engine` gets the answer.
    pub fn allows(self: *SentForm, engine: *BrowserEngine, url: []const u8) !bool {
        const st = engine.state;
        if (st.current_doc_id == self.document) return csp_mod.allowsRequest(engine, .{ .directive = .form_action }, url, self.url);
        const list = if (self.asker.csp) |*known| known else return true;
        if (try list.enforceRequest(&self.origin, .{ .directive = .form_action, .url = url, .first_url = self.url })) return true;
        try st.devtools.noteCspViolation(st.epoch_s, st.timers.now_ms, .form_action, self.url);
        return false;
    }

    /// The same for a redirect.
    pub fn allowsHop(self: *SentForm, engine: *BrowserEngine, next: []const u8) !bool {
        if (try self.allows(engine, loads_mod.withoutFragment(next))) return true;
        engine.state.console.push(.err, "redirect blocked") catch {};
        return false;
    }
};
