import RefreshSettings from "controllers/refresh_settings"

// Refresh settings in a form, as a widget's: they're saved with it, rather
// than applied as they change
export default class extends RefreshSettings {
  apply() {}
}
