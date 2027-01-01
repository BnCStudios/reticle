//! The browser: loading, the script bridge and sessions. One concern per file, named after it.
//!
//! - engine.zig, engine/: `BrowserEngine`: navigation, documents, scripts, layout, input, history
//! - bridge.zig, bridge/: the script APIs of the page; bridge/registry.zig lists the families
//! - fetch.zig, storage_bindings.zig, streaming.zig, with their directories: fetch, Cache Storage and
//!   IndexedDB, EventSource and WebSocket
//! - devtools.zig, devtools/: the DevTools protocol, one file per domain; agent.zig: what an agent does
//! - the other files: styles, markup, forms, timers, console and security rules that these share
//! - main.zig: command line program; freestanding.zig: root of the freestanding check
//! - tests*.zig: test roots; tests/ holds their parts, one concern each

pub const agent = @import("agent.zig");
pub const bridge = @import("bridge.zig");
pub const devtools = @import("devtools.zig");
pub const engine = @import("engine.zig");
pub const forms = @import("forms.zig");
pub const input = @import("devtools").input;
pub const security = @import("security.zig");
pub const streaming = @import("streaming.zig");

pub const BrowserEngine = engine.BrowserEngine;
pub const ClickResult = engine.ClickResult;
pub const EngineLimits = engine.EngineLimits;
pub const UserAgents = @import("engine/options.zig").UserAgents;
pub const SubmissionRecord = engine.SubmissionRecord;
/// The markup of a node and what is in it, as the property `outerHTML`.
pub const outerHtml = @import("dom_markup.zig").serializeOuterHtmlAlloc;
pub const serializeDomForRender = engine.serializeDomForRender;

/// The time of the computer for `EngineOptions.clock`.
pub const Clock = @import("js").Clock;
pub const Entropy = @import("js").Entropy;
pub const Stop = @import("js").Stop;
/// The provider interface for `EngineLimits.js.code_memory`.
pub const jit = @import("js").jit;
pub const realClock = Clock.ofComputer;
pub const realEntropy = Entropy.ofComputer;

/// Fonts for `EngineOptions.fonts`.
pub const FontLibrary = @import("render").FontLibrary;
pub const InstalledFonts = @import("render").InstalledFonts;

pub const ConsoleLevel = @import("console.zig").ConsoleLevel;
pub const FetchHeader = @import("fetch.zig").FetchHeader;
pub const Fetcher = @import("fetch.zig").Fetcher;
pub const FetchRequest = @import("fetch.zig").FetchRequest;
pub const FetchAnswer = @import("fetch.zig").FetchAnswer;
pub const FetchOutcome = @import("fetch.zig").FetchOutcome;
pub const ResponseHeaders = security.ResponseHeaders;
pub const DocumentText = @import("net").DocumentText;
pub const loads = engine.loads;
pub const dialogs = @import("engine/dialogs.zig");
pub const popups = @import("engine/popups.zig");
pub const data_url = @import("engine/data_url.zig");

pub const SseEvent = streaming.SseEvent;
pub const SseParser = streaming.SseParser;
pub const WsOpcode = streaming.WsOpcode;
pub const computeWebSocketAccept = streaming.computeWebSocketAccept;
pub const decodeWsFrameAlloc = streaming.decodeWsFrameAlloc;
pub const encodeWsFrameAlloc = streaming.encodeWsFrameAlloc;
pub const verifyWebSocketAccept = streaming.verifyWebSocketAccept;
