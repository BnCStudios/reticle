//! Module map:
//! - json_rpc.zig: JSON-RPC messages, parameters and the event queue
//! - session.zig: `DevToolsSession`: state, routes and the choice of the method
//! - page_domain.zig: Page and Emulation methods
//! - dom_domain.zig: DOM methods
//! - css_domain.zig: CSS methods
//! - runtime_domain.zig: Runtime methods
//! - input_domain.zig: Input methods, DOM.focus and the input host of the session
//! - session_layout.zig: layout of the page and its mapping to live nodes
//! - a11y.zig: accessibility tree
//! - accessible_name.zig: the names of elements in it
//! - input.zig: what other packages use of the input translator, and what a host must provide
//! - input_types.zig: mouse, key and selection state
//! - input_parse.zig: protocol parameters to input
//! - input_keys.zig: key names and codes
//! - input_targets.zig: what an element is and does for input
//! - input_fire.zig: firing events and moving the focus
//! - input_mouse.zig: mouse input, clicks and default actions
//! - input_keyboard.zig: key input, Tab and implicit submission
//! - input_edit.zig: inserting and deleting text
//! - input_commands.zig: caret movement and the other editing keys
//! - input_clipboard.zig: copy, cut and paste
//! - own_clipboard.zig: a clipboard where the program around has none
//! - input_select.zig: selecting text with the mouse
//! - input_options.zig: choosing an option of a `select`
//! - field_state.zig: selection, caret and scrolling of fields on the page
//! - text_units.zig: code points, UTF-16 length and what Backspace removes
//! - text_boundaries.zig: characters and words; combining_marks.zig: the marks among them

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
