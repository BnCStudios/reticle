const std = @import("std");
const integer = std.math.big.int;
const Limb = std.math.big.Limb;

pub const max_bits = 4096;
const limb_bits = @bitSizeOf(Limb);
const value_limbs = max_bits / limb_bits;
const work_limbs = value_limbs * 2 + 4;
pub const store_limbs = 2048;
pub const decimal_capacity = (max_bits + 1) / 3 + 2;
pub const Error = error{ BigIntLimit, BigIntTypeError, BigIntRangeError, InvalidBigInt, WorkLimit, StringLimit, StaleBigInt };

pub const Ref = struct {
    epoch: u64,
    start: u16,
    len: u16,
    positive: bool,
};

/// Epochs of the store tails reclaimed during one execution. A reclaim gives
/// everything from its floor upward a fresh epoch, so a handle to a dead value
/// cannot read whatever is stored in its place, while handles below the floor
/// stay valid untouched. The running parser owns this table; it is never part
/// of a transaction copy. Starts strictly increase, so it cannot overflow.
pub const Regions = struct {
    count: usize = 0,
    starts: [store_limbs]u16 = undefined,
    epochs: [store_limbs]u64 = undefined,

    fn below(self: *const Regions, start: usize) usize {
        var low: usize = 0;
        var high = self.count;
        while (low < high) {
            const middle = low + (high - low) / 2;
            if (self.starts[middle] <= start) low = middle + 1 else high = middle;
        }
        return low;
    }

    fn open(self: *Regions, start: u16, epoch: u64) void {
        while (self.count != 0 and self.starts[self.count - 1] >= start) self.count -= 1;
        self.starts[self.count] = start;
        self.epochs[self.count] = epoch;
        self.count += 1;
    }
};

pub const Store = struct {
    data: [store_limbs]Limb = undefined,
    len: u32 = 0,
    present: bool = false,
    epoch: u64 = 1,
    /// Attached only while a script runs; a committed store has one epoch.
    regions: ?*Regions = null,

    fn epochAt(self: *const Store, start: usize) u64 {
        const regions = self.regions orelse return self.epoch;
        const index = regions.below(start);
        return if (index == 0) self.epoch else regions.epochs[index - 1];
    }

    /// The highest epoch in use; the last region was always opened last.
    pub fn newestEpoch(self: *const Store) u64 {
        const regions = self.regions orelse return self.epoch;
        return if (regions.count == 0) self.epoch else regions.epochs[regions.count - 1];
    }

    pub fn get(self: *const Store, ref: Ref) Error!integer.Const {
        // Zero owns no limbs, so only a commit can expire it.
        if (ref.len == 0) {
            if (ref.epoch != self.epoch or ref.start != 0 or !ref.positive) return error.StaleBigInt;
            return zero;
        }
        if (ref.epoch != self.epochAt(ref.start)) return error.StaleBigInt;
        if (ref.len > value_limbs or ref.start >= self.len or ref.len > self.len - ref.start) return error.StaleBigInt;
        const slice = self.data[ref.start..][0..ref.len];
        if (slice[slice.len - 1] == 0) return error.StaleBigInt;
        return .{ .limbs = slice, .positive = ref.positive };
    }

    pub fn put(self: *Store, v: integer.Const) Error!Ref {
        if (v.eqlZero()) {
            self.present = true;
            return .{ .epoch = self.epoch, .start = 0, .len = 0, .positive = true };
        }
        if (v.bitCountAbs() > max_bits or v.limbs.len > self.data.len - self.len) return error.BigIntLimit;
        const start = self.len;
        @memcpy(self.data[start..][0..v.limbs.len], v.limbs);
        self.len += @intCast(v.limbs.len);
        self.present = true;
        return .{ .epoch = self.epochAt(start), .start = @intCast(start), .len = @intCast(v.limbs.len), .positive = v.positive };
    }

    pub fn flip(self: *const Store, ref: Ref) Error!Ref {
        _ = try self.get(ref);
        var result = ref;
        if (ref.len != 0) result.positive = !ref.positive;
        return result;
    }
};

