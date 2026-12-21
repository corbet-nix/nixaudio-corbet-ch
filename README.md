# nixaudio

`nixaudio` is the Nix plane for a fleet-wide audio fabric. It gives every declared audio device a
stable semantic name, joins several hosts' PipeWire graphs into one pool addressed by name, and
supervises the upstream JackTrip processes that carry the media between peers. The repository
contains the NixOS, system-manager and Home Manager modules, the pinned JackTrip package, and the
checks that bind the modules to the built package. The Rust daemon, CLI and tray are not in this
repository; this flake deploys their released binaries.

A local session remains an ordinary PipeWire/WirePlumber session. Audio travels
`application -> local PipeWire -> JackTrip -> UDP -> JackTrip -> remote PipeWire -> output`, with one
JackTrip process per peer pair.

## Repository layout

| Path | Contents |
|---|---|
| `modules/` | Portable core (devices, fabric, catalogue, daemon, guard, monitor, realtime limits, backend contract) and the NixOS projection |
| `system-manager/` | system-manager projection: host-level `/etc` files |
| `home/` | Home Manager projection: user-session files and units |
| `lib/nixos-roles.nix` | Resolution of the `nixaudio.want` contract against nixpkgs |
| `package.nix` | The released `cmxr` programs, fetched by version and checksum (nothing is compiled here) |
| `pkgs.jacktrip` | nixpkgs prebuilt JackTrip 3.0.0, used headless by the fabric |
| `checks/` | Flake checks |
| `experiments/`, `studies/`, `BEHAVIORS.md` | Measured results, design notes and product goals |

## Flake outputs

