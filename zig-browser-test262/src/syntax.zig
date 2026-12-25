//! The syntax that a file uses, and small valid programs that show whether a
//! target can parse it.
//!
//! A file that expects a SyntaxError proves nothing on an engine that would
//! reject the same syntax in a valid program. The programs here find such
//! engines; `used` finds the files.

const std = @import("std");
const judge = @import("judge.zig");

pub const Family = struct {
    name: []const u8,
    /// Valid programs. A target supports the family if it parses all of them.
    probes: []const []const u8,
    /// The probes are module code.
    module: bool = false,
    /// A token that shows the family by itself.
    token: []const u8 = "",
    /// Names in `features` that show it.
    features: []const []const u8 = &.{},
};

pub const families = [_]Family{
    // Functions.
    .{ .name = "functions", .token = "function", .probes = &.{"function f(a,b){return a}(function(){});(function g(){})"} },
    .{ .name = "arrow functions", .token = "=>", .features = &.{"arrow-function"}, .probes = &.{"(a=>a);((a,b)=>{});(()=>0)"} },
    .{ .name = "generator functions", .features = &.{"generators"}, .probes = &.{"function*g(){yield;yield 1;yield*[]}(function*(){})"} },
    .{ .name = "generator methods", .probes = &.{ "({*m(){yield 1}})", "class C{*m(){}static*n(){}}" } },
    .{ .name = "async functions", .features = &.{"async-functions"}, .probes = &.{"async function f(){await 1}(async function(){})"} },
    .{ .name = "async arrow functions", .probes = &.{"(async()=>{});(async x=>x)"} },
    .{ .name = "async methods", .probes = &.{ "({async m(){await 1}})", "class C{async m(){}static async n(){}}" } },
    .{ .name = "async generator functions", .features = &.{"async-iteration"}, .probes = &.{"async function*g(){yield 1;await 1;yield*[]}(async function*(){})"} },
    .{ .name = "async generator methods", .probes = &.{ "({async*m(){yield 1}})", "class C{async*m(){}}" } },
    .{ .name = "default parameters", .features = &.{"default-parameters"}, .probes = &.{"function f(a,b=1,{c}={}){}((a=1)=>a)"} },
    .{ .name = "rest parameters", .features = &.{"rest-parameters"}, .probes = &.{"function f(a,...b){}((...a)=>a)"} },
    .{ .name = "parameter patterns", .probes = &.{"function f([a,b],{c,d:e}){}(({a},[b])=>a)"} },
    .{ .name = "new.target", .features = &.{"new.target"}, .probes = &.{"function f(){new.target}"} },
    .{ .name = "functions in blocks", .probes = &.{"{function f(){}}"} },
    .{ .name = "functions in switch cases", .probes = &.{"switch(0){case 0:function f(){}default:function g(){}}"} },
    .{ .name = "functions as if bodies", .probes = &.{"if(0)function f(){}else function g(){}"} },

    // Classes and object literals.
    .{ .name = "classes", .token = "class", .features = &.{"class"}, .probes = &.{"class C{constructor(){}m(){}'n'(){}static s(){};}(class{});class D extends C{}"} },
    .{ .name = "public class fields", .features = &.{ "class-fields-public", "class-static-fields-public" }, .probes = &.{"class C{a;b=1;'c'=2;[3]=4;static d;static e=5}"} },
    .{ .name = "private names", .features = &.{ "class-fields-private", "class-static-fields-private" }, .probes = &.{"class C{#a;#b=1;static #c=2;m(o){this.#a=o.#b}}"} },
    .{ .name = "private methods", .features = &.{ "class-methods-private", "class-static-methods-private" }, .probes = &.{"class C{#m(){}static #n(){}get #a(){return 1}set #a(v){}}"} },
    .{ .name = "private brand checks", .features = &.{"class-fields-private-in"}, .probes = &.{"class C{#a;m(o){return #a in o}}"} },
    .{ .name = "class static blocks", .features = &.{"class-static-block"}, .probes = &.{"class C{static{let a;this.b=1}}"} },
    .{ .name = "super calls", .probes = &.{"class B{}class C extends B{constructor(){super()}}"} },
    .{ .name = "super properties", .features = &.{"super"}, .probes = &.{ "({m(){super.a;super['b'];super.c()}})", "class C{m(){super.a}}" } },
    .{ .name = "accessors", .probes = &.{ "({get a(){return 1},set a(v){},get 'b'(){return 1}})", "class C{get a(){return 1}set a(v){}static get b(){return 1}}" } },
    .{ .name = "object methods", .probes = &.{"({m(){},n(a){return a}})"} },
    .{ .name = "computed names", .features = &.{"computed-property-names"}, .probes = &.{ "({['a']:1,['b'](){}})", "class C{['a'](){}}" } },
    .{ .name = "shorthand properties", .probes = &.{"var a;({a});({a,b:1})"} },
    .{ .name = "object spread and rest", .features = &.{ "object-rest", "object-spread" }, .probes = &.{"var {a,...b}={};({...b});({a,...b}={})"} },
    .{ .name = "array spread and rest", .probes = &.{"var [a,...b]=[];[...b,1];[a,...b]=[]"} },
    .{ .name = "spread arguments", .probes = &.{"function f(){}f(...[],1);new f(...[])"} },
    .{ .name = "binding patterns", .features = &.{"destructuring-binding"}, .probes = &.{"var {a,b:c,d=1,e:[f]=[]}={};let [g,,h=1,{i}]=[1,2,3,{}];const {j}={}"} },
    .{ .name = "assignment patterns", .features = &.{"destructuring-assignment"}, .probes = &.{"var a,b,o={};[a,b=1,,o.x]=[];({a,b:o.y,c:[a]=[]}={})"} },

    // Statements.
    .{ .name = "let declarations", .token = "let", .features = &.{"let"}, .probes = &.{"let a,b=1;{let a}"} },
    .{ .name = "const declarations", .token = "const", .features = &.{"const"}, .probes = &.{"const a=1,b=2;{const a=3}"} },
    .{ .name = "if statements", .token = "if", .probes = &.{"if(0);else 1;if(1){}"} },
    .{ .name = "for statements", .token = "for", .probes = &.{"for(var i=0;i<1;i++);for(let j=0;j<1;j++){}for(;0;);"} },
    .{ .name = "for-in statements", .probes = &.{"var o={};for(var a in{});for(let b in{});for(const c in{});for(a in{});for(o.x in{});"} },
    .{ .name = "for-in patterns", .probes = &.{"var a;for(var [b] in{});for(let {c} in{});for([a] in{});"} },
    .{ .name = "for-of statements", .probes = &.{"var o={};for(var a of[]);for(let b of[]);for(const c of[]);for(a of[]);for(o.x of[]);"} },
    .{ .name = "for-of patterns", .probes = &.{"var a,b;for(var [c] of[]);for(let {d} of[]);for([a,b=1] of[]);for({a} of[]);"} },
    .{ .name = "for-await statements", .probes = &.{"async function f(){for await(var a of[]);for await(let [b] of[]);for await(a of[]);}"} },
    .{ .name = "while statements", .token = "while", .probes = &.{"while(0);"} },
    .{ .name = "do statements", .token = "do", .probes = &.{"do{}while(0);do;while(0)"} },
    .{ .name = "switch statements", .token = "switch", .probes = &.{"switch(0){case 0:case 1:break;default:}"} },
    .{ .name = "declarations in switch cases", .probes = &.{"switch(0){case 0:let a;const b=1;default:class c{}var d}"} },
    .{ .name = "break statements", .token = "break", .probes = &.{"while(1){break}"} },
    .{ .name = "continue statements", .token = "continue", .probes = &.{"do{continue}while(0)"} },
    .{ .name = "return statements", .token = "return", .probes = &.{"function f(){return}function g(){return 1}"} },
    .{ .name = "labels", .probes = &.{ "a:for(;0;){continue a}", "a:{break a}", "a:b:0" } },
    .{ .name = "labelled functions", .probes = &.{"a:function f(){}"} },
    .{ .name = "try statements", .token = "try", .probes = &.{"try{}catch(e){}finally{}try{}finally{}"} },
    .{ .name = "throw statements", .token = "throw", .probes = &.{"function f(){throw 1}"} },
    .{ .name = "catch without a binding", .features = &.{"optional-catch-binding"}, .probes = &.{"try{}catch{}"} },
    .{ .name = "catch patterns", .probes = &.{"try{}catch({a}){}try{}catch([a]){}"} },
    .{ .name = "with statements", .token = "with", .probes = &.{"with({})0"} },
    .{ .name = "debugger statements", .token = "debugger", .probes = &.{"function f(){debugger}"} },
    .{ .name = "using declarations", .features = &.{"explicit-resource-management"}, .probes = &.{"{using a=null,b=null}for(using c of[]);"} },
    .{ .name = "await using declarations", .probes = &.{"async function f(){await using a=null}"} },

    // Modules.
    .{ .name = "import()", .features = &.{"dynamic-import"}, .probes = &.{"function f(){import('a').then()}"} },
    .{ .name = "import() options", .features = &.{"import-attributes"}, .probes = &.{"function f(){import('a',{});import('a',);import('a',{},)}"} },
    .{ .name = "import.source()", .features = &.{ "source-phase-imports", "source-phase-imports-module-source" }, .probes = &.{"function f(){import.source('a')}"} },
    .{ .name = "import.defer()", .features = &.{"import-defer"}, .probes = &.{"function f(){import.defer('a')}"} },
    .{ .name = "import.meta", .features = &.{"import.meta"}, .module = true, .probes = &.{"import.meta"} },
    .{ .name = "import and export declarations", .token = "export", .module = true, .probes = &.{
        "export let a;export default 1;export{a as b};export{a as 'c'};export function f(){}",
        "import'./x.js';import a from'./x.js';import*as b from'./x.js';import{c,d as e}from'./x.js'",
        "export*from'./x.js';export*as a from'./x.js';export{b}from'./x.js'",
    } },
    .{ .name = "import attributes", .module = true, .probes = &.{"import a from'./x.js'with{type:'json'};export*from'./x.js'with{}"} },
    .{ .name = "import source declarations", .module = true, .probes = &.{"import source a from'./x.js'"} },
    .{ .name = "import defer declarations", .module = true, .probes = &.{"import defer*as a from'./x.js'"} },
    .{ .name = "top-level await", .features = &.{"top-level-await"}, .module = true, .probes = &.{"await 0"} },

    // Expressions.
    .{ .name = "this", .token = "this", .probes = &.{"function f(){return this}"} },
    .{ .name = "null", .token = "null", .probes = &.{"null"} },
    .{ .name = "true", .token = "true", .probes = &.{"true"} },
    .{ .name = "false", .token = "false", .probes = &.{"false"} },
    .{ .name = "new", .token = "new", .probes = &.{"function f(){}new f;new f();new f(1).a"} },
    .{ .name = "typeof", .token = "typeof", .probes = &.{"typeof 1;typeof(1)"} },
    .{ .name = "void", .token = "void", .probes = &.{"void 1"} },
    .{ .name = "delete", .token = "delete", .probes = &.{"var o={};delete o.a;delete o['a']"} },
    .{ .name = "in", .token = "in", .probes = &.{"'a' in{};for(var a in{});"} },
    .{ .name = "instanceof", .token = "instanceof", .probes = &.{"({})instanceof Object"} },
    .{ .name = "increment", .token = "++", .probes = &.{"var a=0,o={};a++;++a;o.x++;++o.x"} },
    .{ .name = "decrement", .token = "--", .probes = &.{"var a=0,o={};a--;--a;o.x--;--o.x"} },
    .{ .name = "logical not", .token = "!", .probes = &.{"!1"} },
    .{ .name = "bitwise not", .token = "~", .probes = &.{"~1"} },
    .{ .name = "addition", .token = "+", .probes = &.{"1+1;+1"} },
    .{ .name = "subtraction", .token = "-", .probes = &.{"1-1;-1"} },
    .{ .name = "multiplication", .token = "*", .probes = &.{"1*1"} },
    .{ .name = "division", .token = "/", .probes = &.{"1/1"} },
    .{ .name = "remainder", .token = "%", .probes = &.{"1%1"} },
    .{ .name = "exponentiation", .token = "**", .features = &.{"exponentiation"}, .probes = &.{"2**2;(-1)**2"} },
    .{ .name = "left shift", .token = "<<", .probes = &.{"1<<1"} },
    .{ .name = "right shift", .token = ">>", .probes = &.{"1>>1"} },
    .{ .name = "unsigned right shift", .token = ">>>", .probes = &.{"1>>>1"} },
    .{ .name = "bitwise and", .token = "&", .probes = &.{"1&1"} },
    .{ .name = "bitwise or", .token = "|", .probes = &.{"1|1"} },
    .{ .name = "bitwise xor", .token = "^", .probes = &.{"1^1"} },
    .{ .name = "logical and", .token = "&&", .probes = &.{"1&&1"} },
    .{ .name = "logical or", .token = "||", .probes = &.{"1||1"} },
    .{ .name = "nullish coalescing", .token = "??", .features = &.{"coalesce-expression"}, .probes = &.{"1??1;(1||1)??1"} },
    .{ .name = "optional chaining", .token = "?.", .features = &.{"optional-chaining"}, .probes = &.{"var a;a?.b;a?.[0];a?.();a?.b.c(1)"} },
    .{ .name = "conditional operator", .token = "?", .probes = &.{"1?2:3"} },
    .{ .name = "comparisons", .token = "<", .probes = &.{"1<2;1>2;1<=2;1>=2"} },
    .{ .name = "comparisons (>)", .token = ">", .probes = &.{"1>2"} },
    .{ .name = "comparisons (<=)", .token = "<=", .probes = &.{"1<=2"} },
    .{ .name = "comparisons (>=)", .token = ">=", .probes = &.{"1>=2"} },
    .{ .name = "equality (==)", .token = "==", .probes = &.{"1==2"} },
    .{ .name = "equality (!=)", .token = "!=", .probes = &.{"1!=2"} },
    .{ .name = "equality (===)", .token = "===", .probes = &.{"1===2"} },
    .{ .name = "equality (!==)", .token = "!==", .probes = &.{"1!==2"} },
    .{ .name = "assignment", .token = "=", .probes = &.{"var a,o={};a=1;o.x=1;o['x']=1;(a)=1"} },
    .{ .name = "+=", .token = "+=", .probes = &.{"var a=0;a+=1"} },
    .{ .name = "-=", .token = "-=", .probes = &.{"var a=0;a-=1"} },
    .{ .name = "*=", .token = "*=", .probes = &.{"var a=0;a*=1"} },
    .{ .name = "/=", .token = "/=", .probes = &.{"var a=0;a/=1"} },
    .{ .name = "%=", .token = "%=", .probes = &.{"var a=0;a%=1"} },
    .{ .name = "**=", .token = "**=", .probes = &.{"var a=0;a**=1"} },
    .{ .name = "<<=", .token = "<<=", .probes = &.{"var a=0;a<<=1"} },
    .{ .name = ">>=", .token = ">>=", .probes = &.{"var a=0;a>>=1"} },
    .{ .name = ">>>=", .token = ">>>=", .probes = &.{"var a=0;a>>>=1"} },
    .{ .name = "&=", .token = "&=", .probes = &.{"var a=0;a&=1"} },
    .{ .name = "|=", .token = "|=", .probes = &.{"var a=0;a|=1"} },
    .{ .name = "^=", .token = "^=", .probes = &.{"var a=0;a^=1"} },
    .{ .name = "&&=", .token = "&&=", .features = &.{"logical-assignment-operators"}, .probes = &.{"var a=0;a&&=1"} },
    .{ .name = "||=", .token = "||=", .probes = &.{"var a=0;a||=1"} },
    .{ .name = "??=", .token = "??=", .probes = &.{"var a=0;a??=1"} },

    // Literals, names and comments.
    .{ .name = "template literals", .probes = &.{"`a`;`a${1}b${`c`}`"} },
    .{ .name = "escapes in templates", .probes = &.{"`\\u{61}\\u0061\\x61\\n\\``"} },
    .{ .name = "tagged templates", .probes = &.{"function f(){return f}f`a`;f`a${1}`"} },
    .{ .name = "BigInt literals", .features = &.{"BigInt"}, .probes = &.{"1n;0x1n;0b1n;0o1n"} },
    .{ .name = "numeric separators", .features = &.{"numeric-separator-literal"}, .probes = &.{"1_0;1.0_1;1e1_0;0x1_f;0b1_1;0o1_7"} },
    .{ .name = "binary and octal literals", .probes = &.{"0b1;0B1;0o7;0O7"} },
    .{ .name = "legacy octal literals", .probes = &.{"010;09"} },
    .{ .name = "legacy octal escapes", .probes = &.{"'\\1';'\\07'"} },
    .{ .name = "code point escapes", .probes = &.{"'\\u{61}';'\\u0061';'\\x61'"} },
    .{ .name = "escapes in names", .probes = &.{"var \\u0061b;var \\u{63}d;({}).\\u0065"} },
    .{ .name = "names beyond ASCII", .probes = &.{"var \u{e9};var \u{3b1}\u{4e00};var \u{20000}"} },
    .{ .name = "HTML-like comments", .probes = &.{ "<!-- a\n0", "0\n--> a" } },
    .{ .name = "hashbang comments", .features = &.{"hashbang"}, .probes = &.{"#!a\n0"} },

    // Regular expressions.
    .{ .name = "regular expressions", .probes = &.{"/a/;/a|b*c+d?/;/(a)(?:b)/;/./"} },
    .{ .name = "regular expression classes", .probes = &.{"/[ab]/;/[^a-z]/;/[\\d\\-]/"} },
    .{ .name = "regular expression escapes", .probes = &.{"/\\d\\D\\w\\W\\s\\S/;/\\n\\t\\//"} },
    .{ .name = "regular expression assertions", .probes = &.{"/^a$/"} },
    .{ .name = "regular expression lookahead", .probes = &.{"/a(?=b)/;/a(?!b)/"} },
    .{ .name = "regular expression word boundaries", .probes = &.{"/\\b\\B/"} },
    .{ .name = "regular expression lookbehind", .features = &.{"regexp-lookbehind"}, .probes = &.{"/(?<=a)b/;/(?<!a)b/"} },
    .{ .name = "regular expression repetition", .probes = &.{"/a{1}/;/a{1,}/;/a{1,2}?/"} },
    .{ .name = "regular expression back references", .probes = &.{"/(a)\\1/"} },
    .{ .name = "regular expression group names", .features = &.{"regexp-named-groups"}, .probes = &.{"/(?<a>.)\\k<a>/;/(?<$\u{e9}>.)/u"} },
    .{ .name = "regular expression repeated group names", .features = &.{"regexp-duplicate-named-groups"}, .probes = &.{"/(?<a>.)|(?<a>..)/"} },
    .{ .name = "regular expression modifiers", .features = &.{"regexp-modifiers"}, .probes = &.{"/(?i:a)/;/(?ms-i:a)/;/(?-s:a)/"} },
    .{ .name = "regular expression property escapes", .features = &.{"regexp-unicode-property-escapes"}, .probes = &.{"/\\p{L}/u;/\\P{Script=Greek}/u;/[\\p{Lu}]/u"} },
    .{ .name = "regular expression flags g, i, m", .probes = &.{"/a/g;/a/i;/a/m;/a/gim"} },
    .{ .name = "regular expression flag s", .features = &.{"regexp-dotall"}, .probes = &.{"/a/s"} },
    .{ .name = "regular expression flag u", .probes = &.{"/a/u;/\\u{61}/u;/[\\u{61}-\\u{62}]/u"} },
    .{ .name = "regular expression flag y", .probes = &.{"/a/y"} },
    .{ .name = "regular expression flag d", .features = &.{"regexp-match-indices"}, .probes = &.{"/a/d"} },
    .{ .name = "regular expression flag v", .features = &.{"regexp-v-flag"}, .probes = &.{"/[a--b]/v;/[a&&b]/v;/[\\q{ab}[c]]/v"} },
};

