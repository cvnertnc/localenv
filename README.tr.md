# LocalEnv

[English](README.md) | **Türkçe**

Docker Compose tabanlı, modüler yerel yapay zekâ ortamı. Hermes Agent, dil ve görsel analiz modellerini llama.cpp üzerinden, görsel üretimini ve raster görsellerin SVG dönüşümünü ComfyUI üzerinden, konuşma tanımayı faster-whisper ve Türkçe seslendirmeyi Piper üzerinden gerçekleştirir. SearXNG ve Firecrawl yerel web araçlarını sağlar.

## Gereksinimler

- Windows 11 + WSL2 (Ubuntu, x86_64) veya uyumlu Linux x86_64.
- Çalışan Docker Engine / Docker Desktop ve Docker Compose v2.30 veya daha yeni sürüm; NVIDIA GPU erişimi.
- `curl`, `jq`, `openssl`, `python3` `git` (`--no-svg` kullanılmıyorsa) ve standart Linux komutları.
- Referans donanım: RTX 5060 Laptop GPU (8 GB VRAM), Intel i7-13620H, 32 GB RAM. Referans ortamda WSL yaklaşık 23 GiB RAM görüyordu.
- Modeller Unlimited-SVG ile yaklaşık 19 GiB, onsuz yaklaşık 17 GiB tutar. Docker imajları ve derleme katmanları buna dahil değildir. Başlangıç için 60 GiB veya daha fazla gerçek boş disk alanı önerilir; Docker'ın disk alanını ayrıca kontrol edin.

Docker Desktop, WSL ve NVIDIA sürücüsü önceden kurulmuş olmalıdır. Betik bunları işletim sistemine kurmaz veya değiştirmez. Eksik Linux yardımcı araçları varsa:

```bash
sudo apt install curl jq openssl python3 git util-linux coreutils
```

## Kurulum

Önce betiğin ne yapacağını görün:

```bash
bash install.sh --plan
```

Normal kullanıcı olarak çalıştırın; `sudo` kullanmayın.

```bash
bash install.sh
```

Test edilmiş imajları tercih etmek için:

```bash
bash install.sh --tested
```

Temiz kurulumda Unlimited-SVG varsayılan olarak dahildir. Yalnızca raster görsel üretimi için:

```bash
bash install.sh --tested --no-svg
```

Kurulum sonunda gerçek dil modeli isteği, PNG üretimi, SVG dönüşümü (etkinse) ve dış web bağlantısı denemelerini de yapmak için (aktif Hermes/ComfyUI görevleri yokken):

```bash
bash install.sh --tested --smoke-test
```

Herkese açık bir GitHub deposu için tek komutlu kullanım:

```bash
curl -fsSL https://raw.githubusercontent.com/cvnertnc/localenv/main/install.sh | bash
```

Bu komut deponun herkese açık olmasını gerektirir. Özel depolarda kimlik doğrulamalı Git clone ile indirilen betiği çalıştırın. İlk çalıştırmada betiği indirip incelemek daha güvenlidir. Resmî ComfyUI skill kurulumu bir güvenlik taraması/onay isteyebilir; incelemeden onaylamayın. Betik güvenlik taramasını atlamaz.

### Sürüm politikası

| Bileşen | Yeni kurulumda varsayılan seçim |
|---|---|
| llama.cpp | GitHub latest stable release ile ilişkili `full-cuda13` Docker etiketi |
| Hermes | GitHub latest stable release ile ilişkili Docker etiketi |
| ComfyUI | thelastblt/comfyui-docker projesinin latest stable release etiketi |
| Firecrawl | API, Playwright ve NUQ PostgreSQL için aynı stable release etiketi bulunursa birlikte |
| SearXNG | Sabitlenmiş test edilmiş imaj (rolling dağıtım) |
| Redis ve RabbitMQ | Firecrawl ile test edilmiş sabitlenmiş imajlar |

Release'e karşılık gelen Docker etiketi yoksa veya çekilemiyorsa ilgili test edilmiş digest kullanılır ve uyarı yazdırılır. Firecrawl üçlü imaj grubu birlikte seçilir; farklı release imajları karıştırılmaz. Rolling `latest` etiketi tek başına çalıştırılmaz. ComfyUI sürümü, Docker paketinin yayın takvimine bağlıdır.

