---
tags: [homelab, docker, tutorial]
---

# Build paths: what Docker does not check before it builds

> [!summary] For Carlos Eduardo
> Three verbs that look like they validate a build validate no path at all: `docker compose config`, `docker build --check` and even `docker build --dry-run` accept a `COPY` or a `dockerfile:` pointing at a file that does not exist. The error only appears when the build runs — usually mid-release. The `BUILD-PATH-EXISTS` rule of Stenio resolves every `COPY`/`ADD`, every `build.context`/`build.dockerfile` and every relative bind mount against the tree and names `file:line`. Run `stenio --only BUILD-PATH-EXISTS --path <repo>` to see a repository in seconds.

## What is resolved

| Declaration | Resolved against | Example that fails |
|---|---|---|
| `COPY src/ /app/` | the service's **build context**, not the Dockerfile's folder | `COPY src/` with no `src/` in the context |
| `ADD conf/x.tgz /tmp/` | the build context | a renamed file |
| `build.context` | the compose file's folder | `context: app-old` |
| `build.dockerfile` | the service's `context` | `dockerfile: Dockerfile.vision` |
| `- ./conf:/etc/conf` | the compose file's folder | `conf/` deleted |
| `type: bind` + `source: ./data` | the compose file's folder | `data/` generated only on the host |

The case that produced the rule: `app/Dockerfile.vision` was deleted in commit `910a8e8` and the `steniobot-vision` block stayed in `docker-compose.yml`; `docker compose config` kept exiting `rc=0` and only `docker compose build steniobot-vision` died.

## What is skipped with a note, never accused

- `COPY --from=<stage|image>`: the source lives in another stage or image, not in the context.
- A missing bind **directory** (`./logs`, `./models`): Docker creates it empty on first start, so the container starts — the note exists because the service then reads an empty directory.
- `ADD https://…` or `git@…`: fetched during the build.
- A path carrying a build variable (`${ARG}`, `$DIST`): only the build knows the value.
- A wildcard (`*.md`, `static/**/*.css`): the rule checks the literal directory before the first wildcard.
- An absolute host path (`/mnt/...`), a named volume (`data:/x`), `dockerfile_inline` and a remote context: none of them is part of the declared tree.
- A **variant** Dockerfile (`Dockerfile.umami`, `Dockerfile.backup`) that no compose build declares and whose sources resolve nowhere in the tree: an upstream recipe kept for reference. A variant whose sources do resolve is judged normally. A missing bind **file** (`./conf/app.conf`) is a finding: Docker puts a directory in its place and the container fails to read it.

The note is one line per file in the `Build Path Subsystem` section: how many sources stayed unresolved and why.

## A path the build generates

A `COPY dist/` whose `dist/` is produced by an earlier step is not a defect. Declare it in `build-path-allowlist.txt` at the repository root, one relative prefix per line, `#` for comments:

```text
# produced by `npm run build` before `docker build`
app/frontend-v2/dist/
```

Without the declaration the path is reported: the rule prefers a declared false positive to a broken path that stays silent.

## Where it runs

The check runs in the `hub` and `homelab` scopes (`--tag infra`), over `Dockerfile`, `Dockerfile.*`, `*.Dockerfile`, `Containerfile`, `docker-compose*.yml`, `compose.yml` and any `*.yml` under `stacks/`. The NAS mirror (`/mnt/BACKUP/configs-homelab`) and `golden/` copies are not walked: their paths belong to the source host.

## Diagnosing a finding

1. Read the message: it names the context used, the file and the line.
2. Confirm the service's real context: `docker compose config` shows the resolved `context`, even though it does not validate the path.
3. Fix the reference, create the path, or declare it in the allowlist — in that order.

## Sources

- [Dockerfile reference — COPY](https://docs.docker.com/reference/dockerfile/#copy): a local path is relative to the build context, and a leading `/` or `../` is stripped.
- [Compose services — build](https://docs.docker.com/reference/compose-file/services/#build): `dockerfile` is relative to the service's `context`.
- [Compose services — volumes](https://docs.docker.com/reference/compose-file/services/#volumes): a relative bind mount starts with `.` or `..`; anything else is a named volume.
