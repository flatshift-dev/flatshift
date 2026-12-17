#!/bin/bash
set -euo pipefail

action_dir=$(cd "$(dirname "$0")" && pwd)
pinned_file=$action_dir/pinned.json

say() { printf 'flatshift action: %s\n' "$*"; }
die() { printf '::error::flatshift action: %s\n' "$*"; exit 1; }

field() {
  sed -n "s/.*\"$2\":\"\{0,1\}\([^\",}]*\).*/\1/p" <<< "$1" | head -n 1
}

pinned=$(tr -d ' \n' < "$pinned_file")
want_version=$(field "$pinned" version)
want_epoch=$(field "$pinned" soundness_epoch)
want_schema=$(field "$pinned" cache_schema)
pinned_base_url=$(sed -n 's/.*"base_url":"\([^"]*\)".*/\1/p' <<< "$pinned" | head -n 1)

newest() {
  printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1
}

at_least() {
  local have=${1%%+*} want=${2%%+*}
  local have_core=${have%%-*} want_core=${want%%-*}
  if [ "$have_core" != "$want_core" ]; then
    [ "$(newest "$have_core" "$want_core")" = "$have_core" ]
  elif [ "$have" = "$have_core" ]; then
    true
  elif [ "$want" = "$want_core" ]; then
    false
  else
    [ "$(newest "${have#*-}" "${want#*-}")" = "${have#*-}" ]
  fi
}

why_not_current() {
  local binary=$1 reported version
  [ -x "$binary" ] || { echo "not an executable file"; return; }
  reported=$("$binary" version --json 2> /dev/null | tr -d ' \n') || true
  version=$(field "$reported" version)
  [ -n "$version" ] || { echo "too old to report its soundness epoch (flatshift version --json)"; return; }
  at_least "$version" "$want_version" || { echo "version $version is older than $want_version"; return; }
  [ "$(field "$reported" soundness_epoch)" = "$want_epoch" ] || { echo "soundness epoch $(field "$reported" soundness_epoch), this action expects $want_epoch"; return; }
  [ "$(field "$reported" cache_schema)" = "$want_schema" ] || { echo "cache schema $(field "$reported" cache_schema), this action expects $want_schema"; return; }
}

resolve() {
  local real
  real=$(readlink -f "$1" 2> /dev/null) && [ -e "$real" ] && echo "$real"
}

replaceable() {
  local entry=$1 dir
  [ -O "$entry" ] || [ -w "$entry" ] && { echo "$entry"; return; }
  while [ "$entry" != / ]; do
    dir=$(dirname "$entry")
    if [ -w "$dir" ] && { [ ! -k "$dir" ] || [ -O "$entry" ] || [ -O "$dir" ]; }; then
      echo "$dir"
      return
    fi
    entry=$dir
  done
}

on_path() {
  case ":$PATH:" in *":$1:"*) return 0 ;; esac
  [ -f "${GITHUB_PATH:-/dev/null}" ] && grep -qxF "$1" "$GITHUB_PATH"
}

prepend_path() {
  on_path "$1" && return
  echo "$1" >> "$GITHUB_PATH"
  PATH="$1:$PATH"
}

set_env() {
  echo "$1=$2" >> "$GITHUB_ENV"
  export "$1=$2"
}

home=${FLATSHIFT_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/flatshift}

candidates=()
[ -n "${FLATSHIFT_RUNNER_BIN:-}" ] && candidates+=("$FLATSHIFT_RUNNER_BIN")
found=$(command -v flatshift 2> /dev/null || true)
[ -n "$found" ] && candidates+=("$found")

binary=""
taken=""
for candidate in ${candidates[@]+"${candidates[@]}"}; do
  real=$(resolve "$candidate") || { say "not using $candidate: not found"; continue; }
  open=$(replaceable "$real")
  if [ -n "$open" ]; then
    say "not using $candidate: this job can write $open, so an earlier job could have replaced it"
    continue
  fi
  candidate=$real
  reason=$(why_not_current "$candidate")
  if [ -z "$reason" ]; then
    binary=$candidate
    taken=reused
    say "reusing $candidate ($("$candidate" --version)): current for this action (flatshift $want_version, soundness epoch $want_epoch, cache schema $want_schema)"
    break
  fi
  say "not using $candidate: $reason"
done

if [ -z "$binary" ]; then
  case "${RUNNER_ARCH:-$(uname -m)}" in
    X64 | x86_64 | amd64) arch=x86_64 ;;
    ARM64 | aarch64 | arm64) arch=aarch64 ;;
    *) die "no flatshift build for the runner architecture ${RUNNER_ARCH:-$(uname -m)}" ;;
  esac
  tool_dir=${RUNNER_TEMP:?RUNNER_TEMP is not set}/flatshift/$want_version/$arch
  INPUT_BASE_URL=${INPUT_BASE_URL:-$pinned_base_url}
  [ -n "${INPUT_TARBALL:-}${INPUT_BASE_URL:-}" ] || die "flatshift $want_version is not on this runner: set the tarball or base-url input"
  install_home=$home
  [ -z "${FLATSHIFT_RUNNER_BIN:-}" ] || install_home=$RUNNER_TEMP/flatshift-shims
  export FLATSHIFT_BIN_DIR=$tool_dir FLATSHIFT_SHA256=${INPUT_SHA256:-}
  if [ -n "${INPUT_TARBALL:-}" ]; then
    FLATSHIFT_HOME=$install_home sh "$action_dir/../../scripts/install.sh" "$INPUT_TARBALL" > /dev/null
  else
    FLATSHIFT_HOME=$install_home FLATSHIFT_BASE_URL=$INPUT_BASE_URL sh "$action_dir/../../scripts/install.sh" > /dev/null
  fi
  reason=$(why_not_current "$tool_dir/flatshift")
  [ -z "$reason" ] || die "the flatshift just installed in $tool_dir is not the one this action pins: $reason"
  taken=installed
  say "installed $("$tool_dir/flatshift" --version) in $tool_dir, for this job only"
  binary=$tool_dir/flatshift
  prepend_path "$tool_dir"
