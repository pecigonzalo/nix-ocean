# NixOS Modular Configuration

This repository contains a modular NixOS configuration structure designed for easy reuse across multiple hosts.

## Repository Organization

### Core Concepts

**Hosts Directory (`nix/hosts/`)**

- Each host has its own directory with `default.nix` and `hardware-configuration.nix`
- Grouped hosts (like clusters) can share a common `default.nix` at the group level
- Individual hosts import what they need (either group config or modules directly)

**Modules Directory (`nix/modules/`)**

- `common/`: Base system functionality (boot, SSH, Nix daemon, performance, users)
- `roles/`: Host purpose definitions (cluster node, router, etc.)

### Organization Patterns

**Pattern 1: Grouped Hosts** (e.g., reef cluster)

```
nix/hosts/group/
├── default.nix         # Shared config for all group members
└── hostname/
    ├── default.nix     # Imports ../default.nix + host-specific config
    └── hardware-configuration.nix
```

**Pattern 2: Standalone Hosts** (e.g., unique routers)

```
nix/hosts/hostname/
├── default.nix         # Imports modules directly
└── hardware-configuration.nix
```

**Key Principle:** Group hosts when they share identical base configuration. Keep standalone when unique.

## Host Configuration

### Current Hosts

Run `task --list` for every host and tag group, or `nix flake show` for the NixOS configurations.

### Reef Cluster Nodes

Coordinated cluster with shared base configuration:

- Located in `nix/hosts/reef/`
- Share common imports via `nix/hosts/reef/default.nix`
- Only differ in hostname and network settings (IP, MAC)

### Standalone Hosts

Independent systems with unique configurations:

- Located at `nix/hosts/<hostname>/`
- Import modules directly
- Used for routers, special-purpose nodes, or hosts with different requirements

Reef nodes use the `n150` and `reef-node` roles plus the modules under `nix/modules/common/` (base, nix, performance, SSH, packages).

## Deployment

### Deploying with task

The flake provides a `task` wrapper generated from `nix/lib/tasks.nix`:

```bash
task --list              # every host, tag group and upgrade target
task tetra               # nixos-rebuild switch on tetra
task @reef               # switch every reef node, in parallel
task tetra -- boot       # extra arguments are passed to nixos-rebuild
task tetra:upgrade       # boot, reboot, verify and confirm one host
task @reef:upgrade       # the same for every reef node, one at a time
```

`deploy` is the k8s one (kapp over `dist/`). `<host>:upgrade` and `@<tag>:upgrade` are the NixOS ones and are the safe path for anything that changes the boot path, mirroring the `<host>` and `@<tag>` switch targets.

Each host builds its own configuration: both `--build-host` and `--target-host` point at the host, over `ssh-ng://` so a large closure is batched instead of copied one path per round trip.

Hosts are addressed as `<name>.home` (the LAN domain served by mako), not by bare hostname, which only resolves through the client's search domain. Override per host with `hosts.<name>.sshHost`.

### Upgrades that touch the boot path

`test` and `switch` cannot activate a new systemd, kernel or initrd in place. The switch has to restart the bus it talks through, so it aborts halfway. The safe path is a task target:

```bash
task tetra:upgrade       # boot, reboot, verify, confirm
ssh root@tetra.home bootctl list        # new generation carries +3, blessed ones do not
```

`<host>:upgrade` runs `nixos-rebuild boot`, reboots, waits for the host to go down and come back, checks that `/run/booted-system` is the generation the profile points at, then runs `nixos-boot-confirm` when the host has a gate. `@<tag>:upgrade` runs the same one host at a time, so a tag group never reboots a quorum together.

Every installed generation gets three boot attempts (`bootCounting`), so a generation that never completes a boot is skipped for the previous one. `panic=10` and the hardware watchdog make the failed attempts happen without a console.

On every systemd-boot host (reef and mako) the first boot of a generation installed with `boot` waits for `nixos-boot-confirm`; if it never arrives the generation is marked bad and the machine reboots into the last working one. The installer clears that requirement for `switch`, which was already activated and needs no confirmation on the next boot. `<host>:upgrade` runs the confirmation itself.

If the node comes up but is not usable, mark the entry bad and reboot to fall back:

```bash
ssh root@tetra.home /run/current-system/systemd/lib/systemd/systemd-bless-boot bad
ssh root@tetra.home systemctl --no-wall reboot
```

Wait for `kubectl get nodes` to report `Ready` before rebooting the next node.
