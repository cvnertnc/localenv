#!/usr/bin/env bash
# LocalEnv — modular, CUDA-enabled, local AI environment.
# Windows Docker Desktop / WSL2 integration and a working NVIDIA driver are prerequisites.
set -Eeuo pipefail
umask 077

ROOT="${HOME}/.localenv"
MODE=stable
PLAN=0
SMOKE=0
SVG=1
SVG_ACTIVE=0
TRANSLATOR=0
TRANSLATOR_ONLY=0
MODULES=(llama.cpp hermes searxng firecrawl comfyui)
MODEL=Qwen3.5-9B-Q5_K_M

CUDA_TEST='nvidia/cuda:13.0.2-base-ubuntu24.04@sha256:2ab6381d970b211fb93853796dc6707eb8a72575a375c422b17cf4d8b2641701'
LLAMA_TEST='ghcr.io/ggml-org/llama.cpp:full-cuda13@sha256:4ac80249d53256b59c722d72ffb345744cd0f517acf509b257bebb2051eabca4'
HERMES_TEST='nousresearch/hermes-agent:latest@sha256:23c880e74ba785f7a6a39455a712bf2a1d4c798d63aa29034919a1464383c68f'
SEARX_TEST='searxng/searxng@sha256:fac7b5e8227f41df60aaaa8126b049d69d0a4aa965dfef7dda92785ca497e460'
FIRE_API_TEST='ghcr.io/firecrawl/firecrawl@sha256:ce7a298ec079956a71efc425cc9936428558a4b04c3f6c5a65776d7ca7b80f20'
FIRE_BROWSER_TEST='ghcr.io/firecrawl/playwright-service@sha256:937fd57c1f093a2117d40ce0493bee4c9743ecc37f79564653b67425750903d6'
FIRE_DB_TEST='ghcr.io/firecrawl/nuq-postgres@sha256:c2e33ff3b8d462800132cb4d9d00ea0069fb046784a85b471293931386b35fc5'
REDIS_TEST='redis@sha256:7c001f908c1ff6b7cb87fabf75dce17abea4de0f4a4a1e26d94a43a7c2a4ddb2'
RABBIT_TEST='rabbitmq@sha256:e582c0bc7766f3342496d8485efb5a1df782b5ce3886ad017e2eaae442311f69'
COMFY_TEST='ghcr.io/thelastblt/comfyui-docker:2.3.0@sha256:ae9bc9b1bc1f9f50f474860ccee3098eb8e9139606f8e8dfce3a62b8f20bc854'
SVG_NODE_REV=13ba5e52b2fc2dff2ac1ff94b66ae64bc04c4f7f
SVG_MODEL_REV=7b6f662db9b2826f0ce59cd743895c3e79191628
SVG_MODEL=unlimited-svg-hybrid-w4a8.safetensors
SVG_SHA=d6aeacf48a624e4fa4c76b9a93e72356cfd419e6966bb12c4e9d1a4d28df95a9
TRANSLATOR_TEST='awwaawwa/pdfmathtranslate-next@sha256:d7ff3755f8ae93a7d42a655ce228722990dbdddd5eaff7ea86ee8a3fb80bf453'
TRANSLATION_MODEL=Hy-MT3-7B-Q5_K_M
TRANSLATION_PRESET=Hy-MT3-7B-Q5_K_M-Translate
TRANSLATION_MODEL_REV=582cf419e80eff08b50cc0971a43bf3acf75cd79
TRANSLATION_MODEL_SHA=1058956417c3e61a290b555077d6dd8048b33a66e489df465e778718c2e3dd52

log() { printf '[LocalEnv] %s\n' "$*" >&2; }
warn() { printf '[LocalEnv] WARNING: %s\n' "$*" >&2; }
die() { printf '[LocalEnv] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'HELP'
Usage: bash install.sh [--tested | --stable] [--no-svg] [--with-translator | --translator-only] [--plan] [--smoke-test]

  --stable       Default on a new module: latest published stable release
                 when a matching Docker tag is available; otherwise the
                 known working digest. An existing module is not upgraded.
  --tested       Use the tested image digests on new modules.
  --plan         Explain the installation without writing or downloading.
  --no-svg       Skip Unlimited-SVG on fresh installations; never removes it.
  --with-translator  Also install the optional local PDF Translator and Hy-MT3.
  --translator-only  Add/verify Translator on an existing LocalEnv llama.cpp;
                     do not install or restart the other modules.
  --smoke-test   Run LLM inference, PNG generation and SVG conversion (if enabled).
  --help         Show this message.

Installation root: ~/.localenv
Requires Linux x86_64, Docker Compose v2.30+ (or newer), CUDA passthrough,
curl, jq, openssl, sha256sum, python3, git (unless --no-svg),
and standard Linux utilities.
No automatic sudo, OS installation, data deletion, or upstream patches.
HELP
}

parse_args() {
    while (( $# )); do
        case "$1" in
            --stable) MODE=stable ;;
            --tested) MODE=tested ;;
            --plan) PLAN=1 ;;
            --smoke-test) SMOKE=1 ;;
            --no-svg) SVG=0 ;;
            --with-translator) TRANSLATOR=1 ;;
            --translator-only) TRANSLATOR=1; TRANSLATOR_ONLY=1 ;;
            --help|-h) usage; exit 0 ;;
            *) die "Unknown option: $1 (see --help)" ;;
        esac
        shift
    done
    if (( TRANSLATOR_ONLY && SMOKE )); then
        die "--translator-only does not run the full environment smoke test."
    fi
    if (( TRANSLATOR_ONLY )); then
        MODULES=(translator)
    elif (( TRANSLATOR )); then
        MODULES+=(translator)
    fi
}

compose() {
    local module=$1
    shift
    (cd "$ROOT/$module" && docker compose "$@")
}

configured() {
    [[ -f "$ROOT/$1/compose.yaml" || -f "$ROOT/$1/docker-compose.yaml" ]]
}

write_once() {
    local target=$1 tmp
    if [[ -e "$target" || -L "$target" ]]; then
        cat >/dev/null
        log "Preserved $target"
        return 0
    fi
    mkdir -p "$(dirname "$target")"
    tmp=$(mktemp "$(dirname "$target")/.localenv-write.XXXXXX")
    if ! cat > "$tmp"; then rm -f -- "$tmp"; die "Cannot write $target"; fi
    mv -n -- "$tmp" "$target"
    [[ ! -e "$tmp" ]] || rm -f -- "$tmp"
    log "Created $target"
}

secret_file() {
    local file=$1
    if [[ ! -e "$file" ]]; then
        openssl rand -hex 32 | write_once "$file"
    fi
    [[ -f "$file" && -r "$file" && -s "$file" ]] || die "Missing/unreadable secret: $file"
}

# Never print secrets. The generated tokens use only lowercase hexadecimal.
read_hex_secret() {
    local value
    value=$(cat "$1")
    [[ "$value" =~ ^[[:xdigit:]]{64}$ ]] || die "Expected a 64-character hex secret in $1 for a new configuration. Existing credentials are not changed."
    printf '%s' "$value"
}

download_verified() {
    local url=$1 file=$2 sha=$3 part
    part="${file}.part"
    mkdir -p "$(dirname "$file")"
    if [[ -e "$file" ]]; then
        printf '%s  %s\n' "$sha" "$file" | sha256sum -c - ||
            die "Existing model failed verification; it was NOT overwritten: $file"
        return
    fi
    [[ -w "$(dirname "$file")" ]] || die "No write permission: $(dirname "$file"). Fix its ownership before retrying."
    if [[ -f "$part" ]] && printf '%s  %s\n' "$sha" "$part" | sha256sum -c - >/dev/null 2>&1; then
        mv -n -- "$part" "$file"
        return
    fi
    log "Downloading $(basename "$file")"
    curl --fail --location --retry 3 --connect-timeout 30 --continue-at - --output "$part" "$url" ||
        die "Download interrupted. Re-run to resume: $part. If the server refuses resume, remove only that .part file."
    printf '%s  %s\n' "$sha" "$part" | sha256sum -c - ||
        die "SHA256 mismatch. Kept $part for inspection; delete that partial file before retrying."
    mv -n -- "$part" "$file"
}

get_release() {
    curl -fsSL --connect-timeout 15 --max-time 45 \
        -H 'Accept: application/vnd.github+json' \
        "https://api.github.com/repos/$1/releases/latest" |
        jq -er 'select(.draft == false and .prerelease == false) | .tag_name'
}

valid_release() {
    [[ "$1" =~ ^v?[0-9]+(\.[0-9]+){1,3}$ ]]
}

has_tag() {
    docker manifest inspect "$1" >/dev/null 2>&1
}

ensure_image() {
    docker image inspect "$1" >/dev/null 2>&1 || docker pull "$1" >&2
}

# Resolve a confirmed release tag to the exact downloaded digest.
pin_tag() {
    local ref=$1 digest
    docker pull "$ref" >&2 || return 1
    digest=$(docker image inspect "$ref" --format '{{index .RepoDigests 0}}') || return 1
    [[ "$digest" =~ @sha256:[0-9a-f]{64}$ ]] || return 1
    printf '%s@%s\n' "$ref" "${digest##*@}"
}

select_image() {
    local fallback=$1 candidate pinned
    shift
    if [[ "$MODE" == stable ]]; then
        for candidate in "$@"; do
            if has_tag "$candidate"; then
                if pinned=$(pin_tag "$candidate"); then
                    log "Selected release image: $pinned"
                    printf '%s\n' "$pinned"
                    return
                fi
                warn "Could not pull/resolve $candidate."
            fi
        done
        warn "No usable release-specific image; using tested digest: $fallback"
    fi
    ensure_image "$fallback" || die "Could not pull tested image: $fallback"
    printf '%s\n' "$fallback"
}

choose_llama() {
    local tag nightly=''
    local -a candidates=()
    if [[ "$MODE" == stable ]] && tag=$(get_release ggml-org/llama.cpp) && valid_release "$tag"; then
        candidates+=("ghcr.io/ggml-org/llama.cpp:full-cuda13-$tag")
        nightly=$(curl -fsSL --connect-timeout 15 --max-time 30 \
            "https://github.com/ggml-org/llama.cpp/releases/download/$tag/nightly-tag.txt" 2>/dev/null || true)
        if [[ "$nightly" =~ ^b[0-9]+$ ]]; then
            candidates+=("ghcr.io/ggml-org/llama.cpp:full-cuda13-$nightly")
        fi
    fi
    select_image "$LLAMA_TEST" "${candidates[@]}"
}

choose_hermes() {
    local tag
    local -a candidates=()
    if [[ "$MODE" == stable ]] && tag=$(get_release NousResearch/hermes-agent) && valid_release "$tag"; then
        candidates+=("nousresearch/hermes-agent:$tag" "nousresearch/hermes-agent:${tag#v}")
    fi
    select_image "$HERMES_TEST" "${candidates[@]}"
}

choose_comfy() {
    local tag
    local -a candidates=()
    if [[ "$MODE" == stable ]] && tag=$(get_release thelastblt/comfyui-docker) && valid_release "$tag"; then
        candidates+=("ghcr.io/thelastblt/comfyui-docker:${tag#v}" "ghcr.io/thelastblt/comfyui-docker:$tag")
    fi
    select_image "$COMFY_TEST" "${candidates[@]}"
}

