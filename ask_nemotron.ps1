<#
.SYNOPSIS
    NVIDIA NIM Direct API (Lightning 30B & Super 120B & Ultra 550B & Bolt) Worker Bridge for Antigravity Agent.
.DESCRIPTION
    Moduler giris noktasi: alt modulleri (lib\privacy.ps1, lib\discovery.ps1, lib\nim_client.ps1, lib\cache_log.ps1) yukler
    ve hedef dosya/klasor taramalarini NVIDIA NIM Nemotron modellerine devreder.
#>

param (
    [Parameter(Mandatory = $false, Position = 0)]
    [string]$Prompt = "",

    # Opsiyonel: $ veya tirnak iceren uzun/cok satirli promptlar icin UTF-8 dosya yolu
    [Parameter(Mandatory = $false)]
    [string]$PromptFile = "",

    # Mod secimi: "fast" (Lightning 30B), "bolt" (Bolt E4B), "super" (Super 120B), "ultra" (Ultra 550B)
    [Parameter(Mandatory = $false)]
    [ValidateSet("fast", "lightning", "ultra", "deep", "super", "bolt")]
    [string]$Mode = "fast",

    [Parameter(Mandatory = $false)]
    [string]$SystemPrompt = "You are a precise code scout for a senior software architect. Source files have 1-based line numbers ('L123: code'). Reply directly in concise English (no intro/outro filler) with crisp bullet points covering all requested items and exact 'path:Lstart-Lend' references. Preserve exact file paths verbatim (including brackets like '[core]'). Do NOT echo full code blocks unless requested; when returning code blocks, strip 'L123: '. Never guess.",

    [Parameter(Mandatory = $false)]
    [string[]]$FilePath = @(),

    [Parameter(Mandatory = $false)]
    [string[]]$FilePaths = @(),

    [Parameter(Mandatory = $false)]
    [string]$Directory = "",

    [Parameter(Mandatory = $false)]
    [string]$Filter = "*.lua,*.js,*.mjs,*.cjs,*.ts,*.mts,*.cts,*.tsx,*.jsx,*.vue,*.svelte,*.astro,*.py,*.cs,*.php,*.go,*.rs,*.java,*.kt,*.swift,*.dart,*.rb,*.cpp,*.c,*.h,*.sql,*.html,*.css,*.scss,*.less,*.json,*.yaml,*.yml,*.toml,*.xml,*.prisma,*.graphql,*.ps1,*.sh",

    [Parameter(Mandatory = $false)]
    [string]$MatchPattern = "",

    [Parameter(Mandatory = $false)]
    [switch]$LiteralMatch,

    [Parameter(Mandatory = $false)]
    [int]$ContextLines = 25,

    [Parameter(Mandatory = $false)]
    [int]$MaxTotalBytes = 1200000,

    [Parameter(Mandatory = $false)]
    [switch]$IncludeCode,

    [Parameter(Mandatory = $false)]
    [switch]$IncludeMinified,

    [Parameter(Mandatory = $false)]
    [switch]$Outline,

    [Parameter(Mandatory = $false)]
    [int]$MaxOutputTokens = 0,

    [Parameter(Mandatory = $false)]
    [switch]$NoThinking,

    [Parameter(Mandatory = $false)]
    [switch]$NoCache,

    [Parameter(Mandatory = $false)]
    [int]$CacheTtlMinutes = 30,

    [Parameter(Mandatory = $false)]
    [string]$Model = "",

    [Parameter(Mandatory = $false)]
    [string]$ProjectRoot = "",

    [Parameter(Mandatory = $false)]
    [int]$TimeoutSec = 0,

    [Parameter(Mandatory = $false)]
    [int]$MaxActivityLines = 500
)

