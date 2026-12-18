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
#   1. Argument scan: the whole argv is scanned (options may appear
#      anywhere; the values of value-taking options are skipped), so
#      global options in front of the subcommand (`bw --nointeraction
#      serve`) cannot hide it from the checks below. The scan also
#      collects the positionals after the subcommand, which section 3's
#      drain decision needs.
#   2. `serve` bypass: serve is a long-lived daemon that would hold the
#      lock forever and deadlock every other invocation — it runs
#      unwrapped (with a note). Mixing serve with concurrent CLI calls
#      re-exposes the upstream race; do not combine them against one
#      data directory.
#   3. stdin drain: encode always reads stdin; create/edit read it only
#      when no payload positional is given; `create attachment` never
#      reads it. Draining matters because a process holding (or
#      queueing for) the lock while waiting for pipe EOF can deadlock
#      against an upstream bw stage queued on the same lock
#      (`bw get template folder | jq ... | bw encode | bw create folder`),
#      while draining when bw would NOT read stdin breaks callers — a
#      read loop (`while read -r p; do bw create folder "$p"; done`)
#      would lose every record after the first, and `create attachment`
#      would hang on an open pipe. So the drain decision mirrors bw's
#      own stdin grammar, computed from the positional shape of the
#      invocation. When draining, stdin is copied to an fd-backed temp
#      file BEFORE the lock is taken and replayed to the real binary
#      after — binary-safe (no command substitution). Tty stdin is
#      untouched so interactive prompts keep working.
#   4. Lock: exclusive flock on a file inside a private, owner-checked
#      directory — $HOME/.cache/bw, mode 0700. The location is fixed
#      (no XDG_RUNTIME_DIR preference): callers of one uid+HOME must
#      share ONE lock file or serialization silently splits (a systemd
#      session exports XDG_RUNTIME_DIR, a cron job does not — both hit
#      the same vault). Not /tmp: a predictable /tmp path lets another
#      local UID precreate or symlink the lock file, denying service to
#      every bw call. The directory is verified user-owned with no
#      group/world access bits before use; a violation is fatal and loud.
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

# --- 1. Argument scan: subcommand + the next three positionals ---
# Options may appear anywhere (bw follows commander.js, which accepts
# intermixed order), so the whole argv is scanned, not just a prefix.
# Options that take a separate value are skipped together with the
# value; `--opt=value` is self-contained. Value-taking options known to
# bw 2026.11.x: --session, --file, --itemid, --organizationid, --output.
# bw is unpinned — a future value-taking option would shift the
# positional count and skew the drain decision in section 3 (worst
# case: a drained or skipped stdin where the other was correct).
subcommand=""; pos1=""; pos2=""; pos3=""; skip_next=0
for arg in "$@"; do
    if [ "${skip_next}" = 1 ]; then skip_next=0; continue; fi
    case "${arg}" in
        --session|--file|--itemid|--organizationid|--output)
            skip_next=1 ;;
        -*) ;;
        *)
            if [ -z "${subcommand}" ]; then subcommand="${arg}"
            elif [ -z "${pos1}" ]; then pos1="${arg}"
            elif [ -z "${pos2}" ]; then pos2="${arg}"
            elif [ -z "${pos3}" ]; then pos3="${arg}"
            fi ;;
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

# --- 3. stdin drain, scoped to invocations bw will actually read ---
# encode always reads stdin. create reads it only when the payload
# positional is absent (pos2 empty) — `create attachment` never reads
# it. edit reads it only when the payload positional (pos3) is absent.
# Draining outside that set steals input from callers (read loops lose
# records; attachment hangs on open pipes) — see header item 3.
stdin_redirected=0
drain_stdin=0
case "${subcommand}" in
    encode) drain_stdin=1 ;;
    create)
        if [ "${pos1}" != "attachment" ] && [ -z "${pos2}" ]; then drain_stdin=1; fi
        ;;
    edit)
        if [ -z "${pos3}" ]; then drain_stdin=1; fi
        ;;
esac
if [ "${drain_stdin}" = 1 ] && [ ! -t 0 ]; then
    tmpin=$(mktemp "${TMPDIR:-/tmp}/bw-stdin.XXXXXX")
    # Cleanup before any byte is copied: a failed or interrupted cat
    # must not leave the partial payload on disk (set -e alone exits
    # without reaching the rm below; signals skip it entirely).
    trap 'rm -f "${tmpin}"' EXIT HUP INT TERM
    cat >"${tmpin}"
    exec 8<"${tmpin}"
    rm -f "${tmpin}"
    trap - EXIT HUP INT TERM
    stdin_redirected=1
fi

# --- 4. private, owner-checked lock directory ---
# Fixed location: every caller of one uid+HOME shares one lock file
# (see header item 4). The guard runs before the assignment because
# ${HOME} below is evaluated eagerly under set -u ("HOME: unbound
# variable" would abort the script before the friendly error fires).
if [ -z "${HOME:-}" ]; then
    echo "bw: error: HOME is not set — refusing to guess a lock location (bw.real still works unwrapped)" >&2
    exit 1
fi
lock_dir="${HOME}/.cache/bw"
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
