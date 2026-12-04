[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RunDir,
    [switch]$SmokeTest
)

$ErrorActionPreference = 'Stop'

if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
    [Console]::Error.WriteLine('viewer.ps1 requires a Windows PowerShell STA thread (run powershell.exe without -MTA).')
    exit 1
}

if ([string]::IsNullOrWhiteSpace($RunDir) -or -not (Test-Path -LiteralPath $RunDir -PathType Container)) {
    [Console]::Error.WriteLine("Run directory does not exist or is inaccessible: $RunDir")
    exit 1
}

$script:RunDirPath = (Resolve-Path -LiteralPath $RunDir).ProviderPath
$script:ManifestPath = Join-Path $script:RunDirPath 'manifest.json'
$script:PromptPath = Join-Path $script:RunDirPath 'prompt.txt'
$script:EventsPath = Join-Path $script:RunDirPath 'events.ndjson'
$script:StderrPath = Join-Path $script:RunDirPath 'stderr.log'

trap {
    [System.IO.File]::AppendAllText((Join-Path $script:RunDirPath 'viewer.log'), ($_ | Out-String))
    exit 1
}

$hasAnyInput = (Test-Path -LiteralPath $script:ManifestPath -PathType Leaf) -or
               (Test-Path -LiteralPath $script:PromptPath -PathType Leaf) -or
               (Test-Path -LiteralPath $script:EventsPath -PathType Leaf)
