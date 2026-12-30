// settings.js: node --test desktop/test (the flake's checks.desktop)
const { test } = require("node:test")
const assert = require("node:assert/strict")
const fs = require("node:fs")
const os = require("node:os")
const path = require("node:path")
const settings = require("../settings")

const home = os.homedir()

// load with desktop.yml as yaml (none when it's undefined), returning what
// it loaded and the warnings it gave
function load({ argv = [], env = {}, yaml } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "overbee-desktop-settings-"))
  const file = path.join(dir, "desktop.yml")
  if (yaml !== undefined) fs.writeFileSync(file, yaml)
  const warnings = []
  try {
    const loaded = settings.load({ argv, env, file, warn: (message) => warnings.push(message) })
    return { loaded, warnings }
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
}

test("defaults, with no flags, environment or file", () => {
  const { loaded, warnings } = load()
  assert.deepEqual(loaded, {
    help: false, url: null, nativePort: 3337, searxngPort: 8888, root: null, server: null, searxng: null,
  })
  assert.deepEqual(warnings, [])
})

test("the packaged server and SearXNG are defaults the wrapper sets", () => {
  const env = { OVERBEE_PACKAGED_SERVER: "/nix/store/s/bin/overbee-server", OVERBEE_PACKAGED_SEARXNG: "/nix/store/x/bin/overbee-searxng" }
  const { loaded } = load({ env })
  assert.equal(loaded.server, "/nix/store/s/bin/overbee-server")
  assert.equal(loaded.searxng, "/nix/store/x/bin/overbee-searxng")
})

test("every setting from desktop.yml, which beats the packaged defaults", () => {
  const yaml = [
    "url: https://overbee.example.com",
    "native-port: 4000",
    "searxng-port: '4001'",
    "root: ~/projects/overbee",
    "server: /opt/overbee-server",
    "searxng: /opt/searxng",
  ].join("\n")
  const env = { OVERBEE_PACKAGED_SERVER: "/nix/store/s/bin/overbee-server", OVERBEE_PACKAGED_SEARXNG: "/nix/store/x/bin/overbee-searxng" }
  const { loaded, warnings } = load({ env, yaml })
  assert.deepEqual(loaded, {
    help: false,
    url: "https://overbee.example.com",
    nativePort: 4000,
    searxngPort: 4001,
    root: path.join(home, "projects/overbee"),
    server: "/opt/overbee-server",
    searxng: "/opt/searxng",
  })
  assert.deepEqual(warnings, [])
})

test("the environment beats desktop.yml, and a flag beats both", () => {
  const yaml = "url: https://file.example.com\nnative-port: 4000\nsearxng-port: 4001\n"
  const env = { OVERBEE_URL: "https://env.example.com", OVERBEE_NATIVE_PORT: "5000" }
  const argv = ["/app", "--ozone-platform=wayland", "--url", "https://flag.example.com"]
  const { loaded } = load({ argv, env, yaml })
  assert.equal(loaded.url, "https://flag.example.com")
  assert.equal(loaded.nativePort, 5000)
  assert.equal(loaded.searxngPort, 4001)
})

test("flags as --name value or --name=value, every one of them", () => {
  const argv = [
    "--url=https://flag.example.com", "--native-port", "4000", "--searxng-port=4001",
    "--root", "/src/overbee", "--server=/opt/overbee-server", "--searxng", "/opt/searxng",
  ]
  const { loaded, warnings } = load({ argv })
  assert.deepEqual(loaded, {
    help: false,
    url: "https://flag.example.com",
    nativePort: 4000,
    searxngPort: 4001,
    root: "/src/overbee",
    server: "/opt/overbee-server",
    searxng: "/opt/searxng",
  })
  assert.deepEqual(warnings, [])
})

test("--help and -h", () => {
  assert.equal(load({ argv: ["--help"] }).loaded.help, true)
  assert.equal(load({ argv: ["-h"] }).loaded.help, true)
})

test("an empty environment variable is as good as unset", () => {
  const { loaded } = load({ env: { OVERBEE_URL: "" }, yaml: "url: https://file.example.com" })
  assert.equal(loaded.url, "https://file.example.com")
})

test("a bad value warns and falls through to the next way it's set", () => {
  const yaml = "native-port: 4000\nurl: ftp://file.example.com\n"
  const { loaded, warnings } = load({ argv: ["--native-port", "lots"], env: { OVERBEE_NATIVE_PORT: "70000" }, yaml })
  assert.equal(loaded.nativePort, 4000)
  assert.equal(loaded.url, null)
  assert.equal(warnings.length, 3)
  assert.match(warnings[0], /url isn't an http or https URL: ftp:/)
  assert.match(warnings[1], /--native-port isn't a port: lots/)
  assert.match(warnings[2], /OVERBEE_NATIVE_PORT isn't a port: 70000/)
})

test("a flag with no value warns", () => {
  const { loaded, warnings } = load({ argv: ["--url", "--native-port", "4000"] })
  assert.equal(loaded.url, null)
  assert.equal(loaded.nativePort, 4000)
  assert.deepEqual(warnings, ["--url needs a value"])
})

test("desktop.yml's unknown keys, and values that aren't one value, are warned about and skipped", () => {
  const yaml = "url: https://file.example.com\nport: 4000\nroot: [a, b]\nserver:\n"
  const { loaded, warnings } = load({ yaml })
  assert.equal(loaded.url, "https://file.example.com")
  assert.equal(loaded.root, null)
  assert.equal(loaded.server, null)
  assert.equal(warnings.length, 2)
  assert.match(warnings[0], /doesn't know, which is skipped: port/)
  assert.match(warnings[1], /root should be a single value/)
})

test("desktop.yml that isn't YAML, or isn't a mapping, is warned about and skipped", () => {
  const broken = load({ yaml: "url: [unclosed\n" })
  assert.equal(broken.loaded.url, null)
  assert.match(broken.warnings[0], /isn't valid YAML/)

  const list = load({ yaml: "- url\n- native-port\n" })
  assert.equal(list.loaded.nativePort, 3337)
  assert.match(list.warnings[0], /should be a mapping/)
})

test("an empty desktop.yml, or comments alone, is fine", () => {
  assert.deepEqual(load({ yaml: "" }).warnings, [])
  assert.deepEqual(load({ yaml: "# url: https://overbee.example.com\n" }).warnings, [])
})

test("desktop.yml is in XDG_CONFIG_HOME, or ~/.config", () => {
  assert.equal(settings.configPath({ XDG_CONFIG_HOME: "/xdg" }), "/xdg/overbee/desktop.yml")
  assert.equal(settings.configPath({}), path.join(home, ".config/overbee/desktop.yml"))
})

test("the usage names every flag, its variable and the file", () => {
  const usage = settings.usage({ XDG_CONFIG_HOME: "/xdg" })
  for (const option of settings.OPTIONS) {
    assert.ok(usage.includes(`--${option.name} `), option.name)
    assert.ok(usage.includes(`(${option.env})`), option.env)
  }
  assert.ok(usage.includes("/xdg/overbee/desktop.yml"))
})
