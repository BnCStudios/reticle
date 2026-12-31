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

test "Intl keeps option callback values and cross-realm constructed instances alive under GC stress" {
    var vm = try js.vm.Vm.init(testing.allocator, .{ .heap = .{ .stress = true } });
    defer vm.deinit();
    const other = try vm.newRealm();
    other.code_policy = .always;
    try vm.setGlobal("other", other.global_object.asValue());
    try testing.expectEqualStrings("true", try support.scriptText(&vm,
        \\const seen = [];
        \\function allocate() {
        \\  return Array.from({length: 24}, (_, i) => ({i, text: ['retained', i].join('-')}));
        \\}
        \\function optionText(key, text) {
        \\  allocate(); seen.push(key + ':get');
        \\  return {toString() { allocate(); seen.push(key + ':string'); return text.split('').join(''); }};
        \\}
        \\const requested = {get length() { allocate(); return 1; }, get 0() { return optionText('locale', 'en-GB'); }};
        \\const foreign = new other.Function(); foreign.prototype = null;
        \\const retained = Reflect.construct(Intl.NumberFormat, [requested, {
        \\  get style() { return optionText('style', 'unit'); },
        \\  get unit() { return optionText('unit', 'kilometer'); },
        \\  get unitDisplay() { return optionText('unitDisplay', 'short'); },
        \\  get minimumFractionDigits() {
        \\    allocate(); seen.push('digits:get');
        \\    return {valueOf() { allocate(); seen.push('digits:number'); return 2; }};
        \\  },
        \\  get useGrouping() { allocate(); return ['a', 'uto'].join(''); }
        \\}], foreign);
        \\const retainedFormat = retained.format;
        \\const retainedDate = Reflect.construct(Intl.DateTimeFormat, [requested, {
        \\  get timeZone() { return optionText('zone', 'UTC'); },
        \\  get month() { return optionText('month', 'long'); },
        \\  get year() { return optionText('year', 'numeric'); },
        \\  get day() { return optionText('day', 'numeric'); }
        \\}], foreign);
        \\const retainedDateFormat = retainedDate.format;
        \\const retainedPlural = Reflect.construct(Intl.PluralRules, [requested, {
        \\  get type() { return optionText('type', 'ordinal'); }
        \\}], foreign);
        \\const retainedCollator = Reflect.construct(Intl.Collator, [requested, {
        \\  get sensitivity() { return optionText('sensitivity', 'base'); }
        \\}], foreign);
        \\const retainedCompare = retainedCollator.compare;
        \\function Local() {} Local.prototype = null;
        \\const reverse = Reflect.construct(other.Intl.NumberFormat, ['en'], Local);
        \\Object.getPrototypeOf(retained) === other.Intl.NumberFormat.prototype &&
        \\Object.getPrototypeOf(retainedDate) === other.Intl.DateTimeFormat.prototype &&
        \\Object.getPrototypeOf(retainedPlural) === other.Intl.PluralRules.prototype &&
        \\Object.getPrototypeOf(retainedCollator) === other.Intl.Collator.prototype &&
        \\Object.getPrototypeOf(reverse) === Intl.NumberFormat.prototype &&
        \\retained.resolvedOptions() instanceof other.Object &&
        \\retained.formatToParts(5) instanceof other.Array &&
        \\['locale:get','locale:string','style:get','style:string','unit:get','unit:string',
        \\ 'unitDisplay:get','unitDisplay:string','digits:get','digits:number','zone:get','zone:string',
        \\ 'month:get','month:string','type:get','type:string','sensitivity:get','sensitivity:string']
        \\ .every(key => seen.includes(key))
    ));
    vm.collect();
    try testing.expectEqualStrings("5.00 km|1 January 1970|two|0|true", try support.scriptText(&vm,
        \\[retainedFormat(5), retainedDateFormat(0), retainedPlural.select(22),
        \\ retainedCompare('A', 'a'), reverse.resolvedOptions() instanceof Object].join('|')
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
        .{ "Intl.supportedValuesOf({toString(){return 'calendar'}})", "gregory,iso8601" },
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

test "Intl.NumberFormat accepts units and validates unit options" {
    try support.expectAll(&.{
        .{ "Intl.NumberFormat('en', {style:'unit',unit:'kilometer'}).format(5)", "5 km" },
        .{ "Intl.NumberFormat('en', {style:'unit',unit:'kilometer'}).format(5.125)", "5.125 km" },
        .{ "Intl.NumberFormat('en', {style:'unit',unit:'kilometer',unitDisplay:'narrow'}).format(5)", "5km" },
        .{ "Intl.NumberFormat('en', {style:'unit',unit:'kilometer',unitDisplay:'long'}).format(5)", "5 kilometer" },
        .{ "Intl.NumberFormat('en', {style:'unit',unit:'kilometer-per-hour'}).format(90)", "90 km/hr" },
        .{ "const f=Intl.NumberFormat('en',{style:'unit',unit:'meter'}); const p=f.formatToParts(-12.5); [p.map(x=>x.type),p.map(x=>x.value).join(''),f.resolvedOptions().unit,f.resolvedOptions().unitDisplay].join('|')", "minusSign,integer,decimal,fraction,literal,unit|-12.5 m|meter|short" },
        .{ "Intl.supportedValuesOf('unit').every(unit => Intl.NumberFormat('en',{style:'unit',unit}).resolvedOptions().unit === unit)", "true" },
        .{ "'unit' in Intl.NumberFormat('en',{unit:'meter',unitDisplay:'long'}).resolvedOptions()", "false" },
        .{ "t(() => Intl.NumberFormat('en',{style:'unit'}))", "TypeError" },
        .{ "t(() => Intl.NumberFormat('en',{style:'unit',unit:undefined}))", "TypeError" },
        .{ "t(() => Intl.NumberFormat('en',{style:'unit',unit:null}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en',{style:'unit',unit:''}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en',{style:'unit',unit:'Kilometer'}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en',{unit:'not-a-unit'}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en',{unit:'meter-per-second-per-second'}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en',{unit:'-per-second'}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en',{unit:'meter-per-'}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en',{unitDisplay:'wide'}))", "RangeError" },
        .{ "t(() => Intl.NumberFormat('en',{unit:Symbol()}))", "TypeError" },
    });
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

test "Intl significant digits preserve exact decimal inputs and control plural operands" {
    try support.expectAll(&.{
        .{ "Intl.NumberFormat('en',{maximumSignificantDigits:3}).format(1234.567)", "1,230" },
        .{ "const f=Intl.NumberFormat('en',{minimumSignificantDigits:3,maximumSignificantDigits:3}); [0,1,9.999,0.0012,0.009999,999.5].map(f.format).join('|')", "0.00|1.00|10.0|0.00120|0.0100|1,000" },
        .{ "const f=Intl.NumberFormat('en',{maximumSignificantDigits:3}); ['0001234.567','-0.000123456',123456789012345678901n].map(f.format).join('|')", "1,230|-0.000123|123,000,000,000,000,000,000" },
        .{ "Intl.NumberFormat('en',{maximumSignificantDigits:16}).format('9007199254740993.5')", "9,007,199,254,740,994" },
        .{ "Intl.NumberFormat('en',{style:'percent',maximumSignificantDigits:2}).format(0.01234)", "1.2%" },
        .{ "const f=Intl.NumberFormat('en',{minimumSignificantDigits:21,minimumIntegerDigits:21,useGrouping:false}); [f.format(Number.MIN_VALUE).length,f.format('0.'+'0'.repeat(500)+'1').length]", "366,543" },
        .{ "const f=Intl.NumberFormat('en',{style:'percent',minimumFractionDigits:100,useGrouping:false}); f.format(Number.MAX_VALUE).length", "413" },
        .{ "const o=Intl.NumberFormat('en',{minimumSignificantDigits:3,maximumFractionDigits:0}).resolvedOptions(); [o.minimumSignificantDigits,o.maximumSignificantDigits,'maximumFractionDigits' in o,'compactDisplay' in o,o.roundingPriority]", "3,21,false,false,auto" },
        .{ "const p=new Intl.PluralRules('en',{maximumSignificantDigits:1}); [p.select(1.1),p.selectRange(1.1,1.2),p.resolvedOptions().maximumSignificantDigits]", "one,one,1" },
        .{ "new Intl.PluralRules('en',{minimumSignificantDigits:2}).select(1)", "other" },
        .{ "new Intl.PluralRules('en',{minimumSignificantDigits:2,trailingZeroDisplay:'stripIfInteger'}).select(1)", "one" },
        .{ "const p=new Intl.PluralRules('en',{roundingMode:'floor',maximumFractionDigits:0}); [p.select(1.9),p.select(-1.9),p.resolvedOptions().roundingMode]", "one,other,floor" },
    });
}

test "Intl rounds signed values and exact increments at the selected precision" {
    try support.expectAll(&.{
        .{ "['floor','ceil','trunc','expand','halfExpand'].map(roundingMode=>[1.9,-1.9,1.1,-1.1].map(Intl.NumberFormat('en',{roundingMode,maximumFractionDigits:0}).format).join()).join('|')", "1,-2,1,-2|2,-1,2,-1|1,-1,1,-1|2,-2,2,-2|2,-2,1,-1" },
        .{ "['halfEven','halfCeil','halfFloor','halfTrunc'].map(roundingMode=>[1.5,-1.5,2.5,-2.5,2.50001].map(Intl.NumberFormat('en',{roundingMode,maximumFractionDigits:0}).format).join()).join('|')", "2,-2,2,-2,3|2,-1,3,-2,3|1,-2,2,-3,3|1,-1,2,-2,3" },
        .{ "const f=Intl.NumberFormat('en',{roundingMode:'floor',maximumFractionDigits:0}); [f.format(-1e-300),f.format(-0),f.format(0.5),f.format(1.0)]", "-1,-0,0,1" },
        .{ "const f=Intl.NumberFormat('en',{minimumFractionDigits:2,maximumFractionDigits:2,roundingIncrement:5}); [1.024,1.025,1.075,1.099,-1.025].map(f.format)", "1.00,1.05,1.10,1.10,-1.05" },
        .{ "const f=Intl.NumberFormat('en',{minimumFractionDigits:2,maximumFractionDigits:2,roundingIncrement:25,roundingMode:'halfEven'}); [1.125,1.375,9.875,'9007199254740993.125'].map(f.format).join('|')", "1.00|1.50|10.00|9,007,199,254,740,993.00" },
        .{ "const f=Intl.NumberFormat('en',{minimumFractionDigits:0,maximumFractionDigits:0,roundingIncrement:5000,roundingMode:'expand'}); [0,0.1,99999,1e-9].map(f.format).join('|')", "0|5,000|100,000|5,000" },
        .{ "const f=Intl.NumberFormat('en',{minimumFractionDigits:2,maximumFractionDigits:2,roundingIncrement:5,roundingMode:'ceil',trailingZeroDisplay:'stripIfInteger'}); const o=f.resolvedOptions(); [f.format(1.99),f.format(1.06),o.roundingIncrement,o.roundingMode,o.trailingZeroDisplay]", "2,1.10,5,ceil,stripIfInteger" },
        .{ "['morePrecision','lessPrecision'].map(roundingPriority=>[1.2345,123.45,0.0012345].map(Intl.NumberFormat('en',{roundingPriority,maximumFractionDigits:2,maximumSignificantDigits:2}).format).join()).join('|')", "1.23,123.45,0.0012|1.2,120,0" },
        .{ "const p=new Intl.PluralRules('en',{maximumFractionDigits:0,roundingIncrement:2}); [p.select(1),p.resolvedOptions().roundingIncrement]", "other,2" },
    });
}

test "Intl.NumberFormat scales compact notation across carries and emits matching parts" {
    try support.expectAll(&.{
        .{ "const f=Intl.NumberFormat('en',{notation:'compact'}); [0.01234,1.234,999.5,1234,12345,123456,1234567,999500,1e9,1e12,1e15].map(f.format)", "0.012,1.2,1K,1.2K,12K,123K,1.2M,1M,1B,1T,1000T" },
        .{ "const f=Intl.NumberFormat('en',{notation:'compact',compactDisplay:'long'}); [f.format(-1234567),f.format(1200n),f.formatToParts(1234567).map(p=>p.type),f.resolvedOptions().compactDisplay]", "-1.2 million,1.2 thousand,integer,decimal,fraction,literal,compact,long" },
        .{ "const o=Intl.NumberFormat('en',{notation:'compact'}).resolvedOptions(); [o.notation,o.compactDisplay,o.useGrouping,o.minimumFractionDigits,o.maximumFractionDigits,o.minimumSignificantDigits,o.maximumSignificantDigits,o.roundingPriority]", "compact,short,min2,0,0,1,2,morePrecision" },
        .{ "Intl.NumberFormat('en',{notation:'compact',maximumFractionDigits:2}).format('1234567')", "1.23M" },
        .{ "Intl.NumberFormat('en',{notation:'compact',style:'currency',currency:'USD'}).format(1234567)", "$1.2M" },
        .{ "Intl.NumberFormat('de',{notation:'compact'}).format(1234567)", "1,2\u{a0}Mio." },
        .{ "Intl.NumberFormat('fr',{notation:'compact',compactDisplay:'long'}).format(2000000)", "2 millions" },
        .{ "const f=Intl.NumberFormat('en',{notation:'scientific'}); [f.format(0.000012345),f.formatToParts(0.000012345).map(p=>p.type)]", "1.235E-5,integer,decimal,fraction,exponentSeparator,exponentMinusSign,exponentInteger" },
        .{ "const f=Intl.NumberFormat('en',{notation:'engineering'}); [0,0.000012345,999.9999].map(f.format)", "0E0,12.345E-6,1E3" },
    });
}

test "Intl digit options read getters once and reject incompatible precision" {
    try evalStr(testing.allocator,
        \\const calls = [];
        \\Intl.NumberFormat("en", {
        \\  get notation() { calls.push("notation"); return "compact"; },
        \\  get minimumFractionDigits() { calls.push("minF"); return {valueOf(){throw Error()}}; },
        \\  get maximumFractionDigits() { calls.push("maxF"); },
        \\  get minimumSignificantDigits() { calls.push("minS"); },
        \\  get maximumSignificantDigits() { calls.push("maxS"); return {valueOf(){ calls.push("number"); return 2; }}; },
        \\  get roundingIncrement() { calls.push("increment"); },
        \\  get roundingMode() { calls.push("mode"); },
        \\  get roundingPriority() { calls.push("priority"); },
        \\  get trailingZeroDisplay() { calls.push("zeros"); },
        \\  get compactDisplay() { calls.push("compact"); },
        \\  get useGrouping() { calls.push("group"); }
        \\});
        \\calls.join()
    , "notation,minF,maxF,minS,maxS,increment,mode,priority,zeros,number,compact,group");
    try support.expectAll(&.{
        .{ "t(()=>Intl.NumberFormat('en',{notation:'bad'}))", "RangeError" },
        .{ "t(()=>Intl.NumberFormat('en',{compactDisplay:'wide'}))", "RangeError" },
        .{ "t(()=>Intl.NumberFormat('en',{minimumSignificantDigits:0}))", "RangeError" },
        .{ "t(()=>new Intl.PluralRules('en',{maximumSignificantDigits:22}))", "RangeError" },
        .{ "t(()=>Intl.NumberFormat('en',{minimumSignificantDigits:4,maximumSignificantDigits:3}))", "RangeError" },
        .{ "t(()=>Intl.NumberFormat('en',{roundingMode:'nearest'}))", "RangeError" },
        .{ "t(()=>new Intl.PluralRules('en',{roundingPriority:'bad'}))", "RangeError" },
        .{ "t(()=>Intl.NumberFormat('en',{trailingZeroDisplay:'strip'}))", "RangeError" },
        .{ "[0,3,5001,NaN].map(roundingIncrement=>t(()=>Intl.NumberFormat('en',{roundingIncrement})))", "RangeError,RangeError,RangeError,RangeError" },
        .{ "t(()=>Intl.NumberFormat('en',{roundingIncrement:5,maximumFractionDigits:2}))", "RangeError" },
        .{ "t(()=>new Intl.PluralRules('en',{roundingIncrement:5,maximumSignificantDigits:2}))", "TypeError" },
        .{ "t(()=>Intl.NumberFormat('en',{roundingIncrement:5,roundingPriority:'morePrecision'}))", "TypeError" },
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

test "Intl.DateTimeFormat preserves the embedder IANA zone with its fixed offset" {
    try expectAll(.{ .time_zone = .{ .name = "Asia/Tokyo", .offset_minutes = 540 } }, &.{
        .{ "Intl.DateTimeFormat('en').resolvedOptions().timeZone", "Asia/Tokyo" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'asia/tokyo'}).resolvedOptions().timeZone", "Asia/Tokyo" },
        .{ "Intl.DateTimeFormat('en',{timeZone:Intl.DateTimeFormat('en').resolvedOptions().timeZone,hour:'2-digit',minute:'2-digit',hour12:false}).format(0)", "09:00" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'utc'}).resolvedOptions().timeZone", "UTC" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'+05:30'}).resolvedOptions().timeZone", "+05:30" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'America/New_York'})", "RangeError" },
    });
    try expectAll(.{ .time_zone = .{ .name = "Asia/Kolkata", .offset_minutes = 330 } }, &.{
        .{ "Intl.DateTimeFormat('en',{timeZone:'Asia/Kolkata',hour:'numeric',minute:'2-digit',hour12:false}).format(0)", "05:30" },
        .{ "Intl.DateTimeFormat('en').resolvedOptions().timeZone", "Asia/Kolkata" },
    });
    try expectAll(.{ .time_zone = .{ .name = "Europe/London", .offset_minutes = 0 } }, &.{
        .{ "Intl.DateTimeFormat('en').resolvedOptions().timeZone", "Europe/London" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'Europe/London'}).resolvedOptions().timeZone", "Europe/London" },
    });
    try expectAll(.{ .time_zone = .{ .name = "Eastern Standard Time", .offset_minutes = -300 } }, &.{
        .{ "Intl.DateTimeFormat('en').resolvedOptions().timeZone", "-05:00" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'Eastern Standard Time'})", "RangeError" },
    });
    try expectAll(.{ .time_zone = .{ .name = "America/New York", .offset_minutes = -300 } }, &.{
        .{ "Intl.DateTimeFormat('en').resolvedOptions().timeZone", "-05:00" },
        .{ "Intl.DateTimeFormat('en',{timeZone:'America/New York'})", "RangeError" },
    });
}

test "Intl.DateTimeFormat English regions use day-first and Canadian numeric dates" {
    try support.expectAll(&.{
        .{ "['en-AU','en-NZ','en-IE','en-IN'].map(locale => Intl.DateTimeFormat(locale,{timeZone:'UTC'}).format(Date.UTC(2026,2,4)))", "04/03/2026,04/03/2026,04/03/2026,04/03/2026" },
        .{ "['en-AU','en-NZ','en-IE','en-IN','en-CA'].map(locale => Intl.DateTimeFormat(locale).resolvedOptions().locale)", "en-AU,en-NZ,en-IE,en-IN,en-CA" },
        .{ "Intl.DateTimeFormat('en-AU-u-ca-gregory',{timeZone:'UTC'}).format(Date.UTC(2026,2,4))", "04/03/2026" },
        .{ "Intl.DateTimeFormat('en-AU',{timeZone:'UTC',dateStyle:'long'}).format(Date.UTC(2026,2,4))", "4 March 2026" },
        .{ "Intl.DateTimeFormat('en-CA',{timeZone:'UTC'}).format(Date.UTC(2026,2,4))", "2026-03-04" },
        .{ "Intl.DateTimeFormat('en-CA',{year:'numeric',month:'2-digit',day:'numeric',timeZone:'UTC'}).format(Date.UTC(2026,2,4))", "2026-03-04" },
        .{ "Intl.DateTimeFormat('en-CA',{timeZone:'UTC',dateStyle:'short'}).format(Date.UTC(2026,2,4))", "2026-03-04" },
        .{ "Intl.DateTimeFormat('en-CA',{timeZone:'UTC'}).format(new Date('0001-03-04T00:00:00Z'))", "0001-03-04" },
        .{ "const f=Intl.DateTimeFormat('en-CA',{timeZone:'UTC'}); const p=f.formatToParts(Date.UTC(2026,2,4)); [p.map(x=>x.type).join(),p.map(x=>x.value).join('')]", "year,literal,month,literal,day,2026-03-04" },
        .{ "Intl.DateTimeFormat('en-CA',{timeZone:'UTC',dateStyle:'long'}).format(Date.UTC(2026,2,4))", "March 4, 2026" },
        .{ "Intl.DateTimeFormat('en-US',{timeZone:'UTC'}).format(Date.UTC(2026,2,4))", "3/4/2026" },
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

test "Intl range methods format endpoints and collapse equal results" {
    try support.expectAll(&.{
        .{ "const f = Intl.NumberFormat('en'); [f.formatRange.length,f.formatRangeToParts.length,f.formatRange(1,2),f.formatRange(2,1)]", "2,2,1 \u{2013} 2,2 \u{2013} 1" },
        .{ "Intl.NumberFormat('en',{maximumFractionDigits:1}).formatRange(1.01,1.04)", "1" },
        .{ "Intl.NumberFormat('en').formatRange(9007199254740993n,'9007199254740994')", "9,007,199,254,740,993 \u{2013} 9,007,199,254,740,994" },
        .{ "Intl.NumberFormat('en').formatRange(-Infinity,Infinity)", "-\u{221e} \u{2013} \u{221e}" },
        .{ "const f = Intl.DateTimeFormat('en-US',{timeZone:'UTC'}); [f.formatRange.length,f.formatRangeToParts.length,f.formatRange(0,86400000)]", "2,2,1/1/1970 \u{2013} 1/2/1970" },
        .{ "Intl.DateTimeFormat('en-US',{timeZone:'UTC'}).formatRange(0,1000)", "1/1/1970" },
        .{ "Intl.DateTimeFormat('en-US',{timeZone:'UTC'}).formatRange(86400000,0)", "1/2/1970 \u{2013} 1/1/1970" },
        .{ "const p = new Intl.PluralRules('en'); [p.selectRange.length,p.selectRange(1,1),p.selectRange(1,2),p.selectRange(2,3)]", "2,one,other,other" },
        .{ "new Intl.PluralRules('en',{type:'ordinal'}).selectRange(1,21)", "one" },
        .{ "let n=0; const a={valueOf(){n++; return 1}},b={valueOf(){n++; return 2}}; const f=Intl.NumberFormat('en'); [f.formatRange(a,b),n]", "1 \u{2013} 2,2" },
        .{ "let n=0; const a={valueOf(){n++; return 0}},b={valueOf(){n++; return 86400000}}; const f=Intl.DateTimeFormat('en-US',{timeZone:'UTC'}); [f.formatRangeToParts(a,b).map(p=>p.value).join(''),n]", "1/1/1970 \u{2013} 1/2/1970,2" },
        .{ "let n=0; const p=new Intl.PluralRules('en'); [p.selectRange({valueOf(){n++;return 1}},{valueOf(){n++;return 1}}),n]", "one,2" },
    });
}

test "Intl range parts carry endpoint sources and reconstruct their formatted range" {
    try support.expectAll(&.{
        .{ "JSON.stringify(Intl.NumberFormat('en').formatRangeToParts(1,2))", "[{\"type\":\"integer\",\"value\":\"1\",\"source\":\"startRange\"},{\"type\":\"literal\",\"value\":\" \u{2013} \",\"source\":\"shared\"},{\"type\":\"integer\",\"value\":\"2\",\"source\":\"endRange\"}]" },
        .{ "const f=Intl.NumberFormat('en',{maximumFractionDigits:1}),p=f.formatRangeToParts(1.01,1.04); [p.map(x=>x.value).join(''),p.every(x=>x.source==='shared'),f.formatToParts(1)[0].source]", "1,true," },
        .{ "const f=Intl.DateTimeFormat('en-US',{timeZone:'UTC'}),p=f.formatRangeToParts(0,86400000); [p.map(x=>x.value).join('')===f.formatRange(0,86400000),p[0].source,p[p.length-1].source,p.some(x=>x.source==='shared'&&x.type==='literal')]", "true,startRange,endRange,true" },
        .{ "const f=Intl.DateTimeFormat('en-US',{timeZone:'UTC'}),p=f.formatRangeToParts(0,1000); [p.map(x=>x.value).join('')===f.format(0),p.every(x=>x.source==='shared')]", "true,true" },
    });
}

test "Intl range methods reject missing endpoints invalid values and wrong receivers" {
    try support.expectAll(&.{
        .{ "t(()=>Intl.NumberFormat('en').formatRange(1))", "TypeError" },
        .{ "t(()=>Intl.NumberFormat('en').formatRangeToParts(undefined,2))", "TypeError" },
        .{ "t(()=>Intl.NumberFormat('en').formatRange(NaN,2))", "RangeError" },
        .{ "t(()=>Intl.NumberFormat('en').formatRangeToParts(1,'bad'))", "RangeError" },
        .{ "t(()=>Intl.NumberFormat('en').formatRange(Symbol(),2))", "TypeError" },
        .{ "t(()=>Intl.NumberFormat.prototype.formatRange.call({},1,2))", "TypeError" },
        .{ "t(()=>Intl.DateTimeFormat('en').formatRange(0))", "TypeError" },
        .{ "t(()=>Intl.DateTimeFormat('en').formatRangeToParts(0,undefined))", "TypeError" },
        .{ "t(()=>Intl.DateTimeFormat('en').formatRange(0,8.64e15+1))", "RangeError" },
        .{ "t(()=>Intl.DateTimeFormat('en').formatRangeToParts(new Date(NaN),0))", "RangeError" },
        .{ "t(()=>Intl.DateTimeFormat('en').formatRange(0n,0))", "TypeError" },
        .{ "t(()=>Intl.DateTimeFormat.prototype.formatRangeToParts.call({},0,0))", "TypeError" },
        .{ "t(()=>new Intl.PluralRules('en').selectRange(1))", "TypeError" },
        .{ "t(()=>new Intl.PluralRules('en').selectRange(1,NaN))", "RangeError" },
        .{ "t(()=>new Intl.PluralRules('en').selectRange(1n,2))", "TypeError" },
        .{ "t(()=>Intl.PluralRules.prototype.selectRange.call({},1,2))", "TypeError" },
        .{ "let n=0; const error=t(()=>Intl.NumberFormat('en').formatRange(NaN,{valueOf(){n++;return 1}})); [error,n]", "RangeError,1" },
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
