// downloads.js: node --test desktop/test (the flake's checks.desktop)
const { test } = require("node:test")
const assert = require("node:assert/strict")
const fs = require("node:fs")
const os = require("node:os")
const path = require("node:path")
const { Downloads, LIMIT, freePath, tilde } = require("../downloads")

const home = os.homedir()

// Downloads kept in a file of their own, gone after the test
function withDownloads(callback, { saved } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "overbee-desktop-downloads-"))
  const file = path.join(dir, "downloads.json")
  if (saved !== undefined) fs.writeFileSync(file, typeof saved === "string" ? saved : JSON.stringify(saved))
  let changes = 0
  try {
    const downloads = new Downloads({ file, onChange: () => { changes += 1 } })
    return callback(downloads, { file, dir, changes: () => changes })
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
}

const read = (file) => JSON.parse(fs.readFileSync(file, "utf8"))

test("starts empty, with no file, or one that isn't JSON", () => {
  for (const saved of [undefined, "not json", "null", "[]"]) {
    withDownloads((downloads) => {
      assert.deepEqual(downloads.items, [])
      assert.equal(downloads.folder, null)
      assert.equal(downloads.unseen, false)
      assert.deepEqual(downloads.summary(), { count: 0, active: 0, progress: null, unseen: false })
    }, { saved })
  }
})

test("adds the newest first, new to me, and keeps it", () => {
  withDownloads((downloads, { file, changes }) => {
    downloads.add({ name: "a.txt", file: "/tmp/a.txt", total: 10 })
    const b = downloads.add({ name: "b.txt", file: "/tmp/b.txt", total: 10 })
    assert.deepEqual(downloads.items.map((item) => item.name), ["b.txt", "a.txt"])
    assert.equal(b.state, "progressing")
    assert.equal(downloads.unseen, true)
    assert.equal(changes(), 2)
    assert.deepEqual(read(file).items.map((item) => item.name), ["b.txt", "a.txt"])
  })
})

test("isn't new to me when the list is open as it's added and finishes", () => {
  withDownloads((downloads) => {
    const item = downloads.add({ name: "a.txt", file: "/tmp/a.txt", seen: true })
    downloads.finish(item.id, "completed", { seen: true })
    assert.equal(downloads.unseen, false)
  })
})

test("is new again as one finishes, after the list was looked at", () => {
  withDownloads((downloads, { file }) => {
    const item = downloads.add({ name: "a.txt", file: "/tmp/a.txt" })
    downloads.seen()
    assert.equal(downloads.unseen, false)
    assert.equal(read(file).unseen, false)
    downloads.finish(item.id, "completed", { received: 10, total: 10 })
    assert.equal(downloads.unseen, true)
    assert.equal(downloads.find(item.id).state, "completed")
    assert.equal(downloads.find(item.id).received, 10)
  })
})

test("progress isn't written to the file, but is shown", () => {
  withDownloads((downloads, { file, changes }) => {
    const item = downloads.add({ name: "a.txt", file: "/tmp/a.txt", total: 100 })
    downloads.progress(item.id, { received: 40, total: 100 })
    assert.equal(changes(), 2)
    assert.equal(read(file).items[0].received, 0)
    assert.deepEqual(downloads.summary(), { count: 1, active: 1, progress: 0.4, unseen: true })
  })
})

test("sums the progress of every one going, unknown when any's size is", () => {
  withDownloads((downloads) => {
    const a = downloads.add({ name: "a", file: "/tmp/a", total: 100 })
    const b = downloads.add({ name: "b", file: "/tmp/b", total: 300 })
    downloads.progress(a.id, { received: 100, total: 100 })
    downloads.progress(b.id, { received: 100, total: 300 })
    assert.equal(downloads.summary().progress, 0.5)
    downloads.add({ name: "c", file: "/tmp/c", total: 0 })
    assert.equal(downloads.summary().progress, null)
    assert.equal(downloads.summary().active, 3)
  })
})

test("dismisses one, or every one that's done, not one still going", () => {
  withDownloads((downloads) => {
    const a = downloads.add({ name: "a", file: "/tmp/a" })
    const b = downloads.add({ name: "b", file: "/tmp/b" })
    const c = downloads.add({ name: "c", file: "/tmp/c" })
    downloads.finish(a.id, "completed")
    downloads.finish(b.id, "interrupted")
    downloads.dismiss(a.id)
    assert.deepEqual(downloads.items.map((item) => item.name), ["c", "b"])
    downloads.dismissAll()
    assert.deepEqual(downloads.items.map((item) => item.id), [c.id])
  })
})

