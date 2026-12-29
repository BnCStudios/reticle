//! Runs upstream web platform tests in our browser and in the pinned Chrome.
//! This module holds the parts without processes, sockets and browsers.
//!
//! - checkout.zig, files.zig, plan.zig, markup.zig, meta.zig: the pinned files, and which are tests
//! - urls.zig, respond.zig, wrappers.zig, template.zig, harness_report.js: what the test server answers
//! - reference.zig, fonts.zig: comparing pictures, and the fonts for them
//! - results.zig, causes.zig, compare.zig: the report of a run, what stops tests, ours beside Chrome's
//!
//! Programs: main.zig runs tests (chrome.zig drives Chrome, server.zig is the server on a socket,
//! disk.zig reads the checkout), child.zig is one process of our engine (page.zig), compare_main.zig
//! compares two reports.

pub const causes = @import("causes.zig");
pub const checkout = @import("checkout.zig");
pub const compare = @import("compare.zig");
pub const Files = @import("files.zig").Files;
pub const fonts = @import("fonts.zig");
pub const markup = @import("markup.zig");
pub const meta = @import("meta.zig");
pub const plan = @import("plan.zig");
pub const reference = @import("reference.zig");
pub const respond = @import("respond.zig");
pub const results = @import("results.zig");
pub const template = @import("template.zig");
pub const urls = @import("urls.zig");
pub const wrappers = @import("wrappers.zig");
