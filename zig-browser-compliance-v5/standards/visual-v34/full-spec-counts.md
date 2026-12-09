# Full pinned web standards test inventory

These counts cover the pinned suites, not every requirement in the specifications. WPT counts unique manifest test IDs within each runner type, not individual testharness assertions. Test262 counts source files, not expanded strict/non-strict modes. None of these figures is a browser compliance percentage.

| Suite or directory | Test paths | Test variants | Support paths |
|---|---:|---:|---:|
| Entire WPT manifest | 126,489 | 134,325 | 43,707 |
| WPT css/ | 40,039 | 40,514 | 18,795 |
| WPT html/ | 10,699 | 11,453 | 4,679 |
| WPT dom/ | 807 | 871 | 146 |
| Standalone Test262 | 53,832 | Not expanded | 294 JS fixtures + 20 non-JS files |

Entire WPT includes **53,891 vendored Test262** variants, leaving **80,434** other variants. Do not add the vendored copy to the separately pinned standalone suite. The HTML and DOM folders aren't a complete census of every Web API used by websites; the entire WPT row includes the other directories.

## What we actually measured

- **HTML parser:** 62 fixture files, **1,973 records** (1,767 document, 206 fragment). Deduplicated closed lanes compared **1,306** (1,131 document + 175 fragment); **667** not compared. The new inert-input lane adds 19 upstream records. The closed lanes match Chromium in 1,302 cases and upstream in 1,303; the remainder include reference disagreements, not blanket failures. This parser corpus is separate from broad WPT html/ API/rendering coverage.
- **CSS:** **4,716** sealed default-mode cases attempted in Zig; **4,008** have a Chromium observation (1 timed out); **708** enrolled cases still have no Chromium run. **126** pairs agree with the upstream relationship in both engines. Zig outcomes: **4,517** unsupported, **62** mismatch, **134** native relationship matches, **3** uniform/inconclusive. **35,798** CSS variants are outside this sealed default adapter. Smaller named profiles are separate, not blindly added.
- **JavaScript:** **53,832** standalone files, of which **399** matched in the closed standalone Test262 profile and **53,433** remain outside that profile. The separate 14-file exponential/logarithm slice used the WPT-vendored pin and is not added to the 399 at the standalone pin.

## Complete WPT runner types

| Runner type | WPT paths | WPT variants | CSS paths / variants | HTML paths / variants | DOM paths / variants |
|---|---:|---:|---:|---:|---:|
| aamtest | 301 | 301 | 0 / 0 | 0 / 0 | 0 / 0 |
| crashtest | 2,207 | 2,207 | 1,269 / 1,269 | 220 / 220 | 49 / 49 |
| manual | 3,047 | 3,047 | 1,150 / 1,150 | 358 / 358 | 0 / 0 |
| print-reftest | 460 | 460 | 420 / 420 | 17 / 17 | 0 / 0 |
| reftest | 29,578 | 29,952 | 26,184 / 26,553 | 1,565 / 1,565 | 5 / 5 |
| support | 43,707 | 0 | 18,795 / 0 | 4,679 / 0 | 146 / 0 |
| test262 | 53,891 | 53,891 | 0 / 0 | 0 / 0 | 0 / 0 |
| testharness | 33,588 | 41,050 | 8,306 / 8,412 | 8,539 / 9,293 | 753 / 817 |
| visual | 2,714 | 2,714 | 2,710 / 2,710 | 0 / 0 | 0 / 0 |
| wdspec | 703 | 703 | 0 / 0 | 0 / 0 | 0 / 0 |

## Standalone Test262 by top-level group

| Group | Standalone files | JS fixtures |
|---|---:|---:|
| annexB | 1,086 | 0 |
| built-ins | 23,897 | 3 |
| harness | 117 | 0 |
| intl402 | 3,413 | 0 |
| language | 23,832 | 283 |
| staging | 1,487 | 8 |

## CSS module directories

