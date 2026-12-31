const std = @import("std");
const js = @import("../root.zig");
const support = @import("support.zig");

const testing = std.testing;
const evalStr = support.evalStr;
const expectAll = @import("date.zig").expectAll;

test "Intl namespace and per-realm constructors" {
    var vm = try js.vm.Vm.init(testing.allocator, .{ .heap = .{ .stress = true } });
    defer vm.deinit();
    const other = try vm.newRealm();
    try vm.setGlobal("other", other.global_object.asValue());
    try testing.expectEqualStrings("true", try support.scriptText(&vm,
        \\const names = ["NumberFormat", "DateTimeFormat", "PluralRules", "Collator"];
        \\const tag = o => Object.prototype.toString.call(o);
        \\tag(Intl) === "[object Intl]" && !Object.keys(Intl).length &&
        \\!Object.getOwnPropertyDescriptor(globalThis, "Intl").enumerable &&
        \\names.every(name => {
        \\  const C = Intl[name], instance = new C("en-US");
        \\  return tag(instance) === "[object Intl." + name + "]" &&
        \\    C.length === 0 && C.prototype.constructor === C && instance instanceof C &&
        \\    !(instance instanceof other.Intl[name]) && C.supportedLocalesOf.length === 1 &&
        \\    new other.Intl[name]().resolvedOptions() instanceof other.Object &&
        \\    C.supportedLocalesOf(["zz-ZZ", "fr-fr", "en-us", "FR-FR"]).join() === "fr-FR,en-US" &&
        \\    new C(["zz", "de-de"]).resolvedOptions().locale === "de-DE";
        \\})
    ));
    _ = try vm.eval(
        \\class Money extends Intl.NumberFormat {}
        \\const usd = new Money("en-US", {style: "currency", currency: "USD"});
        \\if (!(usd instanceof Money)) throw Error("bad prototype");
        \\const print = Intl.NumberFormat("de", {useGrouping: ["a","uto"].join("")}).format;
        \\const date = Intl.DateTimeFormat("en-GB", {timeZone: "UTC"}).format;
        \\const compare = Intl.Collator("en", {numeric: true}).compare;
    );
    vm.collect();
    try testing.expectEqualStrings("1.234,5|01/01/1970|a2,a10", try support.scriptText(&vm,
        \\[print(1234.5), date(0), ["a10", "a2"].sort(compare)].join("|")
    ));
}

test "Intl canonicalizes locale lists and validates every present entry exactly once" {
    try support.expectAll(&.{
        .{ "JSON.stringify(Intl.getCanonicalLocales())", "[]" },
        .{ "Intl.getCanonicalLocales('zH-hANT-tw')", "zh-Hant-TW" },
        .{ "Intl.getCanonicalLocales(['en-us', 'EN-US', 'de-de', 'es-419', 'iw-il', 'he-IL'])", "en-US,de-DE,es-419,he-IL" },
        .{ "Intl.getCanonicalLocales({length: 3, 0:'fr', 2:{toString(){return 'en-GB'}}})", "fr,en-GB" },
        .{ "Intl.getCanonicalLocales('en-u-NU-latn-KN-true-ca-gregory-nu-arab')", "en-u-ca-gregory-kn-nu-latn" },
        .{ "Intl.getCanonicalLocales('EN-u-ca-islamicc')", "en-u-ca-islamic-civil" },
        .{ "Intl.getCanonicalLocales('sl-rozaj-biske-b-bar-a-foo-x-A-B')", "sl-biske-rozaj-a-foo-b-bar-x-a-b" },
        .{ "let n=0; Intl.NumberFormat(['en', {toString(){n++; return 'fr'}}]); n", "1" },
        .{ "Intl.NumberFormat.supportedLocalesOf('en-GB-u-nu-latn')", "en-GB-u-nu-latn" },
        .{ "Intl.NumberFormat('zz').resolvedOptions().locale", "en-US" },
        .{ "t(() => Intl.getCanonicalLocales(null))", "TypeError" },
        .{ "t(() => Intl.getCanonicalLocales([42]))", "TypeError" },
        .{ "t(() => Intl.getCanonicalLocales(['fr', null]))", "TypeError" },
        .{ "t(() => Intl.getCanonicalLocales('en_US'))", "RangeError" },
        .{ "t(() => Intl.getCanonicalLocales('de-u-foo-u-bar'))", "RangeError" },
        .{ "t(() => Intl.getCanonicalLocales('sl-rozaj-ROZAJ'))", "RangeError" },
        .{ "t(() => new Intl.PluralRules(['en', 'en-']))", "RangeError" },
        .{ "t(() => Intl.DateTimeFormat(null))", "TypeError" },
        .{ "t(() => Intl.Collator('en', null))", "TypeError" },
        .{ "t(() => Intl.Collator.supportedLocalesOf([], {localeMatcher:'bad'}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en', {numberingSystem:'ab'}))", "RangeError" },
        .{ "t(() => Intl.DateTimeFormat.prototype.resolvedOptions.call(Intl.NumberFormat()))", "TypeError" },
    });
}