if (-not $hasAnyInput) {
    [Console]::Error.WriteLine("No AGY run files (manifest.json, prompt.txt, events.ndjson) found in: $script:RunDirPath")
    exit 1
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
. (Join-Path $PSScriptRoot 'markdown.ps1')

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

function ConvertFrom-HexColor {
    param([string]$Hex)
    return ([System.Windows.Media.BrushConverter]::new()).ConvertFromString($Hex)
}

function Get-FileSignature {
    param([string]$Path)
    if (-not [System.IO.File]::Exists($Path)) { return 'missing' }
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
    param([string]$Path, [string]$FallbackText)
    if (-not [System.IO.File]::Exists($Path)) {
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

$xamlText = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AGY Transcript Viewer"
        Width="980"
        Height="740"
        MinWidth="640"
        MinHeight="420"
        Background="#0F131A"
        Foreground="#E7EAF0"
        FontFamily="Segoe UI"
        WindowStartupLocation="CenterScreen">
    <Window.Resources>
        <Style TargetType="Button">
            <Setter Property="Background" Value="#202736"/>
            <Setter Property="Foreground" Value="#E7EAF0"/>
            <Setter Property="BorderBrush" Value="#3C465A"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="12,5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="6"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#2A3347"/>
                                <Setter TargetName="Bd" Property="BorderBrush" Value="#556585"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#181E2B"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="Expander">
            <Setter Property="Foreground" Value="#B9C5D9"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Expander">
                        <StackPanel>
                            <ToggleButton x:Name="HeaderSite"
                                          IsChecked="{Binding IsExpanded, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"
                                          Background="#141923"
                                          BorderBrush="#2C3546"
                                          BorderThickness="1"
                                          Padding="8,5"
                                          Cursor="Hand"
                                          HorizontalContentAlignment="Left">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="ToggleButton">
                                        <Border x:Name="ExpBd"
                                                Background="{TemplateBinding Background}"
                                                BorderBrush="{TemplateBinding BorderBrush}"
                                                BorderThickness="{TemplateBinding BorderThickness}"
                                                CornerRadius="6"
                                                Padding="{TemplateBinding Padding}">
                                            <StackPanel Orientation="Horizontal">
                                                <TextBlock x:Name="Arrow"
                                                           Text="+"
                                                           FontFamily="Consolas"
                                                           FontWeight="Bold"
                                                           Foreground="#7AA2F7"
                                                           Width="16"
                                                           VerticalAlignment="Center"/>
                                                <ContentPresenter Content="{TemplateBinding Content}"
                                                                  VerticalAlignment="Center"/>
                                            </StackPanel>
                                        </Border>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property="IsChecked" Value="True">
                                                <Setter TargetName="Arrow" Property="Text" Value="-"/>
                                            </Trigger>
                                            <Trigger Property="IsMouseOver" Value="True">
                                                <Setter TargetName="ExpBd" Property="Background" Value="#1B2230"/>
                                                <Setter TargetName="ExpBd" Property="BorderBrush" Value="#43526D"/>
                                            </Trigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                                <ContentPresenter ContentSource="Header"
                                                  TextElement.Foreground="#C4CFE2"
                                                  TextElement.FontSize="12"/>
                            </ToggleButton>
                            <ContentPresenter x:Name="ExpandSite"
                                              Visibility="Collapsed"
                                              Margin="0,6,0,0"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsExpanded" Value="True">
                                <Setter TargetName="ExpandSite" Property="Visibility" Value="Visible"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="#DCE2EE"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Cursor" Value="Hand"/>
        </Style>
    </Window.Resources>

    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <Border Grid.Row="0" Background="#161B24" BorderBrush="#2A3242" BorderThickness="0,0,0,1" Padding="18,12">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>

                <DockPanel Grid.Row="0" LastChildFill="True">
                    <Border x:Name="StatusBadge"
                            DockPanel.Dock="Right"
                            Background="#1B2332"
                            BorderBrush="#3D4B66"
                            BorderThickness="1"
                            CornerRadius="12"
                            Padding="10,4"
                            VerticalAlignment="Center">
                        <StackPanel Orientation="Horizontal">
                            <Ellipse x:Name="StatusDot" Width="8" Height="8" Fill="#6CA8FF" Margin="0,0,7,0" VerticalAlignment="Center"/>
                            <TextBlock x:Name="StatusText" Text="loading" FontSize="12" FontWeight="SemiBold" Foreground="#E7EAF0"/>
                        </StackPanel>
                    </Border>

                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <TextBlock Text="AGY Bridge Transcript" FontSize="16" FontWeight="SemiBold" Foreground="#F3F6FC" VerticalAlignment="Center"/>
                        <TextBox x:Name="RunIdBox"
                                 IsReadOnly="True"
                                 BorderThickness="0"
                                 Background="Transparent"
                                 Foreground="#8E9BB2"
                                 FontFamily="Consolas"
                                 FontSize="12"
                                 Margin="12,2,0,0"
                                 VerticalAlignment="Center"/>
                    </StackPanel>
                </DockPanel>

                <WrapPanel Grid.Row="1" Margin="0,8,0,0" Orientation="Horizontal">
                    <StackPanel Orientation="Horizontal" Margin="0,2,18,2">
                        <TextBlock Text="Conversation: " Foreground="#8895AD" FontSize="12"/>
                        <TextBox x:Name="ConversationIdBox"
                                 IsReadOnly="True"
                                 BorderThickness="0"
                                 Background="Transparent"
                                 Foreground="#D5DFEE"
                                 FontFamily="Consolas"
                                 FontSize="12"
                                 Text="(pending)"/>
                    </StackPanel>
                    <StackPanel Orientation="Horizontal" Margin="0,2,18,2">
                        <TextBlock Text="Model: " Foreground="#8895AD" FontSize="12"/>
                        <TextBlock x:Name="ModelText" Foreground="#D5DFEE" FontSize="12" Text="-"/>
                    </StackPanel>
                    <StackPanel Orientation="Horizontal" Margin="0,2,18,2">
                        <TextBlock Text="Workspace: " Foreground="#8895AD" FontSize="12"/>
                        <TextBox x:Name="WorkspaceBox"
                                 IsReadOnly="True"
                                 BorderThickness="0"
                                 Background="Transparent"
                                 Foreground="#B7C3D6"
                                 FontSize="12"
                                 Text="-"/>
                    </StackPanel>
                </WrapPanel>
            </Grid>
        </Border>

        <Border Grid.Row="1" Background="#12161E" BorderBrush="#232A38" BorderThickness="0,0,0,1" Padding="18,8">
            <DockPanel LastChildFill="False">
                <TextBlock x:Name="SummaryText"
                           DockPanel.Dock="Left"
                           Text="0 cards"
                           Foreground="#97A4BA"
                           FontSize="12"
                           VerticalAlignment="Center"/>

                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                    <TextBlock x:Name="UpdatedText"
                               Text=""
                               Foreground="#7A869B"
                               FontSize="11.5"
                               VerticalAlignment="Center"
                               Margin="0,0,14,0"/>
                    <CheckBox x:Name="FollowCheck"
                              Content="Follow"
                              IsChecked="True"
                              Margin="0,0,14,0"
                              VerticalAlignment="Center"/>
                    <Button x:Name="RefreshButton" Content="Refresh"/>
                </StackPanel>
            </DockPanel>
        </Border>

        <ScrollViewer x:Name="TranscriptScroll"
                      Grid.Row="2"
                      VerticalScrollBarVisibility="Auto"
                      HorizontalScrollBarVisibility="Disabled"
                      Background="#0F131A">
            <StackPanel x:Name="CardsPanel"
                        Margin="18,14,18,28"
                        MaxWidth="940"/>
        </ScrollViewer>

        <Border Grid.Row="3" Background="#12161E" BorderBrush="#232A38" BorderThickness="0,1,0,0" Padding="18,6">
            <DockPanel>
                <TextBlock x:Name="PollStatusText"
                           DockPanel.Dock="Right"
                           Text="Polling 800ms"
                           Foreground="#7A869B"
                           FontSize="11.5"
                           VerticalAlignment="Center"/>
                <TextBox x:Name="RunDirBox"
                         IsReadOnly="True"
                         BorderThickness="0"
                         Background="Transparent"
                         Foreground="#7A869B"
                         FontFamily="Consolas"
                         FontSize="11"
                         VerticalAlignment="Center"/>
            </DockPanel>
        </Border>
    </Grid>
</Window>
'@

$script:Window = [System.Windows.Markup.XamlReader]::Parse($xamlText)
$script:StatusBadge = $script:Window.FindName('StatusBadge')
$script:StatusDot = $script:Window.FindName('StatusDot')
$script:StatusText = $script:Window.FindName('StatusText')
$script:RunIdBox = $script:Window.FindName('RunIdBox')
$script:ConversationIdBox = $script:Window.FindName('ConversationIdBox')
$script:ModelText = $script:Window.FindName('ModelText')
$script:WorkspaceBox = $script:Window.FindName('WorkspaceBox')
$script:SummaryText = $script:Window.FindName('SummaryText')
$script:UpdatedText = $script:Window.FindName('UpdatedText')
$script:FollowCheck = $script:Window.FindName('FollowCheck')
$script:RefreshButton = $script:Window.FindName('RefreshButton')
$script:TranscriptScroll = $script:Window.FindName('TranscriptScroll')
$script:CardsPanel = $script:Window.FindName('CardsPanel')
$script:PollStatusText = $script:Window.FindName('PollStatusText')
$script:RunDirBox = $script:Window.FindName('RunDirBox')

$script:RunDirBox.Text = $script:RunDirPath
if ($SmokeTest) {
    $script:Window.ShowActivated = $false
}

$script:BrushCache = @{}
function Get-Brush {
    param([string]$Hex)
    if (-not $script:BrushCache.ContainsKey($Hex)) {
        $script:BrushCache[$Hex] = ConvertFrom-HexColor $Hex
    }
    return $script:BrushCache[$Hex]
}

$script:ExpandedState = @{}
$script:LastFileSigs = @{ Manifest = ''; Prompt = ''; Events = ''; Stderr = '' }
$script:LastRaw = @{ Manifest = ''; Prompt = ''; Events = ''; Stderr = '' }
$script:LastRenderedSignature = $null
$script:RenderedCardCount = 0
$script:EffectiveStatus = 'unknown'
$script:RenderError = $null
$script:IsClosing = $false

function New-SelectableTextBox {
    param(
        [string]$Text,
        [bool]$Monospace = $false,
        [string]$ForegroundHex = '#E7EAF0',
        [double]$FontSize = 13.5
    )
    $tb = New-Object System.Windows.Controls.TextBox
    $tb.IsReadOnly = $true
    $tb.IsReadOnlyCaretVisible = $true
    $tb.BorderThickness = New-Object System.Windows.Thickness(0)
    $tb.Background = [System.Windows.Media.Brushes]::Transparent
    $tb.Foreground = Get-Brush $ForegroundHex
    $tb.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $tb.AcceptsReturn = $true
    $tb.VerticalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Disabled
    $tb.HorizontalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Disabled
    $tb.Padding = New-Object System.Windows.Thickness(0)
    $tb.FontFamily = if ($Monospace) { New-Object System.Windows.Media.FontFamily('Consolas') } else { New-Object System.Windows.Media.FontFamily('Segoe UI') }
    $tb.FontSize = $FontSize
    $tb.Text = [string]$Text
    $tb.Add_PreviewMouseWheel({
        param($sender, $e)
        if (-not $e.Handled) {
            $e.Handled = $true
            $wheelArgs = New-Object System.Windows.Input.MouseWheelEventArgs($e.MouseDevice, $e.Timestamp, $e.Delta)
            $wheelArgs.RoutedEvent = [System.Windows.UIElement]::MouseWheelEvent
            $wheelArgs.Source = $sender
            $script:TranscriptScroll.RaiseEvent($wheelArgs)
        }
    })
    return $tb
}

function New-DetailExpander {
    param(
        [string]$CardKey,
        [string]$HeaderText,
        [string]$DetailText,
        [bool]$DefaultExpanded = $false
    )
    $isExp = if ($script:ExpandedState.ContainsKey($CardKey)) { [bool]$script:ExpandedState[$CardKey] } else { $DefaultExpanded }
    $exp = New-Object System.Windows.Controls.Expander
    $exp.Header = $HeaderText
    $exp.IsExpanded = $isExp
    $exp.Tag = $CardKey
    $exp.Margin = New-Object System.Windows.Thickness(0, 8, 0, 0)
    $exp.Add_Expanded({
        param($sender, $e)
        $script:ExpandedState[[string]$sender.Tag] = $true
    })
    $exp.Add_Collapsed({
        param($sender, $e)
        $script:ExpandedState[[string]$sender.Tag] = $false
    })

    $inner = New-Object System.Windows.Controls.Border
    $inner.Background = Get-Brush '#0E1219'
    $inner.BorderBrush = Get-Brush '#283142'
    $inner.BorderThickness = New-Object System.Windows.Thickness(1)
    $inner.CornerRadius = New-Object System.Windows.CornerRadius(6)
    $inner.Padding = New-Object System.Windows.Thickness(10, 8, 10, 8)
    $inner.Child = New-SelectableTextBox -Text $DetailText -Monospace $true -ForegroundHex '#CFD8E8' -FontSize 12

    $exp.Content = $inner
    return $exp
}

function New-CardShell {
    param(
        [string]$Label,
        [string]$Badge,
        [string]$BgHex,
        [string]$BorderHex,
        [string]$AccentHex,
        [double]$LeftMargin = 0,
        [double]$RightMargin = 0,
        [bool]$LeftAccentBar = $false
    )
    $card = New-Object System.Windows.Controls.Border
    $card.Background = Get-Brush $BgHex
    $card.BorderBrush = Get-Brush $BorderHex
    $card.BorderThickness = if ($LeftAccentBar) { New-Object System.Windows.Thickness(4, 1, 1, 1) } else { New-Object System.Windows.Thickness(1) }
    $card.CornerRadius = New-Object System.Windows.CornerRadius(10)
    $card.Padding = New-Object System.Windows.Thickness(14, 11, 14, 12)
    $card.Margin = New-Object System.Windows.Thickness($LeftMargin, 5, $RightMargin, 6)

    $stack = New-Object System.Windows.Controls.StackPanel

    $header = New-Object System.Windows.Controls.DockPanel
    $header.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)

    if (-not [string]::IsNullOrWhiteSpace($Badge)) {
        $badgeBlock = New-Object System.Windows.Controls.TextBlock
        $badgeBlock.Text = $Badge
        $badgeBlock.Foreground = Get-Brush '#94A2B8'
        $badgeBlock.FontFamily = New-Object System.Windows.Media.FontFamily('Consolas')
        $badgeBlock.FontSize = 11
        [System.Windows.Controls.DockPanel]::SetDock($badgeBlock, [System.Windows.Controls.Dock]::Right)
        $null = $header.Children.Add($badgeBlock)
    }

    $labelBlock = New-Object System.Windows.Controls.TextBlock
    $labelBlock.Text = $Label
    $labelBlock.Foreground = Get-Brush $AccentHex
    $labelBlock.FontSize = 11
    $labelBlock.FontWeight = [System.Windows.FontWeights]::SemiBold
    $null = $header.Children.Add($labelBlock)

    $null = $stack.Children.Add($header)
    $card.Child = $stack
    return @{ Card = $card; Stack = $stack }
}

function Update-StatusHeader {
    param(
        $Manifest,
        [string]$FallbackConvId,
        [string]$FallbackModel,
        [int]$CardCount,
        [int]$ParseWarnings,
        [bool]$HasPartialTail
    )
    $runId = [string](Get-Prop $Manifest 'runId')
    $rawStatus = [string](Get-Prop $Manifest 'status')
    if (-not $rawStatus) { $rawStatus = 'unknown' }
    $pidVal = Get-Prop $Manifest 'pid'

    $effective = $rawStatus
    if ($rawStatus -eq 'running' -and $null -ne $pidVal) {
        if (-not (Test-ProcessAliveSafe $pidVal)) {
            $effective = 'interrupted'
        }
    }
    $script:EffectiveStatus = $effective

    $convId = [string](Get-Prop $Manifest 'conversationId')
    if (-not $convId) { $convId = $FallbackConvId }
    if (-not $convId) { $convId = '(pending)' }

    $model = [string](Get-Prop $Manifest 'actualModel')
    if (-not $model) { $model = $FallbackModel }
    if (-not $model) { $model = [string](Get-Prop $Manifest 'requestedModel') }
    if (-not $model) { $model = '-' }

    $cwd = [string](Get-Prop $Manifest 'cwd')
    if (-not $cwd) { $cwd = '-' }

    $script:Window.Title = if ($runId) { "AGY Transcript - $runId" } else { 'AGY Transcript Viewer' }
    $script:RunIdBox.Text = if ($runId) { $runId } else { '(no runId)' }
    $script:ConversationIdBox.Text = $convId
    $script:ModelText.Text = $model
    $script:WorkspaceBox.Text = $cwd
    $script:StatusText.Text = $effective

    switch ($effective) {
        'process_completed' {
            $script:StatusDot.Fill = Get-Brush '#62C899'
            $script:StatusBadge.BorderBrush = Get-Brush '#356E56'
            $script:StatusBadge.Background = Get-Brush '#162822'
        }
        'running' {
            $script:StatusDot.Fill = Get-Brush '#6CA8FF'
            $script:StatusBadge.BorderBrush = Get-Brush '#3B5E94'
            $script:StatusBadge.Background = Get-Brush '#172338'
        }
        { $_ -in @('process_failed', 'agent_failed', 'failed', 'timed_out', 'interrupted') } {
            $script:StatusDot.Fill = Get-Brush '#EF7777'
            $script:StatusBadge.BorderBrush = Get-Brush '#7A3A3E'
            $script:StatusBadge.Background = Get-Brush '#2B181B'
        }
        default {
            $script:StatusDot.Fill = Get-Brush '#AAB2C0'
            $script:StatusBadge.BorderBrush = Get-Brush '#3D4B66'
            $script:StatusBadge.Background = Get-Brush '#1B2332'
        }
    }

    $summaryParts = New-Object System.Collections.Generic.List[string]
    $summaryParts.Add("$CardCount cards")
    $manifestWarnings = 0
    $mw = Get-Prop $Manifest 'parseWarnings'
    if ($null -ne $mw) { [void][int]::TryParse([string]$mw, [ref]$manifestWarnings) }
    $totalWarnings = $ParseWarnings + $manifestWarnings
    if ($totalWarnings -gt 0) { $summaryParts.Add("$totalWarnings parse warnings") }
    if ($HasPartialTail) { $summaryParts.Add('streaming line pending') }
    $script:SummaryText.Text = ($summaryParts -join ' | ')
    $script:UpdatedText.Text = 'Updated ' + (Get-Date).ToString('HH:mm:ss')
}

function Update-View {
    param([switch]$Force)

    if ($script:IsClosing) { return }

    $sigM = Get-FileSignature $script:ManifestPath
    $sigP = Get-FileSignature $script:PromptPath
    $sigE = Get-FileSignature $script:EventsPath
    $sigS = Get-FileSignature $script:StderrPath

    $anySigChanged = $Force -or
        ($sigM -ne $script:LastFileSigs.Manifest) -or
        ($sigP -ne $script:LastFileSigs.Prompt) -or
        ($sigE -ne $script:LastFileSigs.Events) -or
        ($sigS -ne $script:LastFileSigs.Stderr) -or
        ($sigM -eq 'transient') -or ($sigP -eq 'transient') -or
        ($sigE -eq 'transient') -or ($sigS -eq 'transient')

    if (-not $anySigChanged) { return }

    $mRead = Read-Utf8Shared $script:ManifestPath $script:LastRaw.Manifest
    $pRead = Read-Utf8Shared $script:PromptPath $script:LastRaw.Prompt
    $eRead = Read-Utf8Shared $script:EventsPath $script:LastRaw.Events
    $sRead = Read-Utf8Shared $script:StderrPath $script:LastRaw.Stderr

    $script:LastFileSigs.Manifest = $sigM
    $script:LastFileSigs.Prompt = $sigP
    $script:LastFileSigs.Events = $sigE
    $script:LastFileSigs.Stderr = $sigS

    $script:LastRaw.Manifest = $mRead.Text
    $script:LastRaw.Prompt = $pRead.Text
    $script:LastRaw.Events = $eRead.Text
    $script:LastRaw.Stderr = $sRead.Text

    $contentSig = "$($mRead.Exists)|$($mRead.Text)`0$($pRead.Exists)|$($pRead.Text)`0$($eRead.Exists)|$($eRead.Text)`0$($sRead.Exists)|$($sRead.Text)"
    if (-not $Force -and $contentSig -eq $script:LastRenderedSignature) {
        return
    }
    $script:LastRenderedSignature = $contentSig

    $manifestObj = $null
    if ($mRead.Exists -and -not [string]::IsNullOrWhiteSpace($mRead.Text)) {
        try {
            $manifestObj = $mRead.Text | ConvertFrom-Json
        } catch {
            $manifestObj = $null
        }
    }

    $events = New-Object System.Collections.Generic.List[object]
    $parseWarnings = 0
    $hasPartialTail = $false

    if ($eRead.Exists -and -not [string]::IsNullOrEmpty($eRead.Text)) {
        $lines = $eRead.Text -split "`r?`n"
        $lastNonEmpty = -1
        for ($i = $lines.Length - 1; $i -ge 0; $i--) {
            if (-not [string]::IsNullOrWhiteSpace($lines[$i])) {
                $lastNonEmpty = $i
                break
            }
        }
        for ($i = 0; $i -lt $lines.Length; $i++) {
            $line = $lines[$i]
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            try {
                $evObj = $line | ConvertFrom-Json
                if ($null -ne $evObj) { $events.Add($evObj) }
            } catch {
                if ($i -eq $lastNonEmpty) {
                    $hasPartialTail = $true
                } else {
                    $parseWarnings++
                }
            }
        }
    }

    $cards = New-Object System.Collections.Generic.List[object]

    if ($pRead.Exists) {
        $cards.Add(@{
            Kind = 'prompt'
            Key = 'prompt'
            Label = 'COORDINATOR PROMPT'
            Badge = ''
            Text = $pRead.Text
        })
    }

    $responseByKey = @{}
    $initConvId = ''
    $initModel = ''
    $hasResultCard = $false
    $anonCounter = 0

    for ($idx = 0; $idx -lt $events.Count; $idx++) {
        $ev = $events[$idx]
        $evType = [string](Get-Prop $ev 'event')

        if ($evType -eq 'init') {
            $cid = [string](Get-Prop $ev 'conversation_id')
            $initObj = Get-Prop $ev 'init'
            if (-not $cid) { $cid = [string](Get-Prop $initObj 'conversation_id') }
            if ($cid) { $initConvId = $cid }
            $mdl = [string](Get-Prop $initObj 'model')
            if ($mdl) { $initModel = $mdl }
            continue
        }

        if ($evType -eq 'result') {
            $hasResultCard = $true
            $res = Get-Prop $ev 'result'
            $resStatus = [string](Get-Prop $res 'status')
            if (-not $resStatus) { $resStatus = 'unknown' }
            $resCid = [string](Get-Prop $res 'conversation_id')
            if ($resCid -and -not $initConvId) { $initConvId = $resCid }

            $respText = Get-Prop $res 'response'
            $errObj = Get-Prop $res 'error'
            $errMsg = [string](Get-Prop $errObj 'message')
            if (-not $errMsg -and $null -ne $errObj) { $errMsg = ConvertTo-JsonSafe $errObj }

            $parts = New-Object System.Collections.Generic.List[string]
            if ($null -ne $respText -and [string]$respText -ne '') {
                $parts.Add([string]$respText)
            }
            if ($errMsg) {
                $parts.Add("Error: $errMsg")
            }
            if ($parts.Count -eq 0) {
                $parts.Add("Status: $resStatus")
            }

            $cards.Add(@{
                Kind = 'result'
                Key = "result:$idx"
                Label = "RESULT - $resStatus"
                Badge = $resStatus
                Status = $resStatus
                Text = ($parts -join "`n`n")
                DetailJson = (ConvertTo-JsonSafe $ev)
            })
            continue
        }

        if ($evType -eq 'step_update') {
            $step = Get-Prop $ev 'step_update'
            if ($null -eq $step) {
                $cards.Add(@{
                    Kind = 'raw'
                    Key = "raw:$idx"
                    Label = 'EVENT - step_update'
                    Badge = ''
                    DetailJson = (ConvertTo-JsonSafe $ev)
                })
                continue
            }

            $stepType = [string](Get-Prop $step 'step_type')
            $stepState = [string](Get-Prop $step 'state')
            $handled = $false

            if ($stepType -eq 'agent_response') {
                $handled = $true
                $stepIndex = Get-Prop $step 'step_index'
                $delta = Get-Prop $step 'text_delta'
                if ($null -ne $stepIndex) {
                    $rKey = "resp:$stepIndex"
                    $rLabel = "AGY RESPONSE - step $stepIndex"
                } else {
                    $rKey = "resp:anon:$anonCounter"
                    $rLabel = 'AGY RESPONSE'
                }

                if ($responseByKey.ContainsKey($rKey)) {
                    $entry = $responseByKey[$rKey]
                    if ($null -ne $delta -and [string]$delta -ne '') {
                        $entry.Text = $entry.Text + [string]$delta
                    }
                    if ($stepState) { $entry.Badge = $stepState }
                } elseif ($null -ne $delta -and [string]$delta -ne '') {
                    $entry = @{
                        Kind = 'agent'
                        Key = $rKey
                        Label = $rLabel
                        Badge = $stepState
                        Text = [string]$delta
                    }
                    $responseByKey[$rKey] = $entry
                    $cards.Add($entry)
                }
            } elseif ($stepType -eq 'tool') {
                $handled = $true
                $anonCounter++
                $info = Get-Prop $step 'tool_info'
                $toolName = [string](Get-Prop $info 'name')
                if (-not $toolName) { $toolName = [string](Get-Prop $step 'tool_name') }
                if (-not $toolName) { $toolName = 'tool' }

                $toolErr = Get-Prop $info 'error'
                $hasErr = ($null -ne $toolErr) -or ($stepState -eq 'ERROR')
                $errText = [string](Get-Prop $toolErr 'message')
                if (-not $errText -and $null -ne $toolErr) { $errText = ConvertTo-JsonSafe $toolErr }

                $detailObj = if ($null -ne $info) { $info } else { $step }
                $cards.Add(@{
                    Kind = 'tool'
                    Key = "tool:$idx"
                    Label = "TOOL - $toolName"
                    Badge = $stepState
                    HasError = $hasErr
                    Summary = if ($errText) { "Error: $errText" } else { '' }
                    DetailJson = (ConvertTo-JsonSafe $detailObj)
                })
            } elseif ($stepType -eq 'user_input') {
                $handled = $true
                $uText = Get-Prop $step 'text_delta'
                if ($null -eq $uText -or [string]$uText -eq '') { $uText = Get-Prop $step 'text' }
                if ($null -ne $uText -and [string]$uText -ne '') {
                    $anonCounter++
                    $cards.Add(@{
                        Kind = 'prompt'
                        Key = "user:$idx"
                        Label = 'USER INPUT'
                        Badge = $stepState
                        Text = [string]$uText
                    })
                }
            }

            $subInfo = Get-Prop $step 'subagent_info'
            $subs = Get-Prop $subInfo 'subagents'
            $hasSubs = $false
            if ($null -ne $subs) {
                $subArr = @($subs)
                if ($subArr.Count -gt 0) {
                    $hasSubs = $true
                    $subIdx = 0
                    foreach ($sub in $subArr) {
                        $subRole = [string](Get-Prop $sub 'role')
                        if (-not $subRole) { $subRole = [string](Get-Prop $sub 'type_name') }
                        if (-not $subRole) { $subRole = 'agent' }
                        $subLines = New-Object System.Collections.Generic.List[string]
                        foreach ($field in @('role', 'type_name', 'conversation_id', 'log_uri', 'status')) {
                            $fv = [string](Get-Prop $sub $field)
                            if ($fv) { $subLines.Add("${field}: $fv") }
                        }
                        if ($subLines.Count -eq 0) {
                            $subLines.Add((ConvertTo-JsonSafe $sub))
                        }
                        $cards.Add(@{
                            Kind = 'subagent'
                            Key = "sub:${idx}:$subIdx"
                            Label = "SUBAGENT - $subRole"
                            Badge = [string](Get-Prop $sub 'status')
                            Text = ($subLines -join "`n")
                            DetailJson = (ConvertTo-JsonSafe $sub)
                        })
                        $subIdx++
                    }
                }
            }

            if (-not $handled -and -not $hasSubs) {
                $anonCounter++
                $labelType = if ($stepType) { $stepType } else { 'unknown' }
                $cards.Add(@{
                    Kind = 'raw'
                    Key = "raw:$idx"
                    Label = "EVENT - step_update ($labelType)"
                    Badge = $stepState
                    DetailJson = (ConvertTo-JsonSafe $ev)
                })
            }
            continue
        }

        $anonCounter++
        $otherLabel = if ($evType) { $evType } else { 'unknown' }
        $cards.Add(@{
            Kind = 'raw'
            Key = "raw:$idx"
            Label = "EVENT - $otherLabel"
            Badge = ''
            DetailJson = (ConvertTo-JsonSafe $ev)
        })
    }

    if (-not $hasResultCard -and $null -ne $manifestObj) {
        $mResult = Get-Prop $manifestObj 'result'
        if ($null -ne $mResult) {
            $mResStatus = [string](Get-Prop $mResult 'status')
            if (-not $mResStatus) { $mResStatus = 'unknown' }
            $mRespText = Get-Prop $mResult 'response'
            $mErrObj = Get-Prop $mResult 'error'
            $mErrMsg = [string](Get-Prop $mErrObj 'message')
            $mParts = New-Object System.Collections.Generic.List[string]
            if ($null -ne $mRespText -and [string]$mRespText -ne '') { $mParts.Add([string]$mRespText) }
            if ($mErrMsg) { $mParts.Add("Error: $mErrMsg") }
            if ($mParts.Count -eq 0) { $mParts.Add("Status: $mResStatus") }
            $cards.Add(@{
                Kind = 'result'
                Key = 'manifest-result'
                Label = "RESULT - $mResStatus"
                Badge = $mResStatus
                Status = $mResStatus
                Text = ($mParts -join "`n`n")
                DetailJson = (ConvertTo-JsonSafe $mResult)
            })
        }
    }

    if ($null -ne $manifestObj) {
        $spawnErr = [string](Get-Prop $manifestObj 'spawnError')
        if ($spawnErr) {
            $cards.Add(@{
                Kind = 'stderr'
                Key = 'spawn-error'
                Label = 'SPAWN ERROR'
                Badge = 'failed'
                Text = $spawnErr
            })
        }
    }

    if ($sRead.Exists -and -not [string]::IsNullOrWhiteSpace($sRead.Text)) {
        $cards.Add(@{
            Kind = 'stderr'
            Key = 'stderr'
            Label = 'STDERR DIAGNOSTICS'
            Badge = 'stderr.log'
            Text = $sRead.Text
        })
    }

    $script:CardsPanel.Children.Clear()
    foreach ($c in $cards) {
        switch ($c.Kind) {
            'prompt' {
                $shell = New-CardShell -Label $c.Label -Badge $c.Badge -BgHex '#1D293B' -BorderHex '#3A537A' -AccentHex '#7AA2F7' -LeftMargin 56 -RightMargin 0 -LeftAccentBar $true
                $null = $shell.Stack.Children.Add((New-SelectableTextBox -Text $c.Text -Monospace $false -ForegroundHex '#EDF2FA' -FontSize 13.5))
                $null = $script:CardsPanel.Children.Add($shell.Card)
            }
            'agent' {
                $shell = New-CardShell -Label $c.Label -Badge $c.Badge -BgHex '#181E29' -BorderHex '#2E3748' -AccentHex '#9AB4D8' -LeftMargin 0 -RightMargin 56
                $null = $shell.Stack.Children.Add((New-MarkdownView -Text $c.Text))
                $null = $shell.Stack.Children.Add((New-DetailExpander -CardKey ("source-" + $c.Key) -HeaderText 'Markdown source' -DetailText $c.Text -DefaultExpanded $false))
                $null = $script:CardsPanel.Children.Add($shell.Card)
            }
            'tool' {
                $borderHex = if ($c.HasError) { '#B8545A' } else { '#2E3748' }
                $accentHex = if ($c.HasError) { '#EF7777' } else { '#E0AF68' }
                $shell = New-CardShell -Label $c.Label -Badge $c.Badge -BgHex '#151A23' -BorderHex $borderHex -AccentHex $accentHex -LeftAccentBar $c.HasError
                if ($c.Summary) {
                    $null = $shell.Stack.Children.Add((New-SelectableTextBox -Text $c.Summary -Monospace $true -ForegroundHex '#F2B8B8' -FontSize 12))
                }
                $null = $shell.Stack.Children.Add((New-DetailExpander -CardKey $c.Key -HeaderText 'Tool detail JSON' -DetailText $c.DetailJson -DefaultExpanded $false))
                $null = $script:CardsPanel.Children.Add($shell.Card)
            }
            'subagent' {
                $shell = New-CardShell -Label $c.Label -Badge $c.Badge -BgHex '#171E2A' -BorderHex '#39557A' -AccentHex '#7DCFFF' -LeftAccentBar $true
                $null = $shell.Stack.Children.Add((New-SelectableTextBox -Text $c.Text -Monospace $true -ForegroundHex '#D4E0F2' -FontSize 12.5))
                $null = $shell.Stack.Children.Add((New-DetailExpander -CardKey $c.Key -HeaderText 'Subagent metadata JSON' -DetailText $c.DetailJson -DefaultExpanded $false))
                $null = $script:CardsPanel.Children.Add($shell.Card)
            }
            'result' {
                $isOk = ($c.Status -eq 'SUCCESS')
                $borderHex = if ($isOk) { '#62C899' } else { '#EF7777' }
                $accentHex = if ($isOk) { '#62C899' } else { '#EF7777' }
                $bgHex = if ($isOk) { '#14221D' } else { '#25171A' }
                $shell = New-CardShell -Label $c.Label -Badge $c.Badge -BgHex $bgHex -BorderHex $borderHex -AccentHex $accentHex -LeftAccentBar $true
                $null = $shell.Stack.Children.Add((New-SelectableTextBox -Text $c.Text -Monospace $false -ForegroundHex '#EDF2FA' -FontSize 13.5))
                $null = $shell.Stack.Children.Add((New-DetailExpander -CardKey $c.Key -HeaderText 'Result JSON' -DetailText $c.DetailJson -DefaultExpanded $false))
                $null = $script:CardsPanel.Children.Add($shell.Card)
            }
            'stderr' {
                $shell = New-CardShell -Label $c.Label -Badge $c.Badge -BgHex '#231A1B' -BorderHex '#B85C5C' -AccentHex '#F28B82' -LeftAccentBar $true
                $null = $shell.Stack.Children.Add((New-DetailExpander -CardKey $c.Key -HeaderText 'Diagnostics output' -DetailText $c.Text -DefaultExpanded $true))
                $null = $script:CardsPanel.Children.Add($shell.Card)
            }
            'raw' {
                $shell = New-CardShell -Label $c.Label -Badge $c.Badge -BgHex '#141820' -BorderHex '#2B3240' -AccentHex '#8E9BB2'
                $null = $shell.Stack.Children.Add((New-DetailExpander -CardKey $c.Key -HeaderText 'Raw event JSON' -DetailText $c.DetailJson -DefaultExpanded $false))
                $null = $script:CardsPanel.Children.Add($shell.Card)
            }
        }
    }

    $script:RenderedCardCount = $cards.Count
    Update-StatusHeader -Manifest $manifestObj -FallbackConvId $initConvId -FallbackModel $initModel -CardCount $cards.Count -ParseWarnings $parseWarnings -HasPartialTail $hasPartialTail

    if ($script:FollowCheck.IsChecked -eq $true) {
        $script:TranscriptScroll.ScrollToEnd()
    }
}

$script:PollTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:PollTimer.Interval = [TimeSpan]::FromMilliseconds(800)
$script:PollTimer.Add_Tick({
    try {
        Update-View
    } catch {
        $script:RenderError = $_.Exception.Message
        $script:PollStatusText.Text = "Read error: $($script:RenderError)"
        if ($SmokeTest) {
            $script:PollTimer.Stop()
            $script:Window.Close()
        }
    }
})

$script:SmokeTimer = $null
if ($SmokeTest) {
    $script:SmokeTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:SmokeTimer.Interval = [TimeSpan]::FromMilliseconds(2000)
    $script:SmokeTimer.Add_Tick({
        $script:SmokeTimer.Stop()
        $script:PollTimer.Stop()
        $script:Window.Close()
    })
}

$script:RefreshButton.Add_Click({
    try {
        Update-View -Force
    } catch {
        $script:RenderError = $_.Exception.Message
        $script:PollStatusText.Text = "Refresh error: $($script:RenderError)"
    }
})

$script:FollowCheck.Add_Checked({
    $script:TranscriptScroll.ScrollToEnd()
})

$script:Window.Dispatcher.Add_UnhandledException({
    param($sender, $e)
    $script:RenderError = $e.Exception.Message
    $e.Handled = $true
    $script:PollTimer.Stop()
    if ($null -ne $script:SmokeTimer) { $script:SmokeTimer.Stop() }
    $script:Window.Close()
})

$script:Window.Add_Loaded({
    try {
        Update-View -Force
        $script:PollTimer.Start()
        if ($null -ne $script:SmokeTimer) {
            $script:SmokeTimer.Start()
        }
    } catch {
        $script:RenderError = $_.Exception.Message
        $script:PollTimer.Stop()
        if ($null -ne $script:SmokeTimer) { $script:SmokeTimer.Stop() }
        $script:Window.Close()
    }
})

$script:Window.Add_Closing({
    $script:IsClosing = $true
    $script:PollTimer.Stop()
    if ($null -ne $script:SmokeTimer) { $script:SmokeTimer.Stop() }
    $script:PollStatusText.Text = 'Stopped'
})

$null = $script:Window.ShowDialog()

if ($null -ne $script:RenderError) {
    [System.IO.File]::AppendAllText((Join-Path $script:RunDirPath 'viewer.log'), "Viewer render error: $($script:RenderError)`r`n")
    [Console]::Error.WriteLine("Viewer render error: $($script:RenderError)")
    exit 1
}

if ($SmokeTest) {
    Write-Output "SmokeTest OK: status=$($script:EffectiveStatus), cards=$($script:RenderedCardCount)"
}
