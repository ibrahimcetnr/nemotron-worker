<#
.SYNOPSIS
    Nemotron Worker - Gunluk ve Tum Zamanlar Tasarruf Raporu (LIVE_ACTIVITY.md & logs/ analizcisi).
#>

param (
    [Parameter(Mandatory = $false)]
    [string]$Date = (Get-Date -Format 'yyyy-MM-dd'),

    [Parameter(Mandatory = $false)]
    [switch]$All,

    [Parameter(Mandatory = $false)]
    [string]$LogPath = ""
)

[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$FilesToRead = [System.Collections.Generic.List[string]]::new()

if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
    if (-not [System.IO.File]::Exists($LogPath)) {
        Write-Error "HATA: Belirtilen log dosyasi bulunamadi: $LogPath"
        exit 1
    }
    $FilesToRead.Add([System.IO.Path]::GetFullPath($LogPath))
} else {
    $logsDir = Join-Path $ScriptDir "logs"
    if ([System.IO.Directory]::Exists($logsDir)) {
        $archived = Get-ChildItem -LiteralPath $logsDir -Filter "LIVE_ACTIVITY_*.md" -File -ErrorAction SilentlyContinue | Sort-Object Name
        foreach ($f in $archived) {
            $FilesToRead.Add($f.FullName)
        }
    }
    $mainLog = Join-Path $ScriptDir "LIVE_ACTIVITY.md"
    if ([System.IO.File]::Exists($mainLog)) {
        $FilesToRead.Add($mainLog)
    }
}

if ($FilesToRead.Count -eq 0) {
    Write-Output "Henuz analiz edilecek LIVE_ACTIVITY.md kaydi bulunamadi."
    exit 0
}

$inv = [System.Globalization.CultureInfo]::InvariantCulture
$rowRegex = [regex]::new('^\|\s*(?:(\d{4}-\d{2}-\d{2})\s+)?(\d{2}:\d{2}:\d{2})\s*\|\s*\*\*\[(NVIDIA-NIM|CACHE-HIT):\s*(.+?)\s+-\s+(?:in:([\d\.]+)(k?)\s+out:([\d\.]+)(k?)\s+\(([\d\.]+)(k?)\)|([\d\.]+)(k?)\s+token)\s+-\s+([\d\.]+)sn(?:\s+\((\d+)\s+fallback\))?\]\*\*\s*\|\s*((?:\\.|[^|])+?)\s*\|')
$scopeRegex = [regex]::new('\((\d+)\s+dosya,\s+([\d\.]+)\s+KB\)')

function Convert-TokenText {
    param([string]$NumStr, [string]$Suffix, [System.Globalization.CultureInfo]$Culture)
    if ([string]::IsNullOrWhiteSpace($NumStr)) { return 0.0 }
    $val = [double]::Parse($NumStr, $Culture)
    if ($Suffix -eq 'k') { $val = $val * 1000.0 }
    return $val
}

function Get-SafeSum {
    param([object[]]$Items, [string]$Property)
    if (-not $Items -or $Items.Count -eq 0) { return 0.0 }
    $sum = ($Items | Measure-Object -Property $Property -Sum).Sum
    if ($null -eq $sum) { return 0.0 }
    return [double]$sum
}

$Entries = [System.Collections.Generic.List[object]]::new()

