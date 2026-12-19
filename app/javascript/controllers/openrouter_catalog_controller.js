import { Controller } from "@hotwired/stimulus"

// An OpenRouter server's catalog, fetched as JSON and filtered here, so
// choosing a provider narrows the models at once. Each list's rows are made
// once and shown, hidden or reordered as filters change, and what's chosen
// is kept apart from them, so it survives the filters. Add sends the chosen
// models, each pinned server-side to those of the chosen providers that
// offer it. A model's endpoints are [slug, context, input price, output
// price, takes tools, keeps no data].
const SLUG = 0, CONTEXT = 1, OUTPUT = 3, TOOLS = 4, ZERO = 5

export default class extends Controller {
  static targets = ["providerList", "modelList", "providerTemplate", "modelTemplate", "providerName", "headquarters", "retention",
    "modelName", "minContext", "sort", "toolsOnly", "providerCount", "modelCount", "form", "fields", "summary", "add"]
  static values = { url: String }

  async connect() {
    this.providers = new Set()
    this.models = new Set()
    try {
      const response = await fetch(this.urlValue, { headers: { Accept: "application/json" } })
      if (!response.ok) throw new Error(response.statusText)
      this.load(await response.json())
    } catch {
      this.providerListTarget.innerHTML = this.modelListTarget.innerHTML = ""
      this.modelListTarget.append(this.note("Couldn't load the catalog. Reload the page to try again."))
    }
  }

  load(catalog) {
    this.catalog = catalog
    this.providerNames = new Map(catalog.providers.map(provider => [provider.slug, provider.name]))
    this.providerRows = new Map(catalog.providers.map(provider => [provider.slug, this.providerRow(provider)]))
    this.modelRows = new Map(catalog.models.map(model => [model.id, this.modelRow(model)]))
    this.fillHeadquarters(catalog.providers)
    // without the data to filter by, a filter's left out
    this.retentionTarget.hidden = !catalog.providers.some(provider => provider.zero_retention > 0)
    this.update()
  }

  update() {
    if (!this.catalog) return
    this.showProviders()
    this.showModels()
    this.summarize()
  }

  toggleProvider({ target }) {
    this.toggle(this.providers, target.closest("li").dataset.slug, target.checked)
    this.update()
  }

  toggleModel({ target }) {
    this.toggle(this.models, target.closest("li").dataset.id, target.checked)
    this.summarize()
  }

  selectShownProviders() {
    this.providerListTarget.querySelectorAll("li[data-slug]").forEach(row => this.providers.add(row.dataset.slug))
    this.update()
  }

  clearProviders() {
    this.providers.clear()
    this.update()
  }

  clearModels() {
    this.models.clear()
    this.update()
  }

  // Add's fields, made as it's sent: the chosen models still shown, and the
  // chosen providers
  fill() {
    const fields = []
    this.addable().forEach(id => fields.push(this.hidden("model_ids[]", id)))
    this.providers.forEach(slug => fields.push(this.hidden("providers[]", slug)))
    if (this.zeroRetention) fields.push(this.hidden("zero_retention", "1"))
    this.fieldsTarget.replaceChildren(...fields)
  }

  // Once added, what was chosen is cleared, for the next
  added({ detail }) {
    if (!detail.success) return
    this.providers.clear()
    this.models.clear()
    this.update()
  }

  // Providers

  showProviders() {
    const words = this.words(this.providerNameTarget)
    const headquarters = this.headquartersTarget.value
    const shown = this.catalog.providers.filter(provider =>
      this.providers.has(provider.slug) || (
        words.every(word => provider.name.toLowerCase().includes(word) || provider.slug.includes(word)) &&
        (!headquarters || (provider.headquarters || "?") === headquarters) &&
        (!this.zeroRetention || provider.zero_retention > 0)))
    // those chosen first, so they're never lost below the fold
    shown.sort((a, b) => this.providers.has(b.slug) - this.providers.has(a.slug))
    const rows = shown.map(provider => {
      const row = this.providerRows.get(provider.slug)
      row.querySelector("input").checked = this.providers.has(provider.slug)
      return row
    })
    const none = this.catalog.providers.length ? "No providers match." : "None yet."
    this.providerListTarget.replaceChildren(...(rows.length ? rows : [this.note(none)]))
    this.providerCountTarget.textContent = this.providers.size ? `${this.providers.size} chosen` : ""
  }

  providerRow(provider) {
    const row = this.row(this.providerTemplateTarget, { slug: provider.slug })
    this.field(row, "name", provider.name)
    const retention = provider.zero_retention === provider.models ? "zero retention" :
      provider.zero_retention ? `zero retention on ${provider.zero_retention}` : null
    const where = provider.headquarters ? this.countryName(provider.headquarters) : null
    this.field(row, "detail", [where, `${provider.models} model${provider.models === 1 ? "" : "s"}`, retention].filter(Boolean).join(" · "))
    return row
  }

  fillHeadquarters(providers) {
    const codes = [...new Set(providers.map(provider => provider.headquarters || "?"))]
    const options = codes.map(code => [code, code === "?" ? "Unknown" : this.countryName(code)])
      .sort((a, b) => (a[0] === "?") - (b[0] === "?") || a[1].localeCompare(b[1]))
    this.headquartersTarget.replaceChildren(new Option("Anywhere", ""), ...options.map(([code, name]) => new Option(name, code)))
    this.headquartersTarget.hidden = !codes.some(code => code !== "?")
  }

  countryName(code) {
    try {
      this.regions ||= new Intl.DisplayNames(undefined, { type: "region" })
      return this.regions.of(code) || code
    } catch {
      return code
    }
  }

  // Models

