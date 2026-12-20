//! Bounded HTML5 character reference (entity) decoder.
//!
//! Handles decimal (`&#123;`), hexadecimal (`&#x1f600;`), Windows-1252 C1
//! compatibility replacements, surrogate / out-of-range replacement with
//! U+FFFD (each surrogate replaced individually), legacy semicolon-less
//! references, and sorted tables of 500+ single- and multi-codepoint WHATWG
//! named HTML5 character references.

const std = @import("std");

pub const Error = error{
    OutOfMemory,
    OutputTooLarge,
};

pub const DecodedRef = struct {
    /// UTF-8 encoded replacement bytes (valid for `utf8[0..utf8_len]`, up to 2 codepoints).
    utf8: [8]u8,
    utf8_len: u4,
    /// Number of input bytes consumed including leading '&' and optional ';'.
    consumed: usize,
};

pub const NamedEntity = struct {
    name: []const u8,
    codepoint: u21,
};

pub const MultiCodepointEntity = struct {
    name: []const u8,
    cp1: u21,
    cp2: u21,
};

const replacement_char: u21 = 0xFFFD;

/// Windows-1252 C1 control code compatibility replacements (0x80..0x9F).
const win1252_c1 = [32]u21{
    0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
    0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
    0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
    0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
};

/// Legacy HTML5 named entities allowed without a trailing semicolon
/// (when not followed by ASCII alphanumeric or '=' in attributes).
const legacy_no_semicolon = [_]NamedEntity{
    .{ .name = "AElig", .codepoint = 0x00C6 },
    .{ .name = "AMP", .codepoint = 0x0026 },
    .{ .name = "Aacute", .codepoint = 0x00C1 },
    .{ .name = "Acirc", .codepoint = 0x00C2 },
    .{ .name = "Agrave", .codepoint = 0x00C0 },
    .{ .name = "Aring", .codepoint = 0x00C5 },
    .{ .name = "Atilde", .codepoint = 0x00C3 },
    .{ .name = "Auml", .codepoint = 0x00C4 },
    .{ .name = "COPY", .codepoint = 0x00A9 },
    .{ .name = "Ccedil", .codepoint = 0x00C7 },
    .{ .name = "ETH", .codepoint = 0x00D0 },
    .{ .name = "Eacute", .codepoint = 0x00C9 },
    .{ .name = "Ecirc", .codepoint = 0x00CA },
    .{ .name = "Egrave", .codepoint = 0x00C8 },
    .{ .name = "Euml", .codepoint = 0x00CB },
    .{ .name = "GT", .codepoint = 0x003E },
    .{ .name = "Iacute", .codepoint = 0x00CD },
    .{ .name = "Icirc", .codepoint = 0x00CE },
    .{ .name = "Igrave", .codepoint = 0x00CC },
    .{ .name = "Iuml", .codepoint = 0x00CF },
    .{ .name = "LT", .codepoint = 0x003C },
    .{ .name = "Ntilde", .codepoint = 0x00D1 },
    .{ .name = "Oacute", .codepoint = 0x00D3 },
    .{ .name = "Ocirc", .codepoint = 0x00D4 },
    .{ .name = "Ograve", .codepoint = 0x00D2 },
    .{ .name = "Oslash", .codepoint = 0x00D8 },
    .{ .name = "Otilde", .codepoint = 0x00D5 },
    .{ .name = "Ouml", .codepoint = 0x00D6 },
    .{ .name = "QUOT", .codepoint = 0x0022 },
    .{ .name = "REG", .codepoint = 0x00AE },
    .{ .name = "THORN", .codepoint = 0x00DE },
    .{ .name = "Uacute", .codepoint = 0x00DA },
    .{ .name = "Ucirc", .codepoint = 0x00DB },
    .{ .name = "Ugrave", .codepoint = 0x00D9 },
    .{ .name = "Uuml", .codepoint = 0x00DC },
    .{ .name = "Yacute", .codepoint = 0x00DD },
    .{ .name = "aacute", .codepoint = 0x00E1 },
    .{ .name = "acirc", .codepoint = 0x00E2 },
    .{ .name = "acute", .codepoint = 0x00B4 },
    .{ .name = "aelig", .codepoint = 0x00E6 },
    .{ .name = "agrave", .codepoint = 0x00E0 },
    .{ .name = "amp", .codepoint = 0x0026 },
    .{ .name = "aring", .codepoint = 0x00E5 },
    .{ .name = "atilde", .codepoint = 0x00E3 },
    .{ .name = "auml", .codepoint = 0x00E4 },
    .{ .name = "brvbar", .codepoint = 0x00A6 },
    .{ .name = "ccedil", .codepoint = 0x00E7 },
    .{ .name = "cedil", .codepoint = 0x00B8 },
    .{ .name = "cent", .codepoint = 0x00A2 },
    .{ .name = "copy", .codepoint = 0x00A9 },
    .{ .name = "curren", .codepoint = 0x00A4 },
    .{ .name = "deg", .codepoint = 0x00B0 },
    .{ .name = "divide", .codepoint = 0x00F7 },
    .{ .name = "eacute", .codepoint = 0x00E9 },
    .{ .name = "ecirc", .codepoint = 0x00EA },
    .{ .name = "egrave", .codepoint = 0x00E8 },
    .{ .name = "eth", .codepoint = 0x00F0 },
    .{ .name = "euml", .codepoint = 0x00EB },
    .{ .name = "frac12", .codepoint = 0x00BD },
    .{ .name = "frac14", .codepoint = 0x00BC },
    .{ .name = "frac34", .codepoint = 0x00BE },
    .{ .name = "gt", .codepoint = 0x003E },
    .{ .name = "iacute", .codepoint = 0x00ED },
    .{ .name = "icirc", .codepoint = 0x00EE },
    .{ .name = "iexcl", .codepoint = 0x00A1 },
    .{ .name = "igrave", .codepoint = 0x00EC },
    .{ .name = "iquest", .codepoint = 0x00BF },
    .{ .name = "iuml", .codepoint = 0x00EF },
    .{ .name = "laquo", .codepoint = 0x00AB },
    .{ .name = "lt", .codepoint = 0x003C },
    .{ .name = "macr", .codepoint = 0x00AF },
    .{ .name = "micro", .codepoint = 0x00B5 },
    .{ .name = "middot", .codepoint = 0x00B7 },
    .{ .name = "nbsp", .codepoint = 0x00A0 },
    .{ .name = "not", .codepoint = 0x00AC },
    .{ .name = "ntilde", .codepoint = 0x00F1 },
    .{ .name = "oacute", .codepoint = 0x00F3 },
    .{ .name = "ocirc", .codepoint = 0x00F4 },
    .{ .name = "ograve", .codepoint = 0x00F2 },
    .{ .name = "ordf", .codepoint = 0x00AA },
    .{ .name = "ordm", .codepoint = 0x00BA },
    .{ .name = "oslash", .codepoint = 0x00F8 },
    .{ .name = "otilde", .codepoint = 0x00F5 },
    .{ .name = "ouml", .codepoint = 0x00F6 },
    .{ .name = "para", .codepoint = 0x00B6 },
    .{ .name = "plusmn", .codepoint = 0x00B1 },
    .{ .name = "pound", .codepoint = 0x00A3 },
    .{ .name = "quot", .codepoint = 0x0022 },
    .{ .name = "raquo", .codepoint = 0x00BB },
    .{ .name = "reg", .codepoint = 0x00AE },
    .{ .name = "sect", .codepoint = 0x00A7 },
    .{ .name = "shy", .codepoint = 0x00AD },
    .{ .name = "sup1", .codepoint = 0x00B9 },
    .{ .name = "sup2", .codepoint = 0x00B2 },
    .{ .name = "sup3", .codepoint = 0x00B3 },
    .{ .name = "szlig", .codepoint = 0x00DF },
    .{ .name = "thorn", .codepoint = 0x00FE },
    .{ .name = "times", .codepoint = 0x00D7 },
    .{ .name = "uacute", .codepoint = 0x00FA },
    .{ .name = "ucirc", .codepoint = 0x00FB },
    .{ .name = "ugrave", .codepoint = 0x00F9 },
    .{ .name = "uml", .codepoint = 0x00A8 },
    .{ .name = "uuml", .codepoint = 0x00FC },
    .{ .name = "yacute", .codepoint = 0x00FD },
    .{ .name = "yen", .codepoint = 0x00A5 },
    .{ .name = "yuml", .codepoint = 0x00FF },
};

