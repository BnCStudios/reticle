//! Requests that a document makes: its forms and its subresources.

const std = @import("std");
const net = @import("net");
const client = @import("client.zig");
const request = @import("request.zig");

const assert = std.debug.assert;
const url_mod = net.url;

pub const max_subresource_bytes_default: usize = 256 * 1024;

/// Submits an HTML `<form>` via GET or POST, resolving `action` against `doc_url` and `<base href>`,
/// enforcing `http`/`https` schemes, `Referer` policy (origin-only cross-origin, stripped on
/// HTTPS -> HTTP downgrade), and `opts.policy` SSRF gates.
pub fn submitForm(
    allocator: std.mem.Allocator,
    io: std.Io,
    doc_url_raw: []const u8,
    base_href: ?[]const u8,
    action: []const u8,
    method: net.forms.FormMethod,
    fields: []const net.forms.FormField,
    opts: request.RequestOptions,
) !request.Response {
    const doc_url = try url_mod.Url.parse(doc_url_raw);
    const target_url = try url_mod.Url.resolveWithBaseHref(&doc_url, base_href, action);

    var ref_buf: [url_mod.max_referer_bytes]u8 = undefined;
    const computed_ref = try url_mod.computeReferer(&doc_url, &target_url, &ref_buf);

    var req_opts = opts;
    req_opts.referer = computed_ref;

    switch (method) {
        .GET => {
            const get_url = try net.forms.formGetAlloc(allocator, target_url, fields);
            defer allocator.free(get_url);
            req_opts.method = .GET;
            req_opts.body = "";
            req_opts.content_type = null;
            return client.fetch(allocator, io, get_url, req_opts);
        },
        .POST => {
            const post_url = try target_url.hrefAlloc(allocator, false);
            defer allocator.free(post_url);
            const encoded = try net.forms.encodeFormUrlEncodedAlloc(allocator, fields, net.forms.max_form_encoded_bytes);
            defer allocator.free(encoded);
            req_opts.method = .POST;
            req_opts.body = encoded;
            req_opts.content_type = "application/x-www-form-urlencoded";
            return client.fetch(allocator, io, post_url, req_opts);
        },
    }
}

pub const SubresourceOptions = struct {
    request: request.RequestOptions = .{},
    max_subresource_bytes: usize = max_subresource_bytes_default,
};

/// Fetches a page subresource (stylesheet, image, script) relative to `doc_url_raw` and optional
/// `<base href="...">`, enforcing:
/// - `http`/`https` scheme validation (fail-closed on `javascript:`/`file:`/`data:`)
/// - `Referer` policy (same-origin full URL without fragment, cross-origin origin-only, stripped on HTTPS -> HTTP downgrade)
/// - Bounded response size (`@min(request.max_response_bytes, max_subresource_bytes)`)
/// - Existing `Policy` SSRF gates and optional `HttpCache` / `CookieJar`.
pub fn fetchSubresource(
    allocator: std.mem.Allocator,
    io: std.Io,
    doc_url_raw: []const u8,
    base_href: ?[]const u8,
    subresource_ref: []const u8,
    opts: SubresourceOptions,
) !request.Response {
    assert(opts.max_subresource_bytes > 0);
    const doc_url = try url_mod.Url.parse(doc_url_raw);
    const target_url = try url_mod.Url.resolveWithBaseHref(&doc_url, base_href, subresource_ref);

    const target_href = try target_url.hrefAlloc(allocator, false);
    defer allocator.free(target_href);

    var ref_buf: [url_mod.max_referer_bytes]u8 = undefined;
    const computed_ref = try url_mod.computeReferer(&doc_url, &target_url, &ref_buf);

    var req_opts = opts.request;
    req_opts.method = .GET;
    req_opts.body = "";
    req_opts.content_type = null;
    req_opts.referer = computed_ref;
    req_opts.max_response_bytes = @min(req_opts.max_response_bytes, opts.max_subresource_bytes);

    return client.fetch(allocator, io, target_href, req_opts);
}