/// One mark, slide and rewrite pass over the store from `floor` upward.
/// The caller presents every root to `keep`, calls `slide` once, then stores
/// `moved` back into every root. Only `keep` can fail, and it changes nothing.
pub const Sweep = struct {
    store: *Store,
    floor: usize,
    /// A commit also rewrites zeros and leaves a single epoch behind.
    commit: bool,
    epoch: u64,
    any: bool = false,
    /// Limb count of the live value at each start; zero is dead storage.
    live: [store_limbs]u8 = @splat(0),
    target: [store_limbs]u16 = undefined,

    pub fn begin(store: *Store, floor: usize, commit: bool) Error!Sweep {
        std.debug.assert(floor <= store.len and (!commit or floor == 0));
        const newest = store.newestEpoch();
        if (newest == std.math.maxInt(u64)) return error.BigIntLimit;
        return .{ .store = store, .floor = floor, .commit = commit, .epoch = newest + 1 };
    }

    pub fn keep(self: *Sweep, ref: Ref) Error!void {
        _ = try self.store.get(ref);
        self.any = true;
        if (ref.len != 0 and ref.start >= self.floor) self.live[ref.start] = @intCast(ref.len);
    }

    pub fn slide(self: *Sweep) void {
        const store = self.store;
        var from = self.floor;
        var to = self.floor;
        while (from < store.len) {
            const count = self.live[from];
            if (count == 0) {
                from += 1;
                continue;
            }
            if (from != to) std.mem.copyForwards(Limb, store.data[to..][0..count], store.data[from..][0..count]);
            self.target[from] = @intCast(to);
            from += count;
            to += count;
        }
        store.len = @intCast(to);
        if (self.commit) {
            store.epoch = self.epoch;
            store.present = self.any;
            if (store.regions) |regions| regions.count = 0;
        } else store.regions.?.open(@intCast(self.floor), self.epoch);
    }

    /// Idempotent, so a root reached twice is still rewritten once.
    pub fn moved(self: *const Sweep, ref: Ref) Ref {
        if (ref.epoch == self.epoch) return ref;
        var result = ref;
        if (ref.len == 0) {
            if (self.commit) result.epoch = self.epoch;
        } else if (ref.start >= self.floor) {
            std.debug.assert(self.live[ref.start] == ref.len);
            result.start = self.target[ref.start];
            result.epoch = self.epoch;
        }
        return result;
    }
};

const zero: integer.Const = .{ .limbs = &.{0}, .positive = true };
pub const one: integer.Const = .{ .limbs = &.{1}, .positive = true };
const neg_one: integer.Const = .{ .limbs = &.{1}, .positive = false };

fn mutable(storage: []Limb) integer.Mutable {
    return .{ .limbs = storage, .len = 1, .positive = true };
}

pub fn debit(fuel: *usize, amount: usize) Error!void {
    if (amount > fuel.*) return error.WorkLimit;
    fuel.* -= amount;
}

/// Internal digit decoder. The lexer separately enforces literal grammar;
/// callers parsing a StringToBigInt must exclude separators before calling.
pub fn parse(out: *Store, base: u8, digits: []const u8, negative: bool, fuel: *usize) Error!Ref {
    var start: usize = 0;
    while (start < digits.len and (digits[start] == '0' or digits[start] == '_')) start += 1;
    try debit(fuel, 1 + digits.len / 8);
    if (start == digits.len) return out.put(zero);
    const src = digits[start..];
    var significant: usize = 0;
    for (src) |c| {
        if (c != '_') significant += 1;
    }
    if ((significant - 1) * std.math.log2_int(u8, base) + 1 > max_bits) return error.BigIntLimit;
    const area = integer.calcSetStringLimbCount(base, significant);
    if (area > work_limbs) return error.BigIntLimit;
    try debit(fuel, area * (1 + significant / 32));
    var limbs: [work_limbs]Limb = undefined;
    var target = mutable(limbs[0..area]);
    target.setString(base, src) catch return error.InvalidBigInt;
    target.positive = !negative;
    return out.put(target.toConst());
}

