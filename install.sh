#!/bin/bash
# Volt Pixel installer for Omarchy.
#
#   curl -fsSL https://raw.githubusercontent.com/wixisse/voltpixel-jolt/main/install.sh | bash
#
# It simply hands the repo to Omarchy's own plugin manager, so installs,
# updates and removals stay managed by `omarchy plugin ...`.

set -euo pipefail

repo="https://github.com/wixisse/voltpixel-jolt.git"
args=(--enable)

# A piped installer cannot answer Omarchy's trust prompt, so accept it on the
# user's behalf (the pipe itself is the explicit trust decision). An
# interactive run keeps the normal confirmation and bar-placement choice.
if [[ ! -t 0 ]]; then
  args+=(--yes)
fi

exec omarchy plugin add "$repo" "${args[@]}" "$@"
