# shellcheck shell=bash
# Helpers for the secure-registry community fixtures. Committed to
# step-community-org/int-tests as .github/sr-community/lib.sh and sourced by
# sr-community-int.yml and sr-community-prod.yml after checkout.
#
# Secrets never pass through command substitution or argv: OIDC and run tokens
# live in files under $RUNNER_TEMP, are masked as soon as they are read, and
# curl gets the bearer header from a file.
#
# Expects SR_API, SR_AUDIENCE and SR_CHECK_RUN_ID in the environment.

SR_OIDC_FILE="$RUNNER_TEMP/sr-oidc"
SR_SESSION_FILE="$RUNNER_TEMP/sr-session.json"
SR_HDR="$RUNNER_TEMP/sr-auth.hdr"
SR_STATUS=""

# sr_expect ACTUAL WANT LABEL fails the step when ACTUAL is not WANT.
sr_expect() {
  if [ "$1" != "$2" ]; then
    echo "::error::$3: got '$1', want '$2'"
    return 1
  fi
  echo "ok: $3 ($1)"
}

# sr_oidc [AUDIENCE] fetches a fresh GitHub OIDC token into $SR_OIDC_FILE.
sr_oidc() {
  curl -fsS -H "Authorization: Bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
    "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=${1:-$SR_AUDIENCE}" | jq -er .value > "$SR_OIDC_FILE"
  echo "::add-mask::$(cat "$SR_OIDC_FILE")"
}

# sr_uuid prints a random UUID, the shape of a Harden-Runner correlation ID.
sr_uuid() {
  cat /proc/sys/kernel/random/uuid
}

# sr_claims [CHECK_RUN_ID] prints this job's identity as declared claims,
# optionally declaring another check run.
sr_claims() {
  jq -n \
    --arg repository "$GITHUB_REPOSITORY" \
    --arg repository_id "$GITHUB_REPOSITORY_ID" \
    --arg repository_owner "$GITHUB_REPOSITORY_OWNER" \
    --arg repository_owner_id "$GITHUB_REPOSITORY_OWNER_ID" \
    --arg run_id "$GITHUB_RUN_ID" \
    --arg run_attempt "$GITHUB_RUN_ATTEMPT" \
    --arg check_run_id "${1:-$SR_CHECK_RUN_ID}" \
    '{repository: $repository, repository_id: $repository_id, repository_owner: $repository_owner,
      repository_owner_id: $repository_owner_id, run_id: $run_id, run_attempt: $run_attempt,
      check_run_id: $check_run_id, repository_visibility: "public", runner_environment: "github-hosted"}'
}

# sr_body_oidc CONFIG prints a session body carrying $SR_OIDC_FILE.
sr_body_oidc() {
  jq -n --rawfile t "$SR_OIDC_FILE" --arg c "$1" '{oidc_token: ($t | rtrimstr("\n")), config: $c}'
}

# sr_body_declared CLAIMS_JSON CORRELATION_ID ONE_TIME_KEY CONFIG prints a
# declared-claims session body. An empty key is left out.
sr_body_declared() {
  jq -n --argjson claims "$1" --arg cid "$2" --arg key "$3" --arg c "$4" \
    '{claims: $claims, correlation_id: $cid, config: $c} + (if $key == "" then {} else {one_time_key: $key} end)'
}

# sr_session BODY_JSON creates a session. It sets SR_STATUS, keeps the
# response in $SR_SESSION_FILE, writes the bearer header file when a token
# came back, and prints the response without the token.
sr_session() {
  printf '%s' "$1" > "$RUNNER_TEMP/sr-body.json"
  SR_STATUS=$(curl -sS -o "$SR_SESSION_FILE" -w '%{http_code}' -X POST \
    -H 'Content-Type: application/json' --data @"$RUNNER_TEMP/sr-body.json" \
    "$SR_API/secure-registry/sessions")
  rm -f "$RUNNER_TEMP/sr-body.json" "$SR_HDR"
  if [ -n "$(jq -r '.token // empty' "$SR_SESSION_FILE" 2>/dev/null)" ]; then
    echo "::add-mask::$(jq -r .token "$SR_SESSION_FILE")"
    jq -r '"Authorization: Bearer " + .token' "$SR_SESSION_FILE" > "$SR_HDR"
  fi
  echo "session: HTTP $SR_STATUS"
  jq 'del(.token)' "$SR_SESSION_FILE" 2>/dev/null || cat "$SR_SESSION_FILE"
}

# sr_field PATH prints a field of the last session response, empty if absent.
sr_field() {
  jq -r "$1 // empty" "$SR_SESSION_FILE"
}

# sr_has_token reports whether the last session response carried a token.
sr_has_token() {
  if [ -s "$SR_HDR" ]; then echo yes; else echo no; fi
}

# sr_call METHOD URL [OUTFILE] prints the HTTP status of a request made with
# the last session's token.
sr_call() {
  curl -sS -o "${3:-/dev/null}" -w '%{http_code}' -X "$1" -H @"$SR_HDR" "$2"
}