pub fn fromNumber(out: *Store, number: f64) Error!Ref {
    if (!std.math.isFinite(number) or @trunc(number) != number) return error.BigIntRangeError;
    var limbs: [work_limbs]Limb = undefined;
    var target = mutable(&limbs);
    _ = target.setFloat(number, .trunc);
    return out.put(target.toConst());
}

/// Construct an exact transaction-owned BigInt from a type's 64-bit
/// binary representation, without converting via a JS Number.
pub fn fromByteBits64(out: *Store, bits: u64, signed: bool) Error!Ref {
    const negative = signed and (bits & 0x8000_0000_0000_0000) != 0;
    const magnitude: u64 = if (negative) 0 -% bits else bits;
    var limbs: [(64 + limb_bits - 1) / limb_bits]Limb = undefined;
    for (&limbs, 0..) |*word, i| {
        const remaining = magnitude >> @as(u6, @intCast(i * limb_bits));
        word.* = if (limb_bits < 64) @truncate(remaining) else @intCast(remaining);
    }
    var len: usize = limbs.len;
    while (len > 1 and limbs[len - 1] == 0) len -= 1;
    return out.put(.{ .limbs = limbs[0..len], .positive = !negative });
}

/// ECMAScript ToBigUint64 residue; writing an Int64 emits the same bits.
pub fn byteResidue64(value: integer.Const) u64 {
    var magnitude: u64 = 0;
    for (value.limbs[0..@min(value.limbs.len, (64 + limb_bits - 1) / limb_bits)], 0..) |word, i| {
        const low: u64 = if (limb_bits <= 64) @intCast(word) else @truncate(word);
        magnitude |= low << @as(u6, @intCast(i * limb_bits));
    }
    return if (value.positive) magnitude else 0 -% magnitude;
}

test "BigInt byte bits preserve signed minima unsigned maxima and modular residue" {
    var store: Store = .{};
    const min = try fromByteBits64(&store, 0x8000_0000_0000_0000, true);
    const max = try fromByteBits64(&store, 0xffff_ffff_ffff_ffff, false);
    const minus_one = try fromByteBits64(&store, 0xffff_ffff_ffff_ffff, true);
    const zero_bits = try fromByteBits64(&store, 0, true);
    try std.testing.expect(!(try store.get(min)).positive);
    try std.testing.expect((try store.get(max)).positive);
    try std.testing.expect((try store.get(minus_one)).order(neg_one) == .eq);
    try std.testing.expect((try store.get(zero_bits)).eqlZero());
    try std.testing.expectEqual(@as(u64, 0x8000_0000_0000_0000), byteResidue64(try store.get(min)));
    try std.testing.expectEqual(@as(u64, 0xffff_ffff_ffff_ffff), byteResidue64(try store.get(max)));
    var fuel: usize = 8192;
    const huge = try parse(&store, 16, "10000000000000001", true, &fuel);
    try std.testing.expectEqual(@as(u64, 0xffff_ffff_ffff_ffff), byteResidue64(try store.get(huge)));
}

pub fn format(value: integer.Const, buffer: []u8, fuel: *usize) Error![]const u8 {
    try debit(fuel, value.limbs.len * value.limbs.len + 1);
    if (buffer.len < value.sizeInBaseUpperBound(10)) return error.StringLimit;
    var workspace: [integer.calcToStringLimbsBufferLen(value_limbs, 10)]Limb = undefined;
    return buffer[0..value.toString(buffer, 10, .lower, &workspace)];
}

/// Same bounded limb store, caller-owned output, and calibrated work
/// accounting as decimal formatting; no malloc or host Number conversion.
pub fn formatRadix(value: integer.Const, base: u8, buffer: []u8, fuel: *usize) Error![]const u8 {
    if (base < 2 or base > 36) return error.BigIntRangeError;
    if (base == 10) return format(value, buffer, fuel);
    try debit(fuel, value.limbs.len * value.limbs.len + 1);
    if (buffer.len < value.sizeInBaseUpperBound(base)) return error.StringLimit;
    // The standard library starts a digit at every limb, but the three and five
    // bits of these digits do not divide a limb.
    if ((base == 8 or base == 32) and !value.eqlZero()) return formatBits(value, base, buffer);
    var work: [integer.calcToStringLimbsBufferLen(value_limbs, 36)]Limb = undefined;
    return buffer[0..value.toString(buffer, base, .lower, &work)];
}

