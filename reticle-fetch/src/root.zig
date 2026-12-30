//! Requests over HTTP and HTTPS under the rules of `reticle-net`. This is
//! the only package that opens sockets.
//!
//! - client.zig: `fetch`: redirects, credentials and the cache around single hops
//! - hop.zig: one request and its answer, over sluice; cached.zig: the HTTP cache around it
//! - dialing.zig, network.zig: opening connections, and what requests share
//! - request.zig, headers.zig, request_url.zig: options, response, headers and URL
//! - redirect.zig: what a redirect changes, and who may refuse it
//! - subresource.zig: forms and subresources of a document
//! - test_*.zig: servers and certificates for the tests

const client = @import("client.zig");
const headers = @import("headers.zig");
const redirect = @import("redirect.zig");
const request = @import("request.zig");
const request_url = @import("request_url.zig");
const subresource = @import("subresource.zig");

pub const fetch = client.fetch;
pub const Network = @import("network.zig").Network;
pub const Method = request.Method;
pub const RequestOptions = request.RequestOptions;
pub const BodyTarget = request.BodyTarget;
pub const Response = request.Response;
pub const ContentEncoding = request.ContentEncoding;
pub const max_response_bytes_default = request.max_response_bytes_default;
pub const Header = headers.Header;
pub const HeaderBlock = headers.HeaderBlock;
pub const Redirect = redirect.Redirect;
pub const Approval = redirect.Approval;
pub const evaluateRedirectTransition = redirect.evaluateRedirectTransition;
pub const ParsedUrl = request_url.ParsedUrl;
pub const submitForm = subresource.submitForm;
pub const fetchSubresource = subresource.fetchSubresource;
pub const SubresourceOptions = subresource.SubresourceOptions;
