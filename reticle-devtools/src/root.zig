//! The DevTools protocol, trusted input and the accessibility tree.
//! - json_rpc.zig: JSON-RPC messages, parameters and the event queue
//! - session.zig: `DevToolsSession`: state, routes and the choice of the method
//! - *_domain.zig: the methods of one protocol domain each
//! - session_layout.zig: layout of the page and its mapping to live nodes
//! - a11y.zig, accessible_name.zig: accessibility tree and the names in it
//! - input.zig: what other packages use of the input translator; input_*.zig: its parts
//! - own_clipboard.zig: a clipboard where the program around has none
//! - field_state.zig: selection, caret and scrolling of fields on the page
//! - text_units.zig, text_boundaries.zig, combining_marks.zig: characters and words

pub const json_rpc = @import("json_rpc.zig");
pub const a11y = @import("a11y.zig");
pub const accessible_name = @import("accessible_name.zig");
pub const input = @import("input.zig");
pub const session = @import("session.zig");
pub const field_state = @import("field_state.zig");
pub const OwnClipboard = @import("own_clipboard.zig").OwnClipboard;

pub const ErrorCode = json_rpc.ErrorCode;
pub const JsonWriter = json_rpc.JsonWriter;
pub const EventQueue = json_rpc.EventQueue;

pub const DevToolsSession = session.DevToolsSession;
