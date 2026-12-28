//! Module map. One concern per file; new code goes where its line says.
//!
//! engine.zig                          `BrowserEngine`: fields, set-up, tear-down, accessors, method aliases
//! engine/options.zig                  limits, options, errors and result types of the public interface
//! engine/state.zig                    `EngineState` and what it holds: history, routes, pending navigation
//! engine/routes.zig                   registered pages and fetch answers, and going to them
//! engine/navigation.zig               links, navigations that scripts ask for, unloaded navigations
//! engine/focus_visibility.zig         whether what is rendered lets an element have the focus
//! engine/fragment.zig                 navigation inside a document and its scroll target
//! engine/history.zig                  back, forward, reload
//! engine/document_load.zig            replacing the document and its lifecycle events
//! engine/document_stream.zig          documents that arrive in chunks
//! engine/scripts.zig                  running page scripts and reporting their failures
//! engine/parser_places.zig            scripts that an earlier script removed before their turn
//! engine/csp.zig                      Content-Security-Policy of the page and its `<style>` decisions
//! engine/request_policy.zig           SSRF and CORS checks for the host
//! engine/ticks.zig                    virtual clock: timers, fetches, animation frames
//! engine/frame_observers.zig          what a frame tells the observers of sizes and views
//! engine/style.zig                    computed style, media queries and colour scheme for the host
//! engine/layout.zig                   layout, painting, hit tests, element boxes
//! engine/render_html.zig              the document as HTML for the renderer
//! engine/render_document.zig          the same for a document of XML
//! engine/scroll.zig                   scroll position
//! engine/input_glue.zig               mouse, keys, text and focus from people, agents and scripts
//! engine/revision.zig                 document id and revision for observers
//! engine/submission.zig               form submission
//! engine/profile.zig                  cookies, storage and profile snapshots for the host
//! engine/script_kinds.zig             which scripts there are: types, headers, addresses
//! engine/module_scripts.zig           module scripts, import() and the module map
//! engine/integrity.zig                the integrity attribute
//! engine/loads.zig                    files the page names: asking the host, what follows
//! engine/files.zig                    what img, link, style and iframe elements load, and when
//! engine/images.zig                   the images of img elements, those that the page keeps
//! engine/frame_boxes.zig              the size of a frame's viewport, resize events
//! engine/frame_policies.zig           which documents may be shown in a frame of which
//! engine/frame_pictures.zig           painting the documents of frames
//! engine/sheets.zig                   style sheets of link elements, events of style elements
//! engine/data_url.zig                 data: addresses
//! engine/streams.zig                  EventSource and WebSocket traffic from the host
//! engine/host_callbacks.zig           what the script bridge asks of the engine
//!
//! bridge.zig                          `Bridge`: fields, set-up, host callbacks, method aliases
//! bridge/registry.zig                 the list of script API families; a new family is one line here
//! bridge/host_fn.zig                  defining native functions, methods and accessors
//! bridge/failures.zig                 engine failure or page error, and where each goes
//! bridge/strings.zig                  DOM text mirrored into script strings, shared short strings
//! bridge/json.zig                     JSON to and from script values
//! bridge/owners.zig                   the window of an object that shows something of a node
//! bridge/numbers.zig                  Web IDL integer types from script values
//! bridge/wrappers.zig                 element objects and the properties of shadow roots
//! bridge/interface_names.zig          the interfaces of the document, which node has which
//! bridge/interfaces.zig               their prototypes and constructors, made when first needed
//! bridge/members.zig                  defining methods and accessors of an interface, errors in Chrome's words
//! bridge/tree_reading.zig             where a node is and what kind it is
//! bridge/nodes.zig                    tree changes
//! bridge/node_lists.zig               NodeList, HTMLCollection
//! bridge/named_globals.zig            elements as global variables
//! bridge/node_state.zig               what the object of a node keeps, such as its lists
//! bridge/character_data.zig           Text, Comment
//! bridge/attributes.zig               attribute methods
//! bridge/attribute_nodes.zig          Attr, NamedNodeMap
//! bridge/class_list.zig               classList, relList, sandbox
//! bridge/query.zig                    finding nodes by id, name, tag, class and selector
//! bridge/unmatched_selectors.zig      valid selectors that the engine cannot match yet
//! bridge/dom_exception.zig            DOMException
//! bridge/content.zig                  textContent, innerHTML, outerHTML
//! bridge/markup.zig                   insertAdjacentHTML, getHTML
//! bridge/shadow.zig                   attachShadow
//! bridge/style_api.zig                getComputedStyle, matchMedia
//! bridge/css_namespace.zig            CSS.supports, CSS.escape
//! bridge/style_declaration.zig        CSSStyleDeclaration
//! bridge/inline_style.zig             what `element.style` reads and writes
//! bridge/style_sheets.zig             CSSStyleSheet, adoptedStyleSheets, and their way into the cascade
//! bridge/sheet_lists.zig              StyleSheetList
//! bridge/css_rules.zig                CSSRule and its kinds, CSSRuleList
//! bridge/media_list.zig               MediaList
//! bridge/select_element.zig           the options of a select
//! bridge/event_object.zig             event objects, and what every event has
//! bridge/event_classes.zig            the classes of events with their members, createEvent
//! bridge/event_values.zig             the kinds of values that members of events have
//! bridge/legacy_keys.zig              keyCode and charCode
//! bridge/data_transfer.zig            clipboardData
//! bridge/event_target.zig             listeners and dispatch on nodes
//! bridge/box_metrics.zig              sizes and positions of elements, scrolling them
//! bridge/viewport_api.zig             size and scrolling of the window, elements at a point
//! bridge/dom_rect.zig                 DOMRect, DOMRectReadOnly, DOMRectList
//! bridge/plain_target.zig             `new EventTarget()`, listeners on objects that are no nodes
//! bridge/handlers.zig                 `onclick` and the like as attributes and properties
//! bridge/handler_names.zig            the names of all event handlers, and what has each
//! bridge/window.zig                   the window object, its listeners and events
//! bridge/document.zig                 the document object, title, ready state, doctype
//! bridge/reflection.zig               accessors that show an attribute
//! bridge/image_element.zig            img elements, new Image(), decode
//! bridge/inner_text.zig               innerText and outerText
//! bridge/rendered_text.zig            the text of an element as it is rendered
//! bridge/hyperlinks.zig               a, area and base elements, the address of a link in parts
//! bridge/dataset.zig                  dataset
//! bridge/file_elements.zig            properties of link and iframe elements
//! bridge/script_element.zig           text, src, async and the like of script elements
//! bridge/documents.zig                documents without a window, and what each says of its tree
//! bridge/xml.zig                      markup of XML documents, DOMParser for them, XMLSerializer
//! bridge/document_facts.zig           currentScript, forms and other lists, domain, visibility
//! bridge/font_set.zig                 document.fonts
//! bridge/numbered.zig                 native state of script objects that a collection may free
//! bridge/mutation_observer.zig        MutationObserver, MutationRecord
//! bridge/traversal.zig                TreeWalker, NodeIterator, NodeFilter
//! bridge/view_observers.zig           what the next two watch
//! bridge/resize_observer.zig          ResizeObserver
//! bridge/intersection_observer.zig    IntersectionObserver
//! bridge/visibility.zig               checkVisibility
//! bridge/visual_viewport.zig          visualViewport
//! bridge/cookies.zig                  document.cookie
//! bridge/focus.zig                    focus, blur
//! bridge/controls.zig                 state of form controls: checked
//! bridge/form_api.zig                 validity and submission methods
//! bridge/location.zig                 location
//! bridge/frames.zig                   contentWindow, parent, top and the like, the window of a frame
//! bridge/cross_origin.zig             what script has of a window of another origin
//! bridge/sandbox.zig                  the flags of the sandbox attribute
//! bridge/messages.zig                 postMessage
//! bridge/history.zig                  history
//! bridge/crypto.zig                   crypto, isSecureContext
//! bridge/navigator.zig                navigator
//! bridge/xml_http_request.zig         XMLHttpRequest: its states, its events, what it sends
//! bridge/request_body.zig             what `send` is given, as bytes
//! bridge/request_response.zig         what an XMLHttpRequest shows of its answer
//! bridge/performance.zig              performance, its marks and measures
//! bridge/web_storage.zig              localStorage, sessionStorage, storage events
//! bridge/console_api.zig              console
//! bridge/timers_api.zig               timers, microtasks, animation frame requests
//! bridge/hosted_apis.zig              connecting fetch.zig, storage_bindings.zig and streaming.zig
//!
//! fetch.zig                           the list of fetch interfaces
//! fetch/host.zig                      `FetchHost` and defining its functions
//! fetch/state.zig                     routes, logs, signal timeouts and fetches in flight
//! fetch/headers.zig                   Headers
//! fetch/abort.zig                     AbortController, AbortSignal
//! fetch/form_data.zig                 FormData
//! fetch/body.zig                      reading bodies
//! fetch/request.zig                   Request
//! fetch/response.zig                  Response
//! fetch/hosted.zig                    fetches over the network of the host: credentials, preflights, redirects
//! fetch/fetch_fn.zig                  fetch() and delivery of its answers
//!
//! storage_bindings.zig                the list of Cache Storage and IndexedDB interfaces
//! storage_bindings/host.zig           `StorageBindingsHost`, open transactions, defining functions
//! storage_bindings/json.zig           stored values as JSON
//! storage_bindings/cache_storage.zig  caches, Cache
//! storage_bindings/idb_factory.zig    indexedDB: open, upgrade, delete
//! storage_bindings/idb_database.zig   IDBDatabase
//! storage_bindings/idb_transaction.zig IDBTransaction
//! storage_bindings/idb_store.zig      IDBObjectStore
//! storage_bindings/idb_index.zig      IDBIndex
//! storage_bindings/idb_key_range.zig  keys, IDBKeyRange
//! storage_bindings/idb_request.zig    IDBRequest and its events
//! storage_bindings/idb_tasks.zig      the order of requests, and the end of transactions
//!
//! streaming.zig                       the list of streaming interfaces
//! streaming/host.zig                  `StreamingHost`, listeners, defining functions
//! streaming/state.zig                 routes, open connections, sent frames
//! streaming/sse_parser.zig            server-sent event parser
//! streaming/ws_frame.zig              WebSocket handshake and frame codec
//! streaming/event_source.zig          EventSource
//! streaming/web_socket.zig            WebSocket
//!
//! devtools.zig                        `DevToolsBridge`: fields, set-up, method aliases
//! devtools/dispatch.zig               the table of CDP methods
//! devtools/request.zig                one message, and the forms of its answer
//! devtools/contexts.zig               execution contexts and their events
//! devtools/frames.zig                 the names of frames and their events
//! devtools/lifecycle.zig              the steps of a document, and when its network is idle
//! devtools/new_document.zig           scripts that a client runs in every new document
//! devtools/emulation.zig              Emulation: viewport and media features
//! devtools/notes.zig                  events that the engine reports to a client
//! devtools/intercept.zig              Fetch: a client decides what becomes of requests
//! devtools/overrides.zig              headers that a client wants in every request
//! devtools/bodies.zig                 what servers sent, for a client
//! devtools/accessibility.zig          elements by their names and roles
//! devtools/trace.zig                  trace log
//! devtools/remote_objects.zig         script values that a client holds
//! devtools/page.zig                   Page
//! devtools/dom.zig                    DOM
//! devtools/bindings.zig               functions of a page that call the client
//! devtools/cookies.zig                what a client does to the cookies
//! devtools/search.zig                 searches in the document
//! devtools/page_events.zig            what the page says to its console, and its exceptions
//! devtools/runtime.zig                Runtime
//! devtools/input_agent.zig            answers of Input and Agent
//! devtools/storage.zig                Storage and Network cookies
//! devtools/security.zig               Security
//!
//! agent.zig                           what an agent observes and does
//! computed_style.zig                  cascade for one element, media queries, property names
//! style_resolver.zig                  styles kept until the document changes
//! used_values.zig                     sizes and positions that a computed style takes from layout
//! dom_markup.zig                      HTML fragments into the document and out of it
//! forms.zig                           form entries, encodings
//! validation.zig                      the rules of form controls and what the user is told
//! timers.zig                          timer and animation frame queue
//! console.zig                         console ring
//! security.zig                        SSRF rules, URL resolution, response headers
//! guard.zig                           failures of native functions outside the bridge
//! main.zig                            command line program
//! freestanding.zig                    root of the freestanding check
//! tests*.zig                          test roots; tests/ holds their parts, one concern each