fn formatBits(value: integer.Const, base: u8, buffer: []u8) []const u8 {
    const width = std.math.log2_int(u8, base);
    const digits = (value.bitCountAbs() + width - 1) / width;
    const sign = @intFromBool(!value.positive);
    if (!value.positive) buffer[0] = '-';
    for (0..digits) |position| {
        var digit: u8 = 0;
        for (0..width) |bit| {
            const at = position * width + bit;
            if (at / limb_bits == value.limbs.len) break;
            const word = value.limbs[at / limb_bits] >> @intCast(at % limb_bits);
            digit |= @as(u8, @intCast(word & 1)) << @intCast(bit);
        }
        buffer[sign + digits - 1 - position] = std.fmt.digitToChar(digit, .lower);
    }
    return buffer[0 .. sign + digits];
}

test "every radix formats the digits of values longer than a limb" {
    // Computed with Python's integers.
    const known = [_]struct { hex: []const u8, negative: bool, base: u8, text: []const u8 }{
        .{ .hex = "10000000000000000", .negative = false, .base = 8, .text = "2000000000000000000000" },
        .{ .hex = "10000000000000000", .negative = false, .base = 32, .text = "g000000000000" },
        .{ .hex = "10000000000000000", .negative = false, .base = 3, .text = "11112220022122120101211020120210210211221" },
        .{ .hex = "10000000000000000", .negative = false, .base = 36, .text = "3w5e11264sgsg" },
        .{ .hex = "10000000000053977", .negative = true, .base = 8, .text = "-2000000000000001234567" },
        .{ .hex = "10000000000053977", .negative = true, .base = 32, .text = "-g00000000aebn" },
        .{ .hex = "10000000000053977", .negative = true, .base = 3, .text = "-11112220022122120101211020121110012112002" },
        .{ .hex = "10000000000053977", .negative = true, .base = 36, .text = "-3w5e11264zszb" },
        .{ .hex = "1fd5863c3eb0469ec21a937a76f3432ffd73d97e447606b683ecf6f6e4a7ae225bfaff1eaaf8b0a1", .negative = false, .base = 8, .text = "3765303074175301064754103244675166746414577727173137442166015332037317336671123656104557727761725276130241" },
        .{ .hex = "1fd5863c3eb0469ec21a937a76f3432ffd73d97e447606b683ecf6f6e4a7ae225bfaff1eaaf8b0a1", .negative = false, .base = 32, .text = "3vaocf1um139tggqidt7dsq35vun7mbu8hr0ddk3tjrfdp57loh5nunv3qlfhc51" },
        .{ .hex = "1fd5863c3eb0469ec21a937a76f3432ffd73d97e447606b683ecf6f6e4a7ae225bfaff1eaaf8b0a1", .negative = false, .base = 3, .text = "100000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000" },
        .{ .hex = "1fd5863c3eb0469ec21a937a76f3432ffd73d97e447606b683ecf6f6e4a7ae225bfaff1eaaf8b0a1", .negative = false, .base = 36, .text = "3375wqjpxmrpeavhcpvslqcw6be4sb45nfy61n60v7llcxnro9dixzvozb0529" },
        .{ .hex = "ffffffffffffffff", .negative = true, .base = 8, .text = "-1777777777777777777777" },
        .{ .hex = "ffffffffffffffff", .negative = true, .base = 32, .text = "-fvvvvvvvvvvvv" },
    };
    var text: [max_bits + 2]u8 = undefined;
    for (known) |item| {
        var store: Store = .{};
        var fuel: usize = 1 << 16;
        const ref = try parse(&store, 16, item.hex, item.negative, &fuel);
        try std.testing.expectEqualStrings(item.text, try formatRadix(try store.get(ref), item.base, &text, &fuel));
    }

    // Against digits carried one bit at a time, which knows nothing of limbs.
    var rng = std.Random.DefaultPrng.init(0x7ad1c5);
    const random = rng.random();
    for (0..60) |round| {
        var bytes: [max_bits / 8]u8 = undefined;
        random.bytes(&bytes);
        const count = if (round < 40) 1 + round else random.intRangeAtMost(usize, 1, bytes.len);
        if (round % 3 == 0) @memset(bytes[0 .. count - 1], 0);
        const negative = round % 2 == 1;
        var hex: [bytes.len * 2]u8 = undefined;
        for (0..count) |i| _ = try std.fmt.bufPrint(hex[i * 2 ..][0..2], "{x:0>2}", .{bytes[count - 1 - i]});
        var store: Store = .{};
        var fuel: usize = 1 << 20;
        const value = try store.get(try parse(&store, 16, hex[0 .. count * 2], negative, &fuel));
        for (2..37) |base| {
            var digits: [max_bits]u8 = @splat(0);
            var length: usize = 1;
            for (0..count * 8) |bit| {
                const at = count * 8 - 1 - bit;
                var carry: usize = (bytes[at / 8] >> @intCast(at % 8)) & 1;
                for (digits[0..length]) |*digit| {
                    const sum = @as(usize, digit.*) * 2 + carry;
                    digit.* = @intCast(sum % base);
                    carry = sum / base;
                }
                if (carry != 0) {
                    digits[length] = @intCast(carry);
                    length += 1;
                }
            }
            var wanted: [max_bits + 1]u8 = undefined;
            wanted[0] = '-';
            for (0..length) |i| wanted[1 + i] = std.fmt.digitToChar(digits[length - 1 - i], .lower);
            const signed = negative and !value.eqlZero();
            try std.testing.expectEqualStrings(wanted[@intFromBool(!signed) .. length + 1], try formatRadix(value, @intCast(base), &text, &fuel));
        }
    }
}