| Directory | Test paths | Variants | Support |
|---|---:|---:|---:|
| (root files) | 0 | 0 | 2 |
| CSS1 | 1 | 1 | 4 |
| CSS2 | 9,285 | 9,285 | 3,707 |
| WOFF2 | 300 | 300 | 609 |
| compositing | 89 | 89 | 82 |
| css-align | 317 | 317 | 54 |
| css-anchor-position | 565 | 565 | 156 |
| css-animations | 285 | 286 | 38 |
| css-backgrounds | 699 | 713 | 458 |
| css-borders | 496 | 608 | 270 |
| css-box | 95 | 95 | 10 |
| css-break | 1,399 | 1,399 | 240 |
| css-cascade | 157 | 171 | 28 |
| css-color | 398 | 398 | 170 |
| css-color-adjust | 42 | 42 | 29 |
| css-color-hdr | 25 | 25 | 4 |
| css-conditional | 481 | 481 | 43 |
| css-contain | 623 | 623 | 247 |
| css-content | 84 | 84 | 60 |
| css-counter-styles | 278 | 278 | 263 |
| css-device-adapt | 7 | 7 | 1 |
| css-display | 369 | 369 | 73 |
| css-easing | 15 | 15 | 3 |
| css-env | 13 | 13 | 2 |
| css-exclusions | 12 | 12 | 6 |
| css-flexbox | 1,487 | 1,487 | 602 |
| css-font-loading | 40 | 40 | 14 |
| css-fonts | 584 | 584 | 1,955 |
| css-forced-color-adjust | 4 | 4 | 2 |
| css-forms | 26 | 26 | 14 |
| css-gaps | 676 | 676 | 529 |
| css-gcpm | 20 | 20 | 1 |
| css-grid | 2,658 | 2,658 | 1,266 |
| css-highlight-api | 144 | 144 | 83 |
| css-image-animation | 23 | 23 | 23 |
| css-images | 555 | 555 | 386 |
| css-inline | 283 | 455 | 196 |
| css-layout-api | 154 | 154 | 32 |
| css-link-params | 9 | 9 | 0 |
| css-lists | 262 | 262 | 175 |
| css-logical | 92 | 92 | 11 |
| css-masking | 598 | 600 | 283 |
| css-mixins | 68 | 68 | 11 |
| css-motion-path | 1 | 1 | 0 |
| css-multicol | 733 | 733 | 263 |
| css-namespaces | 24 | 24 | 16 |
| css-navigation | 27 | 27 | 4 |
| css-nesting | 47 | 47 | 11 |
| css-overflow | 1,067 | 1,067 | 506 |
| css-overscroll-behavior | 12 | 12 | 3 |
| css-page | 285 | 285 | 245 |
| css-paint-api | 120 | 120 | 62 |
| css-painting | 1 | 1 | 1 |
| css-parser-api | 1 | 1 | 1 |
| css-position | 410 | 410 | 117 |
| css-properties-values-api | 126 | 126 | 12 |
| css-pseudo | 378 | 378 | 243 |
| css-rhythm | 35 | 35 | 2 |
| css-round-display | 15 | 15 | 1 |
| css-ruby | 188 | 188 | 129 |
| css-scroll-anchoring | 86 | 86 | 9 |
| css-scroll-snap | 226 | 232 | 36 |
| css-scrollbars | 58 | 58 | 54 |
| css-shadow | 217 | 217 | 23 |
| css-shapes | 399 | 399 | 214 |
| css-size-adjust | 5 | 5 | 2 |
| css-sizing | 850 | 889 | 189 |
| css-speech | 11 | 11 | 2 |
| css-style-attr | 16 | 16 | 42 |
| css-syntax | 54 | 54 | 27 |
| css-tables | 363 | 363 | 105 |
| css-text | 2,045 | 2,118 | 1,176 |
| css-text-decor | 475 | 475 | 270 |
| css-transforms | 944 | 944 | 381 |
| css-transitions | 206 | 206 | 61 |
| css-typed-om | 379 | 412 | 10 |
| css-ui | 1,319 | 1,320 | 346 |
| css-values | 551 | 551 | 175 |
| css-variables | 252 | 252 | 29 |
| css-view-transitions | 562 | 568 | 289 |
| css-viewport | 156 | 156 | 103 |
| css-will-change | 53 | 53 | 18 |
| css-writing-modes | 1,409 | 1,409 | 666 |
| css-zoom | 1 | 1 | 0 |
| cssom | 307 | 307 | 61 |
| cssom-view | 255 | 255 | 65 |
| fetching | 1 | 1 | 3 |
| fill-stroke | 11 | 11 | 3 |
| filter-effects | 455 | 456 | 310 |
| geometry | 30 | 31 | 3 |
| mediaqueries | 100 | 100 | 19 |
| motion | 158 | 158 | 68 |
| printing | 42 | 42 | 19 |
| reference | 3 | 3 | 22 |
| selectors | 852 | 852 | 176 |
| support | 0 | 0 | 61 |

