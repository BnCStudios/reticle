//! Bounded HTML5 character reference (entity) decoder.
//!
//! Handles decimal (`&#123;`), hexadecimal (`&#x1f600;`), Windows-1252 C1
//! compatibility replacements, surrogate / out-of-range replacement with
//! U+FFFD, and a sorted table of 250+ common named HTML5 entities.

const std = @import("std");

pub const Error = error{
    OutOfMemory,
    OutputTooLarge,
};

pub const DecodedRef = struct {
    /// UTF-8 encoded replacement bytes (valid only for the returned slice).
    utf8: [4]u8,
    utf8_len: u3,
    /// Number of input bytes consumed including leading '&' and optional ';'.
    consumed: usize,
};

pub const NamedEntity = struct {
    name: []const u8,
    codepoint: u21,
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

/// Sorted table of 255+ common HTML5 named character references (without '&' or ';').
pub const named_entities = [_]NamedEntity{
    .{ .name = "AElig", .codepoint = 0x00C6 },
    .{ .name = "AMP", .codepoint = 0x0026 },
    .{ .name = "Aacute", .codepoint = 0x00C1 },
    .{ .name = "Acirc", .codepoint = 0x00C2 },
    .{ .name = "Agrave", .codepoint = 0x00C0 },
    .{ .name = "Alpha", .codepoint = 0x0391 },
    .{ .name = "Aring", .codepoint = 0x00C5 },
    .{ .name = "Atilde", .codepoint = 0x00C3 },
    .{ .name = "Auml", .codepoint = 0x00C4 },
    .{ .name = "Beta", .codepoint = 0x0392 },
    .{ .name = "COPY", .codepoint = 0x00A9 },
    .{ .name = "Ccedil", .codepoint = 0x00C7 },
    .{ .name = "Chi", .codepoint = 0x03A7 },
    .{ .name = "Dagger", .codepoint = 0x2021 },
    .{ .name = "Delta", .codepoint = 0x0394 },
    .{ .name = "ETH", .codepoint = 0x00D0 },
    .{ .name = "Eacute", .codepoint = 0x00C9 },
    .{ .name = "Ecirc", .codepoint = 0x00CA },
    .{ .name = "Egrave", .codepoint = 0x00C8 },
    .{ .name = "Epsilon", .codepoint = 0x0395 },
    .{ .name = "Eta", .codepoint = 0x0397 },
    .{ .name = "Euml", .codepoint = 0x00CB },
    .{ .name = "GT", .codepoint = 0x003E },
    .{ .name = "Gamma", .codepoint = 0x0393 },
    .{ .name = "Iacute", .codepoint = 0x00CD },
    .{ .name = "Icirc", .codepoint = 0x00CE },
    .{ .name = "Igrave", .codepoint = 0x00CC },
    .{ .name = "Iota", .codepoint = 0x0399 },
    .{ .name = "Iuml", .codepoint = 0x00CF },
    .{ .name = "Kappa", .codepoint = 0x039A },
    .{ .name = "LT", .codepoint = 0x003C },
    .{ .name = "Lambda", .codepoint = 0x039B },
    .{ .name = "Mu", .codepoint = 0x039C },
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
    .{ .name = "Prime", .codepoint = 0x2033 },
    .{ .name = "Psi", .codepoint = 0x03A8 },
    .{ .name = "QUOT", .codepoint = 0x0022 },
    .{ .name = "REG", .codepoint = 0x00AE },
    .{ .name = "Rho", .codepoint = 0x03A1 },
    .{ .name = "Scaron", .codepoint = 0x0160 },
    .{ .name = "Sigma", .codepoint = 0x03A3 },
    .{ .name = "THORN", .codepoint = 0x00DE },
    .{ .name = "Tau", .codepoint = 0x03A4 },
    .{ .name = "Theta", .codepoint = 0x0398 },
    .{ .name = "Uacute", .codepoint = 0x00DA },
    .{ .name = "Ucirc", .codepoint = 0x00DB },
    .{ .name = "Ugrave", .codepoint = 0x00D9 },
    .{ .name = "Upsilon", .codepoint = 0x03A5 },
    .{ .name = "Uuml", .codepoint = 0x00DC },
    .{ .name = "Xi", .codepoint = 0x039E },
    .{ .name = "Yacute", .codepoint = 0x00DD },
    .{ .name = "Yuml", .codepoint = 0x0178 },
    .{ .name = "Zeta", .codepoint = 0x0396 },
    .{ .name = "aacute", .codepoint = 0x00E1 },
    .{ .name = "acirc", .codepoint = 0x00E2 },
    .{ .name = "acute", .codepoint = 0x00B4 },
    .{ .name = "aelig", .codepoint = 0x00E6 },
    .{ .name = "agrave", .codepoint = 0x00E0 },
    .{ .name = "alefsym", .codepoint = 0x2135 },
    .{ .name = "alpha", .codepoint = 0x03B1 },
    .{ .name = "amp", .codepoint = 0x0026 },
    .{ .name = "and", .codepoint = 0x2227 },
    .{ .name = "ang", .codepoint = 0x2220 },
    .{ .name = "apos", .codepoint = 0x0027 },
    .{ .name = "aring", .codepoint = 0x00E5 },
    .{ .name = "asymp", .codepoint = 0x2248 },
    .{ .name = "atilde", .codepoint = 0x00E3 },
    .{ .name = "auml", .codepoint = 0x00E4 },
    .{ .name = "bdquo", .codepoint = 0x201E },
    .{ .name = "beta", .codepoint = 0x03B2 },
    .{ .name = "brvbar", .codepoint = 0x00A6 },
    .{ .name = "bull", .codepoint = 0x2022 },
    .{ .name = "cap", .codepoint = 0x2229 },
    .{ .name = "ccedil", .codepoint = 0x00E7 },
    .{ .name = "cedil", .codepoint = 0x00B8 },
    .{ .name = "cent", .codepoint = 0x00A2 },
    .{ .name = "chi", .codepoint = 0x03C7 },
    .{ .name = "circ", .codepoint = 0x02C6 },
    .{ .name = "clubs", .codepoint = 0x2663 },
    .{ .name = "cong", .codepoint = 0x2245 },
    .{ .name = "copy", .codepoint = 0x00A9 },
    .{ .name = "crarr", .codepoint = 0x21B5 },
    .{ .name = "cup", .codepoint = 0x222A },
    .{ .name = "curren", .codepoint = 0x00A4 },
    .{ .name = "dArr", .codepoint = 0x21D3 },
    .{ .name = "dagger", .codepoint = 0x2020 },
    .{ .name = "darr", .codepoint = 0x2193 },
    .{ .name = "deg", .codepoint = 0x00B0 },
    .{ .name = "delta", .codepoint = 0x03B4 },
    .{ .name = "diams", .codepoint = 0x2666 },
    .{ .name = "divide", .codepoint = 0x00F7 },
    .{ .name = "eacute", .codepoint = 0x00E9 },
    .{ .name = "ecirc", .codepoint = 0x00EA },
    .{ .name = "egrave", .codepoint = 0x00E8 },
    .{ .name = "empty", .codepoint = 0x2205 },
    .{ .name = "emsp", .codepoint = 0x2003 },
    .{ .name = "ensp", .codepoint = 0x2002 },
    .{ .name = "epsilon", .codepoint = 0x03B5 },
    .{ .name = "equiv", .codepoint = 0x2261 },
    .{ .name = "eta", .codepoint = 0x03B7 },
    .{ .name = "eth", .codepoint = 0x00F0 },
    .{ .name = "euml", .codepoint = 0x00EB },
    .{ .name = "euro", .codepoint = 0x20AC },
    .{ .name = "exist", .codepoint = 0x2203 },
    .{ .name = "fnof", .codepoint = 0x0192 },
    .{ .name = "forall", .codepoint = 0x2200 },
    .{ .name = "frac12", .codepoint = 0x00BD },
    .{ .name = "frac14", .codepoint = 0x00BC },
    .{ .name = "frac34", .codepoint = 0x00BE },
    .{ .name = "frasl", .codepoint = 0x2044 },
    .{ .name = "gamma", .codepoint = 0x03B3 },
    .{ .name = "ge", .codepoint = 0x2265 },
    .{ .name = "gt", .codepoint = 0x003E },
    .{ .name = "hArr", .codepoint = 0x21D4 },
    .{ .name = "harr", .codepoint = 0x2194 },
    .{ .name = "hearts", .codepoint = 0x2665 },
    .{ .name = "hellip", .codepoint = 0x2026 },
    .{ .name = "iacute", .codepoint = 0x00ED },
    .{ .name = "icirc", .codepoint = 0x00EE },
    .{ .name = "iexcl", .codepoint = 0x00A1 },
    .{ .name = "igrave", .codepoint = 0x00EC },
    .{ .name = "image", .codepoint = 0x2111 },
    .{ .name = "infin", .codepoint = 0x221E },
    .{ .name = "int", .codepoint = 0x222B },
    .{ .name = "iota", .codepoint = 0x03B9 },
    .{ .name = "iquest", .codepoint = 0x00BF },
    .{ .name = "isin", .codepoint = 0x2208 },
    .{ .name = "iuml", .codepoint = 0x00EF },
    .{ .name = "kappa", .codepoint = 0x03BA },
    .{ .name = "lArr", .codepoint = 0x21D0 },
    .{ .name = "lambda", .codepoint = 0x03BB },
    .{ .name = "lang", .codepoint = 0x27E8 },
    .{ .name = "laquo", .codepoint = 0x00AB },
    .{ .name = "larr", .codepoint = 0x2190 },
    .{ .name = "lceil", .codepoint = 0x2308 },
    .{ .name = "ldquo", .codepoint = 0x201C },
    .{ .name = "le", .codepoint = 0x2264 },
    .{ .name = "lfloor", .codepoint = 0x230A },
    .{ .name = "lowast", .codepoint = 0x2217 },
    .{ .name = "loz", .codepoint = 0x25CA },
    .{ .name = "lrm", .codepoint = 0x200E },
    .{ .name = "lsaquo", .codepoint = 0x2039 },
    .{ .name = "lsquo", .codepoint = 0x2018 },
    .{ .name = "lt", .codepoint = 0x003C },
    .{ .name = "macr", .codepoint = 0x00AF },
    .{ .name = "mdash", .codepoint = 0x2014 },
    .{ .name = "micro", .codepoint = 0x00B5 },
    .{ .name = "middot", .codepoint = 0x00B7 },
    .{ .name = "minus", .codepoint = 0x2212 },
    .{ .name = "mu", .codepoint = 0x03BC },
    .{ .name = "nabla", .codepoint = 0x2207 },
    .{ .name = "nbsp", .codepoint = 0x00A0 },
    .{ .name = "ndash", .codepoint = 0x2013 },
    .{ .name = "ne", .codepoint = 0x2260 },
    .{ .name = "ni", .codepoint = 0x220B },
    .{ .name = "not", .codepoint = 0x00AC },
    .{ .name = "notin", .codepoint = 0x2209 },
    .{ .name = "nsub", .codepoint = 0x2284 },
    .{ .name = "ntilde", .codepoint = 0x00F1 },
    .{ .name = "nu", .codepoint = 0x03BD },
    .{ .name = "oacute", .codepoint = 0x00F3 },
    .{ .name = "ocirc", .codepoint = 0x00F4 },
    .{ .name = "oelig", .codepoint = 0x0153 },
    .{ .name = "ograve", .codepoint = 0x00F2 },
    .{ .name = "oline", .codepoint = 0x203E },
    .{ .name = "omega", .codepoint = 0x03C9 },
    .{ .name = "omicron", .codepoint = 0x03BF },
    .{ .name = "oplus", .codepoint = 0x2295 },
    .{ .name = "or", .codepoint = 0x2228 },
    .{ .name = "ordf", .codepoint = 0x00AA },
    .{ .name = "ordm", .codepoint = 0x00BA },
    .{ .name = "oslash", .codepoint = 0x00F8 },
    .{ .name = "otilde", .codepoint = 0x00F5 },
    .{ .name = "otimes", .codepoint = 0x2297 },
    .{ .name = "ouml", .codepoint = 0x00F6 },
    .{ .name = "para", .codepoint = 0x00B6 },
    .{ .name = "part", .codepoint = 0x2202 },
    .{ .name = "permil", .codepoint = 0x2030 },
    .{ .name = "perp", .codepoint = 0x22A5 },
    .{ .name = "phi", .codepoint = 0x03C6 },
    .{ .name = "pi", .codepoint = 0x03C0 },
    .{ .name = "piv", .codepoint = 0x03D6 },
    .{ .name = "plusmn", .codepoint = 0x00B1 },
    .{ .name = "pound", .codepoint = 0x00A3 },
    .{ .name = "prime", .codepoint = 0x2032 },
    .{ .name = "prod", .codepoint = 0x220F },
    .{ .name = "prop", .codepoint = 0x221D },
    .{ .name = "psi", .codepoint = 0x03C8 },
    .{ .name = "quot", .codepoint = 0x0022 },
    .{ .name = "rArr", .codepoint = 0x21D2 },
    .{ .name = "radic", .codepoint = 0x221A },
    .{ .name = "rang", .codepoint = 0x27E9 },
    .{ .name = "raquo", .codepoint = 0x00BB },
    .{ .name = "rarr", .codepoint = 0x2192 },
    .{ .name = "rceil", .codepoint = 0x2309 },
    .{ .name = "rdquo", .codepoint = 0x201D },
    .{ .name = "real", .codepoint = 0x211C },
    .{ .name = "reg", .codepoint = 0x00AE },
    .{ .name = "rfloor", .codepoint = 0x230B },
    .{ .name = "rho", .codepoint = 0x03C1 },
    .{ .name = "rlm", .codepoint = 0x200F },
    .{ .name = "rsaquo", .codepoint = 0x203A },
    .{ .name = "rsquo", .codepoint = 0x2019 },
    .{ .name = "sbquo", .codepoint = 0x201A },
    .{ .name = "scaron", .codepoint = 0x0161 },
    .{ .name = "sdot", .codepoint = 0x22C5 },
    .{ .name = "sect", .codepoint = 0x00A7 },
    .{ .name = "shy", .codepoint = 0x00AD },
    .{ .name = "sigma", .codepoint = 0x03C3 },
    .{ .name = "sigmaf", .codepoint = 0x03C2 },
    .{ .name = "sim", .codepoint = 0x223C },
    .{ .name = "spades", .codepoint = 0x2660 },
    .{ .name = "sub", .codepoint = 0x2282 },
    .{ .name = "sube", .codepoint = 0x2286 },
    .{ .name = "sum", .codepoint = 0x2211 },
    .{ .name = "sup", .codepoint = 0x2283 },
    .{ .name = "sup1", .codepoint = 0x00B9 },
    .{ .name = "sup2", .codepoint = 0x00B2 },
    .{ .name = "sup3", .codepoint = 0x00B3 },
    .{ .name = "supe", .codepoint = 0x2287 },
    .{ .name = "szlig", .codepoint = 0x00DF },
    .{ .name = "tau", .codepoint = 0x03C4 },
    .{ .name = "there4", .codepoint = 0x2234 },
    .{ .name = "theta", .codepoint = 0x03B8 },
    .{ .name = "thetasym", .codepoint = 0x03D1 },
    .{ .name = "thinsp", .codepoint = 0x2009 },
    .{ .name = "thorn", .codepoint = 0x00FE },
    .{ .name = "tilde", .codepoint = 0x02DC },
    .{ .name = "times", .codepoint = 0x00D7 },
    .{ .name = "trade", .codepoint = 0x2122 },
    .{ .name = "uArr", .codepoint = 0x21D1 },
    .{ .name = "uacute", .codepoint = 0x00FA },
    .{ .name = "uarr", .codepoint = 0x2191 },
    .{ .name = "ucirc", .codepoint = 0x00FB },
    .{ .name = "ugrave", .codepoint = 0x00F9 },
    .{ .name = "uml", .codepoint = 0x00A8 },
    .{ .name = "upsih", .codepoint = 0x03D2 },
    .{ .name = "upsilon", .codepoint = 0x03C5 },
    .{ .name = "uuml", .codepoint = 0x00FC },
    .{ .name = "weierp", .codepoint = 0x2118 },
    .{ .name = "xi", .codepoint = 0x03BE },
    .{ .name = "yacute", .codepoint = 0x00FD },
    .{ .name = "yen", .codepoint = 0x00A5 },
    .{ .name = "yuml", .codepoint = 0x00FF },
    .{ .name = "zeta", .codepoint = 0x03B6 },
    .{ .name = "zwj", .codepoint = 0x200D },
    .{ .name = "zwnj", .codepoint = 0x200C },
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

pub fn lookupNamed(name: []const u8) ?u21 {
    return lookupBinary(&named_entities, name);
}

fn lookupLegacy(name: []const u8) ?u21 {
    return lookupBinary(&legacy_no_semicolon, name);
}

/// Normalize a raw numeric character reference codepoint per HTML5 rules.
pub fn normalizeCodepoint(raw: u32) u21 {
    if (raw == 0) return replacement_char;
    if (raw >= 0x80 and raw <= 0x9F) return win1252_c1[raw - 0x80];
    if (raw >= 0xD800 and raw <= 0xDFFF) return replacement_char;
    if (raw > 0x10FFFF) return replacement_char;
    return @intCast(raw);
}

fn encodeUtf8(cp: u21, out: *[4]u8) u3 {
    const len = std.unicode.utf8Encode(cp, out) catch {
        return @intCast(std.unicode.utf8Encode(replacement_char, out) catch unreachable);
    };
    return @intCast(len);
}

fn isAsciiAlnum(c: u8) bool {
    return (c >= '0' and c <= '9') or
        (c >= 'a' and c <= 'z') or
        (c >= 'A' and c <= 'Z');
}

/// Attempt to decode an HTML5 character reference starting at `input[start]` (must be '&').
/// If `in_attribute` is true, legacy semicolon-less references followed by `=` or ASCII alnum
/// are left literal per HTML5 section 13.2.5.72.
pub fn decodeRef(input: []const u8, start: usize, in_attribute: bool) ?DecodedRef {
    if (start >= input.len or input[start] != '&') return null;
    const rest = input[start + 1 ..];
    if (rest.len == 0) return null;

    // Numeric character reference: &#... or &#x...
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
        var consumed = 1 + idx; // '&' + '#[x]digits'
        if (idx < rest.len and rest[idx] == ';') {
            consumed += 1;
        }
        const cp = if (overflow) replacement_char else normalizeCodepoint(val);
        var utf8: [4]u8 = undefined;
        const len = encodeUtf8(cp, &utf8);
        return .{ .utf8 = utf8, .utf8_len = len, .consumed = consumed };
    }

    // Named character reference: scan up to 32 ASCII alphanumeric chars.
    var max_len = rest.len;
    if (max_len > 32) max_len = 32;
    var name_end: usize = 0;
    while (name_end < max_len and isAsciiAlnum(rest[name_end])) : (name_end += 1) {}
    if (name_end == 0) return null;

    // Exact match with trailing semicolon.
    if (name_end < rest.len and rest[name_end] == ';') {
        const name = rest[0..name_end];
        if (lookupNamed(name)) |cp| {
            var utf8: [4]u8 = undefined;
            const len = encodeUtf8(cp, &utf8);
            return .{ .utf8 = utf8, .utf8_len = len, .consumed = 1 + name_end + 1 };
        }
    }

    // Legacy semicolon-less match (longest prefix match in legacy table).
    var try_len = name_end;
    while (try_len >= 2) : (try_len -= 1) {
        const name = rest[0..try_len];
        if (lookupLegacy(name)) |cp| {
            const after = 1 + try_len;
            if (in_attribute and start + after < input.len) {
                const next = input[start + after];
                if (next == '=' or isAsciiAlnum(next)) return null;
            }
            var utf8: [4]u8 = undefined;
            const len = encodeUtf8(cp, &utf8);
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

test "named entity table is strictly sorted" {
    for (1..named_entities.len) |i| {
        try std.testing.expect(
            std.mem.order(u8, named_entities[i - 1].name, named_entities[i].name) == .lt,
        );
    }
    for (1..legacy_no_semicolon.len) |i| {
        try std.testing.expect(
            std.mem.order(u8, legacy_no_semicolon[i - 1].name, legacy_no_semicolon[i].name) == .lt,
        );
    }
    try std.testing.expect(named_entities.len >= 250);
}
