# Windows Bloat Killer
# Pure PowerShell. Works as a local file and when piped: irm <url> | iex
# Windows PowerShell 5.1 and PowerShell 7+.
# ASCII only: Windows PowerShell 5.1 misreads UTF-8 without a BOM.

$wbkPrevEap = $ErrorActionPreference
$ErrorActionPreference = 'Stop'

function Write-WbkHost {
    param([string]$Message)
    try { Write-Host $Message } catch { }
}

function Test-WbkWindows {
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        return [bool]$IsWindows
    }
    return ($env:OS -eq 'Windows_NT')
}

function Test-WbkAdmin {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Get-WbkScriptPath {
    # Empty when the script is piped (irm | iex). The GUI does not depend on it.
    # $MyInvocation inside this function is the function call, so use script-scope paths.
    try {
        if ($PSCommandPath) { return [string]$PSCommandPath }
    } catch { }
    try {
        if ($MyInvocation -and $MyInvocation.ScriptName) {
            return [string]$MyInvocation.ScriptName
        }
    } catch { }
    return $null
}

function ConvertTo-WbkProcessArgument {
    param([string]$Value)
    if ($null -eq $Value) { return '""' }
    if ($Value -notmatch '[\s"]') { return $Value }
    return ('"' + ($Value -replace '"', '""') + '"')
}

function Get-WbkHostExe {
    try {
        $path = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        if ($path) { return $path }
    } catch { }
    if ($PSVersionTable.PSVersion.Major -ge 6) { return 'pwsh.exe' }
    return 'powershell.exe'
}

if (-not (Test-WbkWindows)) {
    Write-WbkHost 'Windows Bloat Killer only runs on Windows.'
    $ErrorActionPreference = $wbkPrevEap
    return
}

$wbkApartment = [System.Threading.Thread]::CurrentThread.GetApartmentState()
if ($wbkApartment -ne [System.Threading.ApartmentState]::STA) {
    $wbkPath = Get-WbkScriptPath
    if ($wbkPath -and (Test-Path -LiteralPath $wbkPath)) {
        Write-WbkHost 'This session is not STA. Relaunching Windows Bloat Killer in STA mode...'
        $wbkExe = Get-WbkHostExe
        $wbkArgs = '-NoProfile -STA -ExecutionPolicy Bypass -File ' + (ConvertTo-WbkProcessArgument $wbkPath)
        try {
            Start-Process -FilePath $wbkExe -ArgumentList $wbkArgs | Out-Null
        } catch {
            Write-WbkHost ('Could not relaunch in STA mode: ' + $_.Exception.Message)
            Write-WbkHost 'Start Windows PowerShell normally (it uses STA) and run the script again.'
        }
        $ErrorActionPreference = $wbkPrevEap
        return
    }
    Write-WbkHost 'Windows Bloat Killer needs an STA thread for its window.'
    Write-WbkHost 'This PowerShell session is MTA, and the script was not started from a file, so it cannot relaunch itself.'
    Write-WbkHost 'Open Windows PowerShell (powershell.exe), which uses STA by default, and run the command again.'
    $ErrorActionPreference = $wbkPrevEap
    return
}

try {
    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase
    Add-Type -AssemblyName System.Xaml
} catch {
    Write-WbkHost ('Could not load the Windows desktop UI libraries: ' + $_.Exception.Message)
    $ErrorActionPreference = $wbkPrevEap
    return
}

$script:AppItemTypeName = 'BloatKiller.AppItem'
$wbkAppItemSource = @'
using System;
using System.ComponentModel;

namespace BloatKiller {
    public class AppItem : INotifyPropertyChanged {
        private bool isSelected;
        private bool canSelect;

        public event PropertyChangedEventHandler PropertyChanged;

        public int SchemaVersion { get { return 2; } }

        public bool CanSelect {
            get { return canSelect; }
            set {
                if (canSelect != value) {
                    canSelect = value;
                    if (!canSelect && isSelected) {
                        isSelected = false;
                        Notify("IsSelected");
                    }
                    Notify("CanSelect");
                }
            }
        }

        public bool IsSelected {
            get { return isSelected; }
            set {
                if (!canSelect) {
                    value = false;
                }
                if (isSelected != value) {
                    isSelected = value;
                    Notify("IsSelected");
                }
            }
        }

        public string FriendlyName { get; set; }
        public string Category { get; set; }
        public string Status { get; set; }
        public string PackageName { get; set; }
        public string Version { get; set; }
        public string ProvisionedLabel { get; set; }
        public bool IsProvisioned { get; set; }
        public bool IsRemoved { get; set; }
        public string[] PackageFullNames { get; set; }
        public string[] ProvisionedPackageNames { get; set; }

        public AppItem() {
            canSelect = true;
            FriendlyName = "";
            Category = "";
            Status = "Installed";
            PackageName = "";
            Version = "";
            ProvisionedLabel = "";
            PackageFullNames = new string[0];
            ProvisionedPackageNames = new string[0];
        }

        private void Notify(string propertyName) {
            PropertyChangedEventHandler handler = PropertyChanged;
            if (handler != null) {
                handler(this, new PropertyChangedEventArgs(propertyName));
            }
        }
    }
}
'@

$wbkExistingAppItem = 'BloatKiller.AppItem' -as [type]
$wbkNeedAppItem = $true
if ($wbkExistingAppItem) {
    try {
        if ($wbkExistingAppItem.GetProperty('SchemaVersion')) {
            $wbkNeedAppItem = $false
        }
    } catch { }
}
if ($wbkNeedAppItem -and $wbkExistingAppItem) {
    # Same-session irm | iex after an older build still has the previous type loaded.
    $script:AppItemTypeName = 'BloatKiller.AppItem2'
    $wbkAppItemSource = $wbkAppItemSource.Replace('public class AppItem', 'public class AppItem2').Replace('public AppItem()', 'public AppItem2()')
    $wbkNeedAppItem = -not [bool]('BloatKiller.AppItem2' -as [type])
}
if ($wbkNeedAppItem) {
  try {
    Add-Type -Language CSharp -TypeDefinition $wbkAppItemSource
  } catch {
    Write-WbkHost ('Could not compile the app list item type: ' + $_.Exception.Message)
    $ErrorActionPreference = $wbkPrevEap
    return
  }
}

$script:IsAdmin = Test-WbkAdmin
$script:AllApps = New-Object System.Collections.Generic.List[object]
$script:VisibleApps = New-Object System.Collections.Generic.List[object]
$script:CategoryFilter = 'All'
$script:ViewMode = 'Installed'
$script:SearchText = ''
$script:LastScanPresent = 0
$script:LastScanRemoved = 0
$script:LastScanHid = 0
$script:Busy = $false
$script:AbortWork = $false
$script:ProtectedSkipped = 0
$script:Ui = @{}
$script:Window = $null

$script:ProtectedPatterns = @(
    'Microsoft.WindowsStore',
    'Microsoft.StorePurchaseApp',
    'Microsoft.DesktopAppInstaller',
    'Microsoft.VCLibs*',
    'Microsoft.UI.Xaml*',
    'Microsoft.NET.Native*',
    'Microsoft.Services.Store*',
    'Microsoft.WindowsAppRuntime*',
    'Microsoft.SecHealthUI',
    'Microsoft.Windows.SecHealthUI',
    'Microsoft.Windows.ShellExperienceHost',
    'Microsoft.Windows.StartMenuExperienceHost',
    'Microsoft.AAD.BrokerPlugin',
    'Microsoft.AccountsControl',
    'Microsoft.LockApp',
    'Microsoft.Windows.Search',
    'Microsoft.Windows.CloudExperienceHost',
    'Microsoft.Edge.WebView2*',
    'Microsoft.WebMediaExtensions',
    'Microsoft.HEIFImageExtension',
    'Microsoft.VP9VideoExtensions',
    'Microsoft.WebpImageExtension',
    'Microsoft.AV1VideoExtension',
    'Microsoft.RawImageExtension',
    'Microsoft.HEVCVideoExtension',
    'Microsoft.MPEG2VideoExtension',
    'Microsoft.AVCEncoderVideoExtension',
    'Windows.CBSPreview',
    'windows.immersivecontrolpanel',
    'MicrosoftWindows.Client.*',
    'Microsoft.Win32WebViewHost',
    'Microsoft.CredDialogHost',
    'Microsoft.BioEnrollment',
    'Microsoft.ECApp',
    'Microsoft.Windows.Apprep.ChxApp',
    'Microsoft.Windows.AssignedAccessLockApp',
    'Microsoft.Windows.CapturePicker',
    'Microsoft.Windows.ContentDeliveryManager',
    'Microsoft.Windows.NarratorQuickStart',
    'Microsoft.Windows.OOBENetworkCaptivePortal',
    'Microsoft.Windows.OOBENetworkConnectionFlow',
    'Microsoft.Windows.ParentalControls',
    'Microsoft.Windows.PeopleExperienceHost',
    'Microsoft.Windows.PinningConfirmationDialog',
    'Microsoft.Windows.XGpuEjectDialog',
    'Microsoft.XboxGameCallableUI',
    'Microsoft.XboxIdentityProvider',
    'Microsoft.GamingServices',
    'Microsoft.Windows.CallingShellApp',
    'Microsoft.Windows.PrintQueueActionCenter',
    'Windows.PrintDialog',
    'NcsiUwpApp',
    'Microsoft.AsyncTextService',
    'Microsoft.ApplicationCompatibilityEnhancements',
    'Microsoft.Winget.Source',
    'Microsoft.MicrosoftEdge',
    'Microsoft.MicrosoftEdge.Stable',
    'Microsoft.Edge',
    'Microsoft.MicrosoftEdgeDevToolsClient',
    'Microsoft.WinJS*',
    'Microsoft.DirectX*',
    'MicrosoftWindows.UndockedDevKit',
    'Microsoft.Windows.SecureAssessmentBrowser',
    'Microsoft.LanguageExperiencePack*',
    'Microsoft.Windows.OOBE*'
)

# Recommended Bloat. The Xbox app and Game Bar are intentionally not in this list.
$script:RecommendedCatalog = @{
    'Clipchamp.Clipchamp' = 'Clipchamp'
    'Microsoft.BingNews' = 'Microsoft News'
    'Microsoft.BingWeather' = 'Microsoft Weather'
    'Microsoft.BingSearch' = 'Bing Search'
    'Microsoft.BingFinance' = 'Microsoft Finance'
    'Microsoft.BingSports' = 'Microsoft Sports'
    'Microsoft.MicrosoftSolitaireCollection' = 'Microsoft Solitaire Collection'
    'Microsoft.549981C3F5F10' = 'Cortana'
    'Microsoft.WindowsFeedbackHub' = 'Feedback Hub'
    'Microsoft.GetHelp' = 'Get Help'
    'Microsoft.Getstarted' = 'Tips'
    'Microsoft.WindowsMaps' = 'Microsoft Maps'
    'Microsoft.People' = 'Microsoft People'
    'Microsoft.YourPhone' = 'Phone Link'
    'Microsoft.PowerAutomateDesktop' = 'Power Automate'
    'MicrosoftCorporationII.QuickAssist' = 'Quick Assist'
    'MSTeams' = 'Microsoft Teams'
    'MicrosoftTeams' = 'Microsoft Teams'
    'Microsoft.Todos' = 'Microsoft To Do'
    'MicrosoftCorporationII.MicrosoftFamily' = 'Microsoft Family'
    'Microsoft.MicrosoftOfficeHub' = 'Microsoft 365'
    'microsoft.windowscommunicationsapps' = 'Mail and Calendar'
    'Microsoft.OutlookForWindows' = 'Outlook for Windows'
    'Microsoft.ZuneMusic' = 'Groove Music'
    'Microsoft.ZuneVideo' = 'Movies and TV'
    'Microsoft.MixedReality.Portal' = 'Mixed Reality Portal'
    'Microsoft.Microsoft3DViewer' = '3D Viewer'
    'Microsoft.MSPaint' = 'Paint 3D'
    'Microsoft.MicrosoftStickyNotes' = 'Sticky Notes'
    'Microsoft.Windows.DevHome' = 'Dev Home'
    'Microsoft.Copilot' = 'Copilot'
    'Microsoft.MicrosoftJournal' = 'Journal'
    'Microsoft.XboxSpeechToTextOverlay' = 'Xbox Speech to Text Overlay'
    'Microsoft.XboxGameOverlay' = 'Xbox Game Overlay'
    'Microsoft.Xbox.TCUI' = 'Xbox TCUI'
    'Microsoft.SkypeApp' = 'Skype'
    'Microsoft.Messaging' = 'Messaging'
    'Microsoft.OneConnect' = 'Mobile Plans'
    'Microsoft.Wallet' = 'Microsoft Wallet'
    'Microsoft.3DBuilder' = '3D Builder'
    'Microsoft.Print3D' = 'Print 3D'
    'Microsoft.MicrosoftPowerBIForWindows' = 'Power BI'
    'Microsoft.NetworkSpeedTest' = 'Network Speed Test'
    'Microsoft.Office.Sway' = 'Sway'
}

$script:MicrosoftCatalog = @{
    'Microsoft.WindowsCalculator' = 'Calculator'
    'Microsoft.Windows.Photos' = 'Photos'
    'Microsoft.Paint' = 'Paint'
    'Microsoft.WindowsNotepad' = 'Notepad'
    'Microsoft.ScreenSketch' = 'Snipping Tool'
    'Microsoft.WindowsCamera' = 'Camera'
    'Microsoft.WindowsAlarms' = 'Clock'
    'Microsoft.WindowsSoundRecorder' = 'Sound Recorder'
    'Microsoft.WindowsTerminal' = 'Windows Terminal'
    'Microsoft.GamingApp' = 'Xbox'
    'Microsoft.XboxApp' = 'Xbox Console Companion'
    'Microsoft.XboxGamingOverlay' = 'Xbox Game Bar'
    'Microsoft.Office.OneNote' = 'OneNote'
    'Microsoft.Whiteboard' = 'Whiteboard'
}

function Get-WbkProp {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    try {
        $prop = $Object.PSObject.Properties[$Name]
        if ($null -eq $prop) { return $null }
        return $prop.Value
    } catch {
        return $null
    }
}

function Get-WbkCurrentUserSid {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        if ($identity -and $identity.User) { return [string]$identity.User.Value }
    } catch { }
    return ''
}