test "Intl retains relevant extensions unless overridden by options" {
    try support.expectAll(&.{
        .{ "const d = Intl.DateTimeFormat('en-US-u-hc-h23-ca-gregory',{hour:'numeric',timeZone:'UTC'}); [d.format(0),d.resolvedOptions().locale]", "00,en-US-u-ca-gregory-hc-h23" },
        .{ "const d = Intl.DateTimeFormat('en-US-u-hc-h23',{hour:'numeric',hour12:true,timeZone:'UTC'}); [d.format(0),d.resolvedOptions().locale]", "12 AM,en-US" },
        .{ "Intl.NumberFormat('fr-FR-u-ca-gregory-nu-latn').resolvedOptions().locale", "fr-FR-u-nu-latn" },
        .{ "Intl.Collator('de-u-kn-co-phonebk-kf-upper',{numeric:false}).resolvedOptions().locale", "de-u-co-phonebk-kf-upper" },
        .{ "Intl.Collator('en-x-u-kn').resolvedOptions().numeric", "false" },
        .{ "let calls=[]; Intl.Collator('en',{get usage(){calls.push(1)}, get localeMatcher(){calls.push(2)}}); calls", "1,2" },
    });
}

test "Intl observes the VM limits for arrays and array-like inputs" {
    var vm = try js.vm.Vm.init(testing.allocator, .{});
    defer vm.deinit();
    vm.limits.heap.max_heap_objects = 2;
    try testing.expectError(error.HeapLimitExceeded, vm.eval("Intl.getCanonicalLocales({0:'fr',1:'de',2:'en',length:3})"));
    try testing.expectError(error.HeapLimitExceeded, vm.eval("Intl.NumberFormat().formatToParts(1234)"));
    vm.limits.max_instructions = 5000;
    vm.resetInstructionCount();
    try testing.expectError(error.InstructionLimitExceeded, vm.eval("Intl.getCanonicalLocales({length:2**50})"));
}

test "Intl.supportedValuesOf returns sorted independent arrays" {
    try support.expectAll(&.{
        .{ "['calendar','collation','currency','numberingSystem','timeZone','unit'].every(k => { const a = Intl.supportedValuesOf(k); return Array.isArray(a) && a.length && a.every((v,i) => !i || v > a[i-1]) })", "true" },
        .{ "const a = Intl.supportedValuesOf('currency'); a.length = 0; Intl.supportedValuesOf('currency').includes('USD')", "true" },
        .{ "Intl.supportedValuesOf({toString(){return 'calendar'}})", "gregory" },
        .{ "t(() => Intl.supportedValuesOf('language'))", "RangeError" },
        .{ "t(() => Intl.supportedValuesOf(Symbol()))", "TypeError" },
    });
}

