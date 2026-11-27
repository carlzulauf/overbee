#!/usr/bin/env python3
"""Overbee's desktop app: one GTK 4 window of WebKit tabs onto an overbee.

Each tab is a web view of its own in a Gtk.Stack, so switching keeps its
terminal, editor or chat as it was. A strip along the top, overbee's own
/desktop/tabs page, shows the tabs grouped by project, each with the pill of
its tools (Project, rbbot, Terminal, Editor). Pages say which project and tool they
are (app/javascript/desktop.js), and send the desktop shortcuts, which the
window takes before any page sees them (Ctrl+W, Ctrl+Tab, F11...).

With no OVERBEE_URL or --url, it opens this machine's own overbee, the
native environment on 127.0.0.1:3337, starting it if it isn't running: the
package's overbee-server (OVERBEE_SERVER), or a checkout's bin/native when
OVERBEE_ROOT names one. The server it started stops when it quits.

    overbee-desktop [--url URL]
"""

import argparse
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import urllib.request
from pathlib import Path
from urllib.parse import urlparse, unquote

import gi  # noqa: E402

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
gi.require_version("WebKit", "6.0")
from gi.repository import Gdk, Gio, GLib, Gtk, WebKit  # noqa: E402

APP_ID = "io.mrks.Overbee"
TOOLS = ["home", "rbbot", "terminal", "editor"]
DATA = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share")) / "overbee-desktop"
CACHE = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "overbee-desktop"
STATE = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "overbee-desktop" / "tabs.json"

SUPER_KEYS = (Gdk.KEY_Super_L, Gdk.KEY_Super_R)


def show_overview():
    """GNOME Shell's overview, as a tap of Super opens it; nothing elsewhere."""
    Gio.bus_get_sync(Gio.BusType.SESSION).call(
        "org.gnome.Shell", "/org/gnome/Shell", "org.freedesktop.DBus.Properties", "Set",
        GLib.Variant("(ssv)", ("org.gnome.Shell", "OverviewActive", GLib.Variant("b", True))),
        None, Gio.DBusCallFlags.NONE, -1, None, _overview_shown)


def _overview_shown(bus, result):
    try:
        bus.call_finish(result)
    except GLib.Error:
        pass  # no GNOME Shell here

# Until the first page sends my bindings (Keybindings' desktop defaults)
FALLBACK_BINDINGS = {
    "new_tab": "Ctrl+T", "close_tab": "Ctrl+W", "next_tab": "Ctrl+Tab", "prev_tab": "Ctrl+Shift+Tab",
    "next_project": "Ctrl+PageDown", "prev_project": "Ctrl+PageUp", "fullscreen": "F11", "reload": "F5",
    "zoom_in": "Ctrl+=", "zoom_out": "Ctrl+-", "zoom_reset": "Ctrl+0", "quit": "Ctrl+Q",
    **{f"project_{n}": f"Alt+{n}" for n in range(1, 10)},
}
def page_bindings(sent):
    """The bindings a page sent, with the defaults for actions it doesn't
    know, as an overbee older than this app sends. One it sent empty is
    unbound."""
    sent = sent if isinstance(sent, dict) else {}
    merged = {**{k: v for k, v in FALLBACK_BINDINGS.items() if k not in sent}, **sent}
    return {k: v for k, v in merged.items() if v}