pub const Set = std.bit_set.Static(families.len);

pub fn index(comptime name: []const u8) usize {
    @setEvalBranchQuota(200_000);
    return comptime for (families, 0..) |family, i| {
        if (std.mem.eql(u8, family.name, name)) break i;
    } else @compileError("no syntax family " ++ name);
}

/// Whether the observation of a probe shows that the target parsed it. An
/// exception at run time does; giving up or dying at any point does not.
pub fn parsed(observation: judge.Observation) bool {
    return switch (observation) {
        .response => |response| switch (response.result) {
            .completed => true,
            .thrown => |thrown| thrown.stage == .runtime or thrown.stage == .resolution,
            // Resolution begins when the file has been parsed.
            .refused => |refused| refused.stage == .resolution,
        },
        .unsupported, .timeout, .crash => false,
    };
}

/// The names in `set`, for the report.
pub fn names(arena: std.mem.Allocator, set: Set) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (families, 0..) |family, i| if (set.isSet(i)) try out.append(arena, family.name);
    return out.items;
}

/// The first family in both sets.
pub fn firstCommon(a: Set, b: Set) ?*const Family {
    const both = a.intersectWith(b);
    return &families[both.findFirstSet() orelse return null];
}

/// Every family that `source` uses. It has to work on invalid programs, so it
/// goes by tokens and by the brackets around them. When it cannot tell, it
/// names a family too many.
pub fn used(arena: std.mem.Allocator, source: []const u8, features: []const []const u8) !Set {
    var scan: Scan = .{ .set = .empty, .tokens = try tokenize(arena, source) };
    for (families, 0..) |family, i| {
        for (family.features) |feature| {
            for (features) |name| if (std.mem.eql(u8, feature, name)) scan.set.set(i);
        }
    }
    for (scan.tokens, 0..) |token, at| {
        switch (token.kind) {
            .name, .punctuator => if (!isPropertyName(scan.tokens, at)) for (families, 0..) |family, i| {
                if (family.token.len > 0 and std.mem.eql(u8, family.token, token.text)) scan.set.set(i);
            },
            .html_comment => scan.add("HTML-like comments"),
            .hashbang => scan.add("hashbang comments"),
            .template => {
                scan.add("template literals");
                scan.templateText(token.text);
            },
            .private => scan.add("private names"),
            .number => scan.numberToken(token.text),
            .string => scan.stringToken(token.text),
            .regexp => scan.regexpToken(token.text),
            .template_rest => scan.templateText(token.text),
        }
        if (token.kind == .name or token.kind == .private or token.kind == .number) {
            if (std.mem.indexOfScalar(u8, token.text, '\\') != null) scan.add("escapes in names");
            for (token.text) |c| if (c >= 0x80) scan.add("names beyond ASCII");
        }
    }
    try scan.structure(arena);
    return scan.set;
}

