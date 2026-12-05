# TTW (TotalTokenWidget) - all-time LM Studio token total as a trophy-style borderless
# widget. Drag to move, drag the edges to resize, double-click to fill the screen it is on
# (e.g. the MSI MEG CoreLiquid E15 pump display in Extended Mode).
#
#   Start TTW.vbs          start the widget (no console window)
#   TTW.ps1 -ScanOnly      print the totals in a console and exit (changes nothing)
#   TTW.ps1 -InstallStartup / -RemoveStartup / -Stop
#
# Plain ASCII only (Windows PowerShell 5.1 reads BOM-less scripts as ANSI).

param(
    [switch]$ScanOnly,
    [switch]$InstallStartup,
    [switch]$RemoveStartup,
    [switch]$Stop
)

$ErrorActionPreference = 'Stop'
$script:TTWRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $script:TTWRoot 'TTW.Core.ps1')

$StartupLink = Join-Path ([Environment]::GetFolderPath('Startup')) 'TTW (TotalTokenWidget).lnk'

# ------------------------------------------------------------------ helper modes

if ($InstallStartup) {
    $sh = New-Object -ComObject WScript.Shell
    $s = $sh.CreateShortcut($StartupLink)
    $s.TargetPath = Join-Path $env:WINDIR 'System32\wscript.exe'
    $s.Arguments = '"' + (Join-Path $script:TTWRoot 'Start TTW.vbs') + '"'
    $s.WorkingDirectory = $script:TTWRoot
    $s.Description = 'TTW (TotalTokenWidget)'
    $s.Save()
    Write-Host 'TTW will now start automatically when you sign in to Windows.'
    exit 0
}

if ($RemoveStartup) {
    $removed = $false
    foreach ($l in @($StartupLink, (Join-Path ([Environment]::GetFolderPath('Startup')) 'TTW (TokenTotalWidget).lnk'))) {
        if (Test-Path -LiteralPath $l) { Remove-Item -LiteralPath $l -Force; $removed = $true }
    }
    if ($removed) { Write-Host 'TTW removed from startup.' } else { Write-Host 'TTW was not set to start with Windows.' }
    exit 0
}

if ($Stop) {
    $n = 0
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object {
        $_.ProcessId -ne $PID -and $_.CommandLine -like '*TTW.ps1*' -and $_.CommandLine -notlike '*-Stop*' -and $_.CommandLine -notlike '*-ScanOnly*'
    } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force; $n++ }
    Write-Host ('Stopped {0} TTW window(s).' -f $n)
    exit 0
}

if ($ScanOnly) {
    $script:TTWReadOnly = $true
    $cfg = Read-TTWConfig
    $state = Read-TTWState
    $res = $null
    for ($i = 0; $i -lt 500; $i++) {
        $res = Update-TTWAll -State $state -Cfg $cfg
        if (-not $res.Changed) { break }
    }
    $t = Get-TTWTotals -State $state -Cfg $cfg
    $tier = $script:TTWTiers[(Get-TTWTier $t.Total)]
    Write-Host ''
    Write-Host '  TTW (TotalTokenWidget) - LM Studio' -ForegroundColor Red
    Write-Host ('  Total tokens : {0,16:N0}   ({1} tier)' -f $t.Total, $tier.Name) -ForegroundColor White
    Write-Host ('  Today        : {0,16:N0}' -f $t.Today)
    Write-Host ('  Best day     : {0,16:N0}   ({1})' -f $t.BestDay, $t.BestDayDate)
    Write-Host ('  Requests     : {0,16:N0}' -f $t.Requests)
    Write-Host ''
    Write-Host ('  Logs: ' + (Get-TTWLmsFolder $cfg))
    foreach ($m in $res.Status) { Write-Host ('  ! ' + $m) -ForegroundColor Yellow }
    Write-Host ''
    exit 0
}


# ------------------------------------------------------------------ widget

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

$created = $false
$script:Mutex = New-Object System.Threading.Mutex($true, 'Local\TTW_TokenTotalWidget', [ref]$created)
if (-not $created) { exit 0 }   # already running

