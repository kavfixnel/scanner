#!/usr/bin/env bash
# Runs one of the skill's tools inside Blender, so nothing but Blender and FFmpeg has to be installed.
# Usage: run.sh prepare|view|photo|color|texture|build|things|compare|test [arguments]
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tool="${1:-}"; [ $# -gt 0 ] && shift
case "$tool" in
  prepare|view|photo|color|texture|build|things|compare) script="$here/$tool.py" ;;
  test) script="$here/../tests/run_tests.py" ;;
  *) sed -n '2,3p' "$0" | cut -c3-; exit 2 ;;
esac
blender="${BLENDER:-}"
if [ -z "$blender" ]; then
  for b in "$(command -v blender || true)" /Applications/Blender.app/Contents/MacOS/Blender "$HOME/Applications/Blender.app/Contents/MacOS/Blender"; do
    if [ -n "$b" ] && [ -x "$b" ]; then blender="$b"; break; fi
  done
fi
[ -n "$blender" ] || { echo "Blender was not found. Install it, or set BLENDER to its program file." >&2; exit 1; }
PYTHONDONTWRITEBYTECODE=1 exec "$blender" -q -b --factory-startup -noaudio --python-exit-code 1 --python "$script" -- "$@"
