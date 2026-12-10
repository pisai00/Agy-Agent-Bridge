$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../bin/viewer-session.ps1')
. (Join-Path $PSScriptRoot '../bin/viewer-stream.ps1')
$root = Join-Path ([IO.Path]::GetTempPath()) ('agy-args-' + [Guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($root)
try {
    $capture = Join-Path $root 'capture.mjs'
    Write-Utf8NoBom -Path $capture -Text 'console.log(JSON.stringify(process.argv.slice(2)))'
    $expected = @('has spaces', 'embedded"quote', 'C:\trailing slash\', '', '$(literal)&', [string][char]0x4E2D)
    $output = Join-Path $root 'out.json'
    $proc = Start-Process -FilePath (Resolve-NodeExecutable) -ArgumentList (Format-WindowsArgumentList -Arguments (@($capture) + $expected)) -WindowStyle Hidden -RedirectStandardOutput $output -PassThru
    $null = $proc.Handle
    if (-not $proc.WaitForExit(10000)) { throw 'Argument capture timed out' }
    $actual = Get-Content -LiteralPath $output -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($actual.Count -ne $expected.Count) { throw "Argument count mismatch: expected $($expected.Count), actual $($actual.Count), raw $([IO.File]::ReadAllText($output))" }
    for ($i = 0; $i -lt $expected.Count; $i++) {
        if ($actual[$i] -cne $expected[$i]) { throw "Argument mismatch at $i" }
    }
    $text = 'Literal $(not-executed) & "quoted"' + "`r`n" + [char]0x4E2D + '  '
    $prompt = Join-Path $root 'prompt.txt'
    Write-Utf8NoBom -Path $prompt -Text $text
    if ([IO.File]::ReadAllText($prompt) -cne $text) { throw 'Prompt changed' }
    foreach ($status in @('running', 'interrupted', 'agent_failed', 'timed_out', 'incomplete')) {
        $elig = Get-ComposerEligibility -Manifest ([pscustomobject]@{status=$status; conversationId='test'}) -EffectiveStatus $status
        if ($elig.Enabled) { throw "Unsafe eligibility: $status" }
    }
    $run = Join-Path $root 'saved-run'
    $null = [IO.Directory]::CreateDirectory($run)
    $manifestPath = Join-Path $run 'manifest.json'
    Write-Utf8NoBom -Path $manifestPath -Text '{"status":"running"}'
    $blocked = $false
    try { Move-RunToDeleted -RunDir $run -AllowedParent $root } catch { $blocked = $true }
    if (-not $blocked -or -not [IO.Directory]::Exists($run)) { throw 'Running run was deleted' }
    Write-Utf8NoBom -Path $manifestPath -Text '{"status":"process_completed"}'
    $blocked = $false
    try { Move-RunToDeleted -RunDir $run -AllowedParent $run } catch { $blocked = $true }
    if (-not $blocked) { throw 'Out-of-scope deletion allowed' }
    Write-Utf8NoBom -Path (Join-Path $run 'prompt.txt') -Text $text
    $destination = Move-RunToDeleted -RunDir $run -AllowedParent $root
    if ([IO.Directory]::Exists($run)) { throw 'Deleted run still exists in sidebar location' }
    if ([IO.File]::ReadAllText((Join-Path $destination 'prompt.txt')) -cne $text) { throw 'Deleted run cannot be recovered intact' }
    $eventsPath = Join-Path $root 'stream.ndjson'
    $cache = @{}
    $line = '{"text":"' + [char]0x4E2D + '"}' + "`n"
    $bytes = [Text.Encoding]::UTF8.GetBytes($line)
    [IO.File]::WriteAllBytes($eventsPath, $bytes[0..10])
    $state = Read-EventStream $eventsPath $cache
    if ($state.Events.Count -ne 0) { throw 'Incomplete UTF8 event was parsed' }
    $append = [IO.File]::Open($eventsPath,'Append','Write')
    try { $append.Write($bytes,11,$bytes.Length-11) } finally { $append.Dispose() }
    $state = Read-EventStream $eventsPath $cache
    if ($state.Events.Count -ne 1 -or $state.Events[0].text -cne [string][char]0x4E2D) { throw 'UTF8 append corrupted' }
    $readCount = $state.BytesRead
    $state = Read-EventStream $eventsPath $cache
    if ($state.BytesRead -ne $readCount) { throw 'Unchanged stream was reread' }
    Write-Utf8NoBom $eventsPath ('{}' + "`n")
    $state = Read-EventStream $eventsPath $cache
    if ($state.Events.Count -ne 1 -or $null -ne $state.Events[0].text) { throw 'Truncated stream was not reset' }
    Write-Utf8NoBom $eventsPath '{"final":true}'
    $state = Read-EventStream $eventsPath $cache
    if ($state.Events.Count -ne 0) { throw 'Unterminated line was parsed before completion' }
    $state = Read-EventStream $eventsPath $cache -Complete $true
    if ($state.Events.Count -ne 1 -or -not $state.Events[0].final) { throw 'Final line without newline lost' }
    Remove-Item -LiteralPath $eventsPath
    $state = Read-EventStream $eventsPath $cache
    if ($state.Events.Count -ne 0) { throw 'Missing stream retained stale events' }
    # A decoder can emit two UTF-16 chars for a four-byte sequence crossing reads.
    $emojiLine = '{"text":"' + [char]0xD83D + [char]0xDE00 + ('x' * 65535) + '"}' + "`n"
    $emojiBytes = [Text.Encoding]::UTF8.GetBytes($emojiLine)
    [IO.File]::WriteAllBytes($eventsPath,$emojiBytes[0..11])
    $state = Read-EventStream $eventsPath $cache
    $append = [IO.File]::Open($eventsPath,'Append','Write')
    try { $append.Write($emojiBytes,12,$emojiBytes.Length-12) } finally { $append.Dispose() }
    $state = Read-EventStream $eventsPath $cache
    if ($state.Events.Count -ne 1 -or $state.Events[0].text.Length -ne 65537) { throw 'Four-byte UTF8 boundary corrupted' }
    Write-Output 'Viewer session tests passed'
} finally {
    if ([IO.Path]::GetFullPath($root).StartsWith([IO.Path]::GetTempPath(), [StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
