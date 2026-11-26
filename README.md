# Yaproq file engine

LibreOffice compiled to WebAssembly, so that Word, Excel, PowerPoint, OpenDocument and RTF files can be turned into
PDFs inside the browser, on the user's own device. Yaproq loads it the first time someone opens an Office file.

This repository holds everything needed to rebuild the engine exactly: the pinned LibreOffice source, the build
patches, the build configuration and the build machine. Every release says which source it was built from.

## What goes in

- **LibreOffice** `libreoffice-24.8.7.2` (commit `e07d0a63a463…`) from the
  [official repository](https://git.libreoffice.org/core). The tag and commit live in [`engine.env`](engine.env),
  and the build stops if the source does not match.
- **Emscripten** 3.1.74, on Ubuntu 24.04 pinned by image digest.
- **Two patches**, applied in order:
  - [`patches/0001-wasm-headless-build.patch`](patches/0001-wasm-headless-build.patch): fixes for a headless
    WebAssembly build. Taken from
    [matbeedotcom/libreoffice-document-converter](https://github.com/matbeedotcom/libreoffice-document-converter)
    (MPL-2.0) with its editor and tooling files removed.
  - [`patches/0002-no-dynamic-execution.patch`](patches/0002-no-dynamic-execution.patch): builds the JavaScript
    glue without `eval` or `Function()`, so the engine runs on pages whose Content-Security-Policy does not allow
    `'unsafe-eval'`.
- **One extra font**, Noto Sans CJK Regular (SIL Open Font License 1.1, pinned by URL and SHA-256 in
  [`engine.env`](engine.env)), for Chinese, Japanese and Korean text, which LibreOffice's bundled fonts do not
  cover. It ships beside the engine; the app places it in the engine's font folder before start-up.
- **Build options** in [`config/autogen.input`](config/autogen.input): no user interface, no Java, no scripting,
  no databases, English only, and `--enable-mpl-subset`, LibreOffice's own switch that leaves out every part not
  licensed under the MPL or a more permissive licence (for example the GPL-only Culmus Hebrew fonts).

## Licence

The engine is LibreOffice, licensed under the [Mozilla Public License 2.0](LICENSE), and so is everything in this
repository. Each release includes LibreOffice's licence and notice files (`licenses.tar.gz`), covering the
third-party libraries and fonts inside it, and a `manifest.json` listing the fonts and the checksum of every file.

"LibreOffice" is a trademark of The Document Foundation. This project is not affiliated with or endorsed by it.

## Building

A build takes several hours and tens of GB of disk. The results are `soffice.wasm`, `soffice.mjs` (an ES module loader), `soffice.data`,
`NotoSansCJK-Regular.ttc`, `manifest.json`, `SHA256SUMS` and the licence files.

**On GitHub:** Actions → *Build engine* → *Run workflow*. Pushing a tag such as `v1.0.0` builds and publishes a
release. The compiler cache is kept between runs, so later builds are faster.

**On your own computer**, with Docker running (give Docker at least 12 GB of memory and 100 GB of disk):

```sh
scripts/local-build.sh                 # results in ./out, log in ./out-build.log
BUILD_JOBS=4 scripts/local-build.sh    # fewer parallel jobs if it runs out of memory
scripts/local-build.sh --clean         # start again from a fresh source checkout
```

## Updating LibreOffice

Change `LO_TAG` and `LO_COMMIT` in `engine.env` (the commit is what
`git ls-remote https://git.libreoffice.org/core refs/tags/<tag>^{}` prints), check the patches still apply, build,
and publish a new release.
