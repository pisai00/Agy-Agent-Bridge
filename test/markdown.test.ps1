$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
    throw 'test/markdown.test.ps1 requires an STA thread (run powershell.exe -STA).'
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$repoRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path $repoRoot 'bin\markdown.ps1'
if (-not (Test-Path -LiteralPath $modulePath -PathType Leaf)) {
    throw "Missing module: $modulePath"
}
. $modulePath

$script:PassCount = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw "Assertion failed: $Message"
    }
    $script:PassCount++
}

function Assert-Equal {
    param($Actual, $Expected, [string]$Message)
    if ($Actual -ne $Expected) {
        throw "Assertion failed ($Message): expected [$Expected], got [$Actual]"
    }
    $script:PassCount++
}

function Assert-Contains {
    param([string]$Text, [string]$Substring, [string]$Message)
    if ([string]::IsNullOrEmpty($Text) -or $Text.IndexOf($Substring, [System.StringComparison]::Ordinal) -lt 0) {
        throw "Assertion failed ($Message): expected to find [$Substring] in [$Text]"
    }
    $script:PassCount++
}

function Get-InlineText {
    param([System.Windows.Documents.Inline]$Inline)
    if ($Inline -is [System.Windows.Documents.Run]) { return $Inline.Text }
    if ($Inline -is [System.Windows.Documents.LineBreak]) { return "`n" }
    if ($Inline -is [System.Windows.Documents.Span]) {
        $sb = New-Object System.Text.StringBuilder
        foreach ($child in $Inline.Inlines) {
            $null = $sb.Append((Get-InlineText $child))
        }
        return $sb.ToString()
    }
    return ''
}

function Get-AllInlines {
    param([System.Windows.Documents.BlockCollection]$Blocks)
    $out = New-Object System.Collections.Generic.List[System.Windows.Documents.Inline]
    $walkInlines = $null
    $walkInlines = {
        param([System.Windows.Documents.InlineCollection]$Inlines)
        foreach ($inl in $Inlines) {
            $out.Add($inl)
            if ($inl -is [System.Windows.Documents.Span]) {
                & $walkInlines $inl.Inlines
            }
        }
    }
    $walkBlocks = $null
    $walkBlocks = {
        param([System.Windows.Documents.BlockCollection]$BlkColl)
        foreach ($b in $BlkColl) {
            if ($b -is [System.Windows.Documents.Paragraph]) {
                & $walkInlines $b.Inlines
            } elseif ($b -is [System.Windows.Documents.Section]) {
                & $walkBlocks $b.Blocks
            } elseif ($b -is [System.Windows.Documents.List]) {
                foreach ($li in $b.ListItems) { & $walkBlocks $li.Blocks }
            } elseif ($b -is [System.Windows.Documents.Table]) {
                foreach ($rg in $b.RowGroups) {
                    foreach ($row in $rg.Rows) {
                        foreach ($cell in $row.Cells) { & $walkBlocks $cell.Blocks }
                    }
                }
            }
        }
    }
    & $walkBlocks $Blocks
    return ,$out.ToArray()
}

function Get-DocText {
    param([System.Windows.Controls.RichTextBox]$Rtb)
    $tr = New-Object System.Windows.Documents.TextRange($Rtb.Document.ContentStart, $Rtb.Document.ContentEnd)
    return $tr.Text
}

# 1. Control configuration, wrapping, and auto-height
$longText = ('Word ' * 60).Trim()
$rtbWrap = New-MarkdownView $longText
Assert-True ($rtbWrap -is [System.Windows.Controls.RichTextBox]) 'New-MarkdownView returns RichTextBox'
Assert-Equal $rtbWrap.IsReadOnly $true 'RichTextBox is read-only'
Assert-Equal $rtbWrap.IsDocumentEnabled $true 'RichTextBox enables FlowDocument interactivity'
Assert-Equal $rtbWrap.VerticalScrollBarVisibility ([System.Windows.Controls.ScrollBarVisibility]::Disabled) 'Vertical scroll disabled'
Assert-Equal $rtbWrap.HorizontalScrollBarVisibility ([System.Windows.Controls.ScrollBarVisibility]::Disabled) 'Horizontal scroll disabled'
Assert-Equal $rtbWrap.Document.PagePadding.Left 0 'Zero FlowDocument PagePadding'

