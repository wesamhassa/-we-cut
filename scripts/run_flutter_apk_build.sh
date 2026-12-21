#!/usr/bin/env bash
# CI-only wrapper: preserve exact build arguments, retry repository transport
# failures, and never treat a compiler failure as a successful build.
set -euo pipefail

delay="${WE_CUT_GRADLE_RETRY_DELAY_SECONDS:-30}"
[[ "$delay" =~ ^(0|[1-9][0-9]*)$ ]] || { echo "Invalid Gradle retry delay" >&2; exit 2; }
(( $# > 0 )) || { echo "Expected Flutter APK build arguments" >&2; exit 2; }
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
is_transient_repository_failure() {
  # Require both a dependency resolution/download context and a known
  # transient transport status. Do not retry real source/compile errors.
  if grep -Eiq '\.dart:[0-9]+:[0-9]+: Error:|error: (cannot find symbol|unresolved reference|compilation failed)|(^|[[:space:]])Compilation failed|Execution failed for task .*compileFlutterBuild' "$1"; then
    return 1
  fi
  grep -Eiq '(Could not (resolve|get resource|download|GET|HEAD|transfer)|Failed to (fetch|download)|Could not resolve all (artifacts|files))' "$1" &&
  grep -Eiq '(Received status code (429|502|503|504) from server|HTTP (429|502|503|504)([[:space:]]|$)|Too Many Requests|Premature EOF|Connection reset|Read timed out|Connect timed out|Connection timed out|Temporary failure in name resolution)' "$1"
}
for attempt in 1 2 3; do
  echo "WE_CUT_GRADLE_BUILD_ATTEMPT $attempt"
  set +e
  flutter build apk "$@" 2>&1 | tee "$log"
  status=("${PIPESTATUS[@]}")
  set -e
  if (( status[1] != 0 )); then
    echo "Could not capture build output; not retrying" >&2
    exit "${status[1]}"
  fi
  if (( status[0] == 0 )); then
    echo "WE_CUT_GRADLE_BUILD_READY attempt=$attempt"
    exit 0
  fi
  if (( status[0] >= 128 || attempt == 3 )) || ! is_transient_repository_failure "$log"; then
    echo "Build failed; no further transient dependency retry" >&2
    exit "${status[0]}"
  fi
  wait_seconds="$((delay*attempt))"
  echo "WE_CUT_GRADLE_REPOSITORY_RETRY delaying ${wait_seconds}s" >&2
  sleep "$wait_seconds"
done
