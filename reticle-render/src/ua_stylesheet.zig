//! The style sheet of the browser itself: the rendering section of the HTML standard, and Chrome
//! where the two differ. It uses longhands, because the cascade reads it for every element.

pub const ua_stylesheet =
    \\html, body, address, article, aside, blockquote, center, dd, details, dialog, dir, div, dl, dt,
    \\fieldset, figcaption, figure, footer, form, frameset, h1, h2, h3, h4, h5, h6, header, hgroup, hr,
    \\legend, listing, main, menu, nav, ol, optgroup, option, p, plaintext, pre, search, section,
    \\summary, ul, xmp { display: block; }
    \\area, base, basefont, datalist, head, link, meta, noembed, noframes, noscript, param, rp, script,
    \\style, template, title { display: none; }
    \\
    \\body { margin-top: 8px; margin-right: 8px; margin-bottom: 8px; margin-left: 8px; }
    \\p, dl { margin-top: 1em; margin-bottom: 1em; }
    \\blockquote, figure { margin-top: 1em; margin-right: 40px; margin-bottom: 1em; margin-left: 40px; }
    \\h1, h2, h3, h4, h5, h6 { font-weight: bold; }
    \\h1 { font-size: 2em; margin-top: 0.67em; margin-bottom: 0.67em; }
    \\h2 { font-size: 1.5em; margin-top: 0.83em; margin-bottom: 0.83em; }
    \\h3 { font-size: 1.17em; margin-top: 1em; margin-bottom: 1em; }
    \\h4 { margin-top: 1.33em; margin-bottom: 1.33em; }
    \\h5 { font-size: 0.83em; margin-top: 1.67em; margin-bottom: 1.67em; }
    \\h6 { font-size: 0.67em; margin-top: 2.33em; margin-bottom: 2.33em; }
    \\address, cite, dfn, em, i, var { font-style: italic; }
    \\b, strong { font-weight: bold; }
    \\big { font-size: larger; }
    \\small, sub, sup { font-size: smaller; }
    \\q::before { content: open-quote; }
    \\q::after { content: close-quote; }
    \\sub { vertical-align: sub; }
    \\sup { vertical-align: super; }
    \\code, kbd, listing, plaintext, pre, samp, tt, xmp { font-family: monospace; }
    \\listing, plaintext, pre, xmp { white-space: pre; margin-top: 1em; margin-bottom: 1em; }
    \\nobr { white-space: nowrap; }
    \\br[clear=left i] { clear: left; } br[clear=right i] { clear: right; } br[clear=all i], br[clear=both i] { clear: both; }
    \\ins, u { text-decoration-line: underline; }
    \\del, s, strike { text-decoration-line: line-through; }
    \\abbr[title], acronym[title] { text-decoration-line: underline; text-decoration-style: dotted; }
    \\mark { background-color: yellow; color: black; }
    \\a[href], area[href] { color: rgb(0, 0, 238); text-decoration-line: underline; cursor: pointer; }
    \\center { text-align: center; }
    \\[dir=ltr i], [dir=auto i], bdi { direction: ltr; }
    \\[dir=rtl i], [dir=auto i]:dir(rtl), bdi:dir(rtl) { direction: rtl; }
    \\slot { display: contents; }
    \\iframe {
    \\  border-top-width: 2px; border-right-width: 2px; border-bottom-width: 2px; border-left-width: 2px;
    \\  border-top-style: inset; border-right-style: inset; border-bottom-style: inset; border-left-style: inset;
    \\}
    \\progress, meter { display: inline-block; height: 1em; vertical-align: -0.2em; box-sizing: border-box; }
    \\progress { width: 10em; }
    \\meter { width: 5em; }
    \\hr {
    \\  color: gray; overflow-x: hidden; overflow-y: hidden;
    \\  margin-top: 0.5em; margin-right: auto; margin-bottom: 0.5em; margin-left: auto;
    \\  border-top-width: 1px; border-right-width: 1px; border-bottom-width: 1px; border-left-width: 1px;
    \\  border-top-style: inset; border-right-style: inset; border-bottom-style: inset; border-left-style: inset;
    \\}
    \\
    \\dir, menu, ol, ul { margin-top: 1em; margin-bottom: 1em; padding-left: 40px; }
    \\ol { list-style-type: decimal; }
    \\li { display: list-item; }
    \\dd { margin-left: 40px; }
    \\:is(dir, dl, menu, ol, ul) :is(dir, dl, menu, ol, ul) { margin-top: 0; margin-bottom: 0; }
    \\:is(dir, menu, ol, ul) :is(dir, menu, ul) { list-style-type: circle; }
    \\:is(dir, menu, ol, ul) :is(dir, menu, ol, ul) :is(dir, menu, ul) { list-style-type: square; }
    \\details > summary:first-of-type { display: list-item; list-style-position: inside; list-style-type: disclosure-closed; }
    \\details[open] > summary:first-of-type { list-style-type: disclosure-open; }
    \\
    \\table {
    \\  display: table; box-sizing: border-box; text-indent: 0;
    \\  border-spacing: 2px; border-collapse: separate;
    \\}
    \\thead, tbody, tfoot, tr, td, th {
    \\  border-top-color: inherit; border-right-color: inherit; border-bottom-color: inherit; border-left-color: inherit;
    \\}
    \\caption { display: table-caption; text-align: center; }
    \\colgroup { display: table-column-group; }
    \\col { display: table-column; }
    \\thead { display: table-header-group; vertical-align: middle; }
    \\tbody { display: table-row-group; vertical-align: middle; }
    \\tfoot { display: table-footer-group; vertical-align: middle; }
    \\tr { display: table-row; vertical-align: inherit; }
    \\table > tr { vertical-align: middle; }
    \\td, th {
    \\  display: table-cell; vertical-align: inherit;
    \\  padding-top: 1px; padding-right: 1px; padding-bottom: 1px; padding-left: 1px;
    \\}
    \\th { font-weight: bold; text-align: center; }
    \\
    \\fieldset {
    \\  margin-left: 2px; margin-right: 2px;
    \\  padding-top: 0.35em; padding-right: 0.75em; padding-bottom: 0.625em; padding-left: 0.75em;
    \\  border-top-width: 2px; border-right-width: 2px; border-bottom-width: 2px; border-left-width: 2px;
    \\  border-top-style: groove; border-right-style: groove; border-bottom-style: groove; border-left-style: groove;
    \\  border-top-color: rgb(239, 239, 239); border-right-color: rgb(239, 239, 239);
    \\  border-bottom-color: rgb(239, 239, 239); border-left-color: rgb(239, 239, 239);
    \\  min-width: min-content;
    \\}
    \\legend { padding-left: 2px; padding-right: 2px; }
    \\label { cursor: default; }
    \\button, input, meter, progress, select, textarea { appearance: auto; }
    \\button, input, select, textarea {
    \\  display: inline-block; color: black; cursor: default; font-family: Arial; font-size: 13.3333px;
    \\  font-style: normal; font-weight: normal; letter-spacing: normal; line-height: normal;
    \\  text-align: start; text-indent: 0; text-transform: none; word-spacing: normal;
    \\}
    \\input, textarea {
    \\  background-color: white; cursor: text;
    \\  padding-top: 1px; padding-right: 2px; padding-bottom: 1px; padding-left: 2px;
    \\}
    \\input {
    \\  width: 171px; height: 15px;
    \\  border-top-width: 2px; border-right-width: 2px; border-bottom-width: 2px; border-left-width: 2px;
    \\  border-top-style: inset; border-right-style: inset; border-bottom-style: inset; border-left-style: inset;
    \\  border-top-color: rgb(118, 118, 118); border-right-color: rgb(118, 118, 118);
    \\  border-bottom-color: rgb(118, 118, 118); border-left-color: rgb(118, 118, 118);
    \\}
    \\textarea, select {
    \\  border-top-width: 1px; border-right-width: 1px; border-bottom-width: 1px; border-left-width: 1px;
    \\  border-top-style: solid; border-right-style: solid; border-bottom-style: solid; border-left-style: solid;
    \\  border-top-color: rgb(118, 118, 118); border-right-color: rgb(118, 118, 118);
    \\  border-bottom-color: rgb(118, 118, 118); border-left-color: rgb(118, 118, 118);
    \\}
    \\textarea {
    \\  width: 176px; height: 30px; padding-top: 2px; padding-bottom: 2px;
    \\  font-family: monospace; white-space: pre-wrap; overflow-wrap: break-word; overflow-x: auto; overflow-y: auto;
    \\}
    \\select { box-sizing: border-box; align-items: center; background-color: rgb(239, 239, 239); white-space: pre; }
    \\option { padding-right: 2px; padding-bottom: 1px; padding-left: 2px; white-space: nowrap; }
    \\/* Only live choices set :checked. Copies from the parser carry the selected attribute. */
    \\select selectedcontent > option:not(:checked):not([selected]) { display: none; }
    \\optgroup { font-weight: bold; }
    \\button, input[type=button i], input[type=submit i], input[type=reset i] {
    \\  box-sizing: border-box; background-color: rgb(239, 239, 239); cursor: default; text-align: center;
    \\  padding-top: 1px; padding-right: 6px; padding-bottom: 1px; padding-left: 6px;
    \\  border-top-width: 2px; border-right-width: 2px; border-bottom-width: 2px; border-left-width: 2px;
    \\  border-top-style: outset; border-right-style: outset; border-bottom-style: outset; border-left-style: outset;
    \\  border-top-color: black; border-right-color: black; border-bottom-color: black; border-left-color: black;
    \\  width: auto; height: auto; white-space: pre;
    \\}
    \\button { white-space: normal; }
    \\button:disabled, input:disabled, select:disabled, textarea:disabled {
    \\  color: rgb(84, 84, 84); background-color: rgba(239, 239, 239, 0.3); cursor: default;
    \\  border-top-color: rgba(118, 118, 118, 0.3); border-right-color: rgba(118, 118, 118, 0.3);
    \\  border-bottom-color: rgba(118, 118, 118, 0.3); border-left-color: rgba(118, 118, 118, 0.3);
    \\}
    \\button:disabled { color: rgba(16, 16, 16, 0.3); }
    \\input[type=checkbox i], input[type=radio i] {
    \\  box-sizing: border-box; width: 13px; height: 13px; cursor: default; background-color: transparent;
    \\  border-top-style: none; border-right-style: none; border-bottom-style: none; border-left-style: none;
    \\  margin-top: 3px; margin-right: 3px; margin-bottom: 3px; margin-left: 4px;
    \\  padding-top: 0; padding-right: 0; padding-bottom: 0; padding-left: 0;
    \\}
    \\input[type=radio i] { margin-bottom: 0; margin-left: 5px; }
    \\input[type=hidden i] { display: none !important; }
    \\
    \\dialog {
    \\  position: absolute; left: 0; right: 0; width: fit-content; height: fit-content;
    \\  margin-top: auto; margin-right: auto; margin-bottom: auto; margin-left: auto;
    \\  padding-top: 1em; padding-right: 1em; padding-bottom: 1em; padding-left: 1em;
    \\  border-top-width: medium; border-right-width: medium; border-bottom-width: medium; border-left-width: medium;
    \\  border-top-style: solid; border-right-style: solid; border-bottom-style: solid; border-left-style: solid;
    \\  color: black; background-color: white;
    \\}
    \\dialog:not([open]) { display: none; }
    \\[hidden] { display: none; }
;
