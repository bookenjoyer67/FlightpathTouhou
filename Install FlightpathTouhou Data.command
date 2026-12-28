#!/bin/bash
# One-click easy installer launcher for macOS (double-click this file).
# Finds tools/install_data.py relative to this launcher, runs it, and keeps
# the window open on errors (and after success) so the result is readable.
DIR="$(cd "$(dirname "$0")" && pwd)"

pause_dialog() {
    if [ "${FLIGHTPATH_NO_PAUSE:-0}" = "1" ]; then return; fi
    if [ -t 0 ] && [ -t 1 ]; then
        read -r -p "Press Enter to close..." _ || true
    elif command -v osascript >/dev/null 2>&1; then
        osascript -e "display dialog \"$1\" buttons {\"OK\"} default button 1" >/dev/null 2>&1 || true
    fi
}

PY="${FLIGHTPATH_PYTHON:-}"
if [ -z "$PY" ]; then
    for candidate in python3 /usr/bin/python3 /usr/local/bin/python3 /opt/homebrew/bin/python3; do
        if command -v "$candidate" >/dev/null 2>&1; then PY="$candidate"; break; fi
    done
fi
if [ -z "$PY" ]; then
    echo "Python 3 was not found on this Mac."
    echo "Please install Python 3 from https://www.python.org/downloads/ and run this again."
    pause_dialog "Python 3 was not found. Install it from https://www.python.org/downloads/ and try again."
    exit 1
fi

"$PY" "$DIR/tools/install_data.py" "$@"
status=$?
if [ "$status" -ne 0 ]; then
    echo
    echo "The installer did not finish. Read the message above, then try again."
    pause_dialog "The installer did not finish. Check the Terminal window for details."
    exit "$status"
fi
echo
echo "Restart World of Warcraft if it is open, then enable FlightpathTouhou_Data"
echo "in the AddOns list."
pause_dialog "FlightpathTouhou data installed. Restart WoW and enable FlightpathTouhou_Data in the AddOns list."
exit 0