$rtbWrap.Measure((New-Object System.Windows.Size(600, [double]::PositiveInfinity)))
$wideHeight = $rtbWrap.DesiredSize.Height
$rtbWrap.Measure((New-Object System.Windows.Size(180, [double]::PositiveInfinity)))
$narrowHeight = $rtbWrap.DesiredSize.Height
Assert-True ($wideHeight -gt 0) 'Wide desired height is positive'
Assert-True ($narrowHeight -gt $wideHeight) "Wrapping increases height at narrow width ($narrowHeight > $wideHeight)"

# 2. Headings, bold, italic, inline code, identifier underscores
$mdInline = @"
# Main Heading
## Sub Heading
### Third Heading

Paragraph with **bold text**, *italic text*, ***bold italic***, ``inline_code`` and plain snake_case_id.
"@
$rtbInline = New-MarkdownView $mdInline
$blocksInline = @($rtbInline.Document.Blocks)
Assert-True ($blocksInline.Count -ge 4) 'Heading and paragraph blocks created'
Assert-Equal $blocksInline[0].FontSize 20.0 'H1 font size'
Assert-Equal $blocksInline[1].FontSize 17.5 'H2 font size'
Assert-Equal $blocksInline[2].FontSize 15.5 'H3 font size'

$inlines = Get-AllInlines $rtbInline.Document.Blocks
$boldTexts = @($inlines | Where-Object { $_ -is [System.Windows.Documents.Bold] } | ForEach-Object { Get-InlineText $_ })
$italicTexts = @($inlines | Where-Object { $_ -is [System.Windows.Documents.Italic] } | ForEach-Object { Get-InlineText $_ })
$codeRuns = @($inlines | Where-Object { $_ -is [System.Windows.Documents.Run] -and $_.FontFamily.Source -eq 'Consolas' } | ForEach-Object { $_.Text })
Assert-True ($boldTexts -contains 'bold text') 'Bold inline parsed'
Assert-True ($boldTexts -contains 'bold italic') 'Bold+italic outer Bold parsed'
Assert-True ($italicTexts -contains 'italic text') 'Italic inline parsed'
Assert-True ($italicTexts -contains 'bold italic') 'Bold+italic inner Italic parsed'
Assert-True ($codeRuns -contains 'inline_code') 'Inline code uses Consolas'
Assert-Contains (Get-DocText $rtbInline) 'snake_case_id' 'Underscores inside identifiers stay literal'
Assert-True ($italicTexts -notcontains 'case') 'snake_case_id did not trigger italic'

# 3. Fenced code block preserves literal ** and whitespace
$mdFence = @"
Before fence.