function ConvertTo-WbkSignatureKind {
    param($Value)
    if ($null -eq $Value) { return '' }
    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text)) { return '' }
    switch -Regex ($text) {
        '^(0|None)$' { return 'None' }
        '^(1|Developer)$' { return 'Developer' }
        '^(2|Enterprise)$' { return 'Enterprise' }
        '^(3|Store)$' { return 'Store' }
        '^(4|System)$' { return 'System' }
        default { return $text }
    }
}

function ConvertTo-WbkInstallState {
    param($Value)
    if ($null -eq $Value) { return '' }
    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text)) { return '' }
    switch -Regex ($text) {
        '^(0|NotInstalled)$' { return 'NotInstalled' }
        '^(1|Staged)$' { return 'Staged' }
        '^(2|Installed)$' { return 'Installed' }
        '^(6|Paused)$' { return 'Paused' }
        default { return $text }
    }
}

function Test-WbkRegisteredState {
    param([string]$State)
    return (($State -eq 'Installed') -or ($State -eq 'Paused'))
}

function Test-WbkInteractiveUserSid {
    param([string]$Sid)
    if ([string]::IsNullOrWhiteSpace($Sid)) { return $false }
    if ($Sid -eq 'S-1-5-18') { return $false }
    if ($Sid -eq 'S-1-5-19') { return $false }
    if ($Sid -eq 'S-1-5-20') { return $false }
    if ($Sid -like 'S-1-5-80-*') { return $false }
    if ($Sid -like 'S-1-5-21-*') { return $true }
    if ($Sid -like 'S-1-12-1-*') { return $true }
    return $true
}

function Get-WbkUserSidText {
    param($UserInfo)
    if ($null -eq $UserInfo) { return '' }
    $sidObj = Get-WbkProp $UserInfo 'UserSecurityId'
    if ($null -eq $sidObj) {
        $text = [string]$UserInfo
        if ($text -match '(S-1-[0-9-]+)') { return [string]$Matches[1] }
        return ''
    }
    try {
        $value = Get-WbkProp $sidObj 'Value'
        if ($value) { return [string]$value }
    } catch { }
    $sidText = [string]$sidObj
    if ($sidText -match '(S-1-[0-9-]+)') { return [string]$Matches[1] }
    return $sidText
}

function Get-WbkPackageUserEntries {
    param($Package)
    $entries = New-Object System.Collections.Generic.List[object]
    $raw = Get-WbkProp $Package 'PackageUserInformation'
    if ($null -eq $raw) { return ,@($entries.ToArray()) }

    $items = @()
    if ($raw -is [string]) {
        $items = @($raw)
    } else {
        try {
            $items = @($raw)
        } catch {
            $items = @($raw)
        }
    }

    foreach ($item in $items) {
        if ($null -eq $item) { continue }
        if ($item -is [string]) {
            $matched = [regex]::Matches($item, '(S-1-[0-9-]+)[^:]*:\s*([A-Za-z]+)')
            if ($matched.Count -eq 0) {
                [void]$entries.Add(@{
                    Sid = ''
                    State = (ConvertTo-WbkInstallState $item)
                })
            } else {
                foreach ($m in $matched) {
                    [void]$entries.Add(@{
                        Sid = [string]$m.Groups[1].Value
                        State = (ConvertTo-WbkInstallState $m.Groups[2].Value)
                    })
                }
            }
            continue
        }
        [void]$entries.Add(@{
            Sid = (Get-WbkUserSidText $item)
            State = (ConvertTo-WbkInstallState (Get-WbkProp $item 'InstallState'))
        })
    }
    return ,@($entries.ToArray())
}

function Get-WbkPackagePresence {
    param(
        $Package,
        [string]$CurrentSid,
        [bool]$AssumeCurrentUserIfNoUserInfo
    )

    $presence = @{
        CurrentInstalled = $false
        OtherInstalled = $false
        Staged = $false
        HasUserInfo = $false
    }
    if ($null -eq $Package) { return $presence }

    $entries = Get-WbkPackageUserEntries -Package $Package
    $entries = @($entries)
    if ($entries.Count -eq 0) {
        if ($AssumeCurrentUserIfNoUserInfo) {
            $presence.CurrentInstalled = $true
        } else {
            # All-users queries should include PackageUserInformation. If it is
            # missing, do not claim the package is installed for this user.
            $presence.OtherInstalled = $true
        }
        return $presence
    }

    $presence.HasUserInfo = $true
    foreach ($entry in $entries) {
        if ($null -eq $entry) { continue }
        $sid = [string]$entry.Sid
        $state = [string]$entry.State
        if ($state -eq 'Staged') { $presence.Staged = $true }
        if (-not (Test-WbkRegisteredState $state)) { continue }

        $isCurrent = $false
        if ($CurrentSid -and $sid -and ($sid -ieq $CurrentSid)) { $isCurrent = $true }
        if ($isCurrent) {
            $presence.CurrentInstalled = $true
        } elseif (Test-WbkInteractiveUserSid $sid) {
            $presence.OtherInstalled = $true
        } elseif (-not $sid) {
            # Unknown user text with an Installed state is treated as another account.
            $presence.OtherInstalled = $true
        }
    }
    return $presence
}