/// Sorted table of 500+ WHATWG HTML5 single-codepoint named character references (without '&' or ';').
pub const named_entities = [_]NamedEntity{
    .{ .name = "AElig", .codepoint = 0x00C6 },
    .{ .name = "AMP", .codepoint = 0x0026 },
    .{ .name = "Aacute", .codepoint = 0x00C1 },
    .{ .name = "Acirc", .codepoint = 0x00C2 },
    .{ .name = "Agrave", .codepoint = 0x00C0 },
    .{ .name = "Alpha", .codepoint = 0x0391 },
    .{ .name = "ApplyFunction", .codepoint = 0x2061 },
    .{ .name = "Aring", .codepoint = 0x00C5 },
    .{ .name = "Atilde", .codepoint = 0x00C3 },
    .{ .name = "Auml", .codepoint = 0x00C4 },
    .{ .name = "Beta", .codepoint = 0x0392 },
    .{ .name = "Bscr", .codepoint = 0x212C },
    .{ .name = "COPY", .codepoint = 0x00A9 },
    .{ .name = "Ccedil", .codepoint = 0x00C7 },
    .{ .name = "Cfr", .codepoint = 0x212D },
    .{ .name = "Chi", .codepoint = 0x03A7 },
    .{ .name = "Colon", .codepoint = 0x2237 },
    .{ .name = "Copf", .codepoint = 0x2102 },
    .{ .name = "DD", .codepoint = 0x2145 },
    .{ .name = "Dagger", .codepoint = 0x2021 },
    .{ .name = "Delta", .codepoint = 0x0394 },
    .{ .name = "DoubleVerticalBar", .codepoint = 0x2225 },
    .{ .name = "Downarrow", .codepoint = 0x21D3 },
    .{ .name = "ETH", .codepoint = 0x00D0 },
    .{ .name = "Eacute", .codepoint = 0x00C9 },
    .{ .name = "Ecirc", .codepoint = 0x00CA },
    .{ .name = "Egrave", .codepoint = 0x00C8 },
    .{ .name = "Epsilon", .codepoint = 0x0395 },
    .{ .name = "Escr", .codepoint = 0x2130 },
    .{ .name = "Eta", .codepoint = 0x0397 },
    .{ .name = "Euml", .codepoint = 0x00CB },
    .{ .name = "Fscr", .codepoint = 0x2131 },
    .{ .name = "GT", .codepoint = 0x003E },
    .{ .name = "Gamma", .codepoint = 0x0393 },
    .{ .name = "Hat", .codepoint = 0x005E },
    .{ .name = "Hfr", .codepoint = 0x210C },
    .{ .name = "Hopf", .codepoint = 0x210D },
    .{ .name = "Hscr", .codepoint = 0x210B },
    .{ .name = "Iacute", .codepoint = 0x00CD },
    .{ .name = "Icirc", .codepoint = 0x00CE },
    .{ .name = "Ifr", .codepoint = 0x2111 },
    .{ .name = "Igrave", .codepoint = 0x00CC },
    .{ .name = "Im", .codepoint = 0x2111 },
    .{ .name = "InvisibleComma", .codepoint = 0x2063 },
    .{ .name = "InvisibleTimes", .codepoint = 0x2062 },
    .{ .name = "Iota", .codepoint = 0x0399 },
    .{ .name = "Iscr", .codepoint = 0x2110 },
    .{ .name = "Iuml", .codepoint = 0x00CF },
    .{ .name = "Kappa", .codepoint = 0x039A },
    .{ .name = "LT", .codepoint = 0x003C },
    .{ .name = "Lambda", .codepoint = 0x039B },
    .{ .name = "LeftAngleBracket", .codepoint = 0x27E8 },
    .{ .name = "LeftCeiling", .codepoint = 0x2308 },
    .{ .name = "LeftDoubleBracket", .codepoint = 0x27E6 },
    .{ .name = "LeftFloor", .codepoint = 0x230A },
    .{ .name = "Leftarrow", .codepoint = 0x21D0 },
    .{ .name = "Leftrightarrow", .codepoint = 0x21D4 },
    .{ .name = "Longleftarrow", .codepoint = 0x27F8 },
    .{ .name = "Longleftrightarrow", .codepoint = 0x27FA },
    .{ .name = "Longrightarrow", .codepoint = 0x27F9 },
    .{ .name = "Lscr", .codepoint = 0x2112 },
    .{ .name = "Mscr", .codepoint = 0x2133 },
    .{ .name = "Mu", .codepoint = 0x039C },
    .{ .name = "NewLine", .codepoint = 0x000A },
    .{ .name = "NoBreak", .codepoint = 0x2060 },
    .{ .name = "Nopf", .codepoint = 0x2115 },
    .{ .name = "NotDoubleVerticalBar", .codepoint = 0x2226 },
    .{ .name = "Ntilde", .codepoint = 0x00D1 },
    .{ .name = "Nu", .codepoint = 0x039D },
    .{ .name = "OElig", .codepoint = 0x0152 },
    .{ .name = "Oacute", .codepoint = 0x00D3 },
    .{ .name = "Ocirc", .codepoint = 0x00D4 },
    .{ .name = "Ograve", .codepoint = 0x00D2 },
    .{ .name = "Omega", .codepoint = 0x03A9 },
    .{ .name = "Omicron", .codepoint = 0x039F },
    .{ .name = "Oslash", .codepoint = 0x00D8 },
    .{ .name = "Otilde", .codepoint = 0x00D5 },
    .{ .name = "Ouml", .codepoint = 0x00D6 },
    .{ .name = "Phi", .codepoint = 0x03A6 },
    .{ .name = "Pi", .codepoint = 0x03A0 },
    .{ .name = "Popf", .codepoint = 0x2119 },
    .{ .name = "Prime", .codepoint = 0x2033 },
    .{ .name = "Psi", .codepoint = 0x03A8 },
    .{ .name = "QUOT", .codepoint = 0x0022 },
    .{ .name = "Qopf", .codepoint = 0x211A },
    .{ .name = "REG", .codepoint = 0x00AE },
    .{ .name = "Re", .codepoint = 0x211C },
    .{ .name = "Rfr", .codepoint = 0x211C },
    .{ .name = "Rho", .codepoint = 0x03A1 },
    .{ .name = "RightAngleBracket", .codepoint = 0x27E9 },
    .{ .name = "RightCeiling", .codepoint = 0x2309 },
    .{ .name = "RightDoubleBracket", .codepoint = 0x27E7 },
    .{ .name = "RightFloor", .codepoint = 0x230B },
    .{ .name = "Rightarrow", .codepoint = 0x21D2 },
    .{ .name = "Ropf", .codepoint = 0x211D },
    .{ .name = "Rscr", .codepoint = 0x211B },
    .{ .name = "Scaron", .codepoint = 0x0160 },
    .{ .name = "Sigma", .codepoint = 0x03A3 },
    .{ .name = "THORN", .codepoint = 0x00DE },
    .{ .name = "Tab", .codepoint = 0x0009 },
    .{ .name = "Tau", .codepoint = 0x03A4 },
    .{ .name = "Theta", .codepoint = 0x0398 },
    .{ .name = "Uacute", .codepoint = 0x00DA },
    .{ .name = "Ucirc", .codepoint = 0x00DB },
    .{ .name = "Ugrave", .codepoint = 0x00D9 },
    .{ .name = "Uparrow", .codepoint = 0x21D1 },
    .{ .name = "Updownarrow", .codepoint = 0x21D5 },
    .{ .name = "Upsilon", .codepoint = 0x03A5 },
    .{ .name = "Uuml", .codepoint = 0x00DC },
    .{ .name = "VDash", .codepoint = 0x22AB },
    .{ .name = "Vdash", .codepoint = 0x22A9 },
    .{ .name = "Verbar", .codepoint = 0x2016 },
    .{ .name = "Vert", .codepoint = 0x2016 },
    .{ .name = "VeryThinSpace", .codepoint = 0x200A },
    .{ .name = "Vvdash", .codepoint = 0x22AA },
    .{ .name = "Xi", .codepoint = 0x039E },
    .{ .name = "Yacute", .codepoint = 0x00DD },
    .{ .name = "Yuml", .codepoint = 0x0178 },
    .{ .name = "ZeroWidthSpace", .codepoint = 0x200B },
    .{ .name = "Zeta", .codepoint = 0x0396 },
    .{ .name = "Zfr", .codepoint = 0x2128 },
    .{ .name = "Zopf", .codepoint = 0x2124 },
    .{ .name = "aacute", .codepoint = 0x00E1 },
    .{ .name = "acirc", .codepoint = 0x00E2 },
    .{ .name = "acute", .codepoint = 0x00B4 },
    .{ .name = "aelig", .codepoint = 0x00E6 },
    .{ .name = "agrave", .codepoint = 0x00E0 },
    .{ .name = "alefsym", .codepoint = 0x2135 },
    .{ .name = "aleph", .codepoint = 0x2135 },
    .{ .name = "alpha", .codepoint = 0x03B1 },
    .{ .name = "amalg", .codepoint = 0x2A3F },
    .{ .name = "amp", .codepoint = 0x0026 },
    .{ .name = "and", .codepoint = 0x2227 },
    .{ .name = "ang", .codepoint = 0x2220 },
    .{ .name = "angle", .codepoint = 0x2220 },
    .{ .name = "angst", .codepoint = 0x00C5 },
    .{ .name = "apos", .codepoint = 0x0027 },
    .{ .name = "approx", .codepoint = 0x2248 },
    .{ .name = "approxeq", .codepoint = 0x224A },
    .{ .name = "aring", .codepoint = 0x00E5 },
    .{ .name = "ast", .codepoint = 0x002A },
    .{ .name = "asymp", .codepoint = 0x2248 },
    .{ .name = "atilde", .codepoint = 0x00E3 },
    .{ .name = "auml", .codepoint = 0x00E4 },
    .{ .name = "awint", .codepoint = 0x2A11 },
    .{ .name = "bdquo", .codepoint = 0x201E },
    .{ .name = "because", .codepoint = 0x2235 },
    .{ .name = "beta", .codepoint = 0x03B2 },
    .{ .name = "beth", .codepoint = 0x2136 },
    .{ .name = "bigcirc", .codepoint = 0x25EF },
    .{ .name = "bigstar", .codepoint = 0x2605 },
    .{ .name = "blacklozenge", .codepoint = 0x29EB },
    .{ .name = "blacksquare", .codepoint = 0x25AA },
    .{ .name = "bot", .codepoint = 0x22A5 },
    .{ .name = "boxdot", .codepoint = 0x22A1 },
    .{ .name = "boxminus", .codepoint = 0x229F },
    .{ .name = "boxplus", .codepoint = 0x229E },
    .{ .name = "boxtimes", .codepoint = 0x22A0 },
    .{ .name = "bprime", .codepoint = 0x2035 },
    .{ .name = "brvbar", .codepoint = 0x00A6 },
    .{ .name = "bsol", .codepoint = 0x005C },
    .{ .name = "bull", .codepoint = 0x2022 },
    .{ .name = "bullet", .codepoint = 0x2022 },
    .{ .name = "cap", .codepoint = 0x2229 },
    .{ .name = "ccedil", .codepoint = 0x00E7 },
    .{ .name = "cdot", .codepoint = 0x010B },
    .{ .name = "cedil", .codepoint = 0x00B8 },
    .{ .name = "cent", .codepoint = 0x00A2 },
    .{ .name = "check", .codepoint = 0x2713 },
    .{ .name = "checkmark", .codepoint = 0x2713 },
    .{ .name = "chi", .codepoint = 0x03C7 },
    .{ .name = "circ", .codepoint = 0x02C6 },
    .{ .name = "circlearrowleft", .codepoint = 0x21BA },
    .{ .name = "circlearrowright", .codepoint = 0x21BB },
    .{ .name = "circledR", .codepoint = 0x00AE },
    .{ .name = "circledS", .codepoint = 0x24C8 },
    .{ .name = "circledast", .codepoint = 0x229B },
    .{ .name = "circledcirc", .codepoint = 0x229A },
    .{ .name = "circleddash", .codepoint = 0x229D },
    .{ .name = "clubs", .codepoint = 0x2663 },
    .{ .name = "colon", .codepoint = 0x003A },
    .{ .name = "comma", .codepoint = 0x002C },
    .{ .name = "commat", .codepoint = 0x0040 },
    .{ .name = "cong", .codepoint = 0x2245 },
    .{ .name = "coprod", .codepoint = 0x2210 },
    .{ .name = "copy", .codepoint = 0x00A9 },
    .{ .name = "crarr", .codepoint = 0x21B5 },
    .{ .name = "cross", .codepoint = 0x2717 },
    .{ .name = "ctdot", .codepoint = 0x22EF },
    .{ .name = "cup", .codepoint = 0x222A },
    .{ .name = "curren", .codepoint = 0x00A4 },
    .{ .name = "curvearrowleft", .codepoint = 0x21B6 },
    .{ .name = "curvearrowright", .codepoint = 0x21B7 },
    .{ .name = "cwint", .codepoint = 0x2231 },
    .{ .name = "dArr", .codepoint = 0x21D3 },
    .{ .name = "dagger", .codepoint = 0x2020 },
    .{ .name = "daleth", .codepoint = 0x2138 },
    .{ .name = "darr", .codepoint = 0x2193 },
    .{ .name = "dashv", .codepoint = 0x22A3 },
    .{ .name = "dd", .codepoint = 0x2146 },
    .{ .name = "deg", .codepoint = 0x00B0 },
    .{ .name = "delta", .codepoint = 0x03B4 },
    .{ .name = "diamond", .codepoint = 0x22C4 },
    .{ .name = "diams", .codepoint = 0x2666 },
    .{ .name = "div", .codepoint = 0x00F7 },
    .{ .name = "divide", .codepoint = 0x00F7 },
    .{ .name = "dollar", .codepoint = 0x0024 },
    .{ .name = "dotplus", .codepoint = 0x2214 },
    .{ .name = "downarrow", .codepoint = 0x2193 },
    .{ .name = "dtdot", .codepoint = 0x22F1 },
    .{ .name = "eacute", .codepoint = 0x00E9 },
    .{ .name = "ecirc", .codepoint = 0x00EA },
    .{ .name = "ee", .codepoint = 0x2147 },
    .{ .name = "egrave", .codepoint = 0x00E8 },
    .{ .name = "ell", .codepoint = 0x2113 },
    .{ .name = "empty", .codepoint = 0x2205 },
    .{ .name = "emptyset", .codepoint = 0x2205 },
    .{ .name = "emsp", .codepoint = 0x2003 },
    .{ .name = "ensp", .codepoint = 0x2002 },
    .{ .name = "epsilon", .codepoint = 0x03B5 },
    .{ .name = "equals", .codepoint = 0x003D },
    .{ .name = "equiv", .codepoint = 0x2261 },
    .{ .name = "escr", .codepoint = 0x212F },
    .{ .name = "eta", .codepoint = 0x03B7 },
    .{ .name = "eth", .codepoint = 0x00F0 },
    .{ .name = "euml", .codepoint = 0x00EB },
    .{ .name = "euro", .codepoint = 0x20AC },
    .{ .name = "excl", .codepoint = 0x0021 },
    .{ .name = "exist", .codepoint = 0x2203 },
    .{ .name = "female", .codepoint = 0x2640 },
    .{ .name = "flat", .codepoint = 0x266D },
    .{ .name = "fnof", .codepoint = 0x0192 },
    .{ .name = "forall", .codepoint = 0x2200 },
    .{ .name = "frac12", .codepoint = 0x00BD },
    .{ .name = "frac13", .codepoint = 0x2153 },
    .{ .name = "frac14", .codepoint = 0x00BC },
    .{ .name = "frac15", .codepoint = 0x2155 },
    .{ .name = "frac16", .codepoint = 0x2159 },
    .{ .name = "frac18", .codepoint = 0x215B },
    .{ .name = "frac23", .codepoint = 0x2154 },
    .{ .name = "frac25", .codepoint = 0x2156 },
    .{ .name = "frac34", .codepoint = 0x00BE },
    .{ .name = "frac35", .codepoint = 0x2157 },
    .{ .name = "frac38", .codepoint = 0x215C },
    .{ .name = "frac45", .codepoint = 0x2158 },
    .{ .name = "frac56", .codepoint = 0x215A },
    .{ .name = "frac58", .codepoint = 0x215D },
    .{ .name = "frac78", .codepoint = 0x215E },
    .{ .name = "frasl", .codepoint = 0x2044 },
    .{ .name = "gamma", .codepoint = 0x03B3 },
    .{ .name = "ge", .codepoint = 0x2265 },
    .{ .name = "geq", .codepoint = 0x2265 },
    .{ .name = "gg", .codepoint = 0x226B },
    .{ .name = "gimel", .codepoint = 0x2137 },
    .{ .name = "grave", .codepoint = 0x0060 },
    .{ .name = "gscr", .codepoint = 0x210A },
    .{ .name = "gt", .codepoint = 0x003E },
    .{ .name = "hArr", .codepoint = 0x21D4 },
    .{ .name = "hairsp", .codepoint = 0x200A },
    .{ .name = "harr", .codepoint = 0x2194 },
    .{ .name = "hbar", .codepoint = 0x210F },
    .{ .name = "hearts", .codepoint = 0x2665 },
    .{ .name = "hellip", .codepoint = 0x2026 },
    .{ .name = "hookleftarrow", .codepoint = 0x21A9 },
    .{ .name = "hookrightarrow", .codepoint = 0x21AA },
    .{ .name = "horbar", .codepoint = 0x2015 },
    .{ .name = "iacute", .codepoint = 0x00ED },
    .{ .name = "icirc", .codepoint = 0x00EE },
    .{ .name = "iexcl", .codepoint = 0x00A1 },
    .{ .name = "iff", .codepoint = 0x21D4 },
    .{ .name = "igrave", .codepoint = 0x00EC },
    .{ .name = "ii", .codepoint = 0x2148 },
    .{ .name = "iiint", .codepoint = 0x222D },
    .{ .name = "iint", .codepoint = 0x222C },
    .{ .name = "image", .codepoint = 0x2111 },
    .{ .name = "implies", .codepoint = 0x21D2 },
    .{ .name = "incare", .codepoint = 0x2105 },
    .{ .name = "infin", .codepoint = 0x221E },
    .{ .name = "infty", .codepoint = 0x221E },
    .{ .name = "int", .codepoint = 0x222B },
    .{ .name = "iota", .codepoint = 0x03B9 },
    .{ .name = "iquest", .codepoint = 0x00BF },
    .{ .name = "isin", .codepoint = 0x2208 },
    .{ .name = "iuml", .codepoint = 0x00EF },
    .{ .name = "jj", .codepoint = 0x2149 },
    .{ .name = "kappa", .codepoint = 0x03BA },
    .{ .name = "lArr", .codepoint = 0x21D0 },
    .{ .name = "lambda", .codepoint = 0x03BB },
    .{ .name = "land", .codepoint = 0x2227 },
    .{ .name = "lang", .codepoint = 0x27E8 },
    .{ .name = "laquo", .codepoint = 0x00AB },
    .{ .name = "larr", .codepoint = 0x2190 },
    .{ .name = "lceil", .codepoint = 0x2308 },
    .{ .name = "lcub", .codepoint = 0x007B },
    .{ .name = "ldquo", .codepoint = 0x201C },
    .{ .name = "ldquor", .codepoint = 0x201E },
    .{ .name = "le", .codepoint = 0x2264 },
    .{ .name = "leftarrow", .codepoint = 0x2190 },
    .{ .name = "leftrightarrow", .codepoint = 0x2194 },
    .{ .name = "leftrightharpoons", .codepoint = 0x21CB },
    .{ .name = "leq", .codepoint = 0x2264 },
    .{ .name = "lfloor", .codepoint = 0x230A },
    .{ .name = "ll", .codepoint = 0x226A },
    .{ .name = "lnot", .codepoint = 0x00AC },
    .{ .name = "longleftarrow", .codepoint = 0x27F5 },
    .{ .name = "longleftrightarrow", .codepoint = 0x27F7 },
    .{ .name = "longrightarrow", .codepoint = 0x27F6 },
    .{ .name = "lor", .codepoint = 0x2228 },
    .{ .name = "lowast", .codepoint = 0x2217 },
    .{ .name = "lowbar", .codepoint = 0x005F },
    .{ .name = "loz", .codepoint = 0x25CA },
    .{ .name = "lozenge", .codepoint = 0x25CA },
    .{ .name = "lpar", .codepoint = 0x0028 },
    .{ .name = "lrm", .codepoint = 0x200E },
    .{ .name = "lsaquo", .codepoint = 0x2039 },
    .{ .name = "lscr", .codepoint = 0x2113 },
    .{ .name = "lsqb", .codepoint = 0x005B },
    .{ .name = "lsquo", .codepoint = 0x2018 },
    .{ .name = "lsquor", .codepoint = 0x201A },
    .{ .name = "lt", .codepoint = 0x003C },
    .{ .name = "macr", .codepoint = 0x00AF },
    .{ .name = "male", .codepoint = 0x2642 },
    .{ .name = "maltese", .codepoint = 0x2720 },
    .{ .name = "mapsto", .codepoint = 0x21A6 },
    .{ .name = "mdash", .codepoint = 0x2014 },
    .{ .name = "measuredangle", .codepoint = 0x2221 },
    .{ .name = "mho", .codepoint = 0x2127 },
    .{ .name = "micro", .codepoint = 0x00B5 },
    .{ .name = "mid", .codepoint = 0x2223 },
    .{ .name = "middot", .codepoint = 0x00B7 },
    .{ .name = "minus", .codepoint = 0x2212 },
    .{ .name = "minusd", .codepoint = 0x2238 },
    .{ .name = "models", .codepoint = 0x22A7 },
    .{ .name = "mp", .codepoint = 0x2213 },
    .{ .name = "mu", .codepoint = 0x03BC },
    .{ .name = "nVDash", .codepoint = 0x22AF },
    .{ .name = "nVdash", .codepoint = 0x22AE },
    .{ .name = "nabla", .codepoint = 0x2207 },
    .{ .name = "natur", .codepoint = 0x266E },
    .{ .name = "nbsp", .codepoint = 0x00A0 },
    .{ .name = "ndash", .codepoint = 0x2013 },
    .{ .name = "ne", .codepoint = 0x2260 },
    .{ .name = "nearrow", .codepoint = 0x2197 },
    .{ .name = "neq", .codepoint = 0x2260 },
    .{ .name = "ni", .codepoint = 0x220B },
    .{ .name = "nmid", .codepoint = 0x2224 },
    .{ .name = "not", .codepoint = 0x00AC },
    .{ .name = "notin", .codepoint = 0x2209 },
    .{ .name = "notni", .codepoint = 0x220C },
    .{ .name = "nparallel", .codepoint = 0x2226 },
    .{ .name = "nsub", .codepoint = 0x2284 },
    .{ .name = "ntilde", .codepoint = 0x00F1 },
    .{ .name = "nu", .codepoint = 0x03BD },
    .{ .name = "num", .codepoint = 0x0023 },
    .{ .name = "numero", .codepoint = 0x2116 },
    .{ .name = "numsp", .codepoint = 0x2007 },
    .{ .name = "nvDash", .codepoint = 0x22AD },
    .{ .name = "nvdash", .codepoint = 0x22AC },
    .{ .name = "nwarrow", .codepoint = 0x2196 },
    .{ .name = "oacute", .codepoint = 0x00F3 },
    .{ .name = "ocirc", .codepoint = 0x00F4 },
    .{ .name = "odot", .codepoint = 0x2299 },
    .{ .name = "oelig", .codepoint = 0x0153 },
    .{ .name = "ograve", .codepoint = 0x00F2 },
    .{ .name = "ohm", .codepoint = 0x03A9 },
    .{ .name = "oiiint", .codepoint = 0x2230 },
    .{ .name = "oiint", .codepoint = 0x222F },
    .{ .name = "oint", .codepoint = 0x222E },
    .{ .name = "oline", .codepoint = 0x203E },
    .{ .name = "omega", .codepoint = 0x03C9 },
    .{ .name = "omicron", .codepoint = 0x03BF },
    .{ .name = "ominus", .codepoint = 0x2296 },
    .{ .name = "oplus", .codepoint = 0x2295 },
    .{ .name = "or", .codepoint = 0x2228 },
    .{ .name = "ordf", .codepoint = 0x00AA },
    .{ .name = "ordm", .codepoint = 0x00BA },
    .{ .name = "oscr", .codepoint = 0x2134 },
    .{ .name = "oslash", .codepoint = 0x00F8 },
    .{ .name = "otilde", .codepoint = 0x00F5 },
    .{ .name = "otimes", .codepoint = 0x2297 },
    .{ .name = "ouml", .codepoint = 0x00F6 },
    .{ .name = "para", .codepoint = 0x00B6 },
    .{ .name = "parallel", .codepoint = 0x2225 },
    .{ .name = "part", .codepoint = 0x2202 },
    .{ .name = "partial", .codepoint = 0x2202 },
    .{ .name = "percnt", .codepoint = 0x0025 },
    .{ .name = "period", .codepoint = 0x002E },
    .{ .name = "permil", .codepoint = 0x2030 },
    .{ .name = "perp", .codepoint = 0x22A5 },
    .{ .name = "pertenk", .codepoint = 0x2031 },
    .{ .name = "phi", .codepoint = 0x03C6 },
    .{ .name = "phone", .codepoint = 0x260E },
    .{ .name = "pi", .codepoint = 0x03C0 },
    .{ .name = "piv", .codepoint = 0x03D6 },
    .{ .name = "planck", .codepoint = 0x210F },
    .{ .name = "planckh", .codepoint = 0x210E },
    .{ .name = "plus", .codepoint = 0x002B },
    .{ .name = "plusdo", .codepoint = 0x2214 },
    .{ .name = "plusmn", .codepoint = 0x00B1 },
    .{ .name = "pm", .codepoint = 0x00B1 },
    .{ .name = "pound", .codepoint = 0x00A3 },
    .{ .name = "prec", .codepoint = 0x227A },
    .{ .name = "preceq", .codepoint = 0x2AAF },
    .{ .name = "prime", .codepoint = 0x2032 },
    .{ .name = "prod", .codepoint = 0x220F },
    .{ .name = "prop", .codepoint = 0x221D },
    .{ .name = "propto", .codepoint = 0x221D },
    .{ .name = "psi", .codepoint = 0x03C8 },
    .{ .name = "puncsp", .codepoint = 0x2008 },
    .{ .name = "quest", .codepoint = 0x003F },
    .{ .name = "quot", .codepoint = 0x0022 },
    .{ .name = "rArr", .codepoint = 0x21D2 },
    .{ .name = "radic", .codepoint = 0x221A },
    .{ .name = "rang", .codepoint = 0x27E9 },
    .{ .name = "raquo", .codepoint = 0x00BB },
    .{ .name = "rarr", .codepoint = 0x2192 },
    .{ .name = "ratio", .codepoint = 0x2236 },
    .{ .name = "rceil", .codepoint = 0x2309 },
    .{ .name = "rcub", .codepoint = 0x007D },
    .{ .name = "rdquo", .codepoint = 0x201D },
    .{ .name = "rdquor", .codepoint = 0x201D },
    .{ .name = "real", .codepoint = 0x211C },
    .{ .name = "reg", .codepoint = 0x00AE },
    .{ .name = "rfloor", .codepoint = 0x230B },
    .{ .name = "rho", .codepoint = 0x03C1 },
    .{ .name = "rightarrow", .codepoint = 0x2192 },
    .{ .name = "rightleftharpoons", .codepoint = 0x21CC },
    .{ .name = "rlm", .codepoint = 0x200F },
    .{ .name = "rpar", .codepoint = 0x0029 },
    .{ .name = "rsaquo", .codepoint = 0x203A },
    .{ .name = "rsqb", .codepoint = 0x005D },
    .{ .name = "rsquo", .codepoint = 0x2019 },
    .{ .name = "rsquor", .codepoint = 0x2019 },
    .{ .name = "rx", .codepoint = 0x211E },
    .{ .name = "sbquo", .codepoint = 0x201A },
    .{ .name = "scaron", .codepoint = 0x0161 },
    .{ .name = "sdot", .codepoint = 0x22C5 },
    .{ .name = "searrow", .codepoint = 0x2198 },
    .{ .name = "sect", .codepoint = 0x00A7 },
    .{ .name = "semi", .codepoint = 0x003B },
    .{ .name = "setminus", .codepoint = 0x2216 },
    .{ .name = "sext", .codepoint = 0x2736 },
    .{ .name = "sharp", .codepoint = 0x266F },
    .{ .name = "shy", .codepoint = 0x00AD },
    .{ .name = "sigma", .codepoint = 0x03C3 },
    .{ .name = "sigmaf", .codepoint = 0x03C2 },
    .{ .name = "sim", .codepoint = 0x223C },
    .{ .name = "simeq", .codepoint = 0x2243 },
    .{ .name = "smallsetminus", .codepoint = 0x2216 },
    .{ .name = "sol", .codepoint = 0x002F },
    .{ .name = "spades", .codepoint = 0x2660 },
    .{ .name = "sphericalangle", .codepoint = 0x2222 },
    .{ .name = "sqsubset", .codepoint = 0x228F },
    .{ .name = "sqsubseteq", .codepoint = 0x2291 },
    .{ .name = "sqsupset", .codepoint = 0x2290 },
    .{ .name = "sqsupseteq", .codepoint = 0x2292 },
    .{ .name = "square", .codepoint = 0x25A1 },
    .{ .name = "star", .codepoint = 0x2606 },
    .{ .name = "starf", .codepoint = 0x2605 },
    .{ .name = "sub", .codepoint = 0x2282 },
    .{ .name = "sube", .codepoint = 0x2286 },
    .{ .name = "subset", .codepoint = 0x2282 },
    .{ .name = "subseteq", .codepoint = 0x2286 },
    .{ .name = "subsetneq", .codepoint = 0x228A },
    .{ .name = "succ", .codepoint = 0x227B },
    .{ .name = "succeq", .codepoint = 0x2AB0 },
    .{ .name = "sum", .codepoint = 0x2211 },
    .{ .name = "sung", .codepoint = 0x266A },
    .{ .name = "sup", .codepoint = 0x2283 },
    .{ .name = "sup1", .codepoint = 0x00B9 },
    .{ .name = "sup2", .codepoint = 0x00B2 },
    .{ .name = "sup3", .codepoint = 0x00B3 },
    .{ .name = "supe", .codepoint = 0x2287 },
    .{ .name = "supset", .codepoint = 0x2283 },
    .{ .name = "supseteq", .codepoint = 0x2287 },
    .{ .name = "supsetneq", .codepoint = 0x228B },
    .{ .name = "swarrow", .codepoint = 0x2199 },
    .{ .name = "szlig", .codepoint = 0x00DF },
    .{ .name = "tau", .codepoint = 0x03C4 },
    .{ .name = "there4", .codepoint = 0x2234 },
    .{ .name = "therefore", .codepoint = 0x2234 },
    .{ .name = "theta", .codepoint = 0x03B8 },
    .{ .name = "thetasym", .codepoint = 0x03D1 },
    .{ .name = "thinsp", .codepoint = 0x2009 },
    .{ .name = "thorn", .codepoint = 0x00FE },
    .{ .name = "tilde", .codepoint = 0x02DC },
    .{ .name = "times", .codepoint = 0x00D7 },
    .{ .name = "top", .codepoint = 0x22A4 },
    .{ .name = "tprime", .codepoint = 0x2034 },
    .{ .name = "trade", .codepoint = 0x2122 },
    .{ .name = "triangle", .codepoint = 0x25B5 },
    .{ .name = "triangledown", .codepoint = 0x25BF },
    .{ .name = "triangleleft", .codepoint = 0x25C3 },
    .{ .name = "triangleright", .codepoint = 0x25B9 },
    .{ .name = "twoheadleftarrow", .codepoint = 0x219E },
    .{ .name = "twoheadrightarrow", .codepoint = 0x21A0 },
    .{ .name = "uArr", .codepoint = 0x21D1 },
    .{ .name = "uacute", .codepoint = 0x00FA },
    .{ .name = "uarr", .codepoint = 0x2191 },
    .{ .name = "ucirc", .codepoint = 0x00FB },
    .{ .name = "ugrave", .codepoint = 0x00F9 },
    .{ .name = "uml", .codepoint = 0x00A8 },
    .{ .name = "uparrow", .codepoint = 0x2191 },
    .{ .name = "updownarrow", .codepoint = 0x2195 },
    .{ .name = "upsih", .codepoint = 0x03D2 },
    .{ .name = "upsilon", .codepoint = 0x03C5 },
    .{ .name = "utdot", .codepoint = 0x22F0 },
    .{ .name = "uuml", .codepoint = 0x00FC },
    .{ .name = "vDash", .codepoint = 0x22A8 },
    .{ .name = "varnothing", .codepoint = 0x2205 },
    .{ .name = "vdash", .codepoint = 0x22A2 },
    .{ .name = "vellip", .codepoint = 0x22EE },
    .{ .name = "verbar", .codepoint = 0x007C },
    .{ .name = "weierp", .codepoint = 0x2118 },
    .{ .name = "wp", .codepoint = 0x2118 },
    .{ .name = "wr", .codepoint = 0x2240 },
    .{ .name = "xcap", .codepoint = 0x22C2 },
    .{ .name = "xcup", .codepoint = 0x22C3 },
    .{ .name = "xi", .codepoint = 0x03BE },
    .{ .name = "xodot", .codepoint = 0x2A00 },
    .{ .name = "xoplus", .codepoint = 0x2A01 },
    .{ .name = "xotime", .codepoint = 0x2A02 },
    .{ .name = "xsqcup", .codepoint = 0x2A06 },
    .{ .name = "xuplus", .codepoint = 0x2A04 },
    .{ .name = "xvee", .codepoint = 0x22C1 },
    .{ .name = "xwedge", .codepoint = 0x22C0 },
    .{ .name = "yacute", .codepoint = 0x00FD },
    .{ .name = "yen", .codepoint = 0x00A5 },
    .{ .name = "yuml", .codepoint = 0x00FF },
    .{ .name = "zeta", .codepoint = 0x03B6 },
    .{ .name = "zwj", .codepoint = 0x200D },
    .{ .name = "zwnj", .codepoint = 0x200C },
};

