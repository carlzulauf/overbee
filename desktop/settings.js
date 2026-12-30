// overbee-desktop's settings. Each one can be set four ways, and the first
// one found wins:
//
//   1. its flag:                      overbee-desktop --native-port 3338
//   2. its environment variable:      OVERBEE_NATIVE_PORT=3338
//   3. its key in desktop.yml:        native-port: 3338
//   4. its default
//
// desktop.yml is $XDG_CONFIG_HOME/overbee/desktop.yml, or
// ~/.config/overbee/desktop.yml. Its keys are the flags' names. Something
// in it that's wrong (bad YAML, a key it doesn't know, a port that isn't a
// number) gets a warning and is skipped, and the app carries on. The packaged
// server and SearXNG are defaults the Nix wrapper sets
// (OVERBEE_PACKAGED_SERVER, OVERBEE_PACKAGED_SEARXNG), so desktop.yml can
// override them too.

const fs = require("node:fs")
const os = require("node:os")
const path = require("node:path")
const YAML = require("yaml")

const OPTIONS = [
  { name: "url", env: "OVERBEE_URL", type: "url", value: "URL",
    help: "the overbee to open, or else this machine's own, which it starts if it isn't running" },
  { name: "native-port", env: "OVERBEE_NATIVE_PORT", type: "port", value: "PORT", default: 3337,
    help: "the port of this machine's own overbee" },
  { name: "searxng-port", env: "OVERBEE_SEARXNG_PORT", type: "port", value: "PORT", default: 8888,
    help: "the port of SearXNG, for web_search, started beside this machine's overbee" },
  { name: "root", env: "OVERBEE_ROOT", type: "path", value: "DIR",
    help: "a checkout of overbee, whose bin/native to start rather than the server" },
  { name: "server", env: "OVERBEE_SERVER", type: "path", value: "PATH", defaultEnv: "OVERBEE_PACKAGED_SERVER",
    help: "the overbee-server to start, the package's by default" },
  { name: "searxng", env: "OVERBEE_SEARXNG", type: "path", value: "PATH", defaultEnv: "OVERBEE_PACKAGED_SEARXNG",
    help: "the SearXNG to start, the package's by default" },
]

// native-port -> nativePort, the key in what load returns
const camelize = (name) => name.replace(/-(\w)/g, (_, letter) => letter.toUpperCase())

function configPath(env = process.env) {
  const configHome = env.XDG_CONFIG_HOME || path.join(os.homedir(), ".config")
  return path.join(configHome, "overbee", "desktop.yml")
}

// A setting's value as its type has it, or throws saying why it can't be
function convert(option, raw) {
  const text = String(raw).trim()
  if (option.type === "port") {
    const port = Number(text)
    if (!/^\d+$/.test(text) || port < 1 || port > 65535) throw new Error(`isn't a port: ${text}`)
    return port
  }
  if (option.type === "url") {
    let url
    try { url = new URL(text) } catch { throw new Error(`isn't a URL: ${text}`) }
    if (!/^https?:$/.test(url.protocol)) throw new Error(`isn't an http or https URL: ${text}`)
    return text
  }
  // a path: ~ is the home directory
  if (text === "~") return os.homedir()
  if (text.startsWith("~/")) return path.join(os.homedir(), text.slice(2))
  return text
}

// The flags in argv, { name: raw }, the last of each winning. Electron's argv
// has Chromium's switches and the app's directory too, which are left alone.
function readFlags(argv, warn) {
  const flags = {}
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i]
    if (arg === "--help" || arg === "-h") flags.help = true
    for (const option of OPTIONS) {
      const flag = `--${option.name}`
      if (arg.startsWith(`${flag}=`)) {
        flags[option.name] = arg.slice(flag.length + 1)
      } else if (arg === flag) {
        if (i + 1 < argv.length && !argv[i + 1].startsWith("--")) flags[option.name] = argv[++i]
        else warn(`${flag} needs a value`)
      }
    }
  }
  return flags
}

// desktop.yml's settings, { name: raw }, or {} when there's no file
function readFile(file, warn) {
  let text
  try {
    text = fs.readFileSync(file, "utf8")
  } catch (error) {
    if (error.code !== "ENOENT") warn(`can't read ${file}: ${error.message}`)
    return {}
  }
  let parsed
  try {
    parsed = YAML.parse(text)
  } catch (error) {
    warn(`${file} isn't valid YAML, so it's skipped: ${error.message}`)
    return {}
  }
  if (parsed === null || parsed === undefined) return {}
  if (typeof parsed !== "object" || Array.isArray(parsed)) {
    warn(`${file} should be a mapping of settings, like "url: https://overbee.example.com", so it's skipped`)
    return {}
  }
  const known = new Set(OPTIONS.map((option) => option.name))
  const settings = {}
  for (const [key, value] of Object.entries(parsed)) {
    if (!known.has(key)) warn(`${file} has a setting overbee-desktop doesn't know, which is skipped: ${key}`)
    else if (value === null || value === undefined) continue
    else if (typeof value === "object") warn(`${file}'s ${key} should be a single value, so it's skipped`)
    else settings[key] = value
  }
  return settings
}

// Every setting, { url, nativePort, searxngPort, root, server, searxng },
// null for one with no value, and help, when --help was passed
function load({
  argv = process.argv.slice(1),
  env = process.env,
  file = configPath(env),
  warn = (message) => console.warn(`overbee-desktop: ${message}`),
} = {}) {
  const flags = readFlags(argv, warn)
  const fromFile = readFile(file, warn)
  const settings = { help: Boolean(flags.help) }
  for (const option of OPTIONS) {
    const sources = [
      [`--${option.name}`, flags[option.name]],
      [option.env, env[option.env]],
      [`${file}'s ${option.name}`, fromFile[option.name]],
    ]
    let value = null
    for (const [source, raw] of sources) {
      if (raw === undefined || raw === null || String(raw).trim() === "") continue
      try {
        value = convert(option, raw)
        break
      } catch (error) {
        warn(`${source} ${error.message}, so it's skipped`)
      }
    }
    if (value === null) value = (option.defaultEnv && env[option.defaultEnv]) || option.default || null
    settings[camelize(option.name)] = value
  }
  return settings
}

function usage(env = process.env) {
  const width = Math.max(...OPTIONS.map((option) => `--${option.name} ${option.value}`.length))
  const lines = OPTIONS.map((option) => {
    const flag = `--${option.name} ${option.value}`.padEnd(width)
    const fallback = option.default ? `, ${option.default} by default` : ""
    return `  ${flag}  ${option.help}${fallback} (${option.env})`
  })
  return [
    "usage: overbee-desktop [options]",
    "",
    ...lines,
    "",
    `Each one can be set in ${configPath(env)} too, by the flag's`,
    "name, as in \"native-port: 3338\". A flag wins over its environment",
    "variable, and its environment variable over the file.",
    "",
  ].join("\n")
}

module.exports = { OPTIONS, configPath, load, usage }