test(`keeps the newest ${LIMIT}, never dropping one still going`, () => {
  withDownloads((downloads) => {
    const first = downloads.add({ name: "first", file: "/tmp/first" })
    for (let n = 0; n < LIMIT; n++) {
      const item = downloads.add({ name: `n${n}`, file: `/tmp/n${n}` })
      downloads.finish(item.id, "completed")
    }
    assert.equal(downloads.items.length, LIMIT)
    assert.ok(downloads.find(first.id), "the one still going stays")
    assert.equal(downloads.items.some((item) => item.name === "n0"), false, "the oldest done is dropped")
  })
})

test("reads them back next time, one that was going as interrupted", () => {
  withDownloads((downloads, { file }) => {
    const a = downloads.add({ name: "a", file: "/tmp/a" })
    const b = downloads.add({ name: "b", file: "/tmp/b" })
    downloads.finish(a.id, "completed")
    downloads.setFolder("/tmp/saved")
    const again = new Downloads({ file })
    assert.deepEqual(again.items.map((item) => [item.id, item.state]), [[b.id, "interrupted"], [a.id, "completed"]])
    assert.equal(again.folder, "/tmp/saved")
    assert.equal(again.unseen, true)
  })
})

test("leaves out what isn't a download, reading them back", () => {
  const saved = { items: [{ id: "x", name: "x", path: "/tmp/x", state: "completed" }, { id: 1 }, null, { id: "y", name: "y", path: "/tmp/y", state: "odd" }] }
  withDownloads((downloads) => {
    assert.deepEqual(downloads.items.map((item) => item.id), ["x"])
  }, { saved })
})

test("remembers the folder last picked, which the list offers to always save to", () => {
  withDownloads((downloads) => {
    downloads.add({ name: "a", file: path.join(home, "Stuff", "a"), picked: true })
    assert.equal(downloads.lastFolder, path.join(home, "Stuff"))
    assert.equal(downloads.view(() => true).lastFolder, "~/Stuff")
    assert.equal(downloads.view(() => true).folder, null)
    downloads.setFolder(downloads.lastFolder)
    assert.equal(downloads.view(() => true).folder, "~/Stuff")
    assert.equal(downloads.view(() => true).lastFolder, null, "not offered once it's the one set")
    downloads.setFolder(null)
    assert.equal(downloads.folder, null)
    assert.equal(downloads.view(() => true).lastFolder, "~/Stuff")
  })
})

test("only a folder set that's there saves without asking", () => {
  withDownloads((downloads, { dir }) => {
    assert.equal(downloads.defaultFolder(), null)
    downloads.setFolder(dir)
    assert.equal(downloads.defaultFolder(), dir)
    downloads.setFolder(path.join(dir, "gone"))
    assert.equal(downloads.defaultFolder(), null)
  })
})

test("shows a finished one whose file's gone as missing", () => {
  withDownloads((downloads) => {
    const a = downloads.add({ name: "a", file: "/tmp/a" })
    const b = downloads.add({ name: "b", file: "/tmp/b" })
    downloads.finish(a.id, "completed")
    const view = downloads.view(() => false)
    assert.deepEqual(view.items.map((item) => [item.name, item.missing]), [["b", false], ["a", true]])
    assert.equal(view.items[0].folder, "/tmp")
  })
})

test("tilde shortens home", () => {
  assert.equal(tilde(home), "~")
  assert.equal(tilde(path.join(home, "Downloads")), "~/Downloads")
  assert.equal(tilde("/tmp"), "/tmp")
  assert.equal(tilde(home + "x"), home + "x")
})

test("freePath finds a name no file has", () => {
  const taken = new Set(["/d/cat.png", "/d/cat (1).png"])
  assert.equal(freePath("/d", "cat.png", (file) => taken.has(file)), "/d/cat (2).png")
  assert.equal(freePath("/d", "dog.png", (file) => taken.has(file)), "/d/dog.png")
  assert.equal(freePath("/d", "../../etc/passwd", () => false), "/d/passwd")
  assert.equal(freePath("/d", ".hidden", () => false), "/d/hidden")
  assert.equal(freePath("/d", "", () => false), "/d/download")
})