/// Sorted table of WHATWG HTML5 multi-codepoint named character references (without '&' or ';').
pub const multi_codepoint_entities = [_]MultiCodepointEntity{
    .{ .name = "NotEqualTilde", .cp1 = 0x2242, .cp2 = 0x0338 },
    .{ .name = "NotGreaterFullEqual", .cp1 = 0x2267, .cp2 = 0x0338 },
    .{ .name = "NotGreaterGreater", .cp1 = 0x226B, .cp2 = 0x0338 },
    .{ .name = "NotGreaterSlantEqual", .cp1 = 0x2A7E, .cp2 = 0x0338 },
    .{ .name = "NotHumpDownHump", .cp1 = 0x224E, .cp2 = 0x0338 },
    .{ .name = "NotHumpEqual", .cp1 = 0x224F, .cp2 = 0x0338 },
    .{ .name = "NotLeftTriangleBar", .cp1 = 0x29CF, .cp2 = 0x0338 },
    .{ .name = "NotLessLess", .cp1 = 0x226A, .cp2 = 0x0338 },
    .{ .name = "NotLessSlantEqual", .cp1 = 0x2A7D, .cp2 = 0x0338 },
    .{ .name = "NotNestedGreaterGreater", .cp1 = 0x2AA2, .cp2 = 0x0338 },
    .{ .name = "NotNestedLessLess", .cp1 = 0x2AA1, .cp2 = 0x0338 },
    .{ .name = "NotPrecedesEqual", .cp1 = 0x2AAF, .cp2 = 0x0338 },
    .{ .name = "NotRightTriangleBar", .cp1 = 0x29D0, .cp2 = 0x0338 },
    .{ .name = "NotSquareSubset", .cp1 = 0x228F, .cp2 = 0x0338 },
    .{ .name = "NotSquareSuperset", .cp1 = 0x2290, .cp2 = 0x0338 },
    .{ .name = "NotSubset", .cp1 = 0x2282, .cp2 = 0x20D2 },
    .{ .name = "NotSucceedsEqual", .cp1 = 0x2AB0, .cp2 = 0x0338 },
    .{ .name = "NotSucceedsTilde", .cp1 = 0x227F, .cp2 = 0x0338 },
    .{ .name = "NotSuperset", .cp1 = 0x2283, .cp2 = 0x20D2 },
    .{ .name = "ThickSpace", .cp1 = 0x205F, .cp2 = 0x200A },
    .{ .name = "acE", .cp1 = 0x223E, .cp2 = 0x0333 },
    .{ .name = "bne", .cp1 = 0x003D, .cp2 = 0x20E5 },
    .{ .name = "bnequiv", .cp1 = 0x2261, .cp2 = 0x20E5 },
    .{ .name = "caps", .cp1 = 0x2229, .cp2 = 0xFE00 },
    .{ .name = "cups", .cp1 = 0x222A, .cp2 = 0xFE00 },
    .{ .name = "fjlig", .cp1 = 0x0066, .cp2 = 0x006A },
    .{ .name = "gesl", .cp1 = 0x22DB, .cp2 = 0xFE00 },
    .{ .name = "gvertneqq", .cp1 = 0x2269, .cp2 = 0xFE00 },
    .{ .name = "gvnE", .cp1 = 0x2269, .cp2 = 0xFE00 },
    .{ .name = "lesg", .cp1 = 0x22DA, .cp2 = 0xFE00 },
    .{ .name = "lvertneqq", .cp1 = 0x2268, .cp2 = 0xFE00 },
    .{ .name = "lvnE", .cp1 = 0x2268, .cp2 = 0xFE00 },
    .{ .name = "nGg", .cp1 = 0x22D9, .cp2 = 0x0338 },
    .{ .name = "nGt", .cp1 = 0x226B, .cp2 = 0x20D2 },
    .{ .name = "nGtv", .cp1 = 0x226B, .cp2 = 0x0338 },
    .{ .name = "nLl", .cp1 = 0x22D8, .cp2 = 0x0338 },
    .{ .name = "nLt", .cp1 = 0x226A, .cp2 = 0x20D2 },
    .{ .name = "nLtv", .cp1 = 0x226A, .cp2 = 0x0338 },
    .{ .name = "nang", .cp1 = 0x2220, .cp2 = 0x20D2 },
    .{ .name = "napE", .cp1 = 0x2A70, .cp2 = 0x0338 },
    .{ .name = "napid", .cp1 = 0x224B, .cp2 = 0x0338 },
    .{ .name = "nbump", .cp1 = 0x224E, .cp2 = 0x0338 },
    .{ .name = "nbumpe", .cp1 = 0x224F, .cp2 = 0x0338 },
    .{ .name = "nedot", .cp1 = 0x2250, .cp2 = 0x0338 },
    .{ .name = "nesim", .cp1 = 0x2242, .cp2 = 0x0338 },
    .{ .name = "ngE", .cp1 = 0x2267, .cp2 = 0x0338 },
    .{ .name = "nlE", .cp1 = 0x2266, .cp2 = 0x0338 },
    .{ .name = "npart", .cp1 = 0x2202, .cp2 = 0x0338 },
    .{ .name = "npre", .cp1 = 0x2AAF, .cp2 = 0x0338 },
    .{ .name = "nrarrc", .cp1 = 0x2933, .cp2 = 0x0338 },
    .{ .name = "nrarrw", .cp1 = 0x219D, .cp2 = 0x0338 },
    .{ .name = "nsce", .cp1 = 0x2AB0, .cp2 = 0x0338 },
    .{ .name = "nsubE", .cp1 = 0x2AC5, .cp2 = 0x0338 },
    .{ .name = "nsupE", .cp1 = 0x2AC6, .cp2 = 0x0338 },
    .{ .name = "nvap", .cp1 = 0x224D, .cp2 = 0x20D2 },
    .{ .name = "nvge", .cp1 = 0x2265, .cp2 = 0x20D2 },
    .{ .name = "nvgt", .cp1 = 0x003E, .cp2 = 0x20D2 },
    .{ .name = "nvle", .cp1 = 0x2264, .cp2 = 0x20D2 },
    .{ .name = "nvlt", .cp1 = 0x003C, .cp2 = 0x20D2 },
    .{ .name = "nvltrie", .cp1 = 0x22B4, .cp2 = 0x20D2 },
    .{ .name = "nvrtrie", .cp1 = 0x22B5, .cp2 = 0x20D2 },
    .{ .name = "nvsim", .cp1 = 0x223C, .cp2 = 0x20D2 },
    .{ .name = "race", .cp1 = 0x223D, .cp2 = 0x0331 },
    .{ .name = "smtes", .cp1 = 0x2AAC, .cp2 = 0xFE00 },
    .{ .name = "sqcaps", .cp1 = 0x2293, .cp2 = 0xFE00 },
    .{ .name = "sqcups", .cp1 = 0x2294, .cp2 = 0xFE00 },
    .{ .name = "varsubsetneq", .cp1 = 0x228A, .cp2 = 0xFE00 },
    .{ .name = "varsubsetneqq", .cp1 = 0x2ACB, .cp2 = 0xFE00 },
    .{ .name = "varsupsetneq", .cp1 = 0x228B, .cp2 = 0xFE00 },
    .{ .name = "varsupsetneqq", .cp1 = 0x2ACC, .cp2 = 0xFE00 },
    .{ .name = "vsubnE", .cp1 = 0x2ACB, .cp2 = 0xFE00 },
    .{ .name = "vsubne", .cp1 = 0x228A, .cp2 = 0xFE00 },
    .{ .name = "vsupnE", .cp1 = 0x2ACC, .cp2 = 0xFE00 },
    .{ .name = "vsupne", .cp1 = 0x228B, .cp2 = 0xFE00 },
};