test "Intl.PluralRules applies rounding and selects cardinal and ordinal forms" {
    try support.expectAll(&.{
        .{ "const p = new Intl.PluralRules('en'); [1, -1, 0, 2, 1.2, 1.0001, NaN, Infinity].map(n => p.select(n))", "one,one,other,other,other,one,other,other" },
        .{ "const p = new Intl.PluralRules('en', {type:'ordinal'}); [1,2,3,4,11,12,13,21,22,23,101,111,1.1].map(n => p.select(n))", "one,two,few,other,other,other,other,one,two,few,one,other,other" },
        .{ "const p = new Intl.PluralRules('fr'); [0, 1.2, 2, 1000000].map(n => p.select(n))", "one,one,other,many" },
        .{ "new Intl.PluralRules('de', {type:'ordinal'}).select(1)", "other" },
        .{ "new Intl.PluralRules('en', {maximumFractionDigits:0}).select(0.5)", "one" },
        .{ "new Intl.PluralRules('en', {minimumFractionDigits:1}).select(1)", "other" },
        .{ "const p = new Intl.PluralRules('en'); const o = p.resolvedOptions(); o.pluralCategories.pop(); [o.locale,o.type,o.minimumIntegerDigits,o.minimumFractionDigits,o.maximumFractionDigits,p.resolvedOptions().pluralCategories]", "en,cardinal,1,0,3,one,other" },
        .{ "t(() => Intl.PluralRules())", "TypeError" },
        .{ "t(() => new Intl.PluralRules('en', {type:'both'}))", "RangeError" },
        .{ "t(() => new Intl.PluralRules('en', {maximumFractionDigits:-1}))", "RangeError" },
        .{ "t(() => new Intl.PluralRules().select(1n))", "TypeError" },
        .{ "t(() => Intl.PluralRules.prototype.select(1))", "TypeError" },
    });
}

test "Intl.NumberFormat binds format and partitions the same formatted value" {
    try support.evalStr(testing.allocator,
        \\const f = Intl.NumberFormat("en-US", { style: "currency", currency: "usd" });
        \\const opts = f.resolvedOptions(), format = f.format;
        \\const parts = f.formatToParts(-12345.6);
        \\[f instanceof Intl.NumberFormat, format === f.format, format(-12345.6),
        \\ parts.map(p => p.type).join(), parts.map(p => p.value).join(""),
        \\ opts.style, opts.currency, opts.minimumFractionDigits, opts.maximumFractionDigits,
        \\ opts.numberingSystem, opts.useGrouping].join("|")
    , "true|true|-$12,345.60|minusSign,currency,integer,group,integer,decimal,fraction|-$12,345.60|currency|USD|2|2|latn|auto");
}

test "Intl.NumberFormat decimal, percent, currency and special values" {
    try support.expectAll(&.{
        .{ "new Intl.NumberFormat('en').format(1234567.8901)", "1,234,567.89" },
        .{ "Intl.NumberFormat('en', {minimumFractionDigits: 2, maximumFractionDigits: 2}).format(1.005)", "1.01" },
        .{ "Intl.NumberFormat('en', {maximumFractionDigits: 2}).format(-999.995)", "-1,000" },
        .{ "Intl.NumberFormat('en', {useGrouping: false, minimumIntegerDigits: 5}).format(42)", "00042" },
        .{ "Intl.NumberFormat('en', {style:'percent'}).format(0.125)", "13%" },
        .{ "Intl.NumberFormat('en', {style:'percent', minimumFractionDigits: 1}).format(0)", "0.0%" },
        .{ "Intl.NumberFormat('en', {style:'currency', currency:'JPY'}).format(42.6)", "\u{a5}43" },
        .{ "Intl.NumberFormat('de-DE', {style:'currency', currency:'EUR'}).format(1234.5)", "1.234,50\u{a0}\u{20ac}" },
        .{ "Intl.NumberFormat('fr-FR').format(1234.5)", "1\u{202f}234,5" },
        .{ "Intl.NumberFormat('en').format(123456789012345678901n)", "123,456,789,012,345,678,901" },
        .{ "Intl.NumberFormat('en').format('9007199254740993.0035')", "9,007,199,254,740,993.004" },
        .{ "Intl.NumberFormat('en',{style:'percent'}).format('.00499')", "0%" },
        .{ "Intl.NumberFormat('en',{style:'percent'}).format('-0.009')", "-1%" },
        .{ "Intl.NumberFormat('en', {style:'percent'}).format(-15n)", "-1,500%" },
        .{ "[-0,NaN,-Infinity,Infinity].map(Intl.NumberFormat('en').format).join('|')", "-0|NaN|-\u{221e}|\u{221e}" },
        .{ "Intl.NumberFormat('en', {minimumFractionDigits:100}).format(1e-300).length", "102" },
        .{ "Intl.NumberFormat('en', {style:'percent', useGrouping:false}).format(Number.MAX_VALUE).length", "312" },
    });
}

