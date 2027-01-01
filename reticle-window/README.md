# reticle-window

A web browser for Linux (Wayland), macOS and Windows on `reticle-engine`. The same program can show one page
that an agent shares with the desktop.

```
reticle-window [ADDRESS] [MAX_SECONDS] [--profile DIR | --ephemeral] [--human | --agent] [--user-agent UA]
```

An address is what a person types: `https://example.org/`, `example.org`, or the path of a file.
[`reticle-host`](../reticle-host/src/root.zig) loads the page and everything that it asks for,
and says there which servers and files it may reach. With an address and a pipe or file as standard input, or
with `--agent`, the program is the [agent window](#the-agent-window). Otherwise it is the browser. `MAX_SECONDS`
ends it with exit code 3.

## The browser

| | Linux, Windows | macOS |
|---|---|---|
| New, close, reopen a tab | Ctrl+T, Ctrl+W, Ctrl+Shift+T | Cmd |
| Next, previous tab | Ctrl+Tab, Ctrl+Shift+Tab, Ctrl+Page Down and Up | also Cmd+Shift+] and [ |
| Tab 1 to 8, last tab | Ctrl+1 to 8, Ctrl+9 | Cmd |
| Address or search | Ctrl+L, Alt+D | Cmd+L |
| Back, forward | Alt+Left, Alt+Right, side buttons of the mouse | Cmd+[, Cmd+] |
| Reload, stop | Ctrl+R or F5, Esc | Cmd+R or F5, Esc |
| Find, next, previous | Ctrl+F, Enter or F3, Shift+Enter | Cmd+F, also Cmd+G |
| Zoom | Ctrl and +, -, 0 or the wheel | Cmd |
| Quit | Ctrl+Q | Cmd+Q |

- A middle click or Ctrl+click opens a link in a tab behind this one, with Shift in front. A middle click on
  a tab closes it.
- What is typed as an address and is none is searched for with DuckDuckGo. Only an absolute path is a file
  there. `localhost`, IP addresses, `name:port` and names that end in `.local` get `http`, all others `https`.
- Input waits in a queue and goes to the page that is there when its turn comes. None of it is refused or
  lost while a page loads, changes or is busy. The queue holds 65,536 events, about 3 MB. When a page is stuck
  for longer than that, the window holds back for 0.1 seconds and then drops keys and clicks, and the bar says
  how many. Closing the window, Esc and the keys that close a tab or quit still work then.
- The page is laid out for the size of the window divided by the scale of the screen and the zoom, and painted
  at that scale, so text is sharp.
- Tabs with their zoom, cookies that have a date, and local storage are kept in the profile: in
  `$XDG_CONFIG_HOME/reticle` or `~/.config/reticle`, `~/Library/Application Support/Reticle`, or
  `%LOCALAPPDATA%\Reticle`. Tabs are written about two seconds after a change, the rest every 30 seconds and at
  the end. Each file replaces the old one only once it is complete on the disk, and only if it is small enough
  to be read again: less than 8 MiB of tabs and 17 MiB of the rest. One that cannot be read is renamed to
  `*.unreadable`, then `*.unreadable-2` and so on up to 10. Until that works, that file is not written.
  A tab loads when it is looked at.
- One browser at a time has a profile. A second one says so on standard error and keeps nothing.
- Files that are no pages go to `~/Downloads`, `$XDG_DOWNLOAD_DIR` or `%USERPROFILE%\Downloads`.
- When a script does not let go for a second, Esc or closing the tab ends it.
- To servers and to `navigator.userAgent` it is `Reticle/0.1` and the system, and no other browser. To scripts,
  `navigator.webdriver` is `false` here, as a person has the browser, and `true` in the agent window.
- Some sites have nothing for a browser that they do not know. Compat mode tells one origin that this is the
  Chrome that Reticle is compared with, and `Reticle`. It turns itself on when the answer to a `GET` for a page
  is 403, 406 or a page that asks for another browser, and then asks once more. That is a guess from the
  status and the first words of the page, so it can be wrong.
- The light at the right end of the address is amber with the word "Compat" while the site is in compat mode,
  and an empty circle otherwise. A click turns the mode on or off and loads the page again. What a person has
  turned off does not turn itself on again. The profile keeps both in `compat.json`.
- `--user-agent` is for all sites, and turns compat mode off. The agent window keeps the name that other
  programs on `reticle-host` have, unless it gets one too.
- A move of the pointer paints nothing unless the page or the bar looks different afterwards.
- The program's own bar is an HTML page in an engine that loads nothing and runs no script.

What it cannot do yet:

- `alert`, `confirm` and `prompt` are dismissed at once, and files cannot be chosen for a form.
- Pages get no `:hover`. `autofocus` does nothing.
- All pages share one thread. A page that waits for a script of a slow server holds up the others and the bar,
  though no input is lost.
- Names of servers with letters beyond ASCII are searched for unless they are typed as `xn--`.
- A tab that was closed or restored comes back with its last page, not with its history.
- Linux: Wayland only. Text of more than 4 KB is neither copied nor pasted, which is what Burin's host takes.
- macOS: Burin's host paints in points, so a Retina screen shows enlarged pixels.

## The agent window

Window input and agent commands go to one session.

- The engine renders in software. Burin's host shows the frame with GDI, Wayland shared memory or Metal.
- The page has one CSS pixel per physical client pixel at every display scale. It does not get
  larger on a high-DPI display.
- On Windows a frame counts as shown only when a screen capture of the client area equals it byte for byte.
  Agent commands need a fresh matching capture and the document, revision and node of an observation.
  A refusal is in the `refusal` field of the output line.
- Linux and macOS let no program capture the screen unasked, so nothing says whether another window covers
  the page. There every agent command is refused with `frame_not_visible`, also `observe`, and the window
  takes input from the desktop only. A `painted` line comes in place of `shown`, with no `capture_sha256`.
- Window input applies only to the frame that was last confirmed when the input was made. On Linux and macOS
  that is the frame that the host has painted.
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
- A page event reports the Shift, Ctrl, Alt and Windows or Command keys held at a pointer or key event. A letter
  or digit pressed with Ctrl or Alt is named by its key when it types no character. Punctuation, or a
  digit with Shift, is then `Unidentified`.
- Ctrl+C, Ctrl+X and Ctrl+V in a page use the clipboard of the system, for text only. An agent has a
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

- `zig build test` and `zig build fmt-check` work on every host. `test` also compiles the program for this
  system and the Windows programs, which it does not run, and needs the pinned Burin package for them.
  `zig build unit` runs only the tests, and `-Dtest-filter=TEXT` some of them.
- `zig build check -Dtarget=aarch64-macos` finds compile errors for a Mac without its SDK. The program for a
  Mac has to be built on one.
- `zig build window` installs the program for the target. For Windows it also installs an input process and
  the proof. A Linux program needs `libwayland-client`, `libwayland-cursor` and `libxkbcommon` when it runs.
- `reticle-window-proof WINDOW INPUT REPORT [MIN_IDLE_SECONDS]` needs an unlocked desktop that
  nobody is using. It takes the mouse and keyboard for about a minute and stops when its window loses
  the foreground. Its evidence is OS-injected input and GDI paint, not human testing. It writes a
  JSON report and screen captures next to REPORT.
  Start it from a console that has the foreground and is already visible: a program started in the
  background opens behind other windows, and a console that opens late covers the page. The proof
  then fails, because the frame was never seen.

## Third-party parts

- Burin, commit in `build.zig.zon`, MIT, Copyright (c) 2026 BnC Studios LLC and contributors. Fetched,
  not copied here. The program contains its host for the system and its library.
- Burin's library embeds outlines from DejaVu Sans Bold without a notice, and they do end up in
  the program, although nothing on the page uses them. They are under the Bitstream Vera
  and Arev licences (Copyright (c) 2003 Bitstream, Inc.; Copyright (c) 2006 Tavmjong Bah; DejaVu's own
  changes are public domain). Those licences require their notices in every copy, so do not
  distribute the program without
  [the DejaVu licence text](LICENSE-dejavu.txt).
- Page text uses the fonts of the computer. The program brings none for it.
