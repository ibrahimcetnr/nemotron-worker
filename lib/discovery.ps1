<#
.SYNOPSIS
    Nemotron Worker - Proje Koku, API Anahtari, Dosya Kesfi ve Context Paketleme Modulu.
#>

function Resolve-NemotronProjectRoot {
    param(
        [string]$ProjectRoot,
        [string]$ScriptDir,
        [string]$WorkingDir
    )

    if (-not [string]::IsNullOrWhiteSpace($ProjectRoot)) {
        if ([System.IO.Directory]::Exists($ProjectRoot)) {
            return [System.IO.Path]::GetFullPath($ProjectRoot)
        }
        throw "HATA: Belirtilen -ProjectRoot dizini bulunamadi: $ProjectRoot"
    }
    if ($ScriptDir -match '[\\/]\.agents[\\/]tools$') {
        return [System.IO.Path]::GetFullPath((Join-Path $ScriptDir "..\.."))
    }
    if (
        [System.IO.Directory]::Exists((Join-Path $WorkingDir ".agents")) -or
        [System.IO.Directory]::Exists((Join-Path $WorkingDir ".git"))
    ) {
        return $WorkingDir
    }
    if (
        [System.IO.File]::Exists((Join-Path $ScriptDir "nvidia.key")) -or
        [System.IO.File]::Exists((Join-Path $ScriptDir "LIVE_ACTIVITY.md"))
    ) {
        return $ScriptDir
    }
    return $ScriptDir
}

function Resolve-NemotronPrompt {
    param(
        [string]$Prompt,
        [string]$PromptFile,
        [string]$WorkingDir,
        [string]$ResolvedProjectRoot
    )

    $finalPrompt = $Prompt
    if (-not [string]::IsNullOrWhiteSpace($PromptFile)) {
        $candidate = if ([System.IO.Path]::IsPathRooted($PromptFile)) {
            $PromptFile
        } elseif ([System.IO.File]::Exists((Join-Path $WorkingDir $PromptFile))) {
            Join-Path $WorkingDir $PromptFile
        } else {
            Join-Path $ResolvedProjectRoot $PromptFile
        }

        if (-not [System.IO.File]::Exists($candidate)) {
            throw "HATA: -PromptFile bulunamadi: $PromptFile"
        }

        $fileText = [System.IO.File]::ReadAllText($candidate, [System.Text.Encoding]::UTF8).Trim()
        if ([string]::IsNullOrWhiteSpace($finalPrompt)) {
            $finalPrompt = $fileText
        } elseif (-not [string]::IsNullOrWhiteSpace($fileText)) {
            $finalPrompt = "$finalPrompt`n$fileText"
        }
    }

    if ([string]::IsNullOrWhiteSpace($finalPrompt)) {
        throw "HATA: -Prompt veya -PromptFile parametresi zorunludur."
    }
    return $finalPrompt
}

