# control

Admin dashboard for Caddy feature toggles. Provides a web UI to enable/disable paths on other services (e.g. blocking live updates on an app).

**Domain:** `control.dunkirk.sh` · **Port:** 3010 · **Runtime:** bun

## Extra options

### `flags`

Defines per-domain feature flags that control blocks paths and redacts JSON fields.

```nix
atelier.services.control.flags."app.dunkirk.sh" = {
  name = "App";
  flags = {
    "block-live" = {
      name = "Block Live Updates";
      description = "Disable real-time updates";
      paths = [
        "/sse"
        "/sse/*"
        "/api/*/live.json"
      ];
      redact."/api/settings.json" = [ "users" ];
    };
  };
};
```

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `flags` | attrsOf submodule | `{}` | Services and their feature flags, keyed by domain |
| `flags.<domain>.name` | string | — | Display name for the service |
| `flags.<domain>.flags.<id>.name` | string | — | Display name for the flag |
| `flags.<domain>.flags.<id>.description` | string | — | What the flag does |
| `flags.<domain>.flags.<id>.paths` | list of strings | `[]` | URL paths to block when flag is active |
| `flags.<domain>.flags.<id>.redact` | attrsOf (list of strings) | `{}` | JSON fields to redact from responses, keyed by path |

The flags config is serialized to `flags.json` and passed to control via the `FLAGS_CONFIG` environment variable.
