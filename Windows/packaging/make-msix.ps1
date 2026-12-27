<#
.SYNOPSIS
  Packs the app folder made by "gradlew createDistributable" into an MSIX for the Microsoft Store.
.DESCRIPTION
  The package is not signed: the Store signs it after certification.
  Needs the Windows SDK (makeappx.exe and makepri.exe).
.EXAMPLE
  .\packaging\make-msix.ps1 -IdentityName "12345PICAD.SecureCardWallet" -Publisher "CN=..." -PublisherDisplayName "PICAD PVT LTD"
.EXAMPLE
  .\packaging\make-msix.ps1 -TestSign
  Makes a copy signed with a self-signed certificate instead, to install on your own PC. See INSTALL.txt.
#>
[CmdletBinding()]
param(
    # The folder with SecureCardWallet.exe, app and runtime.
    [string]$AppFolder,
    # These three come from Partner Center > Product management > Product identity.
    [string]$IdentityName = 'PLACEHOLDER.SecureCardWallet',
    [string]$Publisher = 'CN=00000000-0000-0000-0000-000000000000',
    [string]$PublisherDisplayName = 'PICAD PVT LTD',
    # Four parts. The Store needs the last one to be 0, such as 1.1.0.0. Default: APP_VERSION, or appVersion in build.gradle.kts, plus ".0".
    # With -TestSign the default ends in the hours since December 1, 2026, so a newer copy installs over an older one.
    # Without that, Windows asks to remove the old copy first, which deletes its vault.
    [string]$Version,
    # The .msix file to write. Default: build\msix\SecureCardWallet_<version>_x64.msix
    [string]$Output,
    # For a developer's own PC only. Never upload the signed copy to the Store.
    [switch]$TestSign
)

Set-StrictMode -Version 3
$ErrorActionPreference = 'Stop'

function Invoke-Tool([string]$Path, [string[]]$Arguments) {
    & $Path @Arguments | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$(Split-Path $Path -Leaf) failed with exit code $LASTEXITCODE. See its output above." }
}

function Resolve-FullPath([string]$Path) {
    return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
}

# The newest SDK that has every tool we need.
function Find-SdkFolder([string[]]$Tools) {
    $roots = @("${env:ProgramFiles(x86)}\Windows Kits\10")
    $key = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots'
    if (Test-Path $key) {
        $kits = Get-ItemProperty $key
        if ($kits.PSObject.Properties['KitsRoot10']) { $roots += $kits.KitsRoot10 }
    }
    $found = $roots | ForEach-Object { Join-Path $_ 'bin' } | Where-Object { Test-Path $_ } |
        ForEach-Object { Get-ChildItem $_ -Directory } |
        Where-Object { $_.Name -match '^10\.\d+\.\d+\.\d+$' } |
        Sort-Object { [version]$_.Name } -Descending |
        ForEach-Object { Join-Path $_.FullName 'x64' } |
        Where-Object { $dir = $_; -not ($Tools | Where-Object { -not (Test-Path (Join-Path $dir $_)) }) } |
        Select-Object -First 1
    if (-not $found) { throw "Windows SDK not found. Install it with these tools: $($Tools -join ', ')." }
    return $found
}

$projectDir = Split-Path $PSScriptRoot -Parent
$workDir = Join-Path $projectDir 'build\msix'

# --- Check the values ---
if (-not $AppFolder) { $AppFolder = Join-Path $projectDir 'build\compose\binaries\main\app\SecureCardWallet' }
$AppFolder = Resolve-FullPath $AppFolder
foreach ($item in 'SecureCardWallet.exe', 'app', 'runtime') {
    if (-not (Test-Path -LiteralPath (Join-Path $AppFolder $item))) {
        throw "'$item' is missing from $AppFolder. Run the createDistributable Gradle task first."
    }
}

if (-not $Version) {
    $base = $env:APP_VERSION
    if (-not $base) {
        $match = Select-String -Path (Join-Path $projectDir 'build.gradle.kts') -Pattern '^val appVersion = .*"(\d+\.\d+\.\d+)"' | Select-Object -First 1
        if (-not $match) { throw 'Could not read appVersion from build.gradle.kts. Pass -Version.' }
        $base = $match.Matches[0].Groups[1].Value
    }
    $build = if ($TestSign) { [int][Math]::Floor(([DateTime]::UtcNow - [DateTime]'2026-12-01').TotalHours) } else { 0 }
    $Version = "$base.$build"
}
if ($Version -notmatch '^[1-9]\d{0,4}(\.(0|[1-9]\d{0,4})){3}$' -or ($Version.Split('.') | Where-Object { [int]$_ -gt 65535 })) {
    throw "Version '$Version' is not valid. Use four numbers up to 65535, where the first isn't 0, for example 1.1.0.0."
}
if (-not $TestSign -and $Version -notlike '*.0') { throw "Version '$Version' must end in .0 for the Store." }
if ($IdentityName -notmatch '^[A-Za-z0-9.\-]{3,50}$') { throw "IdentityName '$IdentityName' must be 3 to 50 letters, digits, dots or dashes." }
if ($Publisher -notmatch '^CN=.') { throw "Publisher '$Publisher' must start with CN=, as shown in Partner Center." }
if ([string]::IsNullOrWhiteSpace($PublisherDisplayName)) { throw 'PublisherDisplayName is empty.' }
if ($IdentityName -like 'PLACEHOLDER*' -or $Publisher -like 'CN=00000000-*') {
    Write-Warning 'Using placeholder identity values. The Store will reject this package.'
}

