# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A Docker image that packages Caddy with the [klzgrad/forwardproxy](https://github.com/klzgrad/forwardproxy) plugin (NaiveProxy). Proxy credentials are stored encrypted at rest using SOPS + Age and decrypted into a `tmpfs` mount at container startup.

## Build & test

```sh
# Build the image
docker build -t naive-proxy-test .

# Smoke-test container startup (requires SOPS_AGE_KEY env var and an encrypted auth_users file)
docker run --rm \
  -e SOPS_AGE_KEY \
  -v /path/to/auth_users.enc:/etc/caddy/auth_users.enc:ro \
  --tmpfs /run/secrets \
  naive-proxy-test echo OK
```

There are no unit tests. CI (`ci.yaml`) builds the image and runs the smoke test above. Publishing to `ghcr.io` is triggered by `v*` tags via `publish.yaml`.

## Dependency updates

Caddy image tags, the forwardproxy commit (`FORWARDPROXY_COMMIT`, tracking the `naive` branch) and `SOPS_VERSION` are pinned in the `Dockerfile`. Renovate (`renovate.json`) bumps them weekly and automerges non-major updates after CI passes. `auto-release.yaml` then tags the next patch version on every Dockerfile change on `main` and calls `publish.yaml` via `workflow_call` (a tag pushed with `GITHUB_TOKEN` doesn't trigger the tag-push event). CI reads the SOPS version from the Dockerfile, so keep the `ARG SOPS_VERSION=` line format intact.

## Architecture

**Two-stage Docker build:**
1. `caddy:builder` — compiles a custom Caddy binary with `xcaddy`, including the `klzgrad/forwardproxy` plugin at a pinned commit of the `naive` branch.
2. `caddy:alpine` — runtime image with `age` and `sops` installed. The custom `caddy` binary, `Caddyfile`, and `entrypoint.sh` are copied in.

**Secret handling flow:**
- `auth_users` (plaintext: one `basic_auth "user" "pass"` line per proxy user) is encrypted with `sops encrypt --in-place` using an Age key.
- The encrypted file is mounted into the container at `/etc/caddy/auth_users.enc`.
- The Age private key is mounted at `/config/sops/age/keys.txt` (or supplied via `SOPS_AGE_KEY` env var for CI).
- `entrypoint.sh` decrypts the file into `/run/secrets/auth_users` (a `tmpfs` mount) before starting Caddy.

**Caddyfile** is baked into the image and reads three env vars from `config.env`:
- `ADMIN_EMAIL` — used for ACME TLS certificate registration
- `PROXY_DOMAIN` — the domain Caddy listens on
- `FALLBACK_WEBSITE` — reverse-proxy target shown to non-proxy traffic (probe resistance)

The `forward_proxy` block enables `probe_resistance`, which makes the server appear as a normal website to scanners.

## Deployment files

Runtime config lives in `docs/` and is **not** used by CI — it's example material for operators:
- `docs/docker-compose.yml` — reference compose file; mounts `auth_users` (encrypted) and the Age keys file
- `docs/config.env` — template for the three required env vars
- `docs/auth_users` — plaintext example credential file (encrypt before use)
- `docs/.sops.yaml` — SOPS config specifying which Age public key to encrypt to
- `docs/naive-proxy-update.{service,timer}` — systemd units that pull new image releases nightly; `docs/install-updater.sh` installs them (or an equivalent cron job) for a given compose directory

Operators copy these files to their working directory and fill in real values before running `docker compose up -d`.
