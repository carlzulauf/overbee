# Terminal emulators

Each directory is one emulator, and nothing outside its own directory names it
(`spec/emulators_spec.rb` enforces that). Delete a directory to remove one; add
one with these files to try another:

- `emulator.yml`: the `label` shown in the switcher
- `importmap.rb`: pins `emulators/<id>/adapter` and anything it imports
- `adapter.js`: exports `mount(element, options)`, resolving to the contract below
- `adapter.css`: its styles, importing anything vendored
- `vendor/`: pinned third-party code

```js
export async function mount(element, { fontSize, fontFamily, theme }) {
  return {
    write(bytes) {},       // Uint8Array from the PTY
    onInput(callback) {},  // keyboard, paste and mouse input, as a string or Uint8Array
    onResize(callback) {}, // ({ cols, rows }) whenever the grid changes
    fit() {},              // recalculates the grid, returning { cols, rows }
    focus() {},
    setFontSize(px) {},
  }
}
```
