# Trellis role pack

`Resources/Trellis/roles.trellis` is WinUITheme's role pack for
[Trellis](https://github.com/danjboyd/gnustep-trellis): one `<component>` per
role, so standard Trellis markup (`<card>`, `<banner kind="warning">`,
`<row-list>`, `<dialog>` and the rest) draws as WinUI 3 / Fluent under this
theme. Trellis finds it in the theme bundle (`Resources/Trellis/roles.trellis`,
step 2 of its lookup) when WinUITheme is the active theme. The role names and
props belong to Trellis (`docs/design-roles.md`, `Source/View/TRRoles.m`); the
pack only decides the look. A role the pack leaves out falls through to
Trellis's fallback.

## What each role draws as

| Role | WinUI | Notes |
|---|---|---|
| tag | small rounded label, 4 px radius, 12 px | colour from kind |
| badge | InfoBadge: accent pill, 11 px count | |
| card | Card: layer fill (a step lighter than the window), 1 px stroke, 8 px radius, no shadow | `kind`: InfoBar's severity fill (success, caution, critical) under the same neutral stroke |
| group | header over a SettingsCard | |
| empty-state | centred 48 px icon, 20 px (Subtitle) title, caption text, actions | |
| banner | InfoBar, severity from kind: its severity fill under a neutral stroke, 4 px radius | every button shown |
| row-list, list-row | ListView items on cards, 4 px apart; an accent bar on the selected row | |
| entry-row | TextBox header above the field | `end` slot beside the field |
| nav-sidebar, nav-item | NavigationView pane: 38 px items, an accent bar on the selection, InfoBadge counts | |
| toast | light-dismiss InfoBar, 8 px radius | placed by Trellis |
| dialog | ContentDialog: body, then the buttons in a footer band, equal widths | |
| avatar, avatar-group | PersonPicture: semibold initials on a circle; stacked in a group, with a "+N" circle | the colour is the person's, picked by Trellis from the name |
| disclosure | Expander: a card whose header line opens its content under a divider | Trellis turns the chevron |

Colours come only from Trellis's `--tr-*` tokens, which follow the system
colours this theme sets, so light, dark and high contrast all work. Sizes are
the WinUI boards' (gnustep-mail-ai `docs/plans/roles-boards`, a054a54).

## Kinds, placement and tokens

Needs Trellis 0.13.1 or later: an older one doesn't know `avatar`,
`avatar-group` and `disclosure`, and refuses a pack that names them.

- **Button and field kinds** use the theme's own controls, not CSS fills:
  - `primary`: AccentButton (`-tr-theme-style: accent`, which calls
    `-setGSThemeStyle:@"accent"`);
  - `secondary`, `destructive`, `pill`: a plain Button, with nothing declared
    (an empty `<kind>` stops Trellis's fallback fill); `confirm=` adds the
    flyout for a destructive one;
  - `flat`, `close`: the subtle borderless button (`-tr-bordered: no`);
  - `undo`: a hyperlink-style borderless button;
  - `field search`: the theme's search field (AutoSuggestBox look), 300 px;
  - `field title`: no border, transparent, 20 px bold.
- **Placement.** Command bar: primary first, then secondary, flat, undo,
  destructive, the search field in the middle, the app's `slot="end"` items,
  close. ContentDialog: primary first, close last. Toasts: `bottom-end`.
- **Tokens** (`<theme-tokens>`): 2/4/8 px radii, WinUI's 2-24 px spacing,
  Caption 12 and Subtitle 20, so an app's own `var(--tr-space-m)` and
  `var(--tr-radius)` match WinUI too.
- **view-switcher** (Trellis 0.13.4): `kind="scope"`, which items show (Mine |
  Everyone), is WinUI's SelectorBar: plain labels with an accent pill under the
  chosen one (`-tr-theme-style: selector-bar`, which calls
  `-setGSThemeStyle: @"selector-bar"` on the segmented control). A label
  dims under the pointer and more while held, an item is picked as the button
  comes up over it, and its pill grows in. The default,
  `kind="view"`, how they show (Table | List), stays the Segmented control.

## Loading ring

Trellis's `<progress>` is always a bar. WinUI shows a ProgressRing for a page
or pane that's loading, so the theme draws an indeterminate bar in a square
frame as one:

```xml
<progress indeterminate="yes" a11y-label="Loading"
          style="width: 32px; min-width: 32px; height: 32px"/>
```

Under another theme it stays a short bar. QuirkProbe's `progress-square-ring`
covers it.

## Icons

`icon=` names are GNOME symbolic names, as `TRIcon` asks `+[NSImage imageNamed:]`
for them, with and without `-symbolic`. On Windows the theme names an image for
each entry of `Resources/FluentIcons.plist` (`mail-attachment-symbolic` gets
Attach, E723), drawn with the system's Segoe Fluent Icons, or Segoe MDL2 Assets
on Windows 10, as WinUI's FontIcon draws it:

- **Vector:** the glyph is sharp at every scale.
- **Colour:** it's drawn in the theme's text colour, so it reads in light, dark
  and high contrast.
- **Fallbacks:** names that aren't in the table, an image an app has already
  loaded under one of the names, and systems without either font (Linux) all
  keep the app's own images.
- **No font shipped:** the theme never bundles the fonts.

QuirkProbe's `fluent-icon-*` checks cover it.

## Title bar (window-header)

Trellis's `<window-header>` (draft/0.13 f28e806 and later) calls two NSWindow
hooks where the window answers them; the theme adds both
(`Source/Native/WinUIThemeCaption.m`):

- `-setGSThemeSubtitle:` puts the subtitle after the title in the caption,
  "Title · Subtitle", as WinUI's TitleBar shows it.
- `-setGSThemeTitlebarAccessoryView:` takes the header's search box into the
  caption, centred, as WinUI's TitleBar holds an AutoSuggestBox. It's a click
  target, and the row around it still drags the window. It answers NO where the
  theme doesn't draw the caption (a stock libs-back, Linux, another theme), so
  the header keeps the search box in its toolbar.

QuirkProbe's `titlebar-header-*` checks cover both.

**The page title in the header's row.** Windows 11 apps often name the app in
the title bar and the page in the row below. An app asks for that with a pack
of its own, so the theme's other apps keep their titles in the title bar:

```xml
<components roles-version="1" header-title-placement="header"
            header-order="view-switcher, flexible-space, search, secondary, primary, end, close"/>
```

registered with `+[TRRolePack registerPack:forTheme:]` for `WinUITheme`. The
rest still comes from this pack, which draws the title as Subtitle (20 px
semibold) and the subtitle beside it as Caption. `Tests/Trellis/header` is an
example, and CI photographs it.

## Checking

`trellis-render --theme WinUITheme` on Trellis's
`Tests/Markup/good/roles.trellis`, run on CI (GNUstep apps aren't launched on
the shared Windows VM).

## Colours

The pack sets `--tr-surface` to the theme's `surfaceColor`, WinUI's card
layer (CardBackgroundFillColorDefault: #FAFAFB light, #2A2A2A dark, the
window colour in high contrast). Without it, Trellis falls back to
`Canvas`, the theme's text background, which is the window colour, so
cards, settings groups and list rows would sit flat on the page.
`--tr-success-background` and `--tr-danger-background` are InfoBar's
SystemFillColorSuccessBackground and SystemFillColorCriticalBackground,
from the theme's `successBackgroundColor` and `criticalBackgroundColor`.
