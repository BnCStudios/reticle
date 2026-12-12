//! Independent fixed-point strip evaluation; fixed-column join is a typed
//! prerequisite. No approximation for crossed or overlapping wedges.
const unit: i64 = 65536;
fn floor(v: i64) i64 {
    return (v >> 16) * unit;
}
fn ceil(v: i64) i64 {
    return floor(v + unit - 1);
}
fn mul(a: i64, b: i64) i64 {
    return (a * b) >> 16;
}
fn byte(v: i64) u8 {
    return @intCast(@max(0, @min(v, 255)));
}
fn triangle(w: i64, inv: i64) i64 {
    const q = w >> 11;
    return ((q * q * (inv >> 11)) >> 8) & 255;
}
// When a wedge spans more than two columns, its inward triangle is
// subtracted from the solid run after valuing height in full Q16.
fn inward(width: i64, inv: i64) i64 {
    return mul(width, mul(width, inv)) >> 9;
}
fn piece(at: i64, a: i64, b: i64, inv: i64, full: i64, left: bool) i64 {
    const start = floor(a);
    const stop = ceil(b);
    const n = (stop - start) >> 16;
    const j = (at - start) >> 16;
    if (n <= 0) return 0;
    if (n == 1) {
        const sum = a + b - 2 * start;
        const normalized = (if (left) 2 * unit - sum else sum) >> 9;
        return if (full == 255) normalized else (normalized * full) >> 8;
    }
    const first = start + unit - a;
    const last = b - (stop - unit);
    if (n == 2) {
        if (left) return if (j == 0) triangle(first, inv) else full - triangle(last, inv);
        return if (j == 0) full - triangle(first, inv) else triangle(last, inv);
    }
    if (left) {
        if (j == 0) return triangle(first, inv);
        if (j == n - 1) return full - inward(last, inv);
        return full - (((mul(last, inv) + (inv >> 1) + (n - 2 - j) * inv) >> 8) & 255);
    }
    if (j == 0) return full - inward(first, inv);
    if (j == n - 1) return triangle(last, inv);
    return full - (((mul(first, inv) + (inv >> 1) + (j - 1) * inv) >> 8) & 255);
}
pub const Trapezoid = struct {
    l0: i64,
    l1: i64,
    r0: i64,
    r1: i64,
    inv_l: i64,
    inv_r: i64,
    height: i64,
    pub fn valid(self: Trapezoid) bool {
        return self.height > 0 and self.height <= unit and
            ceil(@max(self.l0, self.l1)) <= floor(@min(self.r0, self.r1));
    }
    pub fn alpha(self: Trapezoid, x: i64) ?u8 {
        const l = @min(self.l0, self.l1);
        const lj = ceil(@max(self.l0, self.l1));
        const r = @max(self.r0, self.r1);
        const rj = floor(@min(self.r0, self.r1));
        if (!self.valid()) return null;
        const at = x * unit;
        const full = (self.height * 255 + unit / 2) >> 16;
        if (at < floor(l) or at >= ceil(r)) return 0;
        if (at >= lj and at < rj) return byte(full);
        if (at < lj) return byte(piece(at, l, @max(self.l0, self.l1), self.inv_l, full, true));
        return byte(piece(at, @min(self.r0, self.r1), r, self.inv_r, full, false));
    }
};
