//! The properties of `<link>`, `<iframe>`, `<track>` and `<template>` elements that show an attribute.

const frames = @import("frames.zig");
const members = @import("members.zig");
const Value = @import("js").Value;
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

pub const track: []const members.Member = &[_]members.Member{
    reflection.wordOf("kind", "kind", &.{ "subtitles", "captions", "descriptions", "chapters", "metadata" }, "subtitles", "metadata"),
    reflection.address("src", "src"),
    shown("srclang", "srclang"),
    shown("label", "label"),
    flag("default", "default"),
    members.getter("readyState", trackState),
} ++ track_states;

pub const track_states: []const members.Member = &.{
    members.constant("NONE", 0),
    members.constant("LOADING", 1),
    members.constant("LOADED", 2),
    members.constant("ERROR", 3),
};

/// No media is played, so no track is ever loaded.
fn trackState(_: *members.Call) !Value {
    return members.number(0);
}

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
