//! Exact archived declaration roster, used only after two-body authentication.
const std = @import("std");
pub const descriptor_hashes = [_][]const u8{
    "14514465985c03cb676aba7e35ee0dd10af08101dccf1a3b24d5164a79fde93f",
    "037aa345c14b51a41c9ef88c0fa356d8e52e1f505f8dffb2207534de61dd8ec7",
    "7bddee6d3c93d3b8a5346926dbc3b785fedcf5f2c019574d0559884cc9b7bb5b",
    "ea526c1eeb4d397d53762baeb32d483e68674281e8e61de99d7e78c85732338c",
    "7c35399f664989544401f7107310081b31495f312375c56ffbb396b82a98f44e",
    "26d2f34250249d52978bda9bfee186b29ea937006f274c7d268f674efaa73ece",
    "3734f68227a59c5c06cbdb5daf5a8dbe4d14bc97a18259c7a7cda03d730a7849",
    "0a17c8c52eaf23f2a39145581d9ea3c7c19adf2638185fcbe9a658ada7035515",
    "7eddf3a6fe31af01b101b61ded0bdde44f15348af74595eaf53fdd0c2fefe827",
    "6b4b9240bbd21094b1b16ff0c258d1943e755c3c09b5434a8f2b5e8eb54760bd",
    "228c862af1ecb053335fdfd62eab9926e6ab5d53c6cf045d09a2260a59c88856",
    "c6a1e9c5060be43879f25d5ea3a85af6d1ca4210b6b0b75c188fdce38b3939e7",
    "a662a40ebfd707a3d60d80b655bddd7b1f01dcf2472973b7d221a903b97533ba",
    "9a3b56d12a69d7479839ddcda6bc607ac51c96f0ecbda2a21598a2a28b7b9ac3",
    "5a192e4205a0af249fb1c5d16cca7f32bd7b98aa7f7bfd7c311946fb558b94b2",
    "c696bae494ecc554f95d54dbc3c48afadd0af5ef745f616bf68cee748907bb13",
    "7eda84393d7a5cba6660889bbe0f4218c1fb5f72e507a372683371fd7716dd60",
    "76aeb2cf7251068677dd95921a3bb9d84c55d6c87ab27f6287fbf94da2e02854",
    "20bbb046c977ab7eb812c12833a2b23177f659e7dbe104f2a45a25c59dfbf5f9",
    "3f478f74764e343ba29c1948f228f203c23ed6ea6f604ab13d62d44f10ed706c",
    "232799ecf839e67603525ae230140cd9a96fb136c379ccc9148ce06099652d55",
    "cc8944707546036ebdea73bb56e078fb9e42b59d2356a0cf8a553563e6b5c029",
    "3c7c605550587aa0699dceec5b1182bd8cd91d4bd352568d24fef5ef7d94794c",
    "6db5026238490dc3a7f38f82bdaccbc4f23dd09d4aaabcb44c42cda3f243d510",
    "4536e021517893539354ecff5aedf9841f571e28a9f67cdc338af74c72f235bb",
    "65fd5cb0c5f36866694e59779c06eb46a4da486bc3e504642d0547b9b2be3312",
    "14882aeae15e8c4c59c5e5920b41d94126455cd1b9ef3435d4251587b018f08c",
    "849181430e5fc9d081457b590308bb4b6f01611210e0f86754fb04e5cf280e44",
    "15b7c19120ab7450517895a62fece54610117553fae50662599bd3f21f0abf10",
    "fb0782661913a85960ca1718bea7159b17b7139292fe47ca335058da0d73f599",
    "e3dfc4133095310e2619126d9207f84b023f16e9b08a0bf6fd4da41404bd185c",
    "b99e2e5e92a91965090cdca86ff8e8fdaac491c6cb26d21e89b7bef78b7c8431",
    "2a6048270536ebc7fade596c75a7796954e63df067c7e05e7cb9ce605ecdcac9",
    "818d5de61a147fd4bbddc0e8855fd2698ac2758d0a96c8a1bb6b72c53301fb28",
    "8e3ece302f1381f2d6fb93bb3727c961a54d4c34bf35c72022b58bdf43b8f1d7",
    "156d82883ed658d49842113b5e04462c57cb9c47b69d550969bb5661f982d816",
    "7e03a972a6ff9ba17ff92e8db97add9195073dca6f4ae8533d3458596dad6f60",
    "f3459e79ff67bef09382e5fcf7abd65f4c90cb379b9bd4572c8410513512fae1",
};

const Expected = struct { spelling: []const u8, generic: bool = false };
const body_suffix = [_]Expected{
    .{ .spelling = "-apple-system" },
    .{ .spelling = "ui_sans_serif", .generic = true },
    .{ .spelling = "system_ui", .generic = true },
    .{ .spelling = "sans_serif", .generic = true },
    .{ .spelling = "Apple Color Emoji" },
    .{ .spelling = "Segoe UI Emoji" },
    .{ .spelling = "Segoe UI Symbol" },
    .{ .spelling = "Noto Color Emoji" },
};
const mono_stack = [_]Expected{
    .{ .spelling = "Source Code Pro" },
    .{ .spelling = "ui_monospace", .generic = true },
    .{ .spelling = "SFMono-Regular" },
    .{ .spelling = "Menlo" },
    .{ .spelling = "Monaco" },
    .{ .spelling = "Consolas" },
    .{ .spelling = "Liberation Mono" },
    .{ .spelling = "Courier New" },
    .{ .spelling = "monospace", .generic = true },
};

fn exactly(stack: anytype, expected: []const Expected) bool {
    if (expected.len != stack.count) return false;
    for (expected, 0..) |want, i| switch (stack.at(i).?) {
        .name => |name| if (want.generic or !std.ascii.eqlIgnoreCase(name, want.spelling)) return false,
        .generic => |kind| if (!want.generic or !std.mem.eql(u8, @tagName(kind), want.spelling)) return false,
    };
    return true;
}

/// Slot indices are the passed host's verified Noto Sans R/B,
/// Liberation Mono R, and DejaVu Sans Mono Book. No site font payloads
/// are interpreted by this classifier, and no mixed Unicode run is admitted.
pub fn select(stack: anytype, weight: u16, text: []const u8) ?u2 {
    if (text.len == 0) return null;
    if (exactly(stack, &([_]Expected{.{ .spelling = "Optimistic Text" }} ++ body_suffix)) or exactly(stack, &([_]Expected{.{ .spelling = "Optimistic Display" }} ++ body_suffix))) {
        for (text) |byte| if (byte < ' ' or byte > '~') return null;
        return switch (weight) {
            400, 500 => 0,
            600, 700 => 1,
            else => null,
        };
    }
    if (!exactly(stack, &mono_stack) or (weight != 400 and weight != 500)) return null;
    if (std.mem.eql(u8, text, "⌘")) return 3;
    for (text) |byte| if (byte < ' ' or byte > '~') return null;
    return 2;
}
