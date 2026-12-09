# Styled block flow

A small integration of the real sibling cascade and layout kernels. The caller
supplies explicit node metadata, stylesheet text and output buffers. There is
no HTML extraction, inline layout, inheritance, CSS pixel fidelity, or browser
event dispatch.

Use `buildFromSource` to parse and apply a stylesheet, or `build` to reuse a
compiled style program. A matching `display:none` removes the node from both
geometry and hit tests; disabled controls retain geometry but cannot be hit.
Color is retained as an optional RGB value; this module does not paint.
Pass only the written prefix of the output to `hitAction`.

Unspecified display uses ordinary block flow. Visible inline and inline-block
reject explicitly. Unspecified whitespace follows the sibling layout's fixed
ASCII columns and explicit line feeds. Explicit normal accepts already
normalized text without altering byte offsets. Visible pre, pre-wrap and
nowrap reject, rather than silently falling back to block wrapping. Hidden
nodes are not laid out. Invalid styles or capacity failures publish neither
new styled boxes nor lines.

From this directory, on Zig 0.17.1:

```sh
zig fmt --check styled_flow.zig
zig test --dep cascade --dep layout -Mroot=styled_flow.zig \
  -Mcascade=../zig-browser-style/src/cascade.zig \
  -Mlayout=../zig-browser-layout/layout.zig
```
