# LocalEnv

**English** | [Türkçe](README.tr.md)

A modular, Docker Compose-based local AI environment. Hermes Agent uses llama.cpp for language and vision models, ComfyUI for image generation and raster-to-SVG conversion, faster-whisper for speech recognition, and Piper for Turkish text-to-speech. SearXNG and Firecrawl provide self-hosted web tools.

## Requirements

- Windows 11 + WSL2 (Ubuntu, x86_64) or a compatible x86_64 Linux distribution.
- A working Docker Engine / Docker Desktop and Docker Compose v2.30 or later, with NVIDIA GPU access.
- `curl`, `jq`, `openssl`, `python3`, git (unless using `--no-svg`), and standard Linux utilities.
- Reference hardware: RTX 5060 Laptop GPU (8 GB VRAM), Intel i7-13620H, 32 GB RAM. WSL had access to approximately 23 GiB of RAM in the reference environment.
- Models require approximately 19 GiB of storage with Unlimited-SVG (17 GiB without it), excluding Docker images and build layers. At least 60 GiB of actual free disk space is recommended to get started; check Docker's available disk space separately.

Docker Desktop, WSL, and the NVIDIA driver must already be installed. The script does not install or modify these system components. If any Linux utilities are missing:

```bash
sudo apt install curl jq openssl python3 git util-linux coreutils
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

Unlimited-SVG is included by default on a fresh installation. To keep only raster image generation:

```bash
bash install.sh --tested --no-svg
```

To also test real language model inference, PNG generation, SVG conversion (if enabled), and external web connectivity after installation (when no Hermes or ComfyUI tasks are running):

```bash
bash install.sh --tested --smoke-test
```

For a publicly accessible repository, the installer can also be run with a single command:

```bash
curl -fsSL https://raw.githubusercontent.com/cvnertnc/localenv/main/install.sh | bash
```

This command requires public access to the repository; for a private repository, use an authenticated Git clone and run the downloaded script. On the first run, it is safer to download and inspect the script before executing it. Installing the official ComfyUI skill may require a security scan or confirmation; review the result before approving. The script does not bypass security scans.

### Version policy

| Component | Default selection on a new installation |
|---|---|
| llama.cpp | The `full-cuda13` Docker tag associated with the latest stable GitHub release |
| Hermes | The Docker tag associated with the latest stable GitHub release |
| ComfyUI | The latest stable release tag of thelastblt/comfyui-docker |
| Firecrawl | API, Playwright, and NUQ PostgreSQL together, if the same stable release tag exists for all three |
| SearXNG | Pinned, tested image (rolling release distribution) |
| Redis and RabbitMQ | Pinned images tested with Firecrawl |
| Translator (optional) | Pinned, tested PDFMathTranslate Next / BabelDOC image |

If a corresponding release Docker tag is unavailable or cannot be pulled, the script uses the relevant tested digest and prints a warning. The three Firecrawl images are selected as a group; images from different releases are not mixed. A rolling `latest` tag is never used on its own. The ComfyUI version follows the Docker package's release schedule.

Registry images in newly generated Compose files are pinned by SHA256 digest. Unlimited-SVG uses a locally built ComfyUI image derived from the selected pinned base; the Dockerfile adds GCC, libc and matching Python development headers for Triton. The package versions come from the base distribution repositories, so the local build is not guaranteed to be byte-for-byte reproducible. The `~/.localenv/images.lock` file records the Compose image references. The `--tested` mode uses the images employed in this project as of December 25, 2026. Unlimited-SVG was tested with those images on December 26, 2026. The script contains the digests for Hermes v1.0.7, ComfyUI Docker v2.3.0 (ComfyUI v0.49.0), and the other components.

Re-running the installer does not modify existing Compose or configuration files, personal data, or models (the explicitly enabled Translator may append a missing preset with a backup); it does not upgrade existing image references either. Upgrading an existing module to a new release should be a separate, controlled operation. If a SHA256 checksum does not match, the existing model is not overwritten. Interrupted model downloads can resume from their `.part` files.

The SVG custom node is pinned to Git commit `13ba5e52b2fc2dff2ac1ff94b66ae64bc04c4f7f`; the 2.18 GiB W4A8 checkpoint is pinned to model revision `7b6f662db9b2826f0ce59cd743895c3e79191628` and verified by SHA256. The local image ID, base digest, and SVG revisions are recorded in `images.lock` when SVG is enabled. The installer does not automatically migrate existing PNG-only ComfyUI installations. An existing compatible manual SVG installation is preserved. `--no-svg` never removes existing SVG files or switches the existing image.

## Optional local PDF Translator

PDFMathTranslate Next / BabelDOC uses the existing local llama.cpp server and a separate Hy-MT3-7B Q5_K_M translation preset. It is opt-in: the default installation remains unchanged. Translation inference uses the GPU through llama.cpp; the Translator container itself uses CPU resources for document processing.

For a full installation with Translator:

```bash
bash install.sh --tested --with-translator
```

For an existing installation with a running llama.cpp service, add or verify only Translator:

```bash
bash install.sh --translator-only --plan
bash install.sh --translator-only
```

The Translator image is pinned to the user-tested PDFMathTranslate Next 2.10.2 / BabelDOC v0.7.1 image digest in both modes. The Hy-MT3 quantization is pinned to [Xylolabs revision 582cf419](https://huggingface.co/Xylolabs/Hy-MT3-7B-GGUF/commit/582cf419e80eff08b50cc0971a43bf3acf75cd79) and verified by SHA256. The model requires approximately 5.37 GB of additional disk space, excluding the image and caches. An existing checkpoint with a different checksum is preserved and the installer stops.

The optional installer adds a missing named translation preset to `llama.cpp/presets.ini` only after backing up the original. If the preset already exists, it is kept unchanged. The installer does not restart or recreate running llama.cpp or Translator containers; existing Compose files and caches are preserved. If llama.cpp does not expose the preset yet, finish any active jobs, restart the llama.cpp service manually, and rerun the Translator installation:

```bash
cd ~/.localenv/llama.cpp
docker compose restart llama-cpp
```

Open [http://127.0.0.1:17860](http://127.0.0.1:17860). Place books in `~/.localenv/translator/books/input/`; the output folder is `books/output/`. A read-only mount supplies the existing llama.cpp API key. Fresh configurations expose only the local OpenAI-compatible provider and bind the web interface to localhost. No upstream source-code patches are needed.

The first setup needs network access for the image, model, and any document-processing assets not yet cached. After those assets are available, translation uses the local model without an external inference API. PDF layout and mathematical expressions may still contain errors; check the bilingual output against the original. The installer successfully verified the existing reference-machine Translator installation and exact model checksum. A fresh generated Compose installation still needs an end-to-end Docker/WSL test.

### Book translation CLI

With Translator running, put the source PDF in `~/.localenv/translator/books/input/`. The installer creates a `translate-book` command in `~/.local/bin/` (or use `~/.localenv/translator/translate-book` directly if that directory is not on PATH). Existing commands, files and user-edited profiles are not overwritten.

```bash
translate-book --list-profiles
translate-book active-calculus.pdf --profile active-calculus --pages 34-35 --plan
translate-book active-calculus.pdf --profile active-calculus --pages 34-35 --output-name calculus-sample
translate-book calculus.pdf --profile math-en-tr
translate-book technical-book.pdf --profile technical-en-tr
```

| Profile | Intended use |
|---|---|
| `general-en-tr` (default) | General English books |
| `academic-en-tr` | Academic and scientific texts |
| `technical-en-tr` | Technical texts and programming documentation |
| `math-en-tr` | Mathematical texts, with the tested split threshold, minimum text length and formula font pattern |
| `active-calculus` | The same mathematical settings plus the explicit metadata-only font rename for this specific PDF |

The profiles are TOML files under `books/.localenv/profiles/`; previously created native PDF2zh profiles under `books/input/.profiles/` are not changed. Only the Active Calculus profile enables its font-name preparation recipe. General, academic and technical profiles are starting presets, not yet validated for all book types.

- `--pages 34-35,53` selects **physical PDF page numbers**, one-based and in strictly increasing order. Subset preparation preserves the selected page content, and remaps internal bookmarks; original page labels and links to excluded pages are not restored.
- `--plan` inspects the selection and creates no files or model requests.
- `--prepare-only` copies/prepares and validates the PDF without translation. It creates an output directory, so use a different output name for the later translation.
- `--part-size 50` is the default maximum pages per internal PDF2zh part; the tested engine requires at least 50.
- `--bookmarks translate` (default) restores internal English bookmarks and additionally translates their titles using the local Hy-MT3 model. `keep` restores English titles only; `none` skips bookmark postprocessing. Invalid or failed title translations fall back to the original, and the result reports these warnings. Page destinations/hierarchy are preserved; exact zoom, external bookmarks and other advanced bookmark actions are not copied.
- A CLI job acquires a local lock to prevent overlapping CLI book jobs. Do not run simultaneous GUI translations or other GPU jobs. The tool never restarts services.

The tool creates a new directory under `books/output/` for each run, refuses overwrites, retains the prepared PDF, translation log and effective non-secret configuration, and creates the original mono and side-by-side dual PDFs. If internal bookmarks exist, it also creates an English-bookmarked mono and, by default, a Turkish-title mono; it creates an English-bookmarked dual copy only if the underlying output did not already have the expected internal bookmarks. `result.json` records the original page mapping, output names and warnings. A full file without a preparation recipe is copied byte for byte; subsets and the Active Calculus metadata recipe are verified by source text and pixels at 2× rendering scale before translation.

Structural validation checks opening, page counts, side-by-side geometry and extracted text consistency; warnings are reported separately from translation quality. It cannot prove that translated mathematical expressions or wording are correct. For scanned/image-only PDFs, the tool reports the lack of extractable text but does not automatically enable OCR. Inference after image, model and asset setup uses only the fixed local API endpoint. No upstream projects are modified. The original PDF, raw outputs and existing runs are preserved; generated CLI/profile files are not silently replaced on reinstall.

## Architecture

```text
~/.localenv/
├── llama.cpp/       # GPU, Qwen3.5-9B-Q5_K_M, BF16 mmproj
├── hermes/          # Hermes config, memory, STT, TTS, skills
├── searxng/         # Local search server
├── firecrawl/       # API, Playwright, PostgreSQL, Redis, RabbitMQ
├── comfyui/         # GPU, FLUX.2 Klein 4B FP8 + Unlimited-SVG
├── translator/      # Optional local PDF translation, books and profiles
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
| Translator (optional) | `http://translator:7860` | `http://127.0.0.1:17860` |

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
- Local FLUX.2 Klein 4B FP8, a 512×512 test workflow, and 4 sampling steps. Unlimited-SVG hybrid W4A8 for raster-to-vector conversion on the same ComfyUI service.
- Only built-in skills and the official ComfyUI skill. The Vercel Skills CLI version is checked; no additional skills are installed.
- Shared metrics telemetry and lazy installation are disabled. Cloud image generation toolsets are disabled in newly generated configurations.