const Token = struct {
    kind: Kind,
    text: []const u8,
    newline_before: bool,
    /// The bracket that this token stands in.
    parent: ?usize,
    /// The other one of two matching brackets.
    pair: ?usize = null,
    /// Of an opening bracket.
    bracket: Bracket = .none,
    /// Of an opening brace: the closing one ends an operand, not a statement.
    operand: bool = false,

    const Bracket = enum { none, paren, square, block, cases, object, class };

    const Kind = enum { name, private, number, string, template, template_rest, regexp, punctuator, html_comment, hashbang };
};

const punctuators = [_][]const u8{
    ">>>=", "...", "===", "!==", "**=", "<<=", ">>=", ">>>", "&&=", "||=", "??=", "=>", "==", "!=", "<=", ">=", "&&", "||", "??",
    "?.",   "++",  "--",  "+=",  "-=",  "*=",  "/=",  "%=",  "&=",  "|=",  "^=",  "<<", ">>", "**",
};

fn isNameByte(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '$' or c == '\\' or c >= 0x80;
}

fn lineBreak(source: []const u8, at: usize) bool {
    if (source[at] == '\n' or source[at] == '\r') return true;
    return std.mem.startsWith(u8, source[at..], "\u{2028}") or std.mem.startsWith(u8, source[at..], "\u{2029}");
}

