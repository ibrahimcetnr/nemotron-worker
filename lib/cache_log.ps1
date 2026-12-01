<#
.SYNOPSIS
    Nemotron Worker - Yerel SHA-256 Onbellek ve Mutex-Guvenli LIVE_ACTIVITY.md Loglama Modulu.
#>

function Get-NemotronCacheKey {
    param(
        [string]$KeyInput,
        [System.Text.Encoding]$Utf8NoBom
    )

    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hashBytes = $sha256.ComputeHash($Utf8NoBom.GetBytes($KeyInput))
    } finally {
        $sha256.Dispose()
    }
    return ([System.BitConverter]::ToString($hashBytes)).Replace("-", "").ToLowerInvariant()
}

function Read-NemotronCache {
    param(
        [string]$CacheFile,
        [int]$CacheTtlMinutes,
        [string]$FallbackModel
    )

    if ($CacheTtlMinutes -le 0 -or -not [System.IO.File]::Exists($CacheFile)) {
        return $null
    }

    try {
        $cacheAgeMin = ((Get-Date) - ([System.IO.FileInfo]::new($CacheFile)).LastWriteTime).TotalMinutes
        if ($cacheAgeMin -gt $CacheTtlMinutes) {
            return $null
        }
        $cachedJson = [System.IO.File]::ReadAllText($CacheFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($cachedJson -and -not [string]::IsNullOrWhiteSpace($cachedJson.content)) {
            $pTok = if ($cachedJson.prompt_tokens) { [int]$cachedJson.prompt_tokens } else { 0 }
            $cTok = if ($cachedJson.completion_tokens) { [int]$cachedJson.completion_tokens } else { 0 }
            $tTok = if ($cachedJson.total_tokens) { [int]$cachedJson.total_tokens } else { ($pTok + $cTok) }
            return [PSCustomObject]@{
                Content       = [string]$cachedJson.content
                UsedModel     = if ($cachedJson.model) { [string]$cachedJson.model } else { $FallbackModel }
                PromptTok     = $pTok
                CompletionTok = $cTok
                TotalTok      = $tTok
                DurationSec   = 0.0
            }
        }
    } catch {
        # Bozuk cache dosyasi varsa normal API cagrisina dus
    }
    return $null
}

function Write-NemotronCacheAtomic {
    param(
        [string]$CacheDir,
        [string]$CacheFile,
        [int]$CacheTtlMinutes,
        [string]$UsedModel,
        [int]$PromptTok,
        [int]$CompletionTok,
        [int]$TotalTok,
        [string]$Content,
        [System.Text.Encoding]$Utf8NoBom
    )

    $tmpCacheFile = "$CacheFile.$([System.Guid]::NewGuid().ToString('N')).tmp"
    try {
        if (-not [System.IO.Directory]::Exists($CacheDir)) {
            [void][System.IO.Directory]::CreateDirectory($CacheDir)
        }
        $cacheObj = @{
            model             = $UsedModel
            prompt_tokens     = $PromptTok
            completion_tokens = $CompletionTok
            total_tokens      = $TotalTok
            content           = $Content
            created_at        = (Get-Date).ToString("o")
        }
        $cacheJson = $cacheObj | ConvertTo-Json -Depth 5
        [System.IO.File]::WriteAllText($tmpCacheFile, $cacheJson, $Utf8NoBom)

        if ([System.IO.File]::Exists($CacheFile)) {
            [System.IO.File]::Replace($tmpCacheFile, $CacheFile, $null, $true)
        } else {
            try {
                [System.IO.File]::Move($tmpCacheFile, $CacheFile)
            } catch [System.IO.IOException] {
                if ([System.IO.File]::Exists($CacheFile)) {
                    [System.IO.File]::Replace($tmpCacheFile, $CacheFile, $null, $true)
                } else {
                    throw
                }
            }
        }

        $nowTime = Get-Date
        foreach ($staleTmp in @(Get-ChildItem -LiteralPath $CacheDir -Filter "*.tmp" -File -ErrorAction SilentlyContinue)) {
            if ((($nowTime - $staleTmp.LastWriteTime).TotalMinutes) -gt 5) {
                Remove-Item -LiteralPath $staleTmp.FullName -Force -ErrorAction SilentlyContinue
            }
        }

        $activeCacheFiles = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
        foreach ($cf in @(Get-ChildItem -LiteralPath $CacheDir -Filter "*.json" -File -ErrorAction SilentlyContinue)) {
            if ((($nowTime - $cf.LastWriteTime).TotalMinutes) -gt $CacheTtlMinutes) {
                Remove-Item -LiteralPath $cf.FullName -Force -ErrorAction SilentlyContinue
            } else {
                $activeCacheFiles.Add($cf)
            }
        }
        if ($activeCacheFiles.Count -gt 60) {
            foreach ($oldFile in ($activeCacheFiles | Sort-Object LastWriteTime -Descending | Select-Object -Skip 60)) {
                Remove-Item -LiteralPath $oldFile.FullName -Force -ErrorAction SilentlyContinue
            }
        }
    } catch {
        # Cache yazma hatasi ana yaniti etkilememeli
    } finally {
        if ([System.IO.File]::Exists($tmpCacheFile)) {
            Remove-Item -LiteralPath $tmpCacheFile -Force -ErrorAction SilentlyContinue
        }
    }
}

function Write-NemotronActivityLog {
    param(
        [string]$ScriptDir,
        [string]$ResolvedProjectRoot,
        [int]$MaxActivityLines,
        [bool]$CacheHit,
        [int]$FallbackCount,
        [string]$UsedModel,
        [int]$PromptTok,
        [int]$CompletionTok,
        [int]$TotalTok,
        [double]$DurationSec,
        [int]$PackedCount,
        [string]$KbPacked,
        [string]$SafeUserPrompt,
        [string]$Content,
        [System.Text.Encoding]$Utf8NoBom
    )

    try {
        $invCulture = [System.Globalization.CultureInfo]::InvariantCulture
        $inLabel  = Format-TokenCount -Count $PromptTok
        $outLabel = Format-TokenCount -Count $CompletionTok
        $tokLabel = Format-TokenCount -Count $TotalTok
        $durStr   = $DurationSec.ToString("0.0", $invCulture)
        $shortModel = ($UsedModel -replace '^nvidia/', '').ToUpperInvariant()
        $scopeInfo = if ($PackedCount -gt 0) { " ($PackedCount dosya, $KbPacked KB)" } else { "" }

        $safePrompt = ($SafeUserPrompt -replace '[\r\n\t]+', ' ') -replace '\s{2,}', ' '
        $safePrompt = $safePrompt.Replace('|', '\|').Trim()
        if ($safePrompt.Length -gt 140) {
            $safePrompt = $safePrompt.Substring(0, 137) + "..."
        }

        $rawOut = Protect-SensitiveContent -Text $Content
        $summaryBase = [regex]::Replace($rawOut, '```[\s\S]*?```', '[kod]')
        $textWithoutCodeTag = ($summaryBase -replace '\[kod\]', '').Trim()
        if ([string]::IsNullOrWhiteSpace($textWithoutCodeTag)) {
            $summaryBase = [regex]::Replace($rawOut, '```[A-Za-z0-9_-]*', '')
        }
        $summaryBase = [regex]::Replace($summaryBase, '(?m)^\s*#{1,6}\s*', '')
        $summaryBase = $summaryBase.Replace('`', '')
        $safeOutputSummary = (($summaryBase -replace '[\r\n\t]+', ' ') -replace '\s{2,}', ' ').Replace('|', '\|').Trim()
        if ($safeOutputSummary.Length -gt 220) {
            $safeOutputSummary = $safeOutputSummary.Substring(0, 217) + "..."
        }
        if ([string]::IsNullOrWhiteSpace($safeOutputSummary)) {
            $safeOutputSummary = "-"
        }

        $tagPrefix = if ($CacheHit) { "CACHE-HIT" } else { "NVIDIA-NIM" }
        $fallbackTag = if (-not $CacheHit -and $FallbackCount -gt 0) { " ($FallbackCount fallback)" } else { "" }
        $logEntry = "| $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') | **[$tagPrefix`: $shortModel - in:$inLabel out:$outLabel ($tokLabel) - $($durStr)sn$fallbackTag]** | $safePrompt$scopeInfo | $safeOutputSummary |"

        $scriptLiveFile = Join-Path $ScriptDir "LIVE_ACTIVITY.md"
        $liveFile = if ([System.IO.File]::Exists($scriptLiveFile)) {
            $scriptLiveFile
        } else {
            Join-Path $ResolvedProjectRoot "LIVE_ACTIVITY.md"
        }

        $mutex = [System.Threading.Mutex]::new($false, "Local\NemotronWorkerLiveActivityMutex")
        $acquired = $false
        try {
            try {
                $acquired = $mutex.WaitOne(5000)
            } catch [System.Threading.AbandonedMutexException] {
                $acquired = $true
            }

            if ($acquired) {
                if ([System.IO.File]::Exists($liveFile) -and $MaxActivityLines -gt 0) {
                    $existingLineCount = [System.IO.File]::ReadAllLines($liveFile, [System.Text.Encoding]::UTF8).Count
                    if ($existingLineCount -ge $MaxActivityLines) {
                        $logsDir = Join-Path (Split-Path -Parent $liveFile) "logs"
                        if (-not [System.IO.Directory]::Exists($logsDir)) {
                            [void][System.IO.Directory]::CreateDirectory($logsDir)
                        }
                        $archivePath = Join-Path $logsDir ("LIVE_ACTIVITY_" + (Get-Date -Format 'yyyy-MM-dd_HHmmss') + ".md")
                        [System.IO.File]::Move($liveFile, $archivePath)
                    }
                }
                if (-not [System.IO.File]::Exists($liveFile)) {
                    $header = "# Nemotron Worker - Canli Aktivite Gunlugu`r`n`r`n| Saat | Model / Token / Sure | Gorev & Kapsam | Cikti Ozeti |`r`n| :--- | :--- | :--- | :--- |`r`n"
                    [System.IO.File]::WriteAllText($liveFile, $header, $Utf8NoBom)
                }
                [System.IO.File]::AppendAllText($liveFile, "$logEntry`r`n", $Utf8NoBom)
            } else {
                Write-Warning "LIVE_ACTIVITY.md kilidi zaman asimina ugradi."
            }
        } finally {
            if ($acquired) {
                $mutex.ReleaseMutex()
            }
            $mutex.Dispose()
        }
    } catch {
        Write-Warning "LIVE_ACTIVITY.md guncellenemedi: $($_.Exception.Message)"
    }
}
