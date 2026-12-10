# Session discovery, composer eligibility, and safe CLI launch helpers for viewer.ps1.
# Compatible with Windows PowerShell 5.1 (pure ASCII).

function Move-RunToDeleted {
    param([string]$RunDir, [string]$AllowedParent)
    $target = [IO.Path]::GetFullPath($RunDir).TrimEnd('\', '/')
    $parent = [IO.Path]::GetFullPath($AllowedParent).TrimEnd('\', '/')
    if ((Normalize-WorkspacePath ([IO.Path]::GetDirectoryName($target))) -ne (Normalize-WorkspacePath $parent)) {
        throw 'Only a direct sibling run can be deleted.'
    }
    # Reject redirected paths before moving any directory.
    $probe = Get-Item -LiteralPath $target -Force -ErrorAction Stop
    while ($null -ne $probe) {
        if ($probe.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Cannot delete a run through a linked directory.' }
        $probe = $probe.Parent
    }
    $manifest = Read-ManifestSafe (Join-Path $target 'manifest.json')
    $status = Get-EffectiveRunStatus $manifest
    if ((Get-Prop $manifest 'status') -eq 'running' -and ((Test-ProcessAliveSafe (Get-Prop $manifest 'pid')) -or (Test-ProcessAliveSafe (Get-Prop $manifest 'controllerPid')))) {
        throw 'The run still has a live process and cannot be deleted.'
    }
    if ($null -eq $manifest -or $status -notin @('process_completed','process_failed','agent_failed','failed','timed_out','timeout','incomplete','interrupted','cancelled')) {
        throw 'Only a stopped run with a readable manifest can be deleted.'
    }
    $trash = Join-Path $parent '.deleted-runs'
    if (Test-Path -LiteralPath $trash) {
        $item = Get-Item -LiteralPath $trash -Force
        if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Invalid deleted-runs directory.' }
    } else { $null = [IO.Directory]::CreateDirectory($trash) }
    $destination = Join-Path $trash (([IO.Path]::GetFileName($target)) + '-' + [Guid]::NewGuid().ToString('N'))
    if (-not ([IO.Path]::GetFullPath($destination)).StartsWith($trash + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid deletion destination.' }
    Move-Item -LiteralPath $target -Destination $destination -ErrorAction Stop
    return $destination
}

function Get-Prop {
    param($Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Collections.IDictionary]) {
        if ($Obj.Contains($Name)) { return $Obj[$Name] }
        return $null
    }
    $prop = $Obj.PSObject.Properties[$Name]
    if ($null -ne $prop) { return $prop.Value }
    return $null
}

function ConvertTo-JsonSafe {
    param($Value)
    if ($null -eq $Value) { return 'null' }
    try {
        return ($Value | ConvertTo-Json -Depth 15 -WarningAction SilentlyContinue)
    } catch {
        return [string]$Value
    }
}

function Get-FileSignature {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not [System.IO.File]::Exists($Path)) { return 'missing' }
    try {
        $fs = New-Object System.IO.FileStream(
            $Path,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
        )
        try {
            $len = $fs.Length
        } finally {
            $fs.Dispose()
        }
        $ticks = [System.IO.File]::GetLastWriteTimeUtc($Path).Ticks
        return "$len`:$ticks"
    } catch [System.UnauthorizedAccessException] {
        throw
    } catch [System.IO.IOException] {
        return 'transient'
    }
}

function Read-Utf8Shared {
    param([string]$Path, [string]$FallbackText = '')
    if ([string]::IsNullOrWhiteSpace($Path) -or -not [System.IO.File]::Exists($Path)) {
        return @{ Exists = $false; Text = ''; Transient = $false }
    }
    try {
        $fs = New-Object System.IO.FileStream(
            $Path,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
        )
        try {
            $utf8 = New-Object System.Text.UTF8Encoding($false)
            $sr = New-Object System.IO.StreamReader($fs, $utf8, $true)
            try {
                $content = $sr.ReadToEnd()
            } finally {
                $sr.Dispose()
            }
        } finally {
            $fs.Dispose()
        }
        return @{ Exists = $true; Text = $content; Transient = $false }
    } catch [System.UnauthorizedAccessException] {
        throw
    } catch [System.IO.IOException] {
        return @{ Exists = $true; Text = $FallbackText; Transient = $true }
    }
}

function Write-Utf8NoBom {
    param([string]$Path, [string]$Text)
    $parent = [System.IO.Path]::GetDirectoryName($Path)
    if (-not [string]::IsNullOrWhiteSpace($parent) -and -not [System.IO.Directory]::Exists($parent)) {
        $null = [System.IO.Directory]::CreateDirectory($parent)
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, [string]$Text, $utf8NoBom)
}

function Test-ProcessAliveSafe {
    param($PidValue)
    if ($null -eq $PidValue) { return $false }
    $pidInt = 0
    if (-not [int]::TryParse([string]$PidValue, [ref]$pidInt) -or $pidInt -le 0) { return $false }
    try {
        $p = Get-Process -Id $pidInt -ErrorAction SilentlyContinue
        return ($null -ne $p -and -not $p.HasExited)
    } catch {
        return $false
    }
}

function Read-ManifestSafe {
    param([string]$ManifestPath)
    $read = Read-Utf8Shared -Path $ManifestPath -FallbackText ''
    if (-not $read.Exists -or [string]::IsNullOrWhiteSpace($read.Text)) {
        return $null
    }
    try {
        return ($read.Text | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Get-EffectiveRunStatus {
    param($Manifest)
    if ($null -eq $Manifest) { return 'unknown' }
    $rawStatus = [string](Get-Prop $Manifest 'status')
    if ([string]::IsNullOrWhiteSpace($rawStatus)) { $rawStatus = 'unknown' }
    if ($rawStatus -eq 'running') {
        if ((Get-Prop $Manifest 'supportsCancel') -and -not (Test-ProcessAliveSafe (Get-Prop $Manifest 'controllerPid'))) { return 'interrupted' }
        $pidVal = Get-Prop $Manifest 'pid'
        if ($null -ne $pidVal -and -not (Test-ProcessAliveSafe $pidVal)) {
            return 'interrupted'
        }
    }
    return $rawStatus
}

function Normalize-WorkspacePath {
    param([string]$PathValue)
    if ([string]::IsNullOrWhiteSpace($PathValue)) { return '' }
    try {
        $trimmed = $PathValue.Trim()
        $full = [System.IO.Path]::GetFullPath($trimmed)
        if (Test-Path -LiteralPath $full) { $full = (Get-Item -LiteralPath $full -Force).FullName }
        if ($full.Length -gt 3) {
            $full = $full.TrimEnd('\', '/')
        }
        return $full.ToLowerInvariant()
    } catch {
        return $PathValue.Trim().TrimEnd('\', '/').ToLowerInvariant()
    }
}

function Get-PromptTitle {
    param(
        [string]$PromptText,
        [string]$FallbackTitle = 'AGY Session',
        [int]$MaxLength = 64
    )
    if (-not [string]::IsNullOrWhiteSpace($PromptText)) {
        $lines = $PromptText -split "`r?`n"
        foreach ($line in $lines) {
            $clean = ($line -replace '^\s*#{1,6}\s+', '' -replace '\s+', ' ').Trim()
            if (-not [string]::IsNullOrWhiteSpace($clean)) {
                if ($clean.Length -gt $MaxLength -and $MaxLength -gt 3) {
                    return ($clean.Substring(0, $MaxLength - 3).TrimEnd() + '...')
                }
                return $clean
            }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($FallbackTitle)) {
        $fb = $FallbackTitle.Trim()
        if ($fb.Length -gt $MaxLength -and $MaxLength -gt 3) {
            return ($fb.Substring(0, $MaxLength - 3).TrimEnd() + '...')
        }
        return $fb
    }
    return 'AGY Session'
}

function Get-ShortStatusLabel {
    param([string]$Status)
    switch ($Status) {
        'process_completed' { return 'completed' }
        'running'           { return 'running' }
        'interrupted'       { return 'interrupted' }
        'process_failed'    { return 'failed' }
        'agent_failed'      { return 'agent failed' }
        'failed'            { return 'failed' }
        'timed_out'         { return 'timed out' }
        'incomplete'        { return 'incomplete' }
        'launching'         { return 'launching' }
        default             { return $(if ([string]::IsNullOrWhiteSpace($Status)) { 'unknown' } else { $Status }) }
    }
}

function Discover-SiblingRuns {
    param([string]$CurrentRunDir)

    $results = New-Object System.Collections.Generic.List[object]
    if ([string]::IsNullOrWhiteSpace($CurrentRunDir) -or -not [System.IO.Directory]::Exists($CurrentRunDir)) {
        return ,$results.ToArray()
    }

    $currentFull = [System.IO.Path]::GetFullPath($CurrentRunDir)
    $currentNorm = Normalize-WorkspacePath $currentFull
    $currentManifest = Read-ManifestSafe (Join-Path $currentFull 'manifest.json')
    $currentCwdNorm = Normalize-WorkspacePath ([string](Get-Prop $currentManifest 'cwd'))

    $candidates = New-Object System.Collections.Generic.List[string]
    $candidates.Add($currentFull)

    $parentDir = [System.IO.Path]::GetDirectoryName($currentFull)
    if (-not [string]::IsNullOrWhiteSpace($parentDir) -and [System.IO.Directory]::Exists($parentDir)) {
        try {
            $dirs = [System.IO.Directory]::GetDirectories($parentDir)
            foreach ($dir in $dirs) {
                $dirNorm = Normalize-WorkspacePath $dir
                if ($dirNorm -eq $currentNorm) { continue }
                $candidates.Add($dir)
            }
        } catch {
            # Ignore inaccessible parent listing and retain current run.
        }
    }

    foreach ($dir in $candidates) {
        $isCurrent = ((Normalize-WorkspacePath $dir) -eq $currentNorm)
        $mPath = Join-Path $dir 'manifest.json'
        $pPath = Join-Path $dir 'prompt.txt'
        $ePath = Join-Path $dir 'events.ndjson'

        $hasManifest = [System.IO.File]::Exists($mPath)
        $hasPrompt = [System.IO.File]::Exists($pPath)
        $hasEvents = [System.IO.File]::Exists($ePath)
        if (-not $isCurrent -and -not $hasManifest -and -not $hasPrompt -and -not $hasEvents) {
            continue
        }

        $mObj = if ($hasManifest) { Read-ManifestSafe $mPath } else { $null }
        $sibCwdNorm = Normalize-WorkspacePath ([string](Get-Prop $mObj 'cwd'))

        if (-not $isCurrent -and -not [string]::IsNullOrWhiteSpace($currentCwdNorm)) {
            if ([string]::IsNullOrWhiteSpace($sibCwdNorm) -or $sibCwdNorm -ne $currentCwdNorm) {
                continue
            }
        }

        $pRead = Read-Utf8Shared -Path $pPath -FallbackText ''
        $folderName = [System.IO.Path]::GetFileName($dir)
        $runId = [string](Get-Prop $mObj 'runId')
        if ([string]::IsNullOrWhiteSpace($runId)) { $runId = $folderName }

        $title = Get-PromptTitle -PromptText $pRead.Text -FallbackTitle $runId -MaxLength 46
        $effStatus = Get-EffectiveRunStatus -Manifest $mObj
        $convId = [string](Get-Prop $mObj 'conversationId')
        $cwdRaw = [string](Get-Prop $mObj 'cwd')

        $sortTime = [DateTimeOffset]::MinValue
        $startedAtRaw = [string](Get-Prop $mObj 'startedAt')
        if (-not [string]::IsNullOrWhiteSpace($startedAtRaw)) {
            $parsedDto = [DateTimeOffset]::MinValue
            if ([DateTimeOffset]::TryParse($startedAtRaw, [ref]$parsedDto)) {
                $sortTime = $parsedDto
            }
        }
        if ($sortTime -eq [DateTimeOffset]::MinValue) {
            try {
                $sortTime = [DateTimeOffset]([System.IO.Directory]::GetLastWriteTimeUtc($dir))
            } catch {
                $sortTime = [DateTimeOffset]::UtcNow
            }
        }

        $timeLabel = if ($sortTime -ne [DateTimeOffset]::MinValue) { $sortTime.ToLocalTime().ToString('MM-dd HH:mm') } else { '' }

        $results.Add([pscustomobject]@{
            RunDir       = $dir
            RunId        = $runId
            Title        = $title
            Status       = $effStatus
            ShortStatus  = (Get-ShortStatusLabel $effStatus)
            ConversationId = $convId
            Cwd          = $cwdRaw
            TimeLabel    = $timeLabel
            SortTicks    = $sortTime.UtcTicks
            IsCurrent    = $isCurrent
        })
    }

    $sorted = $results | Sort-Object -Property @{ Expression = { $_.SortTicks }; Descending = $true }, @{ Expression = { $_.RunId }; Descending = $false }
    return ,@($sorted)
}

function Get-ComposerEligibility {
    param(
        $Manifest,
        [string]$EffectiveStatus,
        [bool]$PendingLaunch = $false
    )
    if ($PendingLaunch) {
        return @{
            Enabled = $false
            Code    = 'launching'
            Reason  = 'Launching resumed AGY turn... waiting for new run manifest.'
        }
    }
    if ($null -eq $Manifest) {
        return @{
            Enabled = $false
            Code    = 'no_manifest'
            Reason  = 'Manifest unavailable or still initializing; composer is disabled.'
        }
    }

    $convId = [string](Get-Prop $Manifest 'conversationId')
    $status = if ([string]::IsNullOrWhiteSpace($EffectiveStatus)) { Get-EffectiveRunStatus $Manifest } else { $EffectiveStatus }

    if ($status -eq 'running') {
        return @{
            Enabled = $false
            Code    = 'running'
            Reason  = 'AGY is currently running. Wait for completion before sending a follow-up.'
        }
    }
    if ($status -eq 'interrupted') {
        return @{
            Enabled = $false
            Code    = 'interrupted'
            Reason  = 'Run status is uncertain (interrupted). Inspect transcript; automatic resume is disabled.'
        }
    }
    if ($status -ne 'process_completed') {
        return @{
            Enabled = $false
            Code    = 'not_completed'
            Reason  = "Run status is '$status' (not process_completed). Resume is disabled."
        }
    }
    if ([string]::IsNullOrWhiteSpace($convId)) {
        return @{
            Enabled = $false
            Code    = 'missing_conversation_id'
            Reason  = 'No conversationId recorded in manifest; cannot resume this run.'
        }
    }

    return @{
        Enabled = $true
        Code    = 'ready'
        Reason  = 'Ctrl+Enter to send, Enter for newline.'
    }
}

function Format-WindowsArgument {
    param([AllowEmptyString()][string]$Value)
    if ($null -eq $Value) { return '""' }
    if ($Value.Length -eq 0) { return '""' }
    $escaped = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    return '"' + $escaped + '"'
}

function Format-WindowsArgumentList {
    param([string[]]$Arguments)
    if ($null -eq $Arguments -or $Arguments.Length -eq 0) { return '' }
    $quoted = New-Object System.Collections.Generic.List[string]
    foreach ($arg in $Arguments) {
        $quoted.Add((Format-WindowsArgument $arg))
    }
    return ($quoted -join ' ')
}

function Build-ResumeCliArguments {
    param(
        [Parameter(Mandatory = $true)][string]$BridgeScriptPath,
        [Parameter(Mandatory = $true)][string]$Cwd,
        [Parameter(Mandatory = $true)][string]$FromRunDir,
        [Parameter(Mandatory = $true)][string]$PromptFilePath,
        [Parameter(Mandatory = $true)][string]$NewRunDir,
        [string]$AgyCommand = '',
        [string]$StateDir = ''
    )
    $args = New-Object System.Collections.Generic.List[string]
    $args.Add($BridgeScriptPath)
    $args.Add('resume')
    $args.Add('--cwd')
    $args.Add($Cwd)
    $args.Add('--from-run')
    $args.Add($FromRunDir)
    $args.Add('--prompt-file')
    $args.Add($PromptFilePath)
    $args.Add('--run-dir')
    $args.Add($NewRunDir)
    $args.Add('--no-window')
    if (-not [string]::IsNullOrWhiteSpace($AgyCommand)) {
        $args.Add('--agy')
        $args.Add($AgyCommand)
    }
    if (-not [string]::IsNullOrWhiteSpace($StateDir)) {
        $args.Add('--state-dir')
        $args.Add($StateDir)
    }
    return ,$args.ToArray()
}

function New-ResumeSubmissionPaths {
    param([Parameter(Mandatory = $true)][string]$CurrentRunDir)

    $currentFull = [System.IO.Path]::GetFullPath($CurrentRunDir)
    $stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssfffZ')
    $shortId = [Guid]::NewGuid().ToString('N').Substring(0, 8)
    $subId = "$stamp-$shortId"

    $subDir = Join-Path (Join-Path $currentFull 'submissions') $subId
    $null = [System.IO.Directory]::CreateDirectory($subDir)

    $parentRunsDir = [System.IO.Path]::GetDirectoryName($currentFull)
    if ([string]::IsNullOrWhiteSpace($parentRunsDir)) {
        $parentRunsDir = $currentFull
    }

    $runStamp = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH-mm-ss-fffZ')
    $newRunDir = Join-Path $parentRunsDir "$runStamp-$shortId"
    while ([System.IO.Directory]::Exists($newRunDir) -or [System.IO.File]::Exists($newRunDir)) {
        $extra = [Guid]::NewGuid().ToString('N').Substring(0, 6)
        $newRunDir = Join-Path $parentRunsDir "$runStamp-$shortId-$extra"
    }

    return @{
        SubmissionId   = $subId
        SubmissionDir  = $subDir
        PromptFilePath = (Join-Path $subDir 'prompt.txt')
        StdoutLogPath  = (Join-Path $subDir 'cli-stdout.log')
        StderrLogPath  = (Join-Path $subDir 'cli-stderr.log')
        NewRunDir      = $newRunDir
        NewManifestPath = (Join-Path $newRunDir 'manifest.json')
    }
}

function Resolve-NodeExecutable {
    $cmd = Get-Command -Name 'node.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $cmd -and -not [string]::IsNullOrWhiteSpace($cmd.Source)) {
        return $cmd.Source
    }
    $cmdAny = Get-Command -Name 'node' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $cmdAny -and -not [string]::IsNullOrWhiteSpace($cmdAny.Source)) {
        return $cmdAny.Source
    }
    return 'node'
}

function Extract-CliFailureDetail {
    param(
        [string]$StderrText,
        [string]$StdoutText,
        $ExitCode = $null
    )
    $combined = if (-not [string]::IsNullOrWhiteSpace($StderrText)) { $StderrText } else { $StdoutText }
    $msg = ''
    if (-not [string]::IsNullOrWhiteSpace($combined)) {
        $lines = $combined -split "`r?`n"
        for ($i = $lines.Length - 1; $i -ge 0; $i--) {
            $ln = $lines[$i].Trim()
            if ([string]::IsNullOrWhiteSpace($ln)) { continue }
            if ($ln.StartsWith('{') -and $ln.EndsWith('}')) {
                try {
                    $obj = $ln | ConvertFrom-Json
                    $errVal = [string](Get-Prop $obj 'error')
                    if (-not [string]::IsNullOrWhiteSpace($errVal)) {
                        $msg = $errVal
                        break
                    }
                } catch {}
            }
            if ([string]::IsNullOrWhiteSpace($msg)) {
                $msg = $ln
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($msg)) {
        $msg = 'CLI exited before creating manifest.json.'
    } elseif ($msg.Length -gt 220) {
        $msg = $msg.Substring(0, 217) + '...'
    }
    if ($null -ne $ExitCode -and [string]$ExitCode -ne '') {
        return "$msg (exit $ExitCode)."
    }
    return "$msg"
}
