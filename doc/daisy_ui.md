# daisyUI and ViewComponent

Moves Overbee's UI onto daisyUI components and its view partials onto
ViewComponent, in one pass, as each view gets rewritten for one anyway.

## Goals

- Every interactive or decorative element uses a daisyUI component class
  (`btn`, `input`, `select`, `toggle`, `range`, `list`, `modal`, `tabs`,
  `status`, `skeleton`, `alert`, `navbar`, `card`, `join`, `collapse`), so
  colors and sizes come from one theme rather than hand-picked zinc/amber
  utilities.
- Every partial, and the `claude_summary` helper, becomes a ViewComponent
  under `app/components`, with a spec under `spec/components`.
- Behavior is unchanged: the Stimulus controllers, the turbo frames and morphs,
  and the request specs keep working, with the same targets and actions.
- The look stays close to today's: dark, near-black terminal background, amber
  accent, compact.

## Out of scope

- `public/*.html` error pages, which are static and don't load the app's CSS.
- The emulators' own stylesheets (`emulators/*/adapter.css`, vendored CSS).
- Layouts stay Rails layouts. ViewComponent doesn't replace them, though their
  pieces (header, flash) become components.

## Installing daisyUI

The app builds CSS with the standalone tailwindcss binary (nixpkgs'
`tailwindcss_4`, through `tailwindcss-rails`), and has no Node toolchain. So
daisyUI goes in the way its Rails guide describes for standalone Tailwind:

- Vendor `daisyui.mjs` and `daisyui-theme.mjs` from the v5.8.0 release into
  `app/assets/tailwind/`, next to `application.css`.
- `@plugin "./daisyui.mjs" { themes: false; }` loads the components without the
  stock themes.
- `@plugin "./daisyui-theme.mjs" { name: "overbee"; default: true; … }` defines
  one dark theme from the colors in use today:

  | token            | today                    | value     |
  | ---------------- | ------------------------ | --------- |
  | base-100         | page/terminal background | `#0f1115` |
  | base-200         | zinc-900, sheets, inputs | `#18181b` |
  | base-300         | zinc-800, borders, keys  | `#27272a` |
  | base-content     | zinc-200                 | `#e4e4e7` |
  | primary          | amber-500                | `#f59e0b` |
  | primary-content  | black                    | `#000000` |
  | neutral          | zinc-800                 | `#27272a` |
  | success          | emerald-500              | `#10b981` |
  | warning          | amber-500                | `#f59e0b` |
  | error            | red-400                  | `#f87171` |
  | info             | sky-400                  | `#38bdf8` |

  Small radii (`--radius-field: 0.25rem`, `--radius-box: 0.5rem`) and the
  default field size keep it compact.

## Installing ViewComponent

- `gem "view_component"` (4.x).
- Components live in `app/components`, each a `.rb` class with a sidecar
  `.html.erb` template (or an inline `call` when it's one tag).
- Tailwind v4 scans the whole project for class names, so `app/components` is
  picked up without configuration.
- Specs use `ViewComponent::TestHelpers` and `render_inline`, in
  `spec/components`.

## Component map

| Today                                   | Component                     | daisyUI                                     |
| --------------------------------------- | ----------------------------- | ------------------------------------------- |
| header in `layouts/application`         | `AppHeaderComponent`          | `navbar`, `btn btn-ghost btn-sm`            |
| `shared/_flash`                         | `FlashComponent`              | `alert alert-error` / `alert-info` (soft)   |
| `shared/_emulator_switcher`             | `EmulatorSwitcherComponent`   | `select select-sm`                          |
| status dots (host, skeleton, terminal)  | `StatusComponent`             | `status status-success/warning/error`       |
| `dashboard/_host_frame` + `_host`       | `HostComponent`               | `list`, `list-row`, `collapse`, `btn`       |
| session `<li>` in `_host`               | `SessionRowComponent`         | `list-row`, `btn btn-ghost btn-xs`          |
| `ApplicationHelper#claude_summary`      | `ClaudeSummaryComponent`      | `text-info` / `text-error` / muted          |
| `dashboard/_host_skeleton`              | `HostSkeletonComponent`       | `skeleton`, `list`                          |
| `dashboard/_refresh_settings`           | `RefreshSettingsComponent`    | `toggle`, `range`, `input input-xs` (with an `s` suffix inside) |
| per-host refresh controls around frame  | `HostPanelComponent`          | `btn btn-ghost btn-xs btn-square`           |
| new session form in `dashboard/show`    | `NewSessionFormComponent`     | `card`, `input`, `select`, `btn-primary`    |
| sign-in button                          | (stays in `sessions/new`)     | `card`, `btn btn-primary btn-lg`            |
| terminal header                         | `TerminalHeaderComponent`     | `btn btn-ghost btn-sm btn-square`, `tabs`   |
| key bar                                 | `KeyBarComponent`             | `btn btn-sm`, armed = `btn-primary`         |
| compose / copy / exit / menu dialogs    | `SheetComponent` (with an `actions` slot) | `modal modal-bottom`, `modal-box`, `modal-action` |

The dashboard controller renders `HostComponent` for a host's frame (with
`layout: false`, as the partial had none), and `ApplicationHelper`, whose only
method was `claude_summary`, is deleted. Components that build turbo frames
include `Turbo::FramesHelper`, as ViewComponent doesn't include app helpers.
Buttons inside sheets are `btn-neutral`, since a plain `btn` is base-200, the
sheet's own color.

