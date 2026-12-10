# Compact dependency-free WPF Markdown renderer for Windows PowerShell 5.1.
# Exported entrypoint: New-MarkdownView([string]$Text)

if (-not ('System.Windows.Controls.RichTextBox' -as [type])) {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
}

$script:MdBrushCache = @{}
$script:MdUiFont = New-Object System.Windows.Media.FontFamily('Segoe UI')
$script:MdMonoFont = New-Object System.Windows.Media.FontFamily('Consolas')

function Get-MdBrush {
    param([string]$Hex)
    if (-not $script:MdBrushCache.ContainsKey($Hex)) {
        $brush = ([System.Windows.Media.BrushConverter]::new()).ConvertFromString($Hex)
        if ($brush.CanFreeze) { $brush.Freeze() }
        $script:MdBrushCache[$Hex] = $brush
    }
    return $script:MdBrushCache[$Hex]
}

function New-MdThickness {
    param([double]$L, [double]$T = $L, [double]$R = $L, [double]$B = $T)
    return (New-Object System.Windows.Thickness($L, $T, $R, $B))
}

function Open-MdSafeUrl {
    param([Uri]$Uri)
    # Only allow absolute http/https URLs with a host; never launch local files, UNC paths, scripts, or custom schemes.
    if ($null -eq $Uri -or -not $Uri.IsAbsoluteUri -or $Uri.Scheme -notin @('http', 'https') -or [string]::IsNullOrWhiteSpace($Uri.Host)) { return }
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo -Property @{ FileName = $Uri.AbsoluteUri; UseShellExecute = $true }
        $null = [System.Diagnostics.Process]::Start($psi)
    } catch {
        # Keep viewer alive if browser launch fails.
    }
}

function Find-MdCodeSpanEnd {
    param([string]$Text, [int]$Start)
    $len = $Text.Length
    $ticks = 1
    while (($Start + $ticks) -lt $len -and $Text[$Start + $ticks] -eq '`') { $ticks++ }
    $tickStr = '`' * $ticks
    $j = $Start + $ticks
    while ($j -le ($len - $ticks)) {
        if ($Text.Substring($j, $ticks) -eq $tickStr -and
            (($j + $ticks) -ge $len -or $Text[$j + $ticks] -ne '`') -and
            ($j -eq 0 -or $Text[$j - 1] -ne '`')) {
            return @{ Ticks = $ticks; CloseAt = $j }
        }
        $j++
    }
    return @{ Ticks = $ticks; CloseAt = -1 }
}

