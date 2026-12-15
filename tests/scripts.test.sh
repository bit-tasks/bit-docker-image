#!/bin/bash
# Behaviour tests for scripts/*: runs them against stub bit/git/curl commands
# that record their arguments. Needs bash and jq.
# Usage: bash tests/scripts.test.sh <repo-root>
REPO="$1"
T=$(mktemp -d)
mkdir -p "$T/bin" "$T/s"
for f in "$REPO"/scripts/*; do tr -d '\r' < "$f" > "$T/s/$(basename "$f")"; chmod +x "$T/s/$(basename "$f")"; done

# --- stubs: record every call (one arg per line, calls separated by ---) ---
cat > "$T/bin/bit" <<'EOF'
#!/bin/bash
{ printf '%s\n' "$@"; echo ---; } >> "$LOG/bit"
[[ -n "$BIT_FAIL_ON" && "$1" == "$BIT_FAIL_ON" ]] && exit 3
[[ "$1 $2" == "status --json" || "$1 $3" == "status --json" ]] && echo '{"newComponents":[1],"modifiedComponents":[]}'
exit 0
EOF
cat > "$T/bin/git" <<'EOF'
#!/bin/bash
{ printf '%s\n' "$@"; echo ---; } >> "$LOG/git"
case "$1" in
  status) [[ -n "$GIT_DIRTY" ]] && echo " M .bitmap" ;;
  diff) [[ -n "$GIT_STAGED" ]] && exit 1 ;;
  rev-parse) echo abc123 ;;
  log) echo "${GIT_LOG_MSG:-chore}" ;;
esac
exit 0
EOF
cat > "$T/bin/curl" <<'EOF'
#!/bin/bash
{ printf '%s\n' "$@"; echo ---; } >> "$LOG/curl"
url="${@: -1}"
case "$url" in
  *"/commits/"*"/pulls") echo "$CURL_PULLS" ;;
  *"/pulls?state=open"*) echo "${CURL_OPEN_PR:-[]}" ;;
  *"/pulls") echo '{"html_url":"https://github.com/o/r/pull/9"}' ;;
  *) echo '{}' ;;
esac
EOF
chmod +x "$T/bin/"*
export PATH="$T/bin:$T/s:$PATH"

pass=0; fail=0
check() { if eval "$2"; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }
fresh() { export LOG=$(mktemp -d); }
calls() { tr '\n' '|' < "$LOG/$1" 2>/dev/null; }
base_env() { env -i PATH="$PATH" LOG="$LOG" HOME="$T" BIT_CONFIG_USER_TOKEN=utok ORG=org SCOPE=scope "$@"; }

created_ws_env=""
[[ -e /tmp/ws.env ]] || { : > /tmp/ws.env; created_ws_env=1; }

echo '{"pull_request":{"number":42}}' > "$T/event.json"

# 1. github lane-cleanup reads the PR number from the event payload
fresh; base_env GITHUB_EVENT_PATH="$T/event.json" bash "$T/s/github.bit.lane-cleanup" >/dev/null 2>&1; rc=$?
check "github lane-cleanup exits 0 on a PR event" '[[ $rc -eq 0 ]]'
check "github lane-cleanup removes lane pr-42" '[[ "$(calls bit)" == *"lane|remove|org.scope/pr-42|"* ]]'

fresh; out=$(base_env bash "$T/s/github.bit.lane-cleanup" 2>&1); rc=$?
check "github lane-cleanup fails clearly without a PR event" '[[ $rc -eq 1 && "$out" == *"triggered by a GitHub pull request"* && "$out" != *"bad substitution"* ]]'

# 2. --archive uses BIT_CONFIG_USER_TOKEN, or BIT_TOKEN when set
fresh; base_env GITHUB_EVENT_PATH="$T/event.json" bash "$T/s/github.bit.lane-cleanup" --archive >/dev/null 2>&1
check "archive falls back to BIT_CONFIG_USER_TOKEN" '[[ "$(calls curl)" == *"Authorization: Bearer utok|"* && "$(calls curl)" == *"org.scope/pr-42"* ]]'
fresh; base_env BIT_TOKEN=legacy GITHUB_EVENT_PATH="$T/event.json" bash "$T/s/github.bit.lane-cleanup" --archive >/dev/null 2>&1
check "archive still honours BIT_TOKEN" '[[ "$(calls curl)" == *"Authorization: Bearer legacy|"* ]]'
fresh; base_env BITBUCKET_PR_ID=7 ARCHIVE=true bash "$T/s/bitbucket.bit.lane-cleanup" >/dev/null 2>&1
check "bitbucket archive uses BIT_CONFIG_USER_TOKEN" '[[ "$(calls curl)" == *"Authorization: Bearer utok|"* ]]'

# 3. github tag-export: exact label match, message without quotes, exit codes
fresh; base_env GITHUB_TOKEN=g GITHUB_REPOSITORY=o/r CURL_PULLS='[{"title":"t","labels":[{"name":"release"},{"name":"minor"}]}]' bash "$T/s/github.bit.tag-export" --persist >/dev/null 2>&1; rc=$?
check "tag-export ignores substring label 'release', picks 'minor'" '[[ "$(calls bit)" == "tag|-m|CI|--build|--minor|--persist|---|export|---|" ]]'
check "tag-export exits 0" '[[ $rc -eq 0 ]]'

fresh; base_env GITHUB_TOKEN=g GITHUB_REPOSITORY=o/r CURL_PULLS='[]' BIT_FAIL_ON=tag bash "$T/s/github.bit.tag-export" >/dev/null 2>&1; rc=$?
check "tag-export fails and skips export when bit tag fails" '[[ $rc -eq 1 && "$(calls bit)" != *"export"* ]]'

fresh; base_env GITHUB_TOKEN=g GITHUB_REPOSITORY=o/r CURL_PULLS='[]' GIT_LOG_MSG="fix [patch]" bash "$T/s/github.bit.tag-export" >/dev/null 2>&1
check "tag-export still reads [patch] from the commit message" '[[ "$(calls bit)" == "tag|-m|CI|--build|--patch|---|export|---|" ]]'

fresh; base_env BITBUCKET_ACCESS_TOKEN=b bash "$T/s/bitbucket.bit.tag-export" >/dev/null 2>&1
check "bitbucket tag-export passes -m CI unquoted" '[[ "$(calls bit)" == "tag|-m|CI|--build|---|export|---|" ]]'

# 4. lane-branch uses [skip ci]
fresh; base_env GIT_USER_NAME=n GIT_USER_EMAIL=e bash "$T/s/github.bit.lane-branch" --lane-name my-lane >/dev/null 2>&1
check "lane-branch commit message has [skip ci]" '[[ "$(calls git)" == *"(automated) [skip ci]|"* ]]'
fresh; base_env GIT_USER_NAME=n GIT_USER_EMAIL=e BIT_FAIL_ON=lane bash "$T/s/github.bit.lane-branch" --lane-name my-lane >/dev/null 2>&1; rc=$?
check "lane-branch stops before pushing when bit lane import fails" '[[ $rc -eq 1 && "$(calls git)" != *"push"* ]]'

# 5. branch-lane fails when snap fails
fresh; base_env GITHUB_REPOSITORY=o/r GITHUB_REF=refs/heads/feat BIT_FAIL_ON=snap bash "$T/s/github.bit.branch-lane" >/dev/null 2>&1; rc=$?
check "branch-lane fails and skips export when snap fails" '[[ $rc -eq 1 && "$(calls bit)" != *"export"* ]]'

# 6. commit-bitmap with nothing staged
fresh; out=$(base_env GIT_USER_NAME=n GIT_USER_EMAIL=e GITHUB_REF=refs/heads/main bash "$T/s/github.bit.commit-bitmap" 2>&1); rc=$?
check "commit-bitmap exits 0 when nothing changed" '[[ $rc -eq 0 && "$out" == *"nothing to commit"* && "$(calls git)" != *"commit|-m"* ]]'
fresh; base_env GIT_USER_NAME=n GIT_USER_EMAIL=e GITHUB_REF=refs/heads/main GIT_STAGED=1 bash "$T/s/github.bit.commit-bitmap" --skip-ci >/dev/null 2>&1; rc=$?
check "commit-bitmap still commits and pushes changes" '[[ $rc -eq 0 && "$(calls git)" == *"[skip ci]|"* && "$(calls git)" == *"push|origin|HEAD:main|"* ]]'

# 7. dependency-update: Bitbucket contains(), no empty pattern args, existing PR reuse
fresh; out=$(base_env GIT_USER_NAME=n GIT_USER_EMAIL=e BIT_ALLOW=envs bash "$T/s/bitbucket.bit.dependency-update" 2>&1)
check "bitbucket dependency-update runs (contains is defined)" '[[ "$out" != *"contains: command not found"* && "$(calls bit)" == "envs|update|---|" ]]'

fresh; base_env GITHUB_TOKEN=g GIT_USER_NAME=n GIT_USER_EMAIL=e bash "$T/s/github.bit.dependency-update" --allow all --version-update-policy semver --package-patterns "@teambit/*" >/dev/null 2>&1
check "github dependency-update passes only given patterns" '[[ "$(calls bit)" == "checkout|head|--all|---|envs|update|---|update|-y|--semver|@teambit/*|---|" ]]'

fresh; out=$(base_env GITHUB_TOKEN=g GITHUB_ACTOR=a GITHUB_REPOSITORY=o/r GIT_USER_NAME=n GIT_USER_EMAIL=e GIT_DIRTY=1 CURL_OPEN_PR='[{"html_url":"https://github.com/o/r/pull/5"}]' bash "$T/s/github.bit.dependency-update" --allow envs 2>&1); rc=$?
check "github dependency-update reuses an open PR (exit 0)" '[[ $rc -eq 0 && "$out" == *"already open"*"pull/5"* && "$(calls curl)" == *"head=o:bit-dependency-update&base=main"* ]]'

fresh; out=$(base_env GITHUB_TOKEN=g GITHUB_ACTOR=a GITHUB_REPOSITORY=o/r GIT_USER_NAME=n GIT_USER_EMAIL=e GIT_DIRTY=1 bash "$T/s/github.bit.dependency-update" --allow envs 2>&1); rc=$?
check "github dependency-update creates a PR with a valid JSON body" '[[ $rc -eq 0 && "$out" == *"created successfully"*"pull/9"* && "$(calls curl)" == *"\"head\": \"bit-dependency-update\""* ]]'

[[ -n "$created_ws_env" ]] && rm -f /tmp/ws.env
rm -rf "$T"
echo "passed=$pass failed=$fail"
[[ $fail -eq 0 ]]
