Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$Backend = Join-Path $ProjectRoot 'backend'
$Desktop = Join-Path $ProjectRoot 'desktop'
$VirtualEnvironment = Join-Path $Backend '.venv'
$Python = Join-Path $VirtualEnvironment 'Scripts\python.exe'
$Pip = Join-Path $VirtualEnvironment 'Scripts\pip.exe'
$NodeModules = Join-Path $Desktop 'node_modules'
$EnvironmentFile = Join-Path $Backend '.env'
$EnvironmentExample = Join-Path $Backend '.env.example'

if (-not (Test-Path -LiteralPath $EnvironmentFile) -and (Test-Path -LiteralPath $EnvironmentExample)) {
  Copy-Item -LiteralPath $EnvironmentExample -Destination $EnvironmentFile
  Write-Host '[KoreAgent Next] Created backend\.env from .env.example. You may configure the model in the app or edit this file.'
}

function Invoke-CheckedCommand {
  param(
    [Parameter(Mandatory = $true)][string]$FilePath,
    [Parameter(Mandatory = $true)][string[]]$Arguments,
    [Parameter(Mandatory = $true)][string]$FailureMessage
  )

  & $FilePath @Arguments
  if ($LASTEXITCODE -ne 0) {
    throw "$FailureMessage (exit code: $LASTEXITCODE)"
  }
}

$PyLauncher = Get-Command 'py.exe' -ErrorAction SilentlyContinue
if (-not $PyLauncher) {
  throw 'Python launcher (py.exe) was not found. Install Python 3.12 and enable the Python launcher.'
}

if (-not (Test-Path -LiteralPath $Python) -or -not (Test-Path -LiteralPath $Pip)) {
  if (Test-Path -LiteralPath $VirtualEnvironment) {
    Write-Host '[KoreAgent Next] Removing the incomplete Python environment...'
    try {
      Remove-Item -LiteralPath $VirtualEnvironment -Recurse -Force
    } catch {
      throw "Cannot remove the incomplete Python environment. Close programs using this project and run this script again. Details: $($_.Exception.Message)"
    }
  }

  Write-Host '[KoreAgent Next] Creating the Python 3.12 environment...'
  Invoke-CheckedCommand -FilePath $PyLauncher.Source `
    -Arguments @('-3.12', '-m', 'venv', $VirtualEnvironment) `
    -FailureMessage 'Failed to create the Python virtual environment.'

  if (-not (Test-Path -LiteralPath $Python) -or -not (Test-Path -LiteralPath $Pip)) {
    throw 'Python reported success, but the virtual environment is incomplete. Repair or reinstall Python 3.12 and try again.'
  }
}

# Check for dependencies without importing missing modules: Windows PowerShell 5
# treats a Python traceback on stderr as a terminating error under Stop.
& $Python -c "import importlib.util, sys; sys.exit(not all(importlib.util.find_spec(name) for name in ('fastapi', 'uvicorn')))"
$BackendDependenciesReady = $LASTEXITCODE -eq 0
if (-not $BackendDependenciesReady) {
  Write-Host '[KoreAgent Next] Installing backend dependencies...'
  Invoke-CheckedCommand -FilePath $Python `
    -Arguments @('-m', 'pip', 'install', '-r', (Join-Path $Backend 'requirements.txt')) `
    -FailureMessage 'Failed to install backend dependencies.'
}

$NpmCommand = Get-Command 'npm.cmd' -ErrorAction SilentlyContinue
if (-not $NpmCommand) {
  throw 'npm.cmd was not found. Install Node.js 20 or newer and reopen PowerShell.'
}

$RequiredDesktopFiles = @(
  (Join-Path $NodeModules '.bin\concurrently.cmd'),
  (Join-Path $NodeModules '.bin\vite.cmd'),
  (Join-Path $NodeModules 'electron\dist\electron.exe')
)
$DesktopDependenciesReady = $true
foreach ($RequiredFile in $RequiredDesktopFiles) {
  if (-not (Test-Path -LiteralPath $RequiredFile)) {
    $DesktopDependenciesReady = $false
    break
  }
}

