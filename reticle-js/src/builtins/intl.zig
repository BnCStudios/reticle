//! ECMA-402 services with a small, deterministic set of locale data.
//! Each instance keeps its options in an internal slot. A cached bound function
//! keeps the same slot alive when script passes it to map or sort.

const std = @import("std");
const arrays = @import("arrays.zig");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const internal = @import("../value/internal.zig");
const locales = @import("locales.zig");
const string = @import("string.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

pub fn install(vm: *Vm) Error!void {
    const namespace = try vm.heap.newObject(vm.realm.object_proto);
    try install_fn.toStringTag(vm, namespace, "Intl");
    try install_fn.method(vm, namespace, "getCanonicalLocales", 1, native(getCanonicalLocales));
    try install_fn.method(vm, namespace, "supportedValuesOf", 1, native(supportedValuesOf));
    try Service(DateTime, "DateTimeFormat", .date_time_format_proto).installClass(vm, namespace);
    try Service(Number, "NumberFormat", .number_format_proto).installClass(vm, namespace);
    try Service(Collator, "Collator", .collator_proto).installClass(vm, namespace);
    try Service(Plural, "PluralRules", .plural_rules_proto).installClass(vm, namespace);
    try vm.setGlobal("Intl", namespace.asValue());
}

fn Service(comptime T: type, comptime name: []const u8, comptime intrinsic: instances.Intrinsic) type {
    return struct {
        const State = struct {
            locale: []const u8,
            options: T,
            bound: ?*value.JsNativeFn = null,
        };
        const Slot = internal.Slot(State, "Intl." ++ name);

        fn installClass(vm: *Vm, namespace: *value.JsObject) Error!void {
            const proto = try vm.heap.newObject(vm.realm.object_proto);
            @field(vm.realm, @tagName(intrinsic)) = proto;
            const ctor = try install_fn.hiddenConstructor(vm, name, 0, native(construct), null, proto);
            try namespace.defineHidden(vm.heap.alloc(), name, .{ .native_fn = ctor });
            try install_fn.method(vm, try install_fn.statics(vm, ctor), "supportedLocalesOf", 1, native(supportedLocalesOf));
            try install_fn.toStringTag(vm, proto, "Intl." ++ name);
            try install_fn.method(vm, proto, "resolvedOptions", 0, native(resolvedOptions));
            if (T == Plural) {
                try install_fn.method(vm, proto, "select", 1, native(select));
            } else if (T == Collator) {
                try install_fn.getter(vm, proto, "compare", native(bound));
            } else {
                try install_fn.getter(vm, proto, "format", native(bound));
                try install_fn.method(vm, proto, "formatToParts", 1, native(formatToParts));
            }
        }

        fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
            const target = if (T == Plural) try instances.needNewTarget(vm, "Intl." ++ name) else instances.takeNewTarget(vm);
            const proto = try instances.instanceProto(vm, target, intrinsic);
            const requested = try canonicalList(vm, arg(args, 0));
            const options = try optionsObject(vm, arg(args, 1));
            if (T != Collator) try checkMatcher(vm, options);
            const tag = for (requested) |candidate| {
                if (supported(candidate)) break candidate;
            } else "en-US";
            const settings = try T.init(vm, tag, options);
            const locale = try resolvedLocale(vm, tag, &settings);
            return Slot.create(vm, proto, .{ .locale = locale, .options = settings });
        }

        fn resolvedOptions(vm: *Vm, this: Value, _: []const Value) Error!Value {
            const state = try Slot.need(vm, this);
            const obj = try vm.heap.newObject(vm.realm.object_proto);
            try putString(vm, obj, "locale", state.locale);
            try state.options.resolve(vm, obj);
            return obj.asValue();
        }

        fn select(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const state = try Slot.need(vm, this);
            const category = state.options.category(try vm.toNumber(arg(args, 0)));
            return .{ .string = try vm.heap.newString(category) };
        }

        fn bound(vm: *Vm, this: Value, _: []const Value) Error!Value {
            const state = try Slot.need(vm, this);
            if (state.bound == null) state.bound = try vm.heap.newClosure("", call, state, if (T == Collator) 2 else 1);
            return .{ .native_fn = state.bound.? };
        }

        fn call(ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
            const vm = common.vmFromOpaque(ptr);
            const state: *State = @ptrCast(@alignCast(ctx.?));
            if (T == Collator) return try state.options.compare(vm, arg(args, 0), arg(args, 1));
            var out: Output = .{ .vm = vm };
            defer out.text.deinit(vm.backing);
            try state.options.format(vm, arg(args, 0), &out);
            return .{ .string = try vm.heap.newString(out.text.items) };
        }

        fn formatToParts(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const state = try Slot.need(vm, this);
            var out: Output = .{ .vm = vm, .parts = try vm.heap.newArray() };
            try state.options.format(vm, arg(args, 0), &out);
            return .{ .array = out.parts.? };
        }
    };
}

/// A single sequence of fields supplies both format and formatToParts.
const Output = struct {
    vm: *Vm,
    text: std.ArrayList(u8) = .empty,
    parts: ?*value.JsArray = null,

    fn add(self: *Output, kind: []const u8, text: []const u8) Error!void {
        const vm = self.vm;
        if (self.parts) |parts| {
            try vm.chargeElements(common.copy_cost);
            const part = try vm.heap.newObject(vm.realm.object_proto);
            try putString(vm, part, "type", kind);
            try putString(vm, part, "value", text);
            try arrays.append(vm, parts, part.asValue());
        } else {
            try string.appendText(vm, &self.text, text);
        }
    }
};

fn put(vm: *Vm, obj: *value.JsObject, name: []const u8, v: Value) Error!void {
    try obj.set(vm.heap.alloc(), name, v);
}

fn putString(vm: *Vm, obj: *value.JsObject, name: []const u8, text: []const u8) Error!void {
    try put(vm, obj, name, .{ .string = try vm.heap.newString(text) });
}

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn optionsObject(vm: *Vm, input: Value) Error!Value {
    return if (input == .undefined) input else try vm.toObject(input);
}

fn checkMatcher(vm: *Vm, obj: Value) Error!void {
    _ = try option(vm, obj, "localeMatcher", &.{ "lookup", "best fit" }, "best fit");
}

fn get(vm: *Vm, options: Value, name: []const u8) Error!Value {
    return if (options == .undefined) .undefined else try vm.getNamed(options, name);
}

fn option(vm: *Vm, options: Value, name: []const u8, allowed: []const []const u8, fallback: []const u8) Error![]const u8 {
    const v = try get(vm, options, name);
    if (v == .undefined) return fallback;
    const text = (try vm.valueToString(v)).bytes;
    for (allowed) |choice| if (eq(text, choice)) return choice;
    return vm.throwJsError("RangeError", "Invalid Intl option");
}