fn lookupBinary(table: []const NamedEntity, name: []const u8) ?u21 {
    var lo: usize = 0;
    var hi: usize = table.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const ord = std.mem.order(u8, table[mid].name, name);
        switch (ord) {
            .eq => return table[mid].codepoint,
            .lt => lo = mid + 1,
            .gt => hi = mid,
        }
    }
    return null;
}

fn lookupMultiBinary(table: []const MultiCodepointEntity, name: []const u8) ?[2]u21 {
    var lo: usize = 0;
    var hi: usize = table.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const ord = std.mem.order(u8, table[mid].name, name);
        switch (ord) {
            .eq => return .{ table[mid].cp1, table[mid].cp2 },
            .lt => lo = mid + 1,
            .gt => hi = mid,
        }
    }
    return null;
}

pub fn lookupNamed(name: []const u8) ?u21 {
    return lookupBinary(&named_entities, name);
}

pub fn lookupNamedMulti(name: []const u8) ?[2]u21 {
    return lookupMultiBinary(&multi_codepoint_entities, name);
}

fn lookupLegacy(name: []const u8) ?u21 {
    return lookupBinary(&legacy_no_semicolon, name);
}

/// Normalize a raw numeric character reference codepoint per WHATWG HTML5 rules.
/// Surrogates (0xD800..0xDFFF), 0x00, and values > 0x10FFFF map to U+FFFD;
/// Windows-1252 C1 bytes (0x80..0x9F) map to their compatibility codepoints.
pub fn normalizeCodepoint(raw: u32) u21 {
    if (raw == 0) return replacement_char;
    if (raw >= 0x80 and raw <= 0x9F) return win1252_c1[raw - 0x80];
    if (raw >= 0xD800 and raw <= 0xDFFF) return replacement_char;
    if (raw > 0x10FFFF) return replacement_char;
    return @intCast(raw);
}

