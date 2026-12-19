# Trellis pack-check --env-hook for WinUITheme: sourced before each render
# with the appearance as $1 (light, dark or contrast). light and dark go to
# trellis-render's --appearance as without a hook; contrast renders the
# light scheme with the theme's high contrast on (WinUIThemeHighContrast),
# as Tests/Trellis/header's header-shot does, so the pack's fills and
# strokes are seen in high contrast too.
#
# Copyright (C) 2026 Daniel Boyd
# Licensed under the GNU LGPL, version 2.1 or later; see COPYING.LIB.

case "$1" in
  contrast) winui_appearance=light; winui_extra=(-WinUIThemeHighContrast YES) ;;
  *)        winui_appearance=$1;   winui_extra=() ;;
esac
# pack-check calls render ARGS... with no --appearance when a hook is
# given: wrap its render so the appearance and the theme's setting follow.
# (Once: pack-check sources the hook in a fresh subshell per render.)
if ! declare -f winui_pack_check_render > /dev/null; then
  eval "$(declare -f render | sed '1s/^render /winui_pack_check_render /')"
fi
render() { winui_pack_check_render "$@" --appearance "$winui_appearance" "${winui_extra[@]}"; }
