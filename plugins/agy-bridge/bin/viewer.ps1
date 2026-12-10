[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RunDir,
    [switch]$SmokeTest,
    [string]$PreviewPath,
    [switch]$UiTest,
    [string]$StateRoot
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

$script:InitialRunDirPath = (Get-Item -LiteralPath $RunDir).FullName
$script:RunDirPath = $script:InitialRunDirPath
$script:ManifestPath = Join-Path $script:RunDirPath 'manifest.json'
$script:PromptPath = Join-Path $script:RunDirPath 'prompt.txt'
$script:EventsPath = Join-Path $script:RunDirPath 'events.ndjson'
$script:StderrPath = Join-Path $script:RunDirPath 'stderr.log'

trap {
    try {
        [System.IO.File]::AppendAllText((Join-Path $script:InitialRunDirPath 'viewer.log'), ($_ | Out-String))
    } catch {}
    [Console]::Error.WriteLine(($_ | Out-String))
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
. (Join-Path $PSScriptRoot 'viewer-session.ps1')
 . (Join-Path $PSScriptRoot 'viewer-stream.ps1')
. (Join-Path $PSScriptRoot 'viewer-workbench.ps1')
if (-not $StateRoot) { $StateRoot = $env:AGY_BRIDGE_VIEWER_STATE }
if (-not $StateRoot) { $StateRoot = Join-Path ([Environment]::GetFolderPath('UserProfile')) '.agy-bridge/workbench' }
$script:WorkbenchRoot = [IO.Path]::GetFullPath($StateRoot)
$script:PersistDrafts = -not ($SmokeTest -or $UiTest -or $PreviewPath)
$script:InstanceMutex = $null
if ($script:PersistDrafts) {
    $script:InstanceMutex = Initialize-WorkbenchInstance -Root $script:WorkbenchRoot -RunDir $script:RunDirPath
    if ($null -eq $script:InstanceMutex) { Write-Output 'Opened run in existing AGY Workbench.'; return }
}


function ConvertFrom-HexColor {
    param([string]$Hex)
    return ([System.Windows.Media.BrushConverter]::new()).ConvertFromString($Hex)
}

$xamlText = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AGY Workbench"
        Width="1180"
        Height="820"
        MinWidth="900"
        MinHeight="650"
        Background="#121417"
        Foreground="#E6E9EF"
        FontFamily="Segoe UI"
        WindowStartupLocation="CenterScreen">
    <Window.Resources>
        <Style TargetType="Button">
            <Setter Property="Background" Value="#1D2129"/>
            <Setter Property="Foreground" Value="#DCE2EC"/>
            <Setter Property="BorderBrush" Value="#2D3440"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="11,5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="6"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"
                                              VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#262C37"/>
                                <Setter TargetName="Bd" Property="BorderBrush" Value="#3D4657"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#171A21"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="TealSendButtonStyle" TargetType="Button">
            <Setter Property="Background" Value="#1F6F68"/>
            <Setter Property="Foreground" Value="#F2FDFB"/>
            <Setter Property="BorderBrush" Value="#2E968C"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="14,6"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="8"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#26857D"/>
                                <Setter TargetName="Bd" Property="BorderBrush" Value="#3DB2A6"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#195A54"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Background" Value="#1A2226"/>
                                <Setter TargetName="Bd" Property="BorderBrush" Value="#273138"/>
                                <Setter Property="Foreground" Value="#6F7D87"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="SidebarItemButtonStyle" TargetType="Button">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#C8CFD9"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Padding" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd"
                                Background="{TemplateBinding Background}"
                                CornerRadius="7"
                                Margin="0,1,0,2">
                            <ContentPresenter HorizontalAlignment="Stretch" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#1E222A"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#242933"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="Expander">
            <Setter Property="Foreground" Value="#B4BECE"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Expander">
                        <StackPanel>
                            <ToggleButton x:Name="HeaderSite"
                                          IsChecked="{Binding IsExpanded, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"
                                          Background="#16191F"
                                          BorderBrush="#252B35"
                                          BorderThickness="1"
                                          Padding="9,5"
                                          Cursor="Hand"
                                          HorizontalContentAlignment="Stretch">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="ToggleButton">
                                        <Border x:Name="ExpBd"
                                                Background="{TemplateBinding Background}"
                                                BorderBrush="{TemplateBinding BorderBrush}"
                                                BorderThickness="{TemplateBinding BorderThickness}"
                                                CornerRadius="7"
                                                Padding="{TemplateBinding Padding}">
                                            <DockPanel LastChildFill="True">
                                                <TextBlock x:Name="Arrow"
                                                           DockPanel.Dock="Left"
                                                           Text="+"
                                                           FontFamily="Consolas"
                                                           FontWeight="Bold"
                                                           Foreground="#38B2AC"
                                                           Width="16"
                                                           VerticalAlignment="Center"/>
                                                <ContentPresenter Content="{TemplateBinding Content}"
                                                                  VerticalAlignment="Center"/>
                                            </DockPanel>
                                        </Border>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property="IsChecked" Value="True">
                                                <Setter TargetName="Arrow" Property="Text" Value="-"/>
                                            </Trigger>
                                            <Trigger Property="IsMouseOver" Value="True">
                                                <Setter TargetName="ExpBd" Property="Background" Value="#1C2028"/>
                                                <Setter TargetName="ExpBd" Property="BorderBrush" Value="#343D4B"/>
                                            </Trigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                                <ContentPresenter ContentSource="Header"
                                                  TextElement.Foreground="#C4CDD9"
                                                  TextElement.FontSize="12"/>
                            </ToggleButton>
                            <ContentPresenter x:Name="ExpandSite"
                                              Visibility="Collapsed"
                                              Margin="0,5,0,0"/>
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
            <Setter Property="Foreground" Value="#CBD2DE"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Cursor" Value="Hand"/>
        </Style>

        <Style TargetType="ScrollBar">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ScrollBar">
                        <Grid Background="{TemplateBinding Background}" SnapsToDevicePixels="True">
                            <Track x:Name="PART_Track" IsDirectionReversed="True">
                                <Track.Thumb>
                                    <Thumb Margin="2,4,2,4">
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="Thumb">
                                                <Border x:Name="ThumbBd"
                                                        Background="#2A313C"
                                                        CornerRadius="3"/>
                                                <ControlTemplate.Triggers>
                                                    <Trigger Property="IsMouseOver" Value="True">
                                                        <Setter TargetName="ThumbBd" Property="Background" Value="#3D4656"/>
                                                    </Trigger>
                                                    <Trigger Property="IsDragging" Value="True">
                                                        <Setter TargetName="ThumbBd" Property="Background" Value="#34B3A0"/>
                                                    </Trigger>
                                                </ControlTemplate.Triggers>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="Orientation" Value="Vertical">
                    <Setter Property="Width" Value="9"/>
                    <Setter Property="MinWidth" Value="9"/>
                </Trigger>
                <Trigger Property="Orientation" Value="Horizontal">
                    <Setter Property="Height" Value="9"/>
                    <Setter Property="MinHeight" Value="9"/>
                </Trigger>
            </Style.Triggers>
        </Style>
    </Window.Resources>

    <Grid x:Name="RootGrid" Background="#121417">
        <Grid.ColumnDefinitions>
            <ColumnDefinition Width="228"/>
            <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>

        <!-- Left Charcoal Sidebar (~228px) -->
        <Border x:Name="SidebarBorder"
                Grid.Column="0"
                Background="#17191E"
                BorderBrush="#242933"
                BorderThickness="0,0,1,0">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                    <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>

                <Border Grid.Row="0" BorderBrush="#222730" BorderThickness="0,0,0,1" Padding="14,12,12,10">
                    <DockPanel LastChildFill="True">
                        <Button x:Name="SidebarRefreshButton"
                                DockPanel.Dock="Right"
                                Content="Refresh"
                                Padding="8,3"
                                FontSize="11"/>
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <TextBlock Text="RUNS" FontSize="11" FontWeight="SemiBold" Foreground="#8B95A5" VerticalAlignment="Center"/>
                            <TextBlock x:Name="SidebarCountText" Text="" FontSize="11" Foreground="#667082" Margin="6,0,0,0" VerticalAlignment="Center"/>
                        </StackPanel>
                    </DockPanel>
                </Border>

                <ScrollViewer x:Name="SidebarScroll"
                              Grid.Row="1"
                              VerticalScrollBarVisibility="Auto"
                              HorizontalScrollBarVisibility="Disabled"
                              Padding="8,8,8,10">
                    <StackPanel x:Name="RunsListPanel"/>
                </ScrollViewer>

                <Border Grid.Row="2" BorderBrush="#222730" BorderThickness="0,1,0,0" Padding="12,8">
                    <TextBlock x:Name="SidebarFooterText"
                               Text="Nearby sibling runs"
                               Foreground="#6A7485"
                               FontSize="11"
                               TextTrimming="CharacterEllipsis"/>
                </Border>
            </Grid>
        </Border>

        <!-- Main Conversational Workbench -->
        <Grid Grid.Column="1" Background="#121417">
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <!-- Compact Header -->
            <Border Grid.Row="0" Background="#15181D" BorderBrush="#232832" BorderThickness="0,0,0,1" Padding="24,11,24,10">
                <StackPanel>
                    <DockPanel LastChildFill="True">
                        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="14,0,0,0">
                            <Border x:Name="StatusBadge"
                                    Background="#1B2128"
                                    BorderBrush="#323C4B"
                                    BorderThickness="1"
                                    CornerRadius="12"
                                    Padding="10,4"
                                    Margin="0,0,12,0"
                                    VerticalAlignment="Center">
                                <StackPanel Orientation="Horizontal">
                                    <Ellipse x:Name="StatusDot" Width="7" Height="7" Fill="#38B2AC" Margin="0,0,7,0" VerticalAlignment="Center"/>
                                    <TextBlock x:Name="StatusText" Text="loading" FontSize="11.5" FontWeight="SemiBold" Foreground="#E6E9EF"/>
                                </StackPanel>
                            </Border>

                            <CheckBox x:Name="FollowCheck"
                                      Content="Follow"
                                      IsChecked="True"
                                      Margin="0,0,12,0"
                                      VerticalAlignment="Center"/>

                            <Button x:Name="StopButton" Content="Stop" Padding="10,4" Margin="0,0,8,0" IsEnabled="False"/>
                            <Button x:Name="RefreshButton" Content="Refresh" Padding="10,4"/>
                        </StackPanel>

                        <StackPanel VerticalAlignment="Center">
                            <TextBlock x:Name="HeaderTitleText"
                                       Text="AGY Session"
                                       FontSize="15.5"
                                       FontWeight="SemiBold"
                                       Foreground="#F2F4F8"
                                       TextTrimming="CharacterEllipsis"/>
                            <StackPanel Orientation="Horizontal" Margin="0,2,0,0">
                                <TextBlock x:Name="SummaryText"
                                           Text="0 items"
                                           Foreground="#828D9E"
                                           FontSize="11.5"/>
                                <TextBlock x:Name="UpdatedText"
                                           Text=""
                                           Foreground="#687384"
                                           FontSize="11.5"
                                           Margin="12,0,0,0"/>
                            </StackPanel>
                        </StackPanel>
                    </DockPanel>

                    <TextBlock x:Name="ActivityText" Foreground="#98ABA9" FontSize="11.5" Margin="0,5,0,0" TextWrapping="Wrap"/>
                    <Expander x:Name="MetadataExpander"
                              Header="Session details"
                              IsExpanded="False"
                              Margin="0,8,0,0">
                        <Border Background="#111317"
                                BorderBrush="#232832"
                                BorderThickness="1"
                                CornerRadius="8"
                                Padding="12,8">
                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="Auto"/>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                    <ColumnDefinition Width="*"/>
                                </Grid.ColumnDefinitions>
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                </Grid.RowDefinitions>

                                <TextBlock Grid.Row="0" Grid.Column="0" Text="Run ID:" Foreground="#7A8596" FontSize="11.5" Margin="0,2,8,2"/>
                                <TextBox x:Name="RunIdBox" Grid.Row="0" Grid.Column="1" IsReadOnly="True" BorderThickness="0" Background="Transparent" Foreground="#CFD6E2" FontFamily="Consolas" FontSize="11.5" Margin="0,2,14,2"/>
                                <TextBlock Grid.Row="0" Grid.Column="2" Text="Conversation:" Foreground="#7A8596" FontSize="11.5" Margin="0,2,8,2"/>
                                <TextBox x:Name="ConversationIdBox" Grid.Row="0" Grid.Column="3" IsReadOnly="True" BorderThickness="0" Background="Transparent" Foreground="#CFD6E2" FontFamily="Consolas" FontSize="11.5" Text="(pending)" Margin="0,2,0,2"/>

                                <TextBlock Grid.Row="1" Grid.Column="0" Text="Model:" Foreground="#7A8596" FontSize="11.5" Margin="0,2,8,2"/>
                                <TextBlock x:Name="ModelText" Grid.Row="1" Grid.Column="1" Foreground="#CFD6E2" FontSize="11.5" Text="-" Margin="0,2,14,2"/>
                                <TextBlock Grid.Row="1" Grid.Column="2" Text="Polling:" Foreground="#7A8596" FontSize="11.5" Margin="0,2,8,2"/>
                                <TextBlock x:Name="PollStatusText" Grid.Row="1" Grid.Column="3" Text="Polling 800ms" Foreground="#8E99AA" FontSize="11.5" Margin="0,2,0,2"/>

                                <TextBlock Grid.Row="2" Grid.Column="0" Text="Workspace:" Foreground="#7A8596" FontSize="11.5" Margin="0,2,8,2"/>
                                <TextBox x:Name="WorkspaceBox" Grid.Row="2" Grid.Column="1" IsReadOnly="True" BorderThickness="0" Background="Transparent" Foreground="#B5C0D0" FontSize="11.5" Text="-" Margin="0,2,14,2"/>
                                <TextBlock Grid.Row="2" Grid.Column="2" Text="Run dir:" Foreground="#7A8596" FontSize="11.5" Margin="0,2,8,2"/>
                                <TextBox x:Name="RunDirBox" Grid.Row="2" Grid.Column="3" IsReadOnly="True" BorderThickness="0" Background="Transparent" Foreground="#8E99AA" FontFamily="Consolas" FontSize="11" Margin="0,2,0,2"/>
                            </Grid>
                        </Border>
                    </Expander>
                </StackPanel>
            </Border>

            <!-- Main Reading Surface (~820px centered reading width) -->
            <ScrollViewer x:Name="TranscriptScroll"
                          Grid.Row="1"
                          VerticalScrollBarVisibility="Auto"
                          HorizontalScrollBarVisibility="Disabled"
                          Background="#121417">
                <Border Padding="28,20,28,24">
                    <StackPanel x:Name="CardsPanel"
                                MaxWidth="820"
                                HorizontalAlignment="Stretch"/>
                </Border>
            </ScrollViewer>

            <!-- Bottom Composer -->
            <Border Grid.Row="2" Background="#121417" BorderBrush="#1F242D" BorderThickness="0,1,0,0" Padding="28,10,28,16">
                <StackPanel MaxWidth="820" HorizontalAlignment="Stretch">
                    <TextBlock x:Name="ComposerStatusText"
                               Text="Checking session status..."
                               Foreground="#8893A4"
                               FontSize="11.5"
                               TextWrapping="Wrap"
                               Margin="2,0,2,6"/>
                    <Border x:Name="ComposerBoxBorder"
                            Background="#181B21"
                            BorderBrush="#2A313D"
                            BorderThickness="1"
                            CornerRadius="12"
                            Padding="12,9,10,9">
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>

                            <Grid Grid.Column="0">
                                <TextBlock x:Name="ComposerPlaceholder"
                                           Text="Send a follow-up prompt to continue this AGY session..."
                                           Foreground="#636D7E"
                                           FontSize="13.5"
                                           IsHitTestVisible="False"
                                           Margin="2,1,0,0"/>
                                <TextBox x:Name="ComposerInput"
                                         AcceptsReturn="True"
                                         TextWrapping="Wrap"
                                         VerticalScrollBarVisibility="Auto"
                                         HorizontalScrollBarVisibility="Disabled"
                                         MinHeight="46"
                                         MaxHeight="160"
                                         Background="Transparent"
                                         BorderThickness="0"
                                         Foreground="#EEF2F6"
                                         CaretBrush="#38B2AC"
                                         FontSize="13.5"
                                         Padding="0"/>
                            </Grid>

                            <Button x:Name="SendButton"
                                    Grid.Column="1"
                                    Style="{StaticResource TealSendButtonStyle}"
                                    Content="Send"
                                    MinWidth="76"
                                    Height="32"
                                    Margin="10,0,0,0"
                                    VerticalAlignment="Bottom"/>
                        </Grid>
                    </Border>
                </StackPanel>
            </Border>
        </Grid>
    </Grid>
</Window>
'@

$script:Window = [System.Windows.Markup.XamlReader]::Parse($xamlText)
$script:StopButton = $script:Window.FindName('StopButton')
$script:ActivityText = $script:Window.FindName('ActivityText')
$script:RootGrid = $script:Window.FindName('RootGrid')
$script:SidebarBorder = $script:Window.FindName('SidebarBorder')
$script:SidebarRefreshButton = $script:Window.FindName('SidebarRefreshButton')
$script:SidebarCountText = $script:Window.FindName('SidebarCountText')
$script:SidebarScroll = $script:Window.FindName('SidebarScroll')
$script:RunsListPanel = $script:Window.FindName('RunsListPanel')
$script:SidebarFooterText = $script:Window.FindName('SidebarFooterText')

$script:HeaderTitleText = $script:Window.FindName('HeaderTitleText')
$script:StatusBadge = $script:Window.FindName('StatusBadge')
$script:StatusDot = $script:Window.FindName('StatusDot')
$script:StatusText = $script:Window.FindName('StatusText')
$script:MetadataExpander = $script:Window.FindName('MetadataExpander')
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

$script:ComposerStatusText = $script:Window.FindName('ComposerStatusText')
$script:ComposerBoxBorder = $script:Window.FindName('ComposerBoxBorder')
$script:ComposerPlaceholder = $script:Window.FindName('ComposerPlaceholder')
$script:ComposerInput = $script:Window.FindName('ComposerInput')
$script:SendButton = $script:Window.FindName('SendButton')

$script:RunDirBox.Text = $script:RunDirPath
if ($SmokeTest) {
    $script:Window.ShowActivated = $false
}

$script:BrushCache = @{}
function Get-Brush {
    param([string]$Hex)
    if (-not $script:BrushCache.ContainsKey($Hex)) {
        $brush = ConvertFrom-HexColor $Hex
        if ($brush.CanFreeze) { $brush.Freeze() }
        $script:BrushCache[$Hex] = $brush
    }
    return $script:BrushCache[$Hex]
}

$script:StreamCache = @{}
$script:RunProjectionCache = @{}
$script:CardVisualCache = @{}
$script:ExpandedState = @{}
$script:ScrollOffsetByRun = @{}
$script:LastFileSigs = @{ Manifest = ''; Prompt = ''; Events = ''; Stderr = '' }
$script:LastRaw = @{ Manifest = ''; Prompt = ''; Events = ''; Stderr = '' }
$script:LastRenderedSignature = $null
$script:LastSidebarSignature = $null
$script:DiscoveredRuns = @()
$script:CurrentManifest = $null
$script:RenderedCardCount = 0
$script:EffectiveStatus = 'unknown'
$script:PendingLaunch = $null
$script:ComposerFeedbackOverride = $null
$script:RenderError = $null
$script:UiTestSummary = $null
$script:IsClosing = $false
$script:DraftKey = ''
$script:DraftMemory = @{}
$script:LoadingDraft = $false
$script:KnownRunDirs = @{}
$script:KnownRunDirs[$script:RunDirPath] = $true

function Get-ExpandedKey {
    param([string]$CardKey)
    return (Normalize-WorkspacePath $script:RunDirPath) + '|' + $CardKey
}

function Get-StatusAccentHex {
    param([string]$Status)
    switch ($Status) {
        'process_completed' { return '#38B2AC' }
        'running'           { return '#63A4FF' }
        'launching'         { return '#38B2AC' }
        { $_ -in @('process_failed', 'agent_failed', 'failed', 'timed_out', 'interrupted') } { return '#E06C75' }
        default             { return '#8B95A5' }
    }
}

function New-SelectableTextBox {
    param(
        [string]$Text,
        [bool]$Monospace = $false,
        [string]$ForegroundHex = '#E6E9EF',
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
        [bool]$DefaultExpanded = $false,
        [string]$StatusHex = '',
        [string]$HeaderBadge = '',
        [string]$HeaderPreview = ''
    )
    $stateKey = Get-ExpandedKey $CardKey
    $isExp = if ($script:ExpandedState.ContainsKey($stateKey)) { [bool]$script:ExpandedState[$stateKey] } else { $DefaultExpanded }

    $exp = New-Object System.Windows.Controls.Expander
    $exp.IsExpanded = $isExp
    $exp.Tag = $stateKey
    $exp.Margin = New-Object System.Windows.Thickness(0, 4, 0, 4)
    $exp.Add_Expanded({
        param($sender, $e)
        $script:ExpandedState[[string]$sender.Tag] = $true
    })
    $exp.Add_Collapsed({
        param($sender, $e)
        $script:ExpandedState[[string]$sender.Tag] = $false
    })

    if ([string]::IsNullOrWhiteSpace($StatusHex) -and [string]::IsNullOrWhiteSpace($HeaderBadge) -and [string]::IsNullOrWhiteSpace($HeaderPreview)) {
        $exp.Header = $HeaderText
    } else {
        $hdrDock = New-Object System.Windows.Controls.DockPanel
        $hdrDock.LastChildFill = $true

        if (-not [string]::IsNullOrWhiteSpace($HeaderBadge)) {
            $badgeTb = New-Object System.Windows.Controls.TextBlock
            $badgeTb.Text = $HeaderBadge
            $badgeTb.Foreground = Get-Brush $(if ($HeaderBadge -eq 'ERROR' -or $HeaderBadge -eq 'failed') { '#E06C75' } elseif ($HeaderBadge -eq 'DONE') { '#4EC9A0' } else { '#8E99AA' })
            $badgeTb.FontFamily = New-Object System.Windows.Media.FontFamily('Consolas')
            $badgeTb.FontSize = 11
            $badgeTb.Margin = New-Object System.Windows.Thickness(10, 0, 2, 0)
            $badgeTb.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            [System.Windows.Controls.DockPanel]::SetDock($badgeTb, [System.Windows.Controls.Dock]::Right)
            $null = $hdrDock.Children.Add($badgeTb)
        }

        $leftPanel = New-Object System.Windows.Controls.StackPanel
        $leftPanel.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $leftPanel.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

        if (-not [string]::IsNullOrWhiteSpace($StatusHex)) {
            $dot = New-Object System.Windows.Shapes.Ellipse
            $dot.Width = 7
            $dot.Height = 7
            $dot.Fill = Get-Brush $StatusHex
            $dot.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
            $dot.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            $null = $leftPanel.Children.Add($dot)
        }

        $titleTb = New-Object System.Windows.Controls.TextBlock
        $titleTb.Text = $HeaderText
        $titleTb.Foreground = Get-Brush '#CBD3DF'
        $titleTb.FontSize = 12
        $titleTb.FontWeight = [System.Windows.FontWeights]::Medium
        $titleTb.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $null = $leftPanel.Children.Add($titleTb)

        if (-not [string]::IsNullOrWhiteSpace($HeaderPreview)) {
            $prevTb = New-Object System.Windows.Controls.TextBlock
            $prevTb.Text = '  ' + $HeaderPreview
            $prevTb.Foreground = Get-Brush '#7A8596'
            $prevTb.FontFamily = New-Object System.Windows.Media.FontFamily('Consolas')
            $prevTb.FontSize = 11
            $prevTb.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
            $prevTb.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            $null = $leftPanel.Children.Add($prevTb)
        }

        $null = $hdrDock.Children.Add($leftPanel)
        $exp.Header = $hdrDock
    }

    $inner = New-Object System.Windows.Controls.Border
    $inner.Background = Get-Brush '#0E1116'
    $inner.BorderBrush = Get-Brush '#232934'
    $inner.BorderThickness = New-Object System.Windows.Thickness(1)
    $inner.CornerRadius = New-Object System.Windows.CornerRadius(6)
    $inner.Padding = New-Object System.Windows.Thickness(10, 8, 10, 8)
    $inner.Child = New-SelectableTextBox -Text $DetailText -Monospace $true -ForegroundHex '#C9D2E0' -FontSize 11.8

    $exp.Content = $inner
    return $exp
}

function Save-CurrentDraft {
    if (-not $script:DraftKey -or $script:LoadingDraft) { return }
    $text = [string]$script:ComposerInput.Text
    $script:DraftMemory[$script:DraftKey] = $text
    if ($script:PersistDrafts) { Write-WorkbenchDraft $script:WorkbenchRoot $script:DraftKey $text }
}

function Load-CurrentDraft {
    $key = Get-DraftKey $script:RunDirPath
    if ($key -eq $script:DraftKey) { return }
    $script:LoadingDraft = $true
    try {
        $script:DraftKey = $key
        $text = ''
        if ($script:DraftMemory.ContainsKey($key)) { $text=$script:DraftMemory[$key] }
        elseif ($script:PersistDrafts) { $text=Read-WorkbenchDraft $script:WorkbenchRoot $key }
        $script:ComposerInput.Text = $text
    } finally { $script:LoadingDraft=$false }
}

function Complete-SubmittedDraft {
    param($Launch)
    $key=$Launch.DraftKey
    if (-not $key) { return }
    $text = if ($key -eq $script:DraftKey) { $script:ComposerInput.Text } else { $script:DraftMemory[$key] }
    if ($text -ceq $Launch.OriginalText) {
        $script:DraftMemory[$key]=''
        if ($script:PersistDrafts) { Write-WorkbenchDraft $script:WorkbenchRoot $key '' }
        if ($key -eq $script:DraftKey) { $script:ComposerInput.Clear() }
    }
}

function Publish-WorkbenchState {
    if (-not $script:PersistDrafts) { return }
    Write-WorkbenchJson (Join-Path $script:WorkbenchRoot 'window.json') @{pid=$PID; runDir=$script:RunDirPath; updatedAt=[DateTime]::UtcNow.ToString('o')}
}

function Receive-WorkbenchRequests {
    if (-not $script:PersistDrafts) { return }
    foreach ($requestFile in @(Get-ChildItem -LiteralPath (Join-Path $script:WorkbenchRoot 'inbox') -Filter '*.json' | Sort-Object LastWriteTimeUtc,Name)) {
        $request=Read-ManifestSafe $requestFile.FullName
        if ($null -eq $request) { continue }
        $target=[string](Get-Prop $request 'runDir')
        try {
            if (-not [IO.Path]::IsPathRooted($target) -or -not (Test-Path -LiteralPath (Join-Path $target 'manifest.json'))) { throw 'Requested run is unavailable.' }
            Switch-RunDirectory $target
            $script:MetadataExpander.Visibility='Visible'
            $script:RefreshButton.IsEnabled=$true
            $script:SidebarRefreshButton.IsEnabled=$true
            $script:PollTimer.Start()
            $script:Window.WindowState='Normal'
            $script:Window.Show()
            $null=$script:Window.Activate()
            $script:Window.Topmost=$true
            $script:Window.Topmost=$false
            Publish-WorkbenchState
        } catch { $script:ActivityText.Text="Open failed: $($_.Exception.Message)" }
        Remove-Item -LiteralPath $requestFile.FullName -Force
    }
}

function Update-PlaceholderVisibility {
    if ($null -eq $script:ComposerPlaceholder -or $null -eq $script:ComposerInput) { return }
    $hasText = -not [string]::IsNullOrEmpty($script:ComposerInput.Text)
    $script:ComposerPlaceholder.Visibility = if ($hasText -or -not $script:ComposerInput.IsEnabled) {
        [System.Windows.Visibility]::Collapsed
    } else {
        [System.Windows.Visibility]::Visible
    }
}

function Apply-ComposerEligibility {
    param($Eligibility)
    $enabled = [bool]$Eligibility.Enabled
    $script:ComposerInput.IsEnabled = $enabled
    $script:SendButton.IsEnabled = $enabled

    if ($enabled) {
        $script:ComposerBoxBorder.Background = Get-Brush '#181B21'
        $script:ComposerBoxBorder.BorderBrush = Get-Brush '#2C3743'
    } else {
        $script:ComposerBoxBorder.Background = Get-Brush '#15171C'
        $script:ComposerBoxBorder.BorderBrush = Get-Brush '#222630'
    }

    if (-not [string]::IsNullOrWhiteSpace($script:ComposerFeedbackOverride)) {
        $script:ComposerStatusText.Text = $script:ComposerFeedbackOverride
        $isErr = $script:ComposerFeedbackOverride.StartsWith('Launch failed') -or
                 $script:ComposerFeedbackOverride.StartsWith('Failed to start') -or
                 $script:ComposerFeedbackOverride.StartsWith('Enter a prompt')
        $script:ComposerStatusText.Foreground = Get-Brush $(if ($isErr) { '#E58B8B' } else { '#5EC4B9' })
    } else {
        $script:ComposerStatusText.Text = [string]$Eligibility.Reason
        $fg = switch ($Eligibility.Code) {
            'ready'     { '#7C8798' }
            'launching' { '#5EC4B9' }
            'running'   { '#79B1F2' }
            default     { '#C88D8D' }
        }
        $script:ComposerStatusText.Foreground = Get-Brush $fg
    }
    Update-PlaceholderVisibility
    if (-not $script:LoadingDraft -and $null -ne $script:DraftTimer) { $script:DraftTimer.Stop(); $script:DraftTimer.Start() }
}

function Update-ComposerState {
    $elig = Get-ComposerEligibility -Manifest $script:CurrentManifest -EffectiveStatus $script:EffectiveStatus -PendingLaunch ($null -ne $script:PendingLaunch)
    Apply-ComposerEligibility -Eligibility $elig
}

function Update-StatusHeader {
    param(
        $Manifest,
        [string]$PromptText,
        [string]$FallbackConvId,
        [string]$FallbackModel,
        [int]$CardCount,
        [int]$ParseWarnings,
        [bool]$HasPartialTail
    )
    $runId = [string](Get-Prop $Manifest 'runId')
    if ([string]::IsNullOrWhiteSpace($runId)) {
        $runId = [System.IO.Path]::GetFileName($script:RunDirPath)
    }

    $effective = Get-EffectiveRunStatus -Manifest $Manifest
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

    $title = Get-PromptTitle -PromptText $PromptText -FallbackTitle $runId -MaxLength 72
    $script:HeaderTitleText.Text = $title
    $script:Window.Title = "$title - AGY Workbench"

    $script:RunIdBox.Text = if ($runId) { $runId } else { '(no runId)' }
    $script:ConversationIdBox.Text = $convId
    $script:ModelText.Text = $model
    $script:WorkspaceBox.Text = $cwd
    $script:RunDirBox.Text = $script:RunDirPath
    $script:StatusText.Text = $effective

    switch ($effective) {
        'process_completed' {
            $script:StatusDot.Fill = Get-Brush '#38B2AC'
            $script:StatusBadge.BorderBrush = Get-Brush '#285E5A'
            $script:StatusBadge.Background = Get-Brush '#152524'
        }
        'running' {
            $script:StatusDot.Fill = Get-Brush '#63A4FF'
            $script:StatusBadge.BorderBrush = Get-Brush '#345585'
            $script:StatusBadge.Background = Get-Brush '#162133'
        }
        { $_ -in @('process_failed', 'agent_failed', 'failed', 'timed_out', 'interrupted') } {
            $script:StatusDot.Fill = Get-Brush '#E06C75'
            $script:StatusBadge.BorderBrush = Get-Brush '#6F3439'
            $script:StatusBadge.Background = Get-Brush '#271719'
        }
        default {
            $script:StatusDot.Fill = Get-Brush '#9BA5B4'
            $script:StatusBadge.BorderBrush = Get-Brush '#323C4B'
            $script:StatusBadge.Background = Get-Brush '#1B2128'
        }
    }

    $summaryParts = New-Object System.Collections.Generic.List[string]
    $summaryParts.Add("$CardCount items")
    $manifestWarnings = 0
    $mw = Get-Prop $Manifest 'parseWarnings'
    if ($null -ne $mw) { [void][int]::TryParse([string]$mw, [ref]$manifestWarnings) }
    $totalWarnings = $ParseWarnings + $manifestWarnings
    if ($totalWarnings -gt 0) { $summaryParts.Add("$totalWarnings parse warnings") }
    if ($HasPartialTail) { $summaryParts.Add('streaming line pending') }
    $script:SummaryText.Text = ($summaryParts -join ' | ')
    $script:UpdatedText.Text = 'Updated ' + (Get-Date).ToString('HH:mm:ss')

    if ($cwd -and $cwd -ne '-') {
        $wsLeaf = [System.IO.Path]::GetFileName($cwd.TrimEnd('\', '/'))
        $script:SidebarFooterText.Text = if ($wsLeaf) { "Workspace: $wsLeaf" } else { $cwd }
        $script:SidebarFooterText.ToolTip = $cwd
    } else {
        $script:SidebarFooterText.Text = 'Nearby sibling runs'
        $script:SidebarFooterText.ToolTip = $null
    }

    Update-ComposerState
}

function Invoke-DeleteRun {
    param([string]$TargetDir)
    if ($null -ne $script:PendingLaunch) { return }
    $runs = Discover-SiblingRuns -CurrentRunDir $script:RunDirPath
    $selected = $runs | Where-Object { $_.RunDir -eq $TargetDir } | Select-Object -First 1
    if ($null -eq $selected) { return }
    $message = "Delete this local run record?`n`n$($selected.Title)`n$TargetDir`n`nThe files will move to .deleted-runs beside your run folders. This is recoverable and does not delete the AGY conversation or other turns."
    $answer = [System.Windows.MessageBox]::Show($script:Window, $message, 'Delete local run', 'YesNo', 'Warning', 'No')
    if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { return }
    try {
        $parent = [IO.Path]::GetDirectoryName($script:RunDirPath)
        $null = Move-RunToDeleted -RunDir $TargetDir -AllowedParent $parent
        if ($TargetDir -eq $script:RunDirPath) {
            $next = $runs | Where-Object { $_.RunDir -ne $TargetDir -and [IO.Directory]::Exists($_.RunDir) } | Select-Object -First 1
            $script:ComposerInput.Clear()
            if ($null -ne $next) { Switch-RunDirectory -NewRunDir $next.RunDir }
            else {
                $script:PollTimer.Stop()
                $script:CardsPanel.Children.Clear()
                $script:RunsListPanel.Children.Clear()
                $script:SidebarCountText.Text = '(0)'
                $script:HeaderTitleText.Text = 'No saved runs'
                $script:Window.Title = 'AGY Workbench'
                $script:StatusText.Text = 'No runs'
                $script:SummaryText.Text = 'Local record moved to .deleted-runs.'
                $script:CurrentManifest = $null
                $script:EffectiveStatus = 'unknown'
                $script:ComposerFeedbackOverride = $null
                $script:MetadataExpander.Visibility = 'Collapsed'
                $script:RefreshButton.IsEnabled = $false
                $script:SidebarRefreshButton.IsEnabled = $false
                Update-ComposerState
            }
        } else { Refresh-SidebarRuns -Force }
    } catch {
        $null = [System.Windows.MessageBox]::Show($script:Window, $_.Exception.Message, 'Could not delete run', 'OK', 'Error')
    }
}

function Refresh-SidebarRuns {
    param([switch]$Force)
    $runs = Discover-SiblingRuns -CurrentRunDir $script:RunDirPath
    $allRuns = @{}
    $script:KnownRunDirs[$script:RunDirPath] = $true
    foreach ($dir in @($script:KnownRunDirs.Keys)) {
        if (-not (Test-Path -LiteralPath $dir)) { $script:KnownRunDirs.Remove($dir); continue }
        foreach ($known in (Discover-SiblingRuns -CurrentRunDir $dir)) { $allRuns[$known.RunDir]=$known }
    }
    $runs = @($allRuns.Values)
    $script:DiscoveredRuns = $runs
    $groups = @{}
    foreach ($r in $runs) {
        $groupKey = if ($r.ConversationId) { (Normalize-WorkspacePath $r.Cwd) + '|' + $r.ConversationId } else { $r.RunDir }
        if (-not $groups.ContainsKey($groupKey)) { $groups[$groupKey] = New-Object 'System.Collections.Generic.List[object]' }
        $groups[$groupKey].Add($r)
    }
    $displayRuns = foreach ($group in $groups.Values) {
        $ordered = Get-ConversationRuns -CurrentRunDir $group[0].RunDir
        $latest = $ordered[-1].PSObject.Copy()
        $latest.Title = $ordered[0].Title
        $latest.IsCurrent = [bool]($group | Where-Object { $_.RunDir -eq $script:RunDirPath })
        if ($ordered.Count -gt 1) { $latest.ShortStatus += " | $($ordered.Count) turns" }
        $latest
    }
    $runs = @($displayRuns | Sort-Object SortTicks -Descending)

    $sigParts = New-Object System.Collections.Generic.List[string]
    foreach ($r in $runs) {
        $sigParts.Add("$($r.RunDir)|$($r.Title)|$($r.Status)|$($r.ShortStatus)|$($r.TimeLabel)|$($r.IsCurrent)")
    }
    $sig = ($sigParts -join "`n")
    if (-not $Force -and $sig -eq $script:LastSidebarSignature) {
        return
    }
    $script:LastSidebarSignature = $sig

    $script:SidebarCountText.Text = "($($runs.Count))"
    $script:RunsListPanel.Children.Clear()

    $itemStyle = $script:Window.FindResource('SidebarItemButtonStyle')
    foreach ($run in $runs) {
        $btn = New-Object System.Windows.Controls.Button
        $btn.Style = $itemStyle
        $btn.Tag = $run.RunDir
        $btn.ToolTip = "$($run.RunId)`n$($run.RunDir)"
        $menu = New-Object System.Windows.Controls.ContextMenu
        $deleteItem = New-Object System.Windows.Controls.MenuItem
        $deleteItem.Header = 'Delete local run...'
        $deleteItem.Tag = $run.RunDir
        $deleteItem.ToolTip = 'Moves only the latest local turn to .deleted-runs; earlier turns are retained.'
        $deleteItem.Add_Click({ param($sender, $e) Invoke-DeleteRun -TargetDir ([string]$sender.Tag) })
        $null = $menu.Items.Add($deleteItem)
        $menu.Add_Opened({
            param($sender, $e)
            $item = $sender.Items[0]
            $m = Read-ManifestSafe (Join-Path ([string]$item.Tag) 'manifest.json')
            $item.IsEnabled = ($null -eq $script:PendingLaunch -and $null -ne $m -and
                (Get-EffectiveRunStatus $m) -in @('process_completed','process_failed','agent_failed','failed','timed_out','timeout','incomplete','interrupted','cancelled'))
        })
        $btn.ContextMenu = $menu

        $outer = New-Object System.Windows.Controls.Border
        $outer.CornerRadius = New-Object System.Windows.CornerRadius(7)
        $outer.Padding = New-Object System.Windows.Thickness(10, 8, 10, 8)
        if ($run.IsCurrent) {
            $outer.Background = Get-Brush '#20262E'
            $outer.BorderBrush = Get-Brush '#34B3A0'
            $outer.BorderThickness = New-Object System.Windows.Thickness(3, 0, 0, 0)
        } else {
            $outer.Background = [System.Windows.Media.Brushes]::Transparent
            $outer.BorderThickness = New-Object System.Windows.Thickness(3, 0, 0, 0)
            $outer.BorderBrush = [System.Windows.Media.Brushes]::Transparent
        }

        $stack = New-Object System.Windows.Controls.StackPanel

        $titleTb = New-Object System.Windows.Controls.TextBlock
        $titleTb.Text = $run.Title
        $titleTb.FontSize = 12.5
        $titleTb.FontWeight = if ($run.IsCurrent) { [System.Windows.FontWeights]::SemiBold } else { [System.Windows.FontWeights]::Normal }
        $titleTb.Foreground = Get-Brush $(if ($run.IsCurrent) { '#F2F4F8' } else { '#C5CCD8' })
        $titleTb.TextWrapping = [System.Windows.TextWrapping]::NoWrap
        $titleTb.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $null = $stack.Children.Add($titleTb)

        $metaRow = New-Object System.Windows.Controls.StackPanel
        $metaRow.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $metaRow.Margin = New-Object System.Windows.Thickness(0, 4, 0, 0)

        $dot = New-Object System.Windows.Shapes.Ellipse
        $dot.Width = 6
        $dot.Height = 6
        $dot.Fill = Get-Brush (Get-StatusAccentHex $run.Status)
        $dot.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
        $dot.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $null = $metaRow.Children.Add($dot)

        $subText = if ($run.TimeLabel) { "$($run.ShortStatus) | $($run.TimeLabel)" } else { $run.ShortStatus }
        $metaTb = New-Object System.Windows.Controls.TextBlock
        $metaTb.Text = $subText
        $metaTb.FontSize = 10.8
        $metaTb.Foreground = Get-Brush $(if ($run.IsCurrent) { '#8BB5B0' } else { '#7B8698' })
        $metaTb.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $null = $metaRow.Children.Add($metaTb)

        $null = $stack.Children.Add($metaRow)
        $outer.Child = $stack
        $btn.Content = $outer

        $btn.Add_Click({
            param($sender, $e)
            $targetDir = [string]$sender.Tag
            if (-not [string]::IsNullOrWhiteSpace($targetDir)) {
                Switch-RunDirectory -NewRunDir $targetDir
            }
        })

        $null = $script:RunsListPanel.Children.Add($btn)
    }
}

function Add-TranscriptCard {
    param($Card)
    switch ($Card.Kind) {
        'prompt' {
            $wrap = New-Object System.Windows.Controls.Border
            $wrap.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
            $wrap.MaxWidth = 600
            $wrap.Background = Get-Brush '#1B252B'
            $wrap.BorderBrush = Get-Brush '#2C4148'
            $wrap.BorderThickness = New-Object System.Windows.Thickness(1)
            $wrap.CornerRadius = New-Object System.Windows.CornerRadius(14, 14, 4, 14)
            $wrap.Padding = New-Object System.Windows.Thickness(14, 10, 14, 11)
            $wrap.Margin = New-Object System.Windows.Thickness(72, 6, 0, 14)

            $stack = New-Object System.Windows.Controls.StackPanel
            $lbl = New-Object System.Windows.Controls.TextBlock
            $lbl.Text = if ($Card.Badge) { "$($Card.Label) ($($Card.Badge))" } else { $Card.Label }
            $lbl.Foreground = Get-Brush '#69B9B0'
            $lbl.FontSize = 10.5
            $lbl.FontWeight = [System.Windows.FontWeights]::SemiBold
            $lbl.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
            $null = $stack.Children.Add($lbl)

            $null = $stack.Children.Add((New-SelectableTextBox -Text $Card.Text -Monospace $false -ForegroundHex '#EEF2F6' -FontSize 13.5))
            $wrap.Child = $stack
            $null = $script:CardsPanel.Children.Add($wrap)
        }
        'agent' {
            $container = New-Object System.Windows.Controls.StackPanel
            $container.Margin = New-Object System.Windows.Thickness(0, 6, 0, 16)

            $hdr = New-Object System.Windows.Controls.DockPanel
            $hdr.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)
            if (-not [string]::IsNullOrWhiteSpace($Card.Badge)) {
                $bTb = New-Object System.Windows.Controls.TextBlock
                $bTb.Text = $Card.Badge
                $bTb.Foreground = Get-Brush '#6F7B8C'
                $bTb.FontFamily = New-Object System.Windows.Media.FontFamily('Consolas')
                $bTb.FontSize = 10.5
                [System.Windows.Controls.DockPanel]::SetDock($bTb, [System.Windows.Controls.Dock]::Right)
                $null = $hdr.Children.Add($bTb)
            }
            $rTb = New-Object System.Windows.Controls.TextBlock
            $rTb.Text = $Card.Label
            $rTb.Foreground = Get-Brush '#65B8AF'
            $rTb.FontSize = 11
            $rTb.FontWeight = [System.Windows.FontWeights]::SemiBold
            $null = $hdr.Children.Add($rTb)
            $null = $container.Children.Add($hdr)

            $null = $container.Children.Add((New-MarkdownView -Text $Card.Text))

            $srcExp = New-DetailExpander -CardKey ('source-' + $Card.Key) -HeaderText 'Markdown source' -DetailText $Card.Text -DefaultExpanded $false
            $srcExp.Margin = New-Object System.Windows.Thickness(0, 8, 0, 0)
            $srcExp.Opacity = 0.85
            $null = $container.Children.Add($srcExp)

            $null = $script:CardsPanel.Children.Add($container)
        }
        'tool' {
            $panel = New-Object System.Windows.Controls.StackPanel
            $panel.Margin = New-Object System.Windows.Thickness(0,6,0,10)
            $badge = $Card.Badge
            if ($null -ne $Card.Duration) { $badge += (' | {0:0.00}s' -f [double]$Card.Duration) }
            $header = New-Object System.Windows.Controls.TextBlock
            $header.Text = "$($Card.Label)  |  $badge"
            $header.Foreground = Get-Brush $(if ($Card.HasError) { '#E58B8B' } else { '#65B8AF' })
            $header.Margin = New-Object System.Windows.Thickness(8,4,8,4)
            $null=$panel.Children.Add($header)
            if ($Card.Command) {
                $commandBox=New-SelectableTextBox -Text $Card.Command -Monospace $true -FontSize 12
                $commandBox.MaxHeight=90
                $commandBox.VerticalScrollBarVisibility='Auto'
                $null=$panel.Children.Add($commandBox)
            }
            if ($Card.Summary) { $null=$panel.Children.Add((New-SelectableTextBox -Text $Card.Summary -FontSize 12)) }
            $row=New-DetailExpander -CardKey $Card.Key -HeaderText 'Full tool details' -DetailText $Card.DetailJson -DefaultExpanded $false
            $null=$panel.Children.Add($row)
            $null=$script:CardsPanel.Children.Add($panel)
        }
        'subagent' {
            $detail = "$($Card.Text)`n`n$($Card.DetailJson)"
            $row = New-DetailExpander -CardKey $Card.Key -HeaderText $Card.Label -DetailText $detail -DefaultExpanded $false -StatusHex '#63A4FF' -HeaderBadge $Card.Badge
            $null = $script:CardsPanel.Children.Add($row)
        }
        'result' {
            $isOk = ($Card.Status -eq 'SUCCESS')
            $accentHex = if ($isOk) { '#34B3A0' } else { '#E06C75' }
            $bgHex = if ($isOk) { '#141D1D' } else { '#211618' }
            $borderHex = if ($isOk) { '#284C47' } else { '#663438' }

            $box = New-Object System.Windows.Controls.Border
            $box.Background = Get-Brush $bgHex
            $box.BorderBrush = Get-Brush $borderHex
            $box.BorderThickness = New-Object System.Windows.Thickness(3, 1, 1, 1)
            $box.CornerRadius = New-Object System.Windows.CornerRadius(8)
            $box.Padding = New-Object System.Windows.Thickness(14, 10, 14, 10)
            $box.Margin = New-Object System.Windows.Thickness(0, 8, 0, 12)

            $stack = New-Object System.Windows.Controls.StackPanel
            $lbl = New-Object System.Windows.Controls.TextBlock
            $lbl.Text = $Card.Label
            $lbl.Foreground = Get-Brush $accentHex
            $lbl.FontSize = 11
            $lbl.FontWeight = [System.Windows.FontWeights]::SemiBold
            $lbl.Margin = New-Object System.Windows.Thickness(0, 0, 0, 5)
            $null = $stack.Children.Add($lbl)

            $null = $stack.Children.Add((New-SelectableTextBox -Text $Card.Text -Monospace $false -ForegroundHex '#E6E9EF' -FontSize 13))
            $resExp = New-DetailExpander -CardKey $Card.Key -HeaderText 'Result JSON' -DetailText $Card.DetailJson -DefaultExpanded $false
            $resExp.Margin = New-Object System.Windows.Thickness(0, 8, 0, 0)
            $null = $stack.Children.Add($resExp)

            $box.Child = $stack
            $null = $script:CardsPanel.Children.Add($box)
        }
        'stderr' {
            $box = New-Object System.Windows.Controls.Border
            $box.Background = Get-Brush '#211719'
            $box.BorderBrush = Get-Brush '#9E4B50'
            $box.BorderThickness = New-Object System.Windows.Thickness(3, 1, 1, 1)
            $box.CornerRadius = New-Object System.Windows.CornerRadius(8)
            $box.Padding = New-Object System.Windows.Thickness(14, 10, 14, 10)
            $box.Margin = New-Object System.Windows.Thickness(0, 8, 0, 12)

            $stack = New-Object System.Windows.Controls.StackPanel
            $lbl = New-Object System.Windows.Controls.TextBlock
            $lbl.Text = $Card.Label
            $lbl.Foreground = Get-Brush '#EA848A'
            $lbl.FontSize = 11
            $lbl.FontWeight = [System.Windows.FontWeights]::SemiBold
            $lbl.Margin = New-Object System.Windows.Thickness(0, 0, 0, 5)
            $null = $stack.Children.Add($lbl)

            $null = $stack.Children.Add((New-DetailExpander -CardKey $Card.Key -HeaderText 'Diagnostics output' -DetailText $Card.Text -DefaultExpanded $true))
            $box.Child = $stack
            $null = $script:CardsPanel.Children.Add($box)
        }
        'raw' {
            $row = New-DetailExpander -CardKey $Card.Key -HeaderText $Card.Label -DetailText $Card.DetailJson -DefaultExpanded $false -StatusHex '#6F7B8C' -HeaderBadge $Card.Badge
            $row.Opacity = 0.85
            $null = $script:CardsPanel.Children.Add($row)
        }
    }
}

function Convert-RunCards {
    param($manifestObj, $pRead, $events, $sRead)
    $cards = New-Object System.Collections.Generic.List[object]

    if ($pRead.Exists) {
        $cards.Add(@{
            Kind = 'prompt'
            Key = 'prompt'
            Label = 'You'
            Badge = ''
            Text = $pRead.Text
        })
    }

    $responseByKey = @{}
    $toolByKey = @{}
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
            $alreadyDisplayed = $false
            foreach ($responseEntry in $responseByKey.Values) {
                if (([string]$responseEntry.Text).Trim() -ceq ([string]$respText).Trim()) {
                    $alreadyDisplayed = $true
                    break
                }
            }
            if (-not $alreadyDisplayed -and $null -ne $respText -and [string]$respText -ne '') {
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
                Label = "Result - $resStatus"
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
                    Label = 'Event - step_update'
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
                    $rLabel = "AGY"
                } else {
                    $rKey = "resp:anon:$anonCounter"
                    $rLabel = 'AGY'
                }

                if ($responseByKey.ContainsKey($rKey)) {
                    $entry = $responseByKey[$rKey]
                    if ($null -ne $delta -and [string]$delta -ne '') {
                        $entry.Text = $entry.Text + [string]$delta
                    }
                    if ($stepState) {
                        $entry.Badge = if ($null -ne $stepIndex) { "step $stepIndex | $stepState" } else { $stepState }
                    }
                } elseif ($null -ne $delta -and [string]$delta -ne '') {
                    $badgeText = if ($null -ne $stepIndex -and $stepState) {
                        "step $stepIndex | $stepState"
                    } elseif ($null -ne $stepIndex) {
                        "step $stepIndex"
                    } else {
                        $stepState
                    }
                    $entry = @{
                        Kind = 'agent'
                        Key = $rKey
                        Label = $rLabel
                        Badge = $badgeText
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
                $toolIndex = Get-Prop $step 'step_index'
                $toolKey = if ($null -ne $toolIndex) { "tool:$toolIndex" } else { "tool:event:$idx" }
                if (-not $toolByKey.ContainsKey($toolKey)) {
                    $toolCard = @{ Kind='tool'; Key=$toolKey; History=(New-Object 'System.Collections.Generic.List[object]') }
                    $toolByKey[$toolKey] = $toolCard
                    $cards.Add($toolCard)
                }
                $toolCard = $toolByKey[$toolKey]
                $toolCard.History.Add($step)
                $toolCard.ToolName = $toolName
                $toolCard.Label = "Tool: $toolName"
                $toolCard.Badge = $stepState
                $toolCard.HasError = $hasErr
                $toolCard.Summary = if ($errText) { "Error: $errText" } else { '' }
                $toolCard.DetailJson = ConvertTo-JsonSafe ($toolCard.History.ToArray())
                $presentation = Get-ToolPresentation $toolCard.History
                $toolCard.Command = $presentation.Command
                $toolCard.Duration = $presentation.Duration
                $toolCard.Summary = $presentation.Summary
                $toolCard.HasError = $hasErr -or [bool]$presentation.Error
            } elseif ($stepType -eq 'user_input') {
                $handled = $true
                $uText = Get-Prop $step 'text_delta'
                if ($null -eq $uText -or [string]$uText -eq '') { $uText = Get-Prop $step 'text' }
                if ($null -ne $uText -and [string]$uText -ne '') {
                    $anonCounter++
                    $cards.Add(@{
                        Kind = 'prompt'
                        Key = "user:$idx"
                        Label = 'You'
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
                            Label = "Subagent: $subRole"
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
                    Label = "Event: step_update ($labelType)"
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
            Label = "Event: $otherLabel"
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
                Label = "Result - $mResStatus"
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
                Label = 'Spawn Error'
                Badge = 'failed'
                Text = $spawnErr
            })
        }
    }

    if ($sRead.Exists -and -not [string]::IsNullOrWhiteSpace($sRead.Text)) {
        $cards.Add(@{
            Kind = 'stderr'
            Key = 'stderr'
            Label = 'Stderr Diagnostics'
            Badge = 'stderr.log'
            Text = $sRead.Text
        })
    }

    return ,$cards.ToArray()
}

function Update-ActivityStatus {
    $m = $script:CurrentManifest
    $running = $script:EffectiveStatus -eq 'running'
    $script:StopButton.IsEnabled = $running -and (Get-Prop $m 'supportsCancel') -and -not (Test-Path -LiteralPath (Join-Path $script:RunDirPath 'cancel-request.json'))
    $startTime = [DateTimeOffset]::MinValue
    $lastTime = [DateTimeOffset]::MinValue
    $parts = New-Object 'System.Collections.Generic.List[string]'
    if ([DateTimeOffset]::TryParse([string](Get-Prop $m 'startedAt'),[ref]$startTime)) {
        $endTime = [DateTimeOffset]::UtcNow
        $ended = [string](Get-Prop $m 'endedAt')
        if ($ended) { $null = [DateTimeOffset]::TryParse($ended,[ref]$endTime) }
        $parts.Add(('Elapsed {0:mm\:ss}' -f ($endTime-$startTime)))
    }
    if ($running) {
        $last = [string](Get-Prop $m 'lastActivityAt')
        if (-not $last) { $last=[string](Get-Prop $m 'startedAt') }
        if ([DateTimeOffset]::TryParse($last,[ref]$lastTime)) {
            $idle = [int]([DateTimeOffset]::UtcNow-$lastTime).TotalSeconds
            $parts.Add("Last activity ${idle}s ago")
            if ($idle -ge 30) { $parts.Add('Waiting for new events') }
        }
        $tool = [string](Get-Prop $m 'currentTool')
        if ($tool) { $parts.Add("Tool: $tool") }
        if (Test-Path -LiteralPath (Join-Path $script:RunDirPath 'cancel-request.json')) { $parts.Add('Stopping local process...') }
    }
    if ($script:EffectiveStatus -eq 'cancelled') { $parts.Add('Stopped locally; remote cancellation unverified') }
    $script:ActivityText.Text = $parts -join ' | '
}

function Update-View {
    param([switch]$Force, [double]$RestoreOffset = [double]::NaN)
    if ($script:IsClosing) { return }
    $runs = Get-ConversationRuns -CurrentRunDir $script:RunDirPath
    if ($runs.Count -gt 0 -and $runs[-1].RunDir -ne $script:RunDirPath) {
        Switch-RunDirectory -NewRunDir $runs[-1].RunDir
        return
    }
    $allCards = New-Object 'System.Collections.Generic.List[object]'
    $warnings = 0
    $partial = $false
    foreach ($run in $runs) {
        $dir = $run.RunDir
        $mp = Join-Path $dir 'manifest.json'
        $pp = Join-Path $dir 'prompt.txt'
        $ep = Join-Path $dir 'events.ndjson'
        $sp = Join-Path $dir 'stderr.log'
        $signature = "$(Get-FileSignature $mp)|$(Get-FileSignature $pp)|$(Get-FileSignature $ep)|$(Get-FileSignature $sp)"
        $cached = $script:RunProjectionCache[$dir]
        if ($null -eq $cached -or $cached.Signature -ne $signature) {
            $m = Read-ManifestSafe $mp
            if ($null -eq $m -and $null -ne $cached) { $m = $cached.Manifest; $signature = '' }
            $prompt = Read-Utf8Shared $pp
            $stream = Read-EventStream -Path $ep -Cache $script:StreamCache -Complete ((Get-Prop $m 'status') -ne 'running')
            if ($stream.Transient) { $signature = '' }
            $stderr = Read-Utf8Shared $sp
            $cards = Convert-RunCards -manifestObj $m -pRead $prompt -events $stream.Events -sRead $stderr
            foreach ($card in $cards) {
                $card.Key = $dir + '|' + $card.Key
                $card.Fingerprint = ConvertTo-JsonSafe $card
            }
            $cached = @{ Signature=$signature; Manifest=$m; Prompt=$prompt.Text; Cards=$cards; Warnings=$stream.Warnings; Partial=($stream.Pending.Length -gt 0) }
            $script:RunProjectionCache[$dir] = $cached
        }
        $warnings += $cached.Warnings
        $partial = $partial -or $cached.Partial
        foreach ($card in $cached.Cards) { $allCards.Add($card) }
    }
    $current = $script:RunProjectionCache[$script:RunDirPath]
    if ($null -eq $current) { return }
    $script:CurrentManifest = $current.Manifest
    $script:LastRaw.Prompt = $current.Prompt
    $savedOffset = if (-not [double]::IsNaN($RestoreOffset)) { $RestoreOffset } else { [double]$script:TranscriptScroll.VerticalOffset }
    $wanted = @{}
    $index = 0
    $changed = $false
    foreach ($card in $allCards) {
        $key = $card.Key
        $wanted[$key] = $true
        $fingerprint = $card.Fingerprint
        $cachedVisual = $script:CardVisualCache[$key]
        if ($null -eq $cachedVisual -or $cachedVisual.Fingerprint -cne $fingerprint) {
            if ($null -ne $cachedVisual) { $script:CardsPanel.Children.Remove($cachedVisual.Element) }
            Add-TranscriptCard -Card $card
            $element = $script:CardsPanel.Children[$script:CardsPanel.Children.Count-1]
            $cachedVisual = @{ Element=$element; Fingerprint=$fingerprint }
            $script:CardVisualCache[$key] = $cachedVisual
            $changed = $true
        }
        $element = $cachedVisual.Element
        if ($script:CardsPanel.Children.IndexOf($element) -ne $index) {
            $script:CardsPanel.Children.Remove($element)
            $script:CardsPanel.Children.Insert($index,$element)
            $changed = $true
        }
        $index++
    }
    foreach ($key in @($script:CardVisualCache.Keys)) {
        if (-not $wanted.ContainsKey($key)) {
            $script:CardsPanel.Children.Remove($script:CardVisualCache[$key].Element)
            $script:CardVisualCache.Remove($key)
            $changed = $true
        }
    }
    $script:RenderedCardCount = $allCards.Count
    Update-StatusHeader -Manifest $current.Manifest -PromptText $current.Prompt -FallbackConvId '' -FallbackModel '' -CardCount $allCards.Count -ParseWarnings $warnings -HasPartialTail $partial
    $script:SummaryText.Text = "$($runs.Count) turns | " + $script:SummaryText.Text
    Update-ActivityStatus
    if ($changed -or -not [double]::IsNaN($RestoreOffset)) {
        $script:TranscriptScroll.UpdateLayout()
        if ($script:FollowCheck.IsChecked -eq $true -and [double]::IsNaN($RestoreOffset)) { $script:TranscriptScroll.ScrollToEnd() }
        else { $script:TranscriptScroll.ScrollToVerticalOffset($savedOffset) }
    }
}

function Switch-RunDirectory {
    param([Parameter(Mandatory = $true)][string]$NewRunDir)
    if ([string]::IsNullOrWhiteSpace($NewRunDir) -or -not [System.IO.Directory]::Exists($NewRunDir)) { return }
    $resolved = (Get-Item -LiteralPath $NewRunDir).FullName
    $currentNorm = Normalize-WorkspacePath $script:RunDirPath
    $nextNorm = Normalize-WorkspacePath $resolved
    if ($currentNorm -eq $nextNorm) { return }

    Save-CurrentDraft
    $script:KnownRunDirs[$resolved]=$true
    $script:ScrollOffsetByRun[$currentNorm] = [double]$script:TranscriptScroll.VerticalOffset

    $script:RunDirPath = $resolved
    $script:ManifestPath = Join-Path $script:RunDirPath 'manifest.json'
    $script:PromptPath = Join-Path $script:RunDirPath 'prompt.txt'
    $script:EventsPath = Join-Path $script:RunDirPath 'events.ndjson'
    $script:StderrPath = Join-Path $script:RunDirPath 'stderr.log'
    $script:RunDirBox.Text = $script:RunDirPath

    $script:LastFileSigs = @{ Manifest = ''; Prompt = ''; Events = ''; Stderr = '' }
    $script:LastRaw = @{ Manifest = ''; Prompt = ''; Events = ''; Stderr = '' }
    $script:LastRenderedSignature = $null
    $script:CurrentManifest = $null
    $script:EffectiveStatus = 'unknown'
    $script:ComposerFeedbackOverride = $null

    $restore = if ($script:ScrollOffsetByRun.ContainsKey($nextNorm)) {
        [double]$script:ScrollOffsetByRun[$nextNorm]
    } else {
        0.0
    }
    Update-View -Force -RestoreOffset $restore
    Load-CurrentDraft
    Refresh-SidebarRuns -Force
    Publish-WorkbenchState
}

function Poll-PendingLaunch {
    if ($null -eq $script:PendingLaunch) { return }
    $launch = $script:PendingLaunch

    $switchReady = $false
    if ([System.IO.File]::Exists($launch.NewManifestPath)) {
        $newManifest = Read-ManifestSafe -ManifestPath $launch.NewManifestPath
        if ($null -ne $newManifest) { $switchReady = $true }
    }

    if ($switchReady) {
        $sourceDir = $launch.SourceRunDir
        $newRunDir = $launch.NewRunDir
        $script:PendingLaunch = $null
        $script:ComposerFeedbackOverride = $null
        Complete-SubmittedDraft $launch
        if ((Normalize-WorkspacePath $script:RunDirPath) -eq (Normalize-WorkspacePath $sourceDir)) {
            Switch-RunDirectory -NewRunDir $newRunDir
        } else {
            Refresh-SidebarRuns -Force
            Update-ComposerState
        }
        return
    }

    $proc = $launch.Process
    $hasExited = $false
    try { $hasExited = $proc.HasExited } catch { $hasExited = $true }
    if ($hasExited) {
        if ([System.IO.File]::Exists($launch.NewManifestPath)) {
            $newManifest = Read-ManifestSafe -ManifestPath $launch.NewManifestPath
            if ($null -ne $newManifest) {
                $sourceDir = $launch.SourceRunDir
                $newRunDir = $launch.NewRunDir
                $script:PendingLaunch = $null
                $script:ComposerFeedbackOverride = $null
                Complete-SubmittedDraft $launch
                if ((Normalize-WorkspacePath $script:RunDirPath) -eq (Normalize-WorkspacePath $sourceDir)) {
                            Switch-RunDirectory -NewRunDir $newRunDir
                } else {
                    Refresh-SidebarRuns -Force
                    Update-ComposerState
                }
                return
            }
        }

        $exitCode = $null
        try { $exitCode = $proc.ExitCode } catch {}
        $errRead = Read-Utf8Shared -Path $launch.StderrLogPath -FallbackText ''
        $outRead = Read-Utf8Shared -Path $launch.StdoutLogPath -FallbackText ''
        $detail = Extract-CliFailureDetail -StderrText $errRead.Text -StdoutText $outRead.Text -ExitCode $exitCode
        $script:PendingLaunch = $null
        $script:DraftMemory[$launch.DraftKey] = $launch.OriginalText
        if ($script:PersistDrafts) { Write-WorkbenchDraft $script:WorkbenchRoot $launch.DraftKey $launch.OriginalText }
        if ($script:DraftKey -eq $launch.DraftKey) { $script:ComposerInput.Text = $launch.OriginalText }
        $script:ComposerFeedbackOverride = "Launch failed: $detail Logs: $($launch.StderrLogPath)"
        Update-ComposerState
    }
}

function Invoke-ComposerSend {
    if ($script:IsClosing) { return }
    $elig = Get-ComposerEligibility -Manifest $script:CurrentManifest -EffectiveStatus $script:EffectiveStatus -PendingLaunch ($null -ne $script:PendingLaunch)
    if (-not $elig.Enabled) {
        $script:ComposerFeedbackOverride = $null
        Apply-ComposerEligibility -Eligibility $elig
        return
    }

    $promptText = [string]$script:ComposerInput.Text
    if ([string]::IsNullOrWhiteSpace($promptText)) {
        $script:ComposerFeedbackOverride = 'Enter a prompt before sending.'
        Update-ComposerState
        return
    }

    $bridgePath = Join-Path $PSScriptRoot 'agy-bridge.mjs'
    if (-not [System.IO.File]::Exists($bridgePath)) {
        $script:ComposerFeedbackOverride = "Failed to start CLI: missing $bridgePath"
        Update-ComposerState
        return
    }

    $cwd = [string](Get-Prop $script:CurrentManifest 'cwd')
    if ([string]::IsNullOrWhiteSpace($cwd) -or -not [System.IO.Directory]::Exists($cwd)) {
        $script:ComposerFeedbackOverride = "Failed to start CLI: manifest.cwd does not exist ($cwd)."
        Update-ComposerState
        return
    }

    $agyCmd = [string](Get-Prop $script:CurrentManifest 'command')
    $stateDir = [string](Get-Prop $script:CurrentManifest 'stateDir')

    try {
        $paths = New-ResumeSubmissionPaths -CurrentRunDir $script:RunDirPath
        Write-Utf8NoBom -Path $paths.PromptFilePath -Text $promptText
    } catch {
        $script:ComposerInput.Text = $promptText
        $script:ComposerFeedbackOverride = "Failed to write prompt file: $($_.Exception.Message)"
        Update-ComposerState
        return
    }

    $cliArgs = Build-ResumeCliArguments `
        -BridgeScriptPath $bridgePath `
        -Cwd $cwd `
        -FromRunDir $script:RunDirPath `
        -PromptFilePath $paths.PromptFilePath `
        -NewRunDir $paths.NewRunDir `
        -AgyCommand $agyCmd `
        -StateDir $stateDir

    $quotedArgs = Format-WindowsArgumentList -Arguments $cliArgs
    $nodeExe = Resolve-NodeExecutable

    try {
        $proc = Start-Process `
            -FilePath $nodeExe `
            -ArgumentList $quotedArgs `
            -WorkingDirectory $cwd `
            -WindowStyle Hidden `
            -RedirectStandardOutput $paths.StdoutLogPath `
            -RedirectStandardError $paths.StderrLogPath `
            -PassThru
        try { $null = $proc.Handle } catch {}
    } catch {
        try {
            Write-Utf8NoBom -Path $paths.StderrLogPath -Text ("Start-Process error: " + $_.Exception.Message + "`r`n")
        } catch {}
        $script:ComposerInput.Text = $promptText
        $script:ComposerFeedbackOverride = "Failed to start CLI: $($_.Exception.Message). Logs: $($paths.StderrLogPath)"
        Update-ComposerState
        return
    }

    $script:ComposerFeedbackOverride = $null
    Save-CurrentDraft
    $script:PendingLaunch = @{
        DraftKey        = $script:DraftKey
        Process         = $proc
        SourceRunDir    = $script:RunDirPath
        NewRunDir       = $paths.NewRunDir
        NewManifestPath = $paths.NewManifestPath
        SubmissionDir   = $paths.SubmissionDir
        StdoutLogPath   = $paths.StdoutLogPath
        StderrLogPath   = $paths.StderrLogPath
        OriginalText    = $promptText
        StartedAt       = [DateTime]::UtcNow
    }
    Update-ComposerState
}

function Sync-WpfRenderQueue {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $cb = [System.Action[object]]{ param($f) $f.Continue = $false }
    $null = $script:Window.Dispatcher.BeginInvoke(
        [System.Windows.Threading.DispatcherPriority]::ApplicationIdle,
        $cb,
        $frame
    )
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

function Save-WindowPreviewPng {
    param([Parameter(Mandatory = $true)][string]$Path)
    $root = $script:RootGrid
    if ($null -eq $root) { $root = $script:Window.Content }
    if ($null -eq $root) { throw 'Preview render failed: root visual is null.' }

    $script:Window.UpdateLayout()
    $root.UpdateLayout()
    Sync-WpfRenderQueue
    $script:Window.UpdateLayout()
    $root.UpdateLayout()

    $w = [double]$root.ActualWidth
    $h = [double]$root.ActualHeight
    if ($w -le 0 -or $h -le 0) {
        throw "Preview render failed: invalid visual bounds (${w}x${h})."
    }

    $dpiX = 96.0
    $dpiY = 96.0
    $source = [System.Windows.PresentationSource]::FromVisual($script:Window)
    if ($null -ne $source -and $null -ne $source.CompositionTarget) {
        $m = $source.CompositionTarget.TransformToDevice
        if ($m.M11 -gt 0) { $dpiX = 96.0 * $m.M11 }
        if ($m.M22 -gt 0) { $dpiY = 96.0 * $m.M22 }
    }

    $pxW = [int][Math]::Ceiling($w * ($dpiX / 96.0))
    $pxH = [int][Math]::Ceiling($h * ($dpiY / 96.0))
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap(
        $pxW, $pxH, $dpiX, $dpiY, [System.Windows.Media.PixelFormats]::Pbgra32
    )
    $rtb.Render($root)

    $encoder = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $encoder.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))

    $parentDir = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($Path))
    if (-not [string]::IsNullOrWhiteSpace($parentDir) -and -not [System.IO.Directory]::Exists($parentDir)) {
        $null = [System.IO.Directory]::CreateDirectory($parentDir)
    }
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $encoder.Save($fs)
    } finally {
        $fs.Dispose()
    }
}