Yeni Compose dosyalarındaki registry imajları SHA256 digest ile sabitlenir. Unlimited-SVG, seçilen sabitlenmiş ComfyUI tabanından yerel olarak oluşturulan imajı kullanır; Dockerfile Triton için GCC, libc ve uyumlu Python geliştirme başlıklarını ekler. Paketler taban dağıtımın depolarından alındığından yerel imajın bayt düzeyinde aynı şekilde oluşması garanti edilmez. `~/.localenv/images.lock` dosyası Compose imaj referanslarını kaydeder. `--tested` modu, bu projede 25 Aralık 2026 itibarıyla kullanılan imajları esas alır. Unlimited-SVG bu imajlarla 26 Aralık 2026 tarihinde test edildi. Bu moddaki Hermes v1.0.7, ComfyUI Docker v2.3.0 (ComfyUI v0.49.0) ve diğer bileşenlerin digest'leri betikte yer alır.

Yeniden çalıştırma var olan Compose/config dosyalarını, kişisel verileri ve modelleri değiştirmez (açıkça etkinleştirilen Translator eksik preset’i yedek alarak ekleyebilir); mevcut imaj referanslarını da yükseltmez. Var olan bir modülün yeni release'e yükseltilmesi ayrı, kontrollü bir işlem olmalıdır. SHA256 uyuşmazlığında modelin üzerine yazılmaz. Kesintiye uğrayan model indirmeleri `.part` dosyasıyla devam edebilir.

SVG custom node'u `13ba5e52b2fc2dff2ac1ff94b66ae64bc04c4f7f` Git commit'ine; 2,18 GiB boyutundaki W4A8 model ise `7b6f662db9b2826f0ce59cd743895c3e79191628` revizyonuna sabitlenir ve SHA256 ile doğrulanır. SVG etkinse yerel imaj ID'si, taban digest'i ve SVG revizyonları `images.lock` dosyasına kaydedilir. Mevcut yalnızca PNG destekli ComfyUI kurulumları otomatik olarak SVG'ye geçirilmez. Uyumlu, önceden elle kurulmuş SVG ortamı korunur. `--no-svg` mevcut SVG dosyalarını silmez veya imajı değiştirmez.

## İsteğe bağlı yerel PDF Translator

PDFMathTranslate Next / BabelDOC, mevcut yerel llama.cpp sunucusunu ve ayrı Hy-MT3-7B Q5_K_M çeviri preset'ini kullanır. Modül isteğe bağlıdır; varsayılan kurulum değişmez. Model çıkarımı llama.cpp üzerinden GPU'da, belge işleme ise Translator container'ında CPU üzerinde çalışır.

Translator ile birlikte tam kurulum:

```bash
bash install.sh --tested --with-translator
```

Çalışan bir llama.cpp servisine sahip mevcut LocalEnv kurulumunda yalnızca Translator'ı eklemek veya doğrulamak için:

```bash
bash install.sh --translator-only --plan
bash install.sh --translator-only
```

Translator imajı her iki modda da kullanıcının test ettiği PDFMathTranslate Next 2.10.2 / BabelDOC v0.7.1 digest'ine sabitlenmiştir. Hy-MT3 quantization dosyası [Xylolabs 582cf419 revizyonuna](https://huggingface.co/Xylolabs/Hy-MT3-7B-GGUF/commit/582cf419e80eff08b50cc0971a43bf3acf75cd79) sabitlenir ve SHA256 ile doğrulanır. Model ek olarak yaklaşık 5,37 GB disk alanı gerektirir; imaj ve önbellekler buna dahil değildir. Farklı SHA256 değerine sahip mevcut model korunur ve kurulum durur.