fn unicodeOption(vm: *Vm, options: Value, name: []const u8) Error![]const u8 {
    const v = try get(vm, options, name);
    if (v == .undefined) return "";
    const text = (try vm.valueToString(v)).bytes;
    try vm.chargeText(text.len);
    var parts = std.mem.splitScalar(u8, text, '-');
    while (parts.next()) |part| {
        if (part.len < 3 or part.len > 8) return vm.throwJsError("RangeError", "Invalid Unicode locale type");
        for (part) |c| if (!std.ascii.isAlphanumeric(c)) return vm.throwJsError("RangeError", "Invalid Unicode locale type");
    }
    return text;
}

fn stringArray(vm: *Vm, strings: []const []const u8) Error!Value {
    const list = try vm.heap.newArray();
    try vm.chargeElements(strings.len * common.copy_cost);
    for (strings) |text| try arrays.append(vm, list, .{ .string = try vm.heap.newString(text) });
    return .{ .array = list };
}

fn supportedValuesOf(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const key = (try vm.valueToString(arg(args, 0))).bytes;
    if (eq(key, "calendar")) return stringArray(vm, &.{"gregory"});
    if (eq(key, "collation")) return stringArray(vm, &.{"phonebk"});
    if (eq(key, "currency")) return stringArray(vm, &.{ "AUD", "CAD", "CHF", "CNY", "EUR", "GBP", "INR", "JPY", "KRW", "KWD", "USD" });
    if (eq(key, "numberingSystem")) return stringArray(vm, &.{"latn"});
    if (eq(key, "timeZone")) return stringArray(vm, &.{"UTC"});
    if (eq(key, "unit")) return stringArray(vm, &.{
        "acre",       "bit",      "byte",    "celsius",     "centimeter", "day",               "degree",     "fahrenheit", "fluid-ounce", "foot",      "gallon",
        "gigabit",    "gigabyte", "gram",    "hectare",     "hour",       "inch",              "kilobit",    "kilobyte",   "kilogram",    "kilometer", "liter",
        "megabit",    "megabyte", "meter",   "microsecond", "mile",       "mile-scandinavian", "milliliter", "millimeter", "millisecond", "minute",    "month",
        "nanosecond", "ounce",    "percent", "petabyte",    "pound",      "second",            "stone",      "terabit",    "terabyte",    "week",      "yard",
        "year",
    });
    return vm.throwJsError("RangeError", "Unknown Intl value key");
}

fn getCanonicalLocales(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return stringArray(vm, try canonicalList(vm, arg(args, 0)));
}

fn supportedLocalesOf(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const tags = try canonicalList(vm, arg(args, 0));
    try checkMatcher(vm, try optionsObject(vm, arg(args, 1)));
    var len: usize = 0;
    for (tags) |tag| {
        if (!supported(tag)) continue;
        tags[len] = tag;
        len += 1;
    }
    return stringArray(vm, tags[0..len]);
}

fn supported(tag: []const u8) bool {
    const lang = std.mem.sliceTo(tag, '-');
    return eq(lang, "en") or eq(lang, "de") or eq(lang, "fr");
}

/// Lookup truncates subtags until it reaches one of our available locales.
fn matchLocale(tag: []const u8) []const u8 {
    for ([_][]const u8{ "en-GB", "en-US", "de-DE", "fr-FR" }) |known| {
        if (std.mem.startsWith(u8, tag, known) and (tag.len == known.len or tag[known.len] == '-')) return known;
    }
    const lang = std.mem.sliceTo(tag, '-');
    return if (eq(lang, "de")) "de" else if (eq(lang, "fr")) "fr" else "en";
}

/// Preserve just those Unicode extension keys used by this service whose
/// requested value survived option resolution. No service has more than three.
fn resolvedLocale(vm: *Vm, tag: []const u8, settings: anytype) Error![]const u8 {
    const base = matchLocale(tag);
    if (std.mem.indexOf(u8, tag, "-u-") == null) return base;
    const Key = struct { []const u8, []const u8 };
    const keys: []const Key = switch (@TypeOf(settings.*)) {
        Number => &.{.{ "nu", "latn" }},
        DateTime => &.{ .{ "ca", "gregory" }, .{ "hc", settings.cycle }, .{ "nu", "latn" } },
        Collator => &.{
            .{ "co", if (settings.phonebook) "phonebk" else "" },
            .{ "kf", settings.case_first },
            .{ "kn", if (settings.numeric) "true" else "false" },
        },
        Plural => return base,
        else => unreachable,
    };
    var parts: [8][]const u8 = undefined;
    parts[0] = base;
    parts[1] = "u";
    var len: usize = 2;
    for (keys) |entry| {
        const key, const actual = entry;
        const requested = extension(tag, key) orelse continue;
        if (!eq(actual, requested)) continue;
        parts[len] = key;
        len += 1;
        if (!eq(requested, "true")) {
            parts[len] = requested;
            len += 1;
        }
    }
    return if (len == 2) base else try std.mem.join(vm.heap.alloc(), "-", parts[0..len]);
}

const Tags = std.ArrayList([]const u8);

/// Canonicalize each element as it is read. In particular, an accessor or
/// toString on a later element still runs after finding a suitable locale.
fn canonicalList(vm: *Vm, input: Value) Error![][]const u8 {
    if (input == .undefined) return &.{};
    const obj = if (input == .string) input else try vm.toObject(input);
    const len = if (input == .string) 1 else try arrays.lengthOf(vm, obj);
    var tags: Tags = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    defer seen.deinit(vm.backing);
    for (0..len) |i| {
        try vm.chargeElements(1);
        const item = if (input == .string) input else try arrays.getIfPresent(vm, obj, i) orelse continue;
        if (item != .string and !item.isObjectLike()) return vm.throwJsError("TypeError", "Expected a locale string or object");
        const text = try vm.valueToString(item);
        _ = try locales.requested(vm, .{ .string = text });
        const tag = try canonicalTag(vm, text.bytes);
        if (!(try seen.getOrPut(vm.backing, tag)).found_existing) try tags.append(vm.heap.alloc(), tag);
    }
    return tags.items;
}