function Invoke-InternalUiTests {
    $namedControls = @(
        'RootGrid', 'SidebarBorder', 'SidebarRefreshButton', 'SidebarCountText', 'RunsListPanel',
        'HeaderTitleText', 'StatusBadge', 'StatusDot', 'StatusText', 'MetadataExpander',
        'RunIdBox', 'ConversationIdBox', 'ModelText', 'WorkspaceBox', 'SummaryText',
        'UpdatedText', 'FollowCheck', 'RefreshButton', 'TranscriptScroll', 'CardsPanel',
        'PollStatusText', 'RunDirBox', 'ComposerStatusText', 'ComposerBoxBorder',
        'ComposerPlaceholder', 'ComposerInput', 'SendButton'
    )
    foreach ($ctrlName in $namedControls) {
        $found = $script:Window.FindName($ctrlName)
        if ($null -eq $found) {
            throw "UiTest failed: missing named control '$ctrlName'."
        }
    }

    $script:Window.UpdateLayout()
    if ($script:Window.ActualWidth -lt 900 -or $script:Window.ActualHeight -lt 650) {
        throw "UiTest failed: window size $($script:Window.ActualWidth)x$($script:Window.ActualHeight) below minimum 900x650."
    }
    if ($script:SidebarBorder.ActualWidth -lt 190 -or $script:SidebarBorder.ActualWidth -gt 270) {
        throw "UiTest failed: sidebar width $($script:SidebarBorder.ActualWidth) outside ~220px range."
    }
    if ($script:CardsPanel.MaxWidth -lt 760 -or $script:CardsPanel.MaxWidth -gt 880) {
        throw "UiTest failed: CardsPanel MaxWidth $($script:CardsPanel.MaxWidth) outside ~820px range."
    }
    if ($script:ComposerBoxBorder.ActualHeight -le 0 -or $script:TranscriptScroll.ActualHeight -le 0) {
        throw 'UiTest failed: composer or transcript scroll area has zero height.'
    }

    if ([string]::IsNullOrWhiteSpace($script:HeaderTitleText.Text)) {
        throw 'UiTest failed: HeaderTitleText is empty.'
    }
    if ($script:LastRaw.Prompt -and ($script:HeaderTitleText.Text -eq [string](Get-Prop $script:CurrentManifest 'runId'))) {
        throw 'UiTest failed: HeaderTitleText fell back to runId instead of first prompt line.'
    }

    # Verify composer eligibility matrix in UI controls without real sends
    $readyElig = Get-ComposerEligibility -Manifest ([pscustomobject]@{ status = 'process_completed'; conversationId = 'conv-1' }) -EffectiveStatus 'process_completed' -PendingLaunch $false
    Apply-ComposerEligibility -Eligibility $readyElig
    if (-not $script:ComposerInput.IsEnabled -or -not $script:SendButton.IsEnabled) {
        throw 'UiTest failed: composer should be enabled for process_completed + conversationId.'
    }

    $noConvElig = Get-ComposerEligibility -Manifest ([pscustomobject]@{ status = 'process_completed'; conversationId = '' }) -EffectiveStatus 'process_completed' -PendingLaunch $false
    Apply-ComposerEligibility -Eligibility $noConvElig
    if ($script:ComposerInput.IsEnabled -or $script:SendButton.IsEnabled) {
        throw 'UiTest failed: composer must be disabled when conversationId is missing.'
    }

    $runningElig = Get-ComposerEligibility -Manifest ([pscustomobject]@{ status = 'running'; conversationId = 'conv-1' }) -EffectiveStatus 'running' -PendingLaunch $false
    Apply-ComposerEligibility -Eligibility $runningElig
    if ($script:ComposerInput.IsEnabled -or $script:SendButton.IsEnabled -or $script:ComposerStatusText.Text -notmatch 'running') {
        throw 'UiTest failed: composer must be disabled and explain running status.'
    }

    $interruptedElig = Get-ComposerEligibility -Manifest ([pscustomobject]@{ status = 'running'; conversationId = 'conv-1' }) -EffectiveStatus 'interrupted' -PendingLaunch $false
    Apply-ComposerEligibility -Eligibility $interruptedElig
    if ($script:ComposerInput.IsEnabled -or $script:SendButton.IsEnabled -or $script:ComposerStatusText.Text -notmatch 'interrupted') {
        throw 'UiTest failed: composer must be disabled and explain interrupted status.'
    }

    $launchElig = Get-ComposerEligibility -Manifest ([pscustomobject]@{ status = 'process_completed'; conversationId = 'conv-1' }) -EffectiveStatus 'process_completed' -PendingLaunch $true
    Apply-ComposerEligibility -Eligibility $launchElig
    if ($script:ComposerInput.IsEnabled -or $script:SendButton.IsEnabled) {
        throw 'UiTest failed: composer must be disabled while launch is pending.'
    }

    Update-ComposerState

    # Verify expanded state preservation across Update-View -Force
    $testExpKey = Get-ExpandedKey 'uitest-probe'
    $script:ExpandedState[$testExpKey] = $true
    Update-View -Force
    if (-not $script:ExpandedState[$testExpKey]) {
        throw 'UiTest failed: ExpandedState lost during Update-View -Force.'
    }
    $script:ExpandedState.Remove($testExpKey)

    # Verify scroll preservation when Follow is unchecked
    $origFollow = $script:FollowCheck.IsChecked
    $script:FollowCheck.IsChecked = $false
    $script:TranscriptScroll.UpdateLayout()
    if ($script:TranscriptScroll.ScrollableHeight -gt 20) {
        $targetOff = [Math]::Min(20.0, $script:TranscriptScroll.ScrollableHeight)
        $script:TranscriptScroll.ScrollToVerticalOffset($targetOff)
        Update-View -Force
        if ([Math]::Abs($script:TranscriptScroll.VerticalOffset - $targetOff) -gt 2.0) {
            throw "UiTest failed: scroll offset not preserved when Follow off (expected $targetOff, got $($script:TranscriptScroll.VerticalOffset))."
        }
    }
    $script:FollowCheck.IsChecked = $origFollow

    # Verify sidebar selection and cache switch when sibling fixture dirs exist
    $switchedCount = 0
    $origDir = $script:RunDirPath
    $otherRun = $script:DiscoveredRuns | Where-Object { (Normalize-WorkspacePath $_.RunDir) -ne (Normalize-WorkspacePath $origDir) -and $_.ConversationId -ne (Get-Prop $script:CurrentManifest 'conversationId') } | Select-Object -First 1
    if ($null -ne $otherRun) {
        Switch-RunDirectory -NewRunDir $otherRun.RunDir
        if ((Normalize-WorkspacePath $script:RunDirPath) -ne (Normalize-WorkspacePath $otherRun.RunDir)) {
            throw 'UiTest failed: Switch-RunDirectory did not update RunDirPath.'
        }
        if ($script:RunDirBox.Text -ne $script:RunDirPath) {
            throw 'UiTest failed: RunDirBox did not update after Switch-RunDirectory.'
        }
        if ($script:ManifestPath -ne (Join-Path $script:RunDirPath 'manifest.json') -or
            $script:PromptPath -ne (Join-Path $script:RunDirPath 'prompt.txt') -or
            $script:EventsPath -ne (Join-Path $script:RunDirPath 'events.ndjson') -or
            $script:StderrPath -ne (Join-Path $script:RunDirPath 'stderr.log')) {
            throw 'UiTest failed: run file paths did not update after Switch-RunDirectory.'
        }
        $switchedCount = 1
        Switch-RunDirectory -NewRunDir $origDir
        if ((Normalize-WorkspacePath $script:RunDirPath) -ne (Normalize-WorkspacePath $origDir)) {
            throw 'UiTest failed: failed to switch back to original run.'
        }
    }

    $script:UiTestSummary = "controls=$($namedControls.Count), runs=$($script:DiscoveredRuns.Count), switched=$switchedCount"
}