pub fn compareNumber(value: integer.Const, number: f64) ?std.math.Order {
    if (std.math.isNan(number)) return null;
    if (std.math.isInf(number)) return if (number > 0) .lt else .gt;
    var limbs: [work_limbs]Limb = undefined;
    var as_int = mutable(&limbs);
    const exact = as_int.setFloat(number, .trunc);
    const order = value.order(as_int.toConst());
    if (order != .eq or exact == .exact) return order;
    return if (number > 0) .lt else .gt;
}

pub fn wrap(store: *Store, value: integer.Const, bits: u64, signed: bool, fuel: *usize) Error!Ref {
    if (bits == 0) return store.put(zero);
    if (bits > max_bits) {
        if (signed or value.positive) return store.put(value);
        return error.BigIntLimit;
    }
    try debit(fuel, 1 + @max(value.limbs.len, @as(usize, @intCast(bits)) / limb_bits));
    var result: [work_limbs]Limb = undefined;
    var dst = mutable(&result);
    dst.truncate(value, if (signed) .signed else .unsigned, @intCast(bits));
    return store.put(dst.toConst());
}

pub const Operator = enum { add, sub, mul, div, rem, power, bit_and, bit_or, bit_xor, shl, shr, complement };

pub fn apply(store: *Store, op: Operator, a: integer.Const, b: integer.Const, fuel: *usize) Error!Ref {
    const a_len = a.limbs.len;
    const b_len = b.limbs.len;
    try debit(fuel, 1 + switch (op) {
        .div, .rem, .mul => a_len * b_len,
        else => @max(a_len, b_len),
    });
    var storage: [work_limbs]Limb = undefined;
    var dst = mutable(&storage);
    switch (op) {
        .add => dst.add(a, b),
        .sub => dst.sub(a, b),
        .mul => dst.mulNoAlias(a, b, null),
        .div, .rem => {
            if (b.eqlZero()) return error.BigIntRangeError;
            var rem_storage: [work_limbs]Limb = undefined;
            var rem = mutable(&rem_storage);
            var scratch: [integer.calcDivLimbsBufferLen(value_limbs, value_limbs)]Limb = undefined;
            dst.divTrunc(&rem, a, b, scratch[0..integer.calcDivLimbsBufferLen(a_len, b_len)]);
            if (op == .rem) return store.put(rem.toConst());
        },
        .power => {
            if (!b.positive) return error.BigIntRangeError;
            if (b.eqlZero()) return store.put(one);
            if (a.eqlZero()) return store.put(zero);
            if (a.limbs.len == 1 and a.limbs[0] == 1)
                return store.put(if (!a.positive and b.limbs[0] & 1 == 1) neg_one else one);
            var n = b.toInt(usize) catch return error.BigIntLimit;
            if (n > max_bits / (a.bitCountAbs() - 1)) return error.BigIntLimit;
            var power_storage: [work_limbs]Limb = undefined;
            var power = mutable(&power_storage);
            power.copy(a);
            dst.set(1);
            var scratch: [work_limbs]Limb = undefined;
            var product = mutable(&scratch);
            while (n != 0) : (n >>= 1) {
                if (n & 1 == 1) {
                    try multiplyBounded(&product, dst.toConst(), power.toConst(), fuel);
                    dst.copy(product.toConst());
                }
                if (n > 1) {
                    try multiplyBounded(&product, power.toConst(), power.toConst(), fuel);
                    power.copy(product.toConst());
                }
            }
        },
        .bit_and => dst.bitAnd(a, b),
        .bit_or => dst.bitOr(a, b),
        .bit_xor => dst.bitXor(a, b),
        .complement => dst.sub(neg_one, a),
        .shl, .shr => {
            if (a.eqlZero()) return store.put(zero);
            const left = (op == .shl) == b.positive;
            const magnitude = if (b.positive) b else b.negate();
            const shift = magnitude.toInt(usize) catch {
                if (left) return error.BigIntLimit;
                return store.put(if (a.positive) zero else neg_one);
            };
            if (left) {
                if (shift > max_bits - a.bitCountAbs()) return error.BigIntLimit;
                try debit(fuel, 1 + shift / limb_bits);
                dst.shiftLeft(a, shift);
            } else if (shift >= a.bitCountAbs()) {
                return store.put(if (a.positive) zero else neg_one);
            } else dst.shiftRight(a, shift);
        },
    }
    return store.put(dst.toConst());
}

