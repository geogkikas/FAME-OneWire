# FAME OneWire Windows Installer
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$RepoApi = "https://api.github.com/repos/geogkikas/FAME-OneWire/releases"
$DriverPage = "https://www.analog.com/en/resources/evaluation-hardware-and-software/1-wire-sdks/download-1wire-ibutton-drivers.html"
$InstallDir = Join-Path $env:LOCALAPPDATA "Programs\FAME OneWire"
$TempDir = Join-Path $env:TEMP ("fame-onewire-install-" + [guid]::NewGuid().ToString("N").Substring(0, 8))

try {
    Write-Host "==> Checking latest FAME OneWire release..." -ForegroundColor Cyan
    $headers = @{
        "User-Agent" = "FAME-OneWire"
        "Accept"     = "application/vnd.github+json"
    }
    $releases = Invoke-RestMethod -Uri $RepoApi -Headers $headers -TimeoutSec 20
    $release = $releases | Where-Object {
        -not $_.draft -and -not $_.prerelease -and
        $_.tag_name -notmatch "classic" -and
        $_.tag_name -notmatch "^macos-v" -and
        ($_.assets | Where-Object { $_.name -like "*-Windows-x64.zip" })
    } | Select-Object -First 1

    if (-not $release) {
        throw "No Windows release archive found on GitHub Releases."
    }

    $zipAsset = $release.assets | Where-Object { $_.name -like "*-Windows-x64.zip" } | Select-Object -First 1
    $shaAsset = $release.assets | Where-Object { $_.name -eq "$($zipAsset.name).sha256" } | Select-Object -First 1

    New-Item -ItemType Directory -Force -Path $TempDir | Out-Null
    $zipPath = Join-Path $TempDir $zipAsset.name

    Write-Host "==> Downloading $($zipAsset.name)..." -ForegroundColor Cyan
    Invoke-WebRequest -Uri $zipAsset.browser_download_url -OutFile $zipPath -UseBasicParsing

    if ($shaAsset) {
        Write-Host "==> Verifying SHA-256 checksum..." -ForegroundColor Cyan
        $shaText = (Invoke-WebRequest -Uri $shaAsset.browser_download_url -UseBasicParsing).Content
        $expected = ($shaText -split '\s+')[0].Trim().ToLower()
        if ($expected.Length -eq 64) {
            $actual = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash.ToLower()
            if ($actual -ne $expected) {
                throw "SHA-256 verification failed! Expected $expected, got $actual."
            }
        }
    }

    Write-Host "==> Installing to $InstallDir..." -ForegroundColor Cyan
    $extractDir = Join-Path $TempDir "extracted"
    Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force

    $newExe = Get-ChildItem -Path $extractDir -Recurse -Filter "FAMEOneWire.exe" | Select-Object -First 1
    if (-not $newExe) {
        throw "FAMEOneWire.exe was not found inside the downloaded archive."
    }

    # Close running instance if any so the executable can be overwritten
    Get-Process -Name "FAMEOneWire" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 300

    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    $targetExe = Join-Path $InstallDir "FAMEOneWire.exe"
    Copy-Item -Path $newExe.FullName -Destination $targetExe -Force

    # Create Desktop & Start Menu shortcuts with embedded icon
    $wsh = New-Object -ComObject WScript.Shell
    $shortcutDirs = @(
        [Environment]::GetFolderPath("Desktop"),
        (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs")
    )
    foreach ($dir in $shortcutDirs) {
        $lnk = $wsh.CreateShortcut((Join-Path $dir "FAME OneWire.lnk"))
        $lnk.TargetPath = $targetExe
        $lnk.WorkingDirectory = $InstallDir
        $lnk.IconLocation = "$targetExe,0"
        $lnk.Save()
    }

    Write-Host "[OK] Installed FAME OneWire ($($release.tag_name)) to $InstallDir" -ForegroundColor Green

    # Check for Maxim / Analog Devices 64-bit 1-Wire Drivers (IBFS64.dll)
    $ibfsPath = Join-Path $env:SystemRoot "System32\IBFS64.dll"
    if (Test-Path $ibfsPath) {
        Write-Host "[OK] Maxim 1-Wire Drivers (IBFS64.dll) detected." -ForegroundColor Green
    } else {
        Write-Host ""
        Write-Host "! Maxim 1-Wire Drivers (IBFS64.dll) not found." -ForegroundColor Yellow
        Write-Host "  Opening official Analog Devices download page..." -ForegroundColor Yellow
        Write-Host "  $DriverPage" -ForegroundColor Gray
        Start-Process $DriverPage
    }
}
finally {
    if (Test-Path $TempDir) {
        Remove-Item -Recurse -Force $TempDir -ErrorAction SilentlyContinue
    }
}
