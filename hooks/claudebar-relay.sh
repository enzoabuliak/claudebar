#!/bin/bash
# Relays a Claude Code hook payload (JSON on stdin) to the ClaudeBar daemon over
# its unix socket, and passes the daemon's reply (if any) back on stdout.
#
# For most events the daemon reads the payload and closes with no reply, so this
# returns immediately with empty stdout. For a PermissionRequest the daemon
# holds the connection open until you tap Allow/Deny on the Touch Bar, then
# writes the decision JSON — which becomes this hook's stdout and answers the
# prompt. If the daemon is down, we drain stdin and exit cleanly so Claude falls
# back to its normal prompt; a stopped ClaudeBar never breaks a session.
SOCKET="$HOME/.claudebar/claudebar.sock"

if [ -S "$SOCKET" ]; then
  /usr/bin/nc -U "$SOCKET"
else
  cat > /dev/null
fi

exit 0