/// Length of the white space or line break at `at`; zero when there is none.
fn blank(source: []const u8, at: usize) usize {
    if (std.ascii.isWhitespace(source[at])) return 1;
    for ([_][]const u8{ "\u{a0}", "\u{feff}", "\u{2028}", "\u{2029}", "\u{1680}", "\u{202f}", "\u{205f}", "\u{3000}" }) |space| {
        if (std.mem.startsWith(u8, source[at..], space)) return space.len;
    }
    return 0;
}

/// A `class` whose body has not started.
const Heading = struct { keyword: usize, parent: ?usize };

fn tokenize(arena: std.mem.Allocator, source: []const u8) ![]const Token {
    var tokens: std.ArrayList(Token) = .empty;
    // The open brackets; `${` is one too.
    var open: std.ArrayList(usize) = .empty;
    var headings: std.ArrayList(Heading) = .empty;
    var newline = true;
    var i: usize = 0;
    while (i < source.len) {
        if (blank(source, i) != 0) {
            if (lineBreak(source, i)) newline = true;
            i += blank(source, i);
            continue;
        }
        const rest = source[i..];
        const start = i;
        var kind: Token.Kind = .punctuator;
        if (std.mem.startsWith(u8, rest, "/*")) {
            const end = if (std.mem.indexOfPos(u8, source, i + 2, "*/")) |at| at + 2 else source.len;
            while (i < end) : (i += 1) {
                if (lineBreak(source, i)) newline = true;
            }
            continue;
        }
        const html = std.mem.startsWith(u8, rest, "<!--") or (newline and std.mem.startsWith(u8, rest, "-->"));
        const hashbang = std.mem.startsWith(u8, rest, "#!");
        if (html or hashbang or std.mem.startsWith(u8, rest, "//")) {
            while (i < source.len and !lineBreak(source, i)) i += 1;
            if (!html and !hashbang) continue;
            kind = if (html) .html_comment else .hashbang;
        } else if (std.ascii.isDigit(rest[0]) or (rest[0] == '.' and rest.len > 1 and std.ascii.isDigit(rest[1]))) {
            kind = .number;
            while (i < source.len and (isNameByte(source[i]) or source[i] == '.')) i += 1;
        } else if (isNameByte(rest[0]) or rest[0] == '#') {
            kind = if (rest[0] == '#') .private else .name;
            i += 1;
            while (i < source.len and (isNameByte(source[i]) or (source[i] == '{' and std.mem.endsWith(u8, source[start..i], "\\u")))) {
                if (source[i] == '{') i = std.mem.indexOfScalarPos(u8, source, i, '}') orelse source.len - 1;
                i += 1;
                if (blank(source, @min(i, source.len - 1)) != 0) break;
            }
        } else if (rest[0] == '"' or rest[0] == '\'') {
            kind = .string;
            i += 1;
            while (i < source.len and source[i] != rest[0]) : (i += 1) {
                if (source[i] == '\\') i += 1;
            }
            i = @min(i + 1, source.len);
        } else if (rest[0] == '`' or (rest[0] == '}' and open.items.len > 0 and tokens.items[open.items[open.items.len - 1]].kind != .punctuator)) {
            kind = if (rest[0] == '`') .template else .template_rest;
            i += 1;
            while (i < source.len) : (i += 1) {
                if (source[i] == '\\') {
                    i += 1;
                } else if (source[i] == '`') {
                    break;
                } else if (std.mem.startsWith(u8, source[i..], "${")) {
                    i += 1;
                    break;
                }
            }
            i = @min(i + 1, source.len);
        } else if (rest[0] == '/' and startsExpression(tokens.items)) {
            kind = .regexp;
            i = regexpEnd(source, i) orelse i + 1;
            if (i == start + 1) kind = .punctuator;
        } else {
            i += for (punctuators) |text| {
                if (std.mem.startsWith(u8, rest, text)) break text.len;
            } else 1;
            // `a?.1:b` is a conditional.
            if (std.mem.eql(u8, source[start..i], "?.") and i < source.len and std.ascii.isDigit(source[i])) i -= 1;
        }
        const at = tokens.items.len;
        var token: Token = .{ .kind = kind, .text = source[start..i], .newline_before = newline, .parent = null };
        const closes = kind == .template_rest or (kind == .punctuator and oneOf(token.text, &.{ ")", "]", "}" }));
        if (closes) if (open.pop()) |opener| {
            token.pair = opener;
            tokens.items[opener].pair = at;
        };
        token.parent = if (open.items.len > 0) open.items[open.items.len - 1] else null;
        try tokens.append(arena, token);
        if (kind == .template or kind == .template_rest) {
            if (std.mem.endsWith(u8, token.text, "${")) try open.append(arena, at);
        } else if (kind == .name and std.mem.eql(u8, token.text, "class")) {
            try headings.append(arena, .{ .keyword = at, .parent = token.parent });
        } else if (kind == .punctuator and oneOf(token.text, &.{ "(", "[", "{" })) {
            const opener = &tokens.items[at];
            switch (token.text[0]) {
                '(' => opener.bracket = .paren,
                '[' => opener.bracket = .square,
                else => if (takeHeading(tokens.items, &headings, at)) |keyword| {
                    opener.bracket = .class;
                    opener.operand = !startsStatement(tokens.items, keyword);
                } else {
                    opener.bracket = braceKind(tokens.items, at);
                    opener.operand = opener.bracket == .object or endsFunctionExpression(tokens.items, at);
                },
            }
            try open.append(arena, at);
        }
        newline = html or hashbang;
    }
    return tokens.items;
}

