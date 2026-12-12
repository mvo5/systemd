#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Test starting VMs via io.systemd.VirtualMachine.Start() on systemd-vmspawn-invoke.socket.
set -eux
set -o pipefail

# shellcheck source=test/units/util.sh
. "$(dirname "$0")"/util.sh

if ! reason="$(can_run_vmspawn)"; then
    echo "$reason, skipping"
    exit 77
fi

# Find a kernel for direct boot
KERNEL=""
for k in /usr/lib/modules/"$(uname -r)"/vmlinuz /boot/vmlinuz-"$(uname -r)" /boot/vmlinuz; do
    if [[ -f "$k" ]]; then
        KERNEL="$k"
        break
    fi
done

if [[ -z "$KERNEL" ]]; then
    echo "No kernel found for direct VM boot, skipping"
    exit 77
fi
echo "Using kernel: $KERNEL"

MACHINE="test-vmspawn-invoke-$$"
IMAGE="$MACHINE-image"
SOCKET=/run/systemd/io.systemd.VirtualMachine
DROPIN=/run/systemd/system/systemd-vmspawn-invoke@.service.d

at_exit() {
    set +e

    if machinectl status "$MACHINE" &>/dev/null; then
        machinectl terminate "$MACHINE" 2>/dev/null
        timeout 10 bash -c "while machinectl status '$MACHINE' &>/dev/null; do sleep .5; done" 2>/dev/null
    fi

    systemctl stop 'systemd-vmspawn-invoke@*.service'
    systemctl reset-failed 'systemd-vmspawn-invoke@*.service'
    rm -rf "$DROPIN" "/var/lib/machines/$IMAGE.raw" "/var/lib/machines/$IMAGE-dir" "/run/systemd/vmspawn/$MACHINE"
    systemctl daemon-reload
}
trap at_exit EXIT

# The guest does not need to boot, we only need QEMU running. Hence boot the kernel directly, with an
# explicit root= so that no root file system is searched for in the (empty) image.
mkdir -p "$DROPIN"
cat >"$DROPIN/test.conf" <<EOF
[Service]
ExecStart=
ExecStart=systemd-vmspawn --quiet --register=yes --keep-unit --linux=$KERNEL --tpm=no --console=headless root=/dev/vda
EOF
systemctl daemon-reload

# The socket is active by default
systemctl is-active systemd-vmspawn-invoke.socket

truncate -s 64M "/var/lib/machines/$IMAGE.raw"

# The interface can be introspected, and is reachable via the registry too
varlinkctl introspect "$SOCKET" | grep >/dev/null "method Start"
test -S /run/varlink/registry/io.systemd.VirtualMachine

# Invalid parameters are refused
(! varlinkctl call "$SOCKET" io.systemd.VirtualMachine.Start "{\"name\":\"in/valid\",\"image\":\"$IMAGE\"}")
(! varlinkctl call "$SOCKET" io.systemd.VirtualMachine.Start "{\"name\":\"$MACHINE\",\"image\":\"/var/lib/machines/$IMAGE.raw\"}")
(! varlinkctl call "$SOCKET" io.systemd.VirtualMachine.Start "{\"name\":\"$MACHINE\",\"image\":\"$IMAGE\",\"configuration\":{\"cpus\":0}}")
# Also the values that stand for "not set" internally
(! varlinkctl call "$SOCKET" io.systemd.VirtualMachine.Start "{\"name\":\"$MACHINE\",\"image\":\"$IMAGE\",\"configuration\":{\"cpus\":18446744073709551615}}")
(! varlinkctl call "$SOCKET" io.systemd.VirtualMachine.Start "{\"name\":\"$MACHINE\",\"image\":\"$IMAGE\",\"configuration\":{\"memoryBytes\":18446744073709551615}}")
(! varlinkctl call "$SOCKET" io.systemd.VirtualMachine.Start "{\"name\":\"$MACHINE\",\"image\":\"$IMAGE\",\"configuration\":{\"network\":\"bogus\"}}")

