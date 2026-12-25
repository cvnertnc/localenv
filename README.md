# LocalEnv

**English** | [Türkçe](README.tr.md)

A modular, Docker Compose-based local AI environment. Hermes Agent uses llama.cpp for language and vision models, ComfyUI for image generation, faster-whisper for speech recognition, and Piper for Turkish text-to-speech. SearXNG and Firecrawl provide self-hosted web tools.

## Requirements

- Windows 11 + WSL2 (Ubuntu, x86_64) or a compatible x86_64 Linux distribution.
- A working Docker Engine / Docker Desktop and Docker Compose v2.30 or later, with NVIDIA GPU access.
- `curl`, `jq`, `openssl`, `python3`, and standard Linux utilities.
- Reference hardware: RTX 5060 Laptop GPU (8 GB VRAM), Intel i7-13620H, 32 GB RAM. WSL had access to approximately 23 GiB of RAM in the reference environment.
- Models require approximately 17 GiB of storage, excluding Docker images. At least 60 GiB of actual free disk space is recommended to get started; check Docker's available disk space separately.

Docker Desktop, WSL, and the NVIDIA driver must already be installed. The script does not install or modify these system components. If any Linux utilities are missing:

```bash
sudo apt install curl jq openssl python3 util-linux coreutils
```

## Installation

First, preview what the script will do:

```bash
bash install.sh --plan
```

Run as your regular user; do not use `sudo`.

```bash
bash install.sh
```

To use the tested images:

```bash
bash install.sh --tested
```

To also test real language model inference, image generation, and external web connectivity after installation (when no Hermes or ComfyUI tasks are running):

```bash
bash install.sh --tested --smoke-test
```

Once the GitHub repository is published, install with a single command:

```bash
curl -fsSL https://raw.githubusercontent.com/cvnertnc/localenv/main/install.sh | bash
```

The repository URL has not yet been verified as a published source. On the first run, it is safer to download and inspect the script before executing it. Installing the official ComfyUI skill may require a security scan or confirmation; review the result before approving. The script does not bypass security scans.

### Version policy

| Component | Default selection on a new installation |
|---|---|
| llama.cpp | The `full-cuda13` Docker tag associated with the latest stable GitHub release |
| Hermes | The Docker tag associated with the latest stable GitHub release |
| ComfyUI | The latest stable release tag of thelastblt/comfyui-docker |
| Firecrawl | API, Playwright, and NUQ PostgreSQL together, if the same stable release tag exists for all three |
| SearXNG | Pinned, tested image (rolling release distribution) |
| Redis and RabbitMQ | Pinned images tested with Firecrawl |

If a corresponding release Docker tag is unavailable or cannot be pulled, the script uses the relevant tested digest and prints a warning. The three Firecrawl images are selected as a group; images from different releases are not mixed. A rolling `latest` tag is never used on its own. The ComfyUI version follows the Docker package's release schedule.

All images in newly generated Compose files are pinned by SHA256 digest. The `~/.localenv/images.lock` file records the Compose image references. The `--tested` mode uses the images employed in this project as of December 25, 2026. The script contains the digests for Hermes v1.0.7, ComfyUI Docker v2.3.0 (ComfyUI v0.49.0), and the other components.

Re-running the installer does not modify existing Compose or configuration files, personal data, or models; it does not upgrade existing image references either. Upgrading an existing module to a new release should be a separate, controlled operation. If a SHA256 checksum does not match, the existing model is not overwritten. Interrupted model downloads can resume from their `.part` files.

## Architecture

```text
~/.localenv/
├── llama.cpp/       # GPU, Qwen3.5-9B-Q5_K_M, BF16 mmproj
├── hermes/          # Hermes config, memory, STT, TTS, skills
├── searxng/         # Local search server
├── firecrawl/       # API, Playwright, PostgreSQL, Redis, RabbitMQ
├── comfyui/         # GPU, FLUX.2 Klein 4B FP8
└── images.lock     # Installed Compose image references
```

Each module has its own Compose project. Services communicate over the shared `localenv` bridge network. Firecrawl's database and supporting services also use a separate `backend` network.

| Service | Docker network | Host access |
|---|---|---|
| llama.cpp | `http://llama-cpp:18434/v1` | `http://127.0.0.1:18434` |
| SearXNG | `http://searxng:8080` | `http://127.0.0.1:18080` |
| Firecrawl | `http://firecrawl:3002` | `http://127.0.0.1:3002` |
| ComfyUI | `http://comfyui:8188` | `http://127.0.0.1:8188` |
| Hermes | CLI | No host port by default |