$script:DraftTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:DraftTimer.Interval=[TimeSpan]::FromMilliseconds(400)
$script:DraftTimer.Add_Tick({
    $script:DraftTimer.Stop()
    try { Save-CurrentDraft } catch { $script:ActivityText.Text="Draft save failed: $($_.Exception.Message)" }
})
$script:WorkbenchTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:WorkbenchTimer.Interval=[TimeSpan]::FromMilliseconds(350)
$script:WorkbenchTimer.Add_Tick({
    try { Receive-WorkbenchRequests } catch { $script:ActivityText.Text="Window routing failed: $($_.Exception.Message)" }
})

$script:PollTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:PollTimer.Interval = [TimeSpan]::FromMilliseconds(800)
$script:PollTimer.Add_Tick({
    try {
        Poll-PendingLaunch
        Update-View
        Refresh-SidebarRuns
    } catch {
        $script:RenderError = $_.Exception.Message
        $script:PollStatusText.Text = "Read error: $($script:RenderError)"
        if ($SmokeTest -or $UiTest) {
            $script:PollTimer.Stop()
            $script:Window.Close()
        }
    }
})

$script:SmokeTimer = $null
$needsSmokeClose = $SmokeTest -or $UiTest -or (-not [string]::IsNullOrWhiteSpace($PreviewPath))
if ($needsSmokeClose) {
    $script:SmokeTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:SmokeTimer.Interval = [TimeSpan]::FromMilliseconds(900)
    $script:SmokeTimer.Add_Tick({
        $script:SmokeTimer.Stop()
        $script:PollTimer.Stop()
        try {
            if ($UiTest) {
                Invoke-InternalUiTests
            }
            if (-not [string]::IsNullOrWhiteSpace($PreviewPath)) {
                Save-WindowPreviewPng -Path $PreviewPath
            }
        } catch {
            $script:RenderError = $_.Exception.Message
        }
        $script:Window.Close()
    })
}

