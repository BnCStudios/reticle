//! CSS: parsing, selectors, the cascade and computed values.
//!
//! Module map
//! - tokenizer: tokens and character classes. source_text: brackets, comments and lists in raw text.
//! - parser: rules, at-rules, layers and `@scope`. nesting: `&` and nested selectors.
//! - declarations: declaration blocks. keyframe_rules: `@keyframes`. stylesheet: the parsed types.
//! - media_query, container_query, supports: the conditions of `@media`, `@container` and `@supports`.
//! - selector: selector types and specificity. selector_parser, selector_match: parsing and matching.
//! - cascade: origins, winning declarations, inheritance and `var()` per element.
//! - rule_index: the rules that match an element. style_set: styles that elements share.
//!   style_cache: parsed style sheets and styles that stay between layouts.
//! - cascade_layers, cascade_scope: layer order and scope proximity.
//! - computed_values: what a computed value takes from the parent, the font or another property.
//! - computed_style: the result and its typed getters. serialize: its values as text for scripts.
//! - property_table: every property, by family, and the lookups on it.
//! - logical: the properties that name a side by the direction of the text.
//!   property_aliases: older names.
//! - properties/: one file per family with names, `@supports` grammar, shorthands, inheritance and
//!   initial values. A new property goes into its family file; a new family into property_table too.
//!   grammar holds what families share.
//! - specified/: values as authors specify them and declaration blocks that scripts change.
//!   component: values as trees. syntax, types: value definitions and the data types in them, with
//!   names, positions, images, color_text and calc for their kinds. grammars: what each longhand
//!   accepts. shorthands, grid: expansion and joining. specified: one value. block: a whole block.
//! - cssom/: style sheets as scripts read them, apart from what the cascade uses. rule_parser,
//!   rules: every rule and its text. selectors, conditions, descriptors: what is in them.
//! - length_value: lengths. math: `calc()`, `min()`, `max()`, `clamp()`. variables: `var()`.
//! - color: colour syntax. named_colors: the keywords. color_space: conversion and mixing.
//! - animation: timing functions, animations and transitions.

const selector_mod = @import("selector.zig");
const parser_mod = @import("parser.zig");
const declarations = @import("declarations.zig");
const media_query = @import("media_query.zig");
const supports = @import("supports.zig");
const source_text = @import("source_text.zig");
const tokenizer = @import("tokenizer.zig");
const selector_parser = @import("selector_parser.zig");
const selector_match = @import("selector_match.zig");
const length_value = @import("length_value.zig");
const color = @import("color.zig");
const variables = @import("variables.zig");
const property_table = @import("property_table.zig");
const stylesheet = @import("stylesheet.zig");
const serialize = @import("serialize.zig");
const container_query = @import("container_query.zig");
const computed_style = @import("computed_style.zig");

pub const cascade = @import("cascade.zig");
pub const animation = @import("animation.zig");
pub const StyleSet = cascade.StyleSet;
pub const StyleCache = @import("style_cache.zig").StyleCache;
pub const AncestorFilter = selector_mod.AncestorFilter;

pub const parser = struct {
    pub const parseStylesheet = parser_mod.parseStylesheet;
    pub const parseInlineDeclarations = declarations.parseInlineDeclarations;
    pub const parseMediaQuery = media_query.parseMediaQuery;
    pub const evalSupportsCondition = supports.evalSupportsCondition;
    pub const trimCss = source_text.trimCss;
    pub const findTopLevelComma = source_text.findTopLevelComma;
    pub const unescapeString = tokenizer.unescapeString;
};

pub const selector = struct {
    pub const parseSelector = selector_parser.parseSelector;
    pub const parseSelectorWith = selector_parser.parseSelectorWith;
    pub const Namespaces = selector_mod.Namespaces;
    pub const html_namespace = selector_mod.html_namespace;
    pub const parseNthExpr = selector_parser.parseNthExpr;
    pub const numberSiblings = selector_mod.numberSiblings;
    pub const matches = selector_match.matches;
    pub const matchesWithBudget = selector_match.matchesWithBudget;
    pub const matchesWithScope = selector_match.matchesWithScope;
    pub const default_max_match_work = selector_match.default_max_match_work;
};

