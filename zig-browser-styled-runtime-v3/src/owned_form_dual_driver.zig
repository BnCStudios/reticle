//! One form session actor, two input sources. Never call the actor from a
//! compositor callback. A window sends finite, by-value events stamped with
//! an independently compositor-confirmed frame; an agent submits semantic intents.
const std = @import("std");
const route = @import("owned_form_host_intent.zig");
const core = @import("owned_form_submit_session.zig");

pub const Event = union(enum) {
    pointer_down: struct { x: f32, y: f32 },
    pointer_up: struct { x: f32, y: f32 },
    cancel_pointer,
    text: route.Text,
    backspace,
    focus_next,
    enter,
    back,
    forward,
};

pub const FrameStamp = struct {
    version: route.Revision,
    surface: u32,
    width: u32,
    height: u32,

    pub fn matches(self: FrameStamp, candidate: route.Snapshot) bool {
        return self.version.same(candidate.version) and self.width == candidate.width and self.height == candidate.height;
    }
};

pub const WindowEvent = struct {
    /// The last frame confirmed on the desktop when the input was made. It may
    /// have been covered since.
    confirmed: FrameStamp,
    kind: Event,
};

/// This projection is the opt-in agent API, not a global DOM locator or a
/// replacement for the shipped NDJSON protocol. Only two source-certified
/// controls can issue references, and each reference is revision leased.
pub const SemanticView = struct {
    version: route.Revision,
    field: ?route.Reference,
    submitter: ?route.Reference,
    value: ?route.Text,
    focused: bool,
    value_missing: ?bool,
    back: bool,
    forward: bool,
    document_path: []const u8,
    document_sha256: [32]u8,
    frame_json_sha256: [32]u8,
};

pub const NativeFrameView = struct {
    stamp: FrameStamp,
    bgra: []const u8,
    bgra_sha256: route.Digest,
    frame_json_sha256: route.Digest,
    native_glyph_samples: u32,
    tape_instances: u32,
    tape_events: u32,
};