$script:RefreshButton.Add_Click({
    try {
        Poll-PendingLaunch
        Update-View -Force
        Refresh-SidebarRuns -Force
    } catch {
        $script:RenderError = $_.Exception.Message
        $script:PollStatusText.Text = "Refresh error: $($script:RenderError)"
    }
})

$script:SidebarRefreshButton.Add_Click({
    try {
        Refresh-SidebarRuns -Force
    } catch {
        $script:RenderError = $_.Exception.Message
        $script:PollStatusText.Text = "Sidebar refresh error: $($script:RenderError)"
    }
})

$script:FollowCheck.Add_Checked({
    $script:TranscriptScroll.UpdateLayout()
    $script:TranscriptScroll.ScrollToEnd()
})

$script:ComposerInput.Add_TextChanged({
    Update-PlaceholderVisibility
    if (-not [string]::IsNullOrWhiteSpace($script:ComposerFeedbackOverride) -and $script:ComposerFeedbackOverride.StartsWith('Enter a prompt')) {
        $script:ComposerFeedbackOverride = $null
        Update-ComposerState
    }
})

$script:ComposerInput.Add_PreviewKeyDown({
    param($sender, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Return) {
        $mods = [System.Windows.Input.Keyboard]::Modifiers
        if (($mods -band [System.Windows.Input.ModifierKeys]::Control) -ne 0) {
            $e.Handled = $true
            Invoke-ComposerSend
        }
    }
})

