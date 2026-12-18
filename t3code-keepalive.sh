#!/bin/bash
#
# Reopen T3 Code when it crashes.
#
# Follows the app's main process and, when it exits, reads how it ended from the
# system log. Quitting the app is a clean exit with code 0 and is left alone.
# Any other exit code, or death by a signal, reopens the app. When the log has
# no answer, a new crash report counts as a crash, and without one the app
# stays closed.
#
# A crash within QUICK_SECS of starting is a quick one. After MAX_QUICK of those
# in a row the app stays closed until it is started by hand, so a crash on
# startup cannot loop.
#
# Runs for the whole login session from the com.ivan.t3code-keepalive
# LaunchAgent. Set T3_KEEPALIVE_APP to watch another app bundle.

set -u

export PATH="/usr/bin:/bin:/usr/sbin:/sbin"

APP="${T3_KEEPALIVE_APP:-/Applications/T3 Code (Beta).app}"
QUICK_SECS=60
MAX_QUICK=3
REPORTS="$HOME/Library/Logs/DiagnosticReports"
MARKER="${TMPDIR:-/tmp}/t3code-keepalive.marker"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }

plist_value() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist" 2>/dev/null; }

BUNDLE_ID=$(plist_value CFBundleIdentifier)
EXECUTABLE=$(plist_value CFBundleExecutable)
if [ -z "$BUNDLE_ID" ] || [ -z "$EXECUTABLE" ]; then
    log "cannot read $APP/Contents/Info.plist, retrying in 5 minutes"
    sleep 300
    exit 1
fi

# An app opened from the Dock, Finder or `open` is a launchd job labelled
# application.<bundle id>.<numbers>.
app_pid() {
    launchctl list | awk -v prefix="application.$BUNDLE_ID." \
        'index($3, prefix) == 1 && $1 ~ /^[0-9]+$/ { print $1; exit }'
}

# Prints what launchd reported for the pid: "0, 0, 0" for a clean exit,
# "0, 0, 256" for exit code 1, "2, 5, 5" for death by signal 5.
logged_exit() {
    /usr/bin/log show --last 3m --style compact --predicate \
        "process == \"runningboardd\" AND eventMessage CONTAINS \"application.$BUNDLE_ID.\" AND eventMessage CONTAINS \":$1] termination reported by launchd\"" 2>/dev/null |
        sed -nE 's/.*termination reported by launchd \(([0-9, ]+)\).*/\1/p' | tail -1
}

new_crash_report() {
    [ -n "$(find "$REPORTS" -maxdepth 1 -name "$EXECUTABLE-*.ips" -newer "$MARKER" 2>/dev/null | head -1)" ]
}

# The log line lands within a second. A crash report takes up to half a minute.
exit_reason() {
    local reason
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        reason=$(logged_exit "$1")
        if [ -n "$reason" ]; then echo "$reason"; return; fi
        if new_crash_report; then echo "crash report"; return; fi
        sleep 3
    done
}

log "watching $APP ($BUNDLE_ID)"
quick=0

while :; do
    pid=$(app_pid)
    if [ -z "$pid" ]; then
        sleep 5
        continue
    fi

    seen=$(date +%s)
    touch "$MARKER"
    while kill -0 "$pid" 2>/dev/null; do sleep 2; done
    uptime=$(( $(date +%s) - seen ))

    reason=$(exit_reason "$pid")
    if [ "$reason" = "0, 0, 0" ]; then
        log "pid $pid quit normally after ${uptime}s"
        quick=0
        continue
    fi
    if [ -z "$reason" ]; then
        log "pid $pid exited after ${uptime}s, cause unknown, leaving it closed"
        quick=0
        continue
    fi

    if [ "$uptime" -lt "$QUICK_SECS" ]; then quick=$((quick + 1)); else quick=0; fi
    if [ "$quick" -ge "$MAX_QUICK" ]; then
        log "pid $pid crashed ($reason) after ${uptime}s, $quick quick crashes in a row, leaving it closed"
        quick=0
        continue
    fi

    log "pid $pid crashed ($reason) after ${uptime}s, reopening"
    open "$APP" || log "open failed"
done
