# Bounded archive receipts for future exact replay
The older capture saved the top-level documents but did not preserve all
subresource bodies. This opt-in test helper consumes an already-approved
decoded HTTP body stream. It does not fetch requests, use credentials, or
attach itself to the existing capture tool. It records only exact
allowlisted URLs with status, MIME, byte length, digest, and state.
Individually limited local body storage and the sorted manifest make
missing/over-limit bodies explicit rather than replaceable by live URLs.

The local-only POSIX reader requires a separately recorded pin for all
identity fields. It does not trust paths supplied by the manifest and
does not follow symbolic links or fall back to network. Verify with
`python -B -m unittest -v` in this directory. The authored tests include
HTTP capture on loopback, followed by replay with the server stopped.
This does not restore any missing older assets or change page counts.