İsteğe bağlı kurucu, eksik çeviri preset'ini `llama.cpp/presets.ini` dosyasına yalnızca orijinalini yedekledikten sonra ekler. Preset zaten varsa değişmeden korunur. Kurucu çalışan llama.cpp veya Translator container'larını yeniden başlatmaz/oluşturmaz; mevcut Compose dosyaları ve önbellekler korunur. llama.cpp henüz preset'i sunmuyorsa, aktif işler tamamlandıktan sonra llama.cpp servisini elle yeniden başlatın ve Translator kurulumunu tekrarlayın:

```bash
cd ~/.localenv/llama.cpp
docker compose restart llama-cpp
```

Web arayüzü: [http://127.0.0.1:17860](http://127.0.0.1:17860). Kitaplar `~/.localenv/translator/books/input/`, çıktılar `books/output/` dizininde bulunur. Mevcut llama.cpp API anahtarı salt okunur olarak bağlanır. Yeni yapılandırmalar yalnızca yerel OpenAI uyumlu sağlayıcıyı etkinleştirir ve web arayüzünü localhost'a bağlar. Upstream kaynak kodlarına yama gerekmez.

İlk kurulum imaj, model ve önbellekte bulunmayan belge işleme varlıkları için internet gerektirir. Bu varlıklar hazır olduğunda çeviri harici çıkarım API'si olmadan yerel modelle yapılır. Matematiksel ifadelerde ve PDF düzeninde hata kalabilir; çift dilli çıktıyı orijinaliyle karşılaştırın. Mevcut referans bilgisayardaki Translator kurulumu ve modelin SHA256 değeri yeni kurucuyla başarıyla doğrulanmıştır. Kurucunun ürettiği Compose dosyasının yeni bir Docker/WSL ortamında uçtan uca testi henüz yapılmamıştır.

### Kitap çeviri CLI aracı

Translator çalışırken kaynak PDF'yi `~/.localenv/translator/books/input/` dizinine koyun. Kurucu `~/.local/bin/` altında `translate-book` komutunu oluşturur (bu dizin PATH'te değilse doğrudan `~/.localenv/translator/translate-book` kullanın). Mevcut komutların, dosyaların ve kullanıcı tarafından düzenlenen profillerin üzerine yazılmaz.

```bash
translate-book --list-profiles
translate-book active-calculus.pdf --profile active-calculus --pages 34-35 --plan
translate-book active-calculus.pdf --profile active-calculus --pages 34-35 --output-name calculus-sample
translate-book calculus.pdf --profile math-en-tr
translate-book technical-book.pdf --profile technical-en-tr
```

| Profil | Kullanım amacı |
|---|---|
| `general-en-tr` (varsayılan) | Genel İngilizce kitaplar |
| `academic-en-tr` | Akademik ve bilimsel metinler |
| `technical-en-tr` | Teknik metinler ve programlama belgeleri |
| `math-en-tr` | Test edilen satır ayırma eşiği, minimum metin uzunluğu ve formül font kalıbıyla matematik metinleri |
| `active-calculus` | Aynı matematik ayarları ve yalnızca bu PDF'ye özgü font metadata yeniden adlandırması |

Profiller `books/.localenv/profiles/` altında TOML dosyalarıdır. Önceden `books/input/.profiles/` altında oluşturulmuş native PDF2zh profilleri değiştirilmez. Active Calculus font düzenlemesi yalnızca `active-calculus` profiliyle etkinleşir. Genel, akademik ve teknik profiller başlangıç ayarlarıdır; henüz tüm kitap türlerinde doğrulanmamıştır.

- `--pages 34-35,53`, 1'den başlayan **fiziksel PDF sayfalarını** artan sırayla seçer. Alt kümede seçili sayfa içeriği korunur ve iç yer imleri yeniden eşlenir; orijinal sayfa etiketleri ve dışarıda bırakılan sayfalara bağlantılar geri yüklenmez.
- `--plan` seçimi inceler, hiçbir dosya oluşturmaz ve model isteği göndermez.
- `--prepare-only` çeviri yapmadan PDF'yi hazırlar ve doğrular. Çıktı dizini oluşturduğu için sonraki çeviride farklı bir çıktı adı kullanın.
- `--part-size 50` varsayılan PDF2zh parça sayfa sınırıdır; test edilen sürüm en az 50 gerektirir.
- `--bookmarks translate` (varsayılan) iç yer imlerini İngilizce olarak geri yükler ve ayrıca yerel Hy-MT3 modeliyle Türkçe başlıklarını üretir. `keep` yalnızca orijinal başlıkları geri yükler; `none` son işlemeyi atlar. Başarısız veya geçersiz başlık çevirileri İngilizceye geri döner, sonuçta uyarı raporlanır. Sayfa hedefleri ve hiyerarşi korunur; zoom, harici yer imleri ve gelişmiş yer imi eylemleri kopyalanmaz.
- Yerel CLI kilidi eşzamanlı CLI kitap işlerini engeller. Aynı anda GUI çevirisi veya başka GPU işi çalıştırmayın. Araç servisleri yeniden başlatmaz.

