//! What scripts learn of the browser.

const std = @import("std");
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
    try c.value(all, "Mozilla/5.0 (compatible; zig-browser/0.1) | 5.0 (compatible; zig-browser/0.1) | en-US | [\"en-US\",\"en\"]");
    try c.value("window.before = navigator.languages; ''", "");
    try c.expect("Network.setUserAgentOverride {\"userAgent\":\"Phone\",\"acceptLanguage\":\"fr\",\"platform\":\"Toaster\"}", "\"result\":{}");
    try c.value(all, "Phone | Phone | fr | [\"fr\"]");
    try c.value("[navigator.platform, before.length, before === navigator.languages].join()", "Toaster,2,false");
    try c.expect("Emulation.setUserAgentOverride {\"userAgent\":\"\"}", "\"result\":{}");
    try c.value(all, "Mozilla/5.0 (compatible; zig-browser/0.1) | 5.0 (compatible; zig-browser/0.1) | en-US | [\"en-US\",\"en\"]");
    try c.value("['Linux x86_64', 'Linux aarch64', 'Win32', 'MacIntel'].includes(navigator.platform) + ''", "true");
}
