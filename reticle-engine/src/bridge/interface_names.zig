//! The interfaces of the document as script names them: what each inherits from and which element
//! has which.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");

const Dom = dom_runtime_mod.Dom;
const Node = dom_runtime_mod.Node;
const NodeId = dom_runtime_mod.NodeId;
const custom_elements = dom_runtime_mod.custom_elements;
const names = dom_runtime_mod.names;

/// A field has the name that script sees.
pub const Interface = enum {
    EventTarget,
    Window,
    Node,
    Attr,
    CharacterData,
    Text,
    CDATASection,
    ProcessingInstruction,
    Comment,
    Document,
    HTMLDocument,
    XMLDocument,
    DocumentType,
    DocumentFragment,
    ShadowRoot,
    DOMImplementation,
    DOMParser,
    XMLSerializer,
    NodeList,
    HTMLCollection,
    HTMLOptionsCollection,
    NamedNodeMap,
    DOMTokenList,
    DOMStringMap,
    CSSStyleDeclaration,
    StyleSheet,
    CSSStyleSheet,
    StyleSheetList,
    MediaList,
    CSSRuleList,
    CSSRule,
    CSSStyleRule,
    CSSGroupingRule,
    CSSImportRule,
    CSSNamespaceRule,
    CSSLayerStatementRule,
    CSSKeyframesRule,
    CSSKeyframeRule,
    CSSFontFaceRule,
    CSSPropertyRule,
    CSSCounterStyleRule,
    CSSNestedDeclarations,
    CSSFontFeatureValuesRule,
    CSSFontPaletteValuesRule,
    CSSPositionTryRule,
    CSSViewTransitionRule,
    CSSMarginRule,
    CSSConditionRule,
    CSSLayerBlockRule,
    CSSScopeRule,
    CSSStartingStyleRule,
    CSSPageRule,
    CSSMediaRule,
    CSSSupportsRule,
    CSSContainerRule,
    DOMException,
    Event,
    UIEvent,
    MouseEvent,
    WheelEvent,
    PointerEvent,
    DragEvent,
    KeyboardEvent,
    FocusEvent,
    InputEvent,
    CompositionEvent,
    TextEvent,
    AnimationEvent,
    TransitionEvent,
    ProgressEvent,
    CloseEvent,
    MessageEvent,
    HashChangeEvent,
    PageTransitionEvent,
    PopStateEvent,
    PromiseRejectionEvent,
    SubmitEvent,
    FormDataEvent,
    ToggleEvent,
    TrackEvent,
    ErrorEvent,
    StorageEvent,
    CustomEvent,
    BeforeUnloadEvent,
    CommandEvent,
    ClipboardEvent,
    DeviceMotionEvent,
    DeviceOrientationEvent,
    Location,
    FontFaceSet,
    IntersectionObserver,
    IntersectionObserverEntry,
    MutationObserver,
    MutationRecord,
    AbstractRange,
    Range,
    StaticRange,
    Selection,
    NodeFilter,
    NodeIterator,
    ResizeObserver,
    ResizeObserverEntry,
    ResizeObserverSize,
    TreeWalker,
    VisualViewport,
    Crypto,
    Navigator,
    XMLHttpRequestEventTarget,
    XMLHttpRequest,
    XMLHttpRequestUpload,
    CustomElementRegistry,
    DOMRectReadOnly,
    DOMRect,
    DOMRectList,
    Element,
    MathMLElement,
    HTMLElement,
    HTMLAnchorElement,
    HTMLAreaElement,
    HTMLAudioElement,
    HTMLBRElement,
    HTMLBaseElement,
    HTMLBodyElement,
    HTMLButtonElement,
    HTMLCanvasElement,
    HTMLDListElement,
    HTMLDataElement,
    HTMLDataListElement,
    HTMLDetailsElement,
    HTMLDialogElement,
    HTMLDirectoryElement,
    HTMLDivElement,
    HTMLEmbedElement,
    HTMLFieldSetElement,
    HTMLFontElement,
    HTMLFormElement,
    HTMLFrameElement,
    HTMLFrameSetElement,
    HTMLHRElement,
    HTMLHeadElement,
    HTMLHeadingElement,
    HTMLHtmlElement,
    HTMLIFrameElement,
    HTMLImageElement,
    HTMLInputElement,
    HTMLLIElement,
    HTMLLabelElement,
    HTMLLegendElement,
    HTMLLinkElement,
    HTMLMapElement,
    HTMLMarqueeElement,
    HTMLMediaElement,
    HTMLMenuElement,
    HTMLMetaElement,
    HTMLMeterElement,
    HTMLModElement,
    HTMLOListElement,
    HTMLObjectElement,
    HTMLOptGroupElement,
    HTMLOptionElement,
    HTMLOutputElement,
    HTMLParagraphElement,
    HTMLParamElement,
    HTMLPictureElement,
    HTMLPreElement,
    HTMLProgressElement,
    HTMLQuoteElement,
    HTMLScriptElement,
    HTMLSelectElement,
    HTMLSlotElement,
    HTMLSourceElement,
    HTMLSpanElement,
    HTMLStyleElement,
    HTMLTableCaptionElement,
    HTMLTableCellElement,
    HTMLTableColElement,
    HTMLTableElement,
    HTMLTableRowElement,
    HTMLTableSectionElement,
    HTMLTemplateElement,
    HTMLTextAreaElement,
    HTMLTimeElement,
    HTMLTitleElement,
    HTMLTrackElement,
    HTMLUListElement,
    HTMLUnknownElement,
    HTMLVideoElement,
    SVGElement,
    SVGGraphicsElement,
    SVGGeometryElement,
    SVGAElement,
    SVGCircleElement,
    SVGClipPathElement,
    SVGDefsElement,
    SVGDescElement,
    SVGEllipseElement,
    SVGFilterElement,
    SVGForeignObjectElement,
    SVGGElement,
    SVGGradientElement,
    SVGImageElement,
    SVGLineElement,
    SVGLinearGradientElement,
    SVGMarkerElement,
    SVGMaskElement,
    SVGPathElement,
    SVGPatternElement,
    SVGPolygonElement,
    SVGPolylineElement,
    SVGRadialGradientElement,
    SVGRectElement,
    SVGSVGElement,
    SVGScriptElement,
    SVGStopElement,
    SVGStyleElement,
    SVGSwitchElement,
    SVGSymbolElement,
    SVGTSpanElement,
    SVGTextContentElement,
    SVGTextElement,
    SVGTextPathElement,
    SVGTextPositioningElement,
    SVGTitleElement,
    SVGUseElement,
    SVGViewElement,

    pub fn parent(self: Interface) ?Interface {
        return switch (self) {
            .EventTarget, .DOMImplementation, .DOMParser, .XMLSerializer, .NodeList, .HTMLCollection, .NamedNodeMap, .DOMTokenList, .DOMStringMap, .CSSStyleDeclaration, .DOMException, .Location, .DOMRectReadOnly, .DOMRectList, .StyleSheet, .StyleSheetList, .MediaList, .CSSRuleList, .CSSRule, .Event, .IntersectionObserver, .IntersectionObserverEntry, .MutationObserver, .MutationRecord, .AbstractRange, .Selection, .NodeFilter, .NodeIterator, .ResizeObserver, .ResizeObserverEntry, .ResizeObserverSize, .TreeWalker, .Crypto, .Navigator, .CustomElementRegistry => null,
            .UIEvent, .AnimationEvent, .TransitionEvent, .ProgressEvent, .CloseEvent, .MessageEvent, .HashChangeEvent, .PageTransitionEvent, .PopStateEvent, .PromiseRejectionEvent, .SubmitEvent, .FormDataEvent, .ToggleEvent, .TrackEvent, .ErrorEvent, .StorageEvent, .CustomEvent, .BeforeUnloadEvent, .CommandEvent, .ClipboardEvent, .DeviceMotionEvent, .DeviceOrientationEvent => .Event,
            .MouseEvent, .KeyboardEvent, .FocusEvent, .InputEvent, .CompositionEvent, .TextEvent => .UIEvent,
            .WheelEvent, .PointerEvent, .DragEvent => .MouseEvent,
            .HTMLOptionsCollection => .HTMLCollection,
            .CSSStyleSheet => .StyleSheet,
            .CSSStyleRule, .CSSGroupingRule, .CSSImportRule, .CSSNamespaceRule, .CSSLayerStatementRule, .CSSKeyframesRule, .CSSKeyframeRule, .CSSFontFaceRule, .CSSPropertyRule, .CSSCounterStyleRule, .CSSNestedDeclarations, .CSSFontFeatureValuesRule, .CSSFontPaletteValuesRule, .CSSPositionTryRule, .CSSViewTransitionRule, .CSSMarginRule => .CSSRule,
            .CSSConditionRule, .CSSLayerBlockRule, .CSSScopeRule, .CSSStartingStyleRule, .CSSPageRule => .CSSGroupingRule,
            .CSSMediaRule, .CSSSupportsRule, .CSSContainerRule => .CSSConditionRule,
            .Window, .Node, .FontFaceSet, .VisualViewport, .XMLHttpRequestEventTarget => .EventTarget,
            .XMLHttpRequest, .XMLHttpRequestUpload => .XMLHttpRequestEventTarget,
            .Attr, .CharacterData, .Document, .DocumentType, .DocumentFragment, .Element => .Node,
            .Text, .ProcessingInstruction, .Comment => .CharacterData,
            .CDATASection => .Text,
            .HTMLDocument, .XMLDocument => .Document,
            .ShadowRoot => .DocumentFragment,
            .DOMRect => .DOMRectReadOnly,
            .Range, .StaticRange => .AbstractRange,
            .HTMLElement, .SVGElement, .MathMLElement => .Element,
            .HTMLAudioElement, .HTMLVideoElement => .HTMLMediaElement,
            .SVGGraphicsElement, .SVGClipPathElement, .SVGDescElement, .SVGFilterElement, .SVGGradientElement, .SVGMarkerElement, .SVGMaskElement, .SVGPatternElement, .SVGScriptElement, .SVGStopElement, .SVGStyleElement, .SVGTitleElement, .SVGViewElement => .SVGElement,
            .SVGGeometryElement, .SVGAElement, .SVGDefsElement, .SVGForeignObjectElement, .SVGGElement, .SVGImageElement, .SVGSVGElement, .SVGSwitchElement, .SVGSymbolElement, .SVGTextContentElement, .SVGUseElement => .SVGGraphicsElement,
            .SVGCircleElement, .SVGEllipseElement, .SVGLineElement, .SVGPathElement, .SVGPolygonElement, .SVGPolylineElement, .SVGRectElement => .SVGGeometryElement,
            .SVGLinearGradientElement, .SVGRadialGradientElement => .SVGGradientElement,
            .SVGTextPathElement, .SVGTextPositioningElement => .SVGTextContentElement,
            .SVGTSpanElement, .SVGTextElement => .SVGTextPositioningElement,
            else => .HTMLElement,
        };
    }

    /// Whether it is `other` or inherits from it.
    pub fn is(self: Interface, other: Interface) bool {
        var cur: ?Interface = self;
        while (cur) |interface| : (cur = interface.parent()) {
            if (interface == other) return true;
        }
        return false;
    }
};