foreach ($file in $FilesToRead) {
    $fallbackDate = ([System.IO.FileInfo]::new($file)).LastWriteTime.ToString('yyyy-MM-dd')
    $lines = [System.IO.File]::ReadAllLines($file, [System.Text.Encoding]::UTF8)

    foreach ($line in $lines) {
        $m = $rowRegex.Match($line)
        if (-not $m.Success) { continue }

        $rowDate = if ($m.Groups[1].Success -and -not [string]::IsNullOrWhiteSpace($m.Groups[1].Value)) {
            $m.Groups[1].Value
        } else {
            $fallbackDate
        }

        if (-not $All -and $rowDate -ne $Date) { continue }

        $sourceTag = $m.Groups[3].Value.Trim()
        $isCacheHit = ($sourceTag -eq 'CACHE-HIT')
        $modelName = $m.Groups[4].Value.Trim()

        $hasInOut = $m.Groups[5].Success -and -not [string]::IsNullOrWhiteSpace($m.Groups[5].Value)
        if ($hasInOut) {
            $promptTok = Convert-TokenText -NumStr $m.Groups[5].Value -Suffix $m.Groups[6].Value -Culture $inv
            $compTok   = Convert-TokenText -NumStr $m.Groups[7].Value -Suffix $m.Groups[8].Value -Culture $inv
            $tokNum    = Convert-TokenText -NumStr $m.Groups[9].Value -Suffix $m.Groups[10].Value -Culture $inv
            $netSaved  = [math]::Max(0, [math]::Round($promptTok - $compTok))
        } else {
            $tokNum    = Convert-TokenText -NumStr $m.Groups[11].Value -Suffix $m.Groups[12].Value -Culture $inv
            $promptTok = [math]::Round($tokNum * 0.85)
            $compTok   = [math]::Round($tokNum * 0.15)
            $netSaved  = [math]::Max(0, [math]::Round($promptTok - $compTok))
        }

        $secNum = [double]::Parse($m.Groups[13].Value, $inv)
        $fallbackCount = if ($m.Groups[14].Success -and -not [string]::IsNullOrWhiteSpace($m.Groups[14].Value)) {
            [int]::Parse($m.Groups[14].Value, $inv)
        } else {
            0
        }

        $col3 = $m.Groups[15].Value
        $fileCount = 0
        $kbCount = 0.0
        $sm = $scopeRegex.Match($col3)
        if ($sm.Success) {
            $fileCount = [int]::Parse($sm.Groups[1].Value, $inv)
            $kbCount = [double]::Parse($sm.Groups[2].Value, $inv)
        }

        $Entries.Add([PSCustomObject]@{
            Date             = $rowDate
            Time             = $m.Groups[2].Value
            IsCacheHit       = $isCacheHit
            Model            = $modelName
            PromptTokens     = [math]::Round($promptTok)
            CompletionTokens = [math]::Round($compTok)
            Tokens           = [math]::Round($tokNum)
            NetSavedTokens   = $netSaved
            Seconds          = $secNum
            Fallbacks        = $fallbackCount
            Files            = $fileCount
            KB               = $kbCount
        })
    }
}

$title = if ($All) { "Tum Zamanlar Raporu" } else { "Gunluk Rapor: $Date" }
Write-Output "=== Nemotron Worker Tasarruf Raporu ($title) ==="

if ($Entries.Count -eq 0) {
    Write-Output "Secilen kapsamda kayitli cagri bulunamadi."
    exit 0
}

$apiEntries   = @($Entries | Where-Object { -not $_.IsCacheHit })
$cacheEntries = @($Entries | Where-Object { $_.IsCacheHit })

$totalCalls     = $Entries.Count
$apiCalls       = $apiEntries.Count
$cacheHits      = $cacheEntries.Count
$totalFallbacks = [int](Get-SafeSum -Items $apiEntries -Property 'Fallbacks')

$apiFiles   = [int](Get-SafeSum -Items $apiEntries -Property 'Files')
$cacheFiles = [int](Get-SafeSum -Items $cacheEntries -Property 'Files')
$apiKb      = [math]::Round((Get-SafeSum -Items $apiEntries -Property 'KB'), 1)
$cacheKb    = [math]::Round((Get-SafeSum -Items $cacheEntries -Property 'KB'), 1)

$apiPrompt     = [math]::Round((Get-SafeSum -Items $apiEntries -Property 'PromptTokens'))
$apiCompletion = [math]::Round((Get-SafeSum -Items $apiEntries -Property 'CompletionTokens'))
$apiTokens     = [math]::Round((Get-SafeSum -Items $apiEntries -Property 'Tokens'))
$apiNetSaved   = [math]::Round((Get-SafeSum -Items $apiEntries -Property 'NetSavedTokens'))

$cacheTokens   = [math]::Round((Get-SafeSum -Items $cacheEntries -Property 'Tokens'))
$cacheNetSaved = [math]::Round((Get-SafeSum -Items $cacheEntries -Property 'NetSavedTokens'))