llama.cpp, SearXNG, Firecrawl, and ComfyUI start in the background. The Hermes Gateway does not start automatically. Launch Hermes through its CLI whenever needed.

## Using Hermes

```bash
cd ~/.localenv/hermes
docker compose run --rm hermes chat
```

Default configuration:

- Qwen3.5-9B-Q5_K_M, 65,536-token context; q8_0 KV cache, Flash Attention, and automatic GPU layer selection.
- A 24,000-token context compression threshold, compression using the main local model, a 900-second auxiliary timeout, and a 1,200-second total context processing time limit.
- SearXNG web search, Firecrawl web extraction, and built-in headless Chromium.
- Local image analysis using a BF16 vision projector.
- Multilingual faster-whisper small with automatic language detection; Piper `tr_TR-dfki-medium` for Turkish text-to-speech. Voice cloning is outside the scope of this release.
- Local FLUX.2 Klein 4B FP8, a 512×512 test workflow, and 4 sampling steps.
- Only built-in skills and the official ComfyUI skill. The Vercel Skills CLI version is checked; no additional skills are installed.
- Shared metrics telemetry and lazy installation are disabled. Cloud image generation toolsets are disabled in newly generated configurations.

No patches are applied to the Hermes source code. Local image generation uses `SOUL.md`, a workflow, and a small Python helper script. The helper unloads the LLM from GPU memory, executes the ComfyUI workflow, and unloads the image models when finished. The LLM is automatically loaded again on the next request. This coordination applies only to requests using the helper; avoid running independent ComfyUI and LLM tasks simultaneously.

Example Hermes prompt:

> Generate a photorealistic image of a modern house by the sea at sunset. Tell me the path to the generated file.

Images are saved in `~/.localenv/hermes/data/generated-images/`.

## Verification

```bash
docker compose ls -a
docker ps
nvidia-smi
curl -fsS http://127.0.0.1:18434/health
curl -fsS http://127.0.0.1:8188/system_stats | jq '.system'
```

Open a new Hermes session to test text responses, terminal commands, web_search, web_extract, browser_exec, vision_analyze, TTS, and local image generation separately. STT should be tested with faster-whisper using a real audio file; the standard installation only checks dependencies and files.

Service logs:

```bash
cd ~/.localenv/comfyui
docker compose logs --tail=100
```

If the model directories are created with root ownership when ComfyUI starts for the first time, and downloads fail with a permission error, fix the ownership of this directory only:

```bash
sudo chown -R "$(id -u):$(id -g)" ~/.localenv/comfyui/data/models
```

If TLS errors occur, do not disable certificate verification; investigate the WSL and Docker network and CA configuration instead.

## Data, security, and portability

The API key and other secret values are randomly generated during a new installation and are not added to the repository. Host ports are restricted to the loopback interface. This does not mean containers with access to the same Docker network are automatically isolated from one another. Do not expose the services to untrusted networks.

No paid cloud API is configured for local inference, speech, or image generation. The initial installation requires internet access to download images and models; SearXNG and Firecrawl also access external websites. This is not a completely offline or network-isolated setup.

The primary directory to back up is `~/.localenv`. It may contain secret keys, so store backups securely and do not upload them to GitHub. If Firecrawl services use anonymous data volumes created by Docker, back them up separately. The installer is not a data backup and cannot restore deleted history.

## Scope of verification

The individual components were installed and tested on the reference system. The new Compose files, model checksum list, and installation flow generated by this script have been checked using static validation and mocked dependency tests. A clean, end-to-end installation in a fresh Docker/WSL environment has not yet been tested. Future stable releases may introduce incompatible changes; the `--tested` mode reduces this risk.

## Upstream projects

- [llama.cpp](https://github.com/ggml-org/llama.cpp)
- [Hermes Agent](https://github.com/NousResearch/hermes-agent)
- [SearXNG](https://github.com/searxng/searxng)
- [Firecrawl](https://github.com/firecrawl/firecrawl)
- [ComfyUI](https://github.com/Comfy-Org/ComfyUI) and [ComfyUI Docker](https://github.com/thelastblt/comfyui-docker)
- [faster-whisper](https://github.com/SYSTRAN/faster-whisper)
- [Piper voices](https://huggingface.co/rhasspy/piper-voices)

Each upstream project and model is subject to its own license and applicable terms of use.