try {
    Add-Type -Namespace TTWNative -Name Dpi -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
    [void][TTWNative.Dpi]::SetProcessDPIAware()
} catch { }

function Get-TTWHex {
    param([string]$Value, [string]$Fallback)
    try { [void][System.Windows.Media.ColorConverter]::ConvertFromString($Value); return $Value } catch { return $Fallback }
}

function New-TTWColor {
    param([string]$Hex)
    return [System.Windows.Media.Color]([System.Windows.Media.ColorConverter]::ConvertFromString($Hex))
}

# '#RRGGBB' + alpha byte -> '#AARRGGBB'
function Get-TTWAlpha {
    param([string]$Hex, [int]$Alpha)
    $c = New-TTWColor $Hex
    return ('#{0:X2}{1:X2}{2:X2}{3:X2}' -f $Alpha, $c.R, $c.G, $c.B)
}

function New-TTWBrush {
    param([string]$Hex)
    return (New-Object System.Windows.Media.SolidColorBrush (New-TTWColor $Hex))
}

function New-TTWGradient {
    param([double]$X1, [double]$Y1, [double]$X2, [double]$Y2, [object[]]$Stops)
    $b = New-Object System.Windows.Media.LinearGradientBrush
    $b.StartPoint = New-Object System.Windows.Point($X1, $Y1)
    $b.EndPoint = New-Object System.Windows.Point($X2, $Y2)
    for ($i = 0; $i -lt $Stops.Count; $i += 2) {
        $b.GradientStops.Add((New-Object System.Windows.Media.GradientStop((New-TTWColor ([string]$Stops[$i])), [double]$Stops[$i + 1])))
    }
    return $b
}

# letter-spaced caps (WPF TextBlock has no letter-spacing): join characters with thin spaces
function Format-TTWSpaced {
    param([string]$Text, [int]$Gap = 1)
    $sp = ([string][char]0x2009) * $Gap
    return (($Text.ToCharArray() | ForEach-Object { [string]$_ }) -join $sp)
}