function Test-WbkPackageNameMatch {
    param($Package, [string]$Name)
    if ($null -eq $Package) { return $false }
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    $pkgName = [string](Get-WbkProp $Package 'Name')
    return ($pkgName -ieq $Name)
}

function Test-WbkProtectedName {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $true }
    foreach ($pattern in $script:ProtectedPatterns) {
        if ($Name -like $pattern) { return $true }
    }
    return $false
}

function Get-WbkCatalogName {
    param([hashtable]$Catalog, [string]$Name)
    foreach ($key in $Catalog.Keys) {
        if ($Name -ieq $key) { return [string]$Catalog[$key] }
    }
    return $null
}

function Test-WbkCatalogHas {
    param([hashtable]$Catalog, [string]$Name)
    foreach ($key in $Catalog.Keys) {
        if ($Name -ieq $key) { return $true }
    }
    return $false
}

function Get-WbkFriendlyFallback {
    param([string]$Name, [string]$DisplayName)
    if ($DisplayName -and ($DisplayName -notlike 'ms-resource:*') -and ($DisplayName -notlike '@{*') -and ($DisplayName -ine $Name)) {
        return $DisplayName
    }
    $clean = $Name
    $clean = $clean -replace '^MicrosoftCorporationII\.', ''
    $clean = $clean -replace '^Microsoft\.', ''
    $clean = $clean -replace '^Clipchamp\.', ''
    if ([string]::IsNullOrWhiteSpace($clean)) { return $Name }
    return $clean
}

function Test-WbkMicrosoftPublisher {
    param([string]$Name, [string]$Publisher)
    if ($Name -like 'Microsoft.*') { return $true }
    if ($Name -like 'MicrosoftCorporationII.*') { return $true }
    if ($Name -like 'MicrosoftWindows.*') { return $true }
    if ($Name -like 'Windows.*') { return $true }
    if ($Name -like 'Clipchamp.*') { return $true }
    if ($Publisher -and ($Publisher -match 'Microsoft')) { return $true }
    return $false
}

function Test-WbkCommand {
    param([string]$Name)
    try {
        return [bool](Get-Command -Name $Name -ErrorAction SilentlyContinue)
    } catch {
        return $false
    }
}

function Import-WbkAppxModule {
    try {
        Import-Module Appx -ErrorAction Stop
        if (Test-WbkCommand 'Get-AppxPackage') { return $true }
    } catch { }
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        try {
            Import-Module Appx -UseWindowsPowerShell -ErrorAction Stop
            if (Test-WbkCommand 'Get-AppxPackage') { return $true }
        } catch { }
    }
    return $false
}

function Import-WbkDismModule {
    try {
        Import-Module Dism -ErrorAction Stop
        if (Test-WbkCommand 'Get-AppxProvisionedPackage') { return $true }
    } catch { }
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        try {
            Import-Module Dism -UseWindowsPowerShell -ErrorAction Stop
            if (Test-WbkCommand 'Get-AppxProvisionedPackage') { return $true }
        } catch { }
    }
    return $false
}

function Import-WbkAppxCompatModule {
    if ($PSVersionTable.PSVersion.Major -lt 6) { return $false }
    try {
        Import-Module Appx -UseWindowsPowerShell -ErrorAction Stop
        return (Test-WbkCommand 'Get-AppxPackage')
    } catch {
        return $false
    }
}

function Import-WbkDismCompatModule {
    if ($PSVersionTable.PSVersion.Major -lt 6) { return $false }
    try {
        Import-Module Dism -UseWindowsPowerShell -ErrorAction Stop
        return (Test-WbkCommand 'Get-AppxProvisionedPackage')
    } catch {
        return $false
    }
}

