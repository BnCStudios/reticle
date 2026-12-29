//! A private CA and the certificates that it issues, for tests.

const std = @import("std");
const engine = @import("tls_engine");

const P256 = std.crypto.sign.ecdsa.EcdsaP256Sha256;

pub const Certificate = struct {
    key: P256.KeyPair,
    name: []const u8,
    bytes: [1024]u8 = undefined,
    len: usize = 0,

    pub fn der(self: *const Certificate) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub fn authority(name: []const u8, seed: u8) !Certificate {
    const key: P256.KeyPair = try .generateDeterministic(@splat(seed));
    return sign(.{ .key = key, .name = name }, name, key, null);
}

/// A certificate for the DNS name `host`.
pub fn issue(ca: *const Certificate, host: []const u8) !Certificate {
    return sign(.{ .key = try .generateDeterministic(@splat(99)), .name = host }, ca.name, ca.key, host);
}

/// Trusts `ca` only.
pub fn bundleOf(gpa: std.mem.Allocator, ca: *const Certificate) !std.crypto.Certificate.Bundle {
    var bundle: std.crypto.Certificate.Bundle = .empty;
    errdefer bundle.deinit(gpa);
    try bundle.bytes.appendSlice(gpa, ca.der());
    try bundle.parseCert(gpa, 0, 0);
    return bundle;
}

/// Signs for the TLS server that shows the certificate.
pub fn signHook(ptr: *anyopaque, _: engine.types.SignatureScheme, message: []const u8, out: []u8) engine.types.Error!usize {
    const self: *const Certificate = @ptrCast(@alignCast(ptr));
    var buffer: [P256.Signature.der_encoded_length_max]u8 = undefined;
    const signature = self.key.sign(message, null) catch return error.InternalError;
    const encoded = signature.toDer(&buffer);
    @memcpy(out[0..encoded.len], encoded);
    return encoded.len;
}

fn sign(blank: Certificate, issuer: []const u8, issuer_key: P256.KeyPair, host: ?[]const u8) !Certificate {
    var out = blank;
    var tbs: Der = .{};
    {
        const all = tbs.open(0x30);
        defer tbs.close(all);
        tbs.put(&.{ 0xa0, 3, 2, 1, 2 }); // version 3
        tbs.put(&.{ 2, 1, 1 }); // serial number
        tbs.put(&ecdsa_with_sha256);
        tbs.putName(issuer);
        {
            const validity = tbs.open(0x30);
            defer tbs.close(validity);
            tbs.put(&.{ 0x17, 13 });
            tbs.put("200101000000Z");
            tbs.put(&.{ 0x17, 13 });
            tbs.put("491231235959Z");
        }
        tbs.putName(out.name);
        {
            const spki = tbs.open(0x30);
            defer tbs.close(spki);
            tbs.put(&.{ 0x30, 0x13, 6, 7, 0x2a, 0x86, 0x48, 0xce, 0x3d, 2, 1, 6, 8, 0x2a, 0x86, 0x48, 0xce, 0x3d, 3, 1, 7, 3, 66, 0 });
            tbs.put(&out.key.public_key.toUncompressedSec1());
        }
        const wrapper = tbs.open(0xa3);
        defer tbs.close(wrapper);
        const extensions = tbs.open(0x30);
        defer tbs.close(extensions);
        if (host) |dns_name| {
            const extension = tbs.open(0x30);
            defer tbs.close(extension);
            tbs.put(&.{ 6, 3, 0x55, 0x1d, 17 }); // subjectAltName
            const value = tbs.open(4);
            defer tbs.close(value);
            const names = tbs.open(0x30);
            defer tbs.close(names);
            const entry = tbs.open(0x82);
            defer tbs.close(entry);
            tbs.put(dns_name);
        } else {
            tbs.put(&.{ 0x30, 15, 6, 3, 0x55, 0x1d, 19, 1, 1, 0xff, 4, 5, 0x30, 3, 1, 1, 0xff }); // basicConstraints: a CA
            tbs.put(&.{ 0x30, 14, 6, 3, 0x55, 0x1d, 15, 1, 1, 0xff, 4, 4, 3, 2, 1, 6 }); // keyUsage: signs certificates
        }
    }
    var buffer: [P256.Signature.der_encoded_length_max]u8 = undefined;
    const signature = (try issuer_key.sign(tbs.bytes[0..tbs.len], null)).toDer(&buffer);
    var whole: Der = .{};
    {
        const all = whole.open(0x30);
        defer whole.close(all);
        whole.put(tbs.bytes[0..tbs.len]);
        whole.put(&ecdsa_with_sha256);
        const bits = whole.open(3);
        defer whole.close(bits);
        whole.put(&.{0});
        whole.put(signature);
    }
    out.bytes = whole.bytes;
    out.len = whole.len;
    return out;
}

const ecdsa_with_sha256 = [_]u8{ 0x30, 10, 6, 8, 0x2a, 0x86, 0x48, 0xce, 0x3d, 4, 3, 2 };

/// Writes DER and moves the contents aside when their length is known.
const Der = struct {
    bytes: [1024]u8 = undefined,
    len: usize = 0,

    fn put(self: *Der, data: []const u8) void {
        @memcpy(self.bytes[self.len..][0..data.len], data);
        self.len += data.len;
    }

    fn putName(self: *Der, common_name: []const u8) void {
        const name = self.open(0x30);
        defer self.close(name);
        const set = self.open(0x31);
        defer self.close(set);
        const pair = self.open(0x30);
        defer self.close(pair);
        self.put(&.{ 6, 3, 0x55, 4, 3 });
        const text = self.open(0x0c);
        defer self.close(text);
        self.put(common_name);
    }

    fn open(self: *Der, tag: u8) usize {
        self.put(&.{tag});
        return self.len;
    }

    fn close(self: *Der, start: usize) void {
        const size = self.len - start;
        const extra: usize = if (size < 128) 1 else if (size < 256) 2 else 3;
        @memmove(self.bytes[start + extra ..][0..size], self.bytes[start..][0..size]);
        switch (extra) {
            1 => self.bytes[start] = @intCast(size),
            2 => self.bytes[start..][0..2].* = .{ 0x81, @intCast(size) },
            else => self.bytes[start..][0..3].* = .{ 0x82, @intCast(size >> 8), @truncate(size) },
        }
        self.len += extra;
    }
};