fn multiplyBounded(dst: *integer.Mutable, a: integer.Const, b: integer.Const, fuel: *usize) Error!void {
    try debit(fuel, 1 + a.limbs.len * b.limbs.len);
    dst.mulNoAlias(a, b, null);
    if (dst.toConst().bitCountAbs() > max_bits) return error.BigIntLimit;
}

test "seeded arithmetic stays canonical and replays exactly" {
    var rng = std.Random.DefaultPrng.init(0xb17_128);
    const random = rng.random();
    for (0..384) |_| {
        const a: i128 = random.int(i64);
        const raw_b: i128 = random.int(i64);
        const b = if (raw_b == 0) 1 else raw_b;
        var store: Store = .{};
        var lhs_storage: [work_limbs]Limb = undefined;
        var rhs_storage: [work_limbs]Limb = undefined;
        var lhs = mutable(&lhs_storage);
        var rhs = mutable(&rhs_storage);
        lhs.set(a);
        rhs.set(b);
        var fuel: usize = 256;
        for ([_]Operator{ .add, .sub, .mul, .div, .rem, .bit_and, .bit_xor, .bit_or }) |op| {
            const expected = switch (op) {
                .add => a + b,
                .sub => a - b,
                .mul => a * b,
                .div => @divTrunc(a, b),
                .rem => @rem(a, b),
                .bit_and => a & b,
                .bit_xor => a ^ b,
                .bit_or => a | b,
                else => unreachable,
            };
            const result = try store.get(try apply(&store, op, lhs.toConst(), rhs.toConst(), &fuel));
            try std.testing.expectEqual(expected, try result.toInt(i128));
            try std.testing.expect(!result.eqlZero() or result.positive);
        }
    }
}