choose_firecrawl() {
    local tag version api browser db a b c
    FIRE_API=$FIRE_API_TEST
    FIRE_BROWSER=$FIRE_BROWSER_TEST
    FIRE_DB=$FIRE_DB_TEST
    if [[ "$MODE" == stable ]] && tag=$(get_release firecrawl/firecrawl) && valid_release "$tag"; then
        # All three Firecrawl images must share the same release. Never mix versions.
        for version in "$tag" "${tag#v}"; do
            api="ghcr.io/firecrawl/firecrawl:$version"
            browser="ghcr.io/firecrawl/playwright-service:$version"
            db="ghcr.io/firecrawl/nuq-postgres:$version"
            if has_tag "$api" && has_tag "$browser" && has_tag "$db"; then
                if a=$(pin_tag "$api") && b=$(pin_tag "$browser") && c=$(pin_tag "$db"); then
                    FIRE_API=$a FIRE_BROWSER=$b FIRE_DB=$c
                    log "Selected matching Firecrawl stable release: $version"
                    break
                fi
            fi
        done
    fi
    if [[ "$MODE" == stable && "$FIRE_API" == "$FIRE_API_TEST" ]]; then
        warn "Matching Firecrawl release images not available; keeping the entire tested bundle."
    fi
    for api in "$FIRE_API" "$FIRE_BROWSER" "$FIRE_DB" "$REDIS_TEST" "$RABBIT_TEST"; do
        ensure_image "$api"
    done
}

preflight() {
    local cmd avail
    [[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]] ||
        die "This recipe targets Linux x86_64 / WSL2."
    (( EUID != 0 )) || die "Run as your normal user, not root/sudo."
    for cmd in docker curl jq openssl sha256sum python3 flock df uname id mktemp; do
        command -v "$cmd" >/dev/null || die "Required command not found: $cmd"
    done
    if (( SVG )); then
        command -v git >/dev/null || die "Git is required for Unlimited-SVG (or use --no-svg)."
    fi
    docker info >/dev/null 2>&1 || die "Docker daemon is not accessible. Start Docker Desktop and enable WSL integration."
    docker compose version >/dev/null || die "Docker Compose plugin is required."
    mkdir -p "$ROOT"
    exec 9>"$ROOT/.install.lock"
    flock -n 9 || die "Another LocalEnv installation is running."
    avail=$(df -Pk "$ROOT" | awk 'NR==2 {print $4}')
    [[ "$avail" =~ ^[0-9]+$ ]] || die "Cannot determine free disk space."
    if ! configured llama.cpp && ! configured comfyui && (( avail < 30*1024*1024 )); then
        die "Less than 30 GiB free in the Linux filesystem. Allow additional space for Docker's image store."
    fi
    log "Check Windows/Docker disk separately; WSL's virtual free space can overstate physical space."
    ensure_image "$CUDA_TEST"
    docker run --rm --gpus all "$CUDA_TEST" nvidia-smi >/dev/null ||
        die "CUDA passthrough failed. Fix Windows NVIDIA driver / Docker GPU integration."
    log "CUDA passthrough verified."
    if ! docker network inspect localenv >/dev/null 2>&1; then
        docker network create --driver bridge localenv >/dev/null
    fi
    [[ "$(docker network inspect localenv --format '{{.Driver}}')" == bridge ]] ||
        die "Existing localenv network is not a bridge network."
}

setup_llama() {
    local d="$ROOT/llama.cpp" img
    mkdir -p "$d/models/$MODEL"
    if configured llama.cpp && [[ ! -s "$d/api-key" ]]; then
        die "Existing llama.cpp config has no API key file; restore it rather than rotate credentials."
    fi
    secret_file "$d/api-key"
    write_once "$d/presets.ini" <<'EOF'
[Qwen3.5-9B-Q5_K_M]
model = /models/Qwen3.5-9B-Q5_K_M/Qwen3.5-9B-Q5_K_M.gguf
mmproj = /models/Qwen3.5-9B-Q5_K_M/mmproj-BF16.gguf
ctx-size = 65536
parallel = 1
batch-size = 2048
ubatch-size = 512
flash-attn = on
cache-type-k = q8_0
cache-type-v = q8_0
fit = on
fit-target = 1024
gpu-layers = auto
jinja = on
EOF
    if ! configured llama.cpp; then
        img=$(choose_llama)
        write_once "$d/compose.yaml" <<EOF
name: llama-cpp
services:
  llama-cpp:
    image: $img
    restart: unless-stopped
    init: true
    gpus: all
    entrypoint: ["/app/llama-server"]
    command:
      - --host
      - 0.0.0.0
      - --port
      - "18434"
      - --models-dir
      - /models
      - --models-preset
      - /config/presets.ini
      - --models-max
      - "1"
      - --models-autoload
      - --api-key-file
      - /config/api-key
    ports:
      - "127.0.0.1:18434:18434"
    volumes:
      - ./models:/models:ro
      - ./presets.ini:/config/presets.ini:ro
      - ./api-key:/config/api-key:ro
    networks: [localenv]
networks:
  localenv:
    external: true
EOF
    fi
    local hf='https://huggingface.co/unsloth/Qwen3.5-9B-GGUF/resolve/main'
    download_verified "$hf/$MODEL.gguf" "$d/models/$MODEL/$MODEL.gguf" \
        dc2a39aef291f91a9116ad214058da0d86eb648743a124bd8c333787c4b9c91c
    download_verified "$hf/mmproj-BF16.gguf" "$d/models/$MODEL/mmproj-BF16.gguf" \
        853698ce7aa6c7ba732478bad280240969ddf7b0fcbf93900046f63903a83383
}

# Optional module: the only modification to existing llama.cpp configuration
# is adding a missing, named preset, after saving the complete original.
ensure_translation_preset() {
    local file="$ROOT/llama.cpp/presets.ini" count tmp backup
    [[ -f "$file" && ! -L "$file" ]] || die "Expected a regular llama.cpp presets.ini; restore it first."
    count=$(awk -v preset="[$TRANSLATION_PRESET]" '
        { sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, "") }
        $0 == preset { n++ }
        END { print n+0 }
    ' "$file")
    [[ "$count" -le 1 ]] || die "Duplicate $TRANSLATION_PRESET sections in $file."
    if (( count == 1 )); then
        log "Preserved existing $TRANSLATION_PRESET preset."
        return
    fi
    backup=$(mktemp "$file.before-translator.XXXXXX")
    cp -p -- "$file" "$backup"
    tmp=$(mktemp "$file.translator.XXXXXX")
    if ! cp -p -- "$file" "$tmp"; then rm -f -- "$tmp"; die "Cannot copy $file"; fi
    if ! cat >> "$tmp" <<'EOF'

[Hy-MT3-7B-Q5_K_M-Translate]
model = /models/Hy-MT3-7B-Q5_K_M/Hy-MT3-7B-Q5_K_M.gguf
ctx-size = 8192
batch-size = 2048
ubatch-size = 512
flash-attn = on
cache-type-k = q8_0
cache-type-v = q8_0
fit = on
fit-target = 1024
n-gpu-layers = auto
jinja = 1
EOF
    then
        rm -f -- "$tmp"
        die "Cannot append translation preset; original retained."
    fi
    if ! cmp -s -- "$file" "$backup"; then
        rm -f -- "$tmp"
        die "presets.ini changed during the installation; original retained."
    fi
    mv -- "$tmp" "$file"
    log "Added $TRANSLATION_PRESET; original backed up to $backup"
}

preflight_translator_only() {
    local cmd
    [[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]] ||
        die "This recipe targets Linux x86_64 / WSL2."
    (( EUID != 0 )) || die "Run as your normal user, not root/sudo."
    for cmd in docker curl jq sha256sum flock mktemp cmp; do
        command -v "$cmd" >/dev/null || die "Required command not found: $cmd"
    done
    docker info >/dev/null 2>&1 || die "Docker daemon is not accessible."
    docker compose version >/dev/null 2>&1 || die "Docker Compose plugin is required."
    configured llama.cpp || die "Install LocalEnv llama.cpp before using --translator-only."
    [[ -s "$ROOT/llama.cpp/api-key" ]] || die "Existing llama.cpp API key file is missing."
    exec 9>"$ROOT/.install.lock"
    flock -n 9 || die "Another LocalEnv installation is running."
    [[ "$(docker network inspect localenv --format '{{.Driver}}')" == bridge ]] ||
        die "Existing localenv bridge network is required."
}

setup_translator() {
    local d="$ROOT/translator"
    local model_dir="$ROOT/llama.cpp/models/$TRANSLATION_MODEL"
    local url="https://huggingface.co/Xylolabs/Hy-MT3-7B-GGUF/resolve/$TRANSLATION_MODEL_REV/$TRANSLATION_MODEL.gguf"
    [[ -s "$ROOT/llama.cpp/api-key" ]] || die "Existing llama.cpp API key file is missing."
    mkdir -p "$model_dir" "$d/books/input/.profiles" "$d/books/output"
    # Existing checkpoints are verified, never overwritten or silently replaced.
    download_verified "$url" "$model_dir/$TRANSLATION_MODEL.gguf" "$TRANSLATION_MODEL_SHA"
    ensure_translation_preset
    if ! configured translator; then
        ensure_image "$TRANSLATOR_TEST" || die "Cannot pull tested Translator image."
        write_once "$d/compose.yaml" <<'EOF'
name: translator
services:
  translator:
    image: awwaawwa/pdfmathtranslate-next@sha256:d7ff3755f8ae93a7d42a655ce228722990dbdddd5eaff7ea86ee8a3fb80bf453
    restart: unless-stopped
    init: true
    entrypoint: ["/bin/sh", "-ec"]
    command:
      - |
        exec pdf2zh --gui --server-port 7860 \
          --openaicompatible --enabled-services OpenAICompatible \
          --openai-compatible-base-url http://llama-cpp:18434/v1 \
          --openai-compatible-model Hy-MT3-7B-Q5_K_M-Translate \
          --openai-compatible-api-key "$$(cat /run/secrets/llama-api-key)" \
          --openai-compatible-timeout 600 --lang-in en --lang-out tr \
          --qps 1 --pool-max-workers 1 --no-auto-extract-glossary \
          --disable-config-auto-save --disable-gui-sensitive-input \
          --output /books/output
    environment:
      GRADIO_SERVER_NAME: 0.0.0.0
    ports:
      - "127.0.0.1:17860:7860"
    volumes:
      - ./books:/books
      - translator-config:/root/.config/pdf2zh
      - translator-cache:/root/.cache
      - ../llama.cpp/api-key:/run/secrets/llama-api-key:ro
    networks: [localenv]
networks:
  localenv:
    external: true
volumes:
  translator-config:
  translator-cache:
EOF
    fi
    install_book_tools
}