No patches are applied to the Hermes source code. Local image generation uses `SOUL.md`, a workflow, and a small Python helper script. The helper unloads the LLM from GPU memory, executes the ComfyUI workflow, and unloads the image models when finished. The LLM is automatically loaded again on the next request. This coordination applies only to requests using the helper; avoid running independent ComfyUI and LLM tasks simultaneously.

Example Hermes prompt:

> Generate a photorealistic image of a modern house by the sea at sunset. Tell me the path to the generated file.

Images are saved in `~/.localenv/hermes/data/generated-images/`.

### Raster-to-SVG conversion

Place a PNG, JPEG or WebP file in the Hermes data directory (mounted as `/opt/data`). For example:

> Convert the image named vision-test.png in the /opt/data directory into an editable SVG using our local infrastructure. Tell me the output path.

SVG files are saved in `~/.localenv/hermes/data/generated-svg/`. Both helpers share the same GPU coordination lock. The SVG helper uploads the raster image to ComfyUI, runs the pinned workflow, validates the generated SVG and releases the model memory. It does not require another service.

You can run the helper directly, too:

```bash
cd ~/.localenv/hermes
docker compose run --rm hermes /opt/hermes/.venv/bin/python /opt/data/bin/generate-svg.py /opt/data/vision-test.png
```