const Named = struct { []const u8, Interface };

const html_elements = std.StaticStringMap(Interface).initComptime([_]Named{
    .{ "a", .HTMLAnchorElement },             .{ "area", .HTMLAreaElement },          .{ "audio", .HTMLAudioElement },
    .{ "base", .HTMLBaseElement },            .{ "blockquote", .HTMLQuoteElement },   .{ "body", .HTMLBodyElement },
    .{ "br", .HTMLBRElement },                .{ "button", .HTMLButtonElement },      .{ "canvas", .HTMLCanvasElement },
    .{ "caption", .HTMLTableCaptionElement }, .{ "col", .HTMLTableColElement },       .{ "colgroup", .HTMLTableColElement },
    .{ "data", .HTMLDataElement },            .{ "datalist", .HTMLDataListElement },  .{ "del", .HTMLModElement },
    .{ "details", .HTMLDetailsElement },      .{ "dialog", .HTMLDialogElement },      .{ "dir", .HTMLDirectoryElement },
    .{ "div", .HTMLDivElement },              .{ "dl", .HTMLDListElement },           .{ "embed", .HTMLEmbedElement },
    .{ "fieldset", .HTMLFieldSetElement },    .{ "font", .HTMLFontElement },          .{ "form", .HTMLFormElement },
    .{ "frame", .HTMLFrameElement },          .{ "frameset", .HTMLFrameSetElement },  .{ "h1", .HTMLHeadingElement },
    .{ "h2", .HTMLHeadingElement },           .{ "h3", .HTMLHeadingElement },         .{ "h4", .HTMLHeadingElement },
    .{ "h5", .HTMLHeadingElement },           .{ "h6", .HTMLHeadingElement },         .{ "head", .HTMLHeadElement },
    .{ "hr", .HTMLHRElement },                .{ "html", .HTMLHtmlElement },          .{ "iframe", .HTMLIFrameElement },
    .{ "img", .HTMLImageElement },            .{ "input", .HTMLInputElement },        .{ "ins", .HTMLModElement },
    .{ "label", .HTMLLabelElement },          .{ "legend", .HTMLLegendElement },      .{ "li", .HTMLLIElement },
    .{ "link", .HTMLLinkElement },            .{ "listing", .HTMLPreElement },        .{ "map", .HTMLMapElement },
    .{ "marquee", .HTMLMarqueeElement },      .{ "menu", .HTMLMenuElement },          .{ "meta", .HTMLMetaElement },
    .{ "meter", .HTMLMeterElement },          .{ "object", .HTMLObjectElement },      .{ "ol", .HTMLOListElement },
    .{ "optgroup", .HTMLOptGroupElement },    .{ "option", .HTMLOptionElement },      .{ "output", .HTMLOutputElement },
    .{ "p", .HTMLParagraphElement },          .{ "param", .HTMLParamElement },        .{ "picture", .HTMLPictureElement },
    .{ "pre", .HTMLPreElement },              .{ "progress", .HTMLProgressElement },  .{ "q", .HTMLQuoteElement },
    .{ "script", .HTMLScriptElement },        .{ "select", .HTMLSelectElement },      .{ "slot", .HTMLSlotElement },
    .{ "source", .HTMLSourceElement },        .{ "span", .HTMLSpanElement },          .{ "style", .HTMLStyleElement },
    .{ "table", .HTMLTableElement },          .{ "tbody", .HTMLTableSectionElement }, .{ "td", .HTMLTableCellElement },
    .{ "template", .HTMLTemplateElement },    .{ "textarea", .HTMLTextAreaElement },  .{ "tfoot", .HTMLTableSectionElement },
    .{ "th", .HTMLTableCellElement },         .{ "thead", .HTMLTableSectionElement }, .{ "time", .HTMLTimeElement },
    .{ "title", .HTMLTitleElement },          .{ "tr", .HTMLTableRowElement },        .{ "track", .HTMLTrackElement },
    .{ "ul", .HTMLUListElement },             .{ "video", .HTMLVideoElement },        .{ "xmp", .HTMLPreElement },
});