test "Intl.NumberFormat rejects invalid options, inputs and receivers" {
    try support.expectAll(&.{
        .{ "t(() => Intl.NumberFormat('en', {style:'currency'}))", "TypeError" },
        .{ "t(() => Intl.NumberFormat('en', {currency:'EU1'}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en', {currencyDisplay:'short'}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en', {style:'cash'}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en', {useGrouping:'sometimes'}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en', {minimumIntegerDigits:0}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en', {minimumFractionDigits:4,maximumFractionDigits:3}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en', {maximumFractionDigits:101}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en', {minimumFractionDigits:NaN}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat().format(Symbol()))", "TypeError" },
        .{ "t(() => Intl.NumberFormat.prototype.formatToParts.call({}, 12))", "TypeError" },
    });
}

test "Intl.DateTimeFormat uses the realm clock, date values and fixed offsets" {
    try expectAll(.{ .initial_now_ms = 86_400_000, .time_zone = .{ .offset_minutes = -60 } }, &.{
        .{ "Intl.DateTimeFormat('en-US').format()", "1/1/1970" },
        .{ "new Intl.DateTimeFormat('en-US').format(0)", "12/31/1969" },
        .{ "Intl.DateTimeFormat('en-US',{timeZone:'utc'}).format(undefined)", "1/2/1970" },
        .{ "Intl.DateTimeFormat('en-GB',{timeZone:'Etc/UTC'}).format(new Date(0))", "01/01/1970" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'+0530'}).resolvedOptions().timeZone", "+05:30" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'+05:30',hour:'2-digit',minute:'2-digit',hour12:false}).format(0)", "05:30" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'UTC',hour:'numeric',minute:'numeric',second:'numeric',fractionalSecondDigits:2}).format(-1)", "11:59:59.99 PM" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'UTC',hour:'numeric',hourCycle:'h24'}).format(0)", "24" },
    });
}

test "Intl.DateTimeFormat styles, component options and parts agree" {
    try evalStr(testing.allocator,
        \\const fmt = Intl.DateTimeFormat('en-US', {
        \\  weekday:'long', year:'numeric', month:'long', day:'numeric', timeZone:'UTC'
        \\});
        \\const parts = fmt.formatToParts(0), opt = fmt.resolvedOptions();
        \\[fmt.format(0), parts.map(p => p.type).join(), parts.map(p => p.value).join('') === fmt.format(0),
        \\ opt.locale, opt.timeZone, opt.calendar, opt.numberingSystem, opt.weekday, opt.month].join('|')
    , "Thursday, January 1, 1970|weekday,literal,month,literal,day,literal,year|true|en-US|UTC|gregory|latn|long|long");

    try expectAll(.{}, &.{
        .{ "Intl.DateTimeFormat('de-DE',{dateStyle:'long'}).format(0)", "1. Januar 1970" },
        .{ "Intl.DateTimeFormat('fr-FR',{dateStyle:'full'}).format(0)", "jeudi 1 janvier 1970" },
        .{ "Intl.DateTimeFormat('en',{dateStyle:'short',timeStyle:'short'}).format(0)", "1/1/70, 12:00 AM" },
        .{ "(o => [o.dateStyle,o.timeStyle,o.hour12,o.hourCycle,'month' in o])(Intl.DateTimeFormat('en',{dateStyle:'medium',timeStyle:'short'}).resolvedOptions())", "medium,short,true,h12,false" },
        .{ "Intl.DateTimeFormat('en',{hour:'2-digit',minute:'numeric',hour12:false}).resolvedOptions().hourCycle", "h23" },
        .{ "Intl.DateTimeFormat('en',{second:'numeric',fractionalSecondDigits:3}).formatToParts(42).map(p => p.type+'='+p.value)", "second=0,literal=.,fractionalSecond=042" },
    });
}

