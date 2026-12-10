# Local workbench routing and per-conversation draft persistence.
function Get-WorkbenchKey {
    param([string]$Value)
    $hash = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($Value)))).Replace('-','').ToLowerInvariant() }
    finally { $hash.Dispose() }
}

function Get-DraftKey {
    param([string]$RunDir)
    $m = Read-ManifestSafe (Join-Path $RunDir 'manifest.json')
    $cid = [string](Get-Prop $m 'conversationId')
    $scope = Normalize-WorkspacePath ([string](Get-Prop $m 'cwd'))
    if (-not $cid) { $cid = Normalize-WorkspacePath $RunDir }
    return Get-WorkbenchKey ($scope + "`n" + $cid)
}

function Write-WorkbenchJson {
    param([string]$Path, $Value)
    $temp = $Path + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
    Write-Utf8NoBom $temp ($Value | ConvertTo-Json -Depth 6)
    try { Move-Item -LiteralPath $temp -Destination $Path -Force -ErrorAction Stop }
    finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force } }
}

function Read-WorkbenchDraft {
    param([string]$Root, [string]$Key)
    if ($Key -notmatch '^[a-f0-9]{64}$') { throw 'Invalid draft key.' }
    $record = Read-ManifestSafe (Join-Path (Join-Path $Root 'drafts') ($Key + '.json'))
    return [string](Get-Prop $record 'text')
}

function Write-WorkbenchDraft {
    param([string]$Root, [string]$Key, [AllowEmptyString()][string]$Text)
    if ($Key -notmatch '^[a-f0-9]{64}$') { throw 'Invalid draft key.' }
    Write-WorkbenchJson (Join-Path (Join-Path $Root 'drafts') ($Key + '.json')) @{text=$Text; updatedAt=[DateTime]::UtcNow.ToString('o')}
}

function Initialize-WorkbenchInstance {
    param([string]$Root, [string]$RunDir)
    $null = [IO.Directory]::CreateDirectory((Join-Path $Root 'inbox'))
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $name = 'Local\AGYWorkbench-' + (Get-WorkbenchKey ($sid + (Normalize-WorkspacePath $Root)))
    $mutex = [Threading.Mutex]::new($false,$name)
    try { $owned = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned=$true }
    if ($owned) { return $mutex }
    $request = Join-Path (Join-Path $Root 'inbox') ([Guid]::NewGuid().ToString('N') + '.json')
    try { Write-WorkbenchJson $request @{runDir=$RunDir; requestedAt=[DateTime]::UtcNow.ToString('o')} }
    catch { $mutex.Dispose(); throw }
    # If the previous window exits during handoff, this process becomes the owner.
    for ($attempt=0; $attempt -lt 30; $attempt++) {
        if (-not (Test-Path -LiteralPath $request)) { $mutex.Dispose(); return $null }
        try { $owned=$mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned=$true }
        if ($owned) { Remove-Item -LiteralPath $request -Force; return $mutex }
        Start-Sleep -Milliseconds 100
    }
    $mutex.Dispose()
    return $null
}

function Get-ToolPresentation {
    param($History)
    $command=''; $output=''; $errorText=''; $duration=$null
    foreach ($step in $History) {
        $info = Get-Prop $step 'tool_info'
        $parameters = Get-Prop $info 'parameters'
        foreach ($field in @('CommandLine','command','command_line','cmd','Path','path','file_path')) {
            $value=Get-Prop $parameters $field
            if ($null -ne $value -and [string]$value -ne '') { $command=[string]$value; break }
        }
        $value=Get-Prop $info 'output'
        if ($null -ne $value) { $output=if ($value -is [string]) { $value } else { ConvertTo-JsonSafe $value } }
        $err=Get-Prop $info 'error'
        if ($null -ne $err) { $errorText=[string](Get-Prop $err 'message'); if (-not $errorText) { $errorText=ConvertTo-JsonSafe $err } }
        $value=Get-Prop $step 'duration_seconds'
        if ($null -ne $value) { $duration=$value }
    }
    $summary = if ($errorText) { 'Error: ' + $errorText } else { $output }
    $summary = ($summary -replace '\s+',' ').Trim()
    if ($summary.Length -gt 240) { $summary=$summary.Substring(0,237)+'...' }
    return @{Command=$command; Summary=$summary; Output=$output; Duration=$duration; Error=$errorText}
}
