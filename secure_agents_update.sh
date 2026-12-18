#!/usr/bin/env bash
# secure-agents box platform (v0.3): base image, OpenShell in the VM, and agent CLIs.
# Runs `os-box update --check` first; if any component has passed its 24h cooldown,
# launches `os-box update` as a transient systemd user unit so it isn't cut off by
# aidev_update's 10-minute step timeout.
#   follow:  journalctl --user -u secure-agents-update -f
set -u

os_box=$(command -v os-box 2>/dev/null || printf '%s' "$HOME/.local/bin/os-box")
if [ ! -x "$os_box" ]; then
    echo "os-box not found at $os_box; skipping"
    exit 0
fi

if systemctl --user is-active -q secure-agents-update 2>/dev/null; then
    echo "an update is already running: journalctl --user -u secure-agents-update -f"
    exit 0
fi

vm_unit="secure-agents-vm.service"
vm_was_active=0
if systemctl --user is-active -q "$vm_unit" 2>/dev/null; then
    vm_was_active=1
fi

stop_vm_on_exit=0
cleanup() {
    if [ "$stop_vm_on_exit" -eq 1 ]; then
        systemctl --user stop "$vm_unit" 2>/dev/null || true
    fi
}
trap cleanup EXIT

if [ "$vm_was_active" -eq 0 ]; then
    if ! systemctl --user cat "$vm_unit" >/dev/null 2>&1; then
        echo "VM unit $vm_unit not found; skipping"
        exit 0
    fi
    echo "starting $vm_unit temporarily for update check..."
    systemctl --user start "$vm_unit" || exit 1
    stop_vm_on_exit=1
    ssh_cfg="${XDG_DATA_HOME:-$HOME/.local/share}/secure-agents-vm/ssh_config"
    ready=0
    for _ in $(seq 1 30); do
        if ssh -F "$ssh_cfg" -o BatchMode=yes -o ConnectTimeout=3 box-vm true 2>/dev/null; then
            ready=1
            break
        fi
        sleep 2
    done
    if [ "$ready" -ne 1 ]; then
        echo "VM did not become reachable over SSH within 60s" >&2
        exit 1
    fi
fi

check_out=$("$os_box" update --check)
rc=$?
printf '%s\n' "$check_out"
if [ "$rc" -ne 0 ]; then
    exit "$rc"
fi

if ! printf '%s\n' "$check_out" | grep -q '(update -> '; then
    exit 0
fi

# Hand VM lifecycle off to the background unit if we started it.
stop_vm_on_exit=0
if [ "$vm_was_active" -eq 0 ]; then
    systemd-run --user --quiet --collect --unit=secure-agents-update \
        --setenv=PATH="$PATH" --setenv=HOME="$HOME" -- \
        bash -c 'trap "systemctl --user stop secure-agents-vm.service 2>/dev/null || true" EXIT; "$1" update' _ "$os_box" || exit 1
else
    systemd-run --user --quiet --collect --unit=secure-agents-update \
        --setenv=PATH="$PATH" --setenv=HOME="$HOME" -- \
        "$os_box" update || exit 1
fi
echo "started the full update in the background:"
echo "  journalctl --user -u secure-agents-update -f"