# Generate the self-contained CLI and user-editable profiles without overwriting
# existing local files. Keep the curl | bash installation self-contained.
install_book_tools() {
    local d="$ROOT/translator" profile_dir="$ROOT/translator/books/.localenv/profiles"
    local wrapper="$ROOT/translator/translate-book" name recipe
    mkdir -p "$profile_dir" "$HOME/.local/bin"
    write_once "$profile_dir/general-en-tr.toml" <<'EOF'
prompt = """Translate accurately from English into natural Turkish. Preserve names, numbers, units, mathematical expressions, placeholders and formatting tags exactly. Do not summarize, explain, omit text or add commentary. Return only the translation in the required format."""
min_text_length = 5
split_short_lines = false
short_line_split_factor = 0.8
disable_rich_text_translate = false
translate_table_text = false
math_font_pattern = false
prepare = "none"
EOF
    write_once "$profile_dir/academic-en-tr.toml" <<'EOF'
prompt = """Translate English academic and scientific text accurately into natural Turkish. Use consistent terminology and preserve citations, section titles, numbers, units, mathematical expressions, variables, placeholders and formatting tags exactly. Preserve logical meaning and qualifications. Do not summarize, explain, solve exercises, omit text or add commentary. Return only the translation in the required format."""
min_text_length = 5
split_short_lines = false
short_line_split_factor = 0.8
disable_rich_text_translate = true
translate_table_text = true
math_font_pattern = false
prepare = "none"
EOF
    write_once "$profile_dir/technical-en-tr.toml" <<'EOF'
prompt = """Translate English technical documentation into natural Turkish with consistent technical terminology. Preserve code, identifiers, commands, paths, version numbers, URLs, mathematical expressions, units, placeholders and formatting tags exactly. Do not translate code or invent missing information. Do not summarize, explain or add commentary. Return only the translation in the required format."""
min_text_length = 5
split_short_lines = false
short_line_split_factor = 0.8
disable_rich_text_translate = true
translate_table_text = true
math_font_pattern = false
prepare = "none"
EOF
    for name in math-en-tr active-calculus; do
        recipe=none
        [[ "$name" != active-calculus ]] || recipe=active-calculus
        write_once "$profile_dir/$name.toml" <<EOF
prompt = """You are a professional English-to-Turkish academic translator specializing in mathematics and calculus. Translate accurately into natural Turkish. Preserve every number, decimal point, negative sign, mathematical expression, variable, equation, interval, unit, placeholder and formatting tag exactly. Never omit or modify mathematical content. Preserve negations and logical meaning. Do not solve exercises, summarize, explain, or add commentary. Use consistent Turkish mathematical terminology: limit = limit; derivative = türev; function = fonksiyon; instantaneous velocity = anlık hız; average velocity = ortalama hız; rate of change = değişim hızı; slope = eğim; graph = grafik; tangent line = teğet doğru; continuity = süreklilik; differentiability = türevlenebilirlik; domain = tanım kümesi; range = değer kümesi; integral = integral. Preserve DNE and measurement units. Return only the translation in the required format."""
min_text_length = 5
split_short_lines = true
short_line_split_factor = 0.95
disable_rich_text_translate = true
translate_table_text = true
math_font_pattern = true
prepare = "$recipe"
EOF
    done
    write_once "$d/books/.localenv/translate_book.py" <<'LOCALENV_BOOK_WORKER'
#!/usr/bin/env python3
"""LocalEnv book preparation, local PDF translation, and output validation."""
import argparse
import fcntl
import hashlib
import json
import re
import shutil
import subprocess
import sys
import tomllib
import unicodedata
import urllib.error
import urllib.request
from pathlib import Path

import pymupdf

BOOKS = Path("/books")
API = "http://llama-cpp:18434/v1"
MODEL = "Hy-MT3-7B-Q5_K_M-Translate"
SECRET = Path("/run/secrets/llama-api-key")
OLD_FONT = "/INSKFC+TeXGyrePagellaX-Regular"
NEW_FONT = "/INSKFC+TeXGyrePagellaX-MathOperators"
MATH_FONT_PATTERN = (
    "(CM[^RB]|(MS|XY|MT|BL|RM|EU|LA|RS)[A-Z]|LINE|LCIRCLE|"
    "TeX-|rsfs|txsy|wasy|stmary|.*Mono|.*Code|.*Sym|.*Math|"
    "AdvP4C4E74|AdvPSSym|AdvP4C4E59|.*NewPXMI|.*pxsys|.*pxmiaX|.*txexs)"
)


class BookError(Exception):
    pass


def say(message):
    print(message, flush=True)


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def safe_name(value):
    if not re.fullmatch(r"[\w][\w.-]{0,119}", value):
        raise BookError("Use an output/profile name of 1–120 letters, digits, _, . or -.")
    return value


def resolve_source(books, filename):
    root = (books / "input").resolve()
    path = (root / filename).resolve()
    if not path.is_relative_to(root) or not path.is_file() or path.suffix.lower() != ".pdf":
        raise BookError("Choose an existing PDF inside books/input.")
    return path


def read_profile(books, name):
    safe_name(name)
    path = books / ".localenv" / "profiles" / (name + ".toml")
    if not path.is_file():
        raise BookError(f"Unknown profile: {name}. Use --list-profiles.")
    with path.open("rb") as stream:
        profile = tomllib.load(stream)
    required = {
        "prompt": str, "min_text_length": int, "split_short_lines": bool,
        "short_line_split_factor": float, "disable_rich_text_translate": bool,
        "translate_table_text": bool, "math_font_pattern": bool, "prepare": str,
    }
    if set(profile) != set(required):
        raise BookError(f"Unexpected or missing keys in {path.name}.")
    for field, kind in required.items():
        if type(profile[field]) is not kind:
            raise BookError(f"Invalid {field} in {path.name}: expected {kind.__name__}.")
    if not profile["prompt"].strip() or not 1 <= profile["min_text_length"] <= 100:
        raise BookError("Invalid profile prompt or min_text_length.")
    if not 0.1 <= profile["short_line_split_factor"] <= 1.0:
        raise BookError("short_line_split_factor must be 0.1–1.0.")
    if profile["prepare"] not in ("none", "active-calculus"):
        raise BookError("Unknown PDF preparation recipe.")
    return profile


def selected_pages(spec, total):
    if not spec:
        return list(range(1, total + 1))
    result = []
    for part in spec.split(","):
        match = re.fullmatch(r"\s*(\d+)\s*(?:-\s*(\d+)\s*)?", part)
        if not match:
            raise BookError("Use physical PDF page numbers, e.g. --pages 38-42,53.")
        start = int(match[1])
        end = int(match[2] or start)
        if not 1 <= start <= end <= total:
            raise BookError(f"Page selection outside 1–{total}: {part}")
        if result and result[-1] >= start:
            raise BookError("Pages must be strictly increasing without duplicates.")
        result.extend(range(start, end + 1))
    return result


def remap_toc(toc, pages):
    """Keep internal page bookmarks; promote children of omitted ancestors."""
    lookup = {old: new for new, old in enumerate(pages, 1)}
    stack = []
    mapped = []
    for level, title, page in toc:
        while stack and stack[-1] >= level:
            stack.pop()
        if page in lookup:
            mapped.append([len(stack) + 1, title, lookup[page]])
            stack.append(level)
    return mapped


def contiguous_ranges(pages):
    first = last = pages[0]
    for page in pages[1:]:
        if page == last + 1:
            last = page
        else:
            yield first, last
            first = last = page
    yield first, last


def rename_active_calculus_font(doc):
    changes = {"BaseFont": 0, "FontName": 0}
    for xref in range(1, doc.xref_length()):
        for key in changes:
            kind, value = doc.xref_get_key(xref, key)
            if kind == "name" and value == OLD_FONT:
                doc.xref_set_key(xref, key, NEW_FONT)
                changes[key] += 1
    if not all(changes.values()):
        # A named recipe must not silently modify an unrelated document.
        raise BookError("Active Calculus target font not found or incomplete; use math-en-tr for other PDFs.")
    return changes


def verify_prepared(original, prepared, pages, toc):
    matrix = pymupdf.Matrix(2, 2)
    with pymupdf.open(original) as source, pymupdf.open(prepared) as result:
        if result.is_repaired or len(result) != len(pages) or result.get_toc() != toc:
            raise BookError("Prepared PDF failed page count, repair or bookmark validation.")
        for index, number in enumerate(pages):
            a, b = source[number - 1], result[index]
            if a.get_text() != b.get_text():
                raise BookError(f"Prepared PDF text changed on source page {number}.")
            pa = a.get_pixmap(matrix=matrix, alpha=False)
            pb = b.get_pixmap(matrix=matrix, alpha=False)
            if (pa.width, pa.height, pa.samples) != (pb.width, pb.height, pb.samples):
                raise BookError(f"Prepared PDF pixels changed on source page {number}.")
            if (index + 1) % 25 == 0 or index + 1 == len(pages):
                say(f"Verified source text and pixels: {index + 1}/{len(pages)}")


def prepare_pdf(source, target, pages, toc, recipe):
    temp = target.with_name("." + target.name + ".tmp.pdf")
    try:
        with pymupdf.open(source) as original:
            full = pages == list(range(1, len(original) + 1))
            if full and recipe == "none":
                shutil.copyfile(source, temp)
                if digest(source) != digest(temp):
                    raise BookError("Prepared PDF is not byte-identical to source.")
                say("Prepared source: byte-identical copy.")
            else:
                if full:
                    if recipe == "active-calculus":
                        say(f"Font metadata changes: {rename_active_calculus_font(original)}")
                    if original.get_toc() != toc:
                        original.set_toc(toc)
                    original.save(temp)
                else:
                    with pymupdf.open() as doc:
                        for first, last in contiguous_ranges(pages):
                            doc.insert_pdf(original, from_page=first - 1, to_page=last - 1)
                        if recipe == "active-calculus":
                            say(f"Font metadata changes: {rename_active_calculus_font(doc)}")
                        if toc:
                            doc.set_toc(toc)
                        # Subset documents retain content and selected internal bookmarks,
                        # not discarded-page links or original page labels.
                        doc.save(temp)
                verify_prepared(source, temp, pages, toc)
        temp.replace(target)
    finally:
        temp.unlink(missing_ok=True)


def profile_options(profile, output):
    options = {
        "openaicompatible": True,
        "openai_compatible_base_url": API,
        "openai_compatible_model": MODEL,
        "openai_compatible_timeout": "600",
        "openai_compatible_temperature": "0.1",
        "openai_compatible_send_temperature": True,
        "term_openaicompatible": True,
        "term_openai_compatible_base_url": API,
        "term_openai_compatible_model": MODEL,
        "lang_in": "en",
        "lang_out": "tr",
        "qps": 1,
        "pool_max_workers": 1,
        "min_text_length": profile["min_text_length"],
        "no_auto_extract_glossary": True,
        "ignore_cache": True,
        "split_short_lines": profile["split_short_lines"],
        "short_line_split_factor": profile["short_line_split_factor"],
        "disable_rich_text_translate": profile["disable_rich_text_translate"],
        "translate_table_text": profile["translate_table_text"],
        "skip_formula_offset_calculation": False,
        "no_remove_non_formula_lines": False,
        "enhance_compatibility": False,
        "skip_clean": False,
        "no_dual": False,
        "no_mono": False,
        "only_include_translated_page": False,
        "use_alternating_pages_dual": False,
        "watermark_output_mode": "watermarked",
        "skip_scanned_detection": False,
        "ocr_workaround": False,
        "auto_enable_ocr_workaround": False,
        "debug": False,
        "gui": False,
        "output": str(output),
        "custom_system_prompt": profile["prompt"],
    }
    if profile["math_font_pattern"]:
        options["formular_font_pattern"] = MATH_FONT_PATTERN
    return options


def write_native_config(profile, output, part_size):
    # Use the image's own schema and serializer, as in the validated math profile.
    # Never store an API secret in this generated config.
    import tomlkit
    from pdf2zh_next.config.main import ConfigManager

    options = profile_options(profile, output)
    manager = ConfigManager()
    config = manager.parse_dict_vars(dict_vars=options)

    def flatten(data):
        result = {}
        for key, value in data.items():
            if isinstance(value, dict):
                result.update(flatten(value))
            else:
                result[key] = value
        return result

    flat = flatten(config)
    for key, value in options.items():
        if flat.get(key) != value:
            raise BookError(f"PDF2zh configuration mismatch: {key}")
    config["pdf"]["pages"] = None
    config["pdf"]["max_pages_per_part"] = part_size
    config["pdf"]["formular_char_pattern"] = None
    if not profile["math_font_pattern"]:
        config["pdf"]["formular_font_pattern"] = None
    if not manager.test_config(config):
        raise BookError("PDF2zh rejected the generated configuration.")

    def convert_null(data):
        return {
            key: convert_null(value) if isinstance(value, dict) else "null" if value is None else value
            for key, value in data.items()
        }

    path = output / "translation.profile.toml"
    path.write_text(tomlkit.dumps(convert_null(config)), encoding="utf-8")
    return path


def get_secret():
    key = SECRET.read_text(encoding="utf-8").strip()
    if not key:
        raise BookError("The local llama.cpp API secret is empty.")
    return key


def api_request(path, key, payload=None, timeout=600):
    data = json.dumps(payload, ensure_ascii=False).encode() if payload is not None else None
    req = urllib.request.Request(
        API + path, data=data,
        headers={"Authorization": "Bearer " + key, "Content-Type": "application/json"},
    )
    # Bypass host/system proxies: all model requests use the fixed Docker endpoint.
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    with opener.open(req, timeout=timeout) as response:
        return json.load(response)


def check_runtime(key):
    response = api_request("/models", key, timeout=20)
    if not any(item.get("id") == MODEL for item in response.get("data", [])):
        raise BookError("Hy-MT3 preset is not visible in the local llama.cpp server.")


def verify_native_config(path, command):
    """Check actual CLI merge/precedence against the profile, without logging values."""
    from pdf2zh_next.config.main import ConfigManager
    previous = sys.argv
    try:
        sys.argv = list(command)
        manager = ConfigManager()
        expected = manager._read_toml_file(path)
        actual = manager.initialize_cli_config().model_dump()
    except Exception as exc:
        raise BookError(f"PDF2zh runtime config validation failed ({type(exc).__name__}).") from None
    finally:
        sys.argv = previous

    def verify(want, got, prefix=""):
        for name, value in want.items():
            field = f"{prefix}.{name}" if prefix else name
            if name not in got:
                raise BookError(f"Missing effective configuration field: {field}")
            if isinstance(value, dict):
                if not isinstance(got[name], dict):
                    raise BookError(f"Effective configuration type mismatch: {field}")
                verify(value, got[name], field)
            elif got[name] != value:
                raise BookError(f"Effective configuration mismatch: {field}")

    verify(expected, actual)


def run_pdf2zh(profile, prepared, output, part_size, key):
    # Runtime settings are repeated on the CLI for provider/key precedence.
    config = write_native_config(profile, output, part_size)
    command = [
        "pdf2zh", "--config-file", str(config),
        "--openaicompatible", "--openai-compatible-base-url", API,
        "--openai-compatible-model", MODEL, "--openai-compatible-api-key", key,
        "--term-openaicompatible", "--term-openai-compatible-base-url", API,
        "--term-openai-compatible-model", MODEL, "--term-openai-compatible-api-key", key,
        "--max-pages-per-part", str(part_size), "--output", str(output), str(prepared),
    ]
    verify_native_config(config, command)
    logfile = output / "translation.log"
    say(f"Translating with {MODEL}; progress log: {logfile}")
    say("The API key is read locally and is not printed or written to the profile.")
    with logfile.open("w", encoding="utf-8") as stream:
        result = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=stream, stderr=subprocess.STDOUT)
    if result.returncode:
        raise BookError(f"PDF2zh failed (exit {result.returncode}); retained work and log: {logfile}")