function Get-NemotronApiKey {
    param(
        [string]$ScriptDir,
        [string]$ResolvedProjectRoot
    )

    $apiKey = $env:NVIDIA_API_KEY
    if ([string]::IsNullOrWhiteSpace($apiKey)) {
        $candidates = @(
            (Join-Path $ResolvedProjectRoot ".agents\nvidia.key"),
            (Join-Path $ScriptDir "nvidia.key"),
            (Join-Path $ResolvedProjectRoot "nvidia.key")
        ) | Select-Object -Unique

        foreach ($keyFile in $candidates) {
            if ([System.IO.File]::Exists($keyFile)) {
                $rawKey = [System.IO.File]::ReadAllText($keyFile, [System.Text.Encoding]::UTF8)
                if ($rawKey) {
                    foreach ($line in ($rawKey -split "`r?`n")) {
                        $trimmed = $line.Trim()
                        if ($trimmed -and -not $trimmed.StartsWith("#")) {
                            $apiKey = $trimmed
                            break
                        }
                    }
                }
                if (-not [string]::IsNullOrWhiteSpace($apiKey)) { break }
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($apiKey) -or $apiKey -eq "nvapi-BURAYA_YAPISTIRIN") {
        throw "HATA: NVIDIA NIM API Key bulunamadi! Lutfen 'https://build.nvidia.com' uzerinden aldiginiz 'nvapi-...' anahtarinizi '.agents/nvidia.key' veya 'nvidia.key' dosyasina kaydedin."
    }
    return $apiKey
}

function Get-NemotronTargetFiles {
    param(
        [string[]]$FilePath,
        [string[]]$FilePaths,
        [string]$Directory,
        [string]$Filter,
        [string]$WorkingDir,
        [string]$ResolvedProjectRoot
    )

    $targetFiles = [System.Collections.Generic.List[string]]::new()
    $targetFileSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $dirFileSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $allInputPaths = @()
    if ($FilePath)  { $allInputPaths += $FilePath }
    if ($FilePaths) { $allInputPaths += $FilePaths }

    $hasFileScope = ($allInputPaths.Count -gt 0) -or (-not [string]::IsNullOrWhiteSpace($Directory))
    $blockedSensitiveCount = 0

    foreach ($rawGroup in $allInputPaths) {
        foreach ($fp in ($rawGroup -split ",")) {
            $cleanFp = $fp.Trim()
            if (-not $cleanFp) { continue }
            $candidate = if ([System.IO.Path]::IsPathRooted($cleanFp)) {
                $cleanFp
            } elseif ([System.IO.File]::Exists((Join-Path $WorkingDir $cleanFp))) {
                Join-Path $WorkingDir $cleanFp
            } else {
                Join-Path $ResolvedProjectRoot $cleanFp
            }

            if ([System.IO.File]::Exists($candidate)) {
                $full = [System.IO.Path]::GetFullPath($candidate)
                if (Test-IsSensitiveFile -FullPath $full) {
                    $blockedSensitiveCount++
                    Write-Warning "Gizlilik filtresi hassas dosyayi engelledi: $full"
                    continue
                }
                if ($targetFileSet.Add($full)) {
                    $targetFiles.Add($full)
                }
            } else {
                Write-Warning "Belirtilen dosya bulunamadi: $cleanFp"
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($Directory)) {
        $cleanDir = $Directory.Trim()
        $dirCandidate = if ([System.IO.Path]::IsPathRooted($cleanDir)) {
            $cleanDir
        } elseif ([System.IO.Directory]::Exists((Join-Path $WorkingDir $cleanDir))) {
            Join-Path $WorkingDir $cleanDir
        } else {
            Join-Path $ResolvedProjectRoot $cleanDir
        }

        if ([System.IO.Directory]::Exists($dirCandidate)) {
            $dirResolved = [System.IO.Path]::GetFullPath($dirCandidate)
            $patterns = $Filter -split "[,;]" | ForEach-Object { $_.Trim() } | Where-Object { $_ }
            if ($patterns.Count -eq 0) { $patterns = @("*.lua") }

            $extSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            $customPatternRegexes = [System.Collections.Generic.List[regex]]::new()
            $includeAllFiles = $false

            foreach ($pat in $patterns) {
                if ($pat -eq "*" -or $pat -eq "*.*") {
                    $includeAllFiles = $true
                } elseif ($pat -match '^\*\.([^.*?\\/]+)$') {
                    [void]$extSet.Add(".$($matches[1])")
                } else {
                    $rxStr = '^' + [regex]::Escape($pat).Replace('\*', '.*').Replace('\?', '.') + '$'
                    $customPatternRegexes.Add([regex]::new($rxStr, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase))
                }
            }

            $dirFoundFiles = [System.Collections.Generic.List[string]]::new()
            $dirStack = [System.Collections.Generic.Stack[string]]::new()
            $visitedDirs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            $dirStack.Push($dirResolved)
            [void]$visitedDirs.Add($dirResolved)

            while ($dirStack.Count -gt 0) {
                $currDir = $dirStack.Pop()

                try {
                    foreach ($subDir in [System.IO.Directory]::EnumerateDirectories($currDir)) {
                        $subName = [System.IO.Path]::GetFileName($subDir)
                        if ($script:IgnoredDirNames.Contains($subName)) { continue }
                        try {
                            if (([System.IO.File]::GetAttributes($subDir) -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                                continue
                            }
                        } catch { continue }
                        if ($visitedDirs.Add($subDir)) {
                            $dirStack.Push($subDir)
                        }
                    }
                } catch {
                    Write-Warning "Alt klasor okunamadi ($currDir): $($_.Exception.Message)"
                }

                try {
                    foreach ($fullName in [System.IO.Directory]::EnumerateFiles($currDir)) {
                        $matchedFilter = $includeAllFiles
                        if (-not $matchedFilter -and $extSet.Count -gt 0) {
                            $fExt = [System.IO.Path]::GetExtension($fullName)
                            if ($fExt -and $extSet.Contains($fExt)) {
                                $matchedFilter = $true
                            }
                        }
                        if (-not $matchedFilter -and $customPatternRegexes.Count -gt 0) {
                            $fNameOnly = [System.IO.Path]::GetFileName($fullName)
                            foreach ($rx in $customPatternRegexes) {
                                if ($rx.IsMatch($fNameOnly)) {
                                    $matchedFilter = $true
                                    break
                                }
                            }
                        }
                        if (-not $matchedFilter) { continue }

                        if (Test-IsSensitiveFile -FullPath $fullName) {
                            $blockedSensitiveCount++
                            continue
                        }
                        if (Test-IsNoiseFile -FullPath $fullName) {
                            continue
                        }
                        if ($targetFileSet.Add($fullName)) {
                            [void]$dirFileSet.Add($fullName)
                            $dirFoundFiles.Add($fullName)
                        }
                    }
                } catch {
                    Write-Warning "Dosyalar listelenemedi ($currDir): $($_.Exception.Message)"
                }
            }

            if ($dirFoundFiles.Count -gt 0) {
                $dirFoundFiles.Sort([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($df in $dirFoundFiles) {
                    $targetFiles.Add($df)
                }
            }
        } else {
            Write-Warning "Belirtilen klasor bulunamadi: $cleanDir"
        }
    }

    return [PSCustomObject]@{
        TargetFiles           = $targetFiles
        DirFileSet            = $dirFileSet
        HasFileScope          = $hasFileScope
        BlockedSensitiveCount = $blockedSensitiveCount
    }
}

function Get-LanguageFenceTag {
    param([string]$FilePath)
    $ext = [System.IO.Path]::GetExtension($FilePath).TrimStart(".").ToLowerInvariant()
    switch ($ext) {
        "lua"     { return "lua" }
        "js"      { return "javascript" }
        "mjs"     { return "javascript" }
        "cjs"     { return "javascript" }
        "jsx"     { return "jsx" }
        "ts"      { return "typescript" }
        "mts"     { return "typescript" }
        "cts"     { return "typescript" }
        "tsx"     { return "tsx" }
        "vue"     { return "vue" }
        "svelte"  { return "svelte" }
        "astro"   { return "astro" }
        "py"      { return "python" }
        "cs"      { return "csharp" }
        "php"     { return "php" }
        "go"      { return "go" }
        "rs"      { return "rust" }
        "java"    { return "java" }
        "kt"      { return "kotlin" }
        "swift"   { return "swift" }
        "dart"    { return "dart" }
        "rb"      { return "ruby" }
        "cpp"     { return "cpp" }
        "c"       { return "c" }
        "h"       { return "c" }
        "sql"     { return "sql" }
        "html"    { return "html" }
        "css"     { return "css" }
        "scss"    { return "scss" }
        "less"    { return "less" }
        "json"    { return "json" }
        "yaml"    { return "yaml" }
        "yml"     { return "yaml" }
        "toml"    { return "toml" }
        "xml"     { return "xml" }
        "prisma"  { return "prisma" }
        "graphql" { return "graphql" }
        "ps1"     { return "powershell" }
        "sh"      { return "bash" }
        "md"      { return "markdown" }
        default   { return "" }
    }
}

function Build-NemotronFileContext {
    param(
        [object]$TargetFiles,
        [object]$DirFileSet,
        [bool]$HasFileScope,
        [int]$BlockedSensitiveCount,
        [string]$MatchPattern,
        [bool]$LiteralMatch,
        [int]$ContextLines,
        [int]$MaxTotalBytes,
        [bool]$IncludeMinified,
        [bool]$Outline,
        [bool]$IncludeCode,
        [string]$SafeUserPrompt,
        [string]$ResolvedProjectRoot,
        [string]$WorkingDir
    )

    $regexTimeout = [System.TimeSpan]::FromSeconds(2)
    $compiledMatchRegex = $null
    if (-not [string]::IsNullOrWhiteSpace($MatchPattern)) {
        $regexOpts = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        if ($LiteralMatch) {
            $compiledMatchRegex = [regex]::new([regex]::Escape($MatchPattern), $regexOpts, $regexTimeout)
        } else {
            try {
                $compiledMatchRegex = [regex]::new($MatchPattern, $regexOpts, $regexTimeout)
            } catch [System.ArgumentException] {
                Write-Warning "Gecersiz MatchPattern regex'i ('$MatchPattern'), duz metin (literal) aramaya dusuluyor: $($_.Exception.Message)"
                $compiledMatchRegex = [regex]::new([regex]::Escape($MatchPattern), $regexOpts, $regexTimeout)
            }
        }
    }

    $canWholeFilePrefilter = $false
    if ($compiledMatchRegex) {
        $canWholeFilePrefilter = $LiteralMatch -or ($MatchPattern -notmatch '[\^\$]')
    }

    $useOutline = $false
    $outlineRegex = $null
    if ($Outline) {
        if ($compiledMatchRegex) {
            Write-Warning "-Outline ve -MatchPattern birlikte verildi; -MatchPattern kesit modu oncelikli uygulanacak."
        } else {
            $useOutline = $true
            $outlinePattern = '(?:^\s*(?:local\s+)?function\b|^\s*(?:export\s+(?:default\s+)?)?(?:async\s+)?function\b|^\s*(?:export\s+)?(?:const|let|var)\s+[A-Za-z0-9_$]+\s*=\s*(?:async\s+)?\([^)]*\)\s*=>|^\s*(?:export\s+(?:default\s+)?)?(?:class|interface|struct|enum|type)\s+[A-Za-z0-9_]+|^\s*(?:async\s+)?def\s+[A-Za-z0-9_]+|^\s*(?:pub\s+)?fn\s+[A-Za-z0-9_]+|^\s*func\s+(?:\([^)]+\)\s*)?[A-Za-z0-9_]+|^\s*<(?:script|template|style)\b|\bexports\s*(?:\(|\[|\.)|\bRegisterNetEvent\b|\bAddEventHandler\b|\bsafeEvent\s*\(|\blib\.callback\.register\b|\bRegisterCommand\b|\bRegisterNUICallback\b|\bRegisterKeyMapping\b|\bMySQL\.|\bCreateThread\b|\bCreate\s+(?:Table|Procedure|Function|Trigger)\b|\bfetch\s*\(\s*[''"]https?://)'
            $outlineRegex = [regex]::new($outlinePattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase, $regexTimeout)
        }
    }

    $fileContextBuilder = [System.Text.StringBuilder]::new()
    $totalPackedBytes = 0
    $packedCount = 0
    $skippedForBudgetCount = 0
    $skippedBudgetFiles = [System.Collections.Generic.List[string]]::new()
    $skippedMinifiedCount = 0
    $skippedMinifiedFiles = [System.Collections.Generic.List[string]]::new()
    $tripleTicks = '```'
    $safeContextLines = [Math]::Max(0, $ContextLines)
    $invCulture = [System.Globalization.CultureInfo]::InvariantCulture

    foreach ($fPath in $TargetFiles) {
        try {
            $fileInfo = [System.IO.FileInfo]::new($fPath)
            $relPath = Get-RelativeDisplayPath -FullPath $fPath -RootPath $ResolvedProjectRoot -WorkingPath $WorkingDir

            if (-not $compiledMatchRegex -and -not $useOutline -and ($totalPackedBytes + $fileInfo.Length) -gt $MaxTotalBytes) {
                $skippedForBudgetCount++
                $skippedBudgetFiles.Add($relPath)
                if (($MaxTotalBytes - $totalPackedBytes) -lt 2048) { break }
                continue
            }

            if (-not $IncludeMinified -and $DirFileSet.Contains($fPath) -and $fileInfo.Length -gt 5242880) {
                $skippedMinifiedCount++
                $kbFile = [math]::Round($fileInfo.Length / 1024.0, 1).ToString("0.0", $invCulture)
                $skippedMinifiedFiles.Add("$relPath ($kbFile KB, >5MB)")
                continue
            }

            if ($canWholeFilePrefilter) {
                $rawText = [System.IO.File]::ReadAllText($fPath, [System.Text.Encoding]::UTF8)
                if (-not $IncludeMinified -and $DirFileSet.Contains($fPath) -and $fileInfo.Length -ge 32768) {
                    $approxLines = ($rawText.Length - $rawText.Replace("`n", "").Length) + 1
                    $avgBytesPerLine = $fileInfo.Length / [Math]::Max(1, $approxLines)
                    if ($avgBytesPerLine -ge 2048 -or ($approxLines -le 20 -and $fileInfo.Length -ge 65536)) {
                        $skippedMinifiedCount++
                        $kbFile = [math]::Round($fileInfo.Length / 1024.0, 1).ToString("0.0", $invCulture)
                        $skippedMinifiedFiles.Add("$relPath ($kbFile KB, $approxLines lines)")
                        continue
                    }
                }
                try {
                    if (-not $compiledMatchRegex.IsMatch($rawText)) {
                        continue
                    }
                } catch [System.Text.RegularExpressions.RegexMatchTimeoutException] {
                    Write-Warning "MatchPattern regex on-filtresi zaman asimina ugradi ($relPath), bu dosya atlandi."
                    continue
                }
            }

            $lines = [System.IO.File]::ReadAllLines($fPath, [System.Text.Encoding]::UTF8)

            if (-not $IncludeMinified -and $DirFileSet.Contains($fPath) -and $fileInfo.Length -ge 32768) {
                $lineCountSafe = [Math]::Max(1, $lines.Count)
                $avgBytesPerLine = $fileInfo.Length / $lineCountSafe
                if ($avgBytesPerLine -ge 2048 -or ($lines.Count -le 20 -and $fileInfo.Length -ge 65536)) {
                    $skippedMinifiedCount++
                    $kbFile = [math]::Round($fileInfo.Length / 1024.0, 1).ToString("0.0", $invCulture)
                    $skippedMinifiedFiles.Add("$relPath ($kbFile KB, $($lines.Count) lines)")
                    continue
                }
            }

            $numberedBuilder = [System.Text.StringBuilder]::new()

            if ($compiledMatchRegex) {
                $matchedIndices = [System.Collections.Generic.List[int]]::new()
                for ($i = 0; $i -lt $lines.Count; $i++) {
                    try {
                        if ($compiledMatchRegex.IsMatch($lines[$i])) {
                            $matchedIndices.Add($i)
                        }
                    } catch [System.Text.RegularExpressions.RegexMatchTimeoutException] {
                        Write-Warning "MatchPattern regex zaman asimina ugradi ($relPath L$($i + 1)), bu dosya atlandi."
                        $matchedIndices.Clear()
                        break
                    }
                }
                if ($matchedIndices.Count -eq 0) { continue }

                $intervals = [System.Collections.Generic.List[int[]]]::new()
                foreach ($mIdx in $matchedIndices) {
                    $startIdx = [Math]::Max(0, $mIdx - $safeContextLines)
                    $endIdx   = [Math]::Min($lines.Count - 1, $mIdx + $safeContextLines)
                    if ($intervals.Count -gt 0 -and $startIdx -le ($intervals[$intervals.Count - 1][1] + 1)) {
                        if ($endIdx -gt $intervals[$intervals.Count - 1][1]) {
                            $intervals[$intervals.Count - 1][1] = $endIdx
                        }
                    } else {
                        $intervals.Add([int[]]@($startIdx, $endIdx))
                    }
                }

                $prevEnd = -1
                foreach ($iv in $intervals) {
                    $s = $iv[0]
                    $e = $iv[1]
                    if ($prevEnd -ne -1) {
                        $omitStart = $prevEnd + 2
                        $omitEnd   = $s
                        if ($omitStart -eq $omitEnd) {
                            [void]$numberedBuilder.AppendLine("... [Line $omitStart omitted] ...")
                        } else {
                            [void]$numberedBuilder.AppendLine("... [Lines $omitStart-$omitEnd omitted] ...")
                        }
                    }
                    for ($idx = $s; $idx -le $e; $idx++) {
                        [void]$numberedBuilder.AppendLine("L$($idx + 1): $($lines[$idx])")
                    }
                    $prevEnd = $e
                }
            } elseif ($useOutline) {
                if ($lines.Count -le 45) {
                    for ($i = 0; $i -lt $lines.Count; $i++) {
                        [void]$numberedBuilder.AppendLine("L$($i + 1): $($lines[$i])")
                    }
                } else {
                    $outlineSet = [System.Collections.Generic.HashSet[int]]::new()
                    $sigMatches = 0
                    for ($i = 0; $i -lt $lines.Count; $i++) {
                        try {
                            if ($outlineRegex.IsMatch($lines[$i])) {
                                [void]$outlineSet.Add($i)
                                $sigMatches++
                            }
                        } catch [System.Text.RegularExpressions.RegexMatchTimeoutException] {}
                    }
                    if ($sigMatches -eq 0) {
                        $headMax = [Math]::Min($lines.Count - 1, 24)
                        for ($i = 0; $i -le $headMax; $i++) {
                            [void]$numberedBuilder.AppendLine("L$($i + 1): $($lines[$i])")
                        }
                        [void]$numberedBuilder.AppendLine("... [Outline: $($lines.Count) total lines, 0 structural signatures matched] ...")
                    } else {
                        $headerMax = [Math]::Min($lines.Count - 1, 5)
                        for ($i = 0; $i -le $headerMax; $i++) {
                            [void]$outlineSet.Add($i)
                        }
                        for ($i = 0; $i -lt $lines.Count; $i++) {
                            if ($outlineSet.Contains($i)) {
                                [void]$numberedBuilder.AppendLine("L$($i + 1): $($lines[$i])")
                            }
                        }
                        [void]$numberedBuilder.AppendLine("... [Outline: $($outlineSet.Count) of $($lines.Count) lines shown; bodies omitted] ...")
                    }
                }
            } else {
                for ($i = 0; $i -lt $lines.Count; $i++) {
                    [void]$numberedBuilder.AppendLine("L$($i + 1): $($lines[$i])")
                }
            }

            $numberedText = Protect-SensitiveContent -Text ($numberedBuilder.ToString().TrimEnd("`r", "`n"))
            $lang = Get-LanguageFenceTag -FilePath $fPath
            $blockText = "`n`n### File: $relPath (Lines: $($lines.Count))`n$TripleTicks$lang`n$numberedText`n$TripleTicks"
            $blockBytes = [System.Text.Encoding]::UTF8.GetByteCount($blockText)

            if (($totalPackedBytes + $blockBytes) -gt $MaxTotalBytes) {
                $skippedForBudgetCount++
                $skippedBudgetFiles.Add($relPath)
                if (($MaxTotalBytes - $totalPackedBytes) -lt 2048) { break }
                continue
            }

            [void]$fileContextBuilder.Append($blockText)
            $totalPackedBytes += $blockBytes
            $packedCount++
        } catch {
            Write-Warning "Dosya okunamadi ($fPath): $($_.Exception.Message)"
        }
    }

    if ($skippedForBudgetCount -gt 0) {
        $sampleList = ($skippedBudgetFiles | Select-Object -First 15) -join ", "
        $extraSkipped = $skippedForBudgetCount - ([Math]::Min(15, $skippedBudgetFiles.Count))
        $extraText = if ($extraSkipped -gt 0) { " (+$extraSkipped more)" } else { "" }
        [void]$fileContextBuilder.Append("`n`nUYARI: Azami dosya boyutu limitine ($MaxTotalBytes byte) ulasildigi icin $skippedForBudgetCount dosya dahil edilmedi: $sampleList$extraText`n")
    }

    if ($skippedMinifiedCount -gt 0) {
        $minList = ($skippedMinifiedFiles | Select-Object -First 15) -join ", "
        $extraMin = $skippedMinifiedCount - ([Math]::Min(15, $skippedMinifiedFiles.Count))
        $extraMinText = if ($extraMin -gt 0) { " (+$extraMin more)" } else { "" }
        Write-Warning "Minified/dev veri dosyalari atlandi ($skippedMinifiedCount dosya, -IncludeMinified ile dahil edilebilir): $minList$extraMinText"
        [void]$fileContextBuilder.Append("`n`nNOTE: Skipped $skippedMinifiedCount minified/data-blob file(s) (>=32 KB & >=2 KB/line avg): $minList$extraMinText (pass -IncludeMinified to include)`n")
    }

    if ($HasFileScope -and $packedCount -eq 0) {
        if ($TargetFiles.Count -eq 0) {
            return [PSCustomObject]@{
                StatusCode = 1
                Message    = "HATA: Belirtilen -FilePath / -FilePaths / -Directory yollarinda taranacak gecerli dosya bulunamadi (engellenen hassas dosya: $BlockedSensitiveCount). API istegi gonderilmedi."
            }
        }
        return [PSCustomObject]@{
            StatusCode = 2
            Message    = "UYARI: Taranan $($TargetFiles.Count) dosyada eslesen/paketlenebilir icerik bulunamadi (MatchPattern: '$MatchPattern', butce asimi: $skippedForBudgetCount, minified atlanan: $skippedMinifiedCount). API istegi gonderilmedi."
        }
    }

    $fileContext = $fileContextBuilder.ToString()
    $kbPacked = [math]::Round($totalPackedBytes / 1024, 1).ToString("0.0", $invCulture)
    if ($packedCount -gt 0) {
        $sliceNote = if ($compiledMatchRegex) {
            " SLICED MODE: Only matched windows are shown; '... [Lines X-Y omitted] ...' hides skipped lines. If a function/block continues into an omitted gap, report 'Lstart+ (truncated at LwindowEnd)' instead of guessing the closing line."
        } else {
            ""
        }
        $outlineNote = if ($useOutline) {
            " OUTLINE MODE: Each file includes header lines plus structural signatures (exports, events, callbacks, functions, DB hooks) with 1-based 'L123:' numbers (bodies omitted). Include exact 'path:L123' references for every requested export, hook, or function you cite; do NOT guess omitted closing lines."
        } else {
            ""
        }
        if ($IncludeCode) {
            $fileSummary = "CONTEXT: $packedCount source file(s) ($kbPacked KB) attached below with 1-based line numbers (L1:, L2:...). Cover EVERY attached file and EVERY matching item—do NOT skip files or return only sample matches. Return exact file paths, line ranges, and verbatim code blocks without the 'L1: ' prefix.$sliceNote$outlineNote`n"
        } else {
            $fileSummary = "CONTEXT: $packedCount source file(s) ($kbPacked KB) attached below with 1-based line numbers (L1:, L2:...). Cover EVERY attached file and EVERY matching item—do NOT omit files or return only sample matches. Keep each bullet concise with exact file paths and line ranges (path:L120-L145), and only include verbatim code snippets if explicitly asked in the prompt.$sliceNote$outlineNote`n"
        }
        $fullUserPrompt = $fileSummary + $SafeUserPrompt + $fileContext
    } else {
        $fullUserPrompt = $SafeUserPrompt
    }

    return [PSCustomObject]@{
        StatusCode       = 0
        FullUserPrompt   = $fullUserPrompt
        TotalPackedBytes = $totalPackedBytes
        KbPacked         = $kbPacked
        PackedCount      = $packedCount
        UseOutline       = $useOutline
    }
}