function Find-MdBalanced {
    param([string]$Text, [int]$Start, [char]$OpenCh, [char]$CloseCh)
    $depth = 1
    $j = $Start + 1
    while ($j -lt $Text.Length) {
        $c = $Text[$j]
        if ($c -eq '\' -and ($j + 1) -lt $Text.Length) { $j += 2; continue }
        if ($c -eq $OpenCh) { $depth++ }
        elseif ($c -eq $CloseCh) {
            $depth--
            if ($depth -eq 0) { return $j }
        }
        $j++
    }
    return -1
}

function Find-MdInlineClose {
    param([string]$Text, [int]$Start, [string]$Delim, [bool]$WordBoundary = $false)
    $dLen = $Delim.Length
    $len = $Text.Length
    $i = $Start
    while ($i -le ($len - $dLen)) {
        $ch = $Text[$i]
        if ($ch -eq '\' -and ($i + 1) -lt $len) { $i += 2; continue }
        if ($ch -eq '`') {
            $span = Find-MdCodeSpanEnd -Text $Text -Start $i
            $i = if ($span.CloseAt -ge 0) { $span.CloseAt + $span.Ticks } else { $i + $span.Ticks }
            continue
        }
        $runLen = 0
        while (($i + $runLen) -lt $len -and $Text[$i + $runLen] -eq $Delim[0]) { $runLen++ }
        if ($runLen -gt 0) {
            $closePos = if ($runLen -eq $dLen) { $i } elseif ($runLen -eq 3 -and $dLen -in @(1, 2)) { $i + $runLen - $dLen } else { -1 }
            if ($closePos -ge 0 -and ($i -gt $Start) -and (-not [char]::IsWhiteSpace($Text[$i - 1]))) {
                $boundaryOk = (-not $WordBoundary) -or (($closePos + $dLen) -ge $len) -or (-not [char]::IsLetterOrDigit($Text[$closePos + $dLen]))
                if ($boundaryOk) { return $closePos }
            }
            $i += $runLen
            continue
        }
        $i++
    }
    return -1
}

function Add-MdInlines {
    param([System.Windows.Documents.InlineCollection]$Inlines, [string]$Text, [int]$Depth = 0)
    if ([string]::IsNullOrEmpty($Text)) { return }
    if ($Depth -gt 8) { $Inlines.Add((New-Object System.Windows.Documents.Run($Text))); return }

    $asciiPunct = '!"#$%&''()*+,-./:;<=>?@[\]^_`{|}~'
    $buf = New-Object System.Text.StringBuilder
    $len = $Text.Length
    $i = 0
    $flush = {
        if ($buf.Length -gt 0) {
            $Inlines.Add((New-Object System.Windows.Documents.Run($buf.ToString())))
            $null = $buf.Clear()
        }
    }

    while ($i -lt $len) {
        $ch = $Text[$i]
        if ($ch -eq '\' -and ($i + 1) -lt $len -and $asciiPunct.IndexOf($Text[$i + 1]) -ge 0) {
            $null = $buf.Append($Text[$i + 1]); $i += 2; continue
        }

        if ($ch -eq '`') {
            $span = Find-MdCodeSpanEnd -Text $Text -Start $i
            if ($span.CloseAt -ge 0) {
                & $flush
                $code = $Text.Substring($i + $span.Ticks, $span.CloseAt - ($i + $span.Ticks))
                if ($code.Length -ge 2 -and $code[0] -eq ' ' -and $code[$code.Length - 1] -eq ' ' -and $code.Trim().Length -gt 0) {
                    $code = $code.Substring(1, $code.Length - 2)
                }
                $Inlines.Add((New-Object System.Windows.Documents.Run($code) -Property @{
                    FontFamily = $script:MdMonoFont; Background = Get-MdBrush '#10151F'; Foreground = Get-MdBrush '#D6E2F5'
                }))
                $i = $span.CloseAt + $span.Ticks; continue
            }
            $null = $buf.Append(('`' * $span.Ticks)); $i += $span.Ticks; continue
        }

        if ($ch -eq '[' -and -not ($i -gt 0 -and $Text[$i - 1] -eq '!')) {
            $closeBracket = Find-MdBalanced -Text $Text -Start $i -OpenCh '[' -CloseCh ']'
            if ($closeBracket -gt $i -and ($closeBracket + 1) -lt $len -and $Text[$closeBracket + 1] -eq '(') {
                $closeParen = Find-MdBalanced -Text $Text -Start ($closeBracket + 1) -OpenCh '(' -CloseCh ')'
                if ($closeParen -gt ($closeBracket + 1)) {
                    & $flush
                    $label = $Text.Substring($i + 1, $closeBracket - $i - 1)
                    $target = $Text.Substring($closeBracket + 2, $closeParen - $closeBracket - 2).Trim()
                    if ($target -match '^(<([^>]+)>|(\S+))\s+([''"]).*\4$') {
                        $target = if ($Matches[2]) { $Matches[2] } else { $Matches[3] }
                    } elseif ($target.StartsWith('<') -and $target.EndsWith('>') -and $target.Length -ge 2) {
                        $target = $target.Substring(1, $target.Length - 2).Trim()
                    }
                    $uri = $null
                    $isHttp = (-not [string]::IsNullOrWhiteSpace($target)) -and
                              [System.Uri]::TryCreate($target, [System.UriKind]::Absolute, [ref]$uri) -and
                              ($null -ne $uri) -and ($uri.Scheme -in @('http', 'https')) -and (-not [string]::IsNullOrWhiteSpace($uri.Host))
                    if ($isHttp) {
                        $el = New-Object System.Windows.Documents.Hyperlink -Property @{
                            NavigateUri = $uri; Foreground = Get-MdBrush '#7AA2F7'
                            TextDecorations = [System.Windows.TextDecorations]::Underline
                            Cursor = [System.Windows.Input.Cursors]::Hand; ToolTip = $uri.AbsoluteUri
                        }
                        $el.Add_RequestNavigate({ param($sender, $e) $e.Handled = $true; Open-MdSafeUrl -Uri $sender.NavigateUri })
                    } else {
                        # Local files, UNC paths, executables, and non-http/https schemes stay non-clickable text with full target tooltip.
                        $el = New-Object System.Windows.Documents.Span -Property @{
                            Foreground = Get-MdBrush '#8FA6C8'
                            ToolTip = "Link not clickable (only http/https allowed): $target"
                        }
                    }
                    Add-MdInlines -Inlines $el.Inlines -Text $label -Depth ($Depth + 1)
                    if ($el.Inlines.Count -eq 0) { $el.Inlines.Add((New-Object System.Windows.Documents.Run($label))) }
                    $Inlines.Add($el)
                    $i = $closeParen + 1; continue
                }
            }
        }

        if ($ch -eq '*' -or $ch -eq '_') {
            $isUnderscore = ($ch -eq '_')
            $prevWord = $isUnderscore -and ($i -gt 0) -and [char]::IsLetterOrDigit($Text[$i - 1])
            $handled = $false
            foreach ($mLen in @(3, 2, 1)) {
                if (($i + $mLen) -lt $len -and $Text.Substring($i, $mLen) -eq ([string]$ch * $mLen) -and
                    $Text[$i + $mLen] -ne $ch -and (-not [char]::IsWhiteSpace($Text[$i + $mLen])) -and (-not $prevWord)) {
                    $closeAt = Find-MdInlineClose -Text $Text -Start ($i + $mLen) -Delim ([string]$ch * $mLen) -WordBoundary $isUnderscore
                    if ($closeAt -gt ($i + $mLen)) {
                        & $flush
                        $inner = $Text.Substring($i + $mLen, $closeAt - ($i + $mLen))
                        if ($mLen -ge 2) {
                            $b = New-Object System.Windows.Documents.Bold -Property @{ Foreground = Get-MdBrush '#F2F5FA' }
                            if ($mLen -eq 3) {
                                $it = New-Object System.Windows.Documents.Italic
                                Add-MdInlines -Inlines $it.Inlines -Text $inner -Depth ($Depth + 1)
                                $b.Inlines.Add($it)
                            } else {
                                Add-MdInlines -Inlines $b.Inlines -Text $inner -Depth ($Depth + 1)
                            }
                            $Inlines.Add($b)
                        } else {
                            $it = New-Object System.Windows.Documents.Italic
                            Add-MdInlines -Inlines $it.Inlines -Text $inner -Depth ($Depth + 1)
                            $Inlines.Add($it)
                        }
                        $i = $closeAt + $mLen; $handled = $true; break
                    }
                }
            }
            if ($handled) { continue }
        }

        $null = $buf.Append($ch)
        $i++
    }
    & $flush
}

function Split-MdTableRow {
    param([string]$Line)
    $cells = New-Object System.Collections.Generic.List[string]
    $sb = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $Line.Length; $i++) {
        $c = $Line[$i]
        if ($c -eq '\' -and ($i + 1) -lt $Line.Length -and $Line[$i + 1] -eq '|') { $null = $sb.Append('|'); $i++ }
        elseif ($c -eq '|') { $cells.Add($sb.ToString().Trim()); $null = $sb.Clear() }
        else { $null = $sb.Append($c) }
    }
    $cells.Add($sb.ToString().Trim())
    if ($cells.Count -gt 0 -and $cells[0] -eq '') { $cells.RemoveAt(0) }
    if ($cells.Count -gt 0 -and $cells[$cells.Count - 1] -eq '') { $cells.RemoveAt($cells.Count - 1) }
    return ,$cells.ToArray()
}

function Test-MdTableSeparator {
    param([string]$Line)
    return ($Line -match '^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)+\|?\s*$') -or ($Line -match '^\s*\|\s*:?-{2,}:?\s*\|\s*$')
}

function New-MdTableCell {
    param([string]$Text, [System.Windows.TextAlignment]$Align, [bool]$IsHeader)
    $cp = New-Object System.Windows.Documents.Paragraph -Property @{ Margin = (New-MdThickness 0); TextAlignment = $Align }
    if ($IsHeader) {
        $cp.FontWeight = [System.Windows.FontWeights]::SemiBold
        $cp.Foreground = Get-MdBrush '#EDF2FA'
    }
    Add-MdInlines -Inlines $cp.Inlines -Text $Text
    return (New-Object System.Windows.Documents.TableCell($cp) -Property @{
        BorderBrush = Get-MdBrush '#2E3748'; BorderThickness = (New-MdThickness 0 0 1 1); Padding = (New-MdThickness 8 5 8 5)
    })
}

function Add-MdListBlock {
    param([System.Windows.Documents.BlockCollection]$Blocks, [string[]]$Lines, [ref]$Index, [int]$MinIndent, [bool]$Ordered, [int]$Depth)
    $list = New-Object System.Windows.Documents.List -Property @{
        Margin = (New-MdThickness 0 2 0 6); Padding = (New-MdThickness 20 0 0 0); MarkerOffset = 6
        MarkerStyle = if ($Ordered) { [System.Windows.TextMarkerStyle]::Decimal } elseif ($Depth -gt 0) { [System.Windows.TextMarkerStyle]::Circle } else { [System.Windows.TextMarkerStyle]::Disc }
    }
    $firstItem = $true
    $lastItem = $null
    while ($Index.Value -lt $Lines.Length -and $Lines[$Index.Value] -match '^(\s*)(?:([-*+])|(\d{1,9})([.)]))\s+(.*)$') {
        $indent = $Matches[1].Length
        $itemOrd = -not [string]::IsNullOrEmpty($Matches[3])
        $itemText = $Matches[5]
        if ($indent -lt $MinIndent) { break }
        if ($indent -gt $MinIndent -and $null -ne $lastItem) {
            Add-MdListBlock -Blocks $lastItem.Blocks -Lines $Lines -Index $Index -MinIndent $indent -Ordered $itemOrd -Depth ($Depth + 1)
            continue
        }
        if ($itemOrd -ne $Ordered) { break }
        if ($firstItem -and $Ordered -and [int]$Matches[3] -gt 0) { $list.StartIndex = [int]$Matches[3] }
        $firstItem = $false
        $p = New-Object System.Windows.Documents.Paragraph -Property @{ Margin = (New-MdThickness 0 1 0 2); LineHeight = 20 }
        Add-MdInlines -Inlines $p.Inlines -Text $itemText
        $lastItem = New-Object System.Windows.Documents.ListItem($p)
        $list.ListItems.Add($lastItem)
        $Index.Value++
    }
    if ($list.ListItems.Count -gt 0) { $Blocks.Add($list) }
}

function Add-MdBlocks {
    param([System.Windows.Documents.BlockCollection]$Blocks, [string[]]$Lines, [int]$Depth = 0)
    $i = 0; $count = $Lines.Length
    while ($i -lt $count) {
        $line = $Lines[$i]
        if ($line -match '^\s*$') { $i++; continue }

        # Fenced code block (including unfinished streamed fences reaching EOF)
        if ($line -match '^\s{0,3}(`{3,}|~{3,})(.*)$') {
            $fenceChar = $Matches[1][0]; $fenceLen = $Matches[1].Length; $lang = $Matches[2].Trim(); $i++
            $codeLines = New-Object System.Collections.Generic.List[string]
            $closePat = '^\s{0,3}' + [regex]::Escape([string]$fenceChar) + '{' + $fenceLen + ',}\s*$'
            while ($i -lt $count) {
                if ($Lines[$i] -match $closePat) { $i++; break }
                $codeLines.Add($Lines[$i]); $i++
            }
            $sec = New-Object System.Windows.Documents.Section -Property @{
                Background = Get-MdBrush '#0E1219'; BorderBrush = Get-MdBrush '#283142'
                BorderThickness = (New-MdThickness 1); Padding = (New-MdThickness 10 8 10 8); Margin = (New-MdThickness 0 6 0 6)
            }
            if (-not [string]::IsNullOrEmpty($lang)) {
                $langP = New-Object System.Windows.Documents.Paragraph -Property @{
                    Margin = (New-MdThickness 0 0 0 4); FontFamily = $script:MdMonoFont; FontSize = 11; Foreground = Get-MdBrush '#7F8EA8'
                }
                $langP.Inlines.Add((New-Object System.Windows.Documents.Run($lang)))
                $sec.Blocks.Add($langP)
            }
            $codeP = New-Object System.Windows.Documents.Paragraph -Property @{
                Margin = (New-MdThickness 0); FontFamily = $script:MdMonoFont; FontSize = 12.5; Foreground = Get-MdBrush '#CFD8E8'; LineHeight = 18
            }
            if ($codeLines.Count -eq 0) { $codeP.Inlines.Add((New-Object System.Windows.Documents.Run(''))) }
            else {
                for ($k = 0; $k -lt $codeLines.Count; $k++) {
                    if ($k -gt 0) { $codeP.Inlines.Add((New-Object System.Windows.Documents.LineBreak)) }
                    $codeP.Inlines.Add((New-Object System.Windows.Documents.Run($codeLines[$k])))
                }
            }
            $sec.Blocks.Add($codeP); $Blocks.Add($sec); continue
        }

        # Horizontal rule
        if ($line -match '^\s{0,3}(?:(\*\s*){3,}|(-\s*){3,}|(_\s*){3,})$') {
            $Blocks.Add((New-Object System.Windows.Documents.Paragraph -Property @{
                Margin = (New-MdThickness 0 8 0 8); FontSize = 1; BorderBrush = Get-MdBrush '#354156'; BorderThickness = (New-MdThickness 0 0 0 1)
            }))
            $i++; continue
        }

        # ATX heading
        if ($line -match '^\s{0,3}(#{1,6})\s+(.*?)\s*$') {
            $lvl = $Matches[1].Length
            $sizes = @(20.0, 17.5, 15.5, 14.5, 13.5, 13.0)
            $hp = New-Object System.Windows.Documents.Paragraph -Property @{
                FontSize = $sizes[$lvl - 1]; Margin = (New-MdThickness 0 10 0 4)
                FontWeight = if ($lvl -le 3) { [System.Windows.FontWeights]::Bold } else { [System.Windows.FontWeights]::SemiBold }
                Foreground = if ($lvl -le 2) { Get-MdBrush '#EDF2FA' } else { Get-MdBrush '#D8E2F2' }
            }
            if ($lvl -le 2) {
                $hp.Padding = New-MdThickness 0 0 0 3; $hp.BorderBrush = Get-MdBrush '#2C3649'; $hp.BorderThickness = New-MdThickness 0 0 0 1
            }
            Add-MdInlines -Inlines $hp.Inlines -Text (($Matches[2] -replace '\s+#+\s*$', '').Trim())
            $Blocks.Add($hp); $i++; continue
        }

        # Blockquote
        if ($line -match '^\s{0,3}>\s?(.*)$' -and $Depth -lt 8) {
            $qLines = New-Object System.Collections.Generic.List[string]
            while ($i -lt $count -and $Lines[$i] -match '^\s{0,3}>\s?(.*)$') { $qLines.Add($Matches[1]); $i++ }
            $bq = New-Object System.Windows.Documents.Section -Property @{
                BorderBrush = Get-MdBrush '#4E6B99'; BorderThickness = (New-MdThickness 3 0 0 0); Background = Get-MdBrush '#141923'
                Foreground = Get-MdBrush '#C8D3E6'; Padding = (New-MdThickness 10 6 8 6); Margin = (New-MdThickness 0 6 0 6)
            }
            Add-MdBlocks -Blocks $bq.Blocks -Lines $qLines.ToArray() -Depth ($Depth + 1)
            $Blocks.Add($bq); continue
        }

        # Pipe table
        if ($line.Contains('|') -and ($i + 1) -lt $count -and (Test-MdTableSeparator -Line $Lines[$i + 1])) {
            $headers = Split-MdTableRow -Line $line; $sepCells = Split-MdTableRow -Line $Lines[$i + 1]
            $colCount = [Math]::Max(1, $headers.Length)
            $aligns = New-Object System.Windows.TextAlignment[] $colCount
            for ($c = 0; $c -lt $colCount; $c++) {
                $s = if ($c -lt $sepCells.Length) { $sepCells[$c] } else { '---' }
                $aligns[$c] = if ($s.StartsWith(':') -and $s.EndsWith(':')) { [System.Windows.TextAlignment]::Center } elseif ($s.EndsWith(':')) { [System.Windows.TextAlignment]::Right } else { [System.Windows.TextAlignment]::Left }
            }
            $table = New-Object System.Windows.Documents.Table -Property @{
                CellSpacing = 0; Margin = (New-MdThickness 0 6 0 6); BorderBrush = Get-MdBrush '#2E3748'; BorderThickness = (New-MdThickness 1 1 0 0)
            }
            for ($c = 0; $c -lt $colCount; $c++) { $table.Columns.Add((New-Object System.Windows.Documents.TableColumn)) }
            $headRg = New-Object System.Windows.Documents.TableRowGroup
            $headRow = New-Object System.Windows.Documents.TableRow -Property @{ Background = Get-MdBrush '#1D2535' }
            for ($c = 0; $c -lt $colCount; $c++) { $headRow.Cells.Add((New-MdTableCell -Text $headers[$c] -Align $aligns[$c] -IsHeader $true)) }
            $headRg.Rows.Add($headRow); $table.RowGroups.Add($headRg)
            $i += 2; $bodyRg = New-Object System.Windows.Documents.TableRowGroup; $rIdx = 0
            while ($i -lt $count -and $Lines[$i].Contains('|') -and $Lines[$i] -notmatch '^\s*$' -and $Lines[$i] -notmatch '^\s{0,3}(`{3,}|~{3,}|#{1,6}\s|>)') {
                $vals = Split-MdTableRow -Line $Lines[$i]
                $row = New-Object System.Windows.Documents.TableRow
                if (($rIdx % 2) -eq 1) { $row.Background = Get-MdBrush '#141A24' }
                for ($c = 0; $c -lt $colCount; $c++) {
                    $row.Cells.Add((New-MdTableCell -Text $(if ($c -lt $vals.Length) { $vals[$c] } else { '' }) -Align $aligns[$c] -IsHeader $false))
                }
                $bodyRg.Rows.Add($row); $rIdx++; $i++
            }
            if ($bodyRg.Rows.Count -gt 0) { $table.RowGroups.Add($bodyRg) }
            $Blocks.Add($table); continue
        }

        # Ordered or unordered list
        if ($line -match '^(\s*)(?:([-*+])|(\d{1,9})([.)]))\s+(.*)$') {
            $refI = [ref]$i
            Add-MdListBlock -Blocks $Blocks -Lines $Lines -Index $refI -MinIndent $Matches[1].Length -Ordered (-not [string]::IsNullOrEmpty($Matches[3])) -Depth 0
            $i = $refI.Value; continue
        }

        # Paragraph
        $pLines = New-Object System.Collections.Generic.List[string]
        while ($i -lt $count) {
            $pl = $Lines[$i]
            if ($pl -match '^\s*$') { break }
            if ($pLines.Count -gt 0 -and ($pl -match '^\s{0,3}(`{3,}|~{3,}|#{1,6}\s+)' -or
                $pl -match '^\s{0,3}(?:(\*\s*){3,}|(-\s*){3,}|(_\s*){3,})$' -or
                ($pl -match '^\s{0,3}>' -and $Depth -lt 8) -or $pl -match '^(\s*)(?:[-*+]|\d{1,9}[.)])\s+' -or
                ($pl.Contains('|') -and ($i + 1) -lt $count -and (Test-MdTableSeparator -Line $Lines[$i + 1])))) { break }
            $pLines.Add($pl); $i++
        }
        $para = New-Object System.Windows.Documents.Paragraph -Property @{ Margin = (New-MdThickness 0 0 0 8); LineHeight = 20 }
        $seg = New-Object System.Text.StringBuilder
        for ($k = 0; $k -lt $pLines.Count; $k++) {
            $hardBreak = $pLines[$k].EndsWith('  ') -and ($k -lt ($pLines.Count - 1))
            if ($seg.Length -gt 0) { $null = $seg.Append(' ') }
            $null = $seg.Append($pLines[$k].Trim())
            if ($hardBreak) {
                Add-MdInlines -Inlines $para.Inlines -Text $seg.ToString()
                $null = $seg.Clear(); $para.Inlines.Add((New-Object System.Windows.Documents.LineBreak))
            }
        }
        if ($seg.Length -gt 0) { Add-MdInlines -Inlines $para.Inlines -Text $seg.ToString() }
        $Blocks.Add($para)
    }
}

function New-MarkdownView {
    param([string]$Text)

    $doc = New-Object System.Windows.Documents.FlowDocument -Property @{
        PagePadding = (New-MdThickness 0); FontFamily = $script:MdUiFont; FontSize = 13.5
        Foreground = Get-MdBrush '#E7EAF0'; TextAlignment = [System.Windows.TextAlignment]::Left
    }
    if (-not [string]::IsNullOrEmpty($Text)) {
        $lines = ($Text -replace "`r`n", "`n" -replace "`r", "`n").Split("`n")
        Add-MdBlocks -Blocks $doc.Blocks -Lines $lines -Depth 0
    }

    $rtb = New-Object System.Windows.Controls.RichTextBox -Property @{
        Document = $doc; IsReadOnly = $true; IsReadOnlyCaretVisible = $true; IsDocumentEnabled = $true
        BorderThickness = (New-MdThickness 0); Padding = (New-MdThickness 0); Margin = (New-MdThickness 0)
        Background = [System.Windows.Media.Brushes]::Transparent; Foreground = Get-MdBrush '#E7EAF0'
        FontFamily = $script:MdUiFont; FontSize = 13.5; AcceptsReturn = $false
        VerticalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Disabled
        HorizontalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Disabled
    }
    $rtb.Add_PreviewMouseWheel({
        param($sender, $e)
        if (-not $e.Handled) {
            $svVar = Get-Variable -Name TranscriptScroll -Scope Script -ErrorAction SilentlyContinue
            if ($null -ne $svVar -and $svVar.Value -is [System.Windows.UIElement]) {
                $e.Handled = $true
                $wheelArgs = New-Object System.Windows.Input.MouseWheelEventArgs($e.MouseDevice, $e.Timestamp, $e.Delta)
                $wheelArgs.RoutedEvent = [System.Windows.UIElement]::MouseWheelEvent
                $wheelArgs.Source = $sender
                $svVar.Value.RaiseEvent($wheelArgs)
            }
        }
    })
    return $rtb
}