  showModels() {
    const words = this.words(this.modelNameTarget)
    const minimum = Number(this.minContextTarget.value)
    const shown = []
    this.catalog.models.forEach(model => {
      const offer = this.offer(model)
      if (!offer) return
      if (!words.every(word => model.id.toLowerCase().includes(word) || (model.name || "").toLowerCase().includes(word))) return
      if (minimum && !(offer.context >= minimum)) return
      shown.push({ model, offer })
    })
    if (this.sortTarget.value === "price") {
      shown.sort((a, b) => (a.offer.prices[0] ?? Infinity) - (b.offer.prices[0] ?? Infinity) || a.model.id.localeCompare(b.model.id))
    }
    const rows = shown.map(({ model, offer }) => this.fillModelRow(model, offer))
    const none = this.catalog.models.length ? "No models match." : "No catalog yet. Refresh to fetch it."
    this.modelListTarget.replaceChildren(...(rows.length ? rows : [this.note(none)]))
    this.shownModels = new Set(shown.map(({ model }) => model.id))
    this.modelCountTarget.textContent = `${shown.length} of ${this.catalog.models.length}`
  }

  // What a model would be with the providers chosen: its endpoints that
  // qualify (as LlmModel.usable_endpoints, and of the providers chosen), the
  // longest context of them (as LlmModel#apply_catalog) and their range of
  // prices. Nothing when it doesn't qualify.
  offer(model) {
    if (this.toolsOnlyTarget.checked && !model.tools) return null
    let endpoints = model.endpoints
    if (model.tools && endpoints.some(endpoint => endpoint[TOOLS])) endpoints = endpoints.filter(endpoint => endpoint[TOOLS])
    if (this.zeroRetention) endpoints = endpoints.filter(endpoint => endpoint[ZERO])
    if (this.providers.size) endpoints = endpoints.filter(endpoint => this.providers.has(endpoint[SLUG]))
    const pinned = this.providers.size > 0 || this.zeroRetention
    if (pinned && !endpoints.length) return null
    if (!pinned) return { endpoints, context: model.context_length, prices: model.output_price == null ? [] : [model.output_price] }
    const prices = endpoints.map(endpoint => endpoint[OUTPUT]).filter(price => price != null).sort((a, b) => a - b)
    const contexts = endpoints.map(endpoint => endpoint[CONTEXT]).filter(Boolean)
    return { endpoints, context: contexts.length ? Math.max(...contexts) : model.context_length, prices }
  }

  modelRow(model) {
    const row = this.row(this.modelTemplateTarget, { id: model.id })
    this.field(row, "name", model.name || model.id)
    return row
  }

  fillModelRow(model, offer) {
    const row = this.modelRows.get(model.id)
    row.querySelector("input").checked = this.models.has(model.id)
    const providers = this.providers.size ? offer.endpoints.map(endpoint => this.providerNames.get(endpoint[SLUG]) || endpoint[SLUG]).join(", ") :
      `${model.endpoints.length} provider${model.endpoints.length === 1 ? "" : "s"}`
    this.field(row, "detail", [model.id, providers, model.tools ? null : "no tools"].filter(Boolean).join(" · "))
    this.field(row, "context", offer.context ? this.shortTokens(offer.context) : "—")
    const [low, high] = [offer.prices[0], offer.prices[offer.prices.length - 1]]
    this.field(row, "price", low == null ? "" : low === high ? this.shortPrice(low) : `${this.shortPrice(low)}–${this.shortPrice(high)}`)
    return row
  }

  // Add

  addable() {
    return [...this.models].filter(id => this.shownModels?.has(id))
  }

  summarize() {
    const count = this.addable().length
    const hidden = this.models.size - count
    const pinned = this.providers.size ? `pinned to ${[...this.providers].map(slug => this.providerNames.get(slug) || slug).join(", ")} where they offer it` : "with any provider"
    const parts = count ? [`${count} model${count === 1 ? "" : "s"}, ${pinned}${this.zeroRetention ? ", zero retention" : ""}`] : ["Choose models to add."]
    if (hidden) parts.push(`(${hidden} chosen but filtered out)`)
    this.summaryTarget.textContent = parts.join(" ")
    this.addTarget.disabled = count === 0
  }

  // Helpers

  get zeroRetention() {
    return !this.retentionTarget.hidden && this.retentionTarget.value === "zero"
  }

  toggle(set, key, on) {
    on ? set.add(key) : set.delete(key)
  }

  words(input) {
    return input.value.toLowerCase().split(/\s+/).filter(Boolean)
  }

  row(template, data) {
    const row = template.content.firstElementChild.cloneNode(true)
    Object.assign(row.dataset, data)
    return row
  }

  field(row, name, text) {
    row.querySelector(`[data-field=${name}]`).textContent = text
  }

  note(text) {
    const item = document.createElement("li")
    item.className = "p-3 text-sm opacity-60"
    item.textContent = text
    return item
  }

  hidden(name, value) {
    const input = document.createElement("input")
    Object.assign(input, { type: "hidden", name, value })
    return input
  }

  // As LlmModel.short_tokens and short_price write them
  shortTokens(count) {
    const M = 1024 * 1024
    if (count >= M && count % M === 0) return `${count / M}M`
    if (count >= 1000000) return `${Math.round(count / 100000) / 10}M`
    if (count >= 1000 && count % 1024 === 0) return `${count / 1024}k`
    if (count >= 1000) return `${Math.round(count / 1000)}k`
    return String(count)
  }

  shortPrice(dollars) {
    if (dollars === 0) return "free"
    const digits = dollars >= 1 ? 2 : Math.max(2, 2 - Math.floor(Math.log10(dollars)))
    return `$${dollars.toFixed(digits).replace(/\.?0+$/, "")}`
  }
}
