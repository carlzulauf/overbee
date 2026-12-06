`vendor/wterm.js` is `@wterm/dom` bundled once with esbuild, because the package
is many relative imports with lazily imported inline WASM, and digested asset
names break relative imports:

    echo 'export { WTerm } from "@wterm/dom"' > entry.js
    esbuild entry.js --bundle --format=esm --target=es2022 --outfile=vendor/wterm.js

`vendor/terminal.css` is the package's `src/terminal.css`. Versions: @wterm/dom
and @wterm/core 0.5.10.

Its license is `vendor/wterm.LICENSE` (Apache-2.0, shared by @wterm/dom and
@wterm/core, which have no NOTICE file).
