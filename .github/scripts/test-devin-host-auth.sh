#!/usr/bin/env bash
set -euo pipefail

if [[ "${1:-}" != --inside ]]; then
    repository=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
    task_fixture=$(mktemp -d)
    trap 'rm -rf "$task_fixture"' EXIT
    python3 - "$repository" "$task_fixture" <<'PYTHON'
import pathlib, sys, yaml
repository, output = map(pathlib.Path, sys.argv[1:])
for name, filename in [("devin", "devin-dev.yaml"), ("devin-mixin", "devin-mixin.yaml")]:
    document = yaml.safe_load((repository / "image" / name / "debian-13" / filename).read_text())
    wrapper = next(item["content"] for item in document["paths"] if item.get("path") == "/home/agent/.local/bin/devin")
    (output / (name + ".sh")).write_text(wrapper)
PYTHON
    docker run --rm --network none \
        --mount "type=bind,source=$task_fixture,target=/fixtures,readonly" \
        --mount "type=bind,source=$repository/.github/scripts/test-devin-host-auth.sh,target=/check.sh,readonly" \
        bash:5 bash /check.sh --inside /fixtures/devin.sh /fixtures/devin-mixin.sh
    exit
fi
shift
[[ -f /.dockerenv ]] || { echo "The inner test must run in its disposable container." >&2; exit 1; }
(( BASH_VERSINFO[0] >= 4 ))
task_fixture=$(mktemp -d)
trap 'rm -rf "$task_fixture"' EXIT
trap 'echo "FAIL ${wrapper:-setup} state=${state:-setup} line=${LINENO}" >&2' ERR
mkdir -p "$task_fixture/bin" "$HOME/.local/share/devin"
export DEVIN_TEST_CALLS="$task_fixture/calls" DEVIN_TEST_STATUS=valid
credentials_file="$HOME/.local/share/devin/credentials.toml"
cat > "$task_fixture/bin/devin-cli" <<'CLI'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$DEVIN_TEST_CALLS"
case "$*" in
    'auth status')
        case "$DEVIN_TEST_STATUS" in
            revoked) echo 'Not logged in'; exit 1 ;;
            unavailable) echo 'Failed to fetch authentication'; exit 0 ;;
            *) echo 'Logged in'; exit 0 ;;
        esac ;;
    'auth logout') rm -f "$HOME/.local/share/devin/credentials.toml" ;;
    'auth login --force-manual-token-flow')
        echo 'CODE PROMPT'
        mkdir -p "$HOME/.local/share/devin"
        printf 'windsurf_api_key = "synthetic-local-credential"\n' > "$HOME/.local/share/devin/credentials.toml" ;;
    *) echo 'AGENT STARTED' ;;
esac
CLI
chmod +x "$task_fixture/bin/devin-cli"
export PATH="$task_fixture/bin:$PATH"
for wrapper in "$@"; do
    export SBX_CRED_DEVIN_MODE=apikey
    for state in absent empty valid-double valid-single revoked unavailable real; do
        rm -f "$credentials_file"
        : > "$DEVIN_TEST_CALLS"
        export DEVIN_TEST_STATUS=valid
        case "$state" in
            empty) printf 'windsurf_api_key = ""\n' > "$credentials_file" ;;
            valid-double|revoked|unavailable)
                printf 'windsurf_api_key = "devin-proxy-managed"\n' > "$credentials_file"
                [[ "$state" == valid-double ]] || export DEVIN_TEST_STATUS="$state" ;;
            valid-single) printf "windsurf_api_key = 'devin-proxy-managed'\n" > "$credentials_file" ;;
            real) printf 'windsurf_api_key = "synthetic-existing-key"\n' > "$credentials_file" ;;
        esac
        rc=0
        output=$(bash "$wrapper" 2>&1) || rc=$?
        if [[ "$state" == valid-* ]]; then
            [[ "$rc" == 0 && "$output" == *'AGENT STARTED'* ]]
        else
            [[ "$rc" != 0 && "$output" == *'managed by sbx on the host'* ]]
            [[ "$output" != *'CODE PROMPT'* && "$output" != *'AGENT STARTED'* && "$output" != *'synthetic-existing-key'* ]]
        fi
        if grep -Eq '^auth (login|logout)' "$DEVIN_TEST_CALLS"; then
            echo "Host-managed credentials started guest login/logout." >&2
            exit 1
        fi
    done
    printf 'windsurf_api_key = "devin-proxy-managed"\n' > "$credentials_file"
    export DEVIN_TEST_STATUS=valid
    for invocation in 'auth login' 'auth --verbose login' '-- auth login' '--auth-login' '--auth-login=true' '--force-manual-token-flow'; do
        : > "$DEVIN_TEST_CALLS"
        read -r -a invocation_args <<< "$invocation"
        rc=0
        output=$(bash "$wrapper" "${invocation_args[@]}" 2>&1) || rc=$?
        [[ "$rc" != 0 && "$output" == *'managed by sbx on the host'* && ! -s "$DEVIN_TEST_CALLS" ]]
    done
    for mode in none oauth unset; do
        export SBX_CRED_DEVIN_MODE="$mode"
        [[ "$mode" != unset ]] || unset SBX_CRED_DEVIN_MODE
        rm -f "$credentials_file"
        : > "$DEVIN_TEST_CALLS"
        output=$(bash "$wrapper" 2>&1)
        [[ "$output" == *'CODE PROMPT'* && "$output" == *'AGENT STARTED'* ]]
        grep -Fxq 'auth login --force-manual-token-flow' "$DEVIN_TEST_CALLS"
    done
    printf 'PASS %s\n' "$wrapper"
done
