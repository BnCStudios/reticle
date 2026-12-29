//! Documents and the SHA-256 of their pixels, preceded by width and height as
//! little-endian u32.

const std = @import("std");

pub const Fixture = struct {
    name: []const u8,
    source: []const u8,
    sha256: []const u8,
};

pub fn digest(width: u32, height: u32, pixels: []const u8) [64]u8 {
    var hash: std.crypto.hash.sha2.Sha256 = .init(.{});
    var size: [8]u8 = undefined;
    std.mem.writeInt(u32, size[0..4], width, .little);
    std.mem.writeInt(u32, size[4..8], height, .little);
    hash.update(&size);
    hash.update(pixels);
    return std.fmt.bytesToHex(hash.finalResult(), .lower);
}

/// These give the bytes of the package this module was ported from.
pub const unchanged = [_]Fixture{
    .{
        .name = "polygons",
        .sha256 = "c6bb09699de37cc26a9c48a69f1c68c58d7e2eac172f43ac780fb45183ad09af",
        .source =
        \\<svg width="96" height="96" viewBox="0 0 48 48">
        \\ <rect x="1.25" y="1.5" width="20.3" height="15.7" fill="#c33"/>
        \\ <polygon points="24,2 29.5,18 45,18.25 32,28 37,45 24,34 11,45 16,28 3,18 18,18" fill="gold" fill-opacity="0.8"/>
        \\ <path fill="navy" fill-rule="evenodd" opacity="0.6" d="M4 24H20V40H4Z M8 28H16V36H8Z"/>
        \\ <path d="M26.5 30.25H44V44H26.5Z" fill="none" stroke="teal" stroke-width="2.5"/>
        \\ <path d="M3 46L12 41 21 46" fill="none" stroke="black" stroke-width="1.5" stroke-linejoin="bevel" stroke-linecap="square"/>
        \\</svg>
        ,
    },
    .{
        .name = "curves",
        .sha256 = "5fc03e5a73b01801f2f26294c4024a0b08478b0dba078d2119ea6c4c35505603",
        .source =
        \\<svg width="96" height="96" viewBox="0 0 48 48">
        \\ <path fill="#2a7" d="M4 20C4 4 22 4 22 20S40 36 44 20L44 44Q34 30 24 44T4 44Z"/>
        \\ <path fill="#72a8" d="m10 10c5-8 15-8 20 0s15 8 15 0q-5 20-20 20t-15-20z"/>
        \\ <path d="M2 8C12 0 18 16 28 8" fill="none" stroke="#000" stroke-width="1"/>
        \\</svg>
        ,
    },
    .{
        .name = "gradients",
        .sha256 = "e730b5316cd2d6fe963e04179de35975b1b2bd567e258e160c71eef7bb54d3bf",
        .source =
        \\<svg width="80" height="80" viewBox="0 0 40 40">
        \\ <defs>
        \\  <linearGradient id="a" x1="0%" y1="0%" x2="100%" y2="100%">
        \\   <stop offset="0" stop-color="#f00"/><stop offset=".4" stop-color="#0f0" stop-opacity=".7"/><stop offset="1" stop-color="#00f"/>
        \\  </linearGradient>
        \\  <linearGradient id="b" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="7" y2="3" spreadMethod="reflect" href="#a" gradientTransform="matrix(1 .25 -.5 1 3 0)"/>
        \\  <radialGradient id="c" cx="50%" cy="50%" r="35%" spreadMethod="repeat"><stop offset="0" stop-color="white"/><stop offset="1" style="stop-color:#630;stop-opacity:.9"/></radialGradient>
        \\  <radialGradient id="d" gradientUnits="userSpaceOnUse" cx="30" cy="30" r="9" gradientTransform="translate(2 1) scale(.9 1.1)" href="#c"/>
        \\ </defs>
        \\ <rect width="20" height="20" fill="url(#a)"/>
        \\ <rect x="20" width="20" height="20" fill="url(#b)"/>
        \\ <rect y="20" width="20" height="20" fill="url(#c)"/>
        \\ <rect x="20" y="20" width="20" height="20" fill="url(#d)" stroke="url(#a)" stroke-width="3"/>
        \\</svg>
        ,
    },
    .{
        .name = "dashes",
        .sha256 = "b13b57a3f159fa7e5481c82ad674ba3ea703dacdd09e5795e6b70c5c6df3fe32",
        .source =
        \\<svg width="64" height="40">
        \\ <line x1="3" y1="5" x2="61" y2="9" stroke="red" stroke-width="3" stroke-dasharray="7 3 1.5"/>
        \\ <line x1="3" y1="15" x2="61" y2="15" stroke="green" stroke-width="4" stroke-dasharray="9" stroke-dashoffset="-4" stroke-linecap="square"/>
        \\ <polyline points="3,25 61,37" fill="none" stroke="blue" stroke-width="2" stroke-dasharray="2.5,2.5" stroke-dashoffset="11"/>
        \\</svg>
        ,
    },
};