fn encodeUtf8One(cp: u21, out: *[8]u8) u4 {
    var buf: [4]u8 = undefined;
    const len = std.unicode.utf8Encode(cp, &buf) catch blk: {
        break :blk std.unicode.utf8Encode(replacement_char, &buf) catch unreachable;
    };
    @memcpy(out[0..len], buf[0..len]);
    return @intCast(len);
}

fn encodeUtf8Pair(cp1: u21, cp2: u21, out: *[8]u8) u4 {
    var b1: [4]u8 = undefined;
    var b2: [4]u8 = undefined;
    const l1 = std.unicode.utf8Encode(cp1, &b1) catch blk: {
        break :blk std.unicode.utf8Encode(replacement_char, &b1) catch unreachable;
    };
    const l2 = std.unicode.utf8Encode(cp2, &b2) catch blk: {
        break :blk std.unicode.utf8Encode(replacement_char, &b2) catch unreachable;
    };
    @memcpy(out[0..l1], b1[0..l1]);
    @memcpy(out[l1 .. l1 + l2], b2[0..l2]);
    return @intCast(l1 + l2);
}

fn isAsciiAlnum(c: u8) bool {
    return (c >= '0' and c <= '9') or
        (c >= 'a' and c <= 'z') or
        (c >= 'A' and c <= 'Z');
}