# A browser's zoom steps
ZOOMS = [0.5, 0.67, 0.75, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
# Keys that are another's too, as a browser takes them: Ctrl++ (Shift+=, or the
# keypad's) zooms in as Ctrl+= does
ALIASES = {"Ctrl++": "Ctrl+=", "Ctrl+_": "Ctrl+-"}
# What the shell does itself; the rest a page does, sent there
PAGE_ACTIONS = {"cheat_sheet", "focus_search"}

NAMED_KEYS = {
    "Tab": "Tab", "ISO_Left_Tab": "Tab", "Return": "Enter", "KP_Enter": "Enter", "Escape": "Escape",
    "space": "Space", "BackSpace": "Backspace", "Delete": "Delete", "Insert": "Insert", "Home": "Home",
    "End": "End", "Page_Up": "PageUp", "Prior": "PageUp", "Page_Down": "PageDown", "Next": "PageDown",
    "Up": "ArrowUp", "Down": "ArrowDown", "Left": "ArrowLeft", "Right": "ArrowRight",
    **{f"F{n}": f"F{n}" for n in range(1, 13)},
}

# /hosts/<host>/projects/<key>[/terminal|/editor|/chats/...], or a session's terminal
PROJECT_PATH = re.compile(r"^/hosts/([^/]+)/projects/([^/]+)(?:/(terminal|editor|rbbot)$|/(chats|compactions)\b.*|$)")
SESSION_PATH = re.compile(r"^/hosts/([^/]+)/sessions/([^/]+)$")
# Pages a tab goes through as it is, wherever they lead
PASS_THROUGH = re.compile(r"^/(editors/|auth/|sign_in|sign_out|cli/|rails/)")


def combo_for(keyval, state):
    """A key press's combo, spelt as Keybindings.normalize spells it."""
    name = Gdk.keyval_name(keyval) or ""
    key = NAMED_KEYS.get(name)
    shiftable = key is not None
    if key is None:
        code = Gdk.keyval_to_unicode(keyval)
        if not code or not chr(code).isprintable() or chr(code).isspace():
            return None
        key = chr(code)
        if key.isascii() and key.isalpha():
            key, shiftable = key.upper(), True
    mods = [
        "Ctrl" if state & Gdk.ModifierType.CONTROL_MASK else None,
        "Alt" if state & Gdk.ModifierType.ALT_MASK else None,
        "Shift" if shiftable and state & Gdk.ModifierType.SHIFT_MASK else None,
        "Meta" if state & (Gdk.ModifierType.SUPER_MASK | Gdk.ModifierType.META_MASK) else None,
    ]
    return "+".join([m for m in mods if m] + [key])


def plain(combo):
    """A key as it's typed, which pages get: their own shortcuts.js handles those."""
    return not re.search(r"(^|\+)(Ctrl|Alt|Meta)\+", combo) and not re.match(r"^(Shift\+)?F\d+$", combo)


class Tab:
    counter = 0

    def __init__(self, view):
        Tab.counter += 1
        self.id = f"tab{Tab.counter}"
        self.view = view
        self.page = None  # what the page said it is: host, key, name, tool, tools
        self.guess = None  # (host, key, tool) from its URL, until it says

    @property
    def uri(self):
        return self.view.get_uri() or ""

    @property
    def ident(self):
        if self.page:
            return (self.page["host"], self.page["key"], self.page["tool"])
        return self.guess

    @property
    def group(self):
        ident = self.ident
        return f"{ident[0]}/{ident[1]}" if ident else "home"

    @property
    def title(self):
        return self.view.get_title() or self.uri


class Window(Gtk.ApplicationWindow):
    def __init__(self, app, base):
        super().__init__(application=app, title="Overbee", default_width=1400, default_height=900)
        # No title bar: the strip is the window's, with its own Quit, and
        # moves the window when it's dragged. A hidden titlebar widget rather
        # than no decorations, so the window keeps client-side decorations:
        # its shadow and resize edges.
        titlebar = Gtk.Box(visible=False)
        self.set_titlebar(titlebar)
        self.base = base.rstrip("/")
        self.origin = urlparse(self.base)._replace(path="", query="", fragment="").geturl()
        self.tabs = []
        self.history = []  # tab ids, most recently shown last
        self.bindings = dict(FALLBACK_BINDINGS)
        self.recording = False
        self.strip_ready = False
        self.zoom = 1.0  # every tab's, as a browser's is the site's; the strip stays as it is

        DATA.mkdir(parents=True, exist_ok=True)
        CACHE.mkdir(parents=True, exist_ok=True)
        self.session = WebKit.NetworkSession.new(str(DATA), str(CACHE))
        self.session.get_cookie_manager().set_persistent_storage(str(DATA / "cookies.sqlite"), WebKit.CookiePersistentStorage.SQLITE)

        self.settings = WebKit.Settings()
        self.settings.set_user_agent_with_application_details("OverbeeDesktop", "1")
        self.settings.set_enable_developer_extras(True)
        self.settings.set_javascript_can_access_clipboard(True)

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self.strip = self.make_view(self.on_strip_message)
        self.strip.set_size_request(-1, 40)
        self.strip.connect("load-changed", self.on_strip_load)
        self.strip.connect("decide-policy", self.on_strip_policy)
        self.stack = Gtk.Stack(vexpand=True, hexpand=True, transition_type=Gtk.StackTransitionType.NONE)
        box.append(self.strip)
        box.append(self.stack)
        self.set_child(box)

        keys = Gtk.EventControllerKey()
        keys.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self.on_key)
        keys.connect("key-released", self.on_key_released)
        self.add_controller(keys)
        self.super_tap = False
        self.connect("notify::fullscreened", self.on_fullscreened)

        self.restored = False
        self.strip.load_uri(f"{self.base}/desktop/tabs")
    # Web views

    def make_view(self, on_message):
        content = WebKit.UserContentManager()
        content.add_script(WebKit.UserScript.new(
            "window.overbeeDesktop = true;", WebKit.UserContentInjectedFrames.ALL_FRAMES,
            WebKit.UserScriptInjectionTime.START, None, None))
        content.register_script_message_handler("overbee", None)
        view = WebKit.WebView(network_session=self.session, user_content_manager=content, settings=self.settings)
        content.connect("script-message-received::overbee", lambda _m, value: on_message(view, value))
        view.connect("permission-request", self.on_permission)
        return view

    def on_permission(self, view, request):
        # clipboard reads and the like, for overbee's own pages
        if (view.get_uri() or "").startswith(self.origin):
            request.allow()
        else:
            request.deny()
        return True

    def open_tab(self, uri, after=None, show=True):
        tab = Tab(self.make_view(self.on_page_message))
        tab.guess = self.ident_for(uri)
        tab.view.connect("decide-policy", lambda view, decision, kind: self.on_policy(tab, decision, kind))
        tab.view.connect("notify::title", lambda *_: self.changed(tab))
        tab.view.connect("load-changed", lambda _v, event: self.on_load(tab, event))
        tab.view.connect("close", lambda *_: self.close_tab(tab))
        tab.view.set_zoom_level(self.zoom)
        # beside the rest of its project's tabs, or after the one it came from
        group = tab.group
        index = max((i for i, t in enumerate(self.tabs) if t.group == group and group != "home"), default=None)
        if index is None and after in self.tabs:
            index = self.tabs.index(after)
        self.tabs.insert(len(self.tabs) if index is None else index + 1, tab)
        self.stack.add_named(tab.view, tab.id)
        tab.view.load_uri(uri)
        if show:
            self.show_tab(tab)
        else:
            self.changed()
        return tab

    def show_tab(self, tab):
        self.stack.set_visible_child(tab.view)
        self.history = [i for i in self.history if i != tab.id] + [tab.id]
        tab.view.grab_focus()
        self.changed()

    def close_tab(self, tab):
        if tab not in self.tabs:
            return
        self.tabs.remove(tab)
        self.history = [i for i in self.history if i != tab.id]
        self.stack.remove(tab.view)
        tab.view.try_close()
        if not self.tabs:
            self.open_tab(f"{self.base}/")
            return
        self.show_tab(self.find(self.history[-1]) if self.history else self.tabs[-1])

    @property
    def current(self):
        child = self.stack.get_visible_child()
        return next((t for t in self.tabs if t.view is child), None)

    def find(self, tab_id):
        return next((t for t in self.tabs if t.id == tab_id), None)

    # Navigation: a project's tool goes to its own tab, and a page that's
    # no project's to the home tab, so each tab stays one tool

    def ident_for(self, uri):
        parsed = urlparse(uri)
        if not uri.startswith(self.origin):
            return None
        match = PROJECT_PATH.match(parsed.path)
        if match:
            return (unquote(match[1]), unquote(match[2]), match[3] or ("rbbot" if match[4] else "home"))
        match = SESSION_PATH.match(parsed.path)
        if match:
            return (unquote(match[1]), f"session:{unquote(match[2])}", "terminal")
        return None

    def on_policy(self, tab, decision, kind):
        if kind not in (WebKit.PolicyDecisionType.NAVIGATION_ACTION, WebKit.PolicyDecisionType.NEW_WINDOW_ACTION):
            return False
        action = decision.get_navigation_action()
        uri = action.get_request().get_uri()
        if action.is_redirect() or not uri.startswith(("http:", "https:")):
            return False
        clicked = action.get_navigation_type() == WebKit.NavigationType.LINK_CLICKED
        if not uri.startswith(self.origin):
            # other sites open in the browser, but signing in goes through here
            if clicked or kind == WebKit.PolicyDecisionType.NEW_WINDOW_ACTION:
                Gtk.UriLauncher.new(uri).launch(self, None, None)
                decision.ignore()
                return True
            return False
        path = urlparse(uri).path
        if PASS_THROUGH.match(path) or action.get_request().get_http_method() not in (None, "GET"):
            return False
        if kind == WebKit.PolicyDecisionType.NEW_WINDOW_ACTION:
            decision.ignore()
            self.navigate(uri, from_tab=tab)
            return True
        if self.navigate(uri, from_tab=tab, scripted=not action.is_user_gesture()):
            decision.ignore()
            return True
        return False

    def navigate(self, uri, from_tab=None, scripted=False):
        """Goes to uri in the tab it belongs in. False when that's from_tab, to load there."""
        target = self.ident_for(uri)
        here = from_tab.ident if from_tab else None
        if target:
            same = next((t for t in self.tabs if t.ident == target), None)
            if same is from_tab and from_tab is not None:
                return False
            if same:
                if urlparse(uri).path != urlparse(same.uri).path and target[2] == "rbbot":
                    same.view.load_uri(uri)
                self.show_tab(same)
                return True
            if from_tab is not None and here is None and from_tab.uri in ("", "about:blank"):
                from_tab.guess = target
                return False
            self.open_tab(uri, after=from_tab)
            return True
        if from_tab is not None and here is None:
            return False
        home = next((t for t in reversed(self.tabs) if t.ident is None), None)
        if home:
            home.view.load_uri(uri)
            self.show_tab(home)
        else:
            self.open_tab(uri, after=from_tab)
        # a page that went off by itself, like an ended terminal, is done
        if scripted and from_tab is not None:
            self.close_tab(from_tab)
        return True

    def on_load(self, tab, event):
        if event == WebKit.LoadEvent.FINISHED:
            if tab.page is None:
                tab.guess = self.ident_for(tab.uri) or tab.guess
            # signing in happened in a tab; the strip was asked before it
            if not self.strip_ready and tab.uri.startswith(self.origin) and not PASS_THROUGH.match(urlparse(tab.uri).path):
                self.strip.load_uri(f"{self.base}/desktop/tabs")
            self.changed()

    # Messages from pages and the strip

    def parse(self, value):
        try:
            return json.loads(value.to_string())
        except (ValueError, AttributeError):
            return {}

    def on_page_message(self, view, value):
        message = self.parse(value)
        tab = next((t for t in self.tabs if t.view is view), None)
        kind = message.get("type")
        if kind == "page" and tab:
            tab.page = message.get("page")
            self.regroup(tab)
            self.changed()
        elif kind == "bindings":
            self.bindings = page_bindings(message.get("bindings"))
        elif kind == "recording":
            self.recording = bool(message.get("on"))
        elif kind == "action":
            self.run(message.get("action"), message)

    def on_strip_message(self, view, value):
        message = self.parse(value)
        if message.get("type") == "strip-ready":
            self.strip_ready = True
            self.changed()
        elif message.get("type") == "bindings":
            self.bindings = page_bindings(message.get("bindings"))
        elif message.get("type") == "action":
            self.run(message.get("action"), message)

    def on_strip_load(self, view, event):
        if event == WebKit.LoadEvent.STARTED:
            self.strip_ready = False
        # The tabs load once the strip has, which has its cookies by then:
        # loaded side by side, with none yet, each page started a session of
        # its own, and the last cookie set left the others' CSRF tokens stale
        # (the editor's start then got a 422)
        if event == WebKit.LoadEvent.FINISHED and not self.restored:
            self.restored = True
            self.restore()

    def on_strip_policy(self, view, decision, kind):
        # the strip is one page; it never goes anywhere
        if kind == WebKit.PolicyDecisionType.NAVIGATION_ACTION:
            action = decision.get_navigation_action()
            if action.get_navigation_type() == WebKit.NavigationType.LINK_CLICKED:
                decision.ignore()
                return True
        return False

    def regroup(self, tab):
        """Moves a tab beside the rest of its project's, as it says what it is."""
        group = tab.group
        if group == "home":
            return
        others = [i for i, t in enumerate(self.tabs) if t.group == group and t is not tab]
        if others and abs(self.tabs.index(tab) - others[-1]) > 1:
            self.tabs.remove(tab)
            others = [i for i, t in enumerate(self.tabs) if t.group == group]
            self.tabs.insert(others[-1] + 1, tab)

    # Groups, in the strip's order

    def groups(self):
        groups = {}
        for tab in self.tabs:
            groups.setdefault(tab.group, []).append(tab)
        for tabs in groups.values():
            tabs.sort(key=lambda t: TOOLS.index(t.ident[2]) if t.ident and t.ident[2] in TOOLS else 0)
        return groups

    def changed(self, tab=None):
        current = self.current
        if current:
            self.set_title(current.title or "Overbee")
        self.save()
        if not self.strip_ready:
            return
        number = 0
        out = []
        for gid, tabs in self.groups().items():
            page = next((t.page for t in tabs if t.page), None)
            home = gid == "home"
            if not home:
                number += 1
            ident = tabs[0].ident
            out.append({
                "id": gid, "home": home, "number": None if home else number,
                "title": (page or {}).get("name") or (ident[1].removeprefix("session:") if ident else "Overbee"),
                "subtitle": ident[0] if ident else "",
                "active": current in tabs,
                "tools": (page or {}).get("tools") or {},
                "tabs": [{"id": t.id, "title": t.title, "tool": t.ident[2] if t.ident else None, "active": t is current} for t in tabs],
            })
        script = f"window.overbeeTabStrip && window.overbeeTabStrip.update({json.dumps({'groups': out})})"
        self.strip.evaluate_javascript(script, -1, None, None, None, None, None)

    # Actions, from shortcuts, pages and the strip

    def run(self, action, message=None):
        message = message or {}
        action = action or ""
        current = self.current
        ordered = [t for tabs in self.groups().values() for t in tabs]
        groups = list(self.groups().items())
        projects = [(gid, tabs) for gid, tabs in groups if gid != "home"]

        def last_shown(tabs):
            return max(tabs, key=lambda t: self.history.index(t.id) if t.id in self.history else -1)

        if action == "switch" and (tab := self.find(message.get("tab"))):
            self.show_tab(tab)
        elif action == "switch_group":
            tabs = dict(groups).get(message.get("group"))
            if tabs:
                self.show_tab(last_shown(tabs))
        elif action == "close" and (tab := self.find(message.get("tab"))):
            self.close_tab(tab)
        elif action == "close_group":
            for tab in dict(groups).get(message.get("group"), []):
                self.close_tab(tab)
        elif action == "move_group" and message.get("group") in dict(groups):
            # the strip's order, as a group was dropped in it
            ids = [gid for gid, _ in groups if gid != message["group"]]
            ids.insert(max(0, min(int(message.get("index") or 0), len(ids))), message["group"])
            self.tabs = [t for gid in ids for t in self.groups()[gid]]
            self.changed()
        elif action == "open" and message.get("url"):
            url = message["url"]
            self.navigate(url if url.startswith("http") else self.base + url)
        elif action == "new_tab":
            self.open_tab(f"{self.base}/", after=current)
        elif action == "close_tab" and current:
            self.close_tab(current)
        elif action in ("next_tab", "prev_tab") and current in ordered:
            step = 1 if action == "next_tab" else -1
            self.show_tab(ordered[(ordered.index(current) + step) % len(ordered)])
        elif action in ("next_project", "prev_project") and projects:
            # the projects' tabs, not the home tab's pages; from there, the first or last
            step = 1 if action == "next_project" else -1
            ids = [gid for gid, _ in projects]
            here = ids.index(current.group) if current and current.group in ids else (-1 if step == 1 else 0)
            self.show_tab(last_shown(projects[(here + step) % len(projects)][1]))
        elif action.startswith("project_") and action[8:].isdigit():
            n = int(action[8:]) - 1
            if n < len(projects):
                self.show_tab(last_shown(projects[n][1]))
        elif action in ("next_tool", "prev_tool") and current and current.ident:
            self.switch_tool(current, 1 if action == "next_tool" else -1)
        elif action == "quit":
            self.get_application().quit()
        elif action == "maximize":
            self.unmaximize() if self.is_maximized() else self.maximize()
        elif action == "move_window":
            self.begin_move()
        elif action == "fullscreen":
            self.unfullscreen() if self.is_fullscreen() else self.fullscreen()
        elif action in ("zoom_in", "zoom_out", "zoom_reset"):
            self.set_zoom(action)
        elif action == "reload" and current:
            current.view.reload()
        elif action == "dashboard":
            self.navigate(f"{self.base}/")
        elif action == "settings":
            self.navigate(f"{self.base}/settings")
        elif action in PAGE_ACTIONS and current:
            current.view.evaluate_javascript(
                f"window.overbeeShortcuts && window.overbeeShortcuts.run({json.dumps(action)})", -1, None, None, None, None, None)

    def set_zoom(self, action):
        if action == "zoom_reset":
            zoom = 1.0
        elif action == "zoom_in":
            zoom = next((z for z in ZOOMS if z > self.zoom + 0.001), ZOOMS[-1])
        else:
            zoom = next((z for z in reversed(ZOOMS) if z < self.zoom - 0.001), ZOOMS[0])
        self.zoom = zoom
        for tab in self.tabs:
            tab.view.set_zoom_level(zoom)
        self.save()

    def begin_move(self):
        """Moves the window with the pointer, from the press on the strip that asked."""
        surface = self.get_surface()
        seat = self.get_display().get_default_seat()
        pointer = seat.get_pointer() if seat else None
        if not isinstance(surface, Gdk.Toplevel) or pointer is None:
            return
        _, x, y, _ = surface.get_device_position(pointer)
        surface.begin_move(pointer, 1, x, y, Gdk.CURRENT_TIME)

    def switch_tool(self, current, step):
        """The project's next tool, opening it when it has no tab yet."""
        page = current.page or next((t.page for t in self.tabs if t.group == current.group and t.page), None)
        tools = [tool for tool in TOOLS if (page and tool in page.get("tools", {})) or
                 any(t.group == current.group and t.ident[2] == tool for t in self.tabs)]
        if current.ident[2] not in tools:
            return
        tool = tools[(tools.index(current.ident[2]) + step) % len(tools)]
        tab = next((t for t in self.tabs if t.group == current.group and t.ident[2] == tool), None)
        if tab:
            self.show_tab(tab)
        elif page:
            self.open_tab(self.base + page["tools"][tool], after=current)

    # Keys: the desktop shortcuts are the window's, before any page sees them

    def on_key(self, controller, keyval, keycode, state):
        # Super pressed alone, so far: a tap, unless another key comes first
        self.super_tap = keyval in SUPER_KEYS
        if self.recording:
            return False
        combo = combo_for(keyval, state)
        if not combo or plain(combo):
            return False
        action = next((a for a, c in self.bindings.items() if c in (combo, ALIASES.get(combo))), None)
        if not action:
            return False
        self.run(action)
        return True

    def on_key_released(self, controller, keyval, keycode, state):
        # Full screen holds the compositor's shortcuts, Super's overview with
        # them, and can't hand a key back, so a tap of Super asks GNOME Shell
        # for its overview itself. Anywhere else the compositor never sent it.
        if keyval in SUPER_KEYS and self.super_tap and self.is_fullscreen():
            show_overview()
        self.super_tap = False

    def on_fullscreened(self, *_):
        full = self.is_fullscreen()
        surface = self.get_surface()
        if isinstance(surface, Gdk.Toplevel):
            # so the compositor's own shortcuts come here too, as a game's would
            if full:
                surface.inhibit_system_shortcuts(None)
            else:
                surface.restore_system_shortcuts()

    # The tabs, kept for next time

    def save(self):
        if not self.restored:
            return  # nothing's been read back yet to overwrite
        try:
            STATE.parent.mkdir(parents=True, exist_ok=True)
            current = self.current
            tabs = [t.uri for t in self.tabs if t.uri.startswith(self.origin)]
            STATE.write_text(json.dumps({"base": self.base, "tabs": tabs, "zoom": self.zoom,
                                         "current": self.tabs.index(current) if current in self.tabs else 0}))
        except OSError:
            pass

    def restore(self):
        try:
            state = json.loads(STATE.read_text())
        except (OSError, ValueError):
            state = {}
        zoom = state.get("zoom")
        if isinstance(zoom, (int, float)) and ZOOMS[0] <= zoom <= ZOOMS[-1]:
            self.zoom = float(zoom)
        uris = state.get("tabs") if state.get("base") == self.base else None
        if not uris:
            self.open_tab(f"{self.base}/")
            return
        for uri in uris:
            self.open_tab(uri, show=False)
        index = state.get("current", 0)
        self.show_tab(self.tabs[index if index < len(self.tabs) else 0])