/// The `class` that the brace at `at` gives a body to.
fn takeHeading(tokens: []const Token, headings: *std.ArrayList(Heading), at: usize) ?usize {
    if (is(tokens, at -% 1, "extends") and !isPropertyName(tokens, at - 1)) return null;
    while (headings.items.len > 0) {
        const last = headings.items[headings.items.len - 1];
        const outer = if (tokens[at].parent) |open| open + 1 else 0;
        const level = if (last.parent) |open| open + 1 else 0;
        // A deeper one was cut off by the end of the brackets around it.
        if (level > outer or isPropertyName(tokens, last.keyword)) {
            _ = headings.pop();
            continue;
        }
        if (level < outer) return null;
        _ = headings.pop();
        // The heading ends with its statement.
        for (tokens[last.keyword..at]) |token| {
            if (token.parent == last.parent and token.kind == .punctuator and std.mem.eql(u8, token.text, ";")) return null;
        }
        return last.keyword;
    }
    return null;
}

fn braceKind(tokens: []const Token, at: usize) Token.Bracket {
    if (at == 0) return .block;
    const before = tokens[at - 1];
    if (before.kind == .html_comment or before.kind == .hashbang) return .block;
    if (is(tokens, at - 1, ")")) {
        const lead = (before.pair orelse return .block) -% 1;
        return if (is(tokens, lead, "switch") and !isPropertyName(tokens, lead)) .cases else .block;
    }
    if (is(tokens, at - 1, ":")) return if (endsLabel(tokens, at - 1)) .block else .object;
    if (is(tokens, at - 1, "{") and before.bracket == .object) return .object;
    if (oneOf(before.text, &.{ ";", "{", "}", "=>", "else", "do", "try", "finally", "catch", "static" })) return .block;
    if (before.kind == .name and oneOf(before.text, &.{ "var", "let", "const", "using", "import", "export" }) and !isPropertyName(tokens, at - 1)) return .object;
    // Import attributes.
    if (is(tokens, at - 1, "with") and at > 1 and tokens[at - 2].kind == .string) return .object;
    return if (startsExpression(tokens[0..at])) .object else .block;
}

/// Whether the brace at `at` opens the body of a function that is an operand.
/// An arrow function with a body in braces is none: no operator can follow it,
/// so a slash on the next line starts a new statement.
fn endsFunctionExpression(tokens: []const Token, at: usize) bool {
    if (!is(tokens, at -% 1, ")")) return false;
    const open = tokens[at - 1].pair orelse return false;
    var i = open;
    // At most a name and a star stand between `function` and its parameters.
    for (0..3) |_| {
        if (i == 0) return false;
        i -= 1;
        if (!is(tokens, i, "function") or isPropertyName(tokens, i)) continue;
        return !startsStatement(tokens, if (is(tokens, i -% 1, "async") and !tokens[i].newline_before) i - 1 else i);
    }
    return false;
}

/// Whether the token at `at` can begin a statement.
fn startsStatement(tokens: []const Token, at: usize) bool {
    if (at == 0) return true;
    const before = tokens[at - 1];
    switch (before.kind) {
        .html_comment, .hashbang => return true,
        .name => if (!isPropertyName(tokens, at - 1) and oneOf(before.text, &.{ "else", "do", "export", "default" })) return true,
        .punctuator => switch (before.text[0]) {
            ';' => return true,
            '{' => return before.bracket == .block or before.bracket == .cases,
            '}' => if (before.pair) |open| if (!tokens[open].operand) return true,
            ')' => if (closesHead(tokens, at - 1)) return true,
            ':' => return endsLabel(tokens, at - 1),
            else => {},
        },
        else => {},
    }
    return tokens[at].newline_before and !startsExpression(tokens[0..at]);
}

