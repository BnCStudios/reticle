//! Runs upstream web platform tests in our browser and in the pinned Chrome.
//! This module holds the parts without processes, sockets and browsers.
//!
//! checkout.zig        the pinned commit, the areas that run
//! files.zig           interface to the files of the checkout
//! plan.zig            which files are tests, of what kind, what they need
//! markup.zig          start tags of a file, for plan.zig
//! meta.zig            `// META:` lines of script tests
//! urls.zig            URLs as the runner writes them
//! respond.zig         answers of the test server
//! xhtml.zig           XHTML references as HTML, which is all our engine reads
//! wrappers.zig        pages that the server makes for script tests
//! template.zig        `{{host}}` and the like in `.sub.` files
//! harness_report.js   hands the results of testharness.js to the runner
//! reference.zig       comparing pictures of a test and its references
//! fonts.zig           what fontconfig reads for Chrome
//! results.zig         results, and the report of one run
//! causes.zig          what stops tests, from the messages of a report
//! compare.zig         our report beside Chrome's
//!
//! Programs: main.zig runs tests (chrome.zig drives Chrome, server.zig is the
//! server on a socket, disk.zig reads the checkout), child.zig is one process
//! of our engine (page.zig), compare_main.zig compares two reports.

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
pub const xhtml = @import("xhtml.zig");
