#!/usr/bin/env bash
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
owner=$(git config --local --get xmgo.publisher)
email=$(git config --local --get xmgo.publisherEmail)
auth_dir=$(git config --local --get xmgo.githubConfigDir)
repository="https://github.com/$owner/XMGO.git"
[[ "$email" == *+"$owner"@users.noreply.github.com || "$email" == "$owner"@users.noreply.github.com ]]
[[ "$auth_dir" == /* && -s "$auth_dir/hosts.yml" ]]
[[ "$auth_dir/" != "$(pwd -P)/"* ]]
[[ ${1:-origin} == origin && ${2:-"$repository"} == "$repository" ]]
[[ "$(git remote get-url origin)" == "$repository" && "$(git remote get-url --push origin)" == "$repository" ]]
[[ "$(git config --local --get user.name)" == "$owner" && "$(git config --local --get user.email)" == "$email" ]]
[[ "$(git config --local --get --bool commit.gpgsign)" == false ]]
gh_bin=${XMGO_GH_BIN:-gh}
actual_identity=$(
  env -u GH_TOKEN -u GITHUB_TOKEN -u GH_ENTERPRISE_TOKEN -u GITHUB_ENTERPRISE_TOKEN \
    GH_CONFIG_DIR="$auth_dir" "$gh_bin" api --hostname github.com user --jq .login 2>/dev/null
)
[[ "$actual_identity" == "$owner" ]]
printf '%s\n' 'PASS publisher, effective origin, and isolated GitHub identity'