NATIVE_PORT = int(os.environ.get("OVERBEE_NATIVE_PORT", "3337"))


def answering(base):
    """Whether an overbee answers at base."""
    try:
        with urllib.request.urlopen(f"{base}/up", timeout=0.4) as response:
            return response.status == 200
    except (OSError, ValueError):
        return False


SERVER_LOG = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "overbee-desktop" / "server.log"


def server_command():
    """How to run this machine's own overbee: from a checkout when OVERBEE_ROOT
    names one, for working on overbee, in its dev shell, or else the packaged
    server the wrapper names (OVERBEE_SERVER). The command, and the directory
    it runs in, or None."""
    root = os.environ.get("OVERBEE_ROOT")
    if root:
        root = Path(root)
        if not (root / "bin/native").is_file():
            return None
        if shutil.which("direnv"):
            return ["direnv", "exec", str(root), "bin/native"], root
        return ["nix", "develop", str(root), "--command", "bin/native"], root
    server = os.environ.get("OVERBEE_SERVER")
    if server and os.access(server, os.X_OK):
        return [server], Path.home()
    return None


def die_with_parent():
    """The server gets SIGTERM if this process dies, before the watchdog
    notices. Not through direnv exec or nix develop, which don't pass it on."""
    try:
        import ctypes
        ctypes.CDLL(None, use_errno=True).prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG
    except (OSError, AttributeError):
        pass


