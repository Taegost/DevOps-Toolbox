#!/usr/bin/env bash
# bw — Bitwarden CLI concurrency wrapper.
#
# The real binary this fronts lives at /usr/local/bin/bw.real. This wrapper
# exists because bw stores all account state in one lowdb JSON file
# (~/.config/Bitwarden CLI/data.json) with no reliable inter-process
# locking. When bw processes overlap, a reader can catch data.json
# mid-write and fail with:
#
#     Error creating lowdb storage adapter, "Malformed JSON in file:
#     .../data.json — Unterminated"
#
# …and bw's recovery path then purges auth state back to a fresh
# bootstrap profile (the prior file is renamed data.json.bak). Every
# subsequent command reports "Vault locked" / "You are not logged in." —
# which looks like a session problem but is file corruption.
#
# Upstream tracking: https://github.com/bitwarden/clients/issues/2735
# (open since Sep 2021; reproduced on 2026.11.1 even after the PM-45308
# synchronous-lock work shipped in 2026.11.0). The failure is
# timing-dependent: bursts that avoid a background sync write succeed,
# which is why it presents as intermittent ("worked last week").
#
# HOW IT WORKS
#   1. Subcommand detection: the first non-option argument (skipping the
#      value of a preceding --session) identifies the subcommand, so
#      global options in front of it (`bw --nointeraction serve`) cannot
#      hide it from the checks below.
#   2. `serve` bypass: serve is a long-lived daemon that would hold the
#      lock forever and deadlock every other invocation — it runs
#      unwrapped (with a note). Mixing serve with concurrent CLI calls
#      re-exposes the upstream race; do not combine them against one
#      data directory.
#   3. stdin drain: encode/create/edit accept piped input. A process
#      holding (or queueing for) the lock while waiting for pipe EOF can
#      deadlock against an upstream bw stage queued on the same lock
#      (`bw get template folder | jq ... | bw encode | bw create folder`).
#      For those subcommands with non-tty stdin, stdin is drained to an
#      fd-backed temp file BEFORE the lock is taken and replayed to the
#      real binary after — binary-safe (no command substitution). Tty
#      stdin is untouched so interactive prompts keep working.
#   4. Lock: exclusive flock on a file inside a private, owner-checked
#      directory — ${XDG_RUNTIME_DIR:-$HOME/.cache}/bw, mode 0700. Not
#      /tmp: a predictable /tmp path lets another local UID precreate or
#      symlink the lock file, denying service to every bw call. The
#      directory is verified user-owned with no group/world access bits
#      before use; a violation is fatal and loud.
#   5. exec: the lock is an open file description on fd 9 — exec hands
#      it to the child and the kernel releases it at process exit, so no
#      unlocking logic is needed. Readers are serialized too: bw writes
#      data.json even on nominally read-only commands (lastSync refresh,
#      its own data.json.lock bookkeeping), so locking only writers would
#      not close the race.
#
# ESCAPE HATCHES
#   - /usr/local/bin/bw.real — the unwrapped binary, for debugging or if
#     this wrapper ever misbehaves. Concurrent bw.real + bw use re-exposes
#     the race; pick one.
set -euo pipefail

REAL=/usr/local/bin/bw.real

if [ ! -x "${REAL}" ]; then
    echo "bw: error: real binary ${REAL} missing — this wrapper fronts it; reinstall the image bw layer" >&2
    exit 127
fi

# --- 1. Subcommand detection (first non-option token; --session eats one) ---
subcommand=""
skip_next=0
for arg in "$@"; do
    if [ "${skip_next}" = 1 ]; then skip_next=0; continue; fi
    case "${arg}" in
        --session) skip_next=1 ;;
        -*) ;;
        *) subcommand="${arg}"; break ;;
    esac
done

# --- 2. serve bypass ---
if [ "${subcommand}" = "serve" ]; then
    echo "bw: note: 'serve' runs without the concurrency lock (long-lived daemon would hold it forever); do not mix with concurrent bw CLI calls" >&2
    exec "${REAL}" "$@"
fi

if ! command -v flock >/dev/null 2>&1; then
    echo "bw: warning: flock(1) not found — running UNSERIALIZED; concurrent invocations can corrupt vault state (bitwarden/clients#2735)" >&2
    exec "${REAL}" "$@"
fi

# --- 3. stdin drain for piped-input subcommands (deadlock avoidance) ---
stdin_redirected=0
case "${subcommand}" in
    encode|create|edit)
        if [ ! -t 0 ]; then
            tmpin=$(mktemp "${TMPDIR:-/tmp}/bw-stdin.XXXXXX")
            cat >"${tmpin}"
            exec 8<"${tmpin}"
            rm -f "${tmpin}"
            stdin_redirected=1
        fi
        ;;
esac

# --- 4. private, owner-checked lock directory ---
# Guard before the assignment: when XDG_RUNTIME_DIR is unset, ${HOME} in
# the default below is evaluated, and set -u aborts the script right
# there ("HOME: unbound variable") — the guard must come first to fire.
if [ -z "${XDG_RUNTIME_DIR:-}" ] && [ -z "${HOME:-}" ]; then
    echo "bw: error: neither XDG_RUNTIME_DIR nor HOME is set — refusing to guess a lock location (bw.real still works unwrapped)" >&2
    exit 1
fi
lock_dir="${XDG_RUNTIME_DIR:-${HOME}/.cache}/bw"
mkdir -p -m 700 "${lock_dir}"
lock_mode=$(stat -c %a "${lock_dir}")
if [ "$(stat -c %u "${lock_dir}")" != "$(id -u)" ] || [ "$(( (8#${lock_mode}) & 8#77 ))" -ne 0 ]; then
    echo "bw: error: lock dir ${lock_dir} is not owned by uid $(id -u) or is group/world-accessible (mode ${lock_mode}) — refusing to serialize through it" >&2
    exit 1
fi

# --- 5. serialize, replay drained stdin if present, exec ---
exec 9>"${lock_dir}/lock"
flock 9
if [ "${stdin_redirected}" = 1 ]; then
    exec "${REAL}" "$@" <&8
fi
exec "${REAL}" "$@"