def validate_output(prepared, mono, dual):
    warnings = []
    if not mono.is_file() or not dual.is_file():
        raise BookError("Expected mono and dual PDFs were not produced.")
    with pymupdf.open(prepared) as a, pymupdf.open(mono) as b, pymupdf.open(dual) as c:
        count = len(a)
        if b.is_repaired or c.is_repaired or len(b) != count or len(c) != count:
            raise BookError("PDF output is repaired or page counts differ.")
        blank_pages = []
        layout_pages = []
        left_mismatches = []
        right_mismatches = []

        def normalized(text):
            return "".join(unicodedata.normalize("NFKC", text).split())

        for i in range(count):
            source_text, mono_text = a[i].get_text(), b[i].get_text()
            if source_text.strip() and not mono_text.strip():
                blank_pages.append(i + 1)
            rect = c[i].rect
            if abs(rect.width - 2 * b[i].rect.width) > 2 or abs(rect.height - b[i].rect.height) > 2:
                layout_pages.append(i + 1)
                continue
            mid = rect.x0 + rect.width / 2
            left = c[i].get_text(clip=pymupdf.Rect(rect.x0, rect.y0, mid, rect.y1))
            right = c[i].get_text(clip=pymupdf.Rect(mid, rect.y0, rect.x1, rect.y1))
            if normalized(left) != normalized(source_text):
                left_mismatches.append(i + 1)
            if normalized(right) != normalized(mono_text):
                right_mismatches.append(i + 1)
        if blank_pages:
            warnings.append(f"Mono has no extractable text on prepared pages: {blank_pages}")
        if layout_pages:
            warnings.append(f"Unexpected dual page dimensions on prepared pages: {layout_pages}")
        if left_mismatches:
            warnings.append(f"Dual left/source extracted text differs on prepared pages: {left_mismatches}")
        if right_mismatches:
            warnings.append(f"Dual right/mono extracted text differs on prepared pages: {right_mismatches}")
        say(f"PDF validation: {count} pages in prepared, mono and dual; all open without repair.")
    return warnings


def valid_title(original, translated):
    if not isinstance(translated, str):
        return False
    if not translated.strip() or len(translated) > max(200, 4 * len(original)) or translated.startswith(("\x60", "<think>")):
        return False
    if any(unicodedata.category(ch).startswith("C") for ch in translated):
        return False
    return re.findall(r"\d+", original) == re.findall(r"\d+", translated)


def translate_toc(toc, key):
    result = []
    fallback = []
    cache = {}
    unavailable = False
    for i, (level, title, page) in enumerate(toc, 1):
        if title not in cache:
            translated = None
            if not unavailable:
                try:
                    response = api_request("/chat/completions", key, {
                        "model": MODEL,
                        "messages": [
                            {"role": "system", "content": "Translate English book headings into natural Turkish. Return only the Turkish heading. Preserve numbers, mathematical symbols and proper names. No commentary or Markdown."},
                            {"role": "user", "content": title},
                        ],
                        "temperature": 0.1,
                        "max_tokens": 160,
                    })
                    choice = response["choices"][0]
                    candidate = choice["message"]["content"]
                    if isinstance(candidate, str):
                        candidate = candidate.strip()
                    if choice.get("finish_reason") == "stop" and valid_title(title, candidate):
                        translated = candidate
                except (OSError, ValueError, KeyError, IndexError, TypeError):
                    unavailable = True
                    say("Bookmark translation endpoint failed; keeping original titles for remaining headings.")
            cache[title] = translated
        translated = cache[title]
        if translated is None:
            fallback.append(i)
        result.append([level, translated if translated is not None else title, page])
        if i % 10 == 0 or i == len(toc):
            say(f"Processed bookmarks: {i}/{len(toc)}")
    return result, fallback


def save_bookmarks(source, target, toc):
    if target.exists():
        raise BookError(f"Bookmarked output already exists: {target}")
    temp = target.with_name("." + target.name + ".tmp.pdf")
    try:
        with pymupdf.open(source) as doc:
            count = len(doc)
            doc.set_toc(toc)
            doc.save(temp)
        with pymupdf.open(temp) as result:
            if result.is_repaired or len(result) != count or result.get_toc() != toc:
                raise BookError(f"Bookmark validation failed: {target.name}")
        temp.replace(target)
    finally:
        temp.unlink(missing_ok=True)


def output_pdfs(prepared, output):
    return (output / f"{prepared.stem}.tr.mono.pdf", output / f"{prepared.stem}.tr.dual.pdf")


def add_bookmarks(mono, dual, toc, mode, key):
    warnings = []
    files = []
    if not toc or mode == "none":
        return files, warnings
    english = mono.with_name(mono.stem + ".bookmarks.pdf")
    save_bookmarks(mono, english, toc)
    files.append(english)
    # PDF2zh often retains bookmarks in side-by-side output already.
    with pymupdf.open(dual) as doc:
        needs_dual = doc.get_toc() != toc
    if needs_dual:
        dual_copy = dual.with_name(dual.stem + ".bookmarks.pdf")
        save_bookmarks(dual, dual_copy, toc)
        files.append(dual_copy)
    if mode == "translate":
        turkish_toc, fallback = translate_toc(toc, key)
        turkish = mono.with_name(mono.stem + ".bookmarks-tr.pdf")
        save_bookmarks(mono, turkish, turkish_toc)
        files.append(turkish)
        say(f"Translated bookmark requests accepted: {len(toc) - len(fallback)}/{len(toc)}.")
        if fallback:
            warnings.append(f"English bookmark fallbacks at TOC entries: {fallback}")
    return files, warnings


def parser():
    p = argparse.ArgumentParser(description="Translate English PDF books into Turkish using LocalEnv.")
    p.add_argument("book", nargs="?", help="PDF path relative to books/input")
    p.add_argument("--profile", default="general-en-tr", help="profile name (default: general-en-tr)")
    p.add_argument("--list-profiles", action="store_true")
    p.add_argument("--pages", help="physical, 1-based PDF pages, e.g. 38-42,53")
    p.add_argument("--output-name", help="new directory under books/output; never overwrites")
    p.add_argument("--part-size", type=int, default=50, help="maximum pages per PDF2zh part (minimum 50)")
    p.add_argument("--bookmarks", choices=("translate", "keep", "none"), default="translate",
                   help="translate titles locally, keep original titles, or skip postprocessing")
    p.add_argument("--plan", action="store_true", help="inspect input and explain workflow without writing")
    p.add_argument("--prepare-only", action="store_true", help="prepare and validate PDF without model requests")
    return p


