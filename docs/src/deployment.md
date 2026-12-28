# Deployment

Two deploy paths: **infrastructure** (NixOS config changes) and **application code** (per-service repos).

## Infrastructure

Pushing to `main` triggers `.github/workflows/deploy.yaml`, which asks the [stoker](https://tangled.org/dunkirk.sh/stoker) coordinator on prattle to deploy that commit. The targets live in `lib/deploy-targets.json`; stoker settings live in `lib/stoker.nix`.

```sh
stoker diff                       # evaluate main and show what would change per host
stoker deploy                     # deploy main to every host whose system changed
stoker deploy --node terebithia   # one host
stoker deploy --rev <sha>         # a specific commit
stoker status                     # agents, current systems, last deploys
stoker rollback terebithia        # back to the previous generation
```

The coordinator evaluates each host and skips unchanged ones. Each host's agent builds its own system, activates it, and rolls back on its own if the coordinator does not confirm it in time.

## Application Code

Each service repo has a minimal workflow calling the reusable `.github/workflows/deploy-service.yml`. On push to `main`:

1. Connects to Tailscale (`tag:ci`)
2. SSHes as the **service user** (e.g., `cachet@terebithia`) via Tailscale SSH
3. Snapshots the SQLite DB (if `db_path` is provided)
4. `git pull` + install (`bun install --frozen-lockfile`, or whatever `install_command` says) + `sudo systemctl restart`
5. Health check (HTTP URL or systemd status fallback)
6. Auto-rollback on failure (restores DB snapshot + reverts to previous commit)

Per-app workflow. Copy and change the `with:` values:

```yaml
name: Deploy
on:
  push:
    branches: [main]
  workflow_dispatch:
jobs:
  deploy:
    uses: taciturnaxolotl/dots/.github/workflows/deploy-service.yml@main
    with:
      service: cachet
      health_url: https://cachet.dunkirk.sh/health
      db_path: /var/lib/cachet/data/cachet.db
    secrets:
      TS_OAUTH_CLIENT_ID: ${{ secrets.TS_OAUTH_CLIENT_ID }}
      TS_OAUTH_SECRET: ${{ secrets.TS_OAUTH_SECRET }}
```

Omit `health_url` to fall back to `systemctl is-active`. Omit `db_path` for stateless services.
Set `install_command` for anything that is not bun, e.g. `env UV_PYTHON_DOWNLOADS=never uv sync --frozen` for python/uv services.

## Adding a new service

1. Create a module in `modules/nixos/services/` using [mkService](./mkservice.md) or a custom module
2. Register secrets in `secrets/agenix-rules.nix` and encrypt with agenix
3. Enable in the target machine's `default.nix`
4. Add a deploy workflow to the app repo (if it has one)

See `modules/nixos/services/cachet.nix` for a minimal mkService example.
