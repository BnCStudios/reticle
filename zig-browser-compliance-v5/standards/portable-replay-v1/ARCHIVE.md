# Original input audit

Run `python3 -I archive_status.py /path/to/seed --out /path/to/status.json`
before choosing an original page to replay. This audit reads the exact pinned v1
manifest, never opens a network connection and never invokes either engine. It
reports missing historical pins separately from missing bytes with known pins,
and fails without a report if a supplied object is corrupted or a symlink.
Unchanged documents and CSS objects belong in the local content-addressed seed,
not in Git.

The Dec 13 audit recovered and hash-verified 10/10 exact HTML documents, updating
the original 3/10 document-only seed. Out of 62 unique direct stylesheet URLs,
3 have verified bodies, 20 have historical digests but no matching bodies in
the seed, and 39 lack a historical digest in the pinned inventory. Missing here
does not mean unavailable upstream, and an audited HTML document is not a
rendered site. Bootstrap and Three.js are still the only pages in this seed with
complete direct CSS. The fresh expanded-seed replay preserved all three earlier
controls and added no site or standards credit.

The next scripts-off input recovery target is the original
https://tailwindcss.com/docs/installation/using-vite capture. Its HTML and all
four historical font files have verified hashes; its two directly linked CSS
bodies (654,795 and 2,908 bytes) are still missing. Use the digests from
`seed-manifest.json`. A valid full-page witness will require the original
visible page text and code/section geometry, not merely a non-flat raster.