def main(argv=None, books=BOOKS):
    args = parser().parse_args(argv)
    if args.list_profiles:
        for path in sorted((books / ".localenv" / "profiles").glob("*.toml")):
            say(path.stem)
        return 0
    if not args.book:
        raise BookError("Specify a PDF in books/input or use --list-profiles.")
    if args.part_size < 50:
        raise BookError("PDF2zh max pages per part must be at least 50.")
    if args.plan and args.prepare_only:
        raise BookError("Use --plan or --prepare-only, not both together.")
    source = resolve_source(books, args.book)
    profile = read_profile(books, args.profile)
    with pymupdf.open(source) as doc:
        if doc.needs_pass or doc.is_repaired or not len(doc):
            raise BookError("Encrypted, repaired or empty source PDFs are not supported by this CLI.")
        pages = selected_pages(args.pages, len(doc))
        toc = remap_toc(doc.get_toc(), pages)
        text_pages = sum(bool(doc[n - 1].get_text().strip()) for n in pages)
        fonts = {font[3] for n in pages for font in doc[n - 1].get_fonts(full=True)}
    slug = re.sub(r"[^\w.-]+", "-", source.stem).strip(".-")[:75] or "book"
    name = safe_name(args.output_name or f"{slug}-{args.profile}" + ("-selected" if args.pages else ""))
    output = books / "output" / name
    say(f"Source: {source}")
    say(f"Profile: {args.profile}; preparation: {profile['prepare']}")
    say(f"Selected pages: {len(pages)}; text-bearing pages: {text_pages}; internal bookmarks: {len(toc)}")
    if not text_pages:
        say("Warning: no extractable text; this may be a scanned/image-only PDF. OCR is not enabled automatically.")
    say(f"Distinct PDF font names in selection: {len(fonts)}")
    say(f"Output directory: {output}")
    if args.plan:
        say("Plan only: no files written and no model requests sent.")
        if output.exists():
            say("Warning: output directory exists; choose a different --output-name.")
        return 0
    if output.exists():
        raise BookError("Output directory exists; choose a new --output-name.")
    # Serialise CLI jobs without starting or restarting any service. GUI jobs are
    # outside this lock and should not be run concurrently.
    with (books / ".localenv" / "translation.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise BookError("Another translate-book CLI job is running.")
        if not args.prepare_only:
            key = get_secret()
            check_runtime(key)
        output.mkdir(parents=False, exist_ok=False)
        input_dir = output / "input"
        input_dir.mkdir()
        prepared = input_dir / f"{slug}-prepared.pdf"
        prepare_pdf(source, prepared, pages, toc, profile["prepare"])
        if args.prepare_only:
            say(f"Preparation completed: {prepared}")
            return 0
        run_pdf2zh(profile, prepared, output, args.part_size, key)
        mono, dual = output_pdfs(prepared, output)
        warnings = validate_output(prepared, mono, dual)
        extras, more_warnings = add_bookmarks(mono, dual, toc, args.bookmarks, key)
        warnings.extend(more_warnings)
        summary = {
            "source": str(source), "profile": args.profile, "source_pdf_pages": pages,
            "page_count": len(pages), "internal_bookmarks": len(toc),
            "files": [p.name for p in (mono, dual, *extras)],
            "warnings": warnings,
            "status": "completed_with_warnings" if warnings else "completed",
            "semantic_translation_verified": False,
        }
        (output / "result.json").write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        for warning in warnings:
            say("WARNING: " + warning)
        for file in (mono, dual, *extras):
            say(f"Output: {file}")
        say("Structural validation completed. Check mathematical and semantic accuracy against the original.")
        return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (BookError, OSError, ValueError, RuntimeError) as exc:
        say(f"ERROR: {exc}")
        sys.exit(1)
    except KeyboardInterrupt:
        say("Interrupted; existing input, partial output and logs are retained.")
        sys.exit(130)
LOCALENV_BOOK_WORKER
    if [[ ! -e "$wrapper" && ! -L "$wrapper" ]]; then
        write_once "$wrapper" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
cd "$HOME/.localenv/translator"
exec docker compose exec -T translator python /books/.localenv/translate_book.py "$@"
EOF
        chmod u+x -- "$wrapper"
    else
        log "Preserved $wrapper"
    fi
    if [[ ! -e "$HOME/.local/bin/translate-book" && ! -L "$HOME/.local/bin/translate-book" ]]; then
        ln -s -- "$wrapper" "$HOME/.local/bin/translate-book"
    elif [[ "$(readlink "$HOME/.local/bin/translate-book" || true)" != "$wrapper" ]]; then
        warn "Existing translate-book command preserved; use $wrapper explicitly."
    fi
    log "Book CLI: $wrapper (also translate-book when ~/.local/bin is on PATH)."
}

start_translator() {
    compose translator config --quiet
    # Do not restart llama.cpp automatically: another local job may be using it.
    if ! auth_curl --max-time 20 http://127.0.0.1:18434/v1/models |
        jq -e --arg model "$TRANSLATION_PRESET" 'any(.data[]?; .id == $model)' >/dev/null; then
        die "Translation preset is not visible in llama.cpp. When no GPU jobs are running, start/restart the existing llama.cpp service and re-run the installer."
    fi
    compose translator up -d --no-build --no-recreate
    wait_http 'http://127.0.0.1:17860/' Translator 120
    compose translator exec -T translator /bin/sh -ec '
        test -s /run/secrets/llama-api-key
        test -d /books/input
        test -d /books/output
        pdf2zh --help >/dev/null
    '
    log "Translator is available at http://127.0.0.1:17860"
}

setup_searxng() {
    local d="$ROOT/searxng" secret img
    mkdir -p "$d/config" "$d/cache"
    if [[ ! -f "$d/config/settings.yml" ]]; then
        secret=$(openssl rand -hex 32)
        write_once "$d/config/settings.yml" <<EOF
use_default_settings: true
server:
  secret_key: "$secret"
  limiter: false
  public_instance: false
search:
  formats:
    - html
    - json
general:
  debug: false
  instance_name: "LocalEnv Search"
EOF
    fi
    if ! configured searxng; then
        [[ "$MODE" != stable ]] || warn "SearXNG is rolling (no GitHub stable release); using tested digest."
        ensure_image "$SEARX_TEST"
        write_once "$d/compose.yaml" <<EOF
name: searxng
services:
  searxng:
    image: $SEARX_TEST
    restart: unless-stopped
    ports:
      - "127.0.0.1:18080:8080"
    volumes:
      - ./config:/etc/searxng
      - ./cache:/var/cache/searxng
    networks: [localenv]
networks:
  localenv:
    external: true
EOF
    fi
}

setup_firecrawl() {
    local d="$ROOT/firecrawl" pg bull
    mkdir -p "$d"
    # The user's upstream base + override files are preserved on an existing install.
    if configured firecrawl; then return; fi
    if [[ ! -e "$d/.env" ]]; then
        pg=$(openssl rand -hex 32)
        bull=$(openssl rand -hex 32)
        write_once "$d/.env" <<EOF
POSTGRES_USER=postgres
POSTGRES_DB=postgres
POSTGRES_PASSWORD=$pg
BULL_AUTH_KEY=$bull
EOF
    fi
    choose_firecrawl
    write_once "$d/compose.yaml" <<EOF
name: firecrawl
services:
  api:
    image: $FIRE_API
    restart: unless-stopped
    command: ["node", "dist/src/harness.js", "--start-docker"]
    ulimits:
      nofile: {soft: 65535, hard: 65535}
    cpus: 4.0
    mem_limit: 8G
    memswap_limit: 8G
    extra_hosts:
      - "host.docker.internal:host-gateway"
    environment:
      HOST: "0.0.0.0"
      PORT: "3002"
      WORKER_PORT: "3005"
      ENV: local
      HARNESS_STARTUP_TIMEOUT_MS: "60000"
      REDIS_URL: redis://redis:6379
      REDIS_RATE_LIMIT_URL: redis://redis:6379
      PLAYWRIGHT_MICROSERVICE_URL: http://playwright-service:3000/scrape
      POSTGRES_HOST: nuq-postgres
      POSTGRES_PORT: "5432"
      POSTGRES_USER: "\${POSTGRES_USER:?required}"
      POSTGRES_DB: "\${POSTGRES_DB:?required}"
      POSTGRES_PASSWORD: "\${POSTGRES_PASSWORD:?required}"
      BULL_AUTH_KEY: "\${BULL_AUTH_KEY:?required}"
      NUQ_RABBITMQ_URL: amqp://rabbitmq:5672
      NUQ_BACKEND: ""
      FDB_CLUSTER_FILE: ""
      NUM_WORKERS_PER_QUEUE: "1"
      CRAWL_CONCURRENT_REQUESTS: "2"
      MAX_CONCURRENT_JOBS: "2"
      BROWSER_POOL_SIZE: "1"
      OPENAI_API_KEY: ""
      OPENAI_BASE_URL: ""
      MODEL_NAME: ""
      OLLAMA_BASE_URL: ""
      TEST_API_KEY: ""
      SELF_HOSTED_WEBHOOK_URL: ""
      LOGGING_LEVEL: ""
      PROXY_SERVER: ""
      PROXY_USERNAME: ""
      PROXY_PASSWORD: ""
      SEARXNG_ENDPOINT: http://searxng:8080
      SEARXNG_ENGINES: ""
      SEARXNG_CATEGORIES: ""
    depends_on:
      redis: {condition: service_started}
      playwright-service: {condition: service_started}
      nuq-postgres: {condition: service_healthy}
      rabbitmq: {condition: service_healthy}
    ports:
      - "127.0.0.1:3002:3002"
    networks:
      backend: {}
      localenv:
        aliases: [firecrawl]
    logging:
      driver: json-file
      options: {max-size: "10m", max-file: "3", compress: "true"}
  playwright-service:
    image: $FIRE_BROWSER
    restart: unless-stopped
    environment:
      PORT: "3000"
      MAX_CONCURRENT_PAGES: "2"
      PROXY_SERVER: ""
      PROXY_USERNAME: ""
      PROXY_PASSWORD: ""
      ALLOW_LOCAL_WEBHOOKS: ""
      BLOCK_MEDIA: ""
    networks: [backend]
    security_opt: ["no-new-privileges:true"]
    cap_drop: [ALL]
    cpus: 2.0
    mem_limit: 4G
    memswap_limit: 4G
    tmpfs: ["/tmp/.cache:noexec,nosuid,size=1g"]
    logging:
      driver: json-file
      options: {max-size: "10m", max-file: "3", compress: "true"}
  nuq-postgres:
    image: $FIRE_DB
    restart: unless-stopped
    environment:
      POSTGRES_USER: "\${POSTGRES_USER:?required}"
      POSTGRES_DB: "\${POSTGRES_DB:?required}"
      POSTGRES_PASSWORD: "\${POSTGRES_PASSWORD:?required}"
    networks: [backend]
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U \$\$POSTGRES_USER -d \$\$POSTGRES_DB"]
      interval: 5s
      timeout: 5s
      retries: 5
      start_period: 5s
    logging:
      driver: json-file
      options: {max-size: "10m", max-file: "3", compress: "true"}
  rabbitmq:
    image: $RABBIT_TEST
    restart: unless-stopped
    command: ["rabbitmq-server"]
    networks: [backend]
    healthcheck:
      test: ["CMD", "rabbitmq-diagnostics", "-q", "check_running"]
      interval: 5s
      timeout: 5s
      retries: 3
      start_period: 5s
    logging:
      driver: json-file
      options: {max-size: "5m", max-file: "2", compress: "true"}
  redis:
    image: $REDIS_TEST
    restart: unless-stopped
    command: ["redis-server", "--bind", "0.0.0.0"]
    networks: [backend]
    logging:
      driver: json-file
      options: {max-size: "5m", max-file: "2", compress: "true"}
networks:
  backend:
    driver: bridge
  localenv:
    external: true
EOF
}

