#!/usr/bin/env bash
# secure-agents box platform: the agent CLIs in the box image and OpenShell in the VM.
# The real work is the repo's box/update.sh (resolve latest versions with a 48 h cooldown,
# build, provision the VM, run the boundary tests, roll back on failure). That takes longer
# than aidev_update's 10-minute step cap, so when updates exist it runs as a transient
# systemd user unit and this step returns at once.
#   follow:  journalctl --user -u secure-agents-update -f
repo=${SECURE_AGENTS_DIR:-$HOME/DEV/AI/secure-agents}
if [ ! -x "$repo/box/update.sh" ]; then echo "secure-agents not found at $repo (set SECURE_AGENTS_DIR); skipping"; exit 0; fi
if systemctl --user is-active -q secure-agents-update 2>/dev/null; then
    echo "an update is already running: journalctl --user -u secure-agents-update -f"; exit 0
fi
"$repo/box/update.sh" --check
rc=$?
[ "$rc" -eq 0 ] && exit 0
[ "$rc" -eq 10 ] || exit "$rc"
systemd-run --user --quiet --collect --unit=secure-agents-update --working-directory="$repo" \
    --setenv=PATH="$PATH" --setenv=HOME="$HOME" -- "$repo/box/update.sh" || exit 1
echo "started the full update in the background (about 10-15 minutes):"
echo "  journalctl --user -u secure-agents-update -f"
