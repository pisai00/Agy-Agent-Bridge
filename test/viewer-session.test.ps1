$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../bin/viewer-session.ps1')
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
    Write-Output 'Viewer session tests passed'
} finally {
    if ([IO.Path]::GetFullPath($root).StartsWith([IO.Path]::GetTempPath(), [StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
