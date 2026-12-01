# Nemotron Worker — Hibrit Kod Gözcüsü Sistemi

Büyük dosyalarda (`>800` satır / `>30 KB`), çoklu modüllerde (`5+` dosya) ve repo-geneli etki taramalarında dosya okuma yükünü **NVIDIA NIM Nemotron** modellerine devredip **Ana Mimar (Gemini)** bağlamını koruyan sıfır-bağımlılıklı Windows PowerShell CLI & Antigravity eklentisidir.

## Hızlı Kurulum (Antigravity Ajanı İçin Otomatik Kurulum)

Bu projeyi yeni bir bilgisayara çıkarıp **Antigravity** içinde açtığında ajana şu komutu ver:

```text
README.md dosyasını oku ve Nemotron Worker sistemini bu bilgisayara birebir kur.
```

### Antigravity Kurulum Protokolü
1. Proje kökünde `powershell -ExecutionPolicy Bypass -File ".\setup.ps1"` çalıştır (`nemotron-worker.md` yollarını uyarlar, `%USERPROFILE%\.gemini\config\plugins\nemotron-worker\` global eklentisini kurar, tüm `.ps1` dosyalarının AST kontrolünü yapar, yoksa `nvidia.key` şablonu üretir).
2. Çıktı `STATUS=NEEDS_API_KEY` ise kullanıcıdan `https://build.nvidia.com` üzerinden ücretsiz `nvapi-...` anahtarını `nvidia.key` dosyasına tek satır yapıştırmasını iste (`nvidia.key` içeriğini **asla okuma, ekrana basma veya loglama**).
3. Anahtar eklenince tekrar `.\setup.ps1` çalıştırıp `STATUS=READY` doğrula; `~/.gemini/config/config.json` dosyasına dokunmadan `[Nemotron Worker](customization://nemotron-worker)` bağlantısını ver.

## Mimari & Klasör Yapısı

| Dosya / Klasör | Görevi |
| :--- | :--- |
| `ask_nemotron.ps1` | Ana CLI giriş noktası ve pipeline orkestrasyonu |
| `lib\privacy.ps1` | Hassas dosya/dizin engelleme ve regex içerik maskeleme (`[REDACTED_*]`) |
| `lib\discovery.ps1` | Proje kökü, `.NET` ön-filtre, `-MatchPattern` aralık birleştirme, `-Outline`, bütçe kontrolü |
| `lib\nim_client.ps1` | Context-bilinçli yönlendirme, fallback, `-NoThinking` 400/422 kurtarma, `429` backoff |
| `lib\cache_log.ps1` | Atomik SHA-256 `cache/` yönetimi ve `Mutex` korumalı `LIVE_ACTIVITY.md` loglaması |
| `stats.ps1` | `LIVE_ACTIVITY.md` & `logs/` üzerinden gerçek API/Cache token tasarrufu raporu |
| `setup.ps1` | Yeni bilgisayarda tek komutluk otomatik kurulum ve duman testi |
| `build_release.ps1` | Gizlilik/AST kontrollü temiz `dist\nemotron-worker-release.zip` üreticisi |
| `nemotron-worker.md` | Antigravity global kural dosyası (`~1050` token, İngilizce; eklenti `AGENTS.md` tarafından doğrudan içe aktarılır) |
| `nvidia.key.example` | Örnek anahtar şablonu (`nvidia.key`, `LIVE_ACTIVITY.md`, `cache/`, `dist/` git dışı) |

## Modlar & Akıllı Yönlendirme

| Mod (`-Mode`) | Varsayılan Model | Timeout | Max Output | Notlar |
| :--- | :--- | :---: | :---: | :--- |
| `fast` *(tek-hedef vars.)* / `lightning` | `nemotron-3.5-lightning-30b-a3b` | 45 sn | 4096 | Hızlı tek/dar `-MatchPattern` kontrolü (`-Mode` belirtilmezse `5+` dosya, `-Outline` veya `>=150 KB`'da otomatik `super -NoThinking` seçilir) |
| `bolt` | `nemotron-3.5-bolt-e4b` | 45 sn | 1536 | Küçük dar işler (`>=260 KB`'da otomatik `lightning-30b`'ye geçer) |
| `super` | `nemotron-3.5-super-vl-120b-a12b` | 75 sn | 16384 *(`-NoThinking`: 8192)* | Çoklu dosya/klasör, `-Outline`, etki taraması ve tam liste işleri |
| `ultra` / `deep` | `nemotron-3-ultra-550b-a55b` | 120 sn | 16384 *(`-NoThinking`: 8192)* | Dev çapraz mimari (`>=700 KB`'da timeout önlemek için `super` önceliklenir) |

* **Otonom Karar & Doğrulama:** Gemini hangi işte `read_file`, hangisinde `fast`, `super -NoThinking`, `-Outline` veya alt-klasör bölmesi seçeceğine `nemotron-worker.md` üzerinden kendisi karar verir ve dönen her `path:Lstart-Lend` aralığını düzenleme öncesi dar `read_file` ile doğrular.
* **Kesilme Koruması:** `finish_reason == "length"` uyarısı verilir ve yarım yanıt `cache/` içine kaydedilmez.
* **Çıkış Kodları:** `0` = başarılı, `1` = hata / hassas dosya engeli / anahtar yok, `2` = 0 eşleşme veya bütçe sınırı (API'ye çıkılmaz).

## Sık Kullanılan Parametreler

| Parametre | Varsayılan | Açıklama |
| :--- | :--- | :--- |
| `-Prompt` / `-PromptFile` | `""` | Kısa İngilizce görev metni (veya `$`/tırnak içerenler için UTF-8 dosya) |
| `-Mode` | `"fast"` | `fast`, `bolt`, `super`, `ultra` (`-NoThinking` önerilir) |
| `-FilePath` / `-FilePaths` / `-Directory` | `@()` / `""` | Tek/çoklu dosya veya tek-geçişli klasör (`node_modules`, `dist`, `*.lock`, `*.min.*` ve `>=32 KB` tek-satır veri blokları otomatik atlanır; `-IncludeMinified` açar) |
| `-Filter` | Çok dilli uzantılar | Markdown taramak için `-Filter "*.md"` verin |
| `-MatchPattern` / `-LiteralMatch` | `""` / `$false` | 2 sn timeout korumalı regex (veya düz metin); `±ContextLines` (vars. `25`) penceresini paketler |
| `-Outline` | `$false` | Gövdeleri atlayıp yapısal imza/export/event/DB satırlarını gönderir (`%95+` girdi tasarrufu) |
| `-IncludeCode` | `$false` | Özet + `path:Lstart-Lend` yanında birebir `edit_file` kod bloğu ister |
| `-MaxTotalBytes` / `-MaxOutputTokens` | `1200000` / `0` | Azami paket baytı ve çıktı bütçesi (`0` = modele göre otomatik) |
| `-NoCache` / `-CacheTtlMinutes` | `$false` / `30` | SHA-256 yerel yanıt önbelleğini atlar veya süresini ayarlar |
| `-ProjectRoot` / `-TimeoutSec` / `-Model` | `""` / `0` / `""` | Manuel kök dizin, HTTP zaman aşımı ve özel model override |

## Kullanım & Dağıtım Örnekleri

```powershell
# 1. Büyük dosyada kesit arama (-MatchPattern)
powershell -ExecutionPolicy Bypass -File "ask_nemotron.ps1" -Mode super -NoThinking -FilePath "server/main.lua" -MatchPattern "lib\.callback\.register" -ContextLines 25 -Prompt 'List all callbacks with exact path:Lstart-Lend'

# 2. Büyük klasörde yapısal harita (-Outline) ve tam klasör taraması
powershell -ExecutionPolicy Bypass -File "ask_nemotron.ps1" -Mode super -NoThinking -Outline -Directory "resources/[core]/core_vehicles" -Prompt 'Summarize modules, exports, and DB hooks with path:Lline'

# 3. Repo genelinde etki & global durum çakışma taraması (-Mode belirtilmezse 5+ dosyada otomatik super -NoThinking seçilir)
powershell -ExecutionPolicy Bypass -File "ask_nemotron.ps1" -Directory "resources" -MatchPattern "SetWeather|OverrideWeather|WeatherType" -ContextLines 20 -Prompt 'List every resource and path:Lstart-Lend modifying weather, flagging conflicts'

# 4. Tasarruf raporu & temiz paylaşım paketi üretimi
powershell -ExecutionPolicy Bypass -File "stats.ps1" -All
powershell -ExecutionPolicy Bypass -File "build_release.ps1"   # -> dist\nemotron-worker-release.zip
```