test "beyond-u128 arithmetic shifts exponents wrapping and bounds stay deterministic" {
    var store: Store = .{};
    var fuel: usize = 65536;
    const base = try parse(&store, 16, "10000000000000000000000000000000000000000000000000000000000000001", false, &fuel);
    const neg_base = try store.flip(base);
    const three = try parse(&store, 10, "3", false, &fuel);
    const neg_three = try store.flip(three);

    // Division and remainder signs beyond u128: a == (a / b) * b + (a % b)
    const q = try apply(&store, .div, try store.get(neg_base), try store.get(three), &fuel);
    const r = try apply(&store, .rem, try store.get(neg_base), try store.get(three), &fuel);
    try std.testing.expect(!(try store.get(q)).positive);
    try std.testing.expect(!(try store.get(r)).positive);
    const prod = try apply(&store, .mul, try store.get(q), try store.get(three), &fuel);
    const recon = try apply(&store, .add, try store.get(prod), try store.get(r), &fuel);
    try std.testing.expect((try store.get(recon)).order(try store.get(neg_base)) == .eq);

    // Division/remainder by zero and negative exponent report BigIntRangeError
    const zero_ref = try parse(&store, 10, "0", false, &fuel);
    try std.testing.expectError(error.BigIntRangeError, apply(&store, .div, try store.get(base), try store.get(zero_ref), &fuel));
    try std.testing.expectError(error.BigIntRangeError, apply(&store, .rem, try store.get(base), try store.get(zero_ref), &fuel));
    try std.testing.expectError(error.BigIntRangeError, apply(&store, .power, try store.get(base), try store.get(neg_three), &fuel));

    // Negative arithmetic right shift rounds toward -infinity (two's complement)
    const one_ref = try parse(&store, 10, "1", false, &fuel);
    const shifted = try apply(&store, .shr, try store.get(neg_base), try store.get(one_ref), &fuel);
    const expected_shift = try parse(&store, 16, "8000000000000000000000000000000000000000000000000000000000000001", true, &fuel);
    try std.testing.expect((try store.get(shifted)).order(try store.get(expected_shift)) == .eq);

    // Exponent bounds at exact max_bits (2^4095 fits; 2^4096 exceeds max_bits)
    const two = try parse(&store, 10, "2", false, &fuel);
    const e4095 = try parse(&store, 10, "4095", false, &fuel);
    const e4096 = try parse(&store, 10, "4096", false, &fuel);
    const p4095 = try apply(&store, .power, try store.get(two), try store.get(e4095), &fuel);
    try std.testing.expectEqual(@as(usize, 4096), (try store.get(p4095)).bitCountAbs());
    try std.testing.expectError(error.BigIntLimit, apply(&store, .power, try store.get(two), try store.get(e4096), &fuel));

    // compareNumber with subnormals, signed zero, infinities, NaN
    try std.testing.expectEqual(@as(?std.math.Order, .lt), compareNumber(try store.get(zero_ref), 5e-324));
    try std.testing.expectEqual(@as(?std.math.Order, .gt), compareNumber(try store.get(zero_ref), -5e-324));
    try std.testing.expectEqual(@as(?std.math.Order, .eq), compareNumber(try store.get(zero_ref), -0.0));
    try std.testing.expectEqual(@as(?std.math.Order, .lt), compareNumber(try store.get(base), std.math.inf(f64)));
    try std.testing.expectEqual(@as(?std.math.Order, .gt), compareNumber(try store.get(neg_base), -std.math.inf(f64)));
    try std.testing.expectEqual(@as(?std.math.Order, null), compareNumber(try store.get(base), std.math.nan(f64)));

    // Low fuel fails deterministically without corrupting store
    const before_len = store.len;
    var tiny_fuel: usize = 1;
    try std.testing.expectError(error.WorkLimit, apply(&store, .mul, try store.get(base), try store.get(base), &tiny_fuel));
    try std.testing.expectEqual(before_len, store.len);
}

fn testPut(store: *Store, limbs: []const Limb, positive: bool) Error!Ref {
    return store.put(.{ .limbs = limbs, .positive = positive });
}

