#!/usr/bin/env bash
# Copies the assistant's conversation contract from an OpsAPI checkout into the app's test fixtures, so
# AIConversationContractTests checks the app against what the API really sends (opsapi docs/ai-actions).
#   scripts/sync-ai-contract.sh ../opsapi
set -euo pipefail
OPSAPI="${1:?usage: scripts/sync-ai-contract.sh <path to an opsapi checkout>}"
FIXTURES="$(cd "$(dirname "$0")/.." && pwd)/WSLCRMTests/Fixtures"
cp "$OPSAPI/docs/ai-actions/v1.live.json" "$FIXTURES/ai_actions_v1_live.json"
cp "$OPSAPI/docs/ai-actions/v1.examples.json" "$FIXTURES/ai_actions_v1_examples.json"
echo "Copied. Run AIConversationContractTests."
