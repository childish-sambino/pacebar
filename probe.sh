#!/bin/bash
# Dump the Claude OAuth usage response to a file, without writing the token anywhere.
# Usage: bash probe.sh [output-dir]   (defaults to tmp/probe in this repo)
set -euo pipefail

out_dir="${1:-$(cd "$(dirname "$0")" && pwd)/tmp/probe}"
mkdir -p "$out_dir"
out="$out_dir/usage-$(scutil --get LocalHostName)-$(date +%Y%m%d-%H%M%S).json"

creds=$(security find-generic-password -s "Claude Code-credentials" -a "$USER" -w)
token=$(jq -r '.claudeAiOauth.accessToken' <<<"$creds")
# The token goes into a curl config line below, where a quote or backslash would cut it short.
if [[ ! "$token" =~ ^[A-Za-z0-9._~+/=-]+$ ]]; then
  echo "Unexpected characters in Claude Code's token; not sending it." >&2
  exit 1
fi

{
  echo '{"credential_meta":'
  # Everything about the credential except the secrets themselves.
  jq '.claudeAiOauth | del(.accessToken, .refreshToken) + {hasRefreshToken: (.refreshToken != null)}' <<<"$creds"
  echo ',"response":'
  # The header goes in on stdin so the token never appears in the process list.
  body=$(printf 'header = "Authorization: Bearer %s"\n' "$token" |
    curl -sS -K - -w '\n%{http_code}' https://api.anthropic.com/api/oauth/usage \
      -H "anthropic-beta: oauth-2025-04-20")
  status=${body##*$'\n'}
  body=${body%$'\n'*}
  jq -n --argjson status "$status" --arg raw "$body" \
    '{status: $status, body: ($raw | try fromjson catch $raw)}'
  echo '}'
} | jq . >"$out"

echo "Wrote $out"