Her çalışma `books/output/` altında yeni bir dizin oluşturur, üzerine yazmayı reddeder, hazırlanmış PDF'yi, işlem logunu ve gizli anahtar içermeyen etkili yapılandırmayı korur; mono ve yan yana dual PDF'leri üretir. İç yer imleri varsa İngilizce yer imli mono ve varsayılan olarak Türkçe başlıklı mono da oluşturulur. Dual çıktıda beklenen iç yer imleri yoksa İngilizce yer imli ek dual kopyası üretilir. `result.json`, orijinal sayfa eşlemesini, çıktı adlarını ve uyarıları kaydeder. Ön işleme gerekmeyen tam PDF bayt düzeyinde kopyalanır; seçilen sayfalar ve Active Calculus metadata düzenlemesi çeviri öncesinde metin ve 2× render pikselleriyle doğrulanır.

Yapısal doğrulama PDF'nin açılmasını, sayfa sayılarını, yan yana sayfa boyutlarını ve çıkarılabilir metin tutarlılığını kontrol eder; uyarıları çeviri kalitesinden ayrı raporlar. Matematiksel ifadelerin veya çevirinin anlamsal doğruluğunu kanıtlamaz. Taranmış/görsel PDF'lerde çıkarılabilir metin olmadığını raporlar ancak OCR'ı otomatik etkinleştirmez. İmaj, model ve varlıklar hazır olduğunda çıkarım yalnızca sabit yerel API üzerinden yapılır. Upstream projelere yama uygulanmaz. Orijinal PDF, ham çıktılar ve mevcut çalışmalar korunur; yeniden kurulumda oluşturulmuş CLI/profil dosyaları sessizce değiştirilmez.

## Mimari

```text
~/.localenv/
├── llama.cpp/       # GPU, Qwen3.5-9B-Q5_K_M, BF16 mmproj
├── hermes/          # Hermes config, hafıza, STT, TTS, skills
├── searxng/         # Yerel arama sunucusu
├── firecrawl/       # API, Playwright, PostgreSQL, Redis, RabbitMQ
├── comfyui/         # GPU, FLUX.2 Klein 4B FP8 + Unlimited-SVG
├── translator/      # İsteğe bağlı PDF çeviri, kitaplar, profiller
└── images.lock     # Kurulu Compose imaj referansları
```

Her modülün ayrı Compose projesi vardır. Servisler ortak `localenv` bridge ağı üzerinden erişir. Firecrawl'ın veritabanı ve yardımcı servisleri ayrıca kendi `backend` ağında bulunur.

| Servis | Docker ağı | Host erişimi |
|---|---|---|
| llama.cpp | `http://llama-cpp:18434/v1` | `http://127.0.0.1:18434` |
| SearXNG | `http://searxng:8080` | `http://127.0.0.1:18080` |
| Firecrawl | `http://firecrawl:3002` | `http://127.0.0.1:3002` |
| ComfyUI | `http://comfyui:8188` | `http://127.0.0.1:8188` |
| Hermes | CLI | Varsayılan olarak host portu yok |
| Translator (isteğe bağlı) | `http://translator:7860` | `http://127.0.0.1:17860` |

llama.cpp, SearXNG, Firecrawl ve ComfyUI arka planda başlar. Hermes Gateway otomatik olarak başlatılmaz. Hermes'i ihtiyaç oldukça CLI ile açın.

## Hermes kullanımı