/// Whether the colon at `at` ends a label or a `case`, not the middle of a
/// conditional or a property name.
fn endsLabel(tokens: []const Token, at: usize) bool {
    const parent = tokens[at].parent;
    const around: Token.Bracket = if (parent) |open| tokens[open].bracket else .block;
    if (around != .block and around != .cases) return false;
    if (at > 0 and tokens[at - 1].kind == .name and startsStatement(tokens, at - 1)) return true;
    var conditionals: usize = 0;
    var i = at;
    while (i > 0) {
        i -= 1;
        if (tokens[i].parent != parent or tokens[i].pair != null) {
            if (i == parent) return false;
            continue;
        }
        if (tokens[i].kind == .punctuator) {
            if (std.mem.eql(u8, tokens[i].text, ";")) return false;
            if (std.mem.eql(u8, tokens[i].text, ":")) conditionals += 1;
            if (std.mem.eql(u8, tokens[i].text, "?")) {
                if (conditionals == 0) return false;
                conditionals -= 1;
            }
        } else if (around == .cases and tokens[i].kind == .name and oneOf(tokens[i].text, &.{ "case", "default" })) {
            if (!isPropertyName(tokens, i)) return true;
        }
    }
    return false;
}

/// Whether the `)` at `at` closes the head of a statement whose body follows.
fn closesHead(tokens: []const Token, at: usize) bool {
    const open = tokens[at].pair orelse return false;
    if (open == 0) return false;
    if (is(tokens, open - 1, "await")) return is(tokens, open -% 2, "for") and !isPropertyName(tokens, open - 2);
    return tokens[open - 1].kind == .name and oneOf(tokens[open - 1].text, &.{ "if", "while", "for", "with" }) and !isPropertyName(tokens, open - 1);
}

/// Whether the token at `at` names a property or a class element, so that a
/// keyword there is only a name. `tokens` may end with it.
fn isPropertyName(tokens: []const Token, at: usize) bool {
    if (at == 0 or tokens[at].kind != .name) return false;
    if (tokens[at - 1].kind == .punctuator and oneOf(tokens[at - 1].text, &.{ ".", "?." })) return true;
    const open = tokens[at].parent orelse return false;
    if (tokens[open].bracket != .object and tokens[open].bracket != .class) return false;
    if (!startsMember(tokens, at)) return false;
    if (at + 1 == tokens.len) return true;
    // A name follows words such as `static`; `{a}` and `{a = 1}` refer to a
    // variable; `{async function a() {}}` is a function in the wrong place.
    const next = tokens[at + 1];
    if (tokens[open].bracket == .object) return oneOf(next.text, &.{ ":", "(" });
    return next.newline_before or oneOf(next.text, &.{ "(", "=", ";", "}" });
}

/// Whether the token at `at` begins the name of a member of the object or class
/// around it, or a word such as `static` in front of the name.
fn startsMember(tokens: []const Token, at: usize) bool {
    const open = tokens[at].parent orelse return false;
    if (at - 1 == open) return true;
    const before = tokens[at - 1];
    if (before.parent != open) return false;
    if (before.kind == .punctuator and std.mem.eql(u8, before.text, "*")) return startsMember(tokens, at - 1);
    if (before.kind == .name and oneOf(before.text, &.{ "static", "get", "set", "async", "accessor" }) and startsMember(tokens, at - 1)) return true;
    if (tokens[open].bracket == .object) return before.kind == .punctuator and std.mem.eql(u8, before.text, ",");
    if (before.kind == .punctuator and oneOf(before.text, &.{ ";", "}" })) return true;
    return tokens[at].newline_before and !startsExpression(tokens[0..at]);
}

/// Whether the token at `at` has this text; no if there is no such token.
fn is(tokens: []const Token, at: usize, wanted: []const u8) bool {
    return at < tokens.len and std.mem.eql(u8, tokens[at].text, wanted);
}

fn regexpEnd(source: []const u8, start: usize) ?usize {
    var in_class = false;
    var i = start + 1;
    while (i < source.len and !lineBreak(source, i)) : (i += 1) switch (source[i]) {
        '\\' => i += 1,
        '[' => in_class = true,
        ']' => in_class = false,
        '/' => if (!in_class) {
            i += 1;
            while (i < source.len and isNameByte(source[i])) i += 1;
            return i;
        },
        else => {},
    };
    return null;
}

fn oneOf(text: []const u8, list: []const []const u8) bool {
    for (list) |item| if (std.mem.eql(u8, text, item)) return true;
    return false;
}

/// Whether an expression, not an operator, can follow these tokens.
fn startsExpression(before: []const Token) bool {
    if (before.len == 0) return true;
    const at = before.len - 1;
    const last = before[at];
    return switch (last.kind) {
        .name => !isPropertyName(before, at) and (oneOf(last.text, &.{ "return", "typeof", "void", "delete", "new", "in", "instanceof", "do", "else", "case", "throw", "yield", "await", "extends", "default" }) or
            // Elsewhere `of` is a variable.
            (std.mem.eql(u8, last.text, "of") and last.parent != null and (is(before, last.parent.? -% 1, "for") or is(before, last.parent.? -% 1, "await")))),
        .private, .number, .string, .regexp => false,
        .template, .template_rest => std.mem.endsWith(u8, last.text, "${"),
        .punctuator => switch (last.text[0]) {
            ']' => false,
            ')' => closesHead(before, at),
            '}' => if (last.pair) |open| !before[open].operand else true,
            // After an operand on the same line these belong to it.
            '+', '-' => last.text.len != 2 or last.text[1] == '=' or last.newline_before or startsExpression(before[0..at]),
            else => true,
        },
        .html_comment, .hashbang => true,
    };
}