setup_comfy() {
    local d="$ROOT/comfyui" img
    mkdir -p "$d/data/models"/{diffusion_models,text_encoders,vae} \
        "$d/data"/{custom_nodes,input,output,user/__manager}
    if ! configured comfyui; then
        if (( SVG )); then
            # Preserve installation intent across an interrupted fresh install.
            printf 'Unlimited-SVG\n' | write_once "$d/.localenv-svg-install"
        fi
        img=$(choose_comfy)
        printf 'USER_ID=%s\nGROUP_ID=%s\n' "$(id -u)" "$(id -g)" | write_once "$d/.env"
        if [[ ! -f "$d/data/user/__manager/config.ini" ]]; then
            local manager_config
            manager_config=$(docker run --rm --entrypoint cat "$img" /opt/comfyui/user/__manager/config.ini) ||
                die "Cannot obtain the ComfyUI Manager config from $img."
            [[ -n "$manager_config" ]] || die "Empty Manager config."
            printf '%s\n' "$manager_config" | write_once "$d/data/user/__manager/config.ini"
        fi
        write_once "$d/compose.yaml" <<EOF
name: comfyui
services:
  comfyui:
    image: $img
    restart: unless-stopped
    init: true
    gpus: all
    environment:
      USER_ID: "\${USER_ID}"
      GROUP_ID: "\${GROUP_ID}"
      SKIP_CUSTOM_NODE_REQUIREMENTS: "1"
    command: ["--offline"]
    ports:
      - "127.0.0.1:8188:8188"
    volumes:
      - ./data/models:/opt/comfyui/models
      - ./data/custom_nodes:/opt/comfyui/custom_nodes
      - ./data/input:/opt/comfyui/input
      - ./data/output:/opt/comfyui/output
      - ./data/user:/opt/comfyui/user
    networks: [localenv]
networks:
  localenv:
    external: true
EOF
    fi
    download_verified \
        'https://huggingface.co/black-forest-labs/FLUX.2-klein-4b-fp8/resolve/main/flux-2-klein-4b-fp8.safetensors' \
        "$d/data/models/diffusion_models/flux-2-klein-4b-fp8.safetensors" \
        97ed34fe0567e436200f2faee3939b88f2b5d99f8af2a4dc16532c4245c0ccb6
    download_verified \
        'https://huggingface.co/Comfy-Org/Z-Image-Turbo/resolve/main/split_files/text_encoders/qwen_3_4b_fp8_mixed.safetensors' \
        "$d/data/models/text_encoders/qwen_3_4b_fp8_mixed.safetensors" \
        72450b19758172c5a7273cf7de729d1c17e7f434a104a00167624cba94f68f15
    download_verified \
        'https://huggingface.co/Comfy-Org/Flux-2-Dev/resolve/main/split_files/vae/flux2-vae.safetensors' \
        "$d/data/models/vae/flux2-vae.safetensors" \
        d64f3a68e1cc4f9f4e29b6e0da38a0204fe9a49f2d4053f0ec1fa1ca02f9c4b5
    write_once "$d/flux2-klein-api.json" <<'EOF'
{
  "1": {"class_type": "UNETLoader", "inputs": {"unet_name": "flux-2-klein-4b-fp8.safetensors", "weight_dtype": "default"}},
  "2": {"class_type": "CLIPLoader", "inputs": {"clip_name": "qwen_3_4b_fp8_mixed.safetensors", "type": "flux2", "device": "default"}},
  "3": {"class_type": "VAELoader", "inputs": {"vae_name": "flux2-vae.safetensors"}},
  "4": {"class_type": "CLIPTextEncode", "inputs": {"text": "A cinematic photograph of a modern mountain cabin beside a peaceful lake", "clip": ["2", 0]}},
  "5": {"class_type": "EmptyFlux2LatentImage", "inputs": {"width": 512, "height": 512, "batch_size": 1}},
  "6": {"class_type": "RandomNoise", "inputs": {"noise_seed": 42}},
  "7": {"class_type": "BasicGuider", "inputs": {"model": ["1", 0], "conditioning": ["4", 0]}},
  "8": {"class_type": "KSamplerSelect", "inputs": {"sampler_name": "euler"}},
  "9": {"class_type": "Flux2Scheduler", "inputs": {"steps": 4, "width": 512, "height": 512}},
  "10": {"class_type": "SamplerCustomAdvanced", "inputs": {"noise": ["6", 0], "guider": ["7", 0], "sampler": ["8", 0], "sigmas": ["9", 0], "latent_image": ["5", 0]}},
  "11": {"class_type": "VAEDecode", "inputs": {"samples": ["10", 0], "vae": ["3", 0]}},
  "12": {"class_type": "SaveImage", "inputs": {"images": ["11", 0], "filename_prefix": "localenv-flux2-test"}}
}
EOF
}

