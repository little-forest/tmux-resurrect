#!/usr/bin/env bash

# Saves and restores windows with several panes and checks that each pane gets its
# own directory back. Self-contained: uses its own tmux servers and a temporary
# directory (left in place afterwards), so it doesn't touch the user's tmux or
# resurrect files.

CURRENT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
SCRIPTS_DIR="$CURRENT_DIR/../scripts"
STATUS=0

unset TMUX TMUX_PANE
WORK_DIR="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/resurrect.XXXXXX")" && pwd -P)"

tm() {
	tmux -S "$WORK_DIR/inner" "$@"
}

# restore uses `switch-client`, so a second server provides an attached client
outer() {
	tmux -S "$WORK_DIR/outer" -f /dev/null "$@"
}

stop_servers() {
	tm kill-server 2>/dev/null
	outer kill-server 2>/dev/null
	sleep 1
}
trap stop_servers EXIT

start_server() {
	local session_name="$1"
	tm -f "$WORK_DIR/tmux.conf" new-session -d -s "$session_name" -x 200 -y 50 -c "$WORK_DIR"
	outer new-session -d -x 200 -y 50 "env -u TMUX tmux -S '$WORK_DIR/inner' attach -t '$session_name'"
	sleep 1
}

pane_dirs() {
	tm list-panes -a -F '#{session_name}:#{window_index}.#{pane_index} #{pane_current_path}'
}

check() {
	local description="$1" expected="$2" actual="$3"
	if [ "$expected" == "$actual" ]; then
		echo "ok - $description"
	else
		echo "FAIL - $description"
		diff <(echo "$expected") <(echo "$actual")
		STATUS=1
	fi
}

saved_command() {
	awk -F'\t' -v w="$1" -v p="$2" '/^pane/ && $3 == w && $6 == p { print $11 }' "$WORK_DIR/save/last"
}

setup() {
	cat > "$WORK_DIR/tmux.conf" <<-HERE
	set -g base-index 1
	setw -g pane-base-index 1
	set -g default-shell /bin/bash
	set -g default-command "/bin/bash --norc --noprofile"
	set -g @resurrect-dir "$WORK_DIR/save"
	HERE
	mkdir -p "$WORK_DIR"/{a,b,c,d,e,f,"two  spaces","x y z"}
	# waits without a child process, so the saved command is the shell's own
	echo 'read -r _' > "$WORK_DIR/script.sh"

	start_server main
	tm new-window -d -t main:2 -c "$WORK_DIR/a"
	tm split-window -t main:2 -c "$WORK_DIR/b"
	tm split-window -t main:2 -c "$WORK_DIR/c"
	tm new-window -d -t main:3 -c "$WORK_DIR/two  spaces"
	tm split-window -t main:3 -c "$WORK_DIR/x y z"
	tm new-window -d -t main:4 -c "$WORK_DIR/d"
	tm split-window -t main:4 -c "$WORK_DIR/e"
	# the login shell flag (-l) and a script argument: not an idle shell
	tm split-window -t main:4 -c "$WORK_DIR/f" "exec /bin/bash -l '$WORK_DIR/script.sh'"
	sleep 1
	# programs can leave the pane title empty
	tm select-pane -t main:2.1 -T ""
	tm select-pane -t main:2.2 -T ""
	tm select-pane -t main:4.1 -T ""
}

main() {
	local expected
	setup
	expected="$(pane_dirs)"
	tm run-shell "'$SCRIPTS_DIR/save.sh' quiet"

	check "idle shell is not saved as a command" ":" "$(saved_command 2 1)"
	check "script run by a shell is saved" ":/bin/bash -l $WORK_DIR/script.sh" "$(saved_command 4 3)"

	# the first pane is active, so splitting the active pane would shift pane 2
	tm kill-pane -t main:2.3
	tm select-pane -t main:2.1
	tm run-shell "'$SCRIPTS_DIR/restore.sh'"
	sleep 1
	check "missing pane is restored into an existing window" "$expected" "$(pane_dirs)"

	stop_servers
	start_server 0
	tm run-shell "'$SCRIPTS_DIR/restore.sh'"
	sleep 1
	check "all panes are restored into a new server" "$expected" "$(pane_dirs)"

	exit "$STATUS"
}
main