pub const values = struct {
    pub const parseLength = length_value.parseLength;
    pub const parseColor = color.parseColor;
    pub const parseColorWithScheme = color.parseColorWithScheme;
    pub const resolveVars = variables.resolveVars;
    pub const expandShorthand = property_table.expandShorthand;
    pub const lineWidth = serialize.lineWidth;
};

/// Computed values as scripts read them.
pub const properties = struct {
    pub const Property = property_table.Property;
    pub const find = property_table.find;
    /// Every property, with shorthands and older names.
    pub const names = property_table.names;
    pub const longhands: []const []const u8 = &property_table.longhands;
    pub const computedValue = serialize.computedValue;
    pub const computedImages = @import("image_text.zig").imagesText;
    pub const UrlResolver = @import("image_text.zig").UrlResolver;
    pub const joinShorthand = serialize.joinShorthand;
    /// What a name such as `margin-inline-start` stands for in a style.
    pub const physicalName = @import("logical.zig").physicalName;
    pub const pxText = serialize.pxText;
    pub const colorText = serialize.colorText;
};

/// Declaration blocks as scripts read and change them.
pub const block = @import("specified/block.zig");
/// The rules of style sheets as scripts read and change them.
pub const rules = struct {
    const rules_mod = @import("cssom/rules.zig");
    const rule_parser = @import("cssom/rule_parser.zig");
    const selectors = @import("cssom/selectors.zig");
    const conditions = @import("cssom/conditions.zig");

    pub const Rule = rules_mod.Rule;
    pub const Head = rules_mod.Head;
    pub const Kind = rules_mod.Kind;
    pub const How = rules_mod.How;
    pub const Place = selectors.Place;
    pub const Namespaces = selectors.Namespaces;
    pub const max_depth = rule_parser.max_depth;
    pub const parseSheet = rule_parser.parseSheet;
    pub const parseRule = rule_parser.parseRule;
    pub const parseKeyframe = rule_parser.parseKeyframe;
    pub const depthOf = rule_parser.depthOf;
    pub const text = rules_mod.text;
    pub const fullText = rules_mod.fullText;
    pub const selectorList = selectors.parse;
    pub const pageSelector = rule_parser.pageSelectorText;
    pub const keyframeKeys = rule_parser.keyframeKeys;
    pub const mediaList = conditions.mediaList;
    /// The declarations of rules, which for some of them are descriptors.
    pub const items = struct {
        const descriptors = @import("cssom/descriptors.zig");

        pub const parse = rule_parser.parseItems;
        pub const get = descriptors.get;
        pub const set = descriptors.set;
        pub const remove = descriptors.remove;
    };
};
/// Writes a name as a CSS identifier.
pub const appendIdent = @import("specified/component.zig").appendIdent;

pub const Limits = stylesheet.Limits;
pub const ColorScheme = media_query.ColorScheme;
pub const ReducedMotion = media_query.ReducedMotion;
pub const MediaContext = media_query.MediaContext;
pub const ContainerContext = container_query.ContainerContext;
pub const StyleSheet = stylesheet.StyleSheet;
pub const Tokenizer = tokenizer.Tokenizer;
pub const evalSupportsCondition = supports.evalSupportsCondition;
pub const supportsDeclaration = supports.supportsDeclaration;

pub const NthExpr = selector_mod.NthExpr;
pub const ComplexSelector = selector_mod.ComplexSelector;
pub const Attribute = selector_mod.Attribute;
pub const ElementState = selector_mod.ElementState;
pub const Element = selector_mod.Element;

pub const Color = color.Color;
pub const ColorValue = color.ColorValue;
pub const ContainerType = container_query.ContainerType;
pub const parseColor = color.parseColor;
pub const parseContainerType = container_query.parseContainerType;
pub const Length = length_value.Length;
pub const LengthUnit = length_value.LengthUnit;
pub const LengthContext = length_value.LengthContext;

pub const Origin = cascade.Origin;
pub const ComputedStyle = computed_style.ComputedStyle;

pub const IterationCount = animation.IterationCount;
pub const AnimationDirection = animation.AnimationDirection;
pub const AnimationFillMode = animation.AnimationFillMode;
