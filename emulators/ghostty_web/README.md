`vendor/ghostty-web.js` is `dist/ghostty-web.js` from ghostty-web 0.4.0, which
has its WASM inlined.

Its one dynamic `import("./__vite-browser-external-*.js")`, a Node-only stub with
nothing in it, is replaced with `Promise.resolve({ default: {} })` so the browser
doesn't request a file that doesn't exist.

Its licenses are `vendor/ghostty-web.LICENSE` (MIT, Coder) and, for the
inlined libghostty WASM, `vendor/ghostty.LICENSE` (MIT, Ghostty).