[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$PSDefaultParameterValues['*:Encoding'] = 'utf8'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$LibDir = Join-Path $ScriptDir "lib"

foreach ($mod in @("privacy.ps1", "discovery.ps1", "nim_client.ps1", "cache_log.ps1")) {
    $modPath = Join-Path $LibDir $mod
    if (-not [System.IO.File]::Exists($modPath)) {
        Write-Error "HATA: Gerekli modul bulunamadi: $modPath"
        exit 1
    }
    . $modPath
}

try {
    $ResolvedProjectRoot = Resolve-NemotronProjectRoot -ProjectRoot $ProjectRoot -ScriptDir $ScriptDir -WorkingDir $PWD.Path
    $Prompt = Resolve-NemotronPrompt -Prompt $Prompt -PromptFile $PromptFile -WorkingDir $PWD.Path -ResolvedProjectRoot $ResolvedProjectRoot
    $ApiKey = Get-NemotronApiKey -ScriptDir $ScriptDir -ResolvedProjectRoot $ResolvedProjectRoot
} catch {
    Write-Error $_.Exception.Message
    exit 1
}

$SafeUserPrompt = Protect-SensitiveContent -Text $Prompt

$targetInfo = Get-NemotronTargetFiles `
    -FilePath $FilePath `
    -FilePaths $FilePaths `
    -Directory $Directory `
    -Filter $Filter `
    -WorkingDir $PWD.Path `
    -ResolvedProjectRoot $ResolvedProjectRoot

$pack = Build-NemotronFileContext `
    -TargetFiles $targetInfo.TargetFiles `
    -DirFileSet $targetInfo.DirFileSet `
    -HasFileScope $targetInfo.HasFileScope `
    -BlockedSensitiveCount $targetInfo.BlockedSensitiveCount `
    -MatchPattern $MatchPattern `
    -LiteralMatch $LiteralMatch.IsPresent `
    -ContextLines $ContextLines `
    -MaxTotalBytes $MaxTotalBytes `
    -IncludeMinified $IncludeMinified.IsPresent `
    -Outline $Outline.IsPresent `
    -IncludeCode $IncludeCode.IsPresent `
    -SafeUserPrompt $SafeUserPrompt `
    -ResolvedProjectRoot $ResolvedProjectRoot `
    -WorkingDir $PWD.Path

if ($pack.StatusCode -eq 1) {
    Write-Error $pack.Message
    exit 1
}
if ($pack.StatusCode -eq 2) {
    Write-Output $pack.Message
    exit 2
}

$ExplicitMode = $PSBoundParameters.ContainsKey("Mode")
$ExplicitNoThinking = $PSBoundParameters.ContainsKey("NoThinking")
$EffectiveMode = $Mode
$EffectiveNoThinking = $NoThinking.IsPresent

if (-not $ExplicitMode -and [string]::IsNullOrWhiteSpace($Model)) {
    if ($pack.UseOutline -or $pack.PackedCount -ge 5 -or $pack.TotalPackedBytes -ge 150000) {
        $EffectiveMode = "super"
        if (-not $ExplicitNoThinking) {
            $EffectiveNoThinking = $true
        }
        Write-Warning "Kapsam genis ($($pack.PackedCount) dosya, $($pack.KbPacked) KB, Outline=$($pack.UseOutline)); eksik kalmamasi icin otomatik '-Mode super -NoThinking' secildi."
    }
}

$ModelChain = Resolve-NemotronModelChain `
    -Mode $EffectiveMode `
    -Model $Model `
    -TimeoutSec $TimeoutSec `
    -TotalPackedBytes $pack.TotalPackedBytes `
    -KbPacked $pack.KbPacked

$EffectiveTimeout = Get-NemotronEffectiveTimeout -Mode $EffectiveMode -TimeoutSec $TimeoutSec

$Messages = @(
    @{ role = "system"; content = $SystemPrompt },
    @{ role = "user";   content = $pack.FullUserPrompt }
)

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$CacheDir = Join-Path $ScriptDir "cache"
$CacheKeyInput = "v5|$EffectiveMode|$($ModelChain[0])|$($IncludeCode.IsPresent)|$EffectiveNoThinking|$($IncludeMinified.IsPresent)|$($pack.UseOutline)|$MaxOutputTokens|$SystemPrompt|$($pack.FullUserPrompt)"
$CacheKey = Get-NemotronCacheKey -KeyInput $CacheKeyInput -Utf8NoBom $utf8NoBom
$CacheFile = Join-Path $CacheDir "$CacheKey.json"

$cached = $null
if (-not $NoCache -and $CacheTtlMinutes -gt 0) {
    $cached = Read-NemotronCache -CacheFile $CacheFile -CacheTtlMinutes $CacheTtlMinutes -FallbackModel $ModelChain[0]
}

if ($cached) {
    $CacheHit = $true
    $WasTruncated = $false
    $FallbackCount = 0
    $Content = $cached.Content
    $UsedModel = $cached.UsedModel
    $PromptTok = $cached.PromptTok
    $CompletionTok = $cached.CompletionTok
    $TotalTok = $cached.TotalTok
    $DurationSec = $cached.DurationSec
} else {
    $CacheHit = $false
    $res = Invoke-NemotronCompletion `
        -ApiKey $ApiKey `
        -ModelChain $ModelChain `
        -Messages $Messages `
        -EffectiveTimeout $EffectiveTimeout `
        -MaxOutputTokens $MaxOutputTokens `
        -NoThinking $EffectiveNoThinking `
        -Utf8NoBom $utf8NoBom

    if (-not $res.Succeeded) {
        Write-Error "Tum NVIDIA NIM Nemotron modelleri denendi ancak yanit alinamadi. Son hata: $($res.LastError)"
        exit 1
    }

    $WasTruncated = $res.WasTruncated
    $FallbackCount = $res.FallbackCount
    $Content = $res.Content
    $UsedModel = $res.UsedModel
    $PromptTok = $res.PromptTok
    $CompletionTok = $res.CompletionTok
    $TotalTok = $res.TotalTok
    $DurationSec = $res.DurationSec

    if (-not $NoCache -and -not $WasTruncated -and $CacheTtlMinutes -gt 0) {
        Write-NemotronCacheAtomic `
            -CacheDir $CacheDir `
            -CacheFile $CacheFile `
            -CacheTtlMinutes $CacheTtlMinutes `
            -UsedModel $UsedModel `
            -PromptTok $PromptTok `
            -CompletionTok $CompletionTok `
            -TotalTok $TotalTok `
            -Content $Content `
            -Utf8NoBom $utf8NoBom
    }
}

Write-NemotronActivityLog `
    -ScriptDir $ScriptDir `
    -ResolvedProjectRoot $ResolvedProjectRoot `
    -MaxActivityLines $MaxActivityLines `
    -CacheHit $CacheHit `
    -FallbackCount $FallbackCount `
    -UsedModel $UsedModel `
    -PromptTok $PromptTok `
    -CompletionTok $CompletionTok `
    -TotalTok $TotalTok `
    -DurationSec $DurationSec `
    -PackedCount $pack.PackedCount `
    -KbPacked $pack.KbPacked `
    -SafeUserPrompt $SafeUserPrompt `
    -Content $Content `
    -Utf8NoBom $utf8NoBom

Write-Output $Content
exit 0