test "reclaiming a tail moves live values, keeps the head and expires dead handles" {
    var regions: Regions = .{};
    var store: Store = .{ .regions = &regions };
    const nothing = try testPut(&store, &.{0}, true);
    const head = try testPut(&store, &.{ 1, 2 }, true);
    const floor = store.len;
    const dead = try testPut(&store, &.{ 3, 4, 5 }, true);
    const kept = try testPut(&store, &.{ 6, 7 }, false);

    var sweep = try Sweep.begin(&store, floor, false);
    try sweep.keep(kept);
    try sweep.keep(try store.flip(kept));
    sweep.slide();
    const now = sweep.moved(kept);
    try std.testing.expectEqual(now, sweep.moved(now));
    try std.testing.expectEqual(head, sweep.moved(head));
    try std.testing.expectEqual(floor + 2, store.len);
    try std.testing.expectEqual(@as(u16, @intCast(floor)), now.start);
    try std.testing.expectEqualSlices(Limb, &.{ 6, 7 }, (try store.get(now)).limbs);
    try std.testing.expect(!(try store.get(now)).positive);
    try std.testing.expectEqualSlices(Limb, &.{ 1, 2 }, (try store.get(head)).limbs);
    try std.testing.expect((try store.get(nothing)).eqlZero());

    // The next value takes the dead one's place, never its identity.
    const reused = try testPut(&store, &.{ 8, 9, 10 }, true);
    try std.testing.expect(reused.start < dead.start + dead.len and reused.start + reused.len > dead.start);
    try std.testing.expectError(error.StaleBigInt, store.get(dead));
    try std.testing.expectError(error.StaleBigInt, store.get(kept));

    // Nested tails keep distinct epochs until an enclosing reclaim drops them.
    const inner_floor = store.len;
    const inner = try testPut(&store, &.{11}, true);
    var nested = try Sweep.begin(&store, inner_floor, false);
    try nested.keep(inner);
    nested.slide();
    const inner_now = nested.moved(inner);
    try std.testing.expectEqualSlices(Limb, &.{ 8, 9, 10 }, (try store.get(reused)).limbs);
    try std.testing.expectEqual(@as(usize, 2), regions.count);
    var outer = try Sweep.begin(&store, floor, false);
    try outer.keep(inner_now);
    outer.slide();
    try std.testing.expectEqual(@as(usize, 1), regions.count);
    try std.testing.expectError(error.StaleBigInt, store.get(reused));
    try std.testing.expectError(error.StaleBigInt, store.get(inner_now));
    try std.testing.expectEqualSlices(Limb, &.{11}, (try store.get(outer.moved(inner_now))).limbs);
}

test "a refused sweep changes nothing and a commit leaves one epoch" {
    var regions: Regions = .{};
    var store: Store = .{ .regions = &regions };
    const old = try testPut(&store, &.{1}, true);
    var first = try Sweep.begin(&store, 0, false);
    first.slide();
    const live = try testPut(&store, &.{2}, true);
    const nothing = try testPut(&store, &.{0}, true);
    const before = store.epoch;

    var refused = try Sweep.begin(&store, 0, true);
    try refused.keep(live);
    try std.testing.expectError(error.StaleBigInt, refused.keep(old));
    try std.testing.expectEqualSlices(Limb, &.{2}, (try store.get(live)).limbs);
    try std.testing.expectEqual(before, store.epoch);

    var commit = try Sweep.begin(&store, 0, true);
    try commit.keep(live);
    try commit.keep(nothing);
    commit.slide();
    store.regions = null;
    try std.testing.expect(store.epoch > live.epoch);
    try std.testing.expectError(error.StaleBigInt, store.get(live));
    try std.testing.expectError(error.StaleBigInt, store.get(nothing));
    try std.testing.expectEqualSlices(Limb, &.{2}, (try store.get(commit.moved(live))).limbs);
    try std.testing.expect((try store.get(commit.moved(nothing))).eqlZero());

    store.epoch = std.math.maxInt(u64);
    try std.testing.expectError(error.BigIntLimit, Sweep.begin(&store, 0, true));
}

test "transaction-copied BigInt storage has not grown" {
    try std.testing.expectEqual(store_limbs * @sizeOf(Limb) + 24, @sizeOf(Store));
}
