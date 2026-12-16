#!/usr/bin/env bash
# Smoke test for a running paywall-lab. Usage: scripts/smoke.sh http://127.0.0.1:8080
# Prints one line per check and a final "SMOKE: passed/total" line.
# Exits 1 if any check fails.
set -u

BASE="${1:-http://127.0.0.1:8080}"
SECRET="${NOTIFICATION_SIGNING_SECRET:-}"
USER_ID="smoke-$(date +%s)-$RANDOM"
pass=0
total=0

check() { # name, condition result (0 = ok)
  total=$((total + 1))
  if [ "$2" -eq 0 ]; then
    pass=$((pass + 1))
    echo "ok   $1"
  else
    echo "FAIL $1"
  fi
}

code() { curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$@"; }

check "GET /healthz returns 200" "$([ "$(code "$BASE/healthz")" = 200 ] && echo 0 || echo 1)"

body="$(curl -s --max-time 10 "$BASE/healthz")"
check "healthz body is {\"status\":\"ok\"}" "$([ "$body" = '{"status":"ok"}' ] && echo 0 || echo 1)"

paywall="$(curl -s --max-time 10 "$BASE/v1/paywall?country=US&user_id=$USER_ID")"
check "GET /v1/paywall for US returns JSON" "$(echo "$paywall" | jq -e . >/dev/null 2>&1 && echo 0 || echo 1)"

purchase_body="{\"user_id\":\"$USER_ID\",\"product_id\":\"premium_monthly\",\"store\":\"app_store\",\"country\":\"US\",\"sandbox\":true}"
purchase_code="$(code -X POST -H 'content-type: application/json' -d "$purchase_body" "$BASE/v1/purchases")"
check "POST /v1/purchases is accepted ($purchase_code)" "$(case "$purchase_code" in 200 | 201) echo 0 ;; *) echo 1 ;; esac)"

access="$(curl -s --max-time 10 "$BASE/v1/entitlements/$USER_ID" | jq -r '.has_access')"
check "entitlement shows access after purchase" "$([ "$access" = true ] && echo 0 || echo 1)"

unsigned="$(code -X POST -H 'content-type: application/json' \
  -d '{"type":"REFUND","original_transaction_id":"x","notification_id":"n1"}' "$BASE/v1/store-notifications")"
check "unsigned store notification is rejected with 401 ($unsigned)" "$([ "$unsigned" = 401 ] && echo 0 || echo 1)"

if [ -n "$SECRET" ]; then
  tx="$(curl -s --max-time 10 "$BASE/v1/entitlements/$USER_ID" | jq -r '.subscriptions[0].original_transaction_id // empty')"
  raw="{\"type\":\"REFUND\",\"original_transaction_id\":\"$tx\",\"notification_id\":\"smoke-$RANDOM\"}"
  ts="$(date +%s)"
  sig="$(printf '%s.%s' "$ts" "$raw" | openssl dgst -sha256 -hmac "$SECRET" -hex | sed 's/^.* //')"
  signed="$(code -X POST -H 'content-type: application/json' -H "X-Paywall-Timestamp: $ts" \
    -H "X-Paywall-Signature: v1=$sig" -d "$raw" "$BASE/v1/store-notifications")"
  check "signed REFUND notification is accepted ($signed)" "$([ "$signed" = 200 ] && echo 0 || echo 1)"
  access="$(curl -s --max-time 10 "$BASE/v1/entitlements/$USER_ID" | jq -r '.has_access')"
  check "entitlement is gone after the refund" "$([ "$access" = false ] && echo 0 || echo 1)"
fi

echo "SMOKE: $pass/$total passed"
[ "$pass" -eq "$total" ]