``````powershell
function Test-Demo {
    `$val = "**not bold**"
        Write-Output "[not a link](https://example.com)"
}
``````
"@
$rtbFence = New-MarkdownView $mdFence
$fenceSections = @($rtbFence.Document.Blocks | Where-Object { $_ -is [System.Windows.Documents.Section] })
Assert-Equal $fenceSections.Count 1 'Fenced code renders as Section'
$fenceInlines = Get-AllInlines $fenceSections[0].Blocks
Assert-Equal (@($fenceInlines | Where-Object { $_ -is [System.Windows.Documents.Bold] })).Count 0 'No Bold inside fenced code'
Assert-Equal (@($fenceInlines | Where-Object { $_ -is [System.Windows.Documents.Hyperlink] })).Count 0 'No Hyperlink inside fenced code'
$fenceText = Get-DocText $rtbFence
Assert-Contains $fenceText '    $val = "**not bold**"' 'Indented code and literal ** preserved'
Assert-Contains $fenceText '        Write-Output "[not a link](https://example.com)"' 'Deep indentation and literal link preserved'

# 4. Unfinished streaming fence
$mdStream = @"
Streaming reply:

``````python
def stream():
    return "**unfinished**"
"@
$rtbStream = New-MarkdownView $mdStream
$streamSections = @($rtbStream.Document.Blocks | Where-Object { $_ -is [System.Windows.Documents.Section] })
Assert-Equal $streamSections.Count 1 'Unfinished streamed fence still renders as Section'
$streamInlines = Get-AllInlines $streamSections[0].Blocks
Assert-Equal (@($streamInlines | Where-Object { $_ -is [System.Windows.Documents.Bold] })).Count 0 'No Bold inside unfinished fence'
Assert-Contains (Get-DocText $rtbStream) '    return "**unfinished**"' 'Unfinished fence body preserved literally'

# 5. Ordered & unordered lists (including nested)
$mdLists = @"
- alpha
- **beta**
  - nested item

1. first
2. second
"@
$rtbLists = New-MarkdownView $mdLists
$lists = @($rtbLists.Document.Blocks | Where-Object { $_ -is [System.Windows.Documents.List] })
Assert-Equal $lists.Count 2 'Unordered and ordered lists created'
Assert-Equal $lists[0].MarkerStyle ([System.Windows.TextMarkerStyle]::Disc) 'Unordered list uses Disc'
Assert-Equal $lists[0].ListItems.Count 2 'Unordered list has 2 top-level items'
Assert-Equal $lists[1].MarkerStyle ([System.Windows.TextMarkerStyle]::Decimal) 'Ordered list uses Decimal'
Assert-Equal $lists[1].ListItems.Count 2 'Ordered list has 2 items'
$listText = Get-DocText $rtbLists
Assert-Contains $listText 'nested item' 'Nested list item rendered'

# 6. Blockquote and horizontal rule
$mdQuoteHr = @"
> Quoted **text** line

---

After rule
"@
$rtbQuoteHr = New-MarkdownView $mdQuoteHr
$bqSections = @($rtbQuoteHr.Document.Blocks | Where-Object { $_ -is [System.Windows.Documents.Section] })
Assert-Equal $bqSections.Count 1 'Blockquote renders as Section'
$bqInlines = Get-AllInlines $bqSections[0].Blocks
Assert-True ((@($bqInlines | Where-Object { $_ -is [System.Windows.Documents.Bold] })).Count -eq 1) 'Blockquote supports inline bold'
$hrParas = @($rtbQuoteHr.Document.Blocks | Where-Object { $_ -is [System.Windows.Documents.Paragraph] -and $_.BorderThickness.Bottom -eq 1 -and $_.FontSize -eq 1 })
Assert-Equal $hrParas.Count 1 'Horizontal rule rendered'

# 7. Pipe table
$mdTable = @"
| Name | Count |
| :--- | ---: |
| **Alpha** | ``42`` |
| Beta | 7 |
"@
$rtbTable = New-MarkdownView $mdTable
$tables = @($rtbTable.Document.Blocks | Where-Object { $_ -is [System.Windows.Documents.Table] })
Assert-Equal $tables.Count 1 'Pipe table created'
Assert-Equal $tables[0].Columns.Count 2 'Table has 2 columns'
Assert-Equal $tables[0].RowGroups.Count 2 'Table has header and body row groups'
Assert-Equal $tables[0].RowGroups[1].Rows.Count 2 'Table body has 2 rows'
$rightCellPara = @($tables[0].RowGroups[1].Rows[0].Cells[1].Blocks)[0]
Assert-Equal $rightCellPara.TextAlignment ([System.Windows.TextAlignment]::Right) 'Right column alignment applied'
$tableText = Get-DocText $rtbTable
Assert-Contains $tableText 'Alpha' 'Table cell content present'
Assert-Contains $tableText '42' 'Table inline code cell present'

# 8. Allowed vs blocked links (never opened during test)
$mdLinks = @"
Allowed: [Docs](https://example.com/path?x=1) and [LocalWeb](http://localhost:8080/ok).
Blocked: [JS](javascript:alert(1)), [File](file:///C:/Windows/win.ini), [UNC](\\server\share\doc.txt), [Exe](C:\Windows\System32\cmd.exe), [Ps1](./run.ps1), [Readme](README.md), [Scheme](ms-msdt:/id).
"@
$rtbLinks = New-MarkdownView $mdLinks
$linkInlines = Get-AllInlines $rtbLinks.Document.Blocks
$hyperlinks = @($linkInlines | Where-Object { $_ -is [System.Windows.Documents.Hyperlink] })
Assert-Equal $hyperlinks.Count 2 'Only http and https links become Hyperlinks'
$hrefs = @($hyperlinks | ForEach-Object { $_.NavigateUri.AbsoluteUri })
Assert-True ($hrefs -contains 'https://example.com/path?x=1') 'HTTPS link allowed'
Assert-True ($hrefs -contains 'http://localhost:8080/ok') 'HTTP link allowed'

$blockedSpans = @($linkInlines | Where-Object { $_ -is [System.Windows.Documents.Span] -and -not ($_ -is [System.Windows.Documents.Hyperlink]) -and $null -ne $_.ToolTip })
Assert-Equal $blockedSpans.Count 7 'All 7 non-http/https links rendered as non-clickable Spans with tooltips'
$blockedTips = ($blockedSpans | ForEach-Object { [string]$_.ToolTip }) -join "`n"
Assert-Contains $blockedTips 'javascript:alert(1)' 'Blocked javascript scheme tooltip preserves target'
Assert-Contains $blockedTips '\\server\share\doc.txt' 'Blocked UNC path tooltip preserves target'
Assert-Contains $blockedTips 'C:\Windows\System32\cmd.exe' 'Blocked executable tooltip preserves target'
Assert-Contains $blockedTips 'README.md' 'Local file link tooltip preserves full target'

# 9. Raw XAML/HTML preservation, unclosed syntax, empty input, and wheel forwarding
$mdRaw = '<TextBlock Text="boom"/> <script>alert(1)</script> ![alt](https://example.com/a.png) **unclosed'
$rtbRaw = New-MarkdownView $mdRaw
$rawText = Get-DocText $rtbRaw
Assert-Contains $rawText '<TextBlock Text="boom"/>' 'Raw XAML preserved literally'
Assert-Contains $rawText '<script>alert(1)</script>' 'Raw HTML preserved literally'
Assert-Contains $rawText '![alt](https://example.com/a.png)' 'Unsupported image syntax preserved literally'
Assert-Contains $rawText '**unclosed' 'Unclosed bold preserved literally'
Assert-Equal (@((Get-AllInlines $rtbRaw.Document.Blocks) | Where-Object { $_ -is [System.Windows.Documents.Hyperlink] })).Count 0 'Image syntax did not become clickable Hyperlink'

$rtbEmpty = New-MarkdownView ''
Assert-True ($rtbEmpty -is [System.Windows.Controls.RichTextBox]) 'Empty string returns RichTextBox'
$rtbNull = New-MarkdownView $null
Assert-True ($rtbNull -is [System.Windows.Controls.RichTextBox]) 'Null string returns RichTextBox'

# Wheel forwarding to $script:TranscriptScroll when available
$script:TranscriptScroll = New-Object System.Windows.Controls.ScrollViewer
$script:ForwardedWheelCount = 0
$wheelHandler = [System.Windows.Input.MouseWheelEventHandler]{
    param($s, $e)
    $script:ForwardedWheelCount++
}
$script:TranscriptScroll.AddHandler([System.Windows.UIElement]::MouseWheelEvent, $wheelHandler, $true)
$rtbWheel = New-MarkdownView 'Wheel test'
$wheelArgs = New-Object System.Windows.Input.MouseWheelEventArgs([System.Windows.Input.Mouse]::PrimaryDevice, 0, -120)
$wheelArgs.RoutedEvent = [System.Windows.UIElement]::PreviewMouseWheelEvent
$wheelArgs.Source = $rtbWheel
$rtbWheel.RaiseEvent($wheelArgs)
Assert-Equal $script:ForwardedWheelCount 1 'Mouse wheel forwards to $script:TranscriptScroll'

$script:TranscriptScroll = $null
$wheelArgs2 = New-Object System.Windows.Input.MouseWheelEventArgs([System.Windows.Input.Mouse]::PrimaryDevice, 1, -120)
$wheelArgs2.RoutedEvent = [System.Windows.UIElement]::PreviewMouseWheelEvent
$wheelArgs2.Source = $rtbWheel
$rtbWheel.RaiseEvent($wheelArgs2)
Assert-Equal $script:ForwardedWheelCount 1 'Mouse wheel safely no-ops when $script:TranscriptScroll is null'

Write-Output "PASS: $script:PassCount assertions passed."
