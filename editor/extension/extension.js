// Overbee's commands. An extension can't reach the page the editor's in, but
// it can open a URL, which the browser does with window.open. Overbee's
// script in the editor's page (app/javascript/editor_workbench.js) takes
// these, and goes there instead.
const vscode = require("vscode")

const LINKS = "https://overbee.invalid/"

const go = (where) => () => vscode.env.openExternal(vscode.Uri.parse(LINKS + where))

exports.activate = (context) => {
  context.subscriptions.push(
    vscode.commands.registerCommand("overbee.projects", go("projects")),
    vscode.commands.registerCommand("overbee.project", go("project")),
    vscode.commands.registerCommand("overbee.terminal", go("terminal")),
    vscode.commands.registerCommand("overbee.exit", go("exit")),
  )
}

exports.deactivate = () => {}
