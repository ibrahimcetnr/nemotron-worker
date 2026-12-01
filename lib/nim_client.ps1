<#
.SYNOPSIS
    Nemotron Worker - Model Zinciri, Context-Bilincli Yonlendirme ve NVIDIA NIM API Istemcisi.
#>

function Resolve-NemotronModelChain {
    param(
        [string]$Mode,
        [string]$Model,
        [int]$TimeoutSec,
        [int]$TotalPackedBytes,
        [string]$KbPacked
    )

    if (-not [string]::IsNullOrWhiteSpace($Model)) {
        return @(
            $Model.Trim(),
            "nvidia/nemotron-3.5-lightning-30b-a3b",
            "nvidia/nemotron-3.5-super-vl-120b-a12b",
            "nvidia/nemotron-3-ultra-550b-a55b"
        ) | Select-Object -Unique
    }

    if ($Mode -in @("ultra", "deep")) {
        if ($TimeoutSec -eq 0 -and $TotalPackedBytes -ge 700000) {
            Write-Warning "Dev baglam ($KbPacked KB) ultra-550b 120sn timeout riski tasidigi icin super-vl-120b onceliklendiriliyor (zorlamak icin -TimeoutSec verin)."
            return @(
                "nvidia/nemotron-3.5-super-vl-120b-a12b",
                "nvidia/nemotron-3.5-lightning-30b-a3b",
                "nvidia/nemotron-3-ultra-550b-a55b"
            )
        }
        return @(
            "nvidia/nemotron-3-ultra-550b-a55b",
            "nvidia/nemotron-3.5-super-vl-120b-a12b",
            "nvidia/nemotron-3.5-lightning-30b-a3b"
        )
    }

    if ($Mode -eq "super") {
        return @(
            "nvidia/nemotron-3.5-super-vl-120b-a12b",
            "nvidia/nemotron-3.5-lightning-30b-a3b",
            "nvidia/nemotron-3-ultra-550b-a55b"
        )
    }

    if ($Mode -eq "bolt") {
        if ($TotalPackedBytes -ge 260000) {
            Write-Warning "Paketlenmis baglam ($KbPacked KB) bolt-e4b 128K sinirini asabilecegi icin dogrudan lightning-30b kullaniliyor."
            return @(
                "nvidia/nemotron-3.5-lightning-30b-a3b",
                "nvidia/nemotron-3.5-super-vl-120b-a12b",
                "nvidia/nemotron-3-ultra-550b-a55b"
            )
        }
        return @(
            "nvidia/nemotron-3.5-bolt-e4b",
            "nvidia/nemotron-3.5-lightning-30b-a3b",
            "nvidia/nemotron-3.5-super-vl-120b-a12b"
        )
    }

    return @(
        "nvidia/nemotron-3.5-lightning-30b-a3b",
        "nvidia/nemotron-3.5-super-vl-120b-a12b",
        "nvidia/nemotron-3-ultra-550b-a55b"
    )
}

function Get-NemotronEffectiveTimeout {
    param([string]$Mode, [int]$TimeoutSec)
    if ($TimeoutSec -gt 0) { return $TimeoutSec }
    if ($Mode -in @("ultra", "deep")) { return 120 }
    if ($Mode -eq "super") { return 75 }
    return 45
}