fi

if [ -n "${FLATSHIFT_RUNNER_BIN:-}" ]; then
  runner_shims=$(dirname "$(dirname "$FLATSHIFT_RUNNER_BIN")")/bin
  runner_launcher=$(resolve "$FLATSHIFT_RUNNER_BIN" || true)
  if [ "$taken" = reused ] && [ "$binary" = "$runner_launcher" ] && [ -d "$runner_shims" ] && [ -z "$(replaceable "$(cd "$runner_shims" && pwd -P)")" ]; then
    shims=$runner_shims
  else
    job_home=${RUNNER_TEMP:?RUNNER_TEMP is not set}/flatshift-shims
    FLATSHIFT_HOME=$job_home "$binary" install > /dev/null
    shims=$job_home/bin
    say "this job runs its own shims from $shims and leaves the runner's untouched: to have every job use the runner's, run sudo flatshift install --runner again with flatshift $want_version or later"
  fi
else
  shims=$home/bin
  if [ "$taken" != reused ] || [ ! -L "$shims/cargo" ] || [ -n "$(why_not_current "$home/launcher/flatshift")" ]; then
    "$binary" install > /dev/null
  fi
fi
prepend_path "$shims"
shadowing=""
for shim in "$shims"/*; do
  name=$(basename "$shim")
  found=$(command -v "$name" 2> /dev/null || true)
  [ -n "$found" ] && [ "$found" != "$shim" ] && { shadowing=$found; break; }
done
if [ -n "$shadowing" ]; then
  echo "$shims" >> "$GITHUB_PATH"
  PATH="$shims:$PATH"
  say "the shims were behind $shadowing, put on PATH by an earlier step: put back first"
fi
[ "$taken" = reused ] && [ "$(command -v flatshift || true)" != "$binary" ] && prepend_path "$(dirname "$binary")"

resolved=$(command -v flatshift)
reason=$(why_not_current "$resolved")
[ -z "$reason" ] || die "flatshift on PATH is $resolved, which is not current: $reason"
launcher=$(dirname "$shims")/launcher/flatshift
reason=$(why_not_current "$launcher")
[ -z "$reason" ] || die "the shims in $shims run $launcher, which is not current: $reason"

case "${INPUT_MODE:-}" in
  verify) set_env FLATSHIFT_VERIFY 1 ;;
  replay) set_env FLATSHIFT_VERIFY 0 ;;
  "") [ -n "${FLATSHIFT_VERIFY:-}" ] || set_env FLATSHIFT_VERIFY 1 ;;
  *) die "mode ${INPUT_MODE}: verify or replay" ;;
esac
[ -n "${FLATSHIFT_TELEMETRY:-}" ] || set_env FLATSHIFT_TELEMETRY 0
if [ -z "${FLATSHIFT_ENABLE_UNDER:-}" ] && [ -n "${RUNNER_WORKSPACE:-}" ]; then
  set_env FLATSHIFT_ENABLE_UNDER "$(dirname "$RUNNER_WORKSPACE")"
fi

write_source=""
[ -z "${INPUT_WRITE:-}" ] || write_source=input
remote=${INPUT_REMOTE_URL:-}
if [ -n "${INPUT_HOSTED_CACHE:-}" ]; then
  set_env FLATSHIFT_HOSTED_CACHE "$INPUT_HOSTED_CACHE"
  if [ -z "$remote" ] && [ -z "${FLATSHIFT_REMOTE_URL:-}" ]; then
    remote=s3://$(tr '[:upper:]' '[:lower:]' <<< "$INPUT_HOSTED_CACHE")/main
    [ -n "${INPUT_REMOTE_ENDPOINT:-}" ] || INPUT_REMOTE_ENDPOINT=https://cache.flatshift.dev
    [ -n "${INPUT_REMOTE_REGION:-}" ] || INPUT_REMOTE_REGION=auto
  fi
  if [ -z "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ] || [ -z "${ACTIONS_ID_TOKEN_REQUEST_TOKEN:-}" ]; then
    echo "::warning::flatshift action: the hosted cache needs \`permissions: id-token: write\` on this job (GitHub OIDC); checks run without it"
  fi
fi
if [ -z "$remote" ] && [ -z "${FLATSHIFT_REMOTE_URL:-}" ] && [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ]; then
  remote=gha://flatshift
  if [ -z "${INPUT_WRITE:-}" ]; then
    if [ "${GITHUB_EVENT_NAME:-}" = push ] && [ -n "${DEFAULT_BRANCH:-}" ] && [ "${GITHUB_REF:-}" = "refs/heads/$DEFAULT_BRANCH" ]; then
      INPUT_WRITE=true
      write_source="push to the default branch"
    else
      INPUT_WRITE=false
      write_source="not a push to the default branch"
    fi
  fi
fi
[ -n "$write_source" ] || write_source=$([ -n "${FLATSHIFT_REMOTE_WRITE:-}" ] && echo FLATSHIFT_REMOTE_WRITE || echo unset)
[ -z "$remote" ] || set_env FLATSHIFT_REMOTE_URL "$remote"
[ -z "${INPUT_WRITE:-}" ] || set_env FLATSHIFT_REMOTE_WRITE "$INPUT_WRITE"
[ -z "${INPUT_WRITER:-}" ] || set_env FLATSHIFT_REMOTE_WRITER "$INPUT_WRITER"
[ -z "${INPUT_TRUSTED_WRITERS:-}" ] || set_env FLATSHIFT_REMOTE_TRUSTED_WRITERS "$INPUT_TRUSTED_WRITERS"
[ -z "${INPUT_WRITER_KEYS:-}" ] || set_env FLATSHIFT_REMOTE_WRITER_KEYS "$INPUT_WRITER_KEYS"
[ -z "${INPUT_REMOTE_ENDPOINT:-}" ] || set_env FLATSHIFT_REMOTE_ENDPOINT "$INPUT_REMOTE_ENDPOINT"
[ -z "${INPUT_REMOTE_REGION:-}" ] || set_env FLATSHIFT_REMOTE_REGION "$INPUT_REMOTE_REGION"
[ "${INPUT_STRICT_ENV:-false}" != true ] || set_env FLATSHIFT_ENV_STRICT 1
if [ -n "${FLATSHIFT_REMOTE_URL:-}" ]; then
  [ -n "${FLATSHIFT_REMOTE_UPLOAD:-}" ] || set_env FLATSHIFT_REMOTE_UPLOAD deferred
  [ -n "${FLATSHIFT_REMOTE_BRANCH:-}" ] || set_env FLATSHIFT_REMOTE_BRANCH "${GITHUB_BASE_REF:-${GITHUB_REF_NAME:-${DEFAULT_BRANCH:-default}}}"
fi
case "${FLATSHIFT_REMOTE_URL:-}" in
  gha://*)
    [ -n "${ACTIONS_RESULTS_URL:-}" ] && set_env ACTIONS_RESULTS_URL "$ACTIONS_RESULTS_URL"
    [ -n "${ACTIONS_RUNTIME_TOKEN:-}" ] && set_env ACTIONS_RUNTIME_TOKEN "$ACTIONS_RUNTIME_TOKEN"
    ;;
esac

events=$home/events.jsonl
echo "events_from=$(wc -c 2> /dev/null < "$events" | tr -dc 0-9 || echo 0)" >> "${GITHUB_STATE:-/dev/null}"
echo "binary=$resolved" >> "${GITHUB_STATE:-/dev/null}"
echo "shims=$shims" >> "${GITHUB_STATE:-/dev/null}"
{
  echo "path=$taken"
  echo "binary=$resolved"
  echo "version=$("$resolved" --version | cut -d ' ' -f 2)"
} >> "${GITHUB_OUTPUT:-/dev/null}"
doctor_status=0
doctor=$("$resolved" doctor 2>&1) || doctor_status=$?
write_line="write ${FLATSHIFT_REMOTE_WRITE:-false}"
refused=""
if [ -n "${FLATSHIFT_HOSTED_CACHE:-}" ]; then
  hosted=$(sed -n 's/.*remote[: ] *\(hosted cache: .*\)$/\1/p' <<< "$doctor" | head -n 1)
  case "$hosted" in
    "hosted cache: role write as "*) role=${hosted#hosted cache: role write as } && role=${role%%,*} ;;
    "hosted cache: role write,"*) role="write" ;;
    "hosted cache: role read,"*) role="read" ;;
    *) role="" ;;
  esac
  role_writes=$([ -n "$role" ] && [ "$role" != read ] && echo true || echo false)
  if [ "$write_source" = unset ]; then
    write=$role_writes
    write_reason=$([ -n "$role" ] && echo "from role $role" || echo "no role granted")
  else
    case "$(tr '[:upper:]' '[:lower:]' <<< "$FLATSHIFT_REMOTE_WRITE" | tr -d ' ')" in
      1 | true | yes | on) write=true ;;
      *) write=false ;;
    esac
    write_reason=$write_source
    if [ "$write" = true ] && [ "$role_writes" = false ]; then
      write=false
      write_reason=$([ -n "$role" ] && echo "from role $role" || echo "no role granted")
      refused="write requested ($write_source) but the hosted cache role is ${role:-not granted}: nothing is uploaded"
    fi
  fi
  write_line="write $write ($write_reason)"
  echo "write=$write" >> "${GITHUB_STATE:-/dev/null}"
fi
echo "write_reason=${write_reason:-$write_source}" >> "${GITHUB_STATE:-/dev/null}"
say "path taken: $taken; mode $([ "$FLATSHIFT_VERIFY" = 1 ] && echo verify || echo replay); remote ${FLATSHIFT_REMOTE_URL:-none}, $write_line"
if [ -n "${FLATSHIFT_HOSTED_CACHE:-}" ]; then
  say "${hosted:-hosted cache: no answer}"
  [ -z "$refused" ] || say "$refused"
  echo "hosted=${hosted:-hosted cache: no answer}" >> "${GITHUB_STATE:-/dev/null}"
fi
[ "$doctor_status" = 0 ] || echo "::warning::flatshift doctor reported a problem, checks still run (without reuse where flatshift cannot work)"
if [ -n "${FLATSHIFT_REMOTE_URL:-}" ]; then
  "$resolved" remote restore 2>&1 || say "durations not restored: every check looks up the remote cache"
fi
