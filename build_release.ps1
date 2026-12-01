<#
.SYNOPSIS
    Nemotron Worker - Temiz Dagitim (Release) Paketleyicisi.
.DESCRIPTION
    Klasordeki nvidia.key, LIVE_ACTIVITY.md, cache/, logs/ ve desktop.ini dosyalarini disarida birakarak
    tum kodlari AST sozdizimi + gizlilik sizinti taramasindan gecirir ve dist\nemotron-worker-release.zip uretir.
#>

param (
    [Parameter(Mandatory = $false)]
    [string]$OutputZip = ""
)

[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$RootDir = [System.IO.Path]::GetFullPath($PSScriptRoot)
$DistDir = Join-Path $RootDir "dist"
$TargetZip = if (-not [string]::IsNullOrWhiteSpace($OutputZip)) {
    [System.IO.Path]::GetFullPath($OutputZip)
} else {
    Join-Path $DistDir "nemotron-worker-release.zip"
}

$ReleaseItems = @(
    "ask_nemotron.ps1",
    "stats.ps1",
    "setup.ps1",
    "build_release.ps1",
    "nemotron-worker.md",
    "README.md",
    "nvidia.key.example",
    ".gitignore",
    "lib\privacy.ps1",
    "lib\discovery.ps1",
    "lib\nim_client.ps1",
    "lib\cache_log.ps1"
)

# 1. Tum release dosyalarinin varligini ve PowerShell AST sozdizimini dogrula
foreach ($rel in $ReleaseItems) {
    $full = Join-Path $RootDir $rel
    if (-not [System.IO.File]::Exists($full)) {
        Write-Error "HATA: Release dosyasi eksik: $full"
        exit 1
    }
    if ($rel.EndsWith(".ps1")) {
        $errs = $null; $toks = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($full, [ref]$toks, [ref]$errs)
        if ($errs -and $errs.Count -gt 0) {
            Write-Error "HATA: $rel icinde $($errs.Count) AST sozdizimi hatasi var!"
            exit 1
        }
    }
}

# 2. Gecici temiz staging alani olustur
$stagingParent = Join-Path $env:TEMP ("nw_release_" + [System.Guid]::NewGuid().ToString("N"))
$stagingApp = Join-Path $stagingParent "nemotron-worker"
[void][System.IO.Directory]::CreateDirectory((Join-Path $stagingApp "lib"))

try {
    foreach ($rel in $ReleaseItems) {
        $src = Join-Path $RootDir $rel
        $dst = Join-Path $stagingApp $rel
        Copy-Item -LiteralPath $src -Destination $dst -Force
    }

    # nemotron-worker.md yolunu paylasima uygun genel yer tutucuya cevir (kok dosyaya dokunmaz)
    $stagedMd = Join-Path $stagingApp "nemotron-worker.md"
    $mdRaw = [System.IO.File]::ReadAllText($stagedMd, [System.Text.Encoding]::UTF8)
    $mdClean = [regex]::Replace(
        $mdRaw,
        '(?i)"[^"\r\n]*ask_nemotron\.ps1"',
        [System.Text.RegularExpressions.MatchEvaluator]{ param($m) return '"<KURULUM_KLASORU>\ask_nemotron.ps1"' }
    )
    [System.IO.File]::WriteAllText($stagedMd, $mdClean, $utf8NoBom)

    # 3. Kisisel yol ve gercek API anahtari sizinti kontrolu
    $userProfileName = [System.IO.Path]::GetFileName($env:USERPROFILE)
    foreach ($sf in (Get-ChildItem -LiteralPath $stagingApp -Recurse -File -Force)) {
        $txt = [System.IO.File]::ReadAllText($sf.FullName, [System.Text.Encoding]::UTF8)
        if ($userProfileName -and $txt -match [regex]::Escape($userProfileName)) {
            Write-Error "GUVENLIK HATASI: $($sf.Name) icinde kisisel kullanici adi ($userProfileName) bulundu!"
            exit 1
        }
        if ($txt -match 'nvapi-[A-Za-z0-9_\-]{20,}') {
            Write-Error "GUVENLIK HATASI: $($sf.Name) icinde gercek NVIDIA API anahtari deseni bulundu!"
            exit 1
        }
    }

    # 4. ZIP olustur
    $outParent = Split-Path -Parent $TargetZip
    if (-not [System.IO.Directory]::Exists($outParent)) {
        [void][System.IO.Directory]::CreateDirectory($outParent)
    }
    if ([System.IO.File]::Exists($TargetZip)) {
        Remove-Item -LiteralPath $TargetZip -Force
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($stagingParent, $TargetZip, [System.IO.Compression.CompressionLevel]::Optimal, $false)

    $zipKB = [math]::Round(([System.IO.FileInfo]::new($TargetZip)).Length / 1KB, 1)
    Write-Output "[OK] Temiz release paketi olusturuldu: $TargetZip ($zipKB KB, $($ReleaseItems.Count) dosya)"
} finally {
    if ([System.IO.Directory]::Exists($stagingParent)) {
        Remove-Item -LiteralPath $stagingParent -Recurse -Force -ErrorAction SilentlyContinue
    }
}
exit 0
