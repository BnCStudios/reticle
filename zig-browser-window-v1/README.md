# zig-browser-window-v1

Shows one `zig-browser-engine-v2` session in a Windows desktop window. Window input and agent
commands go to that same session.

```
zig-browser-window http://127.0.0.1:PORT/PATH [MAX_SECONDS]
```

- Burin's Win32 host paints the engine's software-rendered frame with GDI. This is not a GPU present.
- The page has one CSS pixel per physical client pixel at every display scale. It does not get
  larger on a high-DPI display.
- A frame counts as shown only when a screen capture of the client area equals it byte for byte.
  Window input applies only to the frame that was last confirmed when the input was made. Agent
  commands need a fresh matching capture and the document, revision and node of an observation.
  A refusal is in the `refusal` field of the output line.
- Input for a frame that has not been confirmed yet is refused, not queued. Very fast typing, or a
  page that never stops changing, can therefore lose input.
- A press acts only on the page it was made on, moved on by nothing but the press itself: pointer
  moves with a button held, or the repeats of a key. If anything else changes the page while a button
  or key is held, its release and its repeats are refused until it is pressed again.
- A page that the engine cannot lay out is reported and never ends the program. A new page like that
  is not opened, and `navigation_error` says why. To find out, every page is loaded once in a separate
  engine first, so its scripts run twice; nothing of the first run is kept. If the page on display
  changes into one, `page_error` says why, the window turns white, and only Alt+Left and Alt+Right
  work until the page changes again.
- The `origin` of window input is `os-injected-input` when it carries the tag of this package's input
  process, and `untagged-window-input` otherwise. Another program can inject input without that tag,
  so neither label says that a person made it.
- A page event reports the Shift, Ctrl, Alt and Windows keys held at a pointer or key event. A letter
  or digit pressed with Ctrl or Alt is named by its key when it types no character. Punctuation, or a
  digit with Shift, is then `Unidentified`.
- The server's `Content-Security-Policy` applies as far as the engine supports its directives. The
  engine applies one policy per page, so a page is not opened when its headers hold several, or when it
  has a header and a `<meta>` policy: `navigation_error` is `SeveralSecurityPolicies`. `Set-Cookie` is
  ignored.
- While a page loads, up to 256 inputs wait. Further ones are dropped with a `dropped` line.
- Only `http://127.0.0.1` pages load. Images, external styles and external scripts are not fetched.
- Going back, forward and `location.reload()` show the stored copy of a page and do not ask the server.
- A page is at most 4096 pixels wide and high. The rest of a larger window stays white.
- Standard input is the agent's connection. The program ends when it ends, also right at the start, or
  when a line has more than 4096 bytes. Closing the window by hand ends it with `WindowClosed` and exit
  code 1, after a page that is still loading.

## Steps

- `zig build test` and `zig build fmt-check` work on every host. `test` also compiles the Windows
  programs, which it does not run, and needs the pinned Burin package for them.
- `zig build window` (any host, for Windows) installs the program, an input process and the proof.
- `zig-browser-window-proof WINDOW INPUT REPORT [MIN_IDLE_SECONDS]` needs an unlocked desktop that
  nobody is using. It takes the mouse and keyboard for about a minute and stops when its window loses
  the foreground. Its evidence is OS-injected input and GDI paint, not human testing. It writes a
  JSON report and screen captures next to REPORT.
  Start it from a console that has the foreground and is already visible: a program started in the
  background opens behind other windows, and a console that opens late covers the page. The proof
  then fails, because the frame was never seen.

## Third-party parts

- Burin, commit in `build.zig.zon`, MIT, Copyright (c) 2026 BnC Studios LLC and contributors. Fetched,
  not copied here. The program contains its Win32 host and its library.
- Burin's library embeds outlines from DejaVu Sans Bold without a notice, and they do end up in
  `zig-browser-window.exe`, although nothing on the page uses them. They are under the Bitstream Vera
  and Arev licences (Copyright (c) 2003 Bitstream, Inc.; Copyright (c) 2006 Tavmjong Bah; DejaVu's own
  changes are public domain). Those licences require their notices in every copy, so do not
  distribute the program without
  [the DejaVu licence text](https://github.com/dejavu-fonts/dejavu-fonts/blob/version_2_37/LICENSE).
- Page text uses the engine's built-in 5x7 bitmap glyphs. No font file is loaded for it.
