# AGENTS.md — dots

Kieran's NixOS/nix-darwin/home-manager dotfiles and homelab infrastructure.

## Machine Inventory

| Name | Type | Platform | Purpose |
|---|---|---|---|
| `atalanta` | nix-darwin | aarch64-darwin | Primary macOS workstation (Apple Silicon) |
| `terebithia` | NixOS | aarch64-linux | Main homelab server (ARM VPS, runs most services) |
| `prattle` | NixOS | x86_64-linux | Media + CI server (nixarr, garage, tangled spindle; root on bcachefs SSD) |
| `beef` | nix-darwin | aarch64-darwin | Build/compute server (M3 Max, Determinate Nix) |
| `iso-*` | NixOS ISO | x86_64 + aarch64 | Bootable install media |

## Apply Commands

```bash
# Darwin (atalanta, beef — run locally on that machine)
darwin-rebuild switch --flake .#atalanta
darwin-rebuild switch --flake .#beef

# NixOS (run locally on target)
nixos-rebuild switch --flake .#terebithia
nixos-rebuild switch --flake .#prattle

# Fleet deploy via stoker (coordinator on prattle, over Tailscale)
stoker diff                                   # what would change, per host
stoker deploy                                 # deploy main to every changed host
stoker deploy --node terebithia --rev <sha>
stoker status                                 # agents, current systems, last deploys

# nh helper (preferred on NixOS hosts themselves)
nh os switch
nh home switch

# Format all Nix files
nix fmt

# Build ISO
nix build .#packages.x86_64-linux.iso
nix build .#packages.aarch64-linux.iso

# Build and serve docs
nix build .#packages.aarch64-darwin.docs
nix run .#packages.aarch64-darwin.docs.serve

# Inspect services manifest (JSON)
nix eval --json .#services-manifest
```

## Repo Layout

```
flake.nix              — single source of truth: all configurations, overlays, deploy nodes
machines/<name>/       — per-machine entry points (default.nix + home-manager.nix + home/)
modules/
  nixos/
    system/            — NixOS system modules (authentication, machine, wifi)
    services/          — service modules, mostly using mkService factory
    apps/              — NixOS-level app configs (tuigreet)
  darwin/
    defaults.nix       — macOS defaults, the Lix pin, Darwin-only overlays
    server.nix         — attic substituter + deploy trust (server Macs only)
  home/
    system/            — home-manager system (shell)
    aesthetics/        — theming (Catppuccin), wallpapers
    apps/              — home-manager app configs (helix, git, ghostty, etc.)
    wm/                — window manager configs (yabai/skhd, hyprland)
  shared/              — options shared across platforms (atelier.machine)
  lib/
    mkService.nix      — service factory (see below)
lib/
  services.nix         — utilities for extracting service metadata
  services-manifest.nix — generates the JSON manifest consumed by the docs/infra dashboard
secrets/
  agenix-rules.nix     — agenix public key declarations
  *.age                — encrypted secrets
packages/              — custom derivations (bore-auth, docs, zmx, ghrpc)
  ghrpc/               — Go source for the repo-creation CLI (cobra + fang + huh).
                         templates/ is embedded in the binary, so a new directory
                         there is a new scaffold; its template.json declares the
                         project type and one licenseSlot per thing that needs
                         licensing (hardware/firmware/docs), which the form asks
                         about and LICENSE.md is composed from
dots/                  — raw config files (hyprland, yabai/skhd, wallpapers, scripts)
docs/                  — mdBook source; built by nix build .#packages.*.docs
```

## The `atelier` Namespace

All custom options live under `atelier.*`. This is the house namespace — not upstream NixOS options.

**Machine metadata** (`modules/shared/machine.nix`):
```nix
atelier.machine = {
  enable = true;
  type = "server";        # or "client"
  tailscaleHost = "hostname";
};
```
Setting `enable = true` makes the machine visible in the services manifest/dashboard.

**Services** (`modules/lib/mkService.nix`):
```nix
atelier.services.<name> = {
  enable = true;
  domain = "app.dunkirk.sh";
  port = 3000;
  secretsFile = config.age.secrets.<name>.path;
  repository = "https://github.com/...";   # cloned once on first start
  data.sqlite = "/var/lib/<name>/data/app.db";  # triggers WAL checkpoint + stop on backup
  data.files = [ "/var/lib/<name>/uploads" ];
};
```

The factory auto-creates: systemd service, dedicated user/group, `/var/lib/<name>/{app,data}` dirs, Caddy virtualHost with Cloudflare DNS TLS, port-conflict assertion, sudo rules so the service user can restart itself (for CI deploys), and restic backup integration.

Services that don't fit the factory pattern (herald, bore/frps, tangled knot/spindle, n8n, minio) are handled as custom service modules with manual wiring, but they still appear in the manifest via hardcoded entries in `lib/services.nix`.

## Adding a New Service

