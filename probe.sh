#!/bin/bash
# Dump the Claude OAuth usage response to a file, without writing the token anywhere.
# Usage: bash probe.sh [output-dir]   (defaults to tmp/probe in this repo)
set -euo pipefail

out_dir="${1:-$(cd "$(dirname "$0")" && pwd)/tmp/probe}"
mkdir -p "$out_dir"
out="$out_dir/usage-$(scutil --get LocalHostName)-$(date +%Y%m%d-%H%M%S).json"

creds=$(security find-generic-password -s "Claude Code-credentials" -w)
token=$(jq -r '.claudeAiOauth.accessToken' <<<"$creds")

{
  echo '{"credential_meta":'
  # Everything about the credential except the secrets themselves.
  jq '.claudeAiOauth | del(.accessToken, .refreshToken) + {hasRefreshToken: (.refreshToken != null)}' <<<"$creds"
  echo ',"response":'
  body=$(curl -sS -w '\n%{http_code}' https://api.anthropic.com/api/oauth/usage \
    -H "Authorization: Bearer $token" \
    -H "anthropic-beta: oauth-2025-04-20")
  status=${body##*$'\n'}
  body=${body%$'\n'*}
  jq -n --argjson status "$status" --arg raw "$body" \
    '{status: $status, body: ($raw | try fromjson catch $raw)}'
  echo '}'
} | jq . >"$out"

echo "Wrote $out"
