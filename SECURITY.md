# Security Policy

`BnCStudios/reticle` is released under the [MIT License](LICENSE).

## Supported versions

| Version | Security fixes |
|---|---|
| the latest release | yes, as a new release |
| the latest commit on `main` | yes |
| older releases and commits | no |

Before 1.0 there is one line of releases. A fix goes to `main` first and then into a new patch release, such as 0.1.1
after 0.1.0. It is not carried back to older versions, so stay on the latest one: the installers fetch it when they
run again. Each fixed vulnerability gets an advisory at
<https://github.com/BnCStudios/reticle/security/advisories> that names the versions with it and the first one without.

Until the first release is published, only `main` is supported.

## Reporting a vulnerability

Report vulnerabilities privately at
<https://github.com/BnCStudios/reticle/security/advisories/new>.
Do not open a public issue, pull request or discussion for them.

Please include:

- the version that `reticle version` prints or the commit, and your operating system; if you built it yourself, also
  your Zig version
- the affected package, for example `reticle-net`
- the smallest page, request or command that shows the problem
- what an attacker gains from it

Please keep the details private until a fix is available.

## What counts

A page must not get more than the web gives it: files, private servers, or cookies and data of another origin, a client's
session, or code that runs outside of the JavaScript engine. A web page or a server on the network must not get into
`reticle serve` or `reticle mcp`. An archive must not be installed when its SHA-256 is wrong.

These are known and not vulnerabilities:

- A client that may connect to `reticle serve` can read files and reach every server that the user can.
- All pages share one process, and no sandbox of the operating system is around it. An error that lets a page break
  out of the engine is a vulnerability all the same.
- `SHA256SUMS` comes from the same release as the archives. It finds damaged downloads, not a replaced release.
- A page can be slow or stay incomplete. A page that ends the program is a bug, and a public issue is fine for it unless
  memory is corrupted.