1. Create `modules/nixos/services/<name>.nix` — either use `mkService` or write a custom module.
2. Register the secret in `secrets/agenix-rules.nix` (add the `.age` entry with `kierank` pubkey).
3. Create the encrypted secret: `cd secrets && agenix -e <name>.age` (agenix resolves `agenix-rules.nix` from the working directory).
4. In the target machine's `default.nix`, add:
   - `age.secrets.<name> = { file = ../../secrets/<name>.age; owner = "<name>"; };`
   - `atelier.services.<name>.enable = true;` and remaining options
5. Import the module (or rely on `import-tree` if it auto-discovers from `modules/nixos/`).
6. If Caddy is the proxy: the factory handles TLS automatically using Cloudflare DNS. Caddy needs `EnvironmentFile` pointing to the cloudflare secret (already wired in terebithia's `default.nix`).

## Media App Settings

`atelier.media` (`modules/nixos/services/media/`) declares what Sonarr, Radarr, Prowlarr, Bazarr, Seerr and Jellyfin keep in their own databases, and Recyclarr's profiles; prattle's values are in `machines/prattle/media-settings.nix`. A timer applies them two minutes after a deploy and daily, never during activation. nixarr only runs the apps: its own `settings-sync` is off.

```bash
media-settings diff    # on prattle: what would change
media-settings apply   # apply now; starts an app that was stopped
nix build .#checks.x86_64-linux.media -L   # VM test against the real apps; needs KVM, so run it on prattle
nix flake update trash-guides   # new names for `movies.quality` and `shows.quality`
```

## Dashboard

`atelier.dashboard` (`modules/nixos/services/dashboard/`) is the page at http://prattle. A service adds its own tile beside where it is enabled: `atelier.dashboard.apps.<name>.port`.

## Alerts

infra.dunkirk.sh (the `status` repo) emails about lasting problems. `modules/nixos/services/alerts/` reports each NixOS server's failed units to it every 5 minutes. For a timer that must not be missed, set `atelier.alerts.jobs.<unit> = <max hours between runs>`; restic backups are added automatically.

## Secrets Management

- **Tool**: agenix, run from inside `secrets/`: `cd secrets && agenix -e <name>.age`
- **Identity**: `/Users/kierank/.ssh/id_rsa` (Darwin) or `/home/kierank/.ssh/id_rsa` + `/etc/ssh/id_rsa` (NixOS)
- **All secrets** encrypted to the single `kierank` RSA key in `secrets/agenix-rules.nix`
- Secret files are referenced as `config.age.secrets.<name>.path` — this is a runtime path, not a store path; only available after activation

## Module Import Patterns

Two patterns in use — know which machine uses which:

**`import-tree`** (terebithia, atalanta): Automatically imports all `.nix` files under a directory tree. Used as `inputs.import-tree ../../modules/nixos` or `inputs.import-tree ../../../modules/home`. Any `.nix` file dropped in those trees is automatically included — no manual import list needed.

**Explicit imports** (prattle): Individual `imports = [ ... ]` lists. Adding a module requires editing the machine's `default.nix`.

Home modules are not imported per machine. `homeManagerModule` in `flake.nix` puts `import-tree ./modules/home` (plus the catppuccin, spicetify and impure home modules) into `home-manager.sharedModules`, so every user on every host has all of them available. They just won't activate without `atelier.<module>.enable = true`. A machine's `home/*.nix` only sets user details and enables features.

### Modules under `modules/` never take `inputs`

Shared modules only see `pkgs`, `lib`, `config` and options, so they stay portable (see ysun's "`specialArgs` considered harmful"). Anything that needs a flake input is wired in `flake.nix` instead:

- **A package from an input**: add it to `overlays/default.nix` and use `pkgs.<name>`.
- **An upstream module** (catppuccin, spicetify, tangled knot/spindle): import it in `flake.nix` (`homeManagerModule`'s `sharedModules`, or the host's `modules` list).
- **Flake plumbing** (registry, `nixPath`): `registryModule` in `flake.nix`.

`specialArgs.inputs` is still passed to the four real hosts, but only machine entry files (`machines/<name>/default.nix`) should use it. The ISOs no longer get it at all.

## Overlays and Custom Packages

`overlays/default.nix` is the one overlay for every platform. `overlaysModule` in `flake.nix` applies it (with NUR) to every configuration, Darwin included. It:
- Adds `pkgs.unstable` (nixpkgs-unstable) — access unstable packages via `pkgs.unstable.<name>`
- Adds `pkgs.zmx-binary`, `pkgs.drift-diff`, `pkgs.terminal-wakatime`, `pkgs.wakatime-ls`, `pkgs.spicePkgs` everywhere
- Linux-only: `pkgs.bore-auth`, `pkgs.pear`, `pkgs.herald`, `pkgs.potluck`, `pkgs.lard` and `pkgs.tangle-of-trust`
- Darwin-only: disables the `direnv` test suite and swaps in the patched `yabai`

## Formatting

`nix fmt` runs `nixfmt-tree` (RFC-style formatter). This is the formatter; don't use `nixfmt-rfc-style` manually on individual files when the tree formatter is available. The formatter is set per-system in `flake.nix`:
```nix
formatter.x86_64-linux = nixpkgs.legacyPackages.x86_64-linux.nixfmt-tree;
formatter.aarch64-darwin = nixpkgs.legacyPackages.aarch64-darwin.nixfmt-tree;
```

## CI/CD

**Servers (terebithia, prattle, beef)**: `.github/workflows/deploy.yaml` — triggers on push to `main`, gated on which paths changed, and runs `stoker deploy --rev <sha>` against the coordinator on prattle (`modules/nixos/services/stoker.nix`, settings in `lib/stoker.nix`). `lib/deploy-targets.json` (node → agent address + platform, in stoker's nodes-file format) is the one list of deploy targets: the coordinator's `nodes` and CI's `--nodes-file` both read it, so adding a server is one entry there. The coordinator evaluates every host from a warm checkout, skips unchanged ones, and each host's agent builds and activates its own system with a confirm-or-roll-back watchdog. After every build the agent pushes the result to prattle's attic (`dots` cache) with the push-scoped token in `secrets/attic-push.age`. If prattle is unreachable, CI falls back to `stoker deploy --direct`: the CLI talks to each agent itself (agents accept `tag:deploy` for this), every host fetches and builds the commit on its own, and the deploy is missing from `stoker history`. `--github-deployments` records each changed host as a GitHub deployment in an environment named after it; deploys run outside CI are not recorded there. A host that is down is reported `offline` and caught up by the next deploy rather than failing the run. CI downloads the stoker CLI prerelease matching the stoker rev in `flake.lock` (`main-<short sha>`), falling back to a Nix build. Docs build/publish follows a successful deploy.

**Application services**: `.github/workflows/deploy-service.yml` — SSH over Tailscale to service user, git pull, `bun install`, `sudo systemctl restart <name>`. Service users can restart their own service (sudoers rule from mkService).

**ISOs**: `.github/workflows/build-iso.yml`.

`deploy.yaml` uses the `tag:deploy` Tailscale tag; the reusable service workflow uses `tag:ci`. CI needs `TS_OAUTH_CLIENT_ID`, `TS_OAUTH_SECRET`, `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` as repo secrets.

## Theming

Global theme is **Catppuccin Macchiato** with green accent. The `atelier.theming.enable` option (from `modules/home/aesthetics/theming.nix`) wires catppuccin-nix across GTK, Qt (kvantum), qutebrowser, and cursor. The flavor and accent are hardcoded in that module — change there, not per-app.

## Nix Version Note

The Darwin machines run **Lix** (`nix.package = pkgs.lixPackageSets.latest.lix`, set in `modules/darwin/defaults.nix`) — except beef, which sets `nix.enable = false` and runs Determinate Nix. The NixOS servers run upstream CppNix.

## Gotchas

- **`import-tree` is greedy**: every `.nix` file in `modules/nixos/` or `modules/home/` is evaluated on machines that use it. A syntax error anywhere in those trees breaks the whole configuration for those machines.
- **Port conflicts are asserted**: `mkService` checks for port collisions across all enabled services and will fail `nixos-rebuild` with a clear message. Check existing ports before picking a new one.
- **`ExecStartPre` with `!` prefix**: `!` only lifts `User=`/`Group=`/`SupplementaryGroups=`; the mount-namespace sandbox (`ProtectSystem`, `ReadWritePaths`) still applies. `+` is the prefix that bypasses namespacing — don't reach for it. The script works because `ReadWritePaths` covers `dataDir` and tmpfiles created it at activation.
- **agenix secrets are runtime paths**: `config.age.secrets.<name>.path` resolves to something like `/run/agenix/<name>`. It's not a store path. Don't try to use it at build time.
- **Caddy TLS**: all virtualHosts use Cloudflare DNS challenge (`dns cloudflare {env.CLOUDFLARE_API_TOKEN}`). The token comes from `age.secrets.cloudflare`, loaded via `systemd.services.caddy.serviceConfig.EnvironmentFile`. This is already wired in terebithia — new services just need their virtualHost configured.
- **Hosts build themselves**: CI only drives the coordinator; each stoker agent builds its own closure (substituting from prattle's attic cache). Any unit that fails during `switch-to-configuration` counts as a failed activation and rolls the host back, so keep flaky oneshots out of activation. The dev shell (via `nix develop`) provides the `stoker` CLI.
- **`services.nix` nixdoc format**: functions in `lib/services.nix` use nixdoc-compatible `/**` docstring syntax. Keep that format when adding functions there — it feeds the auto-generated docs.
- **zmx hosts and one-shot SSH**: hosts with `atelier.ssh.hosts.<n>.zmx = true` (and the `t.*`/`p.*`/`e.*` patterns) carry a `RemoteCommand` that auto-attaches a zmx session, so `ssh <host> <cmd>`, `scp` and `rsync` would normally fail with `Cannot execute command-line and remote command`. A `Match` block cancels it whenever `ZMX_OFF`, `AI_AGENT`, `CLAUDECODE` or `CRUSH` is set, so agent shells already get plain SSH. Prefix with `ZMX_OFF=1` if you ever see that error. For long remote work use `ssh <host> zmx run <session> <cmd>` and read it back with `ssh <host> zmx history <session>`.