if (-not $DesktopDependenciesReady) {
  Write-Host '[KoreAgent Next] Desktop dependencies are missing or incomplete.'
  if (Test-Path -LiteralPath $NodeModules) {
    Write-Host '[KoreAgent Next] Removing the incomplete node_modules directory...'
    try {
      Remove-Item -LiteralPath $NodeModules -Recurse -Force
    } catch {
      throw "Cannot remove the incomplete node_modules directory. Close Electron, Node.js, editors, and terminals using this project, then run this script again. Details: $($_.Exception.Message)"
    }
  }

  $PreviousElectronMirror = $env:ELECTRON_MIRROR
  if ([string]::IsNullOrWhiteSpace($PreviousElectronMirror)) {
    $env:ELECTRON_MIRROR = 'https://npmmirror.com/mirrors/electron/'
    Write-Host '[KoreAgent Next] Using the Electron download mirror for this installation.'
  }

  try {
    Invoke-CheckedCommand -FilePath $NpmCommand.Source `
      -Arguments @('--prefix', $Desktop, 'ci', '--no-audit', '--no-fund') `
      -FailureMessage 'Failed to install desktop dependencies. Check the network connection and run the script again.'
  } finally {
    if ([string]::IsNullOrWhiteSpace($PreviousElectronMirror)) {
      Remove-Item Env:\ELECTRON_MIRROR -ErrorAction SilentlyContinue
    } else {
      $env:ELECTRON_MIRROR = $PreviousElectronMirror
    }
  }

  foreach ($RequiredFile in $RequiredDesktopFiles) {
    if (-not (Test-Path -LiteralPath $RequiredFile)) {
      throw "Desktop dependency installation completed but a required file is still missing: $RequiredFile"
    }
  }
}

Write-Host '[KoreAgent Next] Starting backend and desktop application...'
$HostPort = if ($env:KORENEXT_PORT) { [int]$env:KORENEXT_PORT } else { 8765 }
# If the port is taken the backend exits inside a hidden window and the UI then talks to
# a different service (for example a Docker container), which surfaces as a WebSocket 403
# or "Host not connected". Fail early instead of leaving that to guesswork.
$PortInUse = Get-NetTCPConnection -State Listen -LocalPort $HostPort -ErrorAction SilentlyContinue | Select-Object -First 1
if ($PortInUse) {
  $PortOwner = Get-Process -Id $PortInUse.OwningProcess -ErrorAction SilentlyContinue
  $PortOwnerName = if ($PortOwner) { $PortOwner.ProcessName } else { 'another process' }
  throw "Port $HostPort is already in use by $PortOwnerName (PID $($PortInUse.OwningProcess)). Stop it first (for Docker: docker compose down), or start with `$env:KORENEXT_PORT set to another port."
}
$HostProcess = Start-Process -FilePath $Python `
  -ArgumentList '-m', 'kore_next.server' `
  -WorkingDirectory $Backend `
  -WindowStyle Hidden `
  -PassThru

try {
  # The backend runs in a hidden window, so confirm it is actually serving before starting the UI.
  $BackendReady = $false
  for ($Attempt = 0; $Attempt -lt 60; $Attempt++) {
    if ($HostProcess.HasExited) { break }
    Start-Sleep -Milliseconds 250
    try {
      $Health = Invoke-WebRequest -Uri "http://127.0.0.1:$HostPort/health" -UseBasicParsing -TimeoutSec 2
      if ($Health.StatusCode -eq 200) { $BackendReady = $true; break }
    } catch {
      # Not listening yet; keep polling.
    }
  }
  if (-not $BackendReady) {
    throw "The backend did not become ready at http://127.0.0.1:$HostPort/health. Run '$Python -m kore_next.server' in a terminal to see the startup error."
  }
  Write-Host "[KoreAgent Next] Backend ready at http://127.0.0.1:$HostPort"
  Invoke-CheckedCommand -FilePath $NpmCommand.Source `
    -Arguments @('--prefix', $Desktop, 'run', 'electron:dev') `
    -FailureMessage 'The desktop application exited with an error.'
} finally {
  if (-not $HostProcess.HasExited) {
    Stop-Process -Id $HostProcess.Id -ErrorAction SilentlyContinue
  }
}
