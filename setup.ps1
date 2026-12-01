<#
.SYNOPSIS
    Nemotron Worker - Otomatik Kurulum ve Global Antigravity Eklenti Yukleyicisi.
#>

param (
    [Parameter(Mandatory = $false)]
    [string]$ApiKey = "",

    [Parameter(Mandatory = $false)]
    [switch]$SkipTest,

    [Parameter(Mandatory = $false)]
    [string]$PluginDir = ""
)

[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

function Decode-Text {
    param([string]$Encoded)
    return [regex]::Unescape($Encoded)
}

function Test-HasValidApiKey {
    param([string]$KeyFilePath)

    if (-not [string]::IsNullOrWhiteSpace($env:NVIDIA_API_KEY)) {
        $envKey = $env:NVIDIA_API_KEY.Trim()
        if ($envKey -ne "nvapi-BURAYA_YAPISTIRIN" -and $envKey.StartsWith("nvapi-")) {
            return $true
        }
    }

    if ([System.IO.File]::Exists($KeyFilePath)) {
        $raw = [System.IO.File]::ReadAllText($KeyFilePath, [System.Text.Encoding]::UTF8)
        foreach ($line in ($raw -split "`r?`n")) {
            $trimmed = $line.Trim()
            if (-not $trimmed -or $trimmed.StartsWith("#")) { continue }
            if ($trimmed -ne "nvapi-BURAYA_YAPISTIRIN" -and $trimmed.StartsWith("nvapi-")) {
                return $true
            }
            break
        }
    }

    return $false
}

$InstallDir = [System.IO.Path]::GetFullPath($PSScriptRoot)
$InstallDirSlash = $InstallDir.Replace('\', '/')

# 1. Temel dosyalarin ve lib modullerinin varligini dogrula
$requiredFiles = @(
    "ask_nemotron.ps1",
    "stats.ps1",
    "nemotron-worker.md",
    "lib\privacy.ps1",
    "lib\discovery.ps1",
    "lib\nim_client.ps1",
    "lib\cache_log.ps1"
)
foreach ($req in $requiredFiles) {
    $reqPath = Join-Path $InstallDir $req
    if (-not [System.IO.File]::Exists($reqPath)) {
        Write-Error "HATA: Gerekli proje dosyasi bulunamadi: $reqPath"
        exit 1
    }
}

Write-Output "=== Nemotron Worker Kurulumu ==="
Write-Output "Kurulum Klasoru : $InstallDir"

# 2. Tum PowerShell dosyalarinin PS 5.1 AST sozdizimi dogrulamasi
$psChecks = @("ask_nemotron.ps1", "stats.ps1", "setup.ps1", "lib\privacy.ps1", "lib\discovery.ps1", "lib\nim_client.ps1", "lib\cache_log.ps1")
foreach ($psFile in $psChecks) {
    $psPath = Join-Path $InstallDir $psFile
    $astErrors = $null
    $astTokens = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($psPath, [ref]$astTokens, [ref]$astErrors)
    if ($astErrors -and $astErrors.Count -gt 0) {
        Write-Error "HATA: $psFile sozdizimi hatasi iceriyor ($($astErrors.Count) hata)."
        exit 1
    }
}
Write-Output "[OK] Tum script ve lib modulleri AST dogrulamasindan gecti."

# 3. nemotron-worker.md icindeki ask_nemotron.ps1 yollarini bu bilgisayara uyarla
$ruleFile = Join-Path $InstallDir "nemotron-worker.md"
$askScriptPath = Join-Path $InstallDir "ask_nemotron.ps1"
$ruleContent = [System.IO.File]::ReadAllText($ruleFile, [System.Text.Encoding]::UTF8)
$replacementQuoted = '"' + $askScriptPath + '"'
$updatedRuleContent = [regex]::Replace(
    $ruleContent,
    '(?i)"[^"\r\n]*ask_nemotron\.ps1"',
    [System.Text.RegularExpressions.MatchEvaluator]{ param($m) return $replacementQuoted }
)
if ($updatedRuleContent -ne $ruleContent) {
    [System.IO.File]::WriteAllText($ruleFile, $updatedRuleContent, $utf8NoBom)
    Write-Output "[OK] nemotron-worker.md script yollari guncellendi -> $askScriptPath"
} else {
    Write-Output "[OK] nemotron-worker.md script yollari zaten guncel."
}

# 4. Global Antigravity eklentisini kur (config.json dosyasina dokunmaz)
$TargetPluginDir = if (-not [string]::IsNullOrWhiteSpace($PluginDir)) {
    [System.IO.Path]::GetFullPath($PluginDir)
} else {
    Join-Path $env:USERPROFILE ".gemini\config\plugins\nemotron-worker"
}
$TargetRulesDir = Join-Path $TargetPluginDir "rules"

if (-not [System.IO.Directory]::Exists($TargetRulesDir)) {
    [void][System.IO.Directory]::CreateDirectory($TargetRulesDir)
}

$pluginDesc = Decode-Text 'B\u00fcy\u00fck dosya (>800 sat\u0131r) ve \u00e7oklu klas\u00f6r taramalar\u0131n\u0131 NVIDIA NIM Nemotron modellerine devrederek ana mimar modelde %80-90 token tasarrufu sa\u011flayan global kural eklentisi.'
$prompt1 = Decode-Text 'Bu projedeki b\u00fcy\u00fck dosyalar\u0131 Nemotron ile taray\u0131p mimari \u00f6zetini \u00e7\u0131kar'
$prompt2 = Decode-Text '\u0130lgili fonksiyonun sat\u0131r aral\u0131klar\u0131n\u0131 Nemotron -MatchPattern ile bul'
$prompt3 = Decode-Text 'Ba\u011f\u0131ms\u0131z mod\u00fclleri paralel Nemotron \u00e7a\u011fr\u0131lar\u0131yla analiz et'

$pluginJsonLines = @(
    '{'
    '  "name": "nemotron-worker",'
    '  "displayName": "Nemotron Worker",'
    '  "version": "2.0.0",'
    ('  "description": "' + $pluginDesc + '",')
    '  "suggestedPrompts": ['
    ('    "' + $prompt1 + '",')
    ('    "' + $prompt2 + '",')
    ('    "' + $prompt3 + '"')
    '  ]'
    '}'
)
$pluginJsonContent = ($pluginJsonLines -join "`n") + "`n"
[System.IO.File]::WriteAllText((Join-Path $TargetPluginDir "plugin.json"), $pluginJsonContent, $utf8NoBom)

$agentsImportLine = "@[nemotron-worker]($InstallDirSlash/nemotron-worker.md)`n"
[System.IO.File]::WriteAllText((Join-Path $TargetRulesDir "AGENTS.md"), $agentsImportLine, $utf8NoBom)

$pReadmeIntro = (Decode-Text 'Bu global eklenti, `rules/AGENTS.md` dosyas\u0131 \u00fczerinden do\u011frudan `') + $ruleFile + (Decode-Text '` dosyas\u0131na ba\u011fl\u0131d\u0131r (`@[nemotron-worker](...)`).')
$pReadmeScope = (Decode-Text 'Bu sayede `') + $InstallDir + '\' + (Decode-Text '` klas\u00f6r\u00fcnde yapt\u0131\u011f\u0131n her de\u011fi\u015fiklik (`nemotron-worker.md`, `ask_nemotron.ps1`, `lib\`, `nvidia.key`) Antigravity IDE \u00fczerindeki **t\u00fcm projelerde ve yeni sohbetlerde** otomatik olarak ge\u00e7erli olur.')
$pLabelRule   = Decode-Text '* **Ana Kural Kayna\u011f\u0131:** '
$pLabelScript = Decode-Text '* **\u00c7al\u0131\u015ft\u0131r\u0131lan Script:** '
$pLabelLog    = Decode-Text '* **Canl\u0131 Aktivite G\u00fcnl\u00fc\u011f\u00fc:** '
$pLabelMgmt   = Decode-Text '* **Y\u00f6netim:** Antigravity Customizations sayfas\u0131ndan tek t\u0131kla a\u00e7\u0131l\u0131p kapat\u0131labilir.'

$pluginReadmeLines = @(
    '# Nemotron Worker (Global Antigravity Plugin)'
    ''
    $pReadmeIntro
    ''
    $pReadmeScope
    ''
    ($pLabelRule + '`' + $ruleFile + '`')
    ($pLabelScript + '`' + $askScriptPath + '`')
    ($pLabelLog + '`' + (Join-Path $InstallDir "LIVE_ACTIVITY.md") + '`')
    $pLabelMgmt
)
[System.IO.File]::WriteAllText((Join-Path $TargetPluginDir "README.md"), (($pluginReadmeLines -join "`n") + "`n"), $utf8NoBom)
Write-Output "[OK] Global Antigravity eklentisi kuruldu -> $TargetPluginDir"

# 5. nvidia.key kontrolu ve guvenli olusturma (anahtari asla ekrana basma)
$keyPath = Join-Path $InstallDir "nvidia.key"
if (-not [string]::IsNullOrWhiteSpace($ApiKey)) {
    [System.IO.File]::WriteAllText($keyPath, ($ApiKey.Trim() + "`n"), $utf8NoBom)
    Write-Output "[OK] API anahtari nvidia.key dosyasina kaydedildi."
} elseif (-not [System.IO.File]::Exists($keyPath)) {
    [System.IO.File]::WriteAllText($keyPath, "nvapi-BURAYA_YAPISTIRIN`n", $utf8NoBom)
    Write-Output "[OK] nvidia.key sablon dosyasi olusturuldu -> $keyPath"
} else {
    Write-Output "[OK] Mevcut nvidia.key dosyasi korundu."
}

$hasKey = Test-HasValidApiKey -KeyFilePath $keyPath
if (-not $hasKey) {
    Write-Output ""
    Write-Output "SONRAKI ADIM: https://build.nvidia.com uzerinden ucretsiz NVIDIA NIM API anahtarinizi (nvapi-...) alin ve:"
    Write-Output "  1) $keyPath dosyasina tek satir olarak yapistirin, VEYA"
    Write-Output "  2) powershell -ExecutionPolicy Bypass -File `"$InstallDir\setup.ps1`" -ApiKey `"nvapi-...`" calistirin."
    Write-Output "STATUS=NEEDS_API_KEY"
    exit 0
}

# 6. Canli dogrulama testi
if (-not $SkipTest) {
    Write-Output "[...] Canli NVIDIA NIM dogrulama testi calistiriliyor..."
    $statsPath = Join-Path $InstallDir "stats.ps1"
    $testOut = powershell -ExecutionPolicy Bypass -File $askScriptPath -Mode fast -NoCache -FilePath $statsPath -MatchPattern "Convert-TokenText" -ContextLines 10 -Prompt 'Return exact path and line range of Convert-TokenText'
    $testCode = $LASTEXITCODE
    if ($testCode -ne 0) {
        Write-Warning "Canli test basarisiz oldu (exit code: $testCode). API anahtarinizi veya internet baglantinizi kontrol edin."
        Write-Output "STATUS=TEST_FAILED"
        exit 1
    }
    Write-Output "[OK] Canli test basarili:"
    $testOut | Select-Object -First 5 | ForEach-Object { Write-Output "     $_" }
}

Write-Output ""
Write-Output "Kurulum tamamlandi! Global eklenti bir sonraki sohbet turunda otomatik aktif olur."
Write-Output "Eklenti yonetimi: [Nemotron Worker](customization://nemotron-worker)"
Write-Output "STATUS=READY"
exit 0