function Invoke-NemotronCompletion {
    param(
        [string]$ApiKey,
        [string[]]$ModelChain,
        [object[]]$Messages,
        [int]$EffectiveTimeout,
        [int]$MaxOutputTokens,
        [bool]$NoThinking,
        [System.Text.Encoding]$Utf8NoBom
    )

    $headers = @{
        "Authorization" = "Bearer $ApiKey"
        "Content-Type"  = "application/json; charset=utf-8"
        "Accept"        = "application/json"
    }

    $lastError = ""
    $succeeded = $false
    $wasTruncated = $false
    $fallbackCount = 0
    $content = ""
    $usedModel = ""
    $promptTok = 0
    $completionTok = 0
    $totalTok = 0
    $durationSec = 0.0

    $totalStopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    foreach ($candidateModel in $ModelChain) {
        $isFastModel = ($candidateModel -match 'lightning|bolt')
        $modelMaxTokens = if ($MaxOutputTokens -gt 0) {
            $MaxOutputTokens
        } elseif ($candidateModel -match 'bolt') {
            1536
        } elseif ($candidateModel -match 'lightning') {
            4096
        } elseif ($NoThinking) {
            8192
        } else {
            16384
        }

        $sendDisableThinking = $isFastModel -or $NoThinking
        $triedWithoutThinkingKwargs = $false
        $rateAttempt = 0
        $maxRateRetries = 1

        while ($true) {
            $payloadObj = @{
                model       = $candidateModel
                messages    = $Messages
                temperature = 0.1
                max_tokens  = $modelMaxTokens
                stream      = $false
            }
            if ($sendDisableThinking) {
                $payloadObj["chat_template_kwargs"] = @{
                    enable_thinking = $false
                }
            }
            $payload = $payloadObj | ConvertTo-Json -Depth 10
            $payloadBytes = $Utf8NoBom.GetBytes($payload)

            try {
                $webResp = Invoke-WebRequest -Uri "https://integrate.api.nvidia.com/v1/chat/completions" `
                    -Method Post `
                    -Headers $headers `
                    -Body $payloadBytes `
                    -TimeoutSec $EffectiveTimeout `
                    -UseBasicParsing

                $rawJson = ""
                if ($webResp.RawContentStream) {
                    if ($webResp.RawContentStream.CanSeek) {
                        $webResp.RawContentStream.Position = 0
                    }
                    $sr = [System.IO.StreamReader]::new($webResp.RawContentStream, [System.Text.Encoding]::UTF8, $true, 4096, $true)
                    try {
                        $rawJson = $sr.ReadToEnd()
                    } finally {
                        $sr.Dispose()
                    }
                } else {
                    $rawJson = $webResp.Content
                }
                $response = $rawJson | ConvertFrom-Json

                if ($response.choices -and $response.choices.Count -gt 0) {
                    $finishReason = [string]$response.choices[0].finish_reason
                    $candidateContent = $response.choices[0].message.content
                    if ([string]::IsNullOrWhiteSpace($candidateContent)) {
                        $reasoningContent = $response.choices[0].message.reasoning_content
                        $extraHint = if (-not [string]::IsNullOrWhiteSpace($reasoningContent)) {
                            " (reasoning max_tokens=$modelMaxTokens sinirini doldurdu; -MaxOutputTokens artirin veya -NoThinking deneyin)"
                        } else {
                            ""
                        }
                        $lastError = "[$candidateModel] Bos content dondu (finish_reason: $finishReason)$extraHint"
                        Write-Warning "Fallback: $candidateModel bos yanit dondu (finish_reason: $finishReason)$extraHint, sonraki model deneniyor..."
                        $fallbackCount++
                        break
                    }

                    if ($finishReason -eq "length") {
                        $wasTruncated = $true
                        Write-Warning "UYARI: $candidateModel yaniti max_tokens ($modelMaxTokens) sinirina ulasarak yarida kesildi (finish_reason: length). Kesilen yanit onbellege yazilmayacak; tam cikti icin -MaxOutputTokens degerini artirin."
                    }

                    $totalStopwatch.Stop()
                    $durationSec = [math]::Round($totalStopwatch.Elapsed.TotalSeconds, 1)
                    $content = $candidateContent
                    $usedModel = $candidateModel
                    if ($response.usage) {
                        $promptTok = if ($response.usage.prompt_tokens) { [int]$response.usage.prompt_tokens } else { 0 }
                        $completionTok = if ($response.usage.completion_tokens) { [int]$response.usage.completion_tokens } else { 0 }
                        $totalTok = if ($response.usage.total_tokens) { [int]$response.usage.total_tokens } else { ($promptTok + $completionTok) }
                    }
                    $succeeded = $true
                    break
                } else {
                    $lastError = "[$candidateModel] Yanit icinde choices alani bos."
                    $fallbackCount++
                    break
                }
            } catch {
                $statusCode = 0
                if ($_.Exception.Response) {
                    try { $statusCode = [int]$_.Exception.Response.StatusCode } catch {}
                }

                $errDetail = ""
                if ($_.ErrorDetails -and $_.ErrorDetails.Message) {
                    $errDetail = $_.ErrorDetails.Message
                } elseif ($_.Exception.Response) {
                    try {
                        $respStream = $_.Exception.Response.GetResponseStream()
                        if ($respStream) {
                            $reader = [System.IO.StreamReader]::new($respStream, [System.Text.Encoding]::UTF8)
                            $errDetail = $reader.ReadToEnd()
                            $reader.Dispose()
                        }
                    } catch {}
                }
                if ([string]::IsNullOrWhiteSpace($errDetail)) {
                    $errDetail = $_.Exception.Message
                }

                $lastError = "[$candidateModel] HTTP $statusCode - $errDetail"
                if ($statusCode -in @(401, 403)) {
                    break
                }

                if ($statusCode -in @(400, 422) -and $sendDisableThinking -and -not $isFastModel -and -not $triedWithoutThinkingKwargs) {
                    $triedWithoutThinkingKwargs = $true
                    $sendDisableThinking = $false
                    Write-Warning "$candidateModel enable_thinking=false parametresini desteklemiyor (HTTP $statusCode), standart modda yeniden deneniyor..."
                    continue
                }

                if ($statusCode -eq 429 -and $rateAttempt -lt $maxRateRetries) {
                    $rateAttempt++
                    $waitMs = 2500
                    try {
                        $retryAfterRaw = $_.Exception.Response.Headers["Retry-After"]
                        $parsedSec = 0
                        if ($retryAfterRaw -and [int]::TryParse($retryAfterRaw, [ref]$parsedSec)) {
                            if ($parsedSec -ge 1 -and $parsedSec -le 10) {
                                $waitMs = $parsedSec * 1000
                            }
                        }
                    } catch {}
                    Write-Warning "Rate limit (HTTP 429) on $candidateModel, waiting $($waitMs)ms before retry..."
                    Start-Sleep -Milliseconds $waitMs
                    continue
                }

                Write-Warning "Fallback: $candidateModel basarisiz (HTTP $statusCode), sonraki model deneniyor..."
                $fallbackCount++
                break
            }
        }

        if ($succeeded -or $lastError -match 'HTTP (401|403)\b') {
            break
        }
    }

    if ($totalStopwatch.IsRunning) {
        $totalStopwatch.Stop()
    }

    return [PSCustomObject]@{
        Succeeded     = $succeeded
        WasTruncated  = $wasTruncated
        FallbackCount = $fallbackCount
        LastError     = $lastError
        Content       = $content
        UsedModel     = $usedModel
        PromptTok     = $promptTok
        CompletionTok = $completionTok
        TotalTok      = $totalTok
        DurationSec   = $durationSec
    }
}