function Invoke-WbkUiPump {
    try {
        $frame = New-Object System.Windows.Threading.DispatcherFrame
        $callback = [System.Windows.Threading.DispatcherOperationCallback]{
            param($f)
            $f.Continue = $false
            return $null
        }
        [void][System.Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke(
            [System.Windows.Threading.DispatcherPriority]::Background,
            $callback,
            $frame
        )
        [System.Windows.Threading.Dispatcher]::PushFrame($frame)
    } catch { }
}

try {
    [xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Windows Bloat Killer"
        Height="780" Width="1260"
        MinHeight="640" MinWidth="1120"
        WindowStartupLocation="CenterScreen"
        Background="#0F1117"
        FontFamily="Segoe UI"
        UseLayoutRounding="True"
        SnapsToDevicePixels="True">
  <Window.Resources>
    <Style x:Key="GhostButton" TargetType="Button">
      <Setter Property="Background" Value="#1C2029"/>
      <Setter Property="Foreground" Value="#E5E7EB"/>
      <Setter Property="BorderBrush" Value="#262B36"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="12,7"/>
      <Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#262B36"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="TabButton" TargetType="Button" BasedOn="{StaticResource GhostButton}">
      <Setter Property="Padding" Value="12,6"/>
    </Style>
    <Style x:Key="DangerButton" TargetType="Button">
      <Setter Property="Background" Value="#EF4444"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="BorderBrush" Value="#EF4444"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="18,10"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#DC2626"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="#E5E7EB"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Style.Triggers>
        <Trigger Property="IsEnabled" Value="False">
          <Setter Property="Opacity" Value="0.35"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="#0F1117"/>
      <Setter Property="Foreground" Value="#F3F4F6"/>
      <Setter Property="BorderBrush" Value="#262B36"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="10,7"/>
      <Setter Property="CaretBrush" Value="#F3F4F6"/>
      <Setter Property="FontSize" Value="13"/>
    </Style>
    <Style TargetType="ListView">
      <Setter Property="Background" Value="#171A21"/>
      <Setter Property="Foreground" Value="#E5E7EB"/>
      <Setter Property="BorderBrush" Value="#262B36"/>
      <Setter Property="BorderThickness" Value="1"/>
    </Style>
    <Style TargetType="GridViewColumnHeader">
      <Setter Property="Background" Value="#12151C"/>
      <Setter Property="Foreground" Value="#9CA3AF"/>
      <Setter Property="BorderBrush" Value="#262B36"/>
      <Setter Property="BorderThickness" Value="0,0,0,1"/>
      <Setter Property="Padding" Value="10,8"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="HorizontalContentAlignment" Value="Left"/>
    </Style>
    <Style TargetType="ListViewItem">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="#E5E7EB"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="4,3"/>
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListViewItem">
            <Border x:Name="RowBd" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}" CornerRadius="6" Margin="4,1">
              <GridViewRowPresenter VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="RowBd" Property="Background" Value="#1E2330"/>
              </Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="RowBd" Property="Background" Value="#23283A"/>
              </Trigger>
              <DataTrigger Binding="{Binding IsRemoved}" Value="True">
                <Setter Property="Opacity" Value="0.48"/>
              </DataTrigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Background" Value="#1C2029"/>
      <Setter Property="Foreground" Value="#6366F1"/>
      <Setter Property="BorderBrush" Value="#262B36"/>
      <Setter Property="Height" Value="8"/>
    </Style>
  </Window.Resources>

  <Grid Margin="18">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <DockPanel Grid.Row="0" Margin="2,0,2,12">
      <Border x:Name="AdminBadge" DockPanel.Dock="Right" CornerRadius="999" Padding="12,6" VerticalAlignment="Center" Background="#14532D">
        <TextBlock x:Name="AdminBadgeText" Text="Administrator" Foreground="#86EFAC" FontWeight="SemiBold" FontSize="12"/>
      </Border>
      <StackPanel>
        <TextBlock Text="Windows Bloat Killer" Foreground="#F9FAFB" FontSize="26" FontWeight="SemiBold"/>
        <TextBlock Text="Remove Microsoft bloat and unwanted Store apps. Critical system packages stay hidden and protected." Foreground="#9CA3AF" FontSize="13" Margin="0,4,0,0"/>
      </StackPanel>
    </DockPanel>

    <Border x:Name="AdminWarning" Grid.Row="1" Background="#3B2A12" BorderBrush="#F59E0B" BorderThickness="1" CornerRadius="10" Padding="12,9" Margin="0,0,0,12" Visibility="Collapsed">
      <TextBlock x:Name="AdminWarningText" Foreground="#FCD34D" FontSize="12.5" TextWrapping="Wrap"
                 Text="Not running as Administrator. You can still uninstall apps for your own user. Removing provisioned packages, and removing apps for all users, requires starting PowerShell as Administrator."/>
    </Border>

    <Border Grid.Row="2" Background="#171A21" BorderBrush="#262B36" BorderThickness="1" CornerRadius="12" Padding="12" Margin="0,0,0,12">
      <StackPanel>
        <DockPanel Margin="0,0,0,10">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="12,0,0,0">
            <TextBlock Text="Show" Foreground="#9CA3AF" VerticalAlignment="Center" Margin="0,0,8,0"/>
            <Button x:Name="ViewInstalled" Content="Installed Only" Style="{StaticResource TabButton}" ToolTip="Show apps installed for this user, plus provisioned or other-user copies"/>
            <Button x:Name="ViewAllMicrosoft" Content="All Microsoft Apps" Style="{StaticResource TabButton}" Margin="0" ToolTip="Also show cataloged Microsoft apps that were already removed"/>
          </StackPanel>
          <TextBlock Text="Search" Foreground="#9CA3AF" VerticalAlignment="Center" Margin="0,0,8,0"/>
          <TextBox x:Name="SearchBox" MinWidth="240" ToolTip="Filter by friendly name or package name"/>
        </DockPanel>
        <WrapPanel>
          <Button x:Name="TabAll" Content="All" Style="{StaticResource TabButton}"/>
          <Button x:Name="TabRecommended" Content="Recommended Bloat" Style="{StaticResource TabButton}"/>
          <Button x:Name="TabMicrosoft" Content="Microsoft Apps" Style="{StaticResource TabButton}"/>
          <Button x:Name="TabOther" Content="Other Store Apps" Style="{StaticResource TabButton}"/>
          <Border Width="1" Background="#262B36" Margin="6,4,14,4"/>
          <Button x:Name="BtnSelectRecommended" Content="Select Recommended" Style="{StaticResource GhostButton}"/>
          <Button x:Name="BtnSelectVisible" Content="Select Visible" Style="{StaticResource GhostButton}"/>
          <Button x:Name="BtnClearSelection" Content="Clear Selection" Style="{StaticResource GhostButton}"/>
          <Button x:Name="BtnRefresh" Content="Refresh" Style="{StaticResource GhostButton}"/>
        </WrapPanel>
      </StackPanel>
    </Border>

    <ListView x:Name="AppList" Grid.Row="3" SelectionMode="Extended"
              ScrollViewer.HorizontalScrollBarVisibility="Auto"
              ScrollViewer.VerticalScrollBarVisibility="Auto"
              ScrollViewer.CanContentScroll="True">
      <ListView.View>
        <GridView>
          <GridViewColumn Width="54" Header="">
            <GridViewColumn.CellTemplate>
              <DataTemplate>
                <CheckBox IsChecked="{Binding IsSelected, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" IsEnabled="{Binding CanSelect}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </DataTemplate>
            </GridViewColumn.CellTemplate>
          </GridViewColumn>
          <GridViewColumn Header="Friendly Name" Width="220" DisplayMemberBinding="{Binding FriendlyName}"/>
          <GridViewColumn Header="Category" Width="150" DisplayMemberBinding="{Binding Category}"/>
          <GridViewColumn Header="Status" Width="140">
            <GridViewColumn.CellTemplate>
              <DataTemplate>
                <Border x:Name="StatusBadge" CornerRadius="999" Padding="8,2" HorizontalAlignment="Left" Background="#14532D">
                  <TextBlock x:Name="StatusLabel" Text="{Binding Status}" FontSize="11.5" FontWeight="SemiBold" Foreground="#86EFAC"/>
                </Border>
                <DataTemplate.Triggers>
                  <DataTrigger Binding="{Binding Status}" Value="Removed">
                    <Setter TargetName="StatusBadge" Property="Background" Value="#3F1D1D"/>
                    <Setter TargetName="StatusLabel" Property="Foreground" Value="#FCA5A5"/>
                  </DataTrigger>
                  <DataTrigger Binding="{Binding Status}" Value="Provisioned Only">
                    <Setter TargetName="StatusBadge" Property="Background" Value="#3B2A12"/>
                    <Setter TargetName="StatusLabel" Property="Foreground" Value="#FCD34D"/>
                  </DataTrigger>
                  <DataTrigger Binding="{Binding Status}" Value="Other Users">
                    <Setter TargetName="StatusBadge" Property="Background" Value="#1E3A5F"/>
                    <Setter TargetName="StatusLabel" Property="Foreground" Value="#93C5FD"/>
                  </DataTrigger>
                </DataTemplate.Triggers>
              </DataTemplate>
            </GridViewColumn.CellTemplate>
          </GridViewColumn>
          <GridViewColumn Header="Package Name" Width="290" DisplayMemberBinding="{Binding PackageName}"/>
          <GridViewColumn Header="Version" Width="120" DisplayMemberBinding="{Binding Version}"/>
          <GridViewColumn Header="Provisioned" Width="110" DisplayMemberBinding="{Binding ProvisionedLabel}"/>
        </GridView>
      </ListView.View>
    </ListView>

    <Border Grid.Row="4" Background="#171A21" BorderBrush="#262B36" BorderThickness="1" CornerRadius="12" Padding="12" Margin="0,12,0,0">
      <DockPanel>
        <Button x:Name="BtnKill" DockPanel.Dock="Right" Content="Kill Selected Bloat" Style="{StaticResource DangerButton}" VerticalAlignment="Center"/>
        <StackPanel>
          <CheckBox x:Name="ChkProvisioned" Content="Also remove provisioned packages (stops Windows reinstalling for new users)" Margin="0,0,0,8" ToolTipService.ShowOnDisabled="True"/>
          <CheckBox x:Name="ChkAllUsers" Content="Remove for all users (requires Admin)" Margin="0,0,0,8" ToolTipService.ShowOnDisabled="True"/>
          <TextBlock x:Name="SelectedCountText" Text="0 apps selected" Foreground="#C7D2FE" FontSize="13" FontWeight="SemiBold"/>
        </StackPanel>
      </DockPanel>
    </Border>

    <Grid Grid.Row="5" Margin="2,12,2,0">
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="*"/>
        <ColumnDefinition Width="Auto"/>
      </Grid.ColumnDefinitions>
      <StackPanel>
        <TextBlock x:Name="StatusText" Text="Ready." Foreground="#9CA3AF" FontSize="12" Margin="0,0,0,6"/>
        <ProgressBar x:Name="Progress" Minimum="0" Maximum="100" Value="0"/>
      </StackPanel>
      <Button x:Name="BtnToggleLog" Grid.Column="1" Content="Hide Log" Style="{StaticResource GhostButton}" Margin="12,0,0,0" VerticalAlignment="Center"/>
    </Grid>

    <Border x:Name="LogPanel" Grid.Row="6" Background="#12151C" BorderBrush="#262B36" BorderThickness="1" CornerRadius="10" Margin="0,10,0,0" Padding="8">
      <TextBox x:Name="LogBox" Height="140" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
               Background="#12151C" BorderThickness="0" Foreground="#D1D5DB" FontFamily="Consolas" FontSize="12"/>
    </Border>
  </Grid>
</Window>
'@
    $reader = New-Object System.Xml.XmlNodeReader $xaml
    $script:Window = [Windows.Markup.XamlReader]::Load($reader)
} catch {
    Write-WbkHost ('Windows Bloat Killer could not build its window: ' + $_.Exception.Message)
    $ErrorActionPreference = $wbkPrevEap
    return
}

function Find-Wbk {
    param([string]$Name)
    $ctrl = $script:Window.FindName($Name)
    if ($null -eq $ctrl) { throw ('Missing UI element: ' + $Name) }
    return $ctrl
}

foreach ($name in @(
    'AdminBadge','AdminBadgeText','AdminWarning','AdminWarningText',
    'SearchBox','ViewInstalled','ViewAllMicrosoft',
    'TabAll','TabRecommended','TabMicrosoft','TabOther',
    'BtnSelectRecommended','BtnSelectVisible','BtnClearSelection','BtnRefresh',
    'AppList','ChkProvisioned','ChkAllUsers','SelectedCountText','BtnKill',
    'StatusText','Progress','BtnToggleLog','LogPanel','LogBox'
)) {
    $script:Ui[$name] = Find-Wbk $name
}

function Test-WbkUiReady {
    try {
        if ($script:AbortWork) { return $false }
        if ($null -eq $script:Window) { return $false }
        if ($null -eq $script:Ui -or $null -eq $script:Ui.LogBox) { return $false }
        return $true
    } catch {
        return $false
    }
}

function Add-WbkLog {
    param([string]$Message)
    if (-not (Test-WbkUiReady)) { return }
    $stamp = Get-Date -Format 'HH:mm:ss'
    $line = '[' + $stamp + '] ' + $Message
    $script:Ui.LogBox.AppendText($line + [Environment]::NewLine)
    $script:Ui.LogBox.ScrollToEnd()
}

function Set-WbkStatus {
    param([string]$Message)
    if (-not (Test-WbkUiReady)) { return }
    $script:Ui.StatusText.Text = $Message
}

function Test-WbkCanSelect {
    param($App)
    if ($null -eq $App) { return $false }
    if ($App.IsRemoved) { return $false }
    if (-not $App.CanSelect) { return $false }
    return $true
}

function Get-WbkSelectedApps {
    $selected = New-Object System.Collections.Generic.List[object]
    foreach ($app in $script:AllApps) {
        if ($app.IsSelected -and (Test-WbkCanSelect $app)) { [void]$selected.Add($app) }
    }
    return ,@($selected.ToArray())
}

function Update-WbkSelectedCount {
    if (-not (Test-WbkUiReady)) { return }
    $count = 0
    foreach ($app in $script:AllApps) {
        if ($app.IsSelected -and (Test-WbkCanSelect $app)) { $count++ }
    }
    if ($count -eq 1) {
        $script:Ui.SelectedCountText.Text = '1 app selected'
    } else {
        $script:Ui.SelectedCountText.Text = ([string]$count + ' apps selected')
    }
}

function Test-WbkVisible {
    param($App)
    if ($script:ViewMode -eq 'Installed') {
        if ($App.IsRemoved) { return $false }
    }
    if ($script:CategoryFilter -ne 'All') {
        if ($App.Category -ne $script:CategoryFilter) { return $false }
    }
    $q = $script:SearchText
    if (-not [string]::IsNullOrWhiteSpace($q)) {
        $q = [System.Management.Automation.WildcardPattern]::Escape($q)
        $hitName = $App.FriendlyName -like ('*' + $q + '*')
        $hitPkg = $App.PackageName -like ('*' + $q + '*')
        if (-not ($hitName -or $hitPkg)) { return $false }
    }
    return $true
}

function Update-WbkVisibleList {
    $visible = New-Object System.Collections.Generic.List[object]
    foreach ($app in $script:AllApps) {
        if (Test-WbkVisible $app) { [void]$visible.Add($app) }
    }
    $script:VisibleApps = $visible
    if (-not (Test-WbkUiReady)) { return }
    $script:Ui.AppList.ItemsSource = $null
    $script:Ui.AppList.ItemsSource = $visible
    Update-WbkSelectedCount
}

function Set-WbkButtonActive {
    param($Button, [bool]$Active)
    if ($Active) {
        $Button.Background = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#6366F1'))
        $Button.Foreground = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#FFFFFF'))
        $Button.BorderBrush = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#6366F1'))
    } else {
        $Button.Background = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#1C2029'))
        $Button.Foreground = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#E5E7EB'))
        $Button.BorderBrush = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#262B36'))
    }
}

function Set-WbkTabVisual {
    $map = @{
        'All' = $script:Ui.TabAll
        'Recommended Bloat' = $script:Ui.TabRecommended
        'Microsoft Apps' = $script:Ui.TabMicrosoft
        'Other Store Apps' = $script:Ui.TabOther
    }
    foreach ($key in @($map.Keys)) {
        Set-WbkButtonActive -Button $map[$key] -Active ($key -eq $script:CategoryFilter)
    }
}

function Set-WbkViewVisual {
    Set-WbkButtonActive -Button $script:Ui.ViewInstalled -Active ($script:ViewMode -eq 'Installed')
    Set-WbkButtonActive -Button $script:Ui.ViewAllMicrosoft -Active ($script:ViewMode -eq 'AllMicrosoft')
}

function Set-WbkViewMode {
    param([string]$Mode)
    if ($Mode -ne 'AllMicrosoft') { $Mode = 'Installed' }
    $script:ViewMode = $Mode
    Set-WbkViewVisual
    Update-WbkVisibleList
    Update-WbkScanStatus
}

function Set-WbkBusy {
    param([bool]$Busy)
    $script:Busy = $Busy
    $enabled = -not $Busy
    $script:Ui.BtnKill.IsEnabled = $enabled
    $script:Ui.BtnRefresh.IsEnabled = $enabled
    $script:Ui.BtnSelectRecommended.IsEnabled = $enabled
    $script:Ui.BtnSelectVisible.IsEnabled = $enabled
    $script:Ui.BtnClearSelection.IsEnabled = $enabled
    $script:Ui.SearchBox.IsEnabled = $enabled
    $script:Ui.AppList.IsEnabled = $enabled
    $script:Ui.TabAll.IsEnabled = $enabled
    $script:Ui.TabRecommended.IsEnabled = $enabled
    $script:Ui.TabMicrosoft.IsEnabled = $enabled
    $script:Ui.TabOther.IsEnabled = $enabled
    $script:Ui.ViewInstalled.IsEnabled = $enabled
    $script:Ui.ViewAllMicrosoft.IsEnabled = $enabled
    if ($script:IsAdmin) {
        $script:Ui.ChkProvisioned.IsEnabled = $enabled
        $script:Ui.ChkAllUsers.IsEnabled = $enabled
    }
}

function Get-WbkCategoryRank {
    param([string]$Category)
    if ($Category -eq 'Recommended Bloat') { return 0 }
    if ($Category -eq 'Microsoft Apps') { return 1 }
    return 2
}

function Add-WbkScanRecord {
    param(
        [hashtable]$Map,
        [string]$Name,
        [string]$DisplayName,
        [string]$Version,
        [string]$Publisher,
        [string]$SignatureKind,
        [bool]$IsFramework,
        [bool]$NonRemovable,
        [bool]$IsResource,
        [string]$PackageFullName,
        [string]$ProvisionedPackageName,
        [bool]$SeenCurrentUser,
        [bool]$SeenOtherUsers,
        [bool]$SeenStaged
    )

    if ([string]::IsNullOrWhiteSpace($Name)) { return }
    if ($IsResource) { return }

    $key = $Name.ToLowerInvariant()
    if (-not $Map.ContainsKey($key)) {
        $Map[$key] = @{
            Name = $Name
            DisplayName = $DisplayName
            Version = $Version
            Publisher = $Publisher
            SignatureKind = $SignatureKind
            IsFramework = $IsFramework
            NonRemovable = $NonRemovable
            SeenCurrentUser = $SeenCurrentUser
            SeenOtherUsers = $SeenOtherUsers
            SeenStaged = $SeenStaged
            FullNames = New-Object System.Collections.Generic.List[string]
            ProvisionedNames = New-Object System.Collections.Generic.List[string]
        }
    }

    $rec = $Map[$key]
    if ($IsFramework) { $rec.IsFramework = $true }
    if ($NonRemovable) { $rec.NonRemovable = $true }
    if ($SeenCurrentUser) { $rec.SeenCurrentUser = $true }
    if ($SeenOtherUsers) { $rec.SeenOtherUsers = $true }
    if ($SeenStaged) { $rec.SeenStaged = $true }
    if ((-not $rec.DisplayName) -and $DisplayName) { $rec.DisplayName = $DisplayName }
    if ($SeenCurrentUser -and $Version) { $rec.Version = $Version }
    elseif ((-not $rec.Version) -and $Version) { $rec.Version = $Version }
    if ((-not $rec.Publisher) -and $Publisher) { $rec.Publisher = $Publisher }
    if ((-not $rec.SignatureKind) -and $SignatureKind) { $rec.SignatureKind = $SignatureKind }
    if ($PackageFullName -and (-not $rec.FullNames.Contains($PackageFullName))) {
        [void]$rec.FullNames.Add($PackageFullName)
    }
    if ($ProvisionedPackageName -and (-not $rec.ProvisionedNames.Contains($ProvisionedPackageName))) {
        [void]$rec.ProvisionedNames.Add($ProvisionedPackageName)
    }
}

function Test-WbkRecordPresent {
    param($Record)
    if ($null -eq $Record) { return $false }
    if ($Record.SeenCurrentUser) { return $true }
    if ($Record.SeenOtherUsers) { return $true }
    if ($Record.ProvisionedNames -and ($Record.ProvisionedNames.Count -gt 0)) { return $true }
    return $false
}

function Test-WbkShouldHide {
    param($Record)
    if ($Record.IsFramework) { return $true }
    if ($Record.NonRemovable) { return $true }
    if (Test-WbkProtectedName $Record.Name) { return $true }

    $known = (Test-WbkCatalogHas $script:RecommendedCatalog $Record.Name) -or (Test-WbkCatalogHas $script:MicrosoftCatalog $Record.Name)
    $sig = [string]$Record.SignatureKind
    if ($sig -eq 'System' -and -not $known) { return $true }

    # Provisioned-only or staged-only Microsoft packages that are not in the known
    # removable catalogs are treated as system components, because their
    # framework/system flags are not always available.
    $registered = [bool]($Record.SeenCurrentUser -or $Record.SeenOtherUsers)
    if ((-not $registered) -and (-not $known)) {
        if (Test-WbkMicrosoftPublisher $Record.Name $Record.Publisher) { return $true }
    }
    return $false
}

function Get-WbkCategory {
    param($Record)
    if (Test-WbkCatalogHas $script:RecommendedCatalog $Record.Name) { return 'Recommended Bloat' }
    if (Test-WbkCatalogHas $script:MicrosoftCatalog $Record.Name) { return 'Microsoft Apps' }
    if (Test-WbkMicrosoftPublisher $Record.Name $Record.Publisher) { return 'Microsoft Apps' }
    return 'Other Store Apps'
}

function Get-WbkFriendly {
    param($Record)
    $friendly = Get-WbkCatalogName $script:RecommendedCatalog $Record.Name
    if ($friendly) { return $friendly }
    $friendly = Get-WbkCatalogName $script:MicrosoftCatalog $Record.Name
    if ($friendly) { return $friendly }
    return (Get-WbkFriendlyFallback $Record.Name $Record.DisplayName)
}

function Get-WbkPresentStatus {
    param($Record)
    if ($Record.SeenCurrentUser) { return 'Installed' }
    if ($Record.SeenOtherUsers) { return 'Other Users' }
    if ($Record.ProvisionedNames.Count -gt 0) { return 'Provisioned Only' }
    return 'Removed'
}

function New-WbkRemovedCatalogItem {
    param([string]$PackageName, [string]$FriendlyName, [string]$Category)
    $item = New-Object $script:AppItemTypeName
    $item.PackageName = $PackageName
    $item.FriendlyName = $FriendlyName
    $item.Category = $Category
    $item.Status = 'Removed'
    $item.Version = '-'
    $item.IsProvisioned = $false
    if ($script:IsAdmin) { $item.ProvisionedLabel = 'No' }
    else { $item.ProvisionedLabel = '-' }
    $item.PackageFullNames = [string[]]@()
    $item.ProvisionedPackageNames = [string[]]@()
    $item.IsRemoved = $true
    $item.CanSelect = $false
    $item.IsSelected = $false
    return $item
}

function Add-WbkRemovedCatalogApps {
    param($Built, [hashtable]$Catalog, [string]$Category, [hashtable]$PresentKeys)
    foreach ($pkgName in @($Catalog.Keys)) {
        if ([string]::IsNullOrWhiteSpace($pkgName)) { continue }
        $key = $pkgName.ToLowerInvariant()
        if ($PresentKeys.ContainsKey($key)) { continue }
        if (Test-WbkProtectedName $pkgName) { continue }
        $friendly = [string]$Catalog[$pkgName]
        if ([string]::IsNullOrWhiteSpace($friendly)) { $friendly = $pkgName }
        $item = New-WbkRemovedCatalogItem -PackageName $pkgName -FriendlyName $friendly -Category $Category
        [void]$Built.Add($item)
        $PresentKeys[$key] = $true
    }
}

function Update-WbkScanStatus {
    $present = $script:LastScanPresent
    $removed = $script:LastScanRemoved
    $hid = $script:LastScanHid
    if ($script:ViewMode -eq 'AllMicrosoft') {
        $msg = 'Showing ' + $present + ' present apps and ' + $removed + ' removed Microsoft apps. Hid ' + $hid + ' protected system packages.'
    } else {
        $msg = 'Found ' + $present + ' removable apps. Hid ' + $hid + ' protected system packages.'
    }
    Set-WbkStatus $msg
    return $msg
}

function Add-WbkInstalledPackages {
    param(
        [hashtable]$Map,
        $Packages,
        [bool]$CurrentUserScan,
        [string]$CurrentSid
    )
    foreach ($pkg in @($Packages)) {
        if ($null -eq $pkg) { continue }
        $name = [string](Get-WbkProp $pkg 'Name')
        $isFramework = [bool](Get-WbkProp $pkg 'IsFramework')
        $isResource = [bool](Get-WbkProp $pkg 'IsResourcePackage')
        $nonRemovable = $false
        $nr = Get-WbkProp $pkg 'NonRemovable'
        if ($null -ne $nr) { $nonRemovable = [bool]$nr }
        $sig = ConvertTo-WbkSignatureKind (Get-WbkProp $pkg 'SignatureKind')
        $version = ''
        $verObj = Get-WbkProp $pkg 'Version'
        if ($null -ne $verObj) { $version = [string]$verObj }
        $presence = Get-WbkPackagePresence -Package $pkg -CurrentSid $CurrentSid -AssumeCurrentUserIfNoUserInfo $CurrentUserScan
        Add-WbkScanRecord -Map $Map -Name $name -DisplayName ([string](Get-WbkProp $pkg 'DisplayName')) -Version $version -Publisher ([string](Get-WbkProp $pkg 'Publisher')) -SignatureKind $sig -IsFramework $isFramework -NonRemovable $nonRemovable -IsResource $isResource -PackageFullName ([string](Get-WbkProp $pkg 'PackageFullName')) -ProvisionedPackageName '' -SeenCurrentUser $presence.CurrentInstalled -SeenOtherUsers $presence.OtherInstalled -SeenStaged $presence.Staged
    }
}

function Get-WbkLivePackages {
    param([string]$Name, [bool]$AllUsers)
    if ($AllUsers -and $script:IsAdmin) {
        return ,@(Get-AppxPackage -AllUsers -Name $Name -ErrorAction Stop)
    }
    return ,@(Get-AppxPackage -Name $Name -ErrorAction Stop)
}

function Test-WbkLivePackageInScope {
    param($Package, [string]$Name, [bool]$AllUsers, [string]$CurrentSid)
    if ($null -eq $Package) { return $false }
    if (-not (Test-WbkPackageNameMatch -Package $Package -Name $Name)) { return $false }
    if ([bool](Get-WbkProp $Package 'IsResourcePackage')) { return $false }
    $assumeCurrent = -not ($AllUsers -and $script:IsAdmin)
    $presence = Get-WbkPackagePresence -Package $Package -CurrentSid $CurrentSid -AssumeCurrentUserIfNoUserInfo $assumeCurrent
    if ($AllUsers -and $script:IsAdmin) {
        return [bool]($presence.CurrentInstalled -or $presence.OtherInstalled)
    }
    return [bool]$presence.CurrentInstalled
}

function Get-WbkLiveFullNames {
    param($App, [bool]$AllUsers)
    $names = New-Object System.Collections.Generic.List[string]
    $currentSid = Get-WbkCurrentUserSid
    $live = Get-WbkLivePackages -Name $App.PackageName -AllUsers $AllUsers
    foreach ($pkg in $live) {
        if (-not (Test-WbkLivePackageInScope -Package $pkg -Name $App.PackageName -AllUsers $AllUsers -CurrentSid $currentSid)) { continue }
        $full = [string](Get-WbkProp $pkg 'PackageFullName')
        if ($full -and (-not $names.Contains($full))) { [void]$names.Add($full) }
    }
    return ,@($names.ToArray())
}

function Update-WbkScan {
    $startedBusy = $false
    if (-not $script:Busy) {
        Set-WbkBusy $true
        $startedBusy = $true
    }
    try {
    $script:AllApps.Clear()
    $script:ProtectedSkipped = 0
    Set-WbkStatus 'Scanning installed apps...'
    Invoke-WbkUiPump
    if ($script:AbortWork) { return }

    if (-not (Import-WbkAppxModule)) {
        $script:LastScanPresent = 0
        $script:LastScanRemoved = 0
        $script:LastScanHid = 0
        Add-WbkLog '[ERR] Could not load the Appx module. App scanning is unavailable.'
        Set-WbkStatus 'Scan failed.'
        Update-WbkVisibleList
        return
    }

    $map = @{}
    $installedScanOk = $false
    $currentSid = Get-WbkCurrentUserSid

    try {
        $packages = @(Get-AppxPackage -ErrorAction Stop)
        Add-WbkInstalledPackages -Map $map -Packages $packages -CurrentUserScan $true -CurrentSid $currentSid
        $installedScanOk = $true
    } catch {
        $scanError = $_.Exception.Message
        if (Import-WbkAppxCompatModule) {
            try {
                $packages = @(Get-AppxPackage -ErrorAction Stop)
                Add-WbkInstalledPackages -Map $map -Packages $packages -CurrentUserScan $true -CurrentSid $currentSid
                $installedScanOk = $true
                Add-WbkLog '[WARN] Appx scan used the Windows PowerShell compatibility session.'
            } catch {
                Add-WbkLog ('[ERR] Get-AppxPackage failed: ' + $_.Exception.Message)
            }
        } else {
            Add-WbkLog ('[ERR] Get-AppxPackage failed: ' + $scanError)
        }
    }

    if ($script:IsAdmin) {
        try {
            $allUserPackages = @(Get-AppxPackage -AllUsers -ErrorAction Stop)
            Add-WbkInstalledPackages -Map $map -Packages $allUserPackages -CurrentUserScan $false -CurrentSid $currentSid
        } catch {
            $allUsersError = $_.Exception.Message
            if (Import-WbkAppxCompatModule) {
                try {
                    $allUserPackages = @(Get-AppxPackage -AllUsers -ErrorAction Stop)
                    Add-WbkInstalledPackages -Map $map -Packages $allUserPackages -CurrentUserScan $false -CurrentSid $currentSid
                } catch {
                    Add-WbkLog ('[WARN] Could not list apps for all users: ' + $_.Exception.Message)
                }
            } else {
                Add-WbkLog ('[WARN] Could not list apps for all users: ' + $allUsersError)
            }
        }

        if (Import-WbkDismModule) {
            try {
                $provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop)
            } catch {
                $provError = $_.Exception.Message
                $provisioned = @()
                if (Import-WbkDismCompatModule) {
                    try {
                        $provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop)
                    } catch {
                        Add-WbkLog ('[WARN] Could not read provisioned packages: ' + $_.Exception.Message)
                    }
                } else {
                    Add-WbkLog ('[WARN] Could not read provisioned packages: ' + $provError)
                }
            }
            try {
                foreach ($prov in @($provisioned)) {
                    if ($null -eq $prov) { continue }
                    $display = [string](Get-WbkProp $prov 'DisplayName')
                    $provName = [string](Get-WbkProp $prov 'PackageName')
                    $version = ''
                    $verObj = Get-WbkProp $prov 'Version'
                    if ($null -ne $verObj) { $version = [string]$verObj }
                    if ([string]::IsNullOrWhiteSpace($display) -and $provName) {
                        $display = ([string]$provName -split '_')[0]
                    }
                    if ([string]::IsNullOrWhiteSpace($display)) { continue }
                    Add-WbkScanRecord -Map $map -Name $display -DisplayName $display -Version $version -Publisher '' -SignatureKind '' -IsFramework $false -NonRemovable $false -IsResource $false -PackageFullName '' -ProvisionedPackageName $provName -SeenCurrentUser $false -SeenOtherUsers $false -SeenStaged $false
                }
            } catch {
                Add-WbkLog ('[WARN] Could not read provisioned packages: ' + $_.Exception.Message)
            }
        } else {
            Add-WbkLog '[WARN] DISM module is unavailable, so provisioned packages were not scanned.'
        }
    }

    $built = New-Object System.Collections.Generic.List[object]
    $stagedOnlySkipped = 0
    foreach ($key in @($map.Keys)) {
        $rec = $map[$key]
        if (Test-WbkShouldHide $rec) {
            $script:ProtectedSkipped++
            continue
        }
        if (-not (Test-WbkRecordPresent $rec)) {
            if ($rec.SeenStaged) { $stagedOnlySkipped++ }
            continue
        }
        $item = New-Object $script:AppItemTypeName
        $item.PackageName = [string]$rec.Name
        $item.FriendlyName = [string](Get-WbkFriendly $rec)
        $item.Category = [string](Get-WbkCategory $rec)
        $item.Version = [string]$rec.Version
        $item.IsProvisioned = ($rec.ProvisionedNames.Count -gt 0)
        if (-not $script:IsAdmin) { $item.ProvisionedLabel = '-' }
        elseif ($item.IsProvisioned) { $item.ProvisionedLabel = 'Yes' }
        else { $item.ProvisionedLabel = 'No' }
        $item.PackageFullNames = [string[]]@($rec.FullNames)
        $item.ProvisionedPackageNames = [string[]]@($rec.ProvisionedNames)
        $item.Status = [string](Get-WbkPresentStatus $rec)
        $item.IsRemoved = $false
        $item.CanSelect = $true
        $item.IsSelected = $false
        [void]$built.Add($item)
    }

    if ($installedScanOk) {
        $presentKeys = @{}
        foreach ($key in @($map.Keys)) {
            $rec = $map[$key]
            if (Test-WbkRecordPresent $rec) { $presentKeys[$key] = $true }
            elseif (Test-WbkShouldHide $rec) { $presentKeys[$key] = $true }
        }
        Add-WbkRemovedCatalogApps -Built $built -Catalog $script:RecommendedCatalog -Category 'Recommended Bloat' -PresentKeys $presentKeys
        Add-WbkRemovedCatalogApps -Built $built -Catalog $script:MicrosoftCatalog -Category 'Microsoft Apps' -PresentKeys $presentKeys
    }

    $sorted = @($built | Sort-Object @{ Expression = { Get-WbkCategoryRank $_.Category } }, @{ Expression = { $_.FriendlyName } })
    $presentCount = 0
    $removedCount = 0
    foreach ($item in $sorted) {
        if ($null -eq $item) { continue }
        [void]$script:AllApps.Add($item)
        if ($item.IsRemoved) { $removedCount++ }
        else { $presentCount++ }
    }

    $script:LastScanPresent = $presentCount
    $script:LastScanRemoved = $removedCount
    $script:LastScanHid = $script:ProtectedSkipped

    Update-WbkVisibleList
    $msg = Update-WbkScanStatus
    Add-WbkLog ('[OK] Found ' + $presentCount + ' removable apps and ' + $removedCount + ' removed catalog apps. Hid ' + $script:ProtectedSkipped + ' protected system packages.')
    if ($stagedOnlySkipped -gt 0) {
        Add-WbkLog ('[OK] Ignored ' + $stagedOnlySkipped + ' staged package leftovers that are not installed for any user.')
    }
    } finally {
        if ($startedBusy) { Set-WbkBusy $false }
    }
}

