#!/usr/bin/env bash
# Fork-only. Drives the GTK app on a virtual display and fails unless what
# this branch adds to it works: launch, swap_split, move_split_to_new_window
# and move_split_to_new_tab.
#
#   dbus-run-session -- xvfb-run -a gtk-smoke-test.sh <ghostty binary>
#
# Needs xdotool, wmctrl and a window manager (openbox) on the PATH.
set -euo pipefail

ghostty=$1
work=$(mktemp -d)
log=$work/ghostty.log

main() {
    start_ghostty

    echo "launch: an overlay gets the screen, and its result is pasted"
    a=$(focused)
    run "stty size > $work/a.size; echo marker-\$((6 * 7))"
    wait_for "$work/a.size"
    xdotool key F1
    wait_for "$work/overlay.done"
    grep -q "marker-42" "$work/overlay.input" || fail "the overlay did not get the screen"
    [ "$(cat "$work/overlay.tty")" = "$a" ] || fail "the overlay was not told the tty it came from"
    [ "$(cut -d' ' -f1 "$work/overlay.size")" = "$(cut -d' ' -f1 "$work/a.size")" ] ||
        fail "the overlay was not zoomed: $(cat "$work/overlay.size") in a terminal of $(cat "$work/a.size")"
    pasted overlay

    echo "launch: a tab, and its result is pasted"
    xdotool key F2
    wait_for "$work/tab.done"
    pasted tab

    echo "swap_split: the split moves, and keeps the focus"
    xdotool key F3 # a | b
    sleep 1
    b=$(focused)
    xdotool key F3 # a | b | c, focus on c
    sleep 1
    c=$(focused)
    [ "$a" != "$b" ] && [ "$b" != "$c" ] && [ "$a" != "$c" ] || fail "expected three terminals: $a $b $c"
    xdotool key F4 # a | c | b
    sleep 1
    [ "$(focused)" = "$c" ] || fail "the swapped split lost the focus"
    xdotool key F6 # to the right: b. Without the swap that wraps around to a.
    sleep 1
    right=$(focused)
    [ "$right" = "$b" ] || fail "the splits did not swap: $right is to the right of $c (a=$a b=$b)"

    echo "move_split_to_new_window: a second window, with the same terminal"
    [ "$(windows)" = 1 ] || fail "expected one window, found $(windows)"
    shells=$(started)
    xdotool key F7
    sleep 2
    [ "$(windows)" = 2 ] || fail "expected two windows, found $(windows)"
    moved=$(focused)
    [ "$moved" = "$b" ] || fail "the new window holds $moved, not the moved terminal $b"

    echo "move_split_to_new_tab: a tab of its own in the same window, with the same terminal"
    xdotool key F3 # b | d in the new window, focus on d
    sleep 1
    d=$(focused)
    [ "$d" != "$b" ] || fail "expected a new terminal next to $b"
    xdotool key F8
    sleep 2
    [ "$(windows)" = 2 ] || fail "expected two windows still, found $(windows)"
    [ "$(focused)" = "$d" ] || fail "the moved terminal $d lost the focus"
    xdotool key F6 # to the right: nothing. Next to b that wraps around to b.
    sleep 1
    [ "$(focused)" = "$d" ] || fail "$d is still a split next to $b"

    # The window and the tab each began with a terminal of their own, which
    # the moved one replaced before it could start a shell.
    [ "$(started)" = "$((shells + 1))" ] ||
        fail "the two moves started $(($(started) - shells)) shells, not the one of the split for the tab"

    echo ok
}

start_ghostty() {
    export XDG_CONFIG_HOME=$work/config XDG_RUNTIME_DIR=$work/run
    export GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1 NO_AT_BRIDGE=1
    mkdir -p "$XDG_CONFIG_HOME/ghostty" "$XDG_RUNTIME_DIR"
    chmod 700 "$XDG_RUNTIME_DIR"

    # What a launched command is given, written where the test can read it.
    cat > "$work/probe.sh" <<EOF
#!/bin/sh
echo "\$GHOSTTY_LAUNCH_TTY" > $work/\$1.tty
stty size > $work/\$1.size
[ -n "\$GHOSTTY_LAUNCH_INPUT" ] && cp "\$GHOSTTY_LAUNCH_INPUT" $work/\$1.input
printf ': > $work/%s.pasted' "\$1" > "\$GHOSTTY_LAUNCH_RESULT"
: > $work/\$1.done
sleep 0.5
EOF

    # The shell of a terminal, which leaves a line each time it starts.
    cat > "$work/shell.sh" <<EOF
#!/bin/sh
echo >> $work/started
exec /bin/bash --norc --noprofile
EOF

    cat > "$XDG_CONFIG_HOME/ghostty/config" <<EOF
command = /bin/sh $work/shell.sh
confirm-close-surface = false
window-save-state = never
keybind = f1=launch:overlay,screen,/bin/sh $work/probe.sh overlay
keybind = f2=launch:tab,/bin/sh $work/probe.sh tab
keybind = f3=new_split:right
keybind = f4=swap_split:left
keybind = f6=goto_split:right
keybind = f7=move_split_to_new_window
keybind = f8=move_split_to_new_tab
EOF

    openbox &
    "$ghostty" > "$log" 2>&1 &
    xdotool search --sync --onlyvisible --class ghostty > /dev/null
    sleep 3
}

# Types a command line into the focused terminal.
run() {
    xdotool type --delay 20 "$1"
    xdotool key Return
}

# Prints the tty of the focused terminal, by asking its shell.
focused() {
    rm -f "$work/focused"
    run "tty > $work/focused.new && mv $work/focused.new $work/focused"
    wait_for "$work/focused"
    cat "$work/focused"
}

# The result of a launched command is pasted, once the command is gone, at
# the prompt of the terminal the key was pressed in. Return runs it.
pasted() {
    sleep 1
    xdotool key Return
    wait_for "$work/$1.pasted"
}

wait_for() {
    for _ in $(seq 100); do
        [ -e "$1" ] && return
        sleep 0.1
    done

    fail "timed out waiting for ${1##*/}"
}

windows() {
    wmctrl -l | wc -l
}

# The number of shells that terminals have started.
started() {
    wc -l < "$work/started"
}

fail() {
    echo "FAILED: $1" >&2
    echo "--- ghostty log" >&2
    grep -v DMABUF "$log" | tail -40 >&2
    exit 1
}

main