$apiSavingsPct = if ($apiPrompt -gt 0) { [math]::Round(($apiNetSaved / $apiPrompt) * 100, 1) } else { 0.0 }
$estRawCodeTokens = [math]::Round($apiPrompt * 0.80)
$estRawNetSaved   = [math]::Max(0, $estRawCodeTokens - $apiCompletion)
$estRawSavingsPct = if ($estRawCodeTokens -gt 0) { [math]::Round(($estRawNetSaved / $estRawCodeTokens) * 100, 1) } else { 0.0 }
$totalApiSec   = [math]::Round((Get-SafeSum -Items $apiEntries -Property 'Seconds'), 1)
$avgApiSec     = if ($apiCalls -gt 0) { [math]::Round(($totalApiSec / $apiCalls), 1) } else { 0.0 }

$filesLine = if ($cacheFiles -gt 0) { "{0} API (+{1} cache)" -f $apiFiles, $cacheFiles } else { "{0}" -f $apiFiles }
$kbLine    = if ($cacheKb -gt 0) { "{0} API (+{1} cache)" -f $apiKb.ToString("0.0", $inv), $cacheKb.ToString("0.0", $inv) } else { "{0}" -f $apiKb.ToString("0.0", $inv) }

Write-Output ("Toplam Cagri (API/Cache/FB)    : {0} ({1} API, {2} cache, {3} fallback)" -f $totalCalls, $apiCalls, $cacheHits, $totalFallbacks)
Write-Output ("Taranan Dosya                  : {0}" -f $filesLine)
Write-Output ("Paketlenmis Boyut (KB)         : {0}" -f $kbLine)
Write-Output ("Nemotron API Token (Girdi/Cik) : {0:N0} in / {1:N0} out ({2:N0} toplam)" -f $apiPrompt, $apiCompletion, $apiTokens)
if ($cacheTokens -gt 0) {
    Write-Output ("Cache ile Onlenen API Token    : {0:N0} token ({1} hit)" -f $cacheTokens, $cacheHits)
}
Write-Output ("Ham Kod Tahmini (~0.80x in)    : {0:N0} token (L123: oneki dusulmus)" -f $estRawCodeTokens)
Write-Output ("Net Dosya Tasarrufu (API)      : {0:N0} token (%{1}) [raw in-out: {2:N0} / %{3}]" -f $estRawNetSaved, $estRawSavingsPct.ToString("0.0", $inv), $apiNetSaved, $apiSavingsPct.ToString("0.0", $inv))
if ($cacheNetSaved -gt 0) {
    Write-Output ("Cache Dahil Mimar Tasarrufu    : {0:N0} token" -f ($apiNetSaved + $cacheNetSaved))
}
Write-Output ("Ortalama / Toplam API Sure     : {0} sn / {1} sn" -f $avgApiSec.ToString("0.0", $inv), $totalApiSec.ToString("0.0", $inv))
Write-Output ""
Write-Output "--- Model Dagilimi ---"

$Entries | Group-Object -Property Model | Sort-Object -Property Count -Descending | ForEach-Object {
    $grp = $_.Group
    $grpApi = @($grp | Where-Object { -not $_.IsCacheHit })
    $grpCache = @($grp | Where-Object { $_.IsCacheHit })
    $mApiTokens = [math]::Round((Get-SafeSum -Items $grpApi -Property 'Tokens'))
    $mSaved     = [math]::Round((Get-SafeSum -Items $grpApi -Property 'NetSavedTokens'))
    $mFallbacks = [int](Get-SafeSum -Items $grpApi -Property 'Fallbacks')
    $mApiSec    = Get-SafeSum -Items $grpApi -Property 'Seconds'
    $mAvgSec    = if ($grpApi.Count -gt 0) { [math]::Round(($mApiSec / $grpApi.Count), 1) } else { 0.0 }
    [PSCustomObject]@{
        Model         = $_.Name
        ApiCagri      = $grpApi.Count
        CacheHit      = $grpCache.Count
        Fallback      = $mFallbacks
        ApiToken      = $mApiTokens
        NetTasarruf   = $mSaved
        OrtApiSure_sn = $mAvgSec
    }
} | Format-Table -AutoSize
Write-Output "Not: Yalnizca dosya-okuma sikistirmasini olcer; Ana Mimar'in ekstra tur/thinking maliyeti dahil degildir (>800 satir veya 5+ dosyada net kar saglar)."
