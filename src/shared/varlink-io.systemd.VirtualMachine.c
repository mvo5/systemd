/* SPDX-License-Identifier: LGPL-2.1-or-later */

#include "bus-polkit.h"
#include "varlink-io.systemd.VirtualMachine.h"

static SD_VARLINK_DEFINE_ENUM_TYPE(
                NetworkMode,
                SD_VARLINK_FIELD_COMMENT("The machine gets no network device."),
                SD_VARLINK_DEFINE_ENUM_VALUE(none),
                SD_VARLINK_FIELD_COMMENT("The machine is connected to the host via a TAP device. systemd-networkd on the host provisions the host side."),
                SD_VARLINK_DEFINE_ENUM_VALUE(tap),
                SD_VARLINK_FIELD_COMMENT("The machine uses user mode networking. It can reach the network of the host, but cannot be reached from it."),
                SD_VARLINK_DEFINE_ENUM_VALUE(user));

static SD_VARLINK_DEFINE_STRUCT_TYPE(
                Configuration,
                SD_VARLINK_FIELD_COMMENT("If true, run the machine off a temporary snapshot of the image that is removed when the machine terminates. Defaults to false."),
                SD_VARLINK_DEFINE_FIELD(ephemeral, SD_VARLINK_BOOL, SD_VARLINK_NULLABLE),
                SD_VARLINK_FIELD_COMMENT("The number of virtual CPUs. Defaults to 1."),
                SD_VARLINK_DEFINE_FIELD(cpus, SD_VARLINK_INT, SD_VARLINK_NULLABLE),
                SD_VARLINK_FIELD_COMMENT("The amount of memory in bytes. Defaults to 2G."),
                SD_VARLINK_DEFINE_FIELD(memoryBytes, SD_VARLINK_INT, SD_VARLINK_NULLABLE),
                SD_VARLINK_FIELD_COMMENT("How the machine is connected to the network. Defaults to tap."),
                SD_VARLINK_DEFINE_FIELD_BY_TYPE(network, NetworkMode, SD_VARLINK_NULLABLE));

static SD_VARLINK_DEFINE_METHOD(
                Start,
                SD_VARLINK_FIELD_COMMENT("The name of the machine."),
                SD_VARLINK_DEFINE_INPUT(name, SD_VARLINK_STRING, 0),
                SD_VARLINK_FIELD_COMMENT("The name of the disk image to boot, as io.systemd.MachineImage.List shows it. Images that were downloaded with io.systemd.Import.Pull are found under their local name. A read-only image can only be booted if ephemeral is set in the configuration."),
                SD_VARLINK_DEFINE_INPUT(image, SD_VARLINK_STRING, 0),
                SD_VARLINK_FIELD_COMMENT("How to set up the machine. Fields that are not set get their default."),
                SD_VARLINK_DEFINE_INPUT_BY_TYPE(configuration, Configuration, SD_VARLINK_NULLABLE),
                VARLINK_DEFINE_POLKIT_INPUT,
                SD_VARLINK_FIELD_COMMENT("The name of the machine."),
                SD_VARLINK_DEFINE_OUTPUT(name, SD_VARLINK_STRING, 0),
                SD_VARLINK_FIELD_COMMENT("The 128-bit ID of the machine, formatted as hexadecimal string. A random one is generated for each machine."),
                SD_VARLINK_DEFINE_OUTPUT(id, SD_VARLINK_STRING, 0),
                SD_VARLINK_FIELD_COMMENT("The AF_VSOCK CID of the machine."),
                SD_VARLINK_DEFINE_OUTPUT(vSockCid, SD_VARLINK_INT, SD_VARLINK_NULLABLE),
                SD_VARLINK_FIELD_COMMENT("The address to reach the machine at via SSH."),
                SD_VARLINK_DEFINE_OUTPUT(sshAddress, SD_VARLINK_STRING, SD_VARLINK_NULLABLE),
                SD_VARLINK_FIELD_COMMENT("Path to the private key to authenticate with when connecting to the machine via SSH."),
                SD_VARLINK_DEFINE_OUTPUT(sshPrivateKeyPath, SD_VARLINK_STRING, SD_VARLINK_NULLABLE),
                SD_VARLINK_FIELD_COMMENT("Varlink socket address to control the running machine at. The server at this address implements io.systemd.MachineInstance and io.systemd.VirtualMachineInstance. The socket is also linked into the Varlink registry under the name of the machine, in the directories of these two interfaces."),
                SD_VARLINK_DEFINE_OUTPUT(controlAddress, SD_VARLINK_STRING, SD_VARLINK_NULLABLE),
                SD_VARLINK_FIELD_COMMENT("The name the console of the machine is registered under at the PTY broker, if it is. May be used with io.systemd.PTYBroker to attach to the console."),
                SD_VARLINK_DEFINE_OUTPUT(consoleName, SD_VARLINK_STRING, SD_VARLINK_NULLABLE));

static SD_VARLINK_DEFINE_ERROR(MachineExists);
static SD_VARLINK_DEFINE_ERROR(NoSuchImage);

SD_VARLINK_DEFINE_INTERFACE_FULL(
                io_systemd_VirtualMachine,
                "io.systemd.VirtualMachine",
                SD_VARLINK_EXPERIMENTAL,
                SD_VARLINK_INTERFACE_COMMENT("API for starting virtual machines"),
                SD_VARLINK_SYMBOL_COMMENT("How a virtual machine is connected to the network"),
                &vl_type_NetworkMode,
                SD_VARLINK_SYMBOL_COMMENT("How to set up a virtual machine"),
                &vl_type_Configuration,
                SD_VARLINK_SYMBOL_COMMENT("Start a virtual machine off a disk image. The reply is sent once the machine runs; the machine keeps running when the connection is closed. Each connection starts at most one machine."),
                &vl_method_Start,
                SD_VARLINK_SYMBOL_COMMENT("A machine with this name already exists"),
                &vl_error_MachineExists,
                SD_VARLINK_SYMBOL_COMMENT("There is no disk image with this name"),
                &vl_error_NoSuchImage);
