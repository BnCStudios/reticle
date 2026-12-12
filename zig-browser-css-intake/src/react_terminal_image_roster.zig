//! Exact ordered non-font observations of the unchanged held React
//! terminal capture. Never a generic image URL parser or preload detector.
const std = @import("std");
pub const ordered = [_][]const u8{
    "/_next/image?url=%2Fimages%2Fuwu.png&w=384&q=75",
    "/images/home/conf2021/cover.svg",
    "/images/home/conf2021/andrew.jpg",
    "/images/home/conf2021/lauren.jpg",
    "/images/home/conf2021/juan.jpg",
    "/_next/image?url=%2Fimages%2Fuwu.png&w=64&q=75",
    "/images/uwu.png",
    "/images/home/conf2021/rick.jpg",
    "/images/home/conf2021/shruti.jpg",
    "/images/home/conf2021/shaundai.jpg",
    "/images/home/conf2021/aakansha.jpg",
    "/images/home/conf2021/brian.jpg",
    "/images/home/conf2021/xuan.jpg",
    "/images/home/conf2021/rachel.jpg",
    "/images/home/conf2021/debbie.jpg",
    "/images/home/conf2021/sarah.jpg",
    "/images/home/conf2021/linton.jpg",
    "/images/home/conf2021/delba.jpg",
    "/images/home/conf2021/robert.jpg",
    "/images/home/conf2021/eric.jpg",
    "/images/home/conf2021/steven.jpg",
    "/images/home/conf2021/roman.jpg",
    "/images/home/conf2021/daishi.jpg",
    "/images/home/conf2021/diego.jpg",
    "/images/home/conf2021/tafu.jpg",
    "/images/home/conf2021/lyle.jpg",
    "/images/home/conf2021/helen.jpg",
    "/images/home/conf2019/cover.svg",
    "/images/home/community/react_conf_fun.webp",
    "/images/home/community/react_india_sunil.webp",
    "/images/home/community/react_conf_hallway.webp",
    "/images/home/community/react_india_hallway.webp",
    "/images/home/community/react_conf_elizabet.webp",
    "/images/home/community/react_india_selfie.webp",
    "/images/home/community/react_conf_nat.webp",
    "/images/home/community/react_india_team.webp",
    "/images/brand/react-foundation-light.svg",
    "/images/brand/react-foundation-dark.svg",
    "/images/meta-gradient.png",
};
pub fn contains(path: []const u8) bool {
    for (ordered) |p| if (std.mem.eql(u8, p, path)) return true;
    return false;
}
/// The typed origin and transcript have already been authenticated.
/// Recognize only the two fixed query request *identities*. The renderer's
/// loopback transport sees an unambiguous plain-path key, never a generic
/// query, proxy URL, or remotely routable authority.
pub fn optimizerAlias(path: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, path, "/_next/image?url=%2Fimages%2Fuwu.png&w=384&q=75")) return "/.zig-offline-react-v1/sha256-80f275678dcda105556f8123c309d95f729aee5c03771fa5d7d7f84564ad50b7";
    if (std.mem.eql(u8, path, "/_next/image?url=%2Fimages%2Fuwu.png&w=64&q=75")) return "/.zig-offline-react-v1/sha256-39e5f235ee30fc11fdf068d3b4c9dc7efc23d75189894003d191d443c823c8d5";
    return null;
}
test "exact one-off optimizer query identities never admit altered URL requests" {
    try std.testing.expectEqual(@as(usize, 39), ordered.len);
    try std.testing.expect(contains("/_next/image?url=%2Fimages%2Fuwu.png&w=384&q=75"));
    try std.testing.expect(!contains("/_next/image?url=%2Fimages%2Fuwu.png&w=128&q=75"));
    try std.testing.expect(!contains("//localhost/asset"));
    const a = optimizerAlias("/_next/image?url=%2Fimages%2Fuwu.png&w=384&q=75").?;
    const b = optimizerAlias("/_next/image?url=%2Fimages%2Fuwu.png&w=64&q=75").?;
    try std.testing.expect(!std.mem.eql(u8, a, b) and !contains(a) and !contains(b));
    try std.testing.expect(optimizerAlias("/_next/image?url=%2Fimages%2Fuwu.png&w=128&q=75") == null);
}
