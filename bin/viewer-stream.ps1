# Incremental UTF-8 NDJSON reader. Keeps incomplete bytes/lines until the next append.
function Read-EventStream {
    param([string]$Path, [hashtable]$Cache, [bool]$Complete = $false)
    $signature = Get-FileSignature $Path
    if (-not $Cache.ContainsKey($Path)) {
        $Cache[$Path] = @{ Offset=0L; Pending=''; Decoder=[Text.Encoding]::UTF8.GetDecoder(); Events=(New-Object 'System.Collections.Generic.List[object]'); Signature=''; Warnings=0; BytesRead=0L }
    }
    $state = $Cache[$Path]
    $state.Transient = $false
    if ($signature -eq 'transient') { $state.Transient=$true; return $state }
    if ($signature -eq 'missing') {
        $state.Offset=0L; $state.Pending=''; $state.Decoder.Reset(); $state.Events.Clear(); $state.Signature='missing'; $state.Warnings=0
        return $state
    }
    if ($signature -eq $state.Signature) {
        if ($Complete) { Complete-EventStream $state }
        return $state
    }
    try { $stream = [IO.File]::Open($Path, 'Open', 'Read', ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)) }
    catch [IO.IOException] { $state.Transient=$true; return $state }
    try {
        $replaced = $false
        if ($state.Offset -gt 0 -and $stream.Length -ge $state.Offset -and $state.Anchor) {
            $replaced = (Get-StreamAnchor $stream $state.Offset) -cne $state.Anchor
        }
        if ($replaced -or $stream.Length -lt $state.Offset -or ($stream.Length -eq $state.Offset -and $signature -ne $state.Signature)) {
            $state.Offset=0L; $state.Pending=''; $state.Decoder.Reset(); $state.Events.Clear(); $state.Warnings=0
        }
        $null = $stream.Seek($state.Offset, 'Begin')
        $buffer = New-Object byte[] 65536
        $chars = New-Object char[] ([Text.Encoding]::UTF8.GetMaxCharCount(65536))
        while (($count = $stream.Read($buffer,0,$buffer.Length)) -gt 0) {
            $state.Offset += $count; $state.BytesRead += $count
            $n = $state.Decoder.GetChars($buffer,0,$count,$chars,0,$false)
            $state.Pending += [string]::new($chars,0,$n)
            while (($end = $state.Pending.IndexOf("`n")) -ge 0) {
                $line = $state.Pending.Substring(0,$end).TrimEnd("`r")
                $state.Pending = $state.Pending.Substring($end+1)
                if ([string]::IsNullOrWhiteSpace($line)) { continue }
                try { $state.Events.Add(($line | ConvertFrom-Json)) } catch { $state.Warnings++ }
            }
        }
        $state.Signature = $signature
        $state.Anchor = Get-StreamAnchor $stream $state.Offset
    } finally { $stream.Dispose() }
    if ($Complete) { Complete-EventStream $state }
    return $state
}

function Get-StreamAnchor {
    param($Stream, [long]$Offset)
    $size = [int][Math]::Min(64L,$Offset)
    $bytes = New-Object byte[] $size
    $null = $Stream.Seek($Offset-$size,'Begin')
    $read = $Stream.Read($bytes,0,$size)
    return [Convert]::ToBase64String($bytes,0,$read)
}

function Complete-EventStream {
    param($State)
    if ([string]::IsNullOrWhiteSpace($State.Pending)) { return }
    try {
        $event = $State.Pending | ConvertFrom-Json
        $State.Events.Add($event)
        $State.Pending = ''
    } catch { } # Keep a malformed final line visible as a pending/incomplete record.
}

function Get-ConversationRuns {
    param([string]$CurrentRunDir)
    $current = Read-ManifestSafe (Join-Path $CurrentRunDir 'manifest.json')
    $cid = [string](Get-Prop $current 'conversationId')
    $runs = Discover-SiblingRuns -CurrentRunDir $CurrentRunDir
    $selected = @($runs | Where-Object { $_.RunDir -eq $CurrentRunDir -or ($cid -and $_.ConversationId -eq $cid) })
    # Only local, same-workspace sibling records are read. Never follow arbitrary manifest paths.
    $ordered = New-Object 'System.Collections.Generic.List[object]'
    $pending = @($selected | Sort-Object SortTicks, RunDir)
    while ($pending.Count -gt 0) {
        $candidate = $null
        foreach ($run in $pending) {
            $m = Read-ManifestSafe (Join-Path $run.RunDir 'manifest.json')
            $prior = [string](Get-Prop $m 'priorRunDir')
            if (-not ($pending | Where-Object { (Normalize-WorkspacePath $_.RunDir) -eq (Normalize-WorkspacePath $prior) })) { $candidate=$run; break }
        }
        if ($null -eq $candidate) { $candidate=$pending[0] } # tolerate malformed cycles
        $ordered.Add($candidate)
        $pending = @($pending | Where-Object { $_.RunDir -ne $candidate.RunDir })
    }
    return ,$ordered.ToArray()
}
