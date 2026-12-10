param([string]$RunDir)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../bin/viewer.ps1') -RunDir $RunDir -SmokeTest -UiTest
$script:CardsPanel.Children.Clear()
Add-TranscriptCard @{Kind='result'; Status='SUCCESS'; Label='Result - SUCCESS'; Text='Visible result'; Key='test-result'; DetailJson='{"status":"SUCCESS"}'}
$panel = $script:CardsPanel.Children[0].Child
if ($panel.Children[0].Text -ne 'Result - SUCCESS') { throw 'Missing result label' }
if ($panel.Children[1].Text -ne 'Visible result') { throw 'Missing result body' }
$script:CardsPanel.Children.Clear()
Add-TranscriptCard @{Kind='stderr'; Label='Diagnostics'; Text='Visible error'; Key='test-stderr'}
if ($script:CardsPanel.Children[0].Child.Children[0].Text -ne 'Diagnostics') { throw 'Missing diagnostics label' }
Write-Output 'Card contents passed'