```bash
cd ~/.localenv/hermes
docker compose run --rm hermes chat
```

Varsayılan yapılandırma:

- Qwen3.5-9B-Q5_K_M, 65.536 bağlam; q8_0 KV cache, Flash Attention, otomatik GPU katman seçimi.
- 24.000 token context compression eşiği, ana yerel model ile sıkıştırma, 900 saniye auxiliary timeout ve 1.200 saniye context toplam süre sınırı.
- SearXNG web search, Firecrawl web extract, yerleşik headless Chromium.
- BF16 vision projector ile yerel görsel analiz.
- Multilingual faster-whisper small, otomatik dil tanıma; Piper `tr_TR-dfki-medium` Türkçe TTS. Ses klonlama bu sürümün kapsamında değildir.
- Yerel FLUX.2 Klein 4B FP8, 512×512 test workflow'u, 4 adım. Aynı ComfyUI servisinde raster-vektör dönüşümü için Unlimited-SVG hybrid W4A8.
- Sadece yerleşik skills ve resmî ComfyUI skill. Vercel Skills CLI sürümü kontrol edilir; başka skill yüklenmez.
- Paylaşılan ölçüm telemetrisi ve lazy install kapalıdır. Yeni yapılandırmada bulut görsel üretim toolset'i devre dışı bırakılır.

Hermes'in kendi kaynak koduna yama uygulanmaz. Yerel görsel üretimi için `SOUL.md`, workflow ve küçük bir yardımcı Python betiği kullanılır. Yardımcı betik LLM'yi GPU belleğinden çıkarır, ComfyUI workflow'unu çalıştırır ve tamamlandıktan sonra görsel modellerini boşaltır. Bir sonraki LLM isteğinde model tekrar otomatik yüklenir. Bu koordinasyon yalnızca yardımcı betiği kullanan istekleri kapsar; aynı anda bağımsız ComfyUI ve LLM görevleri başlatmaktan kaçının.

Örnek Hermes istemi:

> Gün batımında deniz kenarında bulunan modern bir evin fotogerçekçi görselini oluştur. Dosya yolunu bana bildir.

Görseller `~/.localenv/hermes/data/generated-images/` dizinine kaydedilir.

### Raster görseli SVG'ye dönüştürme

Bir PNG, JPEG veya WebP dosyasını Hermes veri dizinine (konteyner içinde `/opt/data`) yerleştirin. Örnek istem:

> vision-test.png isimli görsel /opt/data dizininde bulunuyor. Bu görseli yerel altyapımızı kullanarak düzenlenebilir SVG dosyasına dönüştür ve dosya yolunu bana bildir.

SVG dosyaları `~/.localenv/hermes/data/generated-svg/` dizinine kaydedilir. İki yardımcı betik aynı GPU koordinasyon kilidini kullanır. SVG betiği raster görseli ComfyUI'ye yükler, sabitlenmiş workflow'u çalıştırır, SVG'yi doğrular ve model belleğini boşaltır. Ek servis gerekmez.

Yardımcı betiği doğrudan da çalıştırabilirsiniz:

```bash
cd ~/.localenv/hermes
docker compose run --rm hermes /opt/hermes/.venv/bin/python /opt/data/bin/generate-svg.py /opt/data/vision-test.png
```

Varsayılan dönüşüm 1024 piksellik model giriş ayarını ve 4096 token üretim sınırını kullanır. Karmaşık görseller daha uzun sürebilir veya farklı ayarlar gerektirebilir. Yalnızca temel vektörleştirme test edildi; isteğe bağlı render ve best-of-N puanlama bağımlılıkları kurulmaz. Mevcut `SOUL.md` dosyaları korunur. SVG talimatı eksikse doğal dil ile kullanım öncesinde `install.sh` içindeki `## LocalEnv SVG Vectorization` bölümünü inceleyip elle ekleyin.

## Kontrol

```bash
docker compose ls -a
docker ps
nvidia-smi
curl -fsS http://127.0.0.1:18434/health
curl -fsS http://127.0.0.1:8188/system_stats | jq '.system'
```