function Test-WbkStillInstalled {
    param($App, [bool]$AllUsers)
    $still = $false
    $currentSid = Get-WbkCurrentUserSid
    try {
        $found = Get-WbkLivePackages -Name $App.PackageName -AllUsers $AllUsers
        foreach ($pkg in $found) {
            if (Test-WbkLivePackageInScope -Package $pkg -Name $App.PackageName -AllUsers $AllUsers -CurrentSid $currentSid) {
                $still = $true
            }
        }
    } catch {
        # If Windows cannot confirm the package is gone, do not report success.
        $still = $true
    }
    return $still
}

function Test-WbkProvisionedNameMatch {
    param($Prov, [string]$PackageName)
    if ($null -eq $Prov -or [string]::IsNullOrWhiteSpace($PackageName)) { return $false }
    $display = [string](Get-WbkProp $Prov 'DisplayName')
    $provName = [string](Get-WbkProp $Prov 'PackageName')
    if ($display -ieq $PackageName) { return $true }
    if ($provName -and ($provName -ieq $PackageName)) { return $true }
    if ($provName -and $provName.StartsWith(($PackageName + '_'), [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    return $false
}

function Test-WbkStillProvisioned {
    param($App)
    if (-not $script:IsAdmin) { return $false }
    try {
        $provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop)
        foreach ($prov in $provisioned) {
            if (Test-WbkProvisionedNameMatch -Prov $prov -PackageName $App.PackageName) { return $true }
        }
    } catch { }
    return $false
}

function Test-WbkLiveProtected {
    param($App, [bool]$AllUsers)
    if (Test-WbkProtectedName $App.PackageName) { return $true }
    try {
        $checkAllUsers = [bool]($script:IsAdmin)
        $found = Get-WbkLivePackages -Name $App.PackageName -AllUsers $checkAllUsers
        foreach ($pkg in $found) {
            if ($null -eq $pkg) { continue }
            if (-not (Test-WbkPackageNameMatch -Package $pkg -Name $App.PackageName)) { continue }
            if ([bool](Get-WbkProp $pkg 'IsResourcePackage')) { continue }
            if ([bool](Get-WbkProp $pkg 'IsFramework')) { return $true }
            $nr = Get-WbkProp $pkg 'NonRemovable'
            if ($null -ne $nr -and [bool]$nr) { return $true }
            $sig = ConvertTo-WbkSignatureKind (Get-WbkProp $pkg 'SignatureKind')
            $known = (Test-WbkCatalogHas $script:RecommendedCatalog $App.PackageName) -or (Test-WbkCatalogHas $script:MicrosoftCatalog $App.PackageName)
            if ($sig -eq 'System' -and -not $known) { return $true }
        }
    } catch { }
    return $false
}

function Remove-WbkApp {
    param($App, [bool]$AllUsers, [bool]$RemoveProvisioned)

    if ($App.IsRemoved -or (-not $App.CanSelect)) {
        Add-WbkLog ('[ERR] Skipped removed app: ' + $App.PackageName)
        return 'ERR'
    }

    if (Test-WbkLiveProtected -App $App -AllUsers $AllUsers) {
        Add-WbkLog ('[ERR] Blocked protected package: ' + $App.PackageName)
        return 'ERR'
    }

    $notes = New-Object System.Collections.Generic.List[string]
    $fullNames = @()
    try {
        $liveNames = Get-WbkLiveFullNames -App $App -AllUsers $AllUsers
        foreach ($full in $liveNames) {
            if ($full) { $fullNames += [string]$full }
        }
    } catch {
        Add-WbkLog ('[ERR] ' + $App.FriendlyName + ' (' + $App.PackageName + ') - could not list installed packages: ' + $_.Exception.Message)
        return 'ERR'
    }

    $otherUsersLeft = $false
    if ($script:IsAdmin) {
        $otherUsersLeft = Test-WbkStillInstalled -App $App -AllUsers $true
        if (-not $AllUsers) {
            $currentLeft = Test-WbkStillInstalled -App $App -AllUsers $false
            $otherUsersLeft = [bool]($otherUsersLeft -and (-not $currentLeft))
        }
    }

    if ((-not $AllUsers) -and $script:IsAdmin -and ($fullNames.Count -eq 0) -and $otherUsersLeft) {
        if (-not $RemoveProvisioned) {
            Add-WbkLog ('[WARN] ' + $App.FriendlyName + ' (' + $App.PackageName + ') is installed for other users, not this account. Enable Remove for all users to remove it.')
            return 'WARN'
        }
    }

    if ((-not $AllUsers) -and ($fullNames.Count -eq 0) -and (-not $RemoveProvisioned) -and (-not $App.IsProvisioned) -and ($App.Status -eq 'Installed')) {
        Add-WbkLog ('[ERR] ' + $App.FriendlyName + ' (' + $App.PackageName + ') - Windows did not find this package installed for the current user, so nothing was removed.')
        return 'ERR'
    }

    foreach ($full in $fullNames) {
        if (-not $full) { continue }
        try {
            if ($AllUsers -and $script:IsAdmin) {
                Remove-AppxPackage -Package $full -AllUsers -ErrorAction Stop
            } else {
                Remove-AppxPackage -Package $full -ErrorAction Stop
            }
        } catch {
            [void]$notes.Add($_.Exception.Message)
        }
    }

    if ($RemoveProvisioned -and $script:IsAdmin) {
        $provNames = @()
        foreach ($pn in @($App.ProvisionedPackageNames)) {
            if ($pn) { $provNames += [string]$pn }
        }
        if ($provNames.Count -eq 0 -and (Import-WbkDismModule)) {
            try {
                $provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop)
                foreach ($prov in $provisioned) {
                    if (Test-WbkProvisionedNameMatch -Prov $prov -PackageName $App.PackageName) {
                        $pn = [string](Get-WbkProp $prov 'PackageName')
                        if ($pn) { $provNames += $pn }
                    }
                }
            } catch { }
        }
        foreach ($pn in $provNames) {
            try {
                Remove-AppxProvisionedPackage -Online -PackageName $pn -ErrorAction Stop | Out-Null
            } catch {
                [void]$notes.Add('provisioned removal: ' + $_.Exception.Message)
            }
        }
    }

    $installedLeft = Test-WbkStillInstalled -App $App -AllUsers $AllUsers
    $provLeft = $false
    if ($script:IsAdmin) {
        $provLeft = Test-WbkStillProvisioned -App $App
    }

    $label = $App.FriendlyName + ' (' + $App.PackageName + ')'
    $detail = ''
    if ($notes.Count -gt 0) {
        $detail = ' - ' + ((@($notes) | Select-Object -Unique) -join '; ')
    }

    if ($installedLeft) {
        if (-not $detail) { $detail = ' - still installed after removal' }
        Add-WbkLog ('[ERR] ' + $label + $detail)
        return 'ERR'
    }

    if ($RemoveProvisioned -and $script:IsAdmin -and $provLeft) {
        Add-WbkLog ('[WARN] ' + $label + ' is gone for the requested users, but the provisioned package is still present' + $detail)
        return 'WARN'
    }

    if ((-not $RemoveProvisioned) -and $provLeft -and ($fullNames.Count -eq 0)) {
        Add-WbkLog ('[WARN] ' + $label + ' is only provisioned. Enable provisioned removal to remove it.')
        return 'WARN'
    }

    if ($notes.Count -gt 0 -and $fullNames.Count -gt 0) {
        # Removal reported an error, but the package is no longer registered for the requested users.
        Add-WbkLog ('[WARN] ' + $label + ' is no longer installed, but Windows reported: ' + $detail.TrimStart(' ', '-'))
        return 'WARN'
    }

    if ((-not $AllUsers) -and $script:IsAdmin -and (Test-WbkStillInstalled -App $App -AllUsers $true)) {
        Add-WbkLog ('[WARN] ' + $label + ' was removed for the current user, but it is still installed for other users. Enable Remove for all users to remove those copies.')
        return 'WARN'
    }

    $extra = ''
    if ($RemoveProvisioned -and $script:IsAdmin -and $App.IsProvisioned) { $extra = ', provisioned package removed' }
    if ($AllUsers -and $script:IsAdmin) { $extra = $extra + ', all users' }
    Add-WbkLog ('[OK] Removed ' + $label + $extra)
    return 'OK'
}

function Invoke-WbkKill {
    if ($script:Busy) { return }
    $selected = Get-WbkSelectedApps
    if ($null -eq $selected -or $selected.Count -eq 0) {
        [void][System.Windows.MessageBox]::Show($script:Window, 'Select at least one app first.', 'Windows Bloat Killer', 'OK', 'Information')
        return
    }

    $lines = New-Object System.Collections.Generic.List[string]
    $limit = 18
    $i = 0
    foreach ($app in $selected) {
        if ($i -ge $limit) { break }
        [void]$lines.Add(' - ' + $app.FriendlyName)
        $i++
    }
    if ($selected.Count -gt $limit) {
        [void]$lines.Add(' - and ' + ($selected.Count - $limit) + ' more')
    }

    $scope = 'your user account'
    if ($script:Ui.ChkAllUsers.IsChecked -and $script:IsAdmin) { $scope = 'all user accounts' }
    $provNote = ''
    if ($script:Ui.ChkProvisioned.IsChecked -and $script:IsAdmin) {
        $provNote = [Environment]::NewLine + 'Provisioned copies will also be removed so new users do not get these apps.'
    }
    $otherUserNote = ''
    if ($script:IsAdmin -and (-not ($script:Ui.ChkAllUsers.IsChecked))) {
        $otherSelected = $false
        foreach ($app in $selected) {
            if ($app.Status -eq 'Other Users') { $otherSelected = $true }
        }
        if ($otherSelected) {
            $otherUserNote = [Environment]::NewLine + 'Some selected apps are installed for other users, not this account. Enable Remove for all users to remove those copies.'
        }
    }

    $message = 'Remove ' + $selected.Count + ' selected app(s) for ' + $scope + '?' + [Environment]::NewLine + [Environment]::NewLine + ($lines -join [Environment]::NewLine) + $provNote + $otherUserNote + [Environment]::NewLine + [Environment]::NewLine + 'This cannot be undone from this tool. You can reinstall apps later from the Microsoft Store.'
    $answer = [System.Windows.MessageBox]::Show($script:Window, $message, 'Confirm removal', 'YesNo', 'Warning')
    if ($answer -ne [System.Windows.MessageBoxResult]::Yes) {
        Add-WbkLog '[WARN] Removal cancelled.'
        return
    }

    $allUsers = [bool]($script:Ui.ChkAllUsers.IsChecked -and $script:IsAdmin)
    $removeProv = [bool]($script:Ui.ChkProvisioned.IsChecked -and $script:IsAdmin)

    $script:AbortWork = $false
    Set-WbkBusy $true
    $script:Ui.Progress.Minimum = 0
    $script:Ui.Progress.Maximum = $selected.Count
    $script:Ui.Progress.Value = 0
    $ok = 0
    $warn = 0
    $err = 0
    $index = 0

    Add-WbkLog ('Starting removal of ' + $selected.Count + ' app(s).')
    try {
        foreach ($app in $selected) {
            if ($script:AbortWork) { break }
            $index++
            Set-WbkStatus ('Removing ' + $index + ' of ' + $selected.Count + ': ' + $app.FriendlyName)
            Invoke-WbkUiPump
            if ($script:AbortWork) { break }
            try {
                $result = Remove-WbkApp -App $app -AllUsers $allUsers -RemoveProvisioned $removeProv
            } catch {
                $result = 'ERR'
                Add-WbkLog ('[ERR] ' + $app.FriendlyName + ' (' + $app.PackageName + ') - ' + $_.Exception.Message)
            }
            if ($result -eq 'OK') { $ok++ }
            elseif ($result -eq 'WARN') { $warn++ }
            else { $err++ }
            if (Test-WbkUiReady) { $script:Ui.Progress.Value = $index }
            Invoke-WbkUiPump
        }

        if ($script:AbortWork) { return }

        $summary = 'Done. OK: ' + $ok + '  WARN: ' + $warn + '  ERR: ' + $err
        Add-WbkLog $summary
        try {
            Update-WbkScan
        } catch {
            Add-WbkLog ('[ERR] Refresh after removal failed: ' + $_.Exception.Message)
        }
        Set-WbkStatus $summary
    } finally {
        Set-WbkBusy $false
    }
}

if ($script:IsAdmin) {
    $script:Ui.AdminBadge.Background = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#14532D'))
    $script:Ui.AdminBadgeText.Text = 'Administrator'
    $script:Ui.AdminBadgeText.Foreground = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#86EFAC'))
    $script:Ui.AdminWarning.Visibility = 'Collapsed'
    $script:Ui.ChkProvisioned.IsEnabled = $true
    $script:Ui.ChkProvisioned.IsChecked = $true
    $script:Ui.ChkAllUsers.IsEnabled = $true
    $script:Ui.ChkAllUsers.IsChecked = $false
} else {
    $script:Ui.AdminBadge.Background = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#3B2A12'))
    $script:Ui.AdminBadgeText.Text = 'Not Administrator'
    $script:Ui.AdminBadgeText.Foreground = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#FCD34D'))
    $script:Ui.AdminWarning.Visibility = 'Visible'
    $script:Ui.ChkProvisioned.IsEnabled = $false
    $script:Ui.ChkProvisioned.IsChecked = $false
    $script:Ui.ChkProvisioned.ToolTip = 'Run PowerShell as Administrator to remove provisioned packages.'
    $script:Ui.ChkAllUsers.IsEnabled = $false
    $script:Ui.ChkAllUsers.IsChecked = $false
    $script:Ui.ChkAllUsers.ToolTip = 'Run PowerShell as Administrator to remove apps for all users.'
}

$script:Ui.SearchBox.Add_TextChanged({
    if ($script:Busy) { return }
    try {
        $script:SearchText = [string]$script:Ui.SearchBox.Text
        Update-WbkVisibleList
    } catch { }
})

$script:Ui.ViewInstalled.Add_Click({ if (-not $script:Busy) { Set-WbkViewMode 'Installed' } })
$script:Ui.ViewAllMicrosoft.Add_Click({ if (-not $script:Busy) { Set-WbkViewMode 'AllMicrosoft' } })

$script:Ui.TabAll.Add_Click({ if ($script:Busy) { return }; $script:CategoryFilter = 'All'; Set-WbkTabVisual; Update-WbkVisibleList })
$script:Ui.TabRecommended.Add_Click({ if ($script:Busy) { return }; $script:CategoryFilter = 'Recommended Bloat'; Set-WbkTabVisual; Update-WbkVisibleList })
$script:Ui.TabMicrosoft.Add_Click({ if ($script:Busy) { return }; $script:CategoryFilter = 'Microsoft Apps'; Set-WbkTabVisual; Update-WbkVisibleList })
$script:Ui.TabOther.Add_Click({ if ($script:Busy) { return }; $script:CategoryFilter = 'Other Store Apps'; Set-WbkTabVisual; Update-WbkVisibleList })

$script:Ui.BtnSelectRecommended.Add_Click({
    if ($script:Busy) { return }
    foreach ($app in $script:AllApps) {
        if (($app.Category -eq 'Recommended Bloat') -and (Test-WbkCanSelect $app)) { $app.IsSelected = $true }
    }
    Update-WbkSelectedCount
})

$script:Ui.BtnSelectVisible.Add_Click({
    if ($script:Busy) { return }
    foreach ($app in $script:VisibleApps) {
        if (Test-WbkCanSelect $app) { $app.IsSelected = $true }
    }
    Update-WbkSelectedCount
})

$script:Ui.BtnClearSelection.Add_Click({
    if ($script:Busy) { return }
    foreach ($app in $script:AllApps) { $app.IsSelected = $false }
    Update-WbkSelectedCount
})

$script:Ui.BtnRefresh.Add_Click({
    if ($script:Busy) { return }
    try {
        Update-WbkScan
    } catch {
        Add-WbkLog ('[ERR] Refresh failed: ' + $_.Exception.Message)
        Set-WbkStatus 'Scan failed.'
    }
})

$script:Ui.BtnKill.Add_Click({
    try {
        Invoke-WbkKill
    } catch {
        Set-WbkBusy $false
        Add-WbkLog ('[ERR] Removal failed: ' + $_.Exception.Message)
        Set-WbkStatus 'Removal failed.'
    }
})

$script:Ui.BtnToggleLog.Add_Click({
    if ($script:Ui.LogPanel.Visibility -eq [System.Windows.Visibility]::Visible) {
        $script:Ui.LogPanel.Visibility = [System.Windows.Visibility]::Collapsed
        $script:Ui.BtnToggleLog.Content = 'Show Log'
    } else {
        $script:Ui.LogPanel.Visibility = [System.Windows.Visibility]::Visible
        $script:Ui.BtnToggleLog.Content = 'Hide Log'
    }
})

$script:Ui.AppList.AddHandler(
    [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,
    [System.Windows.RoutedEventHandler]{
        param($sender, $e)
        Update-WbkSelectedCount
    }
)

$script:Window.Add_Closing({
    param($sender, $e)
    if ($script:Busy) {
        $answer = [System.Windows.MessageBox]::Show($script:Window, 'A scan or removal is still running. Close anyway?', 'Windows Bloat Killer', 'YesNo', 'Warning')
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) {
            $e.Cancel = $true
        } else {
            $script:AbortWork = $true
        }
    }
})

Set-WbkTabVisual
Set-WbkViewVisual
Add-WbkLog 'Windows Bloat Killer started.'
if ($script:IsAdmin) {
    Add-WbkLog '[OK] Running as Administrator. Provisioned and all-user removal are available.'
} else {
    Add-WbkLog '[WARN] Not running as Administrator. Current-user uninstall still works.'
}

$script:Window.Add_ContentRendered({
    try {
        Update-WbkScan
    } catch {
        Add-WbkLog ('[ERR] Scan failed: ' + $_.Exception.Message)
        Set-WbkStatus 'Scan failed.'
    }
})

try {
    [void]$script:Window.ShowDialog()
} catch {
    Write-WbkHost ('Windows Bloat Killer could not open its window: ' + $_.Exception.Message)
} finally {
    $ErrorActionPreference = $wbkPrevEap
}