/// Attempt to decode an HTML5 character reference starting at `input[start]` (must be '&').
/// If `in_attribute` is true, legacy semicolon-less references followed by `=` or ASCII alnum
/// are left literal per WHATWG HTML5 section 13.2.5.72.
pub fn decodeRef(input: []const u8, start: usize, in_attribute: bool) ?DecodedRef {
    if (start >= input.len or input[start] != '&') return null;
    const rest = input[start + 1 ..];
    if (rest.len == 0) return null;

    if (rest[0] == '#') {
        if (rest.len < 2) return null;
        var is_hex = false;
        var idx: usize = 1;
        if (rest[1] == 'x' or rest[1] == 'X') {
            is_hex = true;
            idx = 2;
        }
        const digits_start = idx;
        var val: u32 = 0;
        var overflow = false;
        while (idx < rest.len) : (idx += 1) {
            const c = rest[idx];
            const d: u32 = if (is_hex) blk: {
                if (c >= '0' and c <= '9') break :blk c - '0';
                if (c >= 'a' and c <= 'f') break :blk 10 + (c - 'a');
                if (c >= 'A' and c <= 'F') break :blk 10 + (c - 'A');
                break;
            } else blk: {
                if (c >= '0' and c <= '9') break :blk c - '0';
                break;
            };
            const base: u32 = if (is_hex) 16 else 10;
            if (!overflow) {
                if (val > 0x10FFFF / base + 1) {
                    overflow = true;
                } else {
                    val = val * base + d;
                }
            }
        }
        if (idx == digits_start) return null;
        var consumed = 1 + idx;
        if (idx < rest.len and rest[idx] == ';') {
            consumed += 1;
        }
        const cp = if (overflow) replacement_char else normalizeCodepoint(val);
        var utf8: [8]u8 = undefined;
        const len = encodeUtf8One(cp, &utf8);
        return .{ .utf8 = utf8, .utf8_len = len, .consumed = consumed };
    }

    var max_len = rest.len;
    if (max_len > 32) max_len = 32;
    var name_end: usize = 0;
    while (name_end < max_len and isAsciiAlnum(rest[name_end])) : (name_end += 1) {}
    if (name_end == 0) return null;

    if (name_end < rest.len and rest[name_end] == ';') {
        const name = rest[0..name_end];
        if (lookupNamed(name)) |cp| {
            var utf8: [8]u8 = undefined;
            const len = encodeUtf8One(cp, &utf8);
            return .{ .utf8 = utf8, .utf8_len = len, .consumed = 1 + name_end + 1 };
        }
        if (lookupNamedMulti(name)) |pair| {
            var utf8: [8]u8 = undefined;
            const len = encodeUtf8Pair(pair[0], pair[1], &utf8);
            return .{ .utf8 = utf8, .utf8_len = len, .consumed = 1 + name_end + 1 };
        }
    }

    var try_len = name_end;
    while (try_len >= 2) : (try_len -= 1) {
        const name = rest[0..try_len];
        if (lookupLegacy(name)) |cp| {
            const after = 1 + try_len;
            if (in_attribute and start + after < input.len) {
                const next = input[start + after];
                if (next == '=' or isAsciiAlnum(next)) return null;
            }
            var utf8: [8]u8 = undefined;
            const len = encodeUtf8One(cp, &utf8);
            return .{ .utf8 = utf8, .utf8_len = len, .consumed = after };
        }
    }

    return null;
}