def start_native(command, cwd):
    """The server, in a process group of its own, which the app stops when it
    quits (App.do_shutdown). tmux sessions it started outlive it, in their own
    systemd scopes. Its output goes to SERVER_LOG."""
    SERVER_LOG.parent.mkdir(parents=True, exist_ok=True)
    log = open(SERVER_LOG, "ab")
    env = {**os.environ, "PORT": str(NATIVE_PORT)}
    env.pop("FONTCONFIG_FILE", None)
    server = subprocess.Popen(command, cwd=cwd, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT,
                              env=env, start_new_session=True, preexec_fn=die_with_parent)
    log.close()
    # A watchdog with the read end of a pipe only this process holds, which
    # stops the server's whole group when the app dies however it dies, as
    # the pipe closes.
    server.watchdog = subprocess.Popen(
        ["sh", "-c", f"read _; kill -TERM -{server.pid} 2>/dev/null; sleep 10; kill -KILL -{server.pid} 2>/dev/null"],
        stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    return server


class App(Gtk.Application):
    """One instance: launching it again presents the window of the one that's
    running, which owns the server, if it started one."""

    def __init__(self, base, native=False):
        super().__init__(application_id=APP_ID)
        self.base = base
        self.native = native  # whether base is this machine's own, to start if it isn't up
        self.server = None  # the native server this started
        self.failure = None  # why there's no server to wait for

    def do_shutdown(self):
        # the native server this started goes with it; one it found running stays
        if self.server and self.server.poll() is None:
            try:
                os.killpg(self.server.pid, signal.SIGTERM)
                self.server.wait(timeout=10)
            except subprocess.TimeoutExpired:
                os.killpg(self.server.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        Gtk.Application.do_shutdown(self)

    def do_startup(self):
        Gtk.Application.do_startup(self)
        # the icon installed beside this script (share/icons), found even when
        # run with nix run, before anything put it in the icon theme's path
        icons = Path(__file__).resolve().parent.parent / "icons"
        if icons.is_dir():
            Gtk.IconTheme.get_for_display(Gdk.Display.get_default()).add_search_path(str(icons))
        Gtk.Window.set_default_icon_name(APP_ID)
        # Only the primary instance gets here, so only it starts a server
        if self.native and not answering(self.base):
            found = server_command()
            if found:
                self.server = start_native(*found)
            else:
                self.failure = ("No overbee answers here, and there's none to start. "
                                "Set OVERBEE_ROOT to a checkout, or OVERBEE_URL.")

    def do_activate(self):
        window = self.get_active_window() or next(iter(self.get_windows()), None)
        if window:
            window.present()
            return
        if not self.server and not self.failure:
            Window(self, self.base).present()
            return
        # a window that waits for the server, then gives way to the real one
        waiting = Gtk.ApplicationWindow(application=self, title="Overbee", default_width=1400, default_height=900)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12, valign=Gtk.Align.CENTER, halign=Gtk.Align.CENTER)
        spinner = Gtk.Spinner(spinning=True, width_request=32, height_request=32)
        label = Gtk.Label(label="Starting overbee on this machine…", wrap=True, max_width_chars=60)
        box.append(spinner)
        box.append(label)
        waiting.set_child(box)
        waiting.present()
        if self.failure:
            spinner.set_spinning(False)
            label.set_label(self.failure)
            return
        started = GLib.get_monotonic_time()

        def check():
            if answering(self.base):
                Window(self, self.base).present()
                waiting.destroy()
                return False
            if self.server.poll() is not None or GLib.get_monotonic_time() - started > 180_000_000:
                spinner.set_spinning(False)
                label.set_label(f"overbee didn't start. See {SERVER_LOG}")
                return False
            return True

        GLib.timeout_add(250, check)


def main():
    parser = argparse.ArgumentParser(description="Overbee's desktop app")
    parser.add_argument("--url", default=os.environ.get("OVERBEE_URL"),
                        help=f"the overbee to open (OVERBEE_URL), or else this machine's own on port {NATIVE_PORT} "
                             "(OVERBEE_NATIVE_PORT), started if it isn't running: the packaged server "
                             "(OVERBEE_SERVER), or a checkout's (OVERBEE_ROOT)")
    args, rest = parser.parse_known_args()
    GLib.set_prgname("overbee-desktop")
    app_holder = []
    # SIGTERM or Ctrl+C quits as the X does, stopping the server this started
    for signum in (signal.SIGTERM, signal.SIGINT):
        GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signum, lambda: (app_holder and app_holder[0].quit(), False)[1])
    GLib.set_application_name("Overbee")
    app = App(args.url or f"http://localhost:{NATIVE_PORT}", native=not args.url)
    app_holder.append(app)
    return app.run([sys.argv[0], *rest])


if __name__ == "__main__":
    sys.exit(main())
