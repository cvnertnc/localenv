#!/usr/bin/env bash
# Runs without Docker, network access, real model files or the user's LocalEnv.
set -Eeuo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
sandbox=$(mktemp -d)
trap 'rm -rf -- "$sandbox"' EXIT
export HOME="$sandbox/home"
mkdir -p "$HOME"
# Source function definitions without running the installer or replacing our trap.
source <(sed '/^trap .*Installation stopped/,$d' "$repo/install.sh")
ROOT="$HOME/.localenv"

default_plan=$(bash "$repo/install.sh" --plan)
[[ "$default_plan" == *'Modules: llama.cpp hermes searxng firecrawl comfyui'* ]]
[[ "$default_plan" != *'Translator: optional'* ]]
full_plan=$(bash "$repo/install.sh" --with-translator --plan)
[[ "$full_plan" == *'Modules: llama.cpp hermes searxng firecrawl comfyui translator'* ]]
only_plan=$(bash "$repo/install.sh" --translator-only --plan)
[[ "$only_plan" == *'Modules: translator'* ]]
[[ ! -e "$ROOT" ]]
if bash "$repo/install.sh" --translator-only --smoke-test --plan >/dev/null 2>&1; then
    echo "Unexpected full smoke test acceptance" >&2
    exit 1
fi

mkdir -p "$ROOT/llama.cpp/models/$TRANSLATION_MODEL"
printf 'fake test key\n' > "$ROOT/llama.cpp/api-key"
printf '[Qwen3.5-9B-Q5_K_M]\nmodel = /models/test.gguf\n' > "$ROOT/llama.cpp/presets.ini"
cp "$ROOT/llama.cpp/presets.ini" "$sandbox/original.ini"
model="$ROOT/llama.cpp/models/$TRANSLATION_MODEL/$TRANSLATION_MODEL.gguf"
printf 'small model fixture\n' > "$model"
TRANSLATION_MODEL_SHA=$(sha256sum "$model" | awk '{print $1}')

# Do not allow a download or other real Docker interaction during this test.
ensure_image() { printf 'image %s\n' "$1" >> "$sandbox/calls"; }
curl() { echo "Unexpected network request" >&2; return 1; }
setup_translator
cmp "$sandbox/original.ini" "$ROOT/llama.cpp"/presets.ini.before-translator.*
[[ $(grep -Fc "[$TRANSLATION_PRESET]" "$ROOT/llama.cpp/presets.ini") == 1 ]]
[[ -d "$ROOT/translator/books/input/.profiles" ]]
[[ -d "$ROOT/translator/books/output" ]]
grep -Fq '127.0.0.1:17860:7860' "$ROOT/translator/compose.yaml"
grep -Fq 'api-key:/run/secrets/llama-api-key:ro' "$ROOT/translator/compose.yaml"
grep -Fq '$$(cat /run/secrets/llama-api-key)' "$ROOT/translator/compose.yaml"
! grep -Fq 'fake test key' "$ROOT/translator/compose.yaml"

cp "$ROOT/llama.cpp/presets.ini" "$sandbox/installed.ini"
cp "$ROOT/translator/compose.yaml" "$sandbox/compose.yaml"
printf 'local book data\n' > "$ROOT/translator/books/input/book.pdf"
setup_translator
cmp "$sandbox/installed.ini" "$ROOT/llama.cpp/presets.ini"
cmp "$sandbox/compose.yaml" "$ROOT/translator/compose.yaml"
[[ $(cat "$ROOT/translator/books/input/book.pdf") == 'local book data' ]]
[[ $(wc -l < "$sandbox/calls") == 1 ]]
[[ $(find "$ROOT/llama.cpp" -name 'presets.ini.before-translator.*' | wc -l) == 1 ]]

# A different local checkpoint must never be replaced.
printf 'different model fixture\n' > "$model"
cp "$model" "$sandbox/other-model"
if (setup_translator) >/dev/null 2>&1; then
    echo "Different checkpoint was accepted" >&2
    exit 1
fi
cmp "$sandbox/other-model" "$model"
cmp "$sandbox/installed.ini" "$ROOT/llama.cpp/presets.ini"
cmp "$sandbox/compose.yaml" "$ROOT/translator/compose.yaml"

# If llama.cpp does not expose the preset, don't start or restart services.
compose() { printf '%s\n' "$*" >> "$sandbox/service-calls"; }
auth_curl() { printf '{"data": []}'; }
if (start_translator) >/dev/null 2>&1; then
    echo "Missing runtime model was accepted" >&2
    exit 1
fi
[[ $(cat "$sandbox/service-calls") == 'translator config --quiet' ]]

# On success, only the Translator is started, with no recreation.
auth_curl() { printf '{"data":[{"id":"Hy-MT3-7B-Q5_K_M-Translate"}]}'; }
wait_http() { [[ "$1" == 'http://127.0.0.1:17860/' ]]; }
start_translator
grep -Fxq 'translator up -d --no-build --no-recreate' "$sandbox/service-calls"
! grep -Eq 'restart|llama\.cpp up' "$sandbox/service-calls"
printf 'Translator installer tests: PASS\n'