if (-not $Output) { $Output = Join-Path $workDir "SecureCardWallet_${Version}_x64.msix" }
$Output = Resolve-FullPath $Output
if ([IO.Path]::GetExtension($Output) -ne '.msix') { throw "Output must be a .msix file: $Output" }

$tools = @('makeappx.exe', 'makepri.exe')
if ($TestSign) { $tools += 'signtool.exe' }
$sdk = Find-SdkFolder $tools
Write-Host "Windows SDK tools: $sdk"

# --- Lay out the package ---
$staging = Join-Path $workDir 'staging'
$priRoot = Join-Path $workDir 'pri'
foreach ($dir in $staging, $priRoot) {
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    New-Item -ItemType Directory -Path $dir | Out-Null
}
New-Item -ItemType Directory -Force -Path (Split-Path $Output -Parent) | Out-Null

$manifest = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'AppxManifest.xml'))
$values = @{
    '{{IDENTITY_NAME}}'          = $IdentityName
    '{{PUBLISHER}}'              = $Publisher
    '{{PUBLISHER_DISPLAY_NAME}}' = $PublisherDisplayName
    '{{VERSION}}'                = $Version
}
foreach ($name in $values.Keys) {
    if (-not $manifest.Contains($name)) { throw "AppxManifest.xml has no $name placeholder." }
    $manifest = $manifest.Replace($name, [Security.SecurityElement]::Escape($values[$name]))
}
[void][xml]$manifest   # stops here if the result isn't well-formed XML

# makepri indexes everything it sees, so give it only the manifest and the images.
[IO.File]::WriteAllText((Join-Path $priRoot 'AppxManifest.xml'), $manifest, (New-Object Text.UTF8Encoding $false))
$assets = New-Item -ItemType Directory -Path (Join-Path $priRoot 'Assets')
Copy-Item -Path (Join-Path $PSScriptRoot 'assets\*.png') -Destination $assets.FullName

Copy-Item -Path (Join-Path $AppFolder '*') -Destination $staging -Recurse -Force
Copy-Item -Path (Join-Path $priRoot '*') -Destination $staging -Recurse -Force

# --- Index the images, so Windows picks the right size ---
$priConfig = Join-Path $workDir 'priconfig.xml'
Invoke-Tool (Join-Path $sdk 'makepri.exe') @('createconfig', '/cf', $priConfig, '/dq', 'lang-en-US', '/pv', '10.0.0', '/o')
# Without this, makepri puts the large images in separate files meant for resource packages, which a single .msix ignores.
$config = New-Object Xml.XmlDocument
$config.Load($priConfig)
foreach ($node in @($config.SelectNodes('/resources/packaging'))) { [void]$node.ParentNode.RemoveChild($node) }
$config.Save($priConfig)
Invoke-Tool (Join-Path $sdk 'makepri.exe') @('new', '/pr', $priRoot, '/cf', $priConfig, '/mn', (Join-Path $priRoot 'AppxManifest.xml'), '/of', (Join-Path $staging 'resources.pri'), '/o')

# --- Pack ---
Invoke-Tool (Join-Path $sdk 'makeappx.exe') @('pack', '/d', $staging, '/p', $Output, '/o')
if (-not (Test-Path -LiteralPath $Output)) { throw "makeappx.exe reported success but $Output is missing." }
if (-not $TestSign) { Write-Host "Unsigned package for the Store: $Output" }

# --- Signed copy for our own PCs ---
if ($TestSign) {
    $friendlyName = 'Secure Card Wallet local test'
    $cert = Get-ChildItem Cert:\CurrentUser\My |
        Where-Object { $_.FriendlyName -eq $friendlyName -and $_.Subject -eq $Publisher -and $_.HasPrivateKey -and $_.NotAfter -gt (Get-Date).AddDays(1) } |
        Select-Object -First 1
    if (-not $cert) {
        # Windows won't install the copy once its certificate has expired, so it lasts long.
        $cert = New-SelfSignedCertificate -Type Custom -Subject $Publisher -FriendlyName $friendlyName `
            -NotAfter (Get-Date).AddYears(20) -KeyUsage DigitalSignature -KeyExportPolicy NonExportable -CertStoreLocation 'Cert:\CurrentUser\My' `
            -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
    }
    $testPackage = [IO.Path]::ChangeExtension($Output, $null).TrimEnd('.') + '-test.msix'
    Move-Item -LiteralPath $Output -Destination $testPackage -Force
    Invoke-Tool (Join-Path $sdk 'signtool.exe') @('sign', '/fd', 'SHA256', '/s', 'My', '/sha1', $cert.Thumbprint, $testPackage)
    $cerFile = Join-Path $workDir 'test-certificate.cer'   # public part only
    Export-Certificate -Cert $cert -FilePath $cerFile | Out-Null
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'INSTALL.txt') -Destination $workDir -Force

    Write-Host @"

Test package: $testPackage
To install it, trust the certificate once, in PowerShell run as administrator:
  Import-Certificate -FilePath "$cerFile" -CertStoreLocation Cert:\LocalMachine\TrustedPeople
Then:
  Add-AppxPackage "$testPackage"
When you finish testing, remove the certificate, as administrator:
  Remove-Item Cert:\LocalMachine\TrustedPeople\$($cert.Thumbprint)
  Remove-Item Cert:\CurrentUser\My\$($cert.Thumbprint)
"@
}