The default conversion uses a 1024-pixel model input setting and a 4096-token generation limit. More complex images may take longer or require different settings. Only basic vectorization was tested; optional rendering and best-of-N scoring dependencies are not installed. Existing `SOUL.md` files are preserved; if the SVG instruction is missing, review and manually add the `## LocalEnv SVG Vectorization` section from `install.sh` before using natural-language SVG requests.

## Verification

```bash
docker compose ls -a
docker ps
nvidia-smi
curl -fsS http://127.0.0.1:18434/health
curl -fsS http://127.0.0.1:8188/system_stats | jq '.system'
```

Open a new Hermes session to test text responses, terminal commands, web_search, web_extract, browser_exec, vision_analyze, TTS, local image generation, and raster-to-SVG conversion separately. STT should be tested with faster-whisper using a real audio file; the standard installation only checks dependencies and files.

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

The individual components, including basic SVG generation through Hermes and PNG generation after the ComfyUI image change, were installed and tested on the reference system. The new Compose files, model checksum list, and installation flow generated by this script have been checked using static validation and mocked dependency tests. A clean, end-to-end installation in a fresh Docker/WSL environment has not yet been tested. Future stable releases may introduce incompatible changes; the `--tested` mode reduces this risk.

## Upstream projects

- [llama.cpp](https://github.com/ggml-org/llama.cpp)
- [Hermes Agent](https://github.com/NousResearch/hermes-agent)
- [SearXNG](https://github.com/searxng/searxng)
- [Firecrawl](https://github.com/firecrawl/firecrawl)
- [ComfyUI](https://github.com/Comfy-Org/ComfyUI) and [ComfyUI Docker](https://github.com/thelastblt/comfyui-docker)
- [Unlimited-SVG](https://github.com/baidu/Unlimited-SVG), [ComfyUI custom node](https://github.com/NidAll/ComfyUI-Unlimited-SVG) and [checkpoint](https://huggingface.co/NidAll/Unlimited-SVG-ComfyUI)
- [PDFMathTranslate Next](https://github.com/PDFMathTranslate-next/PDFMathTranslate-next), [BabelDOC](https://github.com/funstory-ai/BabelDOC), [Hy-MT3](https://huggingface.co/tencent/Hy-MT3-7B), and [Xylolabs GGUF](https://huggingface.co/Xylolabs/Hy-MT3-7B-GGUF)
- [faster-whisper](https://github.com/SYSTRAN/faster-whisper)
- [Piper voices](https://huggingface.co/rhasspy/piper-voices)

Each upstream project and model is subject to its own license and applicable terms of use.