| Output | Use |
|---|---|
| `nixosModules.nixaudio` (alias `nixosModules.default`) | Complete NixOS plane |
| `systemManagerModules.nixaudio` (alias `systemManagerModules.default`) | system-manager plane: host facts and `/etc` files |
| `homeManagerModules.nixaudio` (alias `homeManagerModules.default`) | Home Manager plane: user service, tray and user config |
| `lib.nixosRoles` | Pure helper resolving the `nixaudio.want` contract against a package set |
| `packages.<system>.nixaudio` | Default package: `cmxrd`, `cmxrctl` and `cmxr-tray` |
| `packages.<system>.jacktrip` | nixpkgs JackTrip 3.0.0 (prebuilt) |
| `packages.<system>.alsa-guard` | Generated `nixaudio-alsa-guard` probe |
| `packages.<system>.fabric-health` | Generated `nixaudio-health` probe |
| `packages.<system>.default` | Alias for `nixaudio` |
| `checks.<system>.*` | See [Checks and tests](#checks-and-tests) |
| `formatter.<system>` | `nixpkgs-fmt` |

A host composes exactly one system plane and, where needed, the Home Manager plane:

| Plane | Module | Imports |
|---|---|---|
| NixOS | `modules/default.nix` | devices, drop-in ownership, fabric, catalogue, daemon, guard, monitor, realtime limits, backend contract, NixOS projection, NixOS backend |
| system-manager | `system-manager/default.nix` | devices, drop-in ownership, fabric, catalogue, daemon, guard, realtime limits, backend contract |
| Home Manager | `home/default.nix` | devices, drop-in ownership, fabric, catalogue, daemon, guard, backend contract, plus `daemon.externalConfigPath` |

Consequently `nixaudio.rt.*` and `nixaudio.fabric.healthCheck` exist on the NixOS and (for `rt`)
system-manager planes but not on the Home Manager plane, and `nixaudio.daemon.externalConfigPath`
exists only on the Home Manager plane.

## Usage

NixOS:

```nix
{
  imports = [ inputs.nixaudio.nixosModules.nixaudio ];

  nixaudio = {
    daemon.user = "user";
    tray.enable = true;

    fabric = {
      enable = true;
      node = "host-a";
      control.listen = "192.0.2.10";
      peers.host-b = {
        addresses = [ "192.0.2.20" ];
        audioPort = 26301;
      };
    };
  };
}
```

`nixaudio.daemon.enable` defaults to `nixaudio.fabric.enable`. `nixaudio.daemon.user` must name the
session owner on NixOS whenever the daemon or tray is enabled. Both ends of a peer pair declare the
same `audioPort`; a host gives each of its peers a distinct one.

A foreign-system host composes the system-manager plane for host facts and the Home Manager plane
for user units; the host hub's platform backend supplies package resolution and command paths. Home
Manager can consume the system-manager configuration file instead of generating a second copy:

```nix
{
  imports = [ inputs.nixaudio.homeManagerModules.nixaudio ];

  nixaudio.daemon.externalConfigPath = "/etc/nixaudio/config.json";
}
```

`nixaudio.dropIns` has no default of its own. The NixOS and system-manager planes default it to
`"system"`, Home Manager to `"user"`; a host that composes both planes sets it to one owner so only
one plane installs the WirePlumber fragments.

## Options

### Device identity — `modules/devices.nix`

USB devices are not declared here: they come from `nixusb.devices` whenever nixusb is composed,
filtered by `nixaudio.usbTag`. Names are carried in generated WirePlumber rules that match stable USB
identity or explicit properties.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixaudio.usbTag` | string | `"audio"` | Tag in `nixusb.devices.<name>.tags` that marks a USB device as audio |
| `nixaudio.devices` | attrset of submodule | `{ }` | Non-USB devices declared directly (internal codec, virtual sink, other bus) |
| `nixaudio.devices.<name>.description` | string | attribute name | Description shown locally and in the live endpoint manifest |
| `nixaudio.devices.<name>.match` | attrset of string | — (required) | WirePlumber matcher properties; prefix a value with `~` for a regex |
| `nixaudio.restoreDefaultTargets` | bool | `true` | Keep WirePlumber's `node.restore-default-targets`; `false` generates a settings block that disables it |
| `nixaudio.priorities` | attrset of submodule | `{ }` | Per-device default sink/source priority overrides, keyed by device name |
| `nixaudio.priorities.<name>.sink` | `null`, positive integer, or `{ priority; profile; }` | `null` | `priority.session` for the device's sink node(s); `null` leaves WirePlumber's heuristic alone |
| `nixaudio.priorities.<name>.sink.priority` | positive integer | — (required in attrset form) | The `priority.session` value |
| `nixaudio.priorities.<name>.sink.profile` | null or string | `null` | Narrow the priority to one node by `device.profile.name` |
| `nixaudio.priorities.<name>.source` | `null`, positive integer, or `{ priority; profile; }` | `null` | `priority.session` for the device's source node(s) |
| `nixaudio.priorities.<name>.source.priority` | positive integer | — (required in attrset form) | The `priority.session` value |
| `nixaudio.priorities.<name>.source.profile` | null or string | `null` | Narrow the priority to one node by `device.profile.name` |
| `nixaudio.namingConfig` | lines | generated | Internal, read-only: rendered WirePlumber naming rules |
| `nixaudio.resolvedDevices` | list | generated | Internal, read-only: merged USB-derived and explicitly declared devices, each with `source` and `priority` |

### Drop-in ownership — `modules/dropins.nix`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixaudio.dropIns` | enum `"system"` or `"user"` | plane-supplied (`"system"` on NixOS and system-manager, `"user"` on Home Manager) | Which plane installs the generated WirePlumber naming rules |

### Fabric — `modules/fabric.nix`, `modules/catalogue.nix`, `modules/monitor.nix`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixaudio.fabric.enable` | bool | `false` | Enable the cross-host PipeWire graph |
| `nixaudio.fabric.node` | string | `""` | Stable member name in the circle; must match `[a-z0-9][a-z0-9-]*` |
| `nixaudio.fabric.control.listen` | string | `"127.0.0.1"` | Address on which `cmxrd` publishes its endpoint manifest |
| `nixaudio.fabric.control.port` | port | `26300` | TCP port of the peer-control protocol |
| `nixaudio.fabric.peers` | attrset of submodule | `{ }` | Directly connected peers |
| `nixaudio.fabric.peers.<name>.addresses` | non-empty list of string | — (required) | Ordered addresses tried until one answers |
| `nixaudio.fabric.peers.<name>.controlPort` | port | `nixaudio.fabric.control.port` | The peer's control port |
| `nixaudio.fabric.peers.<name>.audioPort` | port | — (required) | UDP port for this peer pair; both ends declare the same value |
| `nixaudio.fabric.peers.<name>.transport` | submodule | `{ }` | Per-link overrides of the host-wide transport defaults |
| `nixaudio.fabric.peers.<name>.transport.period` | null or positive integer | `null` | Override this link's period, in samples |
| `nixaudio.fabric.peers.<name>.transport.bitResolution` | null or enum `8`, `16`, `24`, `32` | `null` | Override this link's network sample resolution |
| `nixaudio.fabric.peers.<name>.transport.queue` | null or string matching `auto\|auto[0-9]+\|[0-9]+` | `null` | Override this link's JackTrip `-q` |
| `nixaudio.fabric.peers.<name>.transport.redundancy` | null or positive integer | `null` | Override this link's UDP packet redundancy |
| `nixaudio.fabric.transport.package` | package | pinned JackTrip package | Package used for cross-host media |
| `nixaudio.fabric.transport.command` | list of string | `[ ]` | Internal: plane-specific JackTrip command prefix; must be non-empty when the fabric is enabled |
| `nixaudio.fabric.transport.sampleRate` | positive integer | `48000` | JackTrip sample rate in Hz |
| `nixaudio.fabric.transport.period` | positive integer | `128` | PipeWire/JACK period size in samples |
| `nixaudio.fabric.transport.bitResolution` | enum `8`, `16`, `24`, `32` | `16` | JackTrip network sample resolution |
| `nixaudio.fabric.transport.queue` | string matching `auto\|auto[0-9]+\|[0-9]+` | `"auto"` | JackTrip `-q`; `auto` adapts, `auto<N>` seeds N ms, a bare number is a fixed N ms tolerance |
| `nixaudio.fabric.transport.redundancy` | positive integer | `1` | JackTrip UDP packet redundancy factor |
| `nixaudio.fabric.healthCheck` | package | generated `nixaudio-health` probe | Read-only user-session health probe; present on the NixOS plane |
| `nixaudio.fabric.catalogue` | attrset of submodule | generated from `nixaudio.resolvedDevices` | Read-only table of local declared devices; remote endpoints are runtime facts |
| `nixaudio.fabric.catalogue.<name>.origin` | enum `"local"` | generated | Catalogue entry field |
| `nixaudio.fabric.catalogue.<name>.peer` | null or string | generated | Catalogue entry field; always `null` at evaluation time |
| `nixaudio.fabric.catalogue.<name>.device` | string | generated | Device name |
| `nixaudio.fabric.catalogue.<name>.description` | null or string | generated | Device description |
| `nixaudio.fabric.catalogue.<name>.known` | enum `"declared"` | generated | Catalogue entry field |

### Daemon and tray — `modules/daemon.nix`, `home/default.nix`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixaudio.daemon.enable` | bool | `nixaudio.fabric.enable` | Run `cmxrd` |
| `nixaudio.daemon.package` | package | the flake's `nixaudio` package | Package providing `cmxrd`, `cmxrctl` and `cmxr-tray` |
| `nixaudio.daemon.user` | null or non-empty string | `null` | NixOS user whose session PipeWire graph the user services own; required on NixOS when the daemon or tray is enabled |
| `nixaudio.daemon.toolPath` | list of string | `[ ]` | Command search path supplied by the deployment backend; empty means the plane's native service PATH |
| `nixaudio.daemon.settings` | attrset | computed from the fabric | Read-only effective `cmxrd` configuration as pure data |
| `nixaudio.daemon.configFile` | path | generated JSON | Internal, read-only serialised `cmxrd` configuration |
| `nixaudio.tray.enable` | bool | `false` | Run the StatusNotifier tray frontend |
| `nixaudio.tray.package` | package | `nixaudio.daemon.package` | Package providing `cmxr-tray` |
| `nixaudio.daemon.externalConfigPath` | null or string | `null` | Home Manager only: existing daemon configuration to use instead of generating an XDG copy |

### WirePlumber guard — `modules/guard.nix`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixaudio.guard.enable` | bool | `nixaudio.backend.enable` (or `nixaudio.fabric.enable` where `backend.nix` is not composed) | Repair a WirePlumber that is running with no ALSA devices while the kernel has cards |
| `nixaudio.guard.user` | null or non-empty string | `null` | Used as `ConditionUser=` on the NixOS plane |
| `nixaudio.guard.settleSeconds` | positive integer | `20` | Seconds to keep re-checking before concluding the graph is empty |
| `nixaudio.guard.maxRepairs` | positive integer | `3` | Restarts allowed within `repairWindow` before the unit fails |
| `nixaudio.guard.repairWindow` | positive integer | `3600` | Window in seconds over which repairs are counted |
| `nixaudio.guard.interval` | null or string | `"5min"` | Timer cadence (`OnUnitActiveSec` and `OnStartupSec`); `null` runs on WirePlumber start only |
| `nixaudio.guard.package` | package | generated `nixaudio-alsa-guard` script | Read-only guard executable |
| `nixaudio.guard.reserveDevice` | bool | `false` | Let WirePlumber participate in the `org.freedesktop.ReserveDevice1` handshake |
| `nixaudio.guard.wireplumberConfig` | lines | reservation fragment unless `reserveDevice` | Internal, read-only generated WirePlumber configuration |
| `nixaudio.guard.toolPath` | list of string | `[ ]` | Command search path supplied by the deployment backend; empty means the plane's native service PATH |

### Realtime limits — `modules/rt.nix`

Not imported by the Home Manager plane.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixaudio.rt.enable` | bool | `false` | Grant the audio group realtime scheduling limits |
| `nixaudio.rt.group` | string | `"audio"` | POSIX group name granted the limits; never a gid |
| `nixaudio.rt.rtprio` | integer 1–99 | `95` | Maximum realtime priority |
| `nixaudio.rt.nice` | integer −20–0 | `-11` | Most negative nice value |
| `nixaudio.rt.memlock` | null, positive integer, or `"unlimited"` | `null` | Locked-memory limit in KB |
| `nixaudio.rt.limitsConfig` | lines | generated | Internal, read-only limits.d content |

### Backend contract — `modules/backend.nix`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixaudio.backend.enable` | bool | `nixaudio.fabric.enable` | Whether this host needs the local audio graph |
| `nixaudio.backend.sofFirmware.enable` | bool | `false` | Require Intel Sound Open Firmware for the host's built-in DSP |
| `nixaudio.want` | attrset | read-only, computed | Semantic contract for a platform backend: `graph`, `sessionPolicy`, `clientProtocols`, `diagnostics`, `firmware` |

The NixOS plane resolves `nixaudio.want` through `lib/nixos-roles.nix` into `services.pipewire`
options, `alsa-utils` and optional `sof-firmware`. Other planes publish the contract and leave
resolution to the host hub's backend.

## Validation

Evaluation-time assertions enforce:

- device names are unique, and every `nixaudio.priorities` name resolves to a device;
- fabric `node` and peer names match `[a-z0-9][a-z0-9-]*`, at least one peer is declared, the node
  is not its own peer, and peers use distinct `audioPort` values;
- `nixaudio.fabric.transport.command` is non-empty when the fabric is enabled;
- a fixed `<number>` queue tolerance is at least two periods, and an `auto<N>` seed is at most
  250 ms;
- `fabric.enable` implies `daemon.enable` and `backend.enable`;
- `nixaudio.rt.group` is declared in `nixiam.posix` when nixiam is composed;
- on NixOS, `daemon.user` is set when the daemon or tray is enabled, and `guard.user` is set when
  the guard is enabled.

The fabric warns when `control.port` or any `peers.<name>.audioPort` is at or above 32768, the usual
ephemeral-port floor.

## Integration with sibling nix repositories

| Repository | Relationship |
|---|---|
| `nixpkgs` | Flake input: package set and module library (`nixos-unstable`) |
| `system-manager` | Flake input: provides the system-manager module system |
| `cmxr` | Not a flake input: the release `v<version>` of `https://git.corbet.ch/corbet-libre/cmxr` holds the static `cmxrd`, `cmxrctl` and `cmxr-tray` binaries (x86_64 Linux today); `package.nix` fetches them by version and checksum |
| `nixusb` | Not a flake input; when composed, `nixaudio.devices` derives USB devices from `config.nixusb.devices`, filtered by `nixaudio.usbTag` |
| `nixiam` | Not a flake input; when composed, `nixaudio.rt` reads `config.nixiam.posix.deviceGroups` and `config.nixiam.posix.groups` |
| `nixarch` and other host hubs | Not flake inputs and not dependent on this flake's outputs; they resolve the published `nixaudio.want` contract in their own backend |

No sibling `nix*` repository lists this repository as a flake input. The `nixusb`, `nixiam` and
host-hub relationships are evaluation-time composition or a published data contract, not flake
dependencies.

## Checks and tests

The flake exposes these `checks.<system>` outputs:

| Check | Verifies |
|---|---|
| `rust` | Fetches the released `cmxr` programs and checks that `cmxrctl --version` names the packaged version; the cmxr repository runs its own Cargo tests when it builds a release |
| `rust-package-outputs` | The package exposes `cmxrctl` as `mainProgram`, carries the LGPL licence of cmxr, and installs `cmxrctl`, `cmxrd` and `cmxr-tray` |
| `jacktrip` | Builds the nixpkgs JackTrip package |
| `architecture` | Evaluated daemon settings contain the declared node, listener, peer addresses, control port, audio port and transport command |
| `module-package-defaults` | Daemon and tray package defaults equal the flake package on the NixOS, system-manager and Home Manager planes |
| `daemon-tooling` | The `cmxrd` unit path contains `coreutils`, `pipewire` and `wireplumber` |
| `guard-tooling` | The guard unit path contains `pipewire`, `jq`, `gawk` and `systemd` |
| `pipewire-boundary` | The NixOS backend enables PipeWire, WirePlumber and the declared client protocols; `nixaudio.want` has the expected roles; `alsa-utils` is installed and SOF firmware follows `sofFirmware.enable`; unsupported roles are rejected |
| `live-discovery` | The catalogue contains only local declared devices, with no evaluation-time peer entries |
| `realtime-projection` | The session user joins the audio groups, PAM limits match the `rt` options, and the system-manager plane writes `limits.d` |
| `user-unit-safety` | `guard.user` follows `daemon.user`, both daemon and guard units carry `ConditionUser`, and the daemon conflicts with the old `nixaudiod` unit |
| `arch-plane` | The system-manager plane produces the transport command, `/etc/nixaudio/config.json` and the naming rules |
| `home-plane` | The Home Manager plane produces the transport command, naming rules, tool paths and daemon `PATH` |
| `assertions` | The expected evaluation failures: duplicate or self peers, duplicate audio ports, queue limits, disabled daemon with an enabled fabric, and missing backend or guard user |

The checks are built by `nix flake check`; individual outputs can be built with
`nix build .#checks.<system>.<name>`. Building `packages.<system>.nixaudio` fetches the released
binaries by version and checksum and runs `doInstallCheck = true` (`cmxrctl --version` against
the packaged version); the `cmxr` repository runs its own Cargo tests when building a release.

`experiments/two-node-smoke.sh` is a separate privileged live-media test, not a flake check. It
requires root and a running PipeWire session, places two JackTrip peers in separate network
namespaces, links a generated tone through a non-first channel, records the opposite PipeWire port,
and fails unless the received signal exceeds −30 dBFS. It checks for its required commands and
PipeWire socket before running.

The guard and health probes are also plain packages, runnable without composing a plane:
`nix run .#alsa-guard` and `nix run .#fabric-health`.

## Security boundary

The peer-control manifest and classic JackTrip P2P media are unauthenticated and unencrypted. The
control listener is a trusted-network protocol: bind and firewall it accordingly. Control uses one
TCP port per host; media uses one UDP port per peer pair. Keep both below 32768, the usual
ephemeral-port floor, or narrow `net.ipv4.ip_local_port_range` on every host in the circle.

## Mechanism source

The Rust mechanism (daemon, tray, CLI and test harness) lives in `https://git.corbet.ch/corbet-libre/cmxr`
(formerly `caudio`); this repository deploys its released binaries and compiles nothing of it. To move to a
new release, change `version` and the three hashes in `package.nix` together. The release holds x86_64 Linux
only: on `aarch64-linux` the package evaluates but its build stops and says so. This repository owns the NixOS,
system-manager and Home Manager planes, the JackTrip packaging, and the checks that bind them to the
packaged programs. The binaries and units follow the crate (`cmxrd`, `cmxrctl`, `cmxr-tray`);
`nixaudio.*` option names and `/etc/nixaudio/config.json` are owned here. Activation stops the old
`nixaudiod` and `nixaudio-tray` user units (`Conflicts=`) before the new units start.

## Licence

Outbound licence of the Nix code in this repository is `MIT OR Apache-2.0`. See `LICENSE-MIT` and `LICENSE-APACHE`; every source file carries `SPDX-License-Identifier: MIT OR Apache-2.0`. The released `cmxr` binaries fetched by `package.nix` carry `cmxr`'s own `LGPL-3.0-or-later WITH LGPL-3.0-linking-exception` licence from that repository.
