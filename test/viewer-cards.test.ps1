param([string]$RunDir)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../bin/viewer.ps1') -RunDir $RunDir -SmokeTest -UiTest
$script:IsClosing = $false
if ($script:SummaryText.Text -notmatch '^2 turns') { throw "Prior conversation turn missing: $($script:SummaryText.Text); dir=$script:RunDirPath; keys=$($script:RunProjectionCache.Keys -join ', ')" }
if ($script:RunsListPanel.Children.Count -ne 3) { throw 'Conversation was not grouped in sidebar' }
if (@($script:CardVisualCache.Keys | Where-Object { $_ -like '*history*' }).Count -eq 0) { throw 'No historical message visuals' }
$first = $script:CardsPanel.Children[0]
Update-View -Force
if (-not [object]::ReferenceEquals($first, $script:CardsPanel.Children[0])) { throw 'Unchanged message element was rebuilt' }
$before = $script:RenderedCardCount
$line = '{"event":"step_update","step_update":{"step_index":2,"step_type":"tool","state":"ACTIVE","tool_name":"test_tool","tool_info":{"parameters":{"CommandLine":"node --test"}}}}' + "`n"
$line += '{"event":"step_update","step_update":{"step_index":2,"step_type":"tool","state":"DONE","tool_name":"test_tool","duration_seconds":1.25,"tool_info":{"output":"Tests passed","error":null}}}' + "`n"
[IO.File]::AppendAllText($script:EventsPath,$line)
Update-View
if ($script:RenderedCardCount -ne ($before+1)) { throw 'Tool ACTIVE/DONE should use one card' }
if (-not [object]::ReferenceEquals($first, $script:CardsPanel.Children[0])) { throw 'New events replaced historical message visuals' }
$toolVisual = @($script:CardVisualCache.GetEnumerator() | Where-Object { $_.Key -like '*complete|tool:2' })[0].Value.Element
if ($toolVisual.Children[0].Text -notlike '*1.25s*') { throw 'Tool duration missing' }
if ($toolVisual.Children[1].Text -ne 'node --test') { throw 'Command not visible without expanding' }
if ($toolVisual.Children[2].Text -ne 'Tests passed') { throw 'Tool output summary missing' }
$script:ComposerInput.Text='New unsent draft'
Save-CurrentDraft
$key=$script:DraftKey
Complete-SubmittedDraft @{DraftKey=$key;OriginalText='An older submission'}
if ($script:ComposerInput.Text -ne 'New unsent draft') { throw 'Completion cleared newer text' }
Complete-SubmittedDraft @{DraftKey=$key;OriginalText='New unsent draft'}
if ($script:ComposerInput.Text -ne '' -or $script:DraftMemory[$key] -ne '') { throw 'Accepted submission draft was not cleared' }
foreach ($button in $script:RunsListPanel.Children) {
    if ($button.ContextMenu.Items[0].Header -ne 'Delete local run...') { throw 'Missing delete menu' }
    if ($button.ContextMenu.Items[0].Tag -ne $button.Tag) { throw 'Delete targets wrong run' }
}
$script:CardsPanel.Children.Clear()
Add-TranscriptCard @{Kind='result'; Status='SUCCESS'; Label='Result - SUCCESS'; Text='Visible result'; Key='test-result'; DetailJson='{"status":"SUCCESS"}'}
$panel = $script:CardsPanel.Children[0].Child
if ($panel.Children[0].Text -ne 'Result - SUCCESS') { throw 'Missing result label' }
if ($panel.Children[1].Text -ne 'Visible result') { throw 'Missing result body' }
$script:CardsPanel.Children.Clear()
Add-TranscriptCard @{Kind='stderr'; Label='Diagnostics'; Text='Visible error'; Key='test-stderr'}
if ($script:CardsPanel.Children[0].Child.Children[0].Text -ne 'Diagnostics') { throw 'Missing diagnostics label' }
Write-Output 'Card contents passed'
