#!/bin/bash
# One-click easy installer launcher for Linux.
# Finds tools/install_data.py relative to this launcher, runs it, and pauses
# on errors (or after success when a terminal is attached) so the result stays visible.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

pause_if_interactive() {
    if [ "${FLIGHTPATH_NO_PAUSE:-0}" = "1" ]; then return; fi
    if [ -t 0 ] && [ -t 1 ]; then
        read -r -p "Press Enter to close..." _ || true
    elif [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v zenity >/dev/null 2>&1; then
        zenity --info --no-wrap --text="$1" >/dev/null 2>&1 || true
    fi
}

PY="${FLIGHTPATH_PYTHON:-}"
if [ -z "$PY" ]; then
    for candidate in python3 python; do
        if command -v "$candidate" >/dev/null 2>&1; then PY="$candidate"; break; fi
    done
fi
if [ -z "$PY" ]; then
    echo "Python 3 was not found."
    echo "Install it from https://www.python.org/downloads/ (or your package manager), then run this again."
    pause_if_interactive "Python 3 was not found. Install it from https://www.python.org/downloads/ and try again."
    exit 1
fi

"$PY" "$DIR/tools/install_data.py" "$@"
status=$?
if [ "$status" -ne 0 ]; then
    echo
    echo "The installer did not finish. Read the message above, then try again."
    pause_if_interactive "The installer did not finish. Check the Terminal window for details."
    exit "$status"
fi
echo
echo "Restart World of Warcraft if it is open, then enable FlightpathTouhou_Data"
echo "in the AddOns list."
pause_if_interactive "FlightpathTouhou data installed. Restart WoW and enable FlightpathTouhou_Data in the AddOns list."
exit 0