fn tagBefore(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

/// The input has already passed the Unicode locale ID grammar in locales.zig.
fn canonicalTag(vm: *Vm, raw: []const u8) Error![]const u8 {
    const lower = try vm.heap.alloc().alloc(u8, raw.len);
    _ = std.ascii.lowerString(lower, raw);
    var parts = std.mem.splitScalar(u8, lower, '-');
    const lang = parts.next().?;
    const aliases = .{
        .{ "iw", "he" },  .{ "in", "id" },  .{ "ji", "yi" },  .{ "mo", "ro" },  .{ "eng", "en" },
        .{ "deu", "de" }, .{ "ger", "de" }, .{ "fra", "fr" }, .{ "fre", "fr" }, .{ "heb", "he" },
    };
    var words: Tags = .empty;
    defer words.deinit(vm.backing);
    var language = lang;
    inline for (aliases) |alias| if (eq(lang, alias[0])) {
        language = alias[1];
    };
    if (eq(lang, "sh")) language = "sr";
    try words.append(vm.backing, language);
    var part = parts.next();
    if (part != null and part.?.len == 4 and std.ascii.isAlphabetic(part.?[0])) {
        lower[lang.len + 1] = std.ascii.toUpper(part.?[0]);
        try words.append(vm.backing, part.?);
        part = parts.next();
    } else if (eq(lang, "sh")) try words.append(vm.backing, "Latn");
    if (part) |region| {
        if (region.len == 2 or region.len == 3) {
            const pos = region.ptr - lower.ptr;
            _ = std.ascii.upperString(lower[pos..], region);
            try words.append(vm.backing, if (eq(region, "UK")) "GB" else if (eq(region, "BU")) "MM" else region);
            part = parts.next();
        }
    }
    const variants = words.items.len;
    while (part) |word| : (part = parts.next()) {
        if (word.len == 1) break;
        try words.append(vm.backing, word);
    }
    std.mem.sortUnstable([]const u8, words.items[variants..], {}, tagBefore);
    const extensions = words.items.len;
    while (part) |single| {
        const start = single.ptr - lower.ptr;
        if (single[0] == 'x') break;
        part = parts.next();
        while (part != null and part.?.len != 1) part = parts.next();
        const end = if (part) |next| next.ptr - lower.ptr - 1 else lower.len;
        const ext = lower[start..end];
        try words.append(vm.backing, if (single[0] == 'u') try canonicalUnicode(vm, ext) else ext);
    }
    std.mem.sortUnstable([]const u8, words.items[extensions..], {}, tagBefore);
    if (part) |private| try words.append(vm.backing, lower[private.ptr - lower.ptr ..]);
    return try std.mem.join(vm.heap.alloc(), "-", words.items);
}

fn keyBefore(_: void, a: []const u8, b: []const u8) bool {
    return tagBefore({}, a[0..2], b[0..2]);
}

/// Sort attributes and keywords independently. The first spelling of a
/// duplicated key wins, and a boolean true is written as the key alone.
fn canonicalUnicode(vm: *Vm, ext: []const u8) Error![]const u8 {
    var words: Tags = .empty;
    defer words.deinit(vm.backing);
    try words.append(vm.backing, "u");
    var parts = std.mem.splitScalar(u8, ext[2..], '-');
    var part = parts.next();
    while (part) |attr| : (part = parts.next()) {
        if (attr.len == 2) break;
        try words.append(vm.backing, attr);
    }
    std.mem.sortUnstable([]const u8, words.items[1..], {}, tagBefore);
    const keys = words.items.len;
    while (part) |key| {
        part = parts.next();
        while (part != null and part.?.len != 2) part = parts.next();
        const end = if (part) |next| next.ptr - ext.ptr - 1 else ext.len;
        const keyword = ext[key.ptr - ext.ptr .. end];
        const canonical = if (eq(keyword[2..], "-true")) key else if (eq(keyword, "ca-islamicc")) "ca-islamic-civil" else keyword;
        try words.append(vm.backing, canonical);
    }
    std.mem.sort([]const u8, words.items[keys..], {}, keyBefore);
    var len: usize = 1;
    for (words.items[1..], 1..) |word, i| {
        if (i < keys and eq(word, words.items[len - 1])) continue;
        if (i > keys and eq(word[0..2], words.items[len - 1][0..2])) continue;
        words.items[len] = word;
        len += 1;
    }
    return try std.mem.join(vm.heap.alloc(), "-", words.items[0..len]);
}

fn extension(locale: []const u8, key: []const u8) ?[]const u8 {
    var parts = std.mem.splitScalar(u8, locale, '-');
    var unicode = false;
    while (parts.next()) |word| {
        if (word.len == 1) {
            if (word[0] == 'x') return null;
            unicode = word[0] == 'u';
        } else if (unicode and eq(word, key)) {
            const first = parts.next() orelse return "true";
            if (first.len < 3) return "true";
            var end = first.ptr - locale.ptr + first.len;
            while (parts.next()) |more| {
                if (more.len < 3) break;
                end += 1 + more.len;
            }
            return locale[first.ptr - locale.ptr .. end];
        }
    }
    return null;
}

/// The fraction digit options and the rounded decimal they describe are shared
/// with PluralRules. A visible trailing zero can affect the plural category.
const Digits = struct {
    min_integer: u8,
    min_fraction: u8,
    max_fraction: u8,

    fn count(vm: *Vm, v: Value, min: u8, max: u8) Error!u8 {
        const n = try vm.toNumber(v);
        if (!(n >= @as(f64, @floatFromInt(min)) and n <= @as(f64, @floatFromInt(max))))
            return vm.throwJsError("RangeError", "Invalid digit count");
        return @intFromFloat(n);
    }

    fn init(vm: *Vm, options: Value, default_min: u8, default_max: u8) Error!Digits {
        const integer = try get(vm, options, "minimumIntegerDigits");
        const min_integer = if (integer == .undefined) 1 else try count(vm, integer, 1, 21);
        const min = try get(vm, options, "minimumFractionDigits");
        const max = try get(vm, options, "maximumFractionDigits");
        const lo = if (min == .undefined) default_min else try count(vm, min, 0, 100);
        const hi = if (max == .undefined) @max(lo, default_max) else try count(vm, max, 0, 100);
        if (min != .undefined and lo > hi) return vm.throwJsError("RangeError", "Inconsistent fraction digits");
        return .{ .min_integer = min_integer, .min_fraction = @min(lo, hi), .max_fraction = hi };
    }

    fn resolve(self: Digits, vm: *Vm, obj: *value.JsObject) Error!void {
        try put(vm, obj, "minimumIntegerDigits", common.number(self.min_integer));
        try put(vm, obj, "minimumFractionDigits", common.number(self.min_fraction));
        try put(vm, obj, "maximumFractionDigits", common.number(self.max_fraction));
        try put(vm, obj, "roundingIncrement", common.number(1));
        try putString(vm, obj, "roundingMode", "halfExpand");
        try putString(vm, obj, "roundingPriority", "auto");
        try putString(vm, obj, "trailingZeroDisplay", "auto");
    }

    const Decimal = struct { integer: []const u8, fraction: []const u8 };

    /// Round the shortest decimal spelling, as in Number::toString. Moving
    /// the point for percent here avoids a second rounding or overflow.
    /// At most 309 whole digits, two for percent, 100 places and one carry.
    fn round(self: Digits, n: f64, percent: bool, buf: *[412]u8) Decimal {
        var scratch: [40]u8 = undefined;
        const text = std.fmt.bufPrint(&scratch, "{e}", .{@abs(n)}) catch unreachable;
        const e = std.mem.indexOfScalar(u8, text, 'e').?;
        const exp = std.fmt.parseInt(isize, text[e + 1 ..], 10) catch unreachable;
        return self.roundDecimal(text[0..e], exp + @as(isize, if (percent) 3 else 1), buf);
    }

    /// The decimal point falls after `point` digits of the unsigned significand.
    fn roundDecimal(self: Digits, text: []const u8, point: isize, buf: []u8) Decimal {
        const whole: isize = @max(@as(isize, self.min_integer), point);
        const split: usize = @intCast(1 + whole);
        var end = split + self.max_fraction;
        @memset(buf[0..end], '0');
        var pos: usize = @intCast(1 + whole - point);
        for (text) |c| {
            if (c == '.') continue;
            if (pos >= end) {
                if (pos == end and c >= '5') {
                    while (buf[pos - 1] == '9') {
                        pos -= 1;
                        buf[pos] = '0';
                    }
                    buf[pos - 1] += 1;
                }
                break;
            }
            buf[pos] = c;
            pos += 1;
        }
        while (end > split + self.min_fraction and buf[end - 1] == '0') end -= 1;
        var start: usize = 0;
        while (split - start > self.min_integer and buf[start] == '0') start += 1;
        return .{ .integer = buf[start..split], .fraction = buf[split..end] };
    }
};

const Plural = struct {
    language: []const u8,
    ordinal: bool,
    digits: Digits,

    fn init(vm: *Vm, locale: []const u8, options: Value) Error!Plural {
        const kind = try option(vm, options, "type", &.{ "cardinal", "ordinal" }, "cardinal");
        return .{
            .language = std.mem.sliceTo(matchLocale(locale), '-'),
            .ordinal = eq(kind, "ordinal"),
            .digits = try Digits.init(vm, options, 0, 3),
        };
    }

    fn resolve(self: *const Plural, vm: *Vm, obj: *value.JsObject) Error!void {
        try putString(vm, obj, "type", if (self.ordinal) "ordinal" else "cardinal");
        try self.digits.resolve(vm, obj);
        const categories: []const []const u8 = if (self.ordinal and eq(self.language, "en"))
            &.{ "few", "one", "two", "other" }
        else if (self.ordinal and eq(self.language, "de"))
            &.{"other"}
        else if (!self.ordinal and eq(self.language, "fr"))
            &.{ "many", "one", "other" }
        else
            &.{ "one", "other" };
        try put(vm, obj, "pluralCategories", try stringArray(vm, categories));
    }

    fn category(self: *const Plural, n: f64) []const u8 {
        if (!std.math.isFinite(n)) return "other";
        var buf: [412]u8 = undefined;
        const rounded = self.digits.round(n, false, &buf);
        const whole = std.mem.trimStart(u8, rounded.integer, "0");
        if (!self.ordinal) {
            if (eq(self.language, "fr")) {
                if (whole.len == 0 or eq(whole, "1")) return "one";
                if (rounded.fraction.len == 0 and std.mem.endsWith(u8, whole, "000000")) return "many";
            } else if (eq(whole, "1") and rounded.fraction.len == 0) return "one";
            return "other";
        }
        if (whole.len == 0 or std.mem.trimStart(u8, rounded.fraction, "0").len != 0) return "other";
        if (eq(self.language, "fr")) return if (eq(whole, "1")) "one" else "other";
        if (eq(self.language, "de") or (whole.len > 1 and whole[whole.len - 2] == '1')) return "other";
        return switch (whole[whole.len - 1]) {
            '1' => "one",
            '2' => "two",
            '3' => "few",
            else => "other",
        };
    }
};

const Number = struct {
    style: []const u8,
    code: [3]u8,
    display: []const u8,
    currency_sign: []const u8,
    digits: Digits,
    grouping: []const u8,
    sign: []const u8,
    locale: []const u8,

    fn init(vm: *Vm, locale: []const u8, options: Value) Error!Number {
        _ = try unicodeOption(vm, options, "numberingSystem");
        const style = try option(vm, options, "style", &.{ "decimal", "currency", "percent" }, "decimal");
        const currency = try get(vm, options, "currency");
        var code: [3]u8 = @splat(0);
        if (currency != .undefined) {
            const s = (try vm.valueToString(currency)).bytes;
            if (s.len != 3) return vm.throwJsError("RangeError", "Invalid currency code");
            for (s, &code) |c, *dest| {
                if (!std.ascii.isAlphabetic(c)) return vm.throwJsError("RangeError", "Invalid currency code");
                dest.* = std.ascii.toUpper(c);
            }
        } else if (eq(style, "currency")) return vm.throwJsError("TypeError", "Missing currency code");
        const display = try option(vm, options, "currencyDisplay", &.{ "code", "symbol", "narrowSymbol", "name" }, "symbol");
        const currency_sign = try option(vm, options, "currencySign", &.{ "standard", "accounting" }, "standard");
        const places = if (eq(style, "currency")) minorUnits(&code) else 0;
        const digits = try Digits.init(vm, options, places, if (eq(style, "decimal")) 3 else places);
        const grouping = try useGrouping(vm, options);
        const sign = try option(vm, options, "signDisplay", &.{ "auto", "always", "never", "exceptZero", "negative" }, "auto");
        return .{
            .style = style,
            .code = code,
            .display = display,
            .currency_sign = currency_sign,
            .digits = digits,
            .grouping = grouping,
            .sign = sign,
            .locale = matchLocale(locale),
        };
    }

    fn useGrouping(vm: *Vm, options: Value) Error![]const u8 {
        const v = try get(vm, options, "useGrouping");
        if (v == .undefined) return "auto";
        if (!v.isTruthy()) return "";
        if (v == .bool_val) return "always";
        const s = (try vm.valueToString(v)).bytes;
        if (eq(s, "true") or eq(s, "false")) return "auto";
        if (eq(s, "auto") or eq(s, "always") or eq(s, "min2")) return s;
        return vm.throwJsError("RangeError", "Invalid useGrouping");
    }

    fn minorUnits(code: []const u8) u8 {
        for ([_][]const u8{ "BIF", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW", "PYG", "RWF", "UGX", "VND", "VUV", "XAF", "XOF", "XPF" }) |s| if (eq(code, s)) return 0;
        for ([_][]const u8{ "BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND" }) |s| if (eq(code, s)) return 3;
        if (eq(code, "CLF") or eq(code, "UYW")) return 4;
        return 2;
    }

    fn resolve(self: *const Number, vm: *Vm, obj: *value.JsObject) Error!void {
        try putString(vm, obj, "numberingSystem", "latn");
        try putString(vm, obj, "style", self.style);
        if (eq(self.style, "currency")) {
            try putString(vm, obj, "currency", &self.code);
            try putString(vm, obj, "currencyDisplay", self.display);
            try putString(vm, obj, "currencySign", self.currency_sign);
        }
        try self.digits.resolve(vm, obj);
        if (self.grouping.len == 0) {
            try put(vm, obj, "useGrouping", .{ .bool_val = false });
        } else try putString(vm, obj, "useGrouping", self.grouping);
        try putString(vm, obj, "notation", "standard");
        try putString(vm, obj, "signDisplay", self.sign);
    }

    fn currencyText(self: *const Number, fr: bool, singular: bool) []const u8 {
        const code = &self.code;
        if (eq(self.display, "code")) return code;
        if (eq(self.display, "name")) {
            if (eq(code, "USD")) return if (singular) "US dollar" else "US dollars";
            if (eq(code, "EUR")) return if (singular) "euro" else "euros";
            if (eq(code, "GBP")) return if (singular) "British pound" else "British pounds";
            if (eq(code, "JPY")) return "Japanese yen";
            return code;
        }
        const narrow = eq(self.display, "narrowSymbol");
        if (eq(code, "USD")) {
            if (fr and !narrow) return "$US";
            if (eq(self.locale, "en-GB") and !narrow) return "US$";
            return "$";
        }
        if (eq(code, "EUR")) return "\u{20ac}";
        if (eq(code, "GBP")) return "\u{a3}";
        if (eq(code, "JPY")) return "\u{a5}";
        if (eq(code, "INR")) return "\u{20b9}";
        if (eq(code, "KRW")) return "\u{20a9}";
        if (eq(code, "CNY")) return if (narrow) "\u{a5}" else "CN\u{a5}";
        if (eq(code, "AUD")) return if (narrow) "$" else "A$";
        if (eq(code, "CAD")) return if (narrow) "$" else "CA$";
        return code;
    }

    fn format(self: *const Number, vm: *Vm, input: Value, out: *Output) Error!void {
        const prim = try vm.toPrimitive(input, .number);
        const percent = eq(self.style, "percent");
        // Preserve decimal digits above Number.MAX_SAFE_INTEGER and round
        // decimal strings directly, without an intermediate binary float.
        if (prim == .bigint or prim == .string) {
            const bytes = (try vm.valueToString(prim)).bytes;
            try vm.chargeText(bytes.len);
            const s = @import("../bigint.zig").trimWhitespace(bytes);
            const digits = if (s.len != 0 and (s[0] == '-' or s[0] == '+')) s[1..] else s;
            var dot: ?usize = null;
            const decimal_string = for (digits, 0..) |c, i| {
                if (c == '.' and dot == null) {
                    dot = i;
                } else if (!std.ascii.isDigit(c)) break false;
            } else digits.len > @as(usize, @intFromBool(dot != null));
            if (decimal_string) {
                const point = (dot orelse digits.len) + @as(usize, if (percent) 2 else 0);
                const len = @max(self.digits.min_integer, point) + 1 + self.digits.max_fraction;
                try vm.chargeElements(digits.len);
                const buf = try vm.backing.alloc(u8, len);
                defer vm.backing.free(buf);
                return self.emit(out, s[0] == '-', self.digits.roundDecimal(digits, @intCast(point), buf), false);
            }
        }
        const n = try vm.toNumber(prim);
        var buf: [412]u8 = undefined;
        const decimal = if (std.math.isFinite(n)) self.digits.round(n, percent, &buf) else null;
        const nan = std.math.isNan(n);
        return self.emit(out, !nan and std.math.signbit(n), decimal, nan);
    }

    fn emit(self: *const Number, out: *Output, negative: bool, decimal: ?Digits.Decimal, nan: bool) Error!void {
        const de = eq(std.mem.sliceTo(self.locale, '-'), "de");
        const fr = eq(std.mem.sliceTo(self.locale, '-'), "fr");
        const currency = eq(self.style, "currency");
        const zero = if (decimal) |d| std.mem.trimStart(u8, d.integer, "0").len == 0 and std.mem.trimStart(u8, d.fraction, "0").len == 0 else false;
        const minus = negative and !eq(self.sign, "never") and (!zero or eq(self.sign, "auto") or eq(self.sign, "always"));
        const accounting = minus and currency and eq(self.currency_sign, "accounting") and !de and !eq(self.display, "name");
        if (accounting) {
            try out.add("literal", "(");
        } else if (minus) {
            try out.add("minusSign", "-");
        } else if (eq(self.sign, "always") or (eq(self.sign, "exceptZero") and !zero and !nan)) {
            try out.add("plusSign", "+");
        }

        const singular = if (decimal) |d| eq(std.mem.trimStart(u8, d.integer, "0"), "1") and d.fraction.len == 0 else false;
        const symbol = self.currencyText(fr, singular);
        const by_name = eq(self.display, "name");
        if (currency and !de and !fr and !by_name) {
            try out.add("currency", symbol);
            if (eq(symbol, &self.code)) try out.add("literal", "\u{a0}");
        }
        if (decimal) |d| {
            var rest = d.integer;
            if (self.grouping.len != 0 and (!eq(self.grouping, "min2") or rest.len >= 5)) {
                while (rest.len > 3) {
                    const size = (rest.len - 1) % 3 + 1;
                    try out.add("integer", rest[0..size]);
                    try out.add("group", if (de) "." else if (fr) "\u{202f}" else ",");
                    rest = rest[size..];
                }
            }
            try out.add("integer", rest);
            if (d.fraction.len != 0) {
                try out.add("decimal", if (de or fr) "," else ".");
                try out.add("fraction", d.fraction);
            }
        } else if (nan) {
            try out.add("nan", "NaN");
        } else try out.add("infinity", "\u{221e}");

        if (currency and (de or fr or by_name)) {
            try out.add("literal", if (by_name) " " else "\u{a0}");
            try out.add("currency", symbol);
        } else if (eq(self.style, "percent")) {
            if (de or fr) try out.add("literal", "\u{a0}");
            try out.add("percentSign", "%");
        }
        if (accounting) try out.add("literal", ")");
    }
};

const Collator = struct {
    const unicode = @import("../unicode.zig");
    const Chars = std.ArrayListUnmanaged(unicode.Char);
    const Order = std.math.Order;

    usage: []const u8,
    phonebook: bool,
    numeric: bool,
    case_first: []const u8,
    sensitivity: []const u8,
    ignore_punctuation: bool,

    fn init(vm: *Vm, locale: []const u8, options: Value) Error!Collator {
        const usage = try option(vm, options, "usage", &.{ "sort", "search" }, "sort");
        try checkMatcher(vm, options);
        const collation = try unicodeOption(vm, options, "collation");
        const requested = if (collation.len != 0) collation else extension(locale, "co") orelse "";
        const numeric = try get(vm, options, "numeric");
        const kf = extension(locale, "kf") orelse "";
        const default_case: []const u8 = if (eq(kf, "upper")) "upper" else if (eq(kf, "lower")) "lower" else "false";
        return .{
            .usage = usage,
            .phonebook = eq(usage, "sort") and eq(std.mem.sliceTo(locale, '-'), "de") and std.ascii.eqlIgnoreCase(requested, "phonebk"),
            .numeric = if (numeric == .undefined) eq(extension(locale, "kn") orelse "", "true") else numeric.isTruthy(),
            .case_first = try option(vm, options, "caseFirst", &.{ "upper", "lower", "false" }, default_case),
            .sensitivity = try option(vm, options, "sensitivity", &.{ "base", "accent", "case", "variant" }, "variant"),
            .ignore_punctuation = (try get(vm, options, "ignorePunctuation")).isTruthy(),
        };
    }

    fn resolve(self: *const Collator, vm: *Vm, obj: *value.JsObject) Error!void {
        try putString(vm, obj, "usage", self.usage);
        try putString(vm, obj, "sensitivity", self.sensitivity);
        try put(vm, obj, "ignorePunctuation", .{ .bool_val = self.ignore_punctuation });
        try putString(vm, obj, "collation", if (self.phonebook) "phonebk" else "default");
        try put(vm, obj, "numeric", .{ .bool_val = self.numeric });
        try putString(vm, obj, "caseFirst", self.case_first);
    }

    fn compare(self: *const Collator, vm: *Vm, a: Value, b: Value) Error!Value {
        const left = try vm.valueToString(a);
        const right = try vm.valueToString(b);
        if (left == right) return .{ .number = 0 };
        var x = try self.letters(vm, left);
        defer x.deinit(vm.backing);
        var y = try self.letters(vm, right);
        defer y.deinit(vm.backing);
        return .{ .number = switch (self.compareLetters(x.items, y.items)) {
            .lt => -1,
            .eq => 0,
            .gt => 1,
        } };
    }

    // Retain the mark after an expansion, so a tie on base letters can still
    // distinguish a German umlaut from the two letters of its phonebook spelling.
    fn letters(self: *const Collator, vm: *Vm, s: *value.JsString) Error!Chars {
        try vm.chargeElements(12 * s.len);
        var chars: Chars = .empty;
        errdefer chars.deinit(vm.backing);
        try chars.ensureTotalCapacity(vm.backing, s.len);
        var i: usize = 0;
        while (i < s.bytes.len) {
            const step = value.string.decode(s.bytes[i..]);
            const cp = step.cp.?;
            i += step.len;
            if (self.ignore_punctuation and (unicode.Category("P").has(cp) or unicode.Category("Z").has(cp))) continue;
            const start = chars.items.len;
            if (cp == 0xdf or cp == 0x1e9e) {
                const letter: unicode.Char = .{ .cp = if (cp == 0xdf) 's' else 'S', .class = 0 };
                try chars.appendSlice(vm.backing, &.{ letter, letter, .{ .cp = 0xdf, .class = 1 } });
            } else {
                try unicode.decompose(vm.backing, &chars, cp, true);
            }
            if (chars.items.len > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
            if (chars.items.len - start > 2) try vm.chargeElements(chars.items.len - start);
        }
        unicode.reorder(chars.items);
        if (self.phonebook) try expandUmlauts(vm, &chars);
        return chars;
    }

    /// Apply the tailoring after normalization so that composed letters and
    /// combining sequences with more than one mark have identical weights.
    fn expandUmlauts(vm: *Vm, chars: *Chars) Error!void {
        var expanded: Chars = .empty;
        errdefer expanded.deinit(vm.backing);
        var start: usize = 0;
        for (chars.items, 0..) |c, i| {
            if (i == 0 or c.cp != 0x308) continue;
            const cp = chars.items[i - 1].cp;
            switch (cp) {
                'a', 'o', 'u', 'A', 'O', 'U' => {},
                else => continue,
            }
            if (expanded.items.len + chars.items.len - start >= vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
            try expanded.appendSlice(vm.backing, chars.items[start..i]);
            try expanded.append(vm.backing, .{ .cp = if (cp <= 'Z') 'E' else 'e', .class = 0 });
            start = i;
        }
        if (start == 0) return;
        try expanded.appendSlice(vm.backing, chars.items[start..]);
        chars.deinit(vm.backing);
        chars.* = expanded;
    }

    // Use the same primary order for ASCII as String.prototype.localeCompare.
    const ranks = blk: {
        const symbols = "\t\n\x0b\x0c\r _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$0123456789";
        var table: [128]u8 = @splat(0);
        for (symbols, 1..) |c, rank| table[c] = rank;
        for ('a'..'z' + 1, symbols.len + 1..) |c, rank| table[c] = rank;
        break :blk table;
    };

    fn primary(cp: u21) u32 {
        const lower = unicode.mapped(cp, .lower);
        return if (lower < 128) ranks[lower] else @as(u32, lower) + 128;
    }

    fn digit(c: unicode.Char) bool {
        return c.cp >= '0' and c.cp <= '9';
    }

    // A decimal run can be arbitrarily long. Compare significant digits without
    // a conversion to a machine number.
    fn digits(chars: *[]const unicode.Char) []const unicode.Char {
        const all = chars.*;
        var end: usize = 0;
        while (end < all.len and digit(all[end])) end += 1;
        var start: usize = 0;
        while (start < end and all[start].cp == '0') start += 1;
        chars.* = all[end..];
        return all[start..end];
    }

    fn compareLetters(self: *const Collator, left: []const unicode.Char, right: []const unicode.Char) Order {
        var a = left;
        var b = right;
        var marks: Order = .eq;
        var casing: Order = .eq;
        while (a.len > 0 or b.len > 0) {
            const ax = a.len > 0 and a[0].class != 0;
            const bx = b.len > 0 and b[0].class != 0;
            if (ax or bx) {
                if (marks == .eq) marks = std.math.order(if (ax) a[0].cp else 0, if (bx) b[0].cp else 0);
                if (ax) a = a[1..];
                if (bx) b = b[1..];
                continue;
            }
            if (a.len == 0 or b.len == 0) return std.math.order(a.len, b.len);
            if (self.numeric and digit(a[0]) and digit(b[0])) {
                const x = digits(&a);
                const y = digits(&b);
                if (x.len != y.len) return std.math.order(x.len, y.len);
                for (x, y) |p, q| if (p.cp != q.cp) return std.math.order(p.cp, q.cp);
                continue;
            }
            const x = a[0].cp;
            const y = b[0].cp;
            const order = std.math.order(primary(x), primary(y));
            if (order != .eq) return order;
            if (casing == .eq) casing = std.math.order(@intFromBool(unicode.mapped(x, .lower) != x), @intFromBool(unicode.mapped(y, .lower) != y));
            a = a[1..];
            b = b[1..];
        }
        if (marks != .eq and (eq(self.sensitivity, "accent") or eq(self.sensitivity, "variant"))) return marks;
        if (eq(self.sensitivity, "base") or eq(self.sensitivity, "accent")) return .eq;
        return if (eq(self.case_first, "upper")) casing.invert() else casing;
    }
};

/// Gregorian dates on the same clock and fixed-offset zones as Date and Temporal.
const DateTime = struct {
    const time_value = @import("../dates/time_value.zig");
    const Region = enum { us, gb, de, fr };
    const Field = enum { weekday, era, year, month, day, dayPeriod, hour, minute, second, fractionalSecondDigits, timeZoneName };
    const Width = enum { omit, numeric, @"2-digit", narrow, short, long, shortOffset, longOffset, shortGeneric, longGeneric };
    const styles: []const []const u8 = &.{ "full", "long", "medium", "short" };

    region: Region,
    offset: i16,
    utc: bool,
    cycle: []const u8,
    fields: std.EnumArray(Field, Width) = .initFill(.omit),
    fractions: u8 = 0,
    date_style: []const u8 = "",
    time_style: []const u8 = "",

    fn init(vm: *Vm, locale: []const u8, options: Value) Error!DateTime {
        _ = try unicodeOption(vm, options, "calendar");
        _ = try unicodeOption(vm, options, "numberingSystem");
        const language = std.mem.sliceTo(locale, '-');
        const region: Region = if (eq(language, "de")) .de else if (eq(language, "fr")) .fr else if (eq(matchLocale(locale), "en-GB")) .gb else .us;
        const hour12 = try get(vm, options, "hour12");
        const allowed_cycles: []const []const u8 = &.{ "h11", "h12", "h23", "h24" };
        const hc = extension(locale, "hc") orelse "";
        const default_cycle: []const u8 = for (allowed_cycles) |choice| {
            if (eq(choice, hc)) break choice;
        } else if (region == .us) "h12" else "h23";
        const cycle = try option(vm, options, "hourCycle", allowed_cycles, default_cycle);
        var self: DateTime = .{
            .region = region,
            .cycle = if (hour12 == .undefined) cycle else if (hour12.isTruthy()) "h12" else "h23",
            .offset = vm.limits.time_zone.offset_minutes,
            .utc = vm.limits.time_zone.offset_minutes == 0,
        };
        const zone = try get(vm, options, "timeZone");
        if (zone != .undefined) {
            const name = (try vm.valueToString(zone)).bytes;
            try vm.chargeText(name.len);
            self.utc = for ([_][]const u8{ "UTC", "GMT", "Etc/UTC", "Etc/GMT" }) |alias| {
                if (std.ascii.eqlIgnoreCase(name, alias)) break true;
            } else false;
            self.offset = if (self.utc) 0 else @import("../dates/iso_text.zig").parseOffsetMinutes(name) orelse
                return vm.throwJsError("RangeError", "Unknown time zone");
        }

        // Read each property once, in the order observable by getters.
        for (std.enums.values(Field)) |field| {
            const allowed: []const []const u8 = switch (field) {
                .weekday, .era, .dayPeriod => &.{ "narrow", "short", "long" },
                .month => &.{ "numeric", "2-digit", "narrow", "short", "long" },
                .timeZoneName => &.{ "short", "long", "shortOffset", "longOffset", "shortGeneric", "longGeneric" },
                .fractionalSecondDigits => {
                    const count = try get(vm, options, "fractionalSecondDigits");
                    if (count != .undefined) self.fractions = try Digits.count(vm, count, 1, 3);
                    continue;
                },
                else => &.{ "numeric", "2-digit" },
            };
            const width = try option(vm, options, @tagName(field), allowed, "");
            self.fields.set(field, std.meta.stringToEnum(Width, width) orelse .omit);
        }
        _ = try option(vm, options, "formatMatcher", &.{ "basic", "best fit" }, "best fit");
        self.date_style = try option(vm, options, "dateStyle", styles, "");
        self.time_style = try option(vm, options, "timeStyle", styles, "");
        if (self.date_style.len != 0 or self.time_style.len != 0) {
            if (self.hasDate() or self.hasTime() or self.has(.era) or self.has(.timeZoneName))
                return vm.throwJsError("TypeError", "Cannot combine date or time styles with individual components");
            if (self.date_style.len != 0) {
                const short = eq(self.date_style, "short");
                if (eq(self.date_style, "full")) self.fields.set(.weekday, .long);
                self.fields.set(.year, if (short and (region == .us or region == .de)) .@"2-digit" else .numeric);
                self.fields.set(.month, if (short) .numeric else if (eq(self.date_style, "medium")) .short else .long);
                self.fields.set(.day, .numeric);
            }
            if (self.time_style.len != 0) {
                self.fields.set(.hour, .numeric);
                self.fields.set(.minute, .@"2-digit");
                if (!eq(self.time_style, "short")) self.fields.set(.second, .@"2-digit");
                if (eq(self.time_style, "long")) self.fields.set(.timeZoneName, .short);
                if (eq(self.time_style, "full")) self.fields.set(.timeZoneName, .long);
            }
        } else if (!self.hasDate() and !self.hasTime()) {
            self.fields.set(.year, .numeric);
            self.fields.set(.month, .numeric);
            self.fields.set(.day, .numeric);
        }
        if ((region == .gb or region == .fr) and self.fields.get(.month) == .numeric and self.has(.day)) {
            self.fields.set(.month, .@"2-digit");
            self.fields.set(.day, .@"2-digit");
        }
        if (self.has(.hour) and !self.twelve()) self.fields.set(.hour, .@"2-digit");
        if (self.has(.hour) and self.has(.minute)) self.fields.set(.minute, .@"2-digit");
        if (self.has(.minute) and self.has(.second)) self.fields.set(.second, .@"2-digit");
        return self;
    }

    fn has(self: *const DateTime, field: Field) bool {
        return self.fields.get(field) != .omit;
    }

    fn hasDate(self: *const DateTime) bool {
        return self.has(.weekday) or self.has(.year) or self.has(.month) or self.has(.day);
    }

    fn hasTime(self: *const DateTime) bool {
        return self.has(.hour) or self.has(.minute) or self.has(.second) or self.has(.dayPeriod) or self.fractions != 0;
    }

    fn twelve(self: *const DateTime) bool {
        return eq(self.cycle, "h11") or eq(self.cycle, "h12");
    }

    fn offsetText(self: *const DateTime, buf: []u8) []const u8 {
        const minutes = @abs(self.offset);
        return std.fmt.bufPrint(buf, "{c}{d:0>2}:{d:0>2}", .{ @as(u8, if (self.offset < 0) '-' else '+'), minutes / 60, minutes % 60 }) catch unreachable;
    }

    fn resolve(self: *const DateTime, vm: *Vm, obj: *value.JsObject) Error!void {
        try putString(vm, obj, "calendar", "gregory");
        try putString(vm, obj, "numberingSystem", "latn");
        var buf: [8]u8 = undefined;
        try putString(vm, obj, "timeZone", if (self.utc) "UTC" else self.offsetText(&buf));
        if (self.has(.hour)) {
            try putString(vm, obj, "hourCycle", self.cycle);
            try put(vm, obj, "hour12", .{ .bool_val = self.twelve() });
        }
        if (self.date_style.len != 0 or self.time_style.len != 0) {
            if (self.date_style.len != 0) try putString(vm, obj, "dateStyle", self.date_style);
            if (self.time_style.len != 0) try putString(vm, obj, "timeStyle", self.time_style);
            return;
        }
        for (std.enums.values(Field)) |field| {
            if (self.has(field)) try putString(vm, obj, @tagName(field), @tagName(self.fields.get(field)));
            if (field == .fractionalSecondDigits and self.fractions != 0) try put(vm, obj, "fractionalSecondDigits", common.number(self.fractions));
        }
    }

    const Names = struct {
        months: [12][]const u8,
        short_months: [12][]const u8,
        weekdays: [7][]const u8,
        short_days: [7][]const u8,
    };

    const english: Names = .{
        .months = .{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" },
        .short_months = .{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" },
        .weekdays = .{ "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" },
        .short_days = .{ "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" },
    };
    const german: Names = .{
        .months = .{ "Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember" },
        .short_months = .{ "Jan.", "Feb.", "März", "Apr.", "Mai", "Juni", "Juli", "Aug.", "Sept.", "Okt.", "Nov.", "Dez." },
        .weekdays = .{ "Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag" },
        .short_days = .{ "So.", "Mo.", "Di.", "Mi.", "Do.", "Fr.", "Sa." },
    };
    const french: Names = .{
        .months = .{ "janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre" },
        .short_months = .{ "janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.", "nov.", "déc." },
        .weekdays = .{ "dimanche", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi" },
        .short_days = .{ "dim.", "lun.", "mar.", "mer.", "jeu.", "ven.", "sam." },
    };

    fn digits(self: *const DateTime, out: *Output, field: Field, n: u32) Error!void {
        var buf: [10]u8 = undefined;
        const text = if (self.fields.get(field) == .@"2-digit")
            std.fmt.bufPrint(&buf, "{d:0>2}", .{n % 100}) catch unreachable
        else
            std.fmt.bufPrint(&buf, "{d}", .{n}) catch unreachable;
        try out.add(@tagName(field), text);
    }

    fn formatDate(self: *const DateTime, out: *Output, f: time_value.Fields) Error!void {
        const names: *const Names = switch (self.region) {
            .us, .gb => &english,
            .de => &german,
            .fr => &french,
        };
        const us = self.region == .us;
        const month = self.fields.get(.month);
        const named = month == .long or month == .short or month == .narrow;
        const sequence = if (us) [_]Field{ .weekday, .month, .day, .year, .era } else [_]Field{ .weekday, .day, .month, .year, .era };
        var previous: ?Field = null;
        for (sequence) |field| {
            if (!self.has(field)) continue;
            if (previous) |prev| {
                const sep: []const u8 = if (prev == .weekday)
                    (if (self.region == .fr) " " else ", ")
                else if (field == .era)
                    " "
                else if (!named)
                    (if (self.region == .de) "." else "/")
                else if (prev == .day and us)
                    ", "
                else if (prev == .day and self.region == .de)
                    ". "
                else
                    " ";
                try out.add("literal", sep);
            }
            switch (field) {
                .weekday, .month => {
                    if (field == .month and !named) {
                        try self.digits(out, .month, f.date.month);
                    } else {
                        const width = self.fields.get(field);
                        const full = if (field == .month) names.months[f.date.month - 1] else names.weekdays[f.weekday];
                        const short = if (field == .month) names.short_months[f.date.month - 1] else names.short_days[f.weekday];
                        const initial = [_]u8{std.ascii.toUpper(full[0])};
                        try out.add(@tagName(field), if (width == .narrow) &initial else if (width == .short) short else full);
                    }
                },
                .day => try self.digits(out, .day, f.date.day),
                .year => try self.digits(out, .year, @abs(if (f.date.year > 0) f.date.year else 1 - f.date.year)),
                .era => try out.add("era", if (f.date.year > 0) "AD" else "BC"),
                else => unreachable,
            }
            previous = field;
        }
    }

    fn formatTime(self: *const DateTime, out: *Output, f: time_value.Fields) Error!void {
        if (self.has(.hour)) {
            var hour = if (self.twelve()) f.hour % 12 else f.hour;
            if (hour == 0 and eq(self.cycle, "h12")) hour = 12;
            if (hour == 0 and eq(self.cycle, "h24")) hour = 24;
            try self.digits(out, .hour, hour);
        }
        if (self.has(.minute)) {
            if (self.has(.hour)) try out.add("literal", ":");
            try self.digits(out, .minute, f.minute);
        }
        if (self.has(.second)) {
            if (self.has(.hour) or self.has(.minute)) try out.add("literal", ":");
            try self.digits(out, .second, f.second);
        }
        if (self.fractions != 0) {
            if (self.has(.second)) try out.add("literal", if (self.region == .de or self.region == .fr) "," else ".");
            var buf: [3]u8 = undefined;
            const text = std.fmt.bufPrint(&buf, "{d:0>3}", .{f.ms}) catch unreachable;
            try out.add("fractionalSecond", text[0..self.fractions]);
        }
        if ((self.has(.hour) and self.twelve()) or (!self.has(.hour) and self.has(.dayPeriod))) {
            if (self.has(.hour) or self.has(.minute) or self.has(.second) or self.fractions != 0) try out.add("literal", " ");
            try out.add("dayPeriod", if (f.hour < 12) "AM" else "PM");
        }
    }

    fn format(self: *const DateTime, vm: *Vm, input: Value, out: *Output) Error!void {
        const ms = time_value.clip(if (input == .undefined) @floatFromInt(vm.nowMs()) else try vm.toNumber(input));
        if (std.math.isNan(ms)) return vm.throwJsError("RangeError", "Invalid time value");
        const zone: time_value.Zone = .{ .offset_minutes = self.offset };
        const f = time_value.fields(zone.toLocal(ms));
        if (self.hasDate() or self.has(.era)) {
            try self.formatDate(out, f);
            if (self.hasTime()) try out.add("literal", if (self.region == .fr) " " else ", ");
        }
        if (self.hasTime()) try self.formatTime(out, f);
        if (self.has(.timeZoneName)) {
            try out.add("literal", " ");
            var buf: [11]u8 = undefined;
            @memcpy(buf[0..3], "GMT");
            const offset = self.offsetText(buf[3..]);
            const label: []const u8 = if (!self.utc) buf[0 .. 3 + offset.len] else switch (self.fields.get(.timeZoneName)) {
                .long, .longGeneric => "Coordinated Universal Time",
                .shortOffset, .longOffset => "GMT",
                else => "UTC",
            };
            try out.add("timeZoneName", label);
        }
    }
};
