<#
.SYNOPSIS
    Nemotron Worker - Gizlilik, Gurultu Filtresi, Maskeleme ve Format Yardimcilari.
#>

$script:IgnoredDirNames = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@(
        '.git', 'node_modules', 'cache', 'yarn-cache', '.agents', '.venv', '__pycache__',
        '.next', '.nuxt', '.svelte-kit', '.turbo', '.cache', 'dist', 'build', 'out',
        'coverage', 'vendor', 'backups', 'bin', 'obj', 'target', 'logs'
    ),
    [System.StringComparer]::OrdinalIgnoreCase
)

$script:NoiseFileNames = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@(
        'package-lock.json', 'yarn.lock', 'pnpm-lock.yaml', 'composer.lock', 'Cargo.lock', 'poetry.lock'
    ),
    [System.StringComparer]::OrdinalIgnoreCase
)

function Test-IsSensitiveFile {
    param([string]$FullPath)

    if ([string]::IsNullOrWhiteSpace($FullPath)) { return $false }

    $dirPart = [System.IO.Path]::GetDirectoryName($FullPath)
    if (-not [string]::IsNullOrWhiteSpace($dirPart)) {
        foreach ($seg in ($dirPart -split '[\\/]')) {
            if ([string]::IsNullOrWhiteSpace($seg) -or $seg.EndsWith(':')) { continue }
            if ($script:IgnoredDirNames.Contains($seg)) {
                return $true
            }
        }
    }

    $fileName = [System.IO.Path]::GetFileName($FullPath)
    if (
        $fileName -imatch '^server\.cfg$' -or
        $fileName -imatch '^secrets?\.cfg$' -or
        $fileName -imatch '^permissions\.cfg$' -or
        $fileName -imatch '^\.env(\..+)?$' -or
        $fileName -imatch '\.(key|pem|pfx|p12)$' -or
        $fileName -imatch '^(id_rsa|id_ed25519|id_ecdsa)$' -or
        $fileName -imatch '^(credentials|service[-_]?account.*|.*secret.*)\.json$'
    ) {
        return $true
    }

    return $false
}

function Test-IsNoiseFile {
    param([string]$FullPath)

    if ([string]::IsNullOrWhiteSpace($FullPath)) { return $false }
    $fileName = [System.IO.Path]::GetFileName($FullPath)
    if ($script:NoiseFileNames.Contains($fileName)) { return $true }
    if ($fileName -imatch '\.(min\.js|min\.css|map|bundle\.js|chunk\.js)$') { return $true }
    return $false
}

function Get-RelativeDisplayPath {
    param([string]$FullPath, [string]$RootPath, [string]$WorkingPath)

    if ($FullPath.StartsWith($RootPath, [System.StringComparison]::OrdinalIgnoreCase)) {
        $rel = $FullPath.Substring($RootPath.Length).TrimStart('\', '/')
    } elseif ($FullPath.StartsWith($WorkingPath, [System.StringComparison]::OrdinalIgnoreCase)) {
        $rel = $FullPath.Substring($WorkingPath.Length).TrimStart('\', '/')
    } else {
        $rel = $FullPath
    }
    if ([string]::IsNullOrWhiteSpace($rel)) {
        return [System.IO.Path]::GetFileName($FullPath)
    }
    return $rel
}

function Format-TokenCount {
    param([double]$Count)
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    if ($Count -ge 1000) {
        return "$([math]::Round($Count / 1000.0, 1).ToString('0.#', $inv))k"
    }
    return "$([math]::Round($Count).ToString('0', $inv))"
}

function Protect-SensitiveContent {
    param([string]$Text)

    if ([string]::IsNullOrEmpty($Text)) { return $Text }

    $opts = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
    $result = $Text
    $result = [regex]::Replace($result, 'mysql_connection_string\s+["'']?[^"''\r\n]+["'']?', 'mysql_connection_string "[REDACTED_DB_CONN]"', $opts)
    $result = [regex]::Replace($result, '(sv_licenseKey|steam_webApiKey|rcon_password)(\s+)["'']?[^\s"''\r\n]+["'']?', '$1$2"[REDACTED_SECRET]"', $opts)
    $result = [regex]::Replace($result, 'https?://(?:ptb\.|canary\.)?discord(?:app)?\.com/api/webhooks/[0-9]+/[A-Za-z0-9_\-]+', '[REDACTED_DISCORD_WEBHOOK]', $opts)
    $result = [regex]::Replace($result, 'https?://hooks\.slack\.com/services/[A-Za-z0-9/_-]+', '[REDACTED_SLACK_WEBHOOK]', $opts)
    $result = [regex]::Replace($result, 'nvapi-[A-Za-z0-9_\-]{10,}', '[REDACTED_NVIDIA_KEY]', $opts)
    $result = [regex]::Replace($result, '(?:mysql|postgres(?:ql)?|mongodb(?:\+srv)?|redis)://[^:\s"''`]+:[^@\s"''`]+@[^\s"''`]+', '[REDACTED_CONNECTION_URI]', $opts)
    $result = [regex]::Replace($result, '(?:sk-[A-Za-z0-9_\-]{20,}|ghp_[A-Za-z0-9]{20,}|AIza[0-9A-Za-z_\-]{25,})', '[REDACTED_API_KEY]')
    return $result
}
