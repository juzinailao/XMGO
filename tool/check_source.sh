#!/usr/bin/env bash
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
mode=${1:-}
scanner=${XMGO_GITLEAKS_BIN:-gitleaks}
if ! command -v "$scanner" >/dev/null 2>&1; then
  printf '%s\n' 'Gitleaks is required for the XMGO privacy check.' >&2
  exit 1
fi

case "$mode" in
  local)
    publisher=$(git config --local --get xmgo.publisher)
    email=$(git config --local --get xmgo.publisherEmail)
    expected="$publisher <$email> "
    if [[ "$(git var GIT_AUTHOR_IDENT)" != "$expected"* || "$(git var GIT_COMMITTER_IDENT)" != "$expected"* ]]; then
      printf '%s\n' 'Effective Git author or committer does not match the configured publisher.' >&2
      exit 1
    fi
    private_list=$(git config --local --get xmgo.privacyList)
    [[ -s $private_list && -r $private_list ]]
    python3 tool/privacy_audit.py --staged --private-list "$private_list"
    "$scanner" git --staged --redact=100 --no-banner
    ;;
  history)
    python3 tool/privacy_audit.py --staged
    "$scanner" git --log-opts='--all' --redact=100 --no-banner
    ;;
  *)
    printf '%s\n' 'Usage: tool/check_source.sh local|history' >&2
    exit 2
    ;;
esac