Hermes'te yeni bir oturum açarak metin, terminal, web_search, web_extract, browser_exec, vision_analyze, TTS yerel görsel üretimini ve raster-SVG dönüşümünü ayrı ayrı deneyebilirsiniz. STT için gerçek bir ses dosyasıyla faster-whisper testi yapılması gerekir; normal kurulum yalnızca bağımlılık ve dosya kontrolleri yapar.

Servis günlüğü:

```bash
cd ~/.localenv/comfyui
docker compose logs --tail=100
```

ComfyUI ilk başlangıcında model dizinlerinin sahipliği root olarak oluşturulmuşsa ve indirme izin hatası veriyorsa, yalnızca bu dizinin sahibi düzeltilebilir:

```bash
sudo chown -R "$(id -u):$(id -g)" ~/.localenv/comfyui/data/models
```

TLS hatalarında sertifika doğrulamasını devre dışı bırakmayın; WSL ve Docker ağ/CA ayarlarını inceleyin.

## Veri, güvenlik ve taşınabilirlik

API anahtarı ve diğer gizli değerler yeni kurulumda rastgele oluşturulur; depoya eklenmez. Portlar host üzerinde loopback ile sınırlandırılır. Bu, aynı Docker ağına erişen konteynerlerin otomatik olarak birbirinden izole olduğu anlamına gelmez. Servisleri güvenilmeyen ağlara açmayın.

Yerel çıkarım, ses ve görsel üretimi için ücretli bulut API'si yapılandırılmaz. İlk kurulum imaj ve model indirmek için internete ihtiyaç duyar; SearXNG ve Firecrawl da dış sitelere erişir. Bu sistem tamamen bağlantısız veya ağdan izole bir kurulum değildir.

Yedeklenecek esas dizin `~/.localenv`'dir. Gizli anahtarlar içerebileceği için yedeği güvenli saklayın; GitHub'a yüklemeyin. Firecrawl servislerinin Docker tarafından oluşturulmuş anonim veri volume'ları varsa bunları ayrıca yedekleyin. Kurulum betiği bir veri yedeği değildir ve silinen geçmişi geri getiremez.

## Doğrulama kapsamı

Referans sistemde bileşenler ayrı ayrı kurulup çalıştırıldı. Hermes üzerinden temel SVG dönüşümü ve ComfyUI imajı değiştirildikten sonra PNG üretimi de başarıyla test edildi. Bu betiğin oluşturduğu yeni Compose dosyaları, model hash listesi ve kurulum akışı statik ve sahte bağımlılık testleri ile kontrol edilmiştir; yeni bir Docker/WSL ortamında uçtan uca temiz kurulum henüz test edilmemiştir. Latest stable imajlar gelecekte uyumsuz değişiklikler içerebilir; `--tested` modu bu riski azaltır.

## Upstream projeleri

- [llama.cpp](https://github.com/ggml-org/llama.cpp)
- [Hermes Agent](https://github.com/NousResearch/hermes-agent)
- [SearXNG](https://github.com/searxng/searxng)
- [Firecrawl](https://github.com/firecrawl/firecrawl)
- [ComfyUI](https://github.com/Comfy-Org/ComfyUI) ve [ComfyUI Docker](https://github.com/thelastblt/comfyui-docker)
- [Unlimited-SVG](https://github.com/baidu/Unlimited-SVG), [ComfyUI custom node](https://github.com/NidAll/ComfyUI-Unlimited-SVG) ve [model](https://huggingface.co/NidAll/Unlimited-SVG-ComfyUI)
- [PDFMathTranslate Next](https://github.com/PDFMathTranslate-next/PDFMathTranslate-next), [BabelDOC](https://github.com/funstory-ai/BabelDOC), [Hy-MT3](https://huggingface.co/tencent/Hy-MT3-7B) ve [Xylolabs GGUF](https://huggingface.co/Xylolabs/Hy-MT3-7B-GGUF)
- [faster-whisper](https://github.com/SYSTRAN/faster-whisper)
- [Piper voices](https://huggingface.co/rhasspy/piper-voices)

Her upstream projenin ve modelin kendi lisansı/geçerli kullanım koşulları geçerlidir.