/// Decode all HTML5 character references in `input` into a freshly allocated slice.
/// Enforces `max_output_bytes` to bound expansion.
pub fn decodeAlloc(
    allocator: std.mem.Allocator,
    input: []const u8,
    in_attribute: bool,
    max_output_bytes: usize,
) Error![]u8 {
    if (std.mem.indexOfScalar(u8, input, '&') == null) {
        if (input.len > max_output_bytes) return error.OutputTooLarge;
        return try allocator.dupe(u8, input);
    }

    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, @min(input.len, max_output_bytes));

    var i: usize = 0;
    while (i < input.len) {
        if (input[i] == '&') {
            if (decodeRef(input, i, in_attribute)) |decoded| {
                if (out.items.len + decoded.utf8_len > max_output_bytes) {
                    return error.OutputTooLarge;
                }
                try out.appendSlice(allocator, decoded.utf8[0..decoded.utf8_len]);
                i += decoded.consumed;
                continue;
            }
        }
        if (out.items.len + 1 > max_output_bytes) return error.OutputTooLarge;
        try out.append(allocator, input[i]);
        i += 1;
    }

    return try out.toOwnedSlice(allocator);
}

test "named entity tables are strictly sorted" {
    for (1..named_entities.len) |i| {
        try std.testing.expect(
            std.mem.order(u8, named_entities[i - 1].name, named_entities[i].name) == .lt,
        );
    }
    for (1..multi_codepoint_entities.len) |i| {
        try std.testing.expect(
            std.mem.order(u8, multi_codepoint_entities[i - 1].name, multi_codepoint_entities[i].name) == .lt,
        );
    }
    for (1..legacy_no_semicolon.len) |i| {
        try std.testing.expect(
            std.mem.order(u8, legacy_no_semicolon[i - 1].name, legacy_no_semicolon[i].name) == .lt,
        );
    }
    try std.testing.expect(named_entities.len >= 500);
    try std.testing.expect(multi_codepoint_entities.len >= 70);
}
