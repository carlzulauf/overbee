import RefreshSettings from "controllers/refresh_settings"

// Sets every host's auto-refresh at once
export default class extends RefreshSettings {
  static outlets = ["poll"]

  // Moving the seconds while this is off must not turn off hosts enabled singly
  apply({ target }) {
    if (target !== this.toggleTarget && !this.enabled) return
    const settings = this.enabled ? { enabled: true, seconds: this.seconds } : { enabled: false }
    this.pollOutlets.forEach(poll => poll.configure(settings))
  }

  // Reflects hosts being switched individually
  sync() {
    const enabled = this.pollOutlets.filter(poll => poll.enabled).length
    this.toggleTarget.checked = enabled > 0 && enabled === this.pollOutlets.length
    this.toggleTarget.indeterminate = enabled > 0 && !this.toggleTarget.checked
  }
}
