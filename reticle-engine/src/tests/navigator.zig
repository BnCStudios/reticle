//! What scripts learn of the browser.

const Client = @import("cdp_client.zig").Client;

const all = "[navigator.userAgent, navigator.appVersion, navigator.language, JSON.stringify(navigator.languages)].join(' | ')";

test "navigator says what requests say, and nothing that is not so" {
    var c: Client = try .init(.{ .user_agent = "Mozilla/5.0 (Own)", .accept_language = "de-CH, de;q=0.9,,en;q=0.1" });
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/", "<!doctype html>");
    try c.value(all, "Mozilla/5.0 (Own) | 5.0 (Own) | de-CH | [\"de-CH\",\"de\",\"en\"]");
    try c.value("[navigator.onLine, navigator.cookieEnabled, navigator.webdriver, navigator.hardwareConcurrency, navigator.maxTouchPoints, navigator.appName, navigator.product, navigator.vendor].join()", "true,true,true,4,0,Netscape,Gecko,");
    try c.value("'' + (navigator === window.navigator && navigator instanceof Navigator && navigator.languages === navigator.languages && Object.isFrozen(navigator.languages))", "true");
    try c.value("['serviceWorker', 'clipboard', 'geolocation', 'share', 'gpu', 'userAgentData'].filter(name => name in navigator).join()", "");
    try c.value("'use strict'; try { navigator.userAgent = 'x'; 'set' } catch (e) { e.name }", "TypeError");
    try c.value("try { Object.create(Navigator.prototype).userAgent } catch (e) { e.message }", "Illegal invocation");
    try c.value("String(navigator) + Object.keys(Navigator.prototype).includes('userAgent')", "[object Navigator]true");
    try c.engine.navigateHtml("data:text/html,", "<!doctype html>");
    try c.value("'' + navigator.cookieEnabled", "false");
}

test "a client changes what navigator says" {
    var c: Client = try .init(.{});
    defer c.deinit();
    try c.engine.navigateHtml("https://site.example/", "<!doctype html>");
    try c.value(all, "Mozilla/5.0 (compatible; reticle/0.1) | 5.0 (compatible; reticle/0.1) | en-US | [\"en-US\",\"en\"]");
    try c.value("window.before = navigator.languages; ''", "");
    try c.expect("Network.setUserAgentOverride {\"userAgent\":\"Phone\",\"acceptLanguage\":\"fr\",\"platform\":\"Toaster\"}", "\"result\":{}");
    try c.value(all, "Phone | Phone | fr | [\"fr\"]");
    try c.value("[navigator.platform, before.length, before === navigator.languages].join()", "Toaster,2,false");
    try c.expect("Emulation.setUserAgentOverride {\"userAgent\":\"\"}", "\"result\":{}");
    try c.value(all, "Mozilla/5.0 (compatible; reticle/0.1) | 5.0 (compatible; reticle/0.1) | en-US | [\"en-US\",\"en\"]");
    try c.value("['Linux x86_64', 'Linux aarch64', 'Win32', 'MacIntel'].includes(navigator.platform) + ''", "true");
}

test "navigator.webdriver tells a program from a person" {
    for ([_]bool{ true, false }) |is_automated| {
        var c: Client = try .init(.{ .is_automated = is_automated });
        defer c.deinit();
        try c.engine.navigateHtml("https://site.example/", "<!doctype html><iframe srcdoc='<p>'></iframe>");
        try c.value("[navigator.webdriver, 'webdriver' in navigator, frames[0].navigator.webdriver].join()", if (is_automated) "true,true,true" else "false,true,false");
    }
}

test "each page has the user agent that the host has for it" {
    const agents = struct {
        fn of(_: *anyopaque, url: []const u8) []const u8 {
            return if (@import("std").mem.startsWith(u8, url, "https://old.example/")) "Other/1" else "Own/1";
        }
    };
    var nothing: u8 = 0;
    var c: Client = try .init(.{ .user_agent = "Own/1", .user_agents = .{ .ctx = &nothing, .of = agents.of } });
    defer c.deinit();
    const said = "[navigator.userAgent, frames[0].navigator.userAgent].join()";
    try c.engine.navigateHtml("https://old.example/", "<!doctype html><iframe srcdoc='<p>'></iframe>");
    try c.value(said, "Other/1,Other/1");
    try c.engine.navigateHtml("https://site.example/", "<!doctype html><iframe srcdoc='<p>'></iframe>");
    try c.value(said, "Own/1,Own/1");
    _ = try c.engine.back();
    try c.value(said, "Other/1,Other/1");
}
