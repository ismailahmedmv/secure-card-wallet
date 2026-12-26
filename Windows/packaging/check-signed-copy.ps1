<#
.SYNOPSIS
  Installs the signed copy made by "make-msix.ps1 -TestSign", opens it, checks that it runs, and removes it again.
  Also deletes the private key it was signed with.
.DESCRIPTION
  Made for GitHub's throwaway machines. Needs Windows PowerShell as administrator. It stops if the app is already installed,
  because removing the app also deletes its vault.
#>
Set-StrictMode -Version 3
$ErrorActionPreference = 'Stop'

$msixDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'build\msix'
$packages = @(Get-ChildItem (Join-Path $msixDir '*-test.msix'))
if ($packages.Count -ne 1) { throw "Expected one signed copy in $msixDir, found $($packages.Count)." }
$name = ([xml](Get-Content -Raw (Join-Path $msixDir 'staging\AppxManifest.xml'))).Package.Identity.Name
if (Get-AppxPackage -Name $name) { throw "$name is already installed here. Nothing was changed." }

Add-Type -Namespace Scw -Name Display -MemberDefinition '[DllImport("user32.dll")] public static extern bool GetWindowDisplayAffinity(IntPtr window, out uint affinity);'
$hiddenFromCapture = 0x11   # WDA_EXCLUDEFROMCAPTURE

# The files people download hold only the public part. The private key was needed once, so it goes now.
$certFile = Join-Path $msixDir 'test-certificate.cer'
if ((New-Object Security.Cryptography.X509Certificates.X509Certificate2 $certFile).HasPrivateKey) { throw "$certFile holds the private key." }
$signature = Get-AuthenticodeSignature $packages[0].FullName
$thumbprint = $signature.SignerCertificate.Thumbprint
$key = Get-Item "Cert:\CurrentUser\My\$thumbprint"
if (-not $key.HasPrivateKey) { throw 'The signing certificate was not found on this machine.' }
Remove-Item $key.PSPath -DeleteKey
if (Test-Path "Cert:\CurrentUser\My\$thumbprint") { throw 'The signing key is still on this machine.' }
$expires = $signature.SignerCertificate.NotAfter
if ($expires -lt (Get-Date).AddYears(19)) { throw "The certificate ends on $expires. The copy can't be installed after that." }
Write-Host "Signed by $($signature.SignerCertificate.Subject) until $($expires.ToString('yyyy-MM-dd')). Private key deleted."

$cert = Import-Certificate -FilePath $certFile -CertStoreLocation Cert:\LocalMachine\TrustedPeople
try {
    Add-AppxPackage -Path $packages[0].FullName
    $package = Get-AppxPackage -Name $name
    Write-Host "Installed $($package.PackageFullName), signature: $($package.SignatureKind)"
    Start-Process "shell:AppsFolder\$($package.PackageFamilyName)!App"

    # Only the real window is hidden from screenshots. An error message has the same title but isn't.
    $app = $null; $affinity = [uint32]0; $deadline = (Get-Date).AddSeconds(90)
    while ($affinity -ne $hiddenFromCapture) {
        if ((Get-Date) -gt $deadline) {
            Get-Process SecureCardWallet -ErrorAction SilentlyContinue | Format-Table Id, MainWindowHandle, MainWindowTitle | Out-Host
            throw 'The app window did not open, or it is not hidden from screenshots.'
        }
        Start-Sleep -Seconds 1
        $app = Get-Process SecureCardWallet -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
        if ($app) { [void][Scw.Display]::GetWindowDisplayAffinity($app.MainWindowHandle, [ref]$affinity) }
    }
    Write-Host "Open: '$($app.MainWindowTitle)', hidden from screenshots"

    Start-Sleep -Seconds 10
    $app.Refresh()
    if ($app.HasExited) { throw "The app closed by itself with exit code $($app.ExitCode)." }
    $data = Join-Path $env:LOCALAPPDATA "Packages\$($package.PackageFamilyName)\LocalCache\Local\Secure Card Wallet"
    if (-not (Test-Path $data)) { throw "The app's data isn't in its own package folder: $data" }
    Get-ChildItem $data | Format-Table Name, Length | Out-Host

    [void]$app.CloseMainWindow()
    if (-not $app.WaitForExit(20000)) { throw 'The app did not close.' }
    Write-Host 'Closed normally.'
}
finally {
    Get-Process SecureCardWallet -ErrorAction SilentlyContinue | Stop-Process -Force
    Get-AppxPackage -Name $name | Remove-AppxPackage
    Remove-Item "Cert:\LocalMachine\TrustedPeople\$($cert.Thumbprint)"
}
