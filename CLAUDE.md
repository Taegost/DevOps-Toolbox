# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What This Repo Is

A Docker image (Dev Container) that bundles pinned versions of DevOps tooling — Terraform, Packer, kubectl, Helm, Ansible, cloud CLIs, database clients, and Python/.NET SDKs. Published to Docker Hub as `taegost/devops-toolbox`. Consumers pull the image into their projects' `.devcontainer/devcontainer.json`.

`docs/solutions/` — documented solutions to past problems (bugs, best practices, tooling decisions, workflow patterns), organized by category with YAML frontmatter (`module`, `tags`, `problem_type`). Relevant when implementing or debugging in documented areas.
`CONCEPTS.md` — shared domain vocabulary (entities, named processes, status concepts), relevant when orienting to the codebase or discussing domain concepts.

## Build Commands

```bash
# Local build (needs .env file copied from .env.example)
cp .env.example .env
docker build \
  $(grep -v '^#' .env | grep -v '^$' | sed 's/^/--build-arg /') \
  -t devops-toolbox:local .

# CI build (multi-arch, no .env needed — ARGs read from Dockerfile defaults)
# Triggered by: push to main, semver tag, weekly cron, workflow_dispatch
# Defined in .github/workflows/build-and-push.yml
```

No test suite, no linter. The CI pipeline's PR build is the validation step — it builds (without pushing) to confirm the Dockerfile is valid.

## Architecture

### Dockerfile Design

**Base image:** `mcr.microsoft.com/devcontainers/base:ubuntu-24.04` — provides git, zsh, oh-my-zsh, curl, non-root `vscode` user, pipx.

**Version pinning pattern:** Each tool's `ARG VERSION` is declared directly above its install block, not grouped at the top. This is intentional — changing one tool's version only invalidates the Docker layer cache from that tool downward, not the entire build.

**Architecture handling:** `TARGETARCH` is set by Docker Buildx (`amd64` or `arm64`). Tools that use different arch naming (AWS CLI: `x86_64`/`aarch64`, gcloud: `x86_64`/`arm`) remap inline with shell conditionals.

**Install method priority:**
1. Direct binary download (most tools) — for exact version pinning
2. APT from a third-party repo (Azure CLI: version pin — Python app with complex deps; PostgreSQL client: major-float from PGDG — package name carries the major, point releases float per build)
3. pipx (Ansible, Python dev tools) — isolated virtualenvs, no dependency conflicts
4. Microsoft install script (.NET SDK) — needed for feature-band control beyond what APT offers
5. Azure CLI extension index (`az extension add --system`, ssh extension) — `--system` installs under the CLI's lib path (`/opt/az/...`) so it survives the `USER vscode` switch

**Ansible setup:** Ansible is installed via pipx into an isolated venv. Collections (`dependencies/ansible-requirements.yml`) are baked in at build time. Supporting Python packages (`dependencies/python-ansible-requirements.txt`) are injected into Ansible's venv via `pipx runpip ansible install`. Azure collection deps are installed from the collection's own requirements file post-install. ansible-lint (`ARG ANSIBLE_LINT_VERSION`) is injected into the same Ansible venv via `pipx runpip ansible install` and exposed by a manual `/usr/local/bin/ansible-lint` symlink — `runpip` creates no `PIPX_BIN_DIR` links. Before the install, the venv's resolved package set is frozen to a constraints file and the install runs under `-c`, so no existing package can be silently upgraded — unsatisfiable requirements fail the build. `pipx runpip ansible check` is retained afterward as a secondary installed-metadata consistency check. Ansible major version bumps require a lockstep `ANSIBLE_LINT_VERSION` bump — ansible-lint tracks the last two major Ansible releases.

**Shell completions:** Written to `/etc/bash_completion.d/` system-wide (not `~/.bashrc`) — available to all users without per-user config. Bash-completion loading is appended to `/etc/bash.bashrc`.

### Dependency Files

| File | Purpose | Version Strategy |
|---|---|---|
| `dependencies/ansible-requirements.yml` | Ansible Galaxy collections baked into image | `>=X,<Y` (compatible range, capped at next major) |
| `dependencies/python-ansible-requirements.txt` | Python packages injected into Ansible's venv | `~=X.Y.Z` (compatible release) |
| `dependencies/python-dev-requirements.txt` | Dev tools (ipython, pytest, black) via pipx | `==X.Y.Z` (exact pin) |

### CI/CD Pipeline

**File:** `.github/workflows/build-and-push.yml`

**Triggers:** push to main, semver tags (`v*.*.*`), PRs to main (build-only validation), weekly Monday 04:00 UTC cron, manual `workflow_dispatch`.

**Platforms:** `linux/amd64`, `linux/arm64` (via QEMU + Buildx).