# The image is looked up by name, and only disk images are booted
(! varlinkctl call "$SOCKET" io.systemd.VirtualMachine.Start "{\"name\":\"$MACHINE\",\"image\":\"$IMAGE-missing\"}") |&
    grep >/dev/null "io.systemd.VirtualMachine.NoSuchImage"
mkdir "/var/lib/machines/$IMAGE-dir"
(! varlinkctl call "$SOCKET" io.systemd.VirtualMachine.Start "{\"name\":\"$MACHINE\",\"image\":\"$IMAGE-dir\"}") |&
    grep >/dev/null "io.systemd.VirtualMachine.NoSuchImage"
(! machinectl status "$MACHINE")

# A read-only image is only booted off a snapshot
chmod 0444 "/var/lib/machines/$IMAGE.raw"
(! varlinkctl call "$SOCKET" io.systemd.VirtualMachine.Start "{\"name\":\"$MACHINE\",\"image\":\"$IMAGE\"}")
chmod 0644 "/var/lib/machines/$IMAGE.raw"

# A leftover of a machine of the same name that could not clean up does not end up in the new one
mkdir -p "/run/systemd/vmspawn/$MACHINE"
touch "/run/systemd/vmspawn/$MACHINE/leftover"

# Start a machine, the call returns once it is up
REPLY="$(varlinkctl call "$SOCKET" io.systemd.VirtualMachine.Start \
    "{\"name\":\"$MACHINE\",\"image\":\"$IMAGE\",\"configuration\":{\"ephemeral\":true,\"cpus\":2,\"memoryBytes\":268435456,\"network\":\"none\"}}")"
echo "$REPLY" | jq -e --arg m "$MACHINE" '.name == $m' >/dev/null
echo "$REPLY" | jq -e '.id | test("^[0-9a-f]{32}$")' >/dev/null
CONTROL="$(echo "$REPLY" | jq -r '.controlAddress')"
test -S "$CONTROL"
test ! -e "/run/systemd/vmspawn/$MACHINE/leftover"

# It keeps running although our connection is gone, and machined knows about it
machinectl status "$MACHINE"
test "$(machine_control_address "$MACHINE")" = "$CONTROL"

# The configuration was applied, and the machine can be controlled via the address we got
varlinkctl call "$CONTROL" io.systemd.MachineInstance.Describe '{}' |
    jq -e '.running == true and .memory.configuredBytes == 268435456' >/dev/null

# The control socket is also linked into the registry, in the directories of the interfaces it provides
LINK="/run/varlink/registry/io.systemd.MachineInstance/$MACHINE"
test -S "$LINK"
test -S "/run/varlink/registry/io.systemd.VirtualMachineInstance/$MACHINE"
varlinkctl list-registry -j |
    jq -e --arg m "$MACHINE" 'any(.[]; .interface == "io.systemd.MachineInstance" and .provider == $m)' >/dev/null
varlinkctl call "$LINK" io.systemd.MachineInstance.Describe '{}' |
    jq -e '.running == true' >/dev/null

# Anybody may connect to the control socket, but an unprivileged caller has to pass polkit
(! run0 --pipe -u testuser varlinkctl call "$CONTROL" io.systemd.MachineInstance.Pause '{}')
varlinkctl call "$CONTROL" io.systemd.MachineInstance.Describe '{}' |
    jq -e '.running == true' >/dev/null

# The name is taken now
(! varlinkctl call "$SOCKET" io.systemd.VirtualMachine.Start "{\"name\":\"$MACHINE\",\"image\":\"$IMAGE\"}") |&
    grep >/dev/null "io.systemd.VirtualMachine.MachineExists"
machinectl status "$MACHINE"

machinectl terminate "$MACHINE"
timeout 10 bash -c "while machinectl status '$MACHINE' &>/dev/null; do sleep .5; done"
# The links in the registry are removed again
timeout 10 bash -c "while test -L '$LINK'; do sleep .5; done"
test ! -L "/run/varlink/registry/io.systemd.VirtualMachineInstance/$MACHINE"