/// The names of HTML that have no interface of their own.
const plain_elements = std.StaticStringMap(void).initComptime(blk: {
    const list = [_][]const u8{
        "abbr",      "acronym", "address", "article", "aside", "b",    "basefont",   "bdi",     "bdo",      "big",     "center",
        "cite",      "code",    "dd",      "dfn",     "dt",    "em",   "figcaption", "figure",  "footer",   "header",  "hgroup",
        "i",         "kbd",     "layer",   "main",    "mark",  "nav",  "nobr",       "noembed", "noframes", "nolayer", "noscript",
        "plaintext", "rb",      "rp",      "rt",      "rtc",   "ruby", "s",          "samp",    "search",   "section", "small",
        "strike",    "strong",  "sub",     "summary", "sup",   "tt",   "u",          "var",     "wbr",
    };
    var out: [list.len]struct { []const u8 } = undefined;
    for (list, &out) |name, *entry| entry.* = .{name};
    break :blk out;
});

const svg_elements = std.StaticStringMap(Interface).initComptime([_]Named{
    .{ "a", .SVGAElement },                           .{ "circle", .SVGCircleElement },               .{ "clipPath", .SVGClipPathElement },
    .{ "defs", .SVGDefsElement },                     .{ "desc", .SVGDescElement },                   .{ "ellipse", .SVGEllipseElement },
    .{ "filter", .SVGFilterElement },                 .{ "foreignObject", .SVGForeignObjectElement }, .{ "g", .SVGGElement },
    .{ "image", .SVGImageElement },                   .{ "line", .SVGLineElement },                   .{ "linearGradient", .SVGLinearGradientElement },
    .{ "marker", .SVGMarkerElement },                 .{ "mask", .SVGMaskElement },                   .{ "path", .SVGPathElement },
    .{ "pattern", .SVGPatternElement },               .{ "polygon", .SVGPolygonElement },             .{ "polyline", .SVGPolylineElement },
    .{ "radialGradient", .SVGRadialGradientElement }, .{ "rect", .SVGRectElement },                   .{ "script", .SVGScriptElement },
    .{ "stop", .SVGStopElement },                     .{ "style", .SVGStyleElement },                 .{ "svg", .SVGSVGElement },
    .{ "switch", .SVGSwitchElement },                 .{ "symbol", .SVGSymbolElement },               .{ "text", .SVGTextElement },
    .{ "textPath", .SVGTextPathElement },             .{ "title", .SVGTitleElement },                 .{ "tspan", .SVGTSpanElement },
    .{ "use", .SVGUseElement },                       .{ "view", .SVGViewElement },
});

