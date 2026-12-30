//! Chrome's names for the reasons why a document does not come. Its clients compare them.

const std = @import("std");

const Name = struct { anyerror, []const u8 };

const names = [_]Name{
    .{ error.AccessDenied, "net::ERR_ACCESS_DENIED" },
    .{ error.BlockedByClient, "net::ERR_BLOCKED_BY_CLIENT" },
    .{ error.BlockedByResponse, "net::ERR_BLOCKED_BY_RESPONSE" },
    .{ error.CertificateExpired, "net::ERR_CERT_DATE_INVALID" },
    .{ error.CertificateNotYetValid, "net::ERR_CERT_DATE_INVALID" },
    .{ error.CertificateHostMismatch, "net::ERR_CERT_COMMON_NAME_INVALID" },
    .{ error.CertificateIssuerNotFound, "net::ERR_CERT_AUTHORITY_INVALID" },
    .{ error.ConnectionAborted, "net::ERR_CONNECTION_ABORTED" },
    .{ error.ConnectionClosed, "net::ERR_CONNECTION_CLOSED" },
    .{ error.ConnectionFailed, "net::ERR_CONNECTION_FAILED" },
    .{ error.ConnectionRefused, "net::ERR_CONNECTION_REFUSED" },
    .{ error.ConnectionReset, "net::ERR_CONNECTION_RESET" },
    .{ error.ConnectionResetByPeer, "net::ERR_CONNECTION_RESET" },
    .{ error.EndOfStream, "net::ERR_EMPTY_RESPONSE" },
    .{ error.FileNotFound, "net::ERR_FILE_NOT_FOUND" },
    .{ error.InternetDisconnected, "net::ERR_INTERNET_DISCONNECTED" },
    .{ error.InvalidUrl, "net::ERR_INVALID_URL" },
    .{ error.NetworkUnreachable, "net::ERR_ADDRESS_UNREACHABLE" },
    .{ error.HostUnreachable, "net::ERR_ADDRESS_UNREACHABLE" },
    // The page stays.
    .{ error.IsDownload, "net::ERR_ABORTED" },
    .{ error.NoContent, "net::ERR_ABORTED" },
    .{ error.PrivateIpBlocked, "net::ERR_BLOCKED_BY_PRIVATE_NETWORK_ACCESS_CHECKS" },
    .{ error.RedirectNotAllowed, "net::ERR_BLOCKED_BY_CSP" },
    .{ error.RequestAborted, "net::ERR_ABORTED" },
    .{ error.TooManyRedirects, "net::ERR_TOO_MANY_REDIRECTS" },
    .{ error.UnknownHostName, "net::ERR_NAME_NOT_RESOLVED" },
    .{ error.UnsupportedScheme, "net::ERR_UNKNOWN_URL_SCHEME" },
};

pub fn nameOf(err: anyerror) []const u8 {
    for (names) |name| if (name[0] == err) return name[1];
    const text = @errorName(err);
    if (std.mem.endsWith(u8, text, "Timeout") or std.mem.endsWith(u8, text, "TimedOut")) return "net::ERR_TIMED_OUT";
    if (std.mem.startsWith(u8, text, "Certificate")) return "net::ERR_CERT_INVALID";
    if (std.mem.startsWith(u8, text, "Tls")) return "net::ERR_SSL_PROTOCOL_ERROR";
    return "net::ERR_FAILED";
}

test nameOf {
    for ([_]Name{
        .{ error.ConnectionRefused, "net::ERR_CONNECTION_REFUSED" },
        .{ error.ConnectTimeout, "net::ERR_TIMED_OUT" },
        .{ error.CertificateSignatureInvalid, "net::ERR_CERT_INVALID" },
        .{ error.TlsHandshakeFailed, "net::ERR_SSL_PROTOCOL_ERROR" },
        .{ error.SomethingElse, "net::ERR_FAILED" },
    }) |case| try std.testing.expectEqualStrings(case[1], nameOf(case[0]));
}