**Tagging (via docker/metadata-action):**
- `latest` — every push to main + weekly rebuild
- `sha-<short>` — every build (traceability)
- `1.2.3`, `1.2`, `1` — when a `v1.2.3` Git tag is pushed (semver expansion)
- PR builds: no push, no tags

**Security:** Images are signed with Cosign against Sigstore/Fulcio public transparency log. Docker Hub README is synced automatically.

**Required secrets:** `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN` (access token, not password), `DOCKERHUB_IMAGENAME`.

### Tag Validation

Two-stage guard against bad semver tags:
1. `Validate tag format` step — regex check that tag matches `vMAJOR.MINOR.PATCH`
2. `Verify semver tags were generated` step — confirms docker/metadata-action produced non-SHA tags

## Updating a Tool Version

1. Find the tool's `ARG` in the Dockerfile (directly above its install block)
2. Update the version value
3. Update the matching entry in `.env.example`
4. Commit changes and push the branch
5. Run the smoke test (see ABSOLUTE DIRECTIVE below) — report the result
6. Wait for explicit user approval before opening the PR. The user may require additional validation beyond the build.
7. After user approval, create the PR — CI validates the build
8. Merge to main, then tag a new semver release (`v1.2.3`) to publish versioned tags

`.env.example` is the quick-reference for current versions — it mirrors all Dockerfile ARGs with links to each tool's release page in comments.

## ABSOLUTE DIRECTIVE

- **NEVER open a PR for Dockerfile changes without smoke testing first.** The smoke test is `docker build .` — it must complete successfully. Run it, report the result. The PR is gated by user approval; the user may require additional checks beyond the build. Do not open the PR until the user explicitly says to proceed.

## Key Conventions

- No `weekly` tag — semantically identical to `latest`, would add noise
- `kubeseal` and `stern` version ARGs omit the `v` prefix (unlike other tools) because their GitHub release URLs use bare numbers
- `mariadb-client` comes from Ubuntu APT, not MariaDB Foundation repo — MariaDB 12.x lacks a stable version-addressable APT URL
- `postgresql-client-18` comes from the PGDG repo, not Ubuntu APT — noble ships only the PG16 client; the pin floats on the major (the ARG feeds the package name, point releases resolve fresh per build) because PGDG keeps only ~3 package versions in its index — exact point pins break the weekly cacheless rebuild
- Azure Ansible collection Python deps are installed from the collection's own `requirements.txt` (only exists post-install), not pre-listed in `python-ansible-requirements.txt`
- `ps_git_prompt.ps1` is a first-party script (no ARG, no version): source in `dependencies/`, baked to `/usr/local/share/powershell/ps_git_prompt.ps1` via COPY — dot-sourced from the consumer's `$PROFILE` via opt-in `postCreateCommand`, never auto-loaded and not on PATH
- `bw` (Bitwarden CLI) is the image's first fully-unpinned tool — no version ARG and no `.env.example` mirror entry (the Version mirror invariant ties entries to ARGs); each cacheless build (weekly cron, `workflow_dispatch` default, `--no-cache`) resolves the newest `cli-v*` release via one unauthenticated GitHub API call with a 24-hour release-age floor, while PR and semver-tag builds reuse the GHA-cached layer, so a versioned tag can ship cache-stale `bw`. Deliberate user decision to deviate from the pin convention — security patches on a secrets tool arrive without a manual bump, accepted at the cost of byte-reproducible versioned image tags. No shell completion ships for any shell (scoped out by user decision)
- `/usr/local/bin/bw` is a first-party flock(1) wrapper (`dependencies/bw.sh`); the real binary installs as `/usr/local/bin/bw.real`. Every invocation takes an exclusive per-uid lock because bw's lowdb `data.json` has no reliable inter-process locking — concurrent processes (e.g. the community.general bitwarden Ansible lookup, ~400 subprocesses per run) corrupt vault state, which surfaces as "Vault locked" right after a successful login (bitwarden/clients#2735, open since 2021, unfixed as of 2026.11.2 — PM-45308's partial synchronous lock shipped in 2026.11.0 doesn't hold under bursts). `bw serve` bypasses the lock (a daemon would hold it forever); stdin-reading invocations (encode always; create/edit without a payload positional; never `create attachment`) drain stdin before taking the lock — pipeline-deadlock avoidance without stealing input from read loops. The lock lives in a fixed private owner-checked dir (`$HOME/.cache/bw`, 0700 — fixed so every caller of one uid+HOME shares one lock file; an XDG_RUNTIME_DIR preference would split systemd sessions from cron), not /tmp. The wrapper's Dockerfile block validates serialization at build time (exclusion proof behind a held lock + 6-way concurrent burst). README documents CLI usage including the mandatory `eval "$(bw-login)"` form
- `.dockerignore` excludes `.github`, `.devcontainer`, and README.md — the image doesn't need them
