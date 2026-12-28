//! The properties of `<link>`, `<iframe>` and `<template>` elements that show an attribute.

const frames = @import("frames.zig");
const members = @import("members.zig");
const reflection = @import("reflection.zig");

const flag = reflection.flag;
const oneOf = reflection.oneOf;
const shown = reflection.shown;

pub const link: []const members.Member = &.{
    flag("disabled", "disabled"),
    reflection.address("href", "href"),
    reflection.cross_origin,
    shown("rel", "rel"),
    shown("media", "media"),
    shown("hreflang", "hreflang"),
    shown("type", "type"),
    oneOf("as", "as", &.{ "script", "style", "image", "font", "fetch", "track", "json", "worker" }, ""),
    reflection.referrer_policy,
    shown("charset", "charset"),
    shown("rev", "rev"),
    shown("target", "target"),
    shown("integrity", "integrity"),
    reflection.fetch_priority,
};

pub const template: []const members.Member = &.{
    oneOf("shadowRootMode", "shadowrootmode", &.{ "open", "closed" }, ""),
    flag("shadowRootDelegatesFocus", "shadowrootdelegatesfocus"),
    flag("shadowRootClonable", "shadowrootclonable"),
    flag("shadowRootSerializable", "shadowrootserializable"),
};

pub const iframe: []const members.Member = frames.iframe ++ &[_]members.Member{
    reflection.address("src", "src"),
    shown("srcdoc", "srcdoc"),
    shown("width", "width"),
    shown("height", "height"),
    shown("align", "align"),
    shown("scrolling", "scrolling"),
    shown("frameBorder", "frameborder"),
    reflection.address("longDesc", "longdesc"),
    shown("marginHeight", "marginheight"),
    shown("marginWidth", "marginwidth"),
    shown("allow", "allow"),
    flag("allowFullscreen", "allowfullscreen"),
    oneOf("loading", "loading", &.{"lazy"}, "eager"),
    reflection.referrer_policy,
};