test "Intl.DateTimeFormat rejects invalid components, styles, zones and dates" {
    try expectAll(.{}, &.{
        .{ "new Intl.DateTimeFormat('en',{year:'long'})", "RangeError" },
        .{ "Intl.DateTimeFormat('en',{hourCycle:'h25'})", "RangeError" },
        .{ "Intl.DateTimeFormat('en',{fractionalSecondDigits:4})", "RangeError" },
        .{ "Intl.DateTimeFormat('en',{dateStyle:'full',hour:'numeric'})", "TypeError" },
        .{ "Intl.DateTimeFormat('en',{timeStyle:'short',timeZoneName:'long'})", "TypeError" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'Bad/Zone'})", "RangeError" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'+24:00'})", "RangeError" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'-01:30:00'})", "RangeError" },
        .{ "Intl.DateTimeFormat('en',{calendar:'bad_value'})", "RangeError" },
        .{ "Intl.DateTimeFormat().format(8.64e15 + 1)", "RangeError" },
        .{ "Intl.DateTimeFormat().formatToParts(new Date(NaN))", "RangeError" },
        .{ "Intl.DateTimeFormat().format(0n)", "TypeError" },
        .{ "Intl.DateTimeFormat.prototype.formatToParts.call({},0)", "TypeError" },
    });
}

test "Intl.Collator compares base letters, accents, case and decimal runs" {
    try support.expectAll(&.{
        .{ "const c = Intl.Collator('en'); [c instanceof Intl.Collator, c.compare === c.compare, c.compare.length, c.compare('a','b') < 0, c.compare('c','b') > 0]", "true,true,2,true,true" },
        .{ "const cmp = new Intl.Collator('en', {numeric:true}).compare; ['n10','n2','n1'].sort(cmp)", "n1,n2,n10" },
        .{ "const cmp = Intl.Collator('en-u-kn').compare; [cmp('001','1'), cmp('2','10') < 0, cmp('99999999999999999999','100000000000000000000') < 0]", "0,true,true" },
        .{ "const cmp = Intl.Collator('fr').compare; [cmp('\\u00e9','e\\u0301'), cmp('e','\\u00e9') < 0, cmp('\\u00e9','f') < 0]", "0,true,true" },
        .{ "['base','accent','case','variant'].map(s => { const cmp = Intl.Collator('de', {sensitivity:s}).compare; return [cmp('a','A') === 0, cmp('a','\\u00e4') === 0].join('/'); })", "true/true,true/false,false/true,false/false" },
        .{ "const cmp = Intl.Collator('en', {caseFirst:'upper',ignorePunctuation:true}).compare; [cmp('A','a') < 0, cmp('a-b','a b'), cmp('ab','a\\u2014b')]", "true,0,0" },
        .{ "const cmp = Intl.Collator('de-u-co-phonebk', {sensitivity:'base'}).compare; [cmp('M\\u00fcller','Mueller'),cmp('Stra\\u00dfe','STRASSE')]", "0,0" },
        .{ "Intl.Collator('de-u-co-phonebk').compare('\\u01dc','u\\u0308\\u0300')", "0" },
    });
}

test "Intl.Collator option resolution and validation" {
    try support.expectAll(&.{
        .{ "const o = Intl.Collator('en-u-kf-upper-kn', {numeric:false, usage:'search', sensitivity:'base'}).resolvedOptions(); [o.usage,o.sensitivity,o.numeric,o.caseFirst,o.ignorePunctuation,o.collation]", "search,base,false,upper,false,default" },
        .{ "const o = Intl.Collator('de', {collation:'phonebk'}).resolvedOptions(); o.collation", "phonebk" },
        .{ "t(() => Intl.Collator('en', {sensitivity:'all'}))", "RangeError" },
        .{ "t(() => Intl.Collator('en', {caseFirst:'default'}))", "RangeError" },
        .{ "t(() => Intl.Collator('en', {collation:'x!'}))", "RangeError" },
        .{ "t(() => Intl.Collator('en', {usage:'compare'}))", "RangeError" },
        .{ "t(() => Intl.Collator.prototype.compare)", "TypeError" },
        .{ "t(() => Intl.Collator().compare(Symbol(), 'a'))", "TypeError" },
    });
}
