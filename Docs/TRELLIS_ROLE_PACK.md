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
| card | Card: layer fill, 1 px stroke, 8 px radius, no shadow | |
| group | header over a SettingsCard | |
| empty-state | centred 48 px icon, 18 px title, caption text, actions | |
| banner | InfoBar, severity from kind, 4 px radius | every button shown |
| row-list, list-row | ListView items on cards, 4 px apart; an accent bar on the selected row | |
| entry-row | TextBox header above the field | `end` slot beside the field |
| nav-sidebar, nav-item | NavigationView pane: 38 px items, an accent bar on the selection, InfoBadge counts | |
| toast | light-dismiss InfoBar, 8 px radius | placed by Trellis |
| dialog | ContentDialog: body, then the buttons in a footer band, equal widths | |

Colours come only from Trellis's `--tr-*` tokens, which follow the system
colours this theme sets, so light, dark and high contrast all work. Sizes are
the WinUI boards' (gnustep-mail-ai `docs/plans/roles-boards`, a054a54).

## Waiting on Trellis

- **Button and field kinds.** A theme-bundle pack has no markup form for them
  yet. What this pack will declare:
  - `primary`: the theme's AccentButton (`-setGSThemeStyle:@"accent"`), not a
    CSS fill;
  - `flat`: a borderless (subtle) button;
  - `destructive`, `pill`: a plain button, with nothing declared;
  - `field search`: the theme's search field (AutoSuggestBox look), 300 px wide;
  - `field title`: no border, transparent, 20 px bold.
- **Placement.** Header order: primary first, then secondary, flat, undo,
  destructive, the search field, close. Dialog order: primary first, close
  last. Toasts: `bottom-end`.
- **view-switcher.** It has no component in the fallback (it's a segmented
  control); WinUI's SelectorBar needs a factory or a theme-drawn style.
- **Tokens.** Trellis's `--tr-radius` and `--tr-space-*` are generic. A pack
  setting them would let an app's own layout match WinUI spacing too.

## Checking

`trellis-render --theme WinUITheme` on Trellis's
`Tests/Markup/good/roles.trellis`, run on CI (GNUstep apps aren't launched on
the shared Windows VM).
