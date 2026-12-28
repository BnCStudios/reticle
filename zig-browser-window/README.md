# zig-browser-window

Shows one `zig-browser-engine` session in a Windows desktop window. Window input and agent
commands go to that same session.

```
zig-browser-window ADDRESS [MAX_SECONDS]
```

An address is what a person types: `https://example.org/`, `example.org`, or the path of a file.
[`zig-browser-host`](../zig-browser-host/src/root.zig) loads the page and everything that it asks for,
and says there which servers and files it may reach.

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
- A page that the engine cannot lay out is reported and never ends the program. `page_error` says why,
  the window turns white, and only Alt+Left and Alt+Right work until the page changes again.
- The page on display goes on and takes input while the next document is on its way. That one shows up
  later in a `timer` line, and so does `navigation_error` when it does not come. Alt+Left and Alt+Right
  end the way there.
- The `origin` of window input is `os-injected-input` when it carries the tag of this package's input
  process, and `untagged-window-input` otherwise. Another program can inject input without that tag,
  so neither label says that a person made it.
- A page event reports the Shift, Ctrl, Alt and Windows keys held at a pointer or key event. A letter
  or digit pressed with Ctrl or Alt is named by its key when it types no character. Punctuation, or a
  digit with Shift, is then `Unidentified`.
- Ctrl+C, Ctrl+X and Ctrl+V in a page use the Windows clipboard, for text only. An agent has a
  clipboard of its own and cannot read what a person copied.
- Cookies and stored data last as long as the program.
- A document that needs a script or style sheet of a server waits for it, and up to 256 inputs wait as
  well. Further ones are dropped with a `dropped` line.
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
  [the DejaVu licence text](LICENSE-dejavu.txt).
- Page text uses the engine's built-in 5x7 bitmap glyphs. No font file is loaded for it.
