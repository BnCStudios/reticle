//! Fonts.
//!
//! Module map
//! - library: chooses and loads fonts; the entry point for text. describe: what a font file calls
//!   itself. host: the fonts installed on this machine.
//! - shaper: text to placed glyphs, for measuring and painting. shape: ligatures and kerning tables.
//! - bidi: which parts of a text run from right to left. bidi_tables: the characters that decide it.
//! - ttf: TrueType tables and outlines.
//! - glyph: one glyph to a coverage mask. cache: masks drawn before. contrast: coverage by text colour.
//! - hint_metrics, hint_outline, hint_segments, hint_edges, hint_stems, hint_cjk: the automatic hinter.
//! - bytecode, bytecode_state, bytecode_points: the interpreter of a font's own instructions.
//!   bytecode_glyph: glyphs fitted by them.
//! - synthetic: a small font for tests.
//! - aa_edge, aa_trapezoid, aa_convex, aa_path: exact coverage of lines and curves.

pub const library = @import("library.zig");
pub const describe = @import("describe.zig");
pub const shaper = @import("shaper.zig");
pub const bidi = @import("bidi.zig");
pub const ttf = @import("ttf.zig");
pub const glyph = @import("glyph.zig");
pub const cache = @import("cache.zig");
pub const contrast = @import("contrast.zig");
pub const synthetic = @import("synthetic.zig");
pub const aa_edge = @import("aa_edge.zig");
pub const aa_convex = @import("aa_convex.zig");
pub const aa_path = @import("aa_path.zig");

pub const Library = library.Library;
/// Only where there is a file system.
pub const InstalledFonts = if (@import("builtin").os.tag == .freestanding) opaque {} else @import("host.zig").InstalledFonts;
pub const Glyph = shaper.Glyph;
pub const Mask = glyph.Mask;