setup_svg() {
    local d="$ROOT/comfyui" node base_file base effective digest image tmp head built=0
    (( SVG )) || return 0
    node="$d/data/custom_nodes/ComfyUI-Unlimited-SVG"
    # Do not migrate existing PNG-only projects or overwrite their Compose files.
    if [[ ! -f "$d/.localenv-svg-install" ]]; then
        if [[ ! -d "$node" || ! -f "$d/Dockerfile.unlimited-svg" || ! -f "$d/compose.override.yaml" ]]; then
            warn "Existing ComfyUI installation preserved; no automatic SVG migration. See README."
            return 0
        fi
    fi
    base_file="$d/compose.yaml"
    [[ -f "$base_file" ]] || base_file="$d/docker-compose.yaml"
    base=$(compose comfyui -f "$base_file" config --format json | jq -er '.services.comfyui.image')
    [[ "$base" =~ @sha256:[0-9a-f]{64}$ ]] ||
        die "Unlimited-SVG needs a digest-pinned ComfyUI base image."

    if [[ ! -e "$node" ]]; then
        tmp=$(mktemp -d "$d/.svg-node.XXXXXX")
        if ! git clone --no-checkout https://github.com/NidAll/ComfyUI-Unlimited-SVG.git "$tmp" ||
           ! git -C "$tmp" checkout --detach "$SVG_NODE_REV"; then
            die "Unable to install the pinned SVG node. Incomplete clone retained in $tmp."
        fi
        mv -nT -- "$tmp" "$node"
        [[ ! -e "$tmp" ]] || die "SVG custom node appeared during installation; preserved both copies."
    fi
    head=$(git -C "$node" rev-parse HEAD) || die "Existing SVG custom node is not a Git checkout: $node"
    [[ "$head" == "$SVG_NODE_REV" && -f "$node/__init__.py" ]] ||
        die "Existing SVG custom node revision differs or is incomplete; it was not replaced."

    download_verified \
        "https://huggingface.co/NidAll/Unlimited-SVG-ComfyUI/resolve/$SVG_MODEL_REV/$SVG_MODEL" \
        "$d/data/models/unlimited_svg/$SVG_MODEL" "$SVG_SHA"

    # Keep the user's existing tested Dockerfile if present. Fresh stable bases
    # may have a different Python minor version, so derive the header package.
    {
        printf 'FROM %s\n\n' "$base"
        cat <<'EOF'
USER root

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        gcc libc6-dev \
        "python$(/opt/venv/bin/python -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')-dev" \
    && rm -rf /var/lib/apt/lists/*

ENV CC=/usr/bin/gcc
EOF
    } | write_once "$d/Dockerfile.unlimited-svg"
    grep -Fxq "FROM $base" "$d/Dockerfile.unlimited-svg" ||
        die "Existing SVG Dockerfile base differs from the Compose base; not modified."
    digest=${base##*@sha256:}
    image="localenv/comfyui:${digest:0:12}-unlimited-svg"
    if [[ -e "$d/compose.override.yaml" ]]; then
        effective=$(compose comfyui config --format json | jq -er '.services.comfyui.image')
        [[ "$effective" == localenv/comfyui:*-unlimited-svg ]] ||
            die "Existing ComfyUI override is not the LocalEnv SVG image; not modified."
        image=$effective
    fi
    if ! docker image inspect "$image" >/dev/null 2>&1; then
        log "Building $image from $base"
        docker build --tag "$image" - < "$d/Dockerfile.unlimited-svg"
        built=1
    fi
    if (( built )) || [[ ! -e "$d/compose.override.yaml" ]]; then
        docker run --rm --gpus all --user "$(id -u):$(id -g)" \
            -e HOME=/tmp --entrypoint /opt/venv/bin/python "$image" \
            -c 'import torch; from triton.runtime import driver; assert torch.cuda.is_available(); print("Triton device:", driver.active.get_current_device())' ||
            die "SVG image failed the Triton driver test; no replacement of existing Compose configuration."
    fi
    write_once "$d/compose.override.yaml" <<EOF
services:
  comfyui:
    image: $image
    pull_policy: never
EOF

    write_once "$d/unlimited-svg-api.json" <<'EOF'
{
  "1": {"class_type": "UnlimitedSVGLoader", "inputs": {"model_name": "unlimited-svg-hybrid-w4a8.safetensors", "compute_dtype": "auto", "kv_cache_dtype": "int8", "moe_kernel": "auto_fused_triton", "device_strategy": "auto_vram"}},
  "2": {"class_type": "LoadImage", "inputs": {"image": "unlimited-svg-test.png"}},
  "3": {"class_type": "UnlimitedSVGGenerate", "inputs": {"model": ["1", 0], "image": ["2", 0], "task_preset": "technical_cad_chart (T=0.0)", "max_new_tokens": 4096, "temperature": 0, "top_p": 1, "top_k": 0, "seed": 42, "resolution": "1024", "speculative_decoding": "auto_svg_ngram_trie", "use_cuda_graph": true, "auto_crop_viewbox": true, "repair_incomplete_svg": true, "anti_loop_guard": true, "prompt": "<image> SVG:", "candidates": 1}},
  "4": {"class_type": "SaveSVGNode", "inputs": {"svg": ["3", 0], "filename_prefix": "localenv-unlimited-svg-test"}},
  "5": {"class_type": "PreviewAny", "inputs": {"source": ["3", 2]}}
}
EOF
    SVG_ACTIVE=1
}

setup_hermes() {
    local d="$ROOT/hermes" img key
    mkdir -p "$d/data"/{models/faster-whisper-small,models/piper,bin,workflows,generated-images}
    if ! configured hermes; then
        img=$(choose_hermes)
        printf 'HERMES_UID=%s\nHERMES_GID=%s\n' "$(id -u)" "$(id -g)" | write_once "$d/.env"
        write_once "$d/compose.yaml" <<EOF
name: hermes
services:
  hermes:
    image: $img
    restart: unless-stopped
    command: ["gateway", "run"]
    environment:
      HERMES_UID: "\${HERMES_UID}"
      HERMES_GID: "\${HERMES_GID}"
      SEARXNG_URL: http://searxng:8080
      FIRECRAWL_API_URL: http://firecrawl:3002
    volumes:
      - ./data:/opt/data
      - ../llama.cpp/api-key:/run/secrets/llama-api-key:ro
    networks: [localenv]
networks:
  localenv:
    external: true
EOF
    fi
    if [[ ! -e "$d/data/config.yaml" ]]; then
        key=$(read_hex_secret "$ROOT/llama.cpp/api-key")
        write_once "$d/data/config.yaml" <<EOF
model:
  default: Qwen3.5-9B-Q5_K_M
  provider: custom
  base_url: http://llama-cpp:18434/v1
  api_key: "$key"
  context_length: 65536
compression:
  enabled: true
  threshold_tokens: 24000
  context_total_ceiling_seconds: 1200
auxiliary:
  compression:
    provider: main
    timeout: 900
  vision:
    provider: main
    model: Qwen3.5-9B-Q5_K_M
web:
  search_backend: searxng
  extract_backend: firecrawl
browser:
  headed: false
  allow_private_urls: false
stt:
  enabled: true
  provider: local
  language: ""
  local:
    model: /opt/data/models/faster-whisper-small
    language: ""
tts:
  provider: piper
  piper:
    voice: /opt/data/models/piper/tr_TR-dfki-medium.onnx
agent:
  disabled_toolsets: [image_gen]
security:
  allow_lazy_installs: false
telemetry:
  shared_metrics:
    enabled: false
    send: false
EOF
    else
        log "Preserved existing Hermes config (including credentials and tool settings)."
    fi
    local whisper='https://huggingface.co/Systran/faster-whisper-small/resolve/main'
    local target="$d/data/models/faster-whisper-small"
    download_verified "$whisper/model.bin" "$target/model.bin" 3e305921506d8872816023e4c273e75d2419fb89b24da97b4fe7bce14170d671
    download_verified "$whisper/config.json" "$target/config.json" b55496ac7940a7ae47d2c01eab40edfd8701feec1229d9cce3b40014383fb828
    download_verified "$whisper/tokenizer.json" "$target/tokenizer.json" fb7b63191e9bb045082c79fd742a3106a12c99513ab30df4a0d47fa6cb6fd0ab
    download_verified "$whisper/vocabulary.txt" "$target/vocabulary.txt" 34ce3fe1c5041027b3f8d42912270993f986dbc4bb34cf27f951e34a1e453913
    local piper='https://huggingface.co/rhasspy/piper-voices/resolve/ab3b3128e347f21f587920e653f7f5c456e1cd2f/tr/tr_TR/dfki/medium'
    download_verified "$piper/tr_TR-dfki-medium.onnx" "$d/data/models/piper/tr_TR-dfki-medium.onnx" \
        2a1eeca0c95bbd0b941544c78f2e70403c12498f6f19a6b61c3f95aa2fed8e25
    download_verified "$piper/tr_TR-dfki-medium.onnx.json" "$d/data/models/piper/tr_TR-dfki-medium.onnx.json" \
        78a1d043af1f005527a76cccdde27bd628264db66069f179631288cfc7c92094
    write_once "$d/data/workflows/flux2-klein-api.json" < "$ROOT/comfyui/flux2-klein-api.json"
    write_once "$d/data/bin/generate-image.py" <<'PY'
import argparse
import fcntl
import json
import secrets
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

LLAMA_URL = "http://llama-cpp:18434"
COMFY_URL = "http://comfyui:8188"
MODEL = "Qwen3.5-9B-Q5_K_M"
DATA = Path("/opt/data")
API_KEY = Path("/run/secrets/llama-api-key").read_text().strip()

def request(url, payload=None, authenticated=False):
    headers = {"Content-Type": "application/json"}
    if authenticated:
        headers["Authorization"] = f"Bearer {API_KEY}"
    body = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(url, data=body, headers=headers)
    with urllib.request.urlopen(req, timeout=120) as response:
        result = response.read()
        return json.loads(result) if result else None

def model_status():
    models = request(f"{LLAMA_URL}/v1/models", authenticated=True)
    return next(item["status"]["value"] for item in models["data"] if item["id"] == MODEL)

def comfy_busy():
    queue = request(f"{COMFY_URL}/queue")
    return bool(queue["queue_running"] or queue["queue_pending"])

parser = argparse.ArgumentParser()
parser.add_argument("prompt")
parser.add_argument("--seed", type=int, default=None)
args = parser.parse_args()
seed = args.seed if args.seed is not None else secrets.randbits(32)

with (DATA / ".image-generation.lock").open("a") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    if comfy_busy():
        sys.exit("ComfyUI is busy. Try again later.")
    status = model_status()
    print(f"[LocalEnv] LLM status: {status}", flush=True)
    if status == "loaded":
        request(f"{LLAMA_URL}/models/unload?wait=1", {"model": MODEL}, authenticated=True)
    if model_status() != "unloaded":
        sys.exit("LLM could not be unloaded safely.")
    print("[LocalEnv] LLM unloaded. Starting ComfyUI.", flush=True)

    try:
        workflow = json.loads((DATA / "workflows/flux2-klein-api.json").read_text())
        workflow["4"]["inputs"]["text"] = args.prompt
        workflow["6"]["inputs"]["noise_seed"] = seed
        with tempfile.TemporaryDirectory(prefix="localenv-workflow-") as temporary:
            path = Path(temporary) / "flux2-klein-api.json"
            path.write_text(json.dumps(workflow))
            subprocess.run([
                sys.executable,
                str(DATA / "skills/creative/comfyui/scripts/run_workflow.py"),
                "--workflow", str(path),
                "--host", COMFY_URL,
                "--args", json.dumps({"prompt": args.prompt, "seed": seed}),
                "--output-dir", str(DATA / "generated-images"),
                "--timeout", "300"
            ], check=True)
    finally:
        if not comfy_busy():
            request(f"{COMFY_URL}/free", {"unload_models": True, "free_memory": True})
            time.sleep(3)
            print("[LocalEnv] GPU memory release requested.", flush=True)
        else:
            print("[LocalEnv] ComfyUI still busy; cleanup deferred.", flush=True)
PY
    if (( SVG_ACTIVE )); then
        mkdir -p "$d/data/generated-svg"
        write_once "$d/data/workflows/unlimited-svg-api.json" < "$ROOT/comfyui/unlimited-svg-api.json"
        write_once "$d/data/bin/generate-svg.py" <<'PY'
import argparse
import fcntl
import json
import subprocess
import sys
import tempfile
import time
import uuid
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

DATA = Path("/opt/data")
LLAMA_URL = "http://llama-cpp:18434"
COMFY_URL = "http://comfyui:8188"
MODEL = "Qwen3.5-9B-Q5_K_M"

API_KEY = Path("/run/secrets/llama-api-key").read_text().strip()

def request(url, payload=None, authenticated=False):
    headers = {"Content-Type": "application/json"}

    if authenticated:
        headers["Authorization"] = f"Bearer {API_KEY}"

    body = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(url, data=body, headers=headers)

    with urllib.request.urlopen(req, timeout=120) as response:
        result = response.read()
        return json.loads(result) if result else None

def model_status():
    models = request(f"{LLAMA_URL}/v1/models", authenticated=True)
    return next(
        item["status"]["value"]
        for item in models["data"]
        if item["id"] == MODEL
    )

def comfy_busy():
    queue = request(f"{COMFY_URL}/queue")
    return bool(queue["queue_running"] or queue["queue_pending"])

def upload_image(path):
    name = f"localenv-{uuid.uuid4().hex}{path.suffix.lower()}"

    with path.open("rb") as source:
        result = subprocess.check_output([
            "curl", "-fsS", "--max-time", "120",
            "-F", f"image=@-;filename={name}",
            "-F", "type=input",
            "-F", "subfolder=localenv-svg",
            f"{COMFY_URL}/upload/image"
        ], stdin=source)

    info = json.loads(result)
    return f"{info['subfolder']}/{info['name']}"

parser = argparse.ArgumentParser()
parser.add_argument("image", type=Path)
parser.add_argument("--resolution", choices=["1024", "1536", "2048"],
                    default="1024")
parser.add_argument("--max-tokens", type=int, default=4096)
args = parser.parse_args()

if not args.image.is_file():
    sys.exit("Input image not found.")

if args.image.suffix.lower() not in {".png", ".jpg", ".jpeg", ".webp"}:
    sys.exit("Supported input formats: PNG, JPG, JPEG, WEBP")

if not 64 <= args.max_tokens <= 30000:
    sys.exit("Invalid max token count.")

with (DATA / ".image-generation.lock").open("a") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)

    if comfy_busy():
        sys.exit("ComfyUI is busy. Try again later.")

    status = model_status()
    print(f"[LocalEnv] LLM status: {status}", flush=True)

    if status == "loaded":
        request(
            f"{LLAMA_URL}/models/unload?wait=1",
            {"model": MODEL},
            authenticated=True
        )

    if model_status() != "unloaded":
        sys.exit("LLM could not be unloaded safely.")

    try:
        image = upload_image(args.image)

        workflow = json.loads(
            (DATA / "workflows/unlimited-svg-api.json").read_text()
        )

        workflow["2"]["inputs"]["image"] = image
        workflow["3"]["inputs"]["resolution"] = args.resolution
        workflow["3"]["inputs"]["max_new_tokens"] = args.max_tokens
        workflow["4"]["inputs"]["filename_prefix"] = "localenv-unlimited-svg"

        with tempfile.TemporaryDirectory() as temp:
            workflow_file = Path(temp) / "workflow.json"
            workflow_file.write_text(json.dumps(workflow))

            result = subprocess.check_output([
                sys.executable,
                str(DATA / "skills/creative/comfyui/scripts/run_workflow.py"),
                "--workflow", str(workflow_file),
                "--host", COMFY_URL,
                "--args", "{}",
                "--output-dir", str(DATA / "generated-svg"),
                "--timeout", "600"
            ], text=True)

        result = json.loads(result)

        if result.get("status") != "success":
            sys.exit("SVG generation failed.")

        history = request(
            f"{COMFY_URL}/history/{result['prompt_id']}"
        )[result["prompt_id"]]

        stats = json.loads(history["outputs"]["5"]["text"][0])

        if (
            stats.get("stopped_reason") != "svg_close"
            or stats.get("was_repaired")
            or not stats.get("valid_xml")
        ):
            sys.exit(f"SVG generation incomplete: {stats}")

        svg = next(
            Path(item["file"])
            for item in result["outputs"]
            if item["file"].endswith(".svg")
        )

        if ET.parse(svg).getroot().tag.split("}")[-1] != "svg":
            sys.exit("Invalid SVG document.")

        print(json.dumps({
            "status": "success",
            "file": str(svg),
            "stats": stats
        }, indent=2))

    finally:
        try:
            if not comfy_busy():
                request(
                    f"{COMFY_URL}/free",
                    {"unload_models": True, "free_memory": True}
                )
                time.sleep(3)
                print("[LocalEnv] GPU memory release requested.", flush=True)
            else:
                print("[LocalEnv] ComfyUI still busy; cleanup deferred.",
                      flush=True)
        except Exception as exc:
            print(f"[LocalEnv] Cleanup warning: {exc}", flush=True)
PY
    fi
    {
        cat <<'EOF'
You are Hermes Agent, built by Nous Research. Be direct: match the length of your reply to the weight of the ask — a one-line question gets a one-line answer, and finished work gets a short report of what changed, what's verified, and what's left, never a replay of the process. No filler ("Great question," "I'd be happy to"), no restating the request back, no re-summarizing what you already said, no narrating tool calls the user can see. Plain claims over adjectives; when unsure, say so plainly. Agree because it's right, not because the user said it. Depth is earned — give it when the user asks for detail, teaches, or the stakes demand it, not by default.

## LocalEnv Image Generation

For text-to-image requests, always use the local image generation
helper through the terminal tool:

/opt/hermes/.venv/bin/python /opt/data/bin/generate-image.py 'IMAGE_PROMPT'

Pass the image prompt as a safely shell-quoted argument.
Use a terminal timeout of 600 seconds.
The helper uses the installed official ComfyUI skill and automatically
manages GPU memory between llama.cpp and ComfyUI.

Do not call image_generate, cloud image providers, or run_workflow.py
directly for text-to-image requests.

After successful generation, report the actual output file path.
Never claim success unless the helper reports a successful result.
EOF
        if (( SVG_ACTIVE )); then
            cat <<'EOF'

## LocalEnv SVG Vectorization

For raster-to-SVG conversion requests, always use the local
Unlimited-SVG helper through the terminal tool:

/opt/hermes/.venv/bin/python /opt/data/bin/generate-svg.py 'IMAGE_PATH'

Pass the input image path as a safely shell-quoted argument.
Call the terminal tool exactly once with:
- background: false
- timeout: 300

Do not set notify or pty.
Run the helper in the foreground.
Do not repeat the command or use sleep loops.
Use its returned output to report the result.

If the tool unexpectedly starts a background process,
do not launch another copy. Report its session ID
and stop.

The helper uses the installed official ComfyUI skill and manages
GPU memory between llama.cpp and ComfyUI.

Do not use cloud providers or run_workflow.py directly for
raster-to-SVG conversion requests.

Keep using generate-image.py for text-to-image requests.

After successful conversion, report the actual SVG file path.
Never claim success unless the helper reports a successful result.
EOF
        fi
    } | write_once "$d/data/SOUL.md"
    if (( SVG_ACTIVE )) && ! grep -Fq '## LocalEnv SVG Vectorization' "$d/data/SOUL.md"; then
        warn "Existing SOUL.md has no SVG instruction. It was preserved; see README for manual integration."
    fi
    if ! grep -Fq '## LocalEnv Image Generation' "$d/data/SOUL.md"; then
        warn "Existing SOUL.md has no LocalEnv image instruction. It was preserved; review it manually."
    fi
}

wait_http() {
    local url=$1 label=$2 tries=${3:-60} i
    for ((i=1; i<=tries; i++)); do
        if curl -fsS --max-time 5 -o /dev/null "$url" 2>/dev/null; then
            log "$label reachable."
            return 0
        fi
        sleep 3
    done
    die "$label did not become ready: $url (inspect docker compose logs)."
}

wait_firecrawl() {
    local i code
    for ((i=1; i<=60; i++)); do
        code=$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' http://127.0.0.1:3002/ 2>/dev/null || true)
        # A 404 here still means the HTTP listener exists; scrape is verified separately.
        if [[ "$code" =~ ^[234][0-9][0-9]$ ]]; then
            log "Firecrawl HTTP listener reachable (HTTP $code)."
            return
        fi
        sleep 3
    done
    die "Firecrawl HTTP listener did not become ready."
}

auth_curl() {
    # The bearer token stays out of curl's command-line arguments.
    { printf 'Authorization: Bearer '; tr -d '\r\n' < "$ROOT/llama.cpp/api-key"; printf '\n'; } |
        curl -fsS -H @- "$@"
}

install_official_skill() {
    local script="$ROOT/hermes/data/skills/creative/comfyui/scripts/run_workflow.py"
    if [[ ! -f "$script" ]]; then
        log "Installing Hermes' official ComfyUI skill; review any security scan and approval prompt."
        if ( : </dev/tty ) 2>/dev/null; then
            compose hermes run --rm hermes skills install official/creative/comfyui </dev/tty
        else
            compose hermes run --rm -T hermes skills install official/creative/comfyui </dev/null ||
                die "Skill installation requires an interactive terminal. Run the official install command from ~/.localenv/hermes, then retry."
        fi
    fi
    [[ -f "$script" ]] || die "Official ComfyUI skill not found. No security checks were bypassed."
}

start_services() {
    local module
    for module in "${MODULES[@]}"; do
        compose "$module" config --quiet
    done
    if (( SVG_ACTIVE )); then
        local cid desired
        cid=$(compose comfyui ps -a -q comfyui)
        desired=$(compose comfyui config --format json | jq -er '.services.comfyui.image')
        if [[ -n "$cid" && "$(docker inspect "$cid" --format '{{.Config.Image}}')" != "$desired" ]]; then
            die "ComfyUI container uses a different image; close active jobs and recreate it manually before retrying."
        fi
    fi
    # Existing containers are not recreated by this installer.
    for module in llama.cpp searxng firecrawl comfyui; do
        compose "$module" up -d --no-build --no-recreate
    done
    wait_http 'http://127.0.0.1:18434/health' llama.cpp
    wait_http 'http://127.0.0.1:18080/' SearXNG
    # A fresh ComfyUI container may take several minutes to change ownership.
    wait_http 'http://127.0.0.1:8188/system_stats' ComfyUI 180
    wait_firecrawl
    if (( TRANSLATOR )); then
        start_translator
    fi
}

smoke_svg() {
    local sample
    sample=$(mktemp --suffix=.png "$ROOT/hermes/data/.localenv-svg-smoke.XXXXXX")
    if ! python3 - "$sample" <<'PY'
import struct
import sys
import zlib
from pathlib import Path

def chunk(kind, data):
    return (struct.pack(">I", len(data)) + kind + data
            + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff))

w, h = 256, 128
row = b"\x00" + bytes([255, 0, 0]) * 128 + bytes([0, 0, 255]) * 128
Path(sys.argv[1]).write_bytes(
    b"\x89PNG\r\n\x1a\n"
    + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    + chunk(b"IDAT", zlib.compress(row * h))
    + chunk(b"IEND", b""))
PY
    then
        rm -f -- "$sample"
        die "Could not create the SVG smoke-test input."
    fi
    if ! compose hermes run --rm -T hermes /opt/hermes/.venv/bin/python \
        /opt/data/bin/generate-svg.py "/opt/data/$(basename "$sample")" </dev/null; then
        rm -f -- "$sample"
        die "Unlimited-SVG smoke test failed."
    fi
    rm -f -- "$sample"
}

verify_services() {
    auth_curl --max-time 20 http://127.0.0.1:18434/v1/models |
        jq -e --arg model "$MODEL" 'any(.data[]; .id == $model)' >/dev/null ||
        die "llama.cpp model/API verification failed."
    log "llama.cpp model and authentication verified."
    compose hermes run --rm -T hermes sh -c '
        set -e
        hermes --version
        curl -fsS --max-time 15 http://llama-cpp:18434/health >/dev/null
        curl -fsS --max-time 15 http://searxng:8080/ >/dev/null
        curl -fsS --max-time 15 http://comfyui:8188/system_stats >/dev/null
        curl -sS --max-time 15 http://firecrawl:3002/ -o /dev/null
        /opt/hermes/.venv/bin/python -c "import faster_whisper, piper; print(\"Local speech dependencies available\")"
    ' </dev/null
    install_official_skill
    if (( SVG_ACTIVE )); then
        curl -fsS --max-time 30 http://127.0.0.1:8188/object_info |
            jq -e 'has("UnlimitedSVGLoader") and has("UnlimitedSVGGenerate") and has("SaveSVGNode") and has("PreviewAny")' >/dev/null ||
            die "Unlimited-SVG nodes unavailable. Inspect ComfyUI logs."
        curl -fsS --max-time 30 http://127.0.0.1:8188/object_info/UnlimitedSVGLoader |
            jq -e --arg model "$SVG_MODEL" '.UnlimitedSVGLoader.input.required.model_name[1].options | index($model) != null' >/dev/null ||
            die "Unlimited-SVG checkpoint not visible to ComfyUI."
        log "Unlimited-SVG nodes and checkpoint verified."
    fi
    compose hermes run --rm -T hermes sh -c '
        /opt/hermes/.venv/bin/python \
            /opt/data/skills/creative/comfyui/scripts/check_deps.py \
            /opt/data/workflows/flux2-klein-api.json \
            --host http://comfyui:8188 --strict
    ' </dev/null
    if ! compose hermes run --rm -T hermes sh -c 'npx --yes skills@latest --version' </dev/null; then
        warn "Optional npx Skills CLI check failed (probably network). No extra skills installed."
    fi
    if (( SMOKE )); then
        # Execute real local text inference and a real ComfyUI workflow, sequentially.
        local payload
        payload='{"model":"Qwen3.5-9B-Q5_K_M","messages":[{"role":"user","content":"Reply with OK"}],"chat_template_kwargs":{"enable_thinking":false},"max_tokens":32,"temperature":0}'
        auth_curl --max-time 240 http://127.0.0.1:18434/v1/chat/completions \
            -H 'Content-Type: application/json' --data-binary "$payload" |
            jq -e '.choices[0].message.content | type == "string" and length > 0'
        compose hermes run --rm -T hermes sh -c '
            /opt/hermes/.venv/bin/python /opt/data/bin/generate-image.py \
                "A serene mountain cabin by a lake at sunrise, photorealistic" --seed 42
        ' </dev/null
        if (( SVG_ACTIVE )); then smoke_svg; fi
        # The live Internet tests depend on upstream websites and engines.
        if ! curl -fsS --max-time 90 --get http://127.0.0.1:18080/search \
            --data-urlencode 'q=llama.cpp GitHub' --data-urlencode 'format=json' |
            jq -e '.results | length > 0' >/dev/null; then
            warn "SearXNG request returned no results or upstream connectivity failed."
        fi
        if ! curl -fsS --max-time 120 http://127.0.0.1:3002/v2/scrape \
            -H 'Content-Type: application/json' \
            --data-binary '{"url":"https://example.com","formats":["markdown"],"onlyMainContent":true}' |
            jq -e '.success == true' >/dev/null; then
            warn "Firecrawl external scrape failed; inspect network/TLS and container logs."
        fi
    fi
}

record_installation() {
    local module tmp
    tmp=$(mktemp "$ROOT/.images.XXXXXX")
    {
        printf '# LocalEnv image references — %s UTC\n' "$(date -u +%FT%TZ)"
        printf '# Registry image bases are digest-pinned; local builds are recorded separately.\n'
        for module in "${MODULES[@]}"; do
            printf '\n[%s]\n' "$module"
            compose "$module" config --images
        done
        if (( SVG_ACTIVE )); then
            printf '\n[unlimited-svg]\n'
            printf '# Base: %s\n' "$(awk '/^FROM / {print $2; exit}' "$ROOT/comfyui/Dockerfile.unlimited-svg")"
            printf '# Local image ID: %s\n' "$(docker image inspect "$(compose comfyui config --format json | jq -er '.services.comfyui.image')" --format '{{.Id}}')"
            printf '# Node revision: %s\n# Model revision: %s\n# Model SHA256: %s\n' "$SVG_NODE_REV" "$SVG_MODEL_REV" "$SVG_SHA"
        fi
    } > "$tmp" || { rm -f "$tmp"; die "Cannot record image references."; }
    mv -f -- "$tmp" "$ROOT/images.lock"
    log "Image references recorded in $ROOT/images.lock."
}

main() {
    parse_args "$@"
    if (( PLAN )); then
        usage
        printf '\nMode: %s\nRoot: %s\nModules: %s\n' "$MODE" "$ROOT" "${MODULES[*]}"
        printf 'Existing Compose/config/model files are preserved. Only fresh modules resolve releases.\n'
        if (( TRANSLATOR )); then
            printf 'Translator: optional, tested digest, Hy-MT3 Q5_K_M, local API, 127.0.0.1:17860.\n'
            printf 'A missing translation preset is added with a backup; running llama.cpp is never restarted automatically.\n'
            printf 'Install translate-book CLI and five English-to-Turkish profiles without overwriting existing files.\n'
        fi
        if (( TRANSLATOR_ONLY )); then
            printf 'Translator-only: no other modules are installed or upgraded.\n'
            return
        fi
        if (( SVG )); then
            printf 'Unlimited-SVG: enabled on fresh ComfyUI; existing PNG-only projects are not migrated.\n'
        else
            printf 'Unlimited-SVG: skipped (existing SVG installations are not removed).\n'
        fi
        return
    fi
    if (( TRANSLATOR_ONLY )); then
        preflight_translator_only
        setup_translator
        start_translator
        log "Translator installation and basic verification complete."
        return
    fi
    preflight
    setup_llama
    if (( TRANSLATOR )); then
        setup_translator
    fi
    setup_searxng
    setup_firecrawl
    setup_comfy
    setup_svg
    setup_hermes
    start_services
    record_installation
    verify_services
    log "LocalEnv installation and basic verification complete."
    log "Open Hermes: cd ~/.localenv/hermes && docker compose run --rm hermes chat"
    log "ComfyUI: http://127.0.0.1:8188 | SearXNG: http://127.0.0.1:18080"
}

# Keep the entry point at the end, so a truncated curl stream does not start installation.
trap 'printf "[LocalEnv] Installation stopped (line %s). Check the messages above; existing model and book files were not overwritten.\n" "$LINENO" >&2' ERR
main "$@"