## JavaScript touch points

Kept to the class names the controllers set, nothing structural:

- `terminal_controller#setModifier` toggles `btn-primary` instead of `armed`.
- `terminal_controller#showWindows` builds `tab` / `tab tab-active` buttons
  instead of `window-tab`; Claude state stays on `data-claude`, styled in CSS
  with the theme's `--color-info` and `--color-error`.
- `terminal_controller#showState` sets the `status-*` class matching the
  connection state, alongside the existing `data-state`.
- `refresh-all` keeps setting `indeterminate`, which daisyUI's `toggle` styles.

## CSS that stays custom

The terminal page's layout, which no component covers: `.terminal-page`
(visual-viewport sizing, safe-area padding), `.terminal-screen`, the key bar's
scroll strip and safe-area padding, the copy sheet's monospace text, and the
`data-claude` tab colors. Everything else in `app/assets/tailwind/application.css`
(header buttons, status dots, window tabs, key buttons, sheets, sheet actions,
menu grid, font stepper) is deleted in favor of daisyUI classes.

## Size

daisyUI's plugin emits every component, not only those used: the minified CSS
goes from 25KB (6KB gzipped) to 332KB (48KB gzipped). It's fingerprinted and
cached, so this stays as is. If it matters later, `include: …` on the
`@plugin` line limits it to named components (and base pieces such as
`properties`, `rootcolor`, `rootscrolllock`, `scrollbar`, `svg`), at the cost of
new classes silently doing nothing until they're added to the list.

## Steps

1. Vendor daisyUI, define the theme, add the view_component gem.
2. Build the shared components: status, flash, emulator switcher, app header.
3. Dashboard: host, session row, Claude summary, skeleton, refresh settings,
   host controls, new session form; render the host component from the
   controller; delete the partials and helper.
4. Sign-in page.
5. Terminal page: header, key bar, sheets; update the terminal controller's
   class names; trim `application.css`.
6. Component specs; run the full suite.
7. Check every page in the dev server at phone and desktop widths, including
   the terminal's dialogs, and compare with screenshots taken before.

## Risks

- daisyUI's `input`/`select` default to a 20rem clamp; the new session grid
  needs `w-full` on its fields so the columns still fit as they do now.
- `modal` adds its own backdrop and centering; `modal-bottom` keeps the sheet at
  the bottom, and `modal-box` gets `max-w-2xl` to match today's 640px.
- daisyUI's `btn` is 40px tall by default; the key bar keeps its 38px touch
  height with `btn-sm` plus a height override. Its keys get their base-300 color
  from CSS on `.key-bar .btn:not(.btn-primary)`, since a `bg-*` utility or
  `btn-neutral` (defined after `btn-primary`) would hide the armed color.
- Turbo morphs on the host frame must keep the projects `<details>` open state
  (`poll#keepDisclosure`), which still works with `collapse` on `<details>`.