const Scan = struct {
    set: Set,
    tokens: []const Token,

    fn add(self: *Scan, comptime name: []const u8) void {
        self.set.set(index(name));
    }

    fn numberToken(self: *Scan, text: []const u8) void {
        if (std.mem.indexOfScalar(u8, text, '_') != null) self.add("numeric separators");
        if (std.mem.endsWith(u8, text, "n")) self.add("BigInt literals");
        if (text.len < 2 or text[0] != '0') return;
        switch (text[1]) {
            'b', 'B', 'o', 'O' => self.add("binary and octal literals"),
            '0'...'9', '_' => self.add("legacy octal literals"),
            else => {},
        }
    }

    fn stringToken(self: *Scan, text: []const u8) void {
        var i: usize = 0;
        while (std.mem.indexOfScalarPos(u8, text, i, '\\')) |at| : (i = at + 2) {
            if (at + 1 >= text.len) return;
            switch (text[at + 1]) {
                'u', 'x' => self.add("code point escapes"),
                '0' => if (at + 2 < text.len and std.ascii.isDigit(text[at + 2])) self.add("legacy octal escapes"),
                '1'...'9' => self.add("legacy octal escapes"),
                else => {},
            }
        }
    }

    fn templateText(self: *Scan, text: []const u8) void {
        if (std.mem.indexOfScalar(u8, text, '\\') != null) self.add("escapes in templates");
    }

    fn regexpToken(self: *Scan, text: []const u8) void {
        self.add("regular expressions");
        const end = std.mem.lastIndexOfScalar(u8, text, '/').?;
        for (text[end + 1 ..]) |flag| switch (flag) {
            'g', 'i', 'm' => self.add("regular expression flags g, i, m"),
            's' => self.add("regular expression flag s"),
            'u' => self.add("regular expression flag u"),
            'y' => self.add("regular expression flag y"),
            'd' => self.add("regular expression flag d"),
            'v' => self.add("regular expression flag v"),
            else => {},
        };
        const body = text[1..end];
        for (body, 0..) |c, i| {
            const rest = body[i + 1 ..];
            const next: u8 = if (rest.len > 0) rest[0] else 0;
            switch (c) {
                '[' => self.add("regular expression classes"),
                '{' => self.add("regular expression repetition"),
                '^', '$' => self.add("regular expression assertions"),
                '\\' => switch (next) {
                    'p', 'P' => self.add("regular expression property escapes"),
                    'k' => self.add("regular expression group names"),
                    '1'...'9' => self.add("regular expression back references"),
                    'b', 'B' => self.add("regular expression word boundaries"),
                    else => self.add("regular expression escapes"),
                },
                '(' => if (next == '?' and rest.len > 1) switch (rest[1]) {
                    ':' => {},
                    '=', '!' => self.add("regular expression lookahead"),
                    '<' => if (rest.len > 2 and (rest[2] == '=' or rest[2] == '!')) {
                        self.add("regular expression lookbehind");
                    } else {
                        self.add("regular expression group names");
                        const group = body[i .. (std.mem.indexOfScalarPos(u8, body, i, '>') orelse body.len - 1) + 1];
                        if (std.mem.indexOfPos(u8, body, i + 1, group) != null) self.add("regular expression repeated group names");
                    },
                    else => self.add("regular expression modifiers"),
                },
                else => {},
            }
        }
    }

    const Bracket = struct {
        kind: Token.Bracket,
        open: usize,
        /// What stands directly between these brackets.
        assigns: bool = false,
        spreads: bool = false,
        patterns: bool = false,
    };

    fn textAt(self: *const Scan, at: usize) []const u8 {
        return if (at < self.tokens.len) self.tokens[at].text else "";
    }

    fn is(self: *const Scan, at: usize, wanted: []const u8) bool {
        return std.mem.eql(u8, self.textAt(at), wanted);
    }

    /// Whether the token can be the name of a property or class element.
    fn isKey(self: *const Scan, at: usize) bool {
        return at < self.tokens.len and switch (self.tokens[at].kind) {
            .name, .private, .number, .string => true,
            else => self.is(at, "["),
        };
    }

    fn structure(self: *Scan, arena: std.mem.Allocator) !void {
        var open: std.ArrayList(Bracket) = .empty;
        const outside: Bracket = .{ .kind = .block, .open = 0 };
        for (self.tokens, 0..) |token, i| {
            const around: Bracket = if (open.items.len > 0) open.items[open.items.len - 1] else outside;
            const before = if (i > 0) self.textAt(i - 1) else "";
            const heads = i == 0 or oneOf(before, &.{ "{", "}", ";", "," }) or token.newline_before;
            const member = around.kind == .class or around.kind == .object;
            switch (token.kind) {
                .name => self.nameToken(i, around, open.items.len),
                .private => {
                    if (self.is(i + 1, "in")) self.add("private brand checks");
                    if (around.kind == .class and self.is(i + 1, "(")) self.add("private methods");
                },
                .template => if (i > 0 and !startsExpression(self.tokens[0..i])) self.add("tagged templates"),
                else => {},
            }
            if (around.kind == .class) {
                const key = token.kind == .name or token.kind == .private or token.kind == .number or token.kind == .string or token.text[0] == ']';
                const next = self.textAt(i + 1);
                const ends = oneOf(next, &.{ "=", ";", "}" }) or (i + 1 < self.tokens.len and self.tokens[i + 1].newline_before and !oneOf(next, &.{ "(", "{", "*" }));
                if (key and ends) self.add("public class fields");
            }
            if (token.kind != .punctuator) continue;
            switch (token.text[0]) {
                '(', '[', '{' => {
                    if (token.text[0] != '(' and (oneOf(before, &.{ "(", "," }) or (around.kind == .paren and oneOf(before, &.{ "var", "let", "const", "..." })))) {
                        if (open.items.len > 0) open.items[open.items.len - 1].patterns = true;
                    }
                    if (token.text[0] == '[' and member and (heads or oneOf(before, &.{ "static", "get", "set", "async", "*" }))) self.add("computed names");
                    if (token.text[0] != '(' and oneOf(before, &.{ "var", "let", "const", "using" })) self.add("binding patterns");
                    try open.append(arena, .{ .open = i, .kind = token.bracket });
                },
                ')', ']', '}' => if (open.pop()) |closed| self.close(i, closed),
                '=' => if (token.text.len == 1 and open.items.len > 0) {
                    open.items[open.items.len - 1].assigns = true;
                },
                '.' => {
                    if (token.text.len == 3) {
                        if (open.items.len > 0) open.items[open.items.len - 1].spreads = true;
                        switch (around.kind) {
                            .paren => self.add("spread arguments"),
                            .square => self.add("array spread and rest"),
                            else => self.add("object spread and rest"),
                        }
                    }
                },
                '*' => if (token.text.len == 1 and member and (heads or oneOf(before, &.{ "static", "async" }))) {
                    if (std.mem.eql(u8, before, "async")) self.add("async generator methods") else self.add("generator methods");
                },
                else => {},
            }
        }
    }

    /// Notes `of` and `in` directly between the brackets of a `for` head.
    fn forHead(self: *Scan, i: usize) void {
        const head = self.tokens[i].parent orelse return;
        if (head == 0 or i == head + 1 or isPropertyName(self.tokens, head - 1)) return;
        if (!self.is(head - 1, "for") and !(self.is(head - 1, "await") and head > 1 and self.is(head - 2, "for"))) return;
        const pattern = oneOf(self.textAt(i - 1), &.{ "]", "}" });
        if (self.is(i, "of")) {
            self.add("for-of statements");
            if (pattern) self.add("for-of patterns");
        } else if (self.is(i, "in")) {
            self.add("for-in statements");
            if (pattern) self.add("for-in patterns");
        }
    }

    fn nameToken(self: *Scan, i: usize, around: Bracket, depth: usize) void {
        const before = if (i > 0) self.textAt(i - 1) else "";
        const member = around.kind == .class or around.kind == .object;
        if (member and startsMember(self.tokens, i)) {
            if (self.is(i, "async") and self.isKey(i + 1) and !self.is(i + 1, "function")) self.add("async methods");
            if (oneOf(self.textAt(i), &.{ "get", "set" }) and self.isKey(i + 1)) self.add("accessors");
            if (self.is(i, "static") and self.is(i + 1, "{")) self.add("class static blocks");
        }
        if (isPropertyName(self.tokens, i)) {
            const meta = i > 1 and std.mem.eql(u8, before, ".") and !isPropertyName(self.tokens, i - 2);
            if (meta and self.is(i, "target") and self.is(i - 2, "new")) self.add("new.target");
            return;
        }
        self.forHead(i);
        if (self.is(i, "function")) {
            if (std.mem.eql(u8, before, "async")) {
                self.add("async functions");
                if (self.is(i + 1, "*")) self.add("async generator functions");
            } else if (self.is(i + 1, "*")) self.add("generator functions");
            const first = if (std.mem.eql(u8, before, "async") and i > 1) i - 1 else i;
            const lead = if (first > 0) self.textAt(first - 1) else "";
            const states = first == 0 or oneOf(lead, &.{ "{", "}", ";" }) or self.tokens[first].newline_before;
            if (around.kind == .block and depth > 0 and states) self.add("functions in blocks");
            if (around.kind == .cases) self.add("functions in switch cases");
            if (std.mem.eql(u8, lead, "else") or (std.mem.eql(u8, lead, ")") and self.controlled(first - 1))) self.add("functions as if bodies");
            if (std.mem.eql(u8, lead, ":") and !member and around.kind != .cases) self.add("labelled functions");
        } else if (self.is(i, "async") and !self.is(i + 1, "function")) {
            const close_at = if (self.is(i + 1, "(")) self.tokens[i + 1].pair orelse i else i + 1;
            if (self.is(close_at + 1, "=>")) self.add("async arrow functions");
        } else if (self.is(i, "super")) {
            if (self.is(i + 1, "(")) self.add("super calls") else self.add("super properties");
        } else if (self.is(i, "for") and self.is(i + 1, "await")) {
            self.add("for-await statements");
        } else if (self.is(i, "catch")) {
            if (self.is(i + 1, "{")) self.add("catch without a binding");
            if (self.is(i + 1, "(") and oneOf(self.textAt(i + 2), &.{ "[", "{" })) self.add("catch patterns");
        } else if (self.is(i, "using") and i + 1 < self.tokens.len and !self.tokens[i + 1].newline_before and
            (self.tokens[i + 1].kind == .name or oneOf(self.textAt(i + 1), &.{ "[", "{" })))
        {
            self.add("using declarations");
            if (std.mem.eql(u8, before, "await")) self.add("await using declarations");
        } else if (self.is(i, "with") and i > 0 and self.tokens[i - 1].kind == .string) {
            self.add("import attributes");
        } else if (self.is(i, "await") and depth == 0 and i + 1 < self.tokens.len and self.tokens[i + 1].kind != .punctuator) {
            self.add("top-level await");
        } else if (self.is(i, "import")) {
            self.importToken(i);
        } else if (oneOf(self.textAt(i), &.{ "break", "continue" }) and i + 1 < self.tokens.len and
            self.tokens[i + 1].kind == .name and !self.tokens[i + 1].newline_before)
        {
            self.add("labels");
        } else if (self.is(i + 1, ":") and !std.mem.eql(u8, before, "case") and !self.is(i, "default")) {
            const states = i == 0 or self.tokens[i].newline_before or oneOf(before, &.{ ";", "{", "}", ")", ":", "else", "do" });
            if (states and (around.kind == .block or around.kind == .cases)) self.add("labels");
        } else if (around.kind == .object and oneOf(before, &.{ "{", "," }) and oneOf(self.textAt(i + 1), &.{ ",", "}", "=" })) {
            self.add("shorthand properties");
        }
        if (around.kind == .cases and oneOf(self.textAt(i), &.{ "let", "const", "class" })) self.add("declarations in switch cases");
    }

    fn importToken(self: *Scan, i: usize) void {
        if (self.is(i + 1, "(")) return self.importCall(i + 1);
        if (!self.is(i + 1, ".")) {
            self.add("import and export declarations");
            if (self.is(i + 1, "defer") and self.is(i + 2, "*")) self.add("import defer declarations");
            const binds = i + 2 < self.tokens.len and self.tokens[i + 2].kind == .name and
                (!self.is(i + 2, "from") or self.is(i + 3, "from"));
            if (self.is(i + 1, "source") and binds) self.add("import source declarations");
        } else if (self.is(i + 2, "source")) {
            self.add("import.source()");
            self.importCall(i + 3);
        } else if (self.is(i + 2, "defer")) {
            self.add("import.defer()");
            self.importCall(i + 3);
        } else self.add("import.meta");
    }

    fn importCall(self: *Scan, open: usize) void {
        self.add("import()");
        var depth: usize = 0;
        for (self.tokens[@min(open, self.tokens.len)..]) |token| {
            if (token.kind != .punctuator) continue;
            switch (token.text[0]) {
                '(', '[', '{' => depth += 1,
                ')', ']', '}' => {
                    if (depth <= 1) return;
                    depth -= 1;
                },
                ',' => if (depth == 1) self.add("import() options"),
                else => {},
            }
        }
    }

    /// Whether the `)` at `end` closes the head of an `if` statement.
    fn controlled(self: *const Scan, end: usize) bool {
        return closesHead(self.tokens, end) and self.is(self.tokens[end].pair.? - 1, "if");
    }

    fn close(self: *Scan, i: usize, closed: Bracket) void {
        const lead = if (closed.open > 0) self.textAt(closed.open - 1) else "";
        const pattern = closed.kind == .square or closed.kind == .object or closed.kind == .block;
        if (pattern and self.is(i + 1, "=") and !oneOf(lead, &.{ "var", "let", "const" })) {
            const starts = closed.open == 0 or closed.kind != .square or startsExpression(self.tokens[0..closed.open]) or
                self.tokens[closed.open].newline_before;
            if (starts) self.add("assignment patterns");
        }
        if (closed.kind != .paren) return;
        const arrow = self.is(i + 1, "=>");
        const named = closed.open > 0 and isPropertyName(self.tokens, closed.open - 1);
        const head = !named and oneOf(lead, &.{ "if", "while", "for", "switch", "with", "catch", "await" });
        if (!arrow and (head or !self.is(i + 1, "{"))) return;
        if (closed.assigns) self.add("default parameters");
        if (closed.spreads) self.add("rest parameters");
        if (closed.patterns) self.add("parameter patterns");
        if (arrow or closed.open < 2) return;
        // `name(...) {` without `function` in front is a method.
        const name_at = closed.open - 1;
        const front = self.textAt(name_at - 1);
        if ((named or !oneOf(lead, &.{ "function", "*", ")" })) and !oneOf(front, &.{ "function", "*", "get", "set" })) self.add("object methods");
    }
};