pub const agent = @import("agent.zig");
pub const bridge = @import("bridge.zig");
pub const devtools = @import("devtools.zig");
pub const engine = @import("engine.zig");
pub const forms = @import("forms.zig");
pub const input = @import("devtools").input;
pub const security = @import("security.zig");
pub const streaming = @import("streaming.zig");

pub const BrowserEngine = engine.BrowserEngine;
pub const ClickResult = engine.ClickResult;
pub const EngineLimits = engine.EngineLimits;
pub const SubmissionRecord = engine.SubmissionRecord;
/// The markup of a node and what is in it, as the property `outerHTML`.
pub const outerHtml = @import("dom_markup.zig").serializeOuterHtmlAlloc;
pub const serializeDomForRender = engine.serializeDomForRender;

/// The time of the computer for `EngineOptions.clock`.
pub const Clock = @import("js").Clock;
pub const Entropy = @import("js").Entropy;
pub const Stop = @import("js").Stop;
pub const realClock = Clock.ofComputer;
pub const realEntropy = Entropy.ofComputer;

/// Fonts for `EngineOptions.fonts`.
pub const FontLibrary = @import("render").FontLibrary;
pub const InstalledFonts = @import("render").InstalledFonts;

pub const ConsoleLevel = @import("console.zig").ConsoleLevel;
pub const FetchHeader = @import("fetch.zig").FetchHeader;
pub const Fetcher = @import("fetch.zig").Fetcher;
pub const FetchRequest = @import("fetch.zig").FetchRequest;
pub const FetchAnswer = @import("fetch.zig").FetchAnswer;
pub const FetchOutcome = @import("fetch.zig").FetchOutcome;
pub const ResponseHeaders = security.ResponseHeaders;
pub const loads = engine.loads;
pub const data_url = @import("engine/data_url.zig");

pub const SseEvent = streaming.SseEvent;
pub const SseParser = streaming.SseParser;
pub const WsOpcode = streaming.WsOpcode;
pub const computeWebSocketAccept = streaming.computeWebSocketAccept;
pub const decodeWsFrameAlloc = streaming.decodeWsFrameAlloc;
pub const encodeWsFrameAlloc = streaming.encodeWsFrameAlloc;
pub const verifyWebSocketAccept = streaming.verifyWebSocketAccept;
