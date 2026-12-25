<div align="center">
  <img src="../macos/Resources/AppIcon.png" alt="FAME OneWire Windows Icon" width="96" />
  <h1>FAME OneWire — Windows</h1>
  <p><strong>Native Windows x64 application built with C# / .NET 10 LTS and Avalonia UI, powered by Maxim's official 1-Wire TMEX driver (<code>IBFS64.dll</code>).</strong></p>

  <p>
    <a href="https://github.com/geogkikas/FAME-OneWire/actions/workflows/ci-windows.yml"><img src="https://github.com/geogkikas/FAME-OneWire/actions/workflows/ci-windows.yml/badge.svg" alt="CI — Windows" /></a>
    <img src="https://img.shields.io/badge/platform-Windows%2010%2F11%20(x64)-0078D4?style=flat-square&logo=windows&logoColor=white" alt="Windows 10/11 x64" />
    <img src="https://img.shields.io/badge/.NET-10.0%20LTS-512BD4?style=flat-square&logo=dotnet&logoColor=white" alt=".NET 10 LTS" />
    <img src="https://img.shields.io/badge/UI-Avalonia%2011-8B44AC?style=flat-square" alt="Avalonia 11" />
  </p>
</div>

---

## Driver Coexistence (`IBFS64.dll`)

> [!IMPORTANT]
> **Plug-and-Play Alongside OneWireViewer:** Unlike `libusb` / WinUSB tools that require replacing the Windows driver with Zadig, **FAME OneWire** calls Analog Devices / Maxim's official 64-bit 1-Wire Drivers (`IBFS64.dll`) directly. Both **OneWireViewer** and **FAME OneWire** work on the same machine with zero driver conflicts.

1. Install the official **[Analog Devices / Maxim 1-Wire Drivers (x64)](https://www.analog.com/en/resources/evaluation-hardware-and-software/1-wire-sdks/download-1wire-ibutton-drivers.html)** (included with OneWireViewer or downloadable standalone).
2. Plug in your **DS9490R#** USB adapter and seat one supported iButton on the probe.

## Installation

### Option 1: 1-Command Prebuilt Installer (Recommended)

> [!NOTE]
> Downloads the latest verified release from **[GitHub Releases](https://github.com/geogkikas/FAME-OneWire/releases)** — **no Git, no .NET 10 SDK, and no Administrator rights required**. If `IBFS64.dll` is not installed yet, it automatically opens the official Analog Devices driver download page.

Run in **PowerShell**:

```powershell
irm https://raw.githubusercontent.com/geogkikas/FAME-OneWire/main/windows/scripts/install.ps1 | iex
```

Future updates install automatically with 1 click via the in-app **Update & Restart** banner (SHA-256 verified) or **Device Menu → Check for Updates…**.

### Option 2: Build from Source

Requires **Git** and the **[.NET 10 SDK (LTS)](https://dotnet.microsoft.com/download/dotnet/10.0)** (no Administrator prompt needed).

<details>
<summary><strong>One-Command Source Install (PowerShell)</strong></summary>

```powershell
& {
  $ErrorActionPreference = "Stop"
  $tmp = Join-Path $env:TEMP ("fame-onewire-" + [guid]::NewGuid().ToString("N").Substring(0,8))
  $installDir = Join-Path $env:LOCALAPPDATA "Programs\FAME OneWire"
  try {
    git clone --depth 1 --branch main https://github.com/geogkikas/FAME-OneWire.git "$tmp\repo"
    if ($LASTEXITCODE -ne 0) { throw "git clone failed" }
    New-Item -ItemType Directory -Force -Path $installDir | Out-Null
    dotnet publish "$tmp\repo\windows\src\FAMEOneWire.App\FAMEOneWire.App.csproj" -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o "$installDir"
    if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed" }
    $wsh = New-Object -ComObject WScript.Shell
    foreach ($dir in @([Environment]::GetFolderPath("Desktop"), (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"))) {
      $lnk = $wsh.CreateShortcut((Join-Path $dir "FAME OneWire.lnk"))
      $lnk.TargetPath = Join-Path $installDir "FAMEOneWire.exe"
      $lnk.WorkingDirectory = $installDir
      $lnk.IconLocation = "$(Join-Path $installDir 'FAMEOneWire.exe'),0"
      $lnk.Save()
    }
    Write-Host "Installed to $installDir (Desktop & Start Menu shortcuts created)."
  } finally {
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
  }
}
```

</details>

## Architecture & Layout

```text
windows/
├── FAMEOneWire.sln
├── src/
│   ├── FAMEOneWire.Core/        # IOneWireTransport, TmexNative (IBFS64.dll), CRC, DS1923/DS1921/DS1925 drivers, calibration, CSV & XLSX export
│   └── FAMEOneWire.App/         # Avalonia 11 MVVM desktop app, ScottPlot 5 dual-axis charts, Mission & Download/Restart dialogs
└── tests/
    └── FAMEOneWire.Core.Tests/  # xUnit protocol, calibration, analytics & driver tests (SimulatedThermochronTransport)
```

## Development

Run tests and launch locally:

```powershell
cd windows
dotnet test FAMEOneWire.sln
dotnet run --project src/FAMEOneWire.App/FAMEOneWire.App.csproj
```

> [!NOTE]
> Debug builds expose a **Simulator** dropdown in the top bar to test all 8 iButton models (`DS1923`, `DS1922L/T/E`, `DS1921G/H/Z`, `DS1925`) without physical hardware. Release builds hide all simulator UI.

## Troubleshooting

- **`IBFS64.dll` not found:** Download and install the 64-bit **[Analog Devices / Maxim 1-Wire Drivers](https://www.analog.com/en/resources/evaluation-hardware-and-software/1-wire-sdks/download-1wire-ibutton-drivers.html)** package.
- **Port in use / Adapter not detected:** Do not poll the same DS9490R# port simultaneously in both OneWireViewer and FAME OneWire — close one app before connecting in the other.