## HTML module directories

| Directory | Test paths | Variants | Support |
|---|---:|---:|---:|
| (root files) | 0 | 0 | 2 |
| anonymous-iframe | 18 | 32 | 6 |
| browsers | 829 | 881 | 521 |
| canvas | 4,128 | 4,133 | 883 |
| capability-delegation | 7 | 7 | 2 |
| cross-origin-embedder-policy | 80 | 111 | 91 |
| cross-origin-opener-policy | 118 | 164 | 82 |
| document-isolation-policy | 49 | 62 | 27 |
| dom | 376 | 393 | 163 |
| editing | 360 | 468 | 702 |
| iana | 0 | 0 | 6 |
| infrastructure | 70 | 160 | 84 |
| interaction | 216 | 217 | 23 |
| links | 16 | 16 | 13 |
| meta | 1 | 1 | 4 |
| obsolete | 27 | 27 | 6 |
| rendering | 542 | 542 | 305 |
| resources | 0 | 0 | 1 |
| semantics | 3,156 | 3,323 | 1,238 |
| syntax | 270 | 440 | 362 |
| the-xhtml-syntax | 15 | 15 | 6 |
| tools | 0 | 0 | 2 |
| user-activation | 55 | 72 | 14 |
| webappapis | 366 | 389 | 136 |

## All WPT directories