$script:StopButton.Add_Click({
    try {
        $m = Read-ManifestSafe $script:ManifestPath
        if ($null -eq $m) { $m = $script:CurrentManifest }
        if ((Get-Prop $m 'status') -ne 'running' -or -not (Get-Prop $m 'supportsCancel')) { throw 'This run is no longer running or does not support Stop.' }
        if (-not (Test-ProcessAliveSafe (Get-Prop $m 'controllerPid'))) { throw 'The run controller is no longer active.' }
        $request = @{ runId=(Get-Prop $m 'runId'); controlToken=(Get-Prop $m 'controlToken') } | ConvertTo-Json
        $target = Join-Path $script:RunDirPath 'cancel-request.json'
        $temp = $target + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
        Write-Utf8NoBom -Path $temp -Text $request
        Move-Item -LiteralPath $temp -Destination $target -Force
        Update-ActivityStatus
    } catch { $script:ActivityText.Text = "Stop failed: $($_.Exception.Message)" }
})

$script:SendButton.Add_Click({
    Invoke-ComposerSend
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
        Load-CurrentDraft
        Refresh-SidebarRuns -Force
        Update-ComposerState
        Publish-WorkbenchState
        $script:WorkbenchTimer.Start()
        $script:Window.UpdateLayout()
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
    param($sender,$e)
    try { Save-CurrentDraft } catch {
        $e.Cancel=$true
        $script:ActivityText.Text="Draft could not be saved. Copy your text before closing: $($_.Exception.Message)"
        return
    }
    $script:DraftTimer.Stop()
    $script:WorkbenchTimer.Stop()
    $script:IsClosing = $true
    $script:PollTimer.Stop()
    if ($null -ne $script:SmokeTimer) { $script:SmokeTimer.Stop() }
    $script:PollStatusText.Text = 'Stopped'
    # Intentionally do NOT kill any running AGY or pending launch process when closing the viewer.
    if ($null -ne $script:PendingLaunch -and $null -ne $script:PendingLaunch.Process) {
        try { $script:PendingLaunch.Process.Dispose() } catch {}
    }
})

try { $null = $script:Window.ShowDialog() }
finally {
    if ($null -ne $script:InstanceMutex) { $script:InstanceMutex.ReleaseMutex(); $script:InstanceMutex.Dispose() }
}

if ($null -ne $script:RenderError) {
    try {
        [System.IO.File]::AppendAllText((Join-Path $script:InitialRunDirPath 'viewer.log'), "Viewer render error: $($script:RenderError)`r`n")
    } catch {}
    [Console]::Error.WriteLine("Viewer render error: $($script:RenderError)")
    exit 1
}

if ($SmokeTest -or $UiTest) {
    $extra = if ($script:UiTestSummary) { ", ui=($($script:UiTestSummary))" } else { '' }
    Write-Output "SmokeTest OK: status=$($script:EffectiveStatus), cards=$($script:RenderedCardCount)$extra"
}