try {
    $script:Cfg = Read-TTWConfig
    $script:State = Read-TTWState

    $accent = Get-TTWHex ([string]$script:Cfg.accentColor) '#FF2A1A'
    $text   = Get-TTWHex ([string]$script:Cfg.textColor) '#FFFFFF'
    $dim    = Get-TTWHex ([string]$script:Cfg.dimColor) '#9A3F37'
    $ac     = New-TTWColor $accent
    $accentLight = '#{0:X2}{1:X2}{2:X2}' -f [Math]::Min(255, $ac.R + 90), [Math]::Min(255, $ac.G + 110), [Math]::Min(255, $ac.B + 90)
    $accentDark  = '#{0:X2}{1:X2}{2:X2}' -f [int]($ac.R * 0.45), [int]($ac.G * 0.45), [int]($ac.B * 0.45)

    $xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="TTW (TotalTokenWidget)" WindowStyle="None" ResizeMode="CanResize" AllowsTransparency="True"
        Background="Transparent" ShowInTaskbar="False" WindowStartupLocation="Manual"
        Width="600" Height="270" MinWidth="200" MinHeight="90"
        UseLayoutRounding="True" TextOptions.TextFormattingMode="Ideal" TextOptions.TextRenderingMode="Grayscale"
        FontFamily="Bahnschrift SemiBold, Segoe UI Semibold, Segoe UI">
  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="0" ResizeBorderThickness="10" GlassFrameThickness="0" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>
  <Border x:Name="Frame" Background="Transparent">
  <Viewbox x:Name="Fit" Stretch="Uniform">
    <Grid Width="1200" Height="540">

      <!-- the display case -->
      <Border CornerRadius="22" Background="#000000"/>
      <Border CornerRadius="22">
        <Border.Background>
          <RadialGradientBrush Center="0.5,-0.08" GradientOrigin="0.5,-0.08" RadiusX="0.72" RadiusY="0.98">
            <GradientStop Color="%SPOT0%" Offset="0"/>
            <GradientStop Color="%SPOT1%" Offset="0.45"/>
            <GradientStop Color="%SPOT2%" Offset="0.75"/>
            <GradientStop Color="#00000000" Offset="1"/>
          </RadialGradientBrush>
        </Border.Background>
      </Border>
      <Border CornerRadius="22">
        <Border.Background>
          <LinearGradientBrush StartPoint="0,0" EndPoint="1,0.55">
            <GradientStop Color="#10FFFFFF" Offset="0"/>
            <GradientStop Color="#00FFFFFF" Offset="0.3"/>
          </LinearGradientBrush>
        </Border.Background>
      </Border>
      <Border Margin="14" CornerRadius="14" BorderThickness="1.5" BorderBrush="%EDGE%"/>
      <Path x:Name="Brackets" StrokeThickness="3" Opacity="0.9" StrokeStartLineCap="Square" StrokeEndLineCap="Square"
            Data="M30,70 V30 H70 M1130,30 H1170 V70 M30,470 V510 H70 M1130,510 H1170 V470"/>

      <!-- contents (nudged a few pixels now and then to protect OLED screens) -->
      <Grid x:Name="Content">
        <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>

        <StackPanel x:Name="LivePanel" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,50,96,0">
          <Ellipse x:Name="Dot" Width="10" Height="10" Fill="%ACCENT%" Margin="0,0,8,0" VerticalAlignment="Center"/>
          <TextBlock x:Name="LiveText" Foreground="%DIM%" FontSize="15" VerticalAlignment="Center"/>
        </StackPanel>

        <TextBlock x:Name="Title" Foreground="%ACCENT%" FontSize="27" HorizontalAlignment="Center" VerticalAlignment="Top" Margin="0,42,0,0"/>
        <TextBlock x:Name="Subtitle" Foreground="%DIM%" FontSize="16" HorizontalAlignment="Center" VerticalAlignment="Top" Margin="0,80,0,0"/>

        <Viewbox Height="196" Margin="60,100,60,0" HorizontalAlignment="Center" VerticalAlignment="Top" Stretch="Uniform" StretchDirection="DownOnly">
          <Grid>
            <TextBlock x:Name="NumGlow" Text="0" FontSize="168" Typography.NumeralAlignment="Tabular" Foreground="%ACCENT%" Opacity="0.55"/>
            <TextBlock x:Name="NumMain" Text="0" FontSize="168" Typography.NumeralAlignment="Tabular">
              <TextBlock.Effect><DropShadowEffect Color="#000000" Direction="270" ShadowDepth="5" BlurRadius="6" Opacity="0.75"/></TextBlock.Effect>
            </TextBlock>
            <TextBlock x:Name="NumShine" Text="0" FontSize="168" Typography.NumeralAlignment="Tabular"/>
          </Grid>
        </Viewbox>

        <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Top" Margin="0,298,0,0">
          <Viewbox Width="30" Height="30" Margin="0,0,14,0" VerticalAlignment="Center">
            <Path x:Name="Trophy" Data="M7,2 H17 V4 H21 V7 A5,5 0 0 1 16.4,12 A5,5 0 0 1 13,15 V18 H16 V20 H8 V18 H11 V15 A5,5 0 0 1 7.6,12 A5,5 0 0 1 3,7 V4 H7 Z M7,6 H5 V7 A3,3 0 0 0 7,9.8 Z M17,6 V9.8 A3,3 0 0 0 19,7 V6 Z M6,21 H18 V22 H6 Z"/>
          </Viewbox>
          <TextBlock x:Name="TierText" FontSize="24" VerticalAlignment="Center"/>
        </StackPanel>

        <Grid Margin="250,342,250,0" Height="12" VerticalAlignment="Top">
          <Border CornerRadius="6" Background="%TRACK%" BorderBrush="%TRACKEDGE%" BorderThickness="1"/>
          <Border x:Name="Bar" CornerRadius="6" HorizontalAlignment="Left" Width="0">
            <Border.Effect><DropShadowEffect Color="%ACCENT%" BlurRadius="14" ShadowDepth="0" Opacity="0.9"/></Border.Effect>
          </Border>
        </Grid>
        <Grid Margin="250,362,250,0" VerticalAlignment="Top">
          <TextBlock x:Name="ProgLeft" Foreground="%DIM%" FontSize="16" HorizontalAlignment="Left"/>
          <TextBlock x:Name="ProgRight" Foreground="%DIM%" FontSize="16" HorizontalAlignment="Right"/>
        </Grid>

        <Grid Margin="90,410,90,0" VerticalAlignment="Top">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="*"/>
          </Grid.ColumnDefinitions>
          <StackPanel Grid.Column="0" HorizontalAlignment="Center">
            <TextBlock x:Name="L1" Foreground="%DIM%" FontSize="16" HorizontalAlignment="Center"/>
            <TextBlock x:Name="TodayText" Text="0" Foreground="%TEXT%" FontSize="42" HorizontalAlignment="Center" Typography.NumeralAlignment="Tabular"/>
          </StackPanel>
          <Rectangle Grid.Column="1" Width="1" Height="70" Fill="%TRACKEDGE%"/>
          <StackPanel Grid.Column="2" HorizontalAlignment="Center">
            <TextBlock x:Name="L2" Foreground="%DIM%" FontSize="16" HorizontalAlignment="Center"/>
            <TextBlock x:Name="BestText" Text="0" Foreground="%TEXT%" FontSize="42" HorizontalAlignment="Center" Typography.NumeralAlignment="Tabular"/>
          </StackPanel>
          <Rectangle Grid.Column="3" Width="1" Height="70" Fill="%TRACKEDGE%"/>
          <StackPanel Grid.Column="4" HorizontalAlignment="Center">
            <TextBlock x:Name="L3" Foreground="%DIM%" FontSize="16" HorizontalAlignment="Center"/>
            <TextBlock x:Name="ReqText" Text="0" Foreground="%TEXT%" FontSize="42" HorizontalAlignment="Center" Typography.NumeralAlignment="Tabular"/>
          </StackPanel>
        </Grid>

        <TextBlock x:Name="StatusText" Foreground="%DIM%" FontSize="15" HorizontalAlignment="Center" VerticalAlignment="Bottom" Margin="0,0,0,24"/>
      </Grid>
    </Grid>
  </Viewbox>
  </Border>
</Window>
'@
    $map = @{
        '%ACCENT%' = $accent; '%DIM%' = $dim; '%TEXT%' = $text
        '%SPOT0%' = (Get-TTWAlpha $accent 0x4A); '%SPOT1%' = (Get-TTWAlpha $accent 0x1C); '%SPOT2%' = (Get-TTWAlpha $accent 0x08)
        '%EDGE%' = (Get-TTWAlpha $accent 0x55); '%TRACK%' = (Get-TTWAlpha $accent 0x1A); '%TRACKEDGE%' = (Get-TTWAlpha $accent 0x3A)
    }
    foreach ($k in $map.Keys) { $xaml = $xaml.Replace($k, $map[$k]) }

    $script:Win = [System.Windows.Markup.XamlReader]::Parse($xaml)
    foreach ($n in 'Frame', 'Fit', 'Content', 'Brackets', 'LivePanel', 'Dot', 'LiveText', 'Title', 'Subtitle', 'NumGlow', 'NumMain', 'NumShine',
                   'Trophy', 'TierText', 'Bar', 'ProgLeft', 'ProgRight', 'L1', 'L2', 'L3', 'TodayText', 'BestText', 'ReqText', 'StatusText') {
        Set-Variable -Scope Script -Name ('U' + $n) -Value $script:Win.FindName($n)
    }

    $script:UTitle.Text    = Format-TTWSpaced 'LM STUDIO' 3
    $script:USubtitle.Text = Format-TTWSpaced ('TOKENS GENERATED  ' + [char]0x00B7 + '  ALL TIME') 2
    $script:ULiveText.Text = Format-TTWSpaced 'LIVE' 2
    $script:UL1.Text       = Format-TTWSpaced 'TODAY' 2
    $script:UL2.Text       = Format-TTWSpaced 'BEST DAY' 2
    $script:UL3.Text       = Format-TTWSpaced 'REQUESTS' 2
    if (-not $script:Cfg.showLive) { $script:ULivePanel.Visibility = [System.Windows.Visibility]::Collapsed }

    $script:GlowBlur = New-Object System.Windows.Media.Effects.BlurEffect
    $script:GlowBlur.Radius = 34
    $script:UNumGlow.Effect = $script:GlowBlur

    $script:UBar.Background = New-TTWGradient 0 0 1 0 @($accentDark, 0, $accent, 0.7, $accentLight, 1)

    $rot = 0
    try { $rot = [int]$script:Cfg.rotation } catch { }
    if ($rot -ne 0) { $script:UFit.LayoutTransform = New-Object System.Windows.Media.RotateTransform($rot) }

    # breathing LIVE dot
    $breath = New-Object System.Windows.Media.Animation.DoubleAnimation(1.0, 0.2, (New-Object System.Windows.Duration([TimeSpan]::FromSeconds(1.6))))
    $breath.AutoReverse = $true
    $breath.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
    $script:UDot.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $breath)

    # light sweep across the number every 9 seconds
    $shine = New-TTWGradient 0 0 1 0.35 @('#00FFFFFF', 0, '#00FFFFFF', 0.40, '#C8FFFFFF', 0.5, '#00FFFFFF', 0.60, '#00FFFFFF', 1)
    $script:ShineMove = New-Object System.Windows.Media.TranslateTransform(-1.2, 0)
    $shine.RelativeTransform = $script:ShineMove
    $script:UNumShine.Foreground = $shine
    if ($script:Cfg.shine) {
        $sweep = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
        $sweep.Duration = New-Object System.Windows.Duration([TimeSpan]::FromSeconds(9))
        $sweep.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        [void]$sweep.KeyFrames.Add((New-Object System.Windows.Media.Animation.DiscreteDoubleKeyFrame(-1.2, [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::Zero))))
        $ease = New-Object System.Windows.Media.Animation.EasingDoubleKeyFrame(1.2, [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromSeconds(1.9)))
        $ease.EasingFunction = New-Object System.Windows.Media.Animation.SineEase
        [void]$sweep.KeyFrames.Add($ease)
        $script:ShineMove.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $sweep)
    } else {
        $script:UNumShine.Visibility = [System.Windows.Visibility]::Collapsed
    }

    # ---------------------------------------------------------------- tiers

    $script:TierIndex = -1
    function Set-TTWTier {
        param([int]$Index)
        if ($Index -eq $script:TierIndex) { return }
        $levelUp = ($script:TierIndex -ge 0 -and $Index -gt $script:TierIndex -and $script:Ticks -gt 1)
        $script:TierIndex = $Index
        $t = $script:TTWTiers[$Index]
        $script:UNumMain.Foreground = New-TTWGradient 0 0 0 1 @($t.Hi, 0, $t.Mid, 0.40, $t.Low, 0.53, $t.Hi, 1)
        $script:UTrophy.Fill        = New-TTWGradient 0 0 0 1 @($t.Hi, 0, $t.Mid, 0.45, $t.Low, 1)
        $script:UBrackets.Stroke    = New-TTWBrush $t.Mid
        $script:UTierText.Foreground = New-TTWBrush $t.Hi
        $script:UTierText.Text      = Format-TTWSpaced ($t.Name + ' TIER') 2
        if ($levelUp) { $script:Flash = 2.0 }
    }

    # ---------------------------------------------------------------- size, position, fill mode

    $g = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
    $script:Scale = $g.DpiX / 96.0
    $g.Dispose()
    $script:Applying = $false

    function Test-TTWOnScreen {
        param([double]$Left, [double]$Top, [double]$Width, [double]$Height)
        $cx = ($Left + $Width / 2.0) * $script:Scale
        $cy = ($Top + 20) * $script:Scale
        foreach ($s in [System.Windows.Forms.Screen]::AllScreens) {
            $b = $s.Bounds
            if ($cx -ge $b.Left -and $cx -lt $b.Right -and $cy -ge $b.Top -and $cy -lt $b.Bottom) { return $true }
        }
        return $false
    }

    function Set-TTWDefaultBounds {
        $wa = [System.Windows.SystemParameters]::WorkArea
        $script:Win.Width = 600; $script:Win.Height = 270
        $script:Win.Left = $wa.Right - 620; $script:Win.Top = $wa.Bottom - 290
    }

    function Save-TTWBounds {
        if ($script:Applying -or $script:State.ui.fill) { return }
        $w = $script:Win
        if ([double]::IsNaN($w.Left) -or [double]::IsNaN($w.Top) -or $w.ActualWidth -le 0) { return }
        $script:State.ui.left = [Math]::Round($w.Left, 1)
        $script:State.ui.top = [Math]::Round($w.Top, 1)
        $script:State.ui.width = [Math]::Round($w.ActualWidth, 1)
        $script:State.ui.height = [Math]::Round($w.ActualHeight, 1)
        $script:Dirty = $true
    }

    function Restore-TTWBounds {
        $u = $script:State.ui
        if ($u.width -and $u.height -and (Test-TTWOnScreen ([double]$u.left) ([double]$u.top) ([double]$u.width) ([double]$u.height))) {
            $script:Win.Width = [double]$u.width; $script:Win.Height = [double]$u.height
            $script:Win.Left = [double]$u.left; $script:Win.Top = [double]$u.top
        } else { Set-TTWDefaultBounds }
    }

    function Set-TTWFill {
        param([bool]$On)
        $w = $script:Win
        $script:Applying = $true
        try {
            if ($On) {
                $pt = New-Object System.Drawing.Point([int](($w.Left + $w.ActualWidth / 2.0) * $script:Scale), [int](($w.Top + $w.ActualHeight / 2.0) * $script:Scale))
                $b = [System.Windows.Forms.Screen]::FromPoint($pt).Bounds
                $script:State.ui.fill = $true
                $w.Left = $b.X / $script:Scale; $w.Top = $b.Y / $script:Scale
                $w.Width = $b.Width / $script:Scale; $w.Height = $b.Height / $script:Scale
                $script:UFrame.Background = [System.Windows.Media.Brushes]::Black
            } else {
                $script:State.ui.fill = $false
                Restore-TTWBounds
                $script:UFrame.Background = [System.Windows.Media.Brushes]::Transparent
            }
            $script:MiFill.IsChecked = $On
            $script:Dirty = $true
        } finally { $script:Applying = $false }
    }

    $script:Applying = $true
    Restore-TTWBounds
    if ($script:State.ui.ContainsKey('topmost')) { $script:Win.Topmost = [bool]$script:State.ui.topmost } else { $script:Win.Topmost = [bool]$script:Cfg.topmost }
    $script:Applying = $false

    # ---------------------------------------------------------------- numbers

    $script:Keys   = @('total', 'today', 'best', 'reqs')
    $script:Shown  = @{ total = 0.0; today = 0.0; best = 0.0; reqs = 0.0 }
    $script:Target = @{ total = 0.0; today = 0.0; best = 0.0; reqs = 0.0 }
    $script:Flash = 0.0
    $script:Dirty = $false
    $script:LastSave = Get-Date
    $script:Ticks = 0

    function Show-TTWNumbers {
        $tot = [int64][Math]::Round($script:Shown.total)
        $s = '{0:N0}' -f $tot
        $script:UNumGlow.Text = $s; $script:UNumMain.Text = $s; $script:UNumShine.Text = $s
        $script:UTodayText.Text = '+{0:N0}' -f [Math]::Round($script:Shown.today)
        $script:UBestText.Text  = '{0:N0}' -f [Math]::Round($script:Shown.best)
        $script:UReqText.Text   = '{0:N0}' -f [Math]::Round($script:Shown.reqs)

        $ti = Get-TTWTier $tot
        Set-TTWTier $ti
        $cur = $script:TTWTiers[$ti]
        if ($ti -lt $script:TTWTiers.Count - 1) {
            $next = $script:TTWTiers[$ti + 1]
            $span = [double]($next.Min - $cur.Min)
            $pct = [Math]::Max(0.0, [Math]::Min(1.0, ($tot - $cur.Min) / $span))
            $script:UBar.Width = 700 * $pct
            $script:UProgLeft.Text = Format-TTWSpaced ('{0}% TO {1}' -f [Math]::Floor($pct * 100), $next.Name)
            $script:UProgRight.Text = Format-TTWSpaced ('{0:N0} TO GO' -f ($next.Min - $tot))
        } else {
            $script:UBar.Width = 700
            $script:UProgLeft.Text = Format-TTWSpaced 'MAX TIER'
            $script:UProgRight.Text = ''
        }
    }

    $script:AnimTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:AnimTimer.Interval = [TimeSpan]::FromMilliseconds(33)
    $script:AnimTimer.Add_Tick({
        try {
            $done = $true
            foreach ($k in $script:Keys) {
                $s = [double]$script:Shown[$k]; $t = [double]$script:Target[$k]
                $d = $t - $s
                if ([Math]::Abs($d) -lt 1) { $s = $t } else { $s = $s + $d * 0.11; $done = $false }
                $script:Shown[$k] = $s
            }
            Show-TTWNumbers
            $script:Flash = $script:Flash * 0.95
            $f = [Math]::Min(1.0, $script:Flash)
            $script:UNumGlow.Opacity = 0.55 + 0.4 * $f
            $script:GlowBlur.Radius = 34 + 22 * $f
            if ($done -and $script:Flash -lt 0.02) {
                $script:UNumGlow.Opacity = 0.55; $script:GlowBlur.Radius = 34
                $script:AnimTimer.Stop()
            }
        } catch { $script:AnimTimer.Stop(); Write-TTWLog ('anim: ' + $_.Exception.Message) }
    })

    function Update-TTWView {
        param([hashtable]$Res)
        $t = Get-TTWTotals -State $script:State -Cfg $script:Cfg
        if ([double]$t.Total -gt [double]$script:Target.total -and $script:Ticks -gt 1) { $script:Flash = [Math]::Max($script:Flash, 1.0) }
        $script:Target.total = [double]$t.Total
        $script:Target.today = [double]$t.Today
        $script:Target.best  = [double]$t.BestDay
        $script:Target.reqs  = [double]$t.Requests
        $script:UStatusText.Text = ($Res.Status -join '   |   ')
        if (-not $script:AnimTimer.IsEnabled) { $script:AnimTimer.Start() }
    }

    function Invoke-TTWRefresh {
        try {
            $script:Ticks++
            $res = Update-TTWAll -State $script:State -Cfg $script:Cfg
            if ($res.Changed) { $script:Dirty = $true }
            Update-TTWView $res
            if ($script:Dirty -and ((Get-Date) - $script:LastSave).TotalSeconds -ge 10) {
                Save-TTWState $script:State
                $script:Dirty = $false
                $script:LastSave = Get-Date
            }
        } catch {
            Write-TTWLog ('refresh: ' + $_.Exception.Message)
            $script:UStatusText.Text = 'error - see ttw.log'
        }
    }

    $refreshSec = 5
    try { $refreshSec = [Math]::Max(1, [double]$script:Cfg.refreshSeconds) } catch { }
    $script:RefreshTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:RefreshTimer.Interval = [TimeSpan]::FromSeconds($refreshSec)
    $script:RefreshTimer.Add_Tick({ Invoke-TTWRefresh })

    # OLED care: nudge the contents by a few pixels every 3 minutes
    $script:Rand = New-Object System.Random
    $script:ShiftTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:ShiftTimer.Interval = [TimeSpan]::FromMinutes(3)
    $script:ShiftTimer.Add_Tick({
        try {
            $tt = $script:UContent.RenderTransform
            $tt.X = $script:Rand.Next(-8, 9)
            $tt.Y = $script:Rand.Next(-6, 7)
        } catch { }
    })

    # ---------------------------------------------------------------- menu + window events

    $cm = New-Object System.Windows.Controls.ContextMenu

    $mi = New-Object System.Windows.Controls.MenuItem
    $mi.Header = 'Refresh now'
    $mi.Add_Click({ Invoke-TTWRefresh })
    [void]$cm.Items.Add($mi)

    $script:MiFill = New-Object System.Windows.Controls.MenuItem
    $script:MiFill.Header = 'Fill this screen  (double-click)'
    $script:MiFill.IsCheckable = $true
    $script:MiFill.Add_Click({ Set-TTWFill ([bool]$script:MiFill.IsChecked) })
    [void]$cm.Items.Add($script:MiFill)

    $script:MiTop = New-Object System.Windows.Controls.MenuItem
    $script:MiTop.Header = 'Always on top'
    $script:MiTop.IsCheckable = $true
    $script:MiTop.IsChecked = $script:Win.Topmost
    $script:MiTop.Add_Click({
        $script:Win.Topmost = [bool]$script:MiTop.IsChecked
        $script:State.ui.topmost = [bool]$script:MiTop.IsChecked
        $script:Dirty = $true
    })
    [void]$cm.Items.Add($script:MiTop)

    $mi = New-Object System.Windows.Controls.MenuItem
    $mi.Header = 'Reset size and position'
    $mi.Add_Click({
        $script:State.ui.width = $null
        if ($script:State.ui.fill) { Set-TTWFill $false } else { Set-TTWDefaultBounds; Save-TTWBounds }
    })
    [void]$cm.Items.Add($mi)

    $mi = New-Object System.Windows.Controls.MenuItem
    $mi.Header = 'Open TTW folder'
    $mi.Add_Click({ Start-Process explorer.exe -ArgumentList ('"' + $script:TTWRoot + '"') })
    [void]$cm.Items.Add($mi)

    [void]$cm.Items.Add((New-Object System.Windows.Controls.Separator))

    $mi = New-Object System.Windows.Controls.MenuItem
    $mi.Header = 'Exit TTW'
    $mi.Add_Click({ $script:Win.Close() })
    [void]$cm.Items.Add($mi)

    $script:Win.ContextMenu = $cm

    # drag anywhere to move; double-click to fill / un-fill the screen it is on
    $script:Win.Add_MouseLeftButtonDown({
        param($s, $e)
        if ($e.ClickCount -ge 2) { Set-TTWFill (-not [bool]$script:State.ui.fill); return }
        if (-not $script:State.ui.fill) { try { $script:Win.DragMove() } catch { } }
    })
    $script:Win.Add_LocationChanged({ Save-TTWBounds })
    $script:Win.Add_SizeChanged({ Save-TTWBounds })

    $script:Win.Add_Closing({
        try { $script:RefreshTimer.Stop(); $script:ShiftTimer.Stop(); $script:AnimTimer.Stop() } catch { }
        try { Save-TTWState $script:State } catch { Write-TTWLog ('save on exit: ' + $_.Exception.Message) }
    })

    $script:Win.Add_ContentRendered({
        if ($script:State.ui.fill) { Set-TTWFill $true }
        Invoke-TTWRefresh
        $script:RefreshTimer.Start()
        if ($script:Cfg.pixelShift) { $script:ShiftTimer.Start() }
    })

    Show-TTWNumbers
    Write-TTWLog 'started'
    [void]$script:Win.ShowDialog()
    Write-TTWLog 'stopped'
}
catch {
    Write-TTWLog ('FATAL: ' + $_.Exception.ToString())
    try { [void][System.Windows.MessageBox]::Show('TTW could not start:' + [Environment]::NewLine + $_.Exception.Message, 'TTW (TotalTokenWidget)') } catch { }
}
finally {
    try { $script:Mutex.ReleaseMutex() } catch { }
}