/// These differ from that package because they use something it got wrong.
pub const fixed = [_]Fixture{
    .{
        // Discs wound against the segments and cut holes into them, and had twelve
        // sides at every size.
        .name = "round-strokes",
        .sha256 = "93989141d4c336d0e611062dc9d09bfb2253d329718cf35a3d3a309be4934a0b",
        .source =
        \\<svg width="64" height="64">
        \\ <path d="M10 50V14H50L30 58" fill="none" stroke="#135" stroke-width="12" stroke-linejoin="round" stroke-linecap="round"/>
        \\</svg>
        ,
    },
    .{
        // Unclosed fills, drawing after `Z`, percentages, a group's clip path
        // and the miter at a repeated closing point.
        .name = "geometry-fixes",
        .sha256 = "be045f433b0c474a5a28960674629acefff6e97ab285169481ef6f82ddfb122a",
        .source =
        \\<svg width="64" height="64">
        \\ <rect width="100%" height="100%" fill="#ddd"/>
        \\ <path d="M4 4L28 6 10 26" fill="#c22"/>
        \\ <path d="M34 4H58V20Z L40 28L60 28" fill="none" stroke="#222" stroke-width="2"/>
        \\ <path d="M8 36H28V56H8V36Z" fill="none" stroke="#262" stroke-width="6"/>
        \\ <clipPath id="c"><rect x="34" y="34" width="12" height="28"/></clipPath>
        \\ <g clip-path="url(#c)"><g transform="translate(6 0)"><rect x="32" y="36" width="24" height="24" fill="#22c"/></g></g>
        \\</svg>
        ,
    },
    .{
        // Crimson was black, and a translucent group showed its children through each other.
        .name = "clips-and-reuse",
        .sha256 = "102c260e4b8e62719095f8dc4ed2b47442df115dab4f2ebf6f1527e146497bb4",
        .source =
        \\<svg width="64" height="64" viewBox="0 0 32 32" preserveAspectRatio="xMinYMax slice">
        \\ <defs>
        \\  <clipPath id="c"><polygon points="2,2 30,6 26,30 4,24"/></clipPath>
        \\  <g id="tile"><rect width="6" height="6" fill="currentColor"/><rect x="2" y="2" width="6" height="6" fill="#0008"/></g>
        \\ </defs>
        \\ <rect width="32" height="32" fill="#eee" clip-path="url(#c)"/>
        \\ <g color="crimson" transform="translate(3 4) scale(1.25)"><use href="#tile"/><use href="#tile" x="9.5" y="2.25"/></g>
        \\ <g opacity="0.5" transform="matrix(.8 .6 -.6 .8 20 14)"><use href="#tile" color="blue"/></g>
        \\ <rect x="1" y="20" width="30" height="8" fill="green" clip-path="url(#c)"/>
        \\</svg>
        ,
    },
    .{
        // Its arc was flattened for half the size.
        // Sines, cosines and tangents: circles, arcs, rounded corners and turns.
        .name = "trigonometry",
        .sha256 = "36301ae03e960df8cedf9aa9512e70623b719d51a51c2c5e2cc1c8e142981680",
        .source =
        \\<svg width="128" height="128" viewBox="0 0 64 64">
        \\ <circle cx="14" cy="14" r="11.5" fill="#d42"/>
        \\ <ellipse cx="44" cy="14" rx="17" ry="9" fill="#24d" transform="rotate(17 44 14)"/>
        \\ <rect x="4" y="30" width="24" height="18" rx="6" ry="4" fill="#2a4"/>
        \\ <path fill="#a2a" d="M34 40A12 8 33 1 1 52 46A20 20 0 0 0 34 40Z"/>
        \\ <g transform="translate(6 50) skewX(21) skewY(-7)"><rect width="14" height="9" fill="#555"/></g>
        \\ <g transform="rotate(231.5) translate(-70 -10)"><rect width="10" height="12" fill="#c80"/></g>
        \\</svg>
        ,
    },
    .{
        // Its arcs were flattened for half the size.
        .name = "icon",
        .sha256 = "f8a6a81b5ba129cdd4cc055fcbf9b61871a6428937647ca2de306ecd08ccba9a",
        .source =
        \\<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 24 24">
        \\ <path style="fill:#0080ff;fill-opacity:0.5" d="M12 2a10 10 0 100 20 10 10 0 000-20zm-1 15l-5-5 1.4-1.4 3.6 3.6 7.6-7.6L20 8z"/>
        \\</svg>
        ,
    },
};