/// The interface of its own that an element of HTML has.
pub fn ofHtml(comptime name: []const u8) Interface {
    return html_elements.get(name).?;
}

/// The interface of a node. `ofDocument` knows more of a document.
pub fn ofNode(node: *const Node) Interface {
    return switch (node.extendedKind()) {
        .document => .Document,
        .doctype => .DocumentType,
        .text => if (node.is_cdata) .CDATASection else .Text,
        .processing_instruction => .ProcessingInstruction,
        .comment => .Comment,
        .document_fragment => .DocumentFragment,
        .shadow_root => .ShadowRoot,
        .element => ofElement(node),
    };
}

pub fn ofDocument(dom: *const Dom, id: NodeId) Interface {
    if (dom.factsOf(id)) |facts| if (facts.is_plain) return .Document;
    return if (dom.typeOf(id) == .html) .HTMLDocument else .XMLDocument;
}

/// Whether `node` is one of the nodes that `interface` is for.
pub fn isOf(node: *const Node, interface: Interface) bool {
    return switch (interface) {
        .Node => true,
        .Element => node.kind == .element,
        else => ofNode(node).is(interface),
    };
}

/// The interface of an element of HTML with this name.
pub fn ofHtmlName(name: []const u8) Interface {
    if (html_elements.get(name)) |own| return own;
    // The name of a custom element need not be defined.
    return if (plain_elements.has(name) or custom_elements.isValidName(name)) .HTMLElement else .HTMLUnknownElement;
}

fn ofElement(node: *const Node) Interface {
    if (names.isHtml(node)) {
        return if (custom_elements.isUnknown(node)) .HTMLUnknownElement else ofHtmlName(names.localName(node));
    }
    const namespace = names.namespaceOf(node) orelse return .Element;
    if (std.mem.eql(u8, namespace, names.svg)) return svg_elements.get(names.localName(node)) orelse .SVGElement;
    return if (std.mem.eql(u8, namespace, names.mathml)) .MathMLElement else .Element;
}