| Directory | Test paths | Variants | Support |
|---|---:|---:|---:|
| (all WPT) | 126,489 | 134,325 | 43,707 |
| (root files) | 0 | 0 | 14 |
| .github | 0 | 0 | 17 |
| .well-known | 0 | 0 | 10 |
| FileAPI | 88 | 128 | 30 |
| IndexedDB | 230 | 820 | 22 |
| WebCryptoAPI | 138 | 340 | 80 |
| accelerometer | 13 | 13 | 6 |
| accessibility | 60 | 60 | 1 |
| accname | 181 | 181 | 5 |
| acid | 3 | 3 | 29 |
| ai | 200 | 200 | 15 |
| ambient-light | 10 | 10 | 6 |
| animation-worklet | 38 | 39 | 12 |
| annotation-model | 7 | 7 | 283 |
| annotation-protocol | 1 | 1 | 57 |
| annotation-vocab | 6 | 6 | 4 |
| apng | 2 | 2 | 2 |
| appmanifest | 60 | 60 | 201 |
| aria | 2 | 2 | 1 |
| audio-output | 11 | 11 | 1 |
| audio-session | 3 | 3 | 0 |
| autoplay-policy-detection | 3 | 3 | 1 |
| avif | 2 | 2 | 5 |
| background-fetch | 13 | 16 | 12 |
| background-sync | 2 | 3 | 3 |
| badging | 5 | 8 | 4 |
| battery-status | 22 | 22 | 8 |
| beacon | 16 | 17 | 8 |
| bluetooth | 158 | 158 | 32 |
| captured-mouse-events | 5 | 5 | 1 |
| clear-site-data | 15 | 15 | 18 |
| client-hints | 132 | 132 | 146 |
| clipboard-apis | 62 | 65 | 18 |
| close-watcher | 53 | 70 | 6 |
| common | 0 | 0 | 107 |
| compat | 48 | 48 | 30 |
| compression | 20 | 78 | 9 |
| compute-pressure | 25 | 45 | 12 |
| conformance-checkers | 0 | 0 | 4,429 |
| connection-allowlist | 91 | 91 | 129 |
| console | 13 | 20 | 3 |
| contacts | 1 | 1 | 4 |
| container-timing | 51 | 51 | 5 |
| content-dpr | 6 | 6 | 9 |
| content-index | 2 | 5 | 4 |
| content-security-policy | 939 | 982 | 575 |
| contenteditable | 6 | 6 | 3 |
| cookies | 89 | 89 | 91 |
| cookiestore | 56 | 76 | 12 |
| core-aam | 361 | 361 | 15 |
| cors | 26 | 27 | 19 |
| cpu-performance | 1 | 1 | 1 |
| credential-management | 16 | 16 | 14 |
| css | 40,039 | 40,514 | 18,795 |
| cssom | 2 | 2 | 0 |
| custom-elements | 235 | 235 | 23 |
| delegated-ink | 5 | 5 | 1 |
| density-size-correction | 22 | 22 | 23 |
| deprecation-reporting | 1 | 2 | 2 |
| device-bound-session-credentials | 34 | 34 | 24 |
| device-memory | 2 | 4 | 2 |
| device-posture | 5 | 5 | 3 |
| digital-credentials | 34 | 35 | 21 |
| direct-sockets | 5 | 5 | 9 |
| docs | 0 | 0 | 87 |
| document-picture-in-picture | 24 | 24 | 4 |
| document-policy | 10 | 10 | 17 |
| dom | 807 | 871 | 146 |
| domparsing | 101 | 101 | 18 |
| domxpath | 37 | 37 | 7 |
| dpub-aam | 40 | 40 | 3 |
| dpub-aria | 1 | 1 | 3 |
| ecmascript | 2 | 2 | 1 |
| editing | 365 | 904 | 51 |
| element-timing | 53 | 53 | 17 |
| encoding | 159 | 1,349 | 185 |
| encoding-detection | 75 | 75 | 33 |
| encrypted-media | 100 | 100 | 74 |
| entries-api | 21 | 21 | 13 |
| event-timing | 75 | 78 | 5 |
| eventsource | 67 | 109 | 32 |
| eyedropper | 2 | 2 | 5 |
| fedcm | 82 | 82 | 114 |
| fenced-frame | 9 | 9 | 171 |
| fetch | 504 | 969 | 571 |
| file-system-access | 34 | 39 | 8 |
| focus | 43 | 43 | 72 |
| font-access | 12 | 12 | 8 |
| fonts | 0 | 0 | 215 |
| forced-colors-mode | 67 | 67 | 55 |
| fs | 45 | 103 | 48 |
| fullscreen | 103 | 103 | 16 |
| gamepad | 13 | 13 | 3 |
| generic-sensor | 3 | 3 | 7 |
| geolocation | 24 | 24 | 8 |
| geolocation-sensor | 1 | 1 | 1 |
| gif | 1 | 1 | 3 |
| gpc | 4 | 7 | 5 |
| graphics-aam | 6 | 6 | 1 |
| graphics-aria | 1 | 1 | 1 |
| gyroscope | 10 | 10 | 6 |
| hr-time | 18 | 23 | 18 |
| hsts | 1 | 1 | 3 |
| html | 10,699 | 11,453 | 4,679 |
| html-aam | 150 | 150 | 5 |
| html-longdesc | 23 | 23 | 9 |
| html-media-capture | 15 | 15 | 3 |
| html-ruby-extensions | 84 | 84 | 110 |
| https-upgrades | 6 | 6 | 3 |
| idle-detection | 12 | 12 | 8 |
| imagebitmap-renderingcontext | 14 | 14 | 2 |
| images | 0 | 0 | 91 |
| import-maps | 49 | 59 | 47 |
| inert | 29 | 29 | 3 |
| infrastructure | 192 | 220 | 180 |
| input-device-capabilities | 3 | 3 | 3 |
| input-events | 28 | 35 | 3 |
| installedapp | 2 | 2 | 3 |
| interfaces | 0 | 0 | 364 |
| intersection-observer | 168 | 168 | 29 |
| intervention-reporting | 1 | 2 | 1 |
| is-input-pending | 12 | 12 | 6 |
| jpegxl | 68 | 68 | 146 |
| js | 26 | 35 | 6 |
| js-self-profiling | 28 | 28 | 20 |
| keyboard-lock | 7 | 7 | 3 |
| keyboard-map | 8 | 8 | 4 |
| largest-contentful-paint | 75 | 75 | 9 |
| layout-instability | 83 | 83 | 5 |
| loading | 53 | 53 | 65 |
| long-animation-frame | 57 | 57 | 34 |
| longtask-timing | 22 | 22 | 9 |
| magnetometer | 10 | 10 | 6 |
| managed | 2 | 2 | 2 |
| mathml | 629 | 635 | 299 |
| mathml-aam | 4 | 4 | 1 |
| measure-memory | 16 | 16 | 35 |
| media | 0 | 0 | 40 |
| media-capabilities | 7 | 12 | 3 |
| media-playback-quality | 1 | 1 | 2 |
| media-source | 98 | 99 | 89 |
| mediacapture-extensions | 13 | 13 | 3 |
| mediacapture-fromelement | 12 | 12 | 2 |
| mediacapture-handle | 1 | 1 | 0 |
| mediacapture-image | 24 | 24 | 2 |
| mediacapture-insertable-streams | 20 | 20 | 8 |
| mediacapture-record | 21 | 120 | 5 |
| mediacapture-region | 1 | 1 | 1 |
| mediacapture-streams | 62 | 62 | 15 |
| mediasession | 9 | 9 | 5 |
| merchant-validation | 4 | 4 | 1 |
| mimesniff | 6 | 7 | 28 |
| mixed-content | 389 | 389 | 144 |
| mst-content-hint | 4 | 4 | 1 |
| nav-tracking-mitigations | 2 | 2 | 8 |
| navigation-api | 497 | 538 | 50 |
| navigation-timing | 62 | 62 | 25 |
| netinfo | 2 | 3 | 2 |
| network-error-logging | 12 | 12 | 17 |
| notifications | 38 | 42 | 19 |
| old-tests | 15 | 15 | 5 |
| orientation-event | 39 | 39 | 3 |
| orientation-sensor | 16 | 16 | 10 |
| page-lifecycle | 6 | 6 | 10 |
| page-visibility | 13 | 13 | 10 |
| paint-timing | 59 | 59 | 8 |
| payment-method-basic-card | 6 | 6 | 1 |
| payment-method-id | 1 | 1 | 2 |
| payment-method-manifest | 11 | 11 | 8 |
| payment-request | 68 | 68 | 8 |
| performance-timeline | 53 | 76 | 19 |
| periodic-background-sync | 2 | 3 | 3 |
| permissions | 15 | 19 | 5 |
| permissions-policy | 125 | 131 | 136 |
| permissions-request | 1 | 2 | 1 |
| permissions-revoke | 1 | 2 | 1 |
| picture-in-picture | 18 | 18 | 6 |
| png | 73 | 73 | 475 |
| pointerevents | 197 | 271 | 21 |
| pointerlock | 26 | 27 | 3 |
| preload | 75 | 90 | 65 |
| presentation-api | 37 | 37 | 24 |
| print | 1 | 1 | 1 |
| private-click-measurement | 1 | 1 | 1 |
| proximity | 4 | 4 | 1 |
| push-api | 11 | 18 | 14 |
| quirks | 59 | 59 | 23 |
| referrer-policy | 1,483 | 1,483 | 382 |
| remote-playback | 18 | 18 | 5 |
| reporting | 30 | 34 | 35 |
| requestidlecallback | 21 | 21 | 5 |
| resize-observer | 41 | 41 | 10 |
| resource-timing | 157 | 176 | 146 |
| resources | 0 | 0 | 175 |
| sanitizer-api | 49 | 51 | 14 |
| savedata | 1 | 2 | 2 |
| scheduler | 39 | 118 | 4 |
| screen-capture | 15 | 15 | 3 |
| screen-details | 3 | 3 | 2 |
| screen-orientation | 16 | 16 | 7 |
| screen-wake-lock | 18 | 19 | 7 |
| scroll-animations | 293 | 293 | 31 |
| scroll-performance-timing | 1 | 1 | 0 |
| scroll-to-text-fragment | 27 | 39 | 39 |
| secure-contexts | 13 | 13 | 15 |
| secure-payment-confirmation | 20 | 20 | 8 |
| selection | 197 | 242 | 27 |
| serial | 14 | 15 | 10 |
| server-timing | 9 | 10 | 184 |
| service-workers | 305 | 342 | 500 |
| shadow-dom | 424 | 424 | 51 |
| shape-detection | 25 | 28 | 42 |
| signed-exchange | 60 | 60 | 69 |
| soft-navigation-heuristics | 96 | 96 | 11 |
| speculation-rules | 214 | 551 | 218 |
| speech-api | 26 | 26 | 3 |
| storage | 28 | 57 | 14 |
| storage-access-api | 42 | 42 | 38 |
| streams | 102 | 319 | 30 |
| subapps | 8 | 8 | 3 |
| subresource-integrity | 26 | 39 | 23 |
| svg | 2,125 | 2,125 | 573 |
| svg-aam | 7 | 7 | 1 |
| third_party | 53,871 | 53,871 | 319 |
| timing-entrytypes-registry | 2 | 3 | 2 |
| tools | 0 | 0 | 2,878 |
| touch-events | 17 | 17 | 4 |
| trust-tokens | 3 | 3 | 2 |
| trusted-types | 237 | 251 | 111 |
| ua-client-hints | 2 | 4 | 2 |
| uievents | 77 | 82 | 75 |
| upgrade-insecure-requests | 195 | 195 | 58 |
| url | 35 | 79 | 15 |
| urlpattern | 9 | 30 | 8 |
| user-timing | 38 | 61 | 5 |
| vibration | 14 | 14 | 2 |
| video-rvfc | 8 | 8 | 3 |
| viewport | 1 | 1 | 2 |
| viewport-segments | 3 | 3 | 3 |
| virtual-keyboard | 5 | 5 | 4 |
| visual-viewport | 31 | 31 | 4 |
| wai-aria | 268 | 268 | 8 |
| wasm | 414 | 628 | 442 |
| web-animations | 208 | 208 | 38 |
| web-based-payment-handler | 16 | 19 | 23 |
| web-bundle | 29 | 29 | 89 |
| web-extensions | 7 | 7 | 15 |
| web-install | 5 | 5 | 3 |
| web-locks | 35 | 91 | 13 |
| web-monetization | 1 | 1 | 1 |
| web-nfc | 15 | 15 | 5 |
| web-otp | 1 | 1 | 2 |
| web-share | 30 | 30 | 6 |
| webaudio | 316 | 361 | 124 |
| webauthn | 57 | 57 | 6 |
| webcodecs | 98 | 365 | 74 |
| webdriver | 703 | 703 | 334 |
| webgl | 28 | 29 | 4 |
| webgpu | 0 | 0 | 4 |
| webhid | 5 | 6 | 6 |
| webidl | 46 | 63 | 7 |
| webmcp | 90 | 90 | 11 |
| webmessaging | 140 | 170 | 35 |
| webmidi | 1 | 1 | 2 |
| webnn | 197 | 625 | 15 |
| webrtc | 237 | 271 | 36 |
| webrtc-encoded-transform | 41 | 42 | 29 |
| webrtc-extensions | 14 | 14 | 3 |
| webrtc-ice | 1 | 1 | 2 |
| webrtc-identity | 4 | 4 | 2 |
| webrtc-priority | 2 | 2 | 1 |
| webrtc-stats | 11 | 11 | 3 |
| webrtc-svc | 5 | 5 | 2 |
| websockets | 216 | 800 | 56 |
| webstorage | 56 | 56 | 29 |
| webtransport | 47 | 155 | 22 |
| webusb | 37 | 54 | 15 |
| webvtt | 329 | 329 | 510 |
| webxr | 184 | 184 | 35 |
| window-management | 6 | 6 | 4 |
| workers | 300 | 340 | 312 |
| worklets | 21 | 22 | 36 |
| x-frame-options | 6 | 6 | 6 |
| xhr | 338 | 450 | 122 |
| xml | 34 | 34 | 37 |

## Provenance

- [Web Platform Tests manifest process](https://web-platform-tests.org/running-tests/custom-runner.html). WPT pin: 87fa1c988337be8a0629c8f78d7a89c8d29d8c32. All test entry Git blob IDs match the manifest; 17 manifest entries in third-party tool support were missing or differed (listed in the JSON).
- [TC39 Test262](https://github.com/tc39/test262). Standalone pin: 169bb1606b2fa39589677883e833eb5ebf210cd9.
- The companion full-suite-census.json preserves all counts and their classification, including the raw scope boundaries.