pub const Bridge = struct {
    session: *core.Session,
    nonce: route.SurfaceNonce,
    surface: u32 = 1,
    pointer: route.Pointer = .{},

    pub fn snapshot(self: *const Bridge) !route.Snapshot {
        const current = self.session.observe();
        const form: ?route.Form = if (current.surface) |v| blk: {
            const held = current.value orelse return error.InvalidOwnedFormState;
            break :blk .{
                .document = current.form_document_sha256,
                .field_id = current.field_id,
                .submit_id = v.submit_id.get(),
                .field = .{ .x = v.input_box.x, .y = v.input_box.y, .width = v.input_box.width, .height = v.input_box.height },
                .submitter = .{ .x = v.submit_box.x, .y = v.submit_box.y, .width = v.submit_box.width, .height = v.submit_box.height },
                .value = try route.Text.from(held.slice()),
                .focused = current.focused,
            };
        } else null;
        return .{
            .version = .{ .nonce = self.nonce, .revision = current.revision },
            .form = form,
            .width = current.viewport.width,
            .height = current.viewport.height,
        };
    }

    /// Borrowed path belongs to the immutable policy, not the frame.
    /// Digests bind receipts to the committed paint records but do not
    /// establish that a compositor displayed any pixels.
    pub fn observe(self: *const Bridge) !SemanticView {
        const now = try self.snapshot();
        const proof = self.session.observe();
        const painted = now.form;
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(proof.frame_json, &digest, .{});
        return .{
            .version = now.version,
            .field = if (painted != null) try now.reference(.field) else null,
            .submitter = if (painted != null) try now.reference(.submitter) else null,
            .value = if (painted) |form| form.value else null,
            .focused = proof.focused,
            .value_missing = proof.value_missing,
            .back = proof.back,
            .forward = proof.forward,
            .document_path = proof.document_path,
            .document_sha256 = proof.document_sha256,
            .frame_json_sha256 = digest,
        };
    }

    /// Actor-only borrowed pixel/identity pack. Strict Wayland host must
    /// consume a separately owned copy and derive presentation feedback from
    /// the compositor. Returning the bytes here is not presentation.
    pub fn nativeFrame(self: *const Bridge) !NativeFrameView {
        const stamp_value = try self.stamp();
        const presented = try self.session.nativePublication();
        const receipt = presented.frame.receipt;
        if (receipt.width != stamp_value.width or receipt.height != stamp_value.height or
            receipt.revision.revision != stamp_value.version.revision or
            !std.mem.eql(u8, &receipt.revision.nonce, &stamp_value.version.nonce))
            return error.UnprovedOwnedBurinFrame;
        const observed = try self.observe();
        return .{
            .stamp = stamp_value,
            .bgra = std.mem.sliceAsBytes(presented.frame.pixels),
            .bgra_sha256 = receipt.bytes_sha256,
            .frame_json_sha256 = observed.frame_json_sha256,
            .native_glyph_samples = receipt.glyph_covered_samples,
            .tape_instances = presented.tape_instances,
            .tape_events = presented.tape_events,
        };
    }

    pub fn stamp(self: *const Bridge) !FrameStamp {
        const seen = try self.snapshot();
        return .{ .version = seen.version, .surface = self.surface, .width = seen.width, .height = seen.height };
    }

    pub fn agent(self: *Bridge, intent: route.Intent) !void {
        const seen = try self.snapshot();
        try self.applyPrepared(try route.prepare(seen, intent));
    }

    fn applyPrepared(self: *Bridge, command: route.Prepared) !void {
        switch (command) {
            .focus => |v| try self.session.applyCommand(.{ .focus = .{ .revision = v.revision, .id = v.id } }),
            .fill => |v| try self.session.applyCommand(.{ .fill = .{ .revision = v.revision, .id = v.id, .value = v.value.slice() } }),
            .submit => |v| try self.session.applyCommand(.{ .submit = .{ .revision = v.revision, .id = v.id } }),
            .back => |rev| try self.session.applyCommand(.{ .back = rev }),
            .forward => |rev| try self.session.applyCommand(.{ .forward = rev }),
        }
    }

    /// Conservative one-form bootstrap keyboard route: physical printable
    /// ASCII text plus Tab into the unfocused field, Backspace, Enter, Alt+Left
    /// and Alt+Right. No clipboard, inferred modifiers, synthesized DOM events
    /// or implied IME/Unicode grapheme support. Headless fill retains existing
    /// UTF-8 semantics.
    pub fn window(self: *Bridge, input: WindowEvent) !void {
        if (input.confirmed.surface != self.surface) return error.UnsupportedWindowSurface;
        const now = try self.snapshot();
        if (!input.confirmed.matches(now)) {
            self.pointer.armed = null;
            return error.StaleReference;
        }
        const intent: route.Intent = switch (input.kind) {
            .pointer_down => |p| return self.pointer.down(now, p.x, p.y),
            .pointer_up => |p| (try self.pointer.up(now, p.x, p.y)) orelse return,
            .cancel_pointer => {
                self.pointer.armed = null;
                return;
            },
            .text => |text| blk: {
                const f = now.form orelse return error.UnknownControl;
                if (!f.focused or text.len == 0) return error.UnownedWindowText;
                const typed = text.slice();
                for (typed) |c| if (c < 0x20 or c > 0x7e) return error.UnsupportedWindowText;
                var combined = f.value;
                for (combined.slice()) |c| if (c > 0x7e) return error.UnsupportedWindowText;
                if (typed.len > combined.bytes.len - combined.len) return error.InvalidInput;
                @memcpy(combined.bytes[combined.len..][0..typed.len], typed);
                combined.len += @intCast(typed.len);
                break :blk .{ .replace = .{ .target = try now.reference(.field), .text = combined } };
            },
            .backspace => blk: {
                const f = now.form orelse return error.UnknownControl;
                if (!f.focused) return error.UnownedWindowText;
                if (f.value.len == 0) return;
                for (f.value.slice()) |c| if (c > 0x7e) return error.UnsupportedWindowText;
                var remaining = f.value;
                remaining.len -= 1;
                remaining.bytes[remaining.len] = 0;
                break :blk .{ .replace = .{ .target = try now.reference(.field), .text = remaining } };
            },
            .focus_next => blk: {
                const f = now.form orelse return error.UnknownControl;
                if (f.focused) return error.UnsupportedWindowKey;
                break :blk .{ .focus = try now.reference(.field) };
            },
            .enter => blk: {
                const f = now.form orelse return error.UnknownControl;
                if (!f.focused) return error.UnownedWindowText;
                break :blk .{ .submit = try now.reference(.submitter) };
            },
            .back => .{ .back = now.version },
            .forward => .{ .forward = now.version },
        };
        return self.applyPrepared(try route.prepare(now, intent));
    }
};
