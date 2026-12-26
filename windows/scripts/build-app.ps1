param(
    [switch]$SelfContained,
    [switch]$SkipTests,
    [switch]$Zip
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$WinDir = Split-Path -Parent $ScriptDir
$RootDir = Split-Path -Parent $WinDir

function Resolve-DotNetSdk {
    $candidates = @(
        (Join-Path $env:USERPROFILE ".dotnet-sdk8\dotnet.exe"),
        (Join-Path $env:USERPROFILE ".dotnet\dotnet.exe")
    )
    $pathDotnet = Get-Command dotnet -ErrorAction SilentlyContinue
    if ($pathDotnet) {
        $candidates = @($pathDotnet.Source) + $candidates
    }
    foreach ($exe in $candidates) {
        if (-not (Test-Path $exe)) { continue }
        $sdks = & $exe --list-sdks 2>$null
        if ($sdks -and ($sdks | Where-Object { $_ -match "^(8|9|10)\." })) {
            return $exe
        }
    }
    throw "No .NET 8+ SDK found. Install .NET 8 SDK or run dotnet-install.ps1."
}

$DotNet = Resolve-DotNetSdk
Write-Host "==> Using .NET SDK: $DotNet"

$IconPath = Join-Path $WinDir "src\BAASCapture\Resources\AppIcon.ico"
if (-not (Test-Path $IconPath)) {
    Write-Host "==> Generating Windows AppIcon.ico..."
    python (Join-Path $ScriptDir "make-icon.py")
    if ($LASTEXITCODE -ne 0) { throw "Failed to generate AppIcon.ico" }
}

if (-not $SkipTests) {
    Write-Host "==> Running shared Python backend tests..."
    Push-Location $RootDir
    try {
        python -m unittest discover -s backend/tests -v
        if ($LASTEXITCODE -ne 0) { throw "Python backend tests failed" }
    } finally {
        Pop-Location
    }

    Write-Host "==> Running .NET Core unit tests..."
    & $DotNet test (Join-Path $WinDir "BAASCapture.sln") -c Release
    if ($LASTEXITCODE -ne 0) { throw ".NET unit tests failed" }
}

$DistDir = Join-Path $RootDir "dist"
$AppDir = Join-Path $DistDir "BAAS Capture"
if (Test-Path $AppDir) {
    Remove-Item -Recurse -Force $AppDir
}
New-Item -ItemType Directory -Force -Path $AppDir | Out-Null

$scFlag = if ($SelfContained) { "true" } else { "false" }
Write-Host "==> Publishing Windows native shell (SelfContained=$scFlag)..."
& $DotNet publish (Join-Path $WinDir "src\BAASCapture\BAASCapture.csproj") `
    -c Release `
    -r win-x64 `
    --self-contained $scFlag `
    -p:PublishSingleFile=true `
    -p:IncludeNativeLibrariesForSelfExtract=true `
    -p:DebugType=none `
    -p:DebugSymbols=false `
    -o $AppDir
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed" }

# Bundle shared cross-platform Python backend, stdio MCP server, lossless battle MCAP recorder & bridges
$BackendOut = Join-Path $AppDir "backend"
New-Item -ItemType Directory -Force -Path $BackendOut | Out-Null
foreach ($f in @(
    "server.py",
    "mcp_server.py",
    "capture_bridge.py",
    "adb_manager.py",
    "baas_scanner.py",
    "image_ops.py",
    "guides.json",
    "battle_manager.py",
    "battle_worker.py",
    "battle_autorun.py",
    "auto_formation_bridge.py",
    "student_roster_bridge.py",
    "mcap_ros2_writer.py",
    "baas_battle_recording_pb2.py",
    "rawframe.jar"
)) {
    Copy-Item (Join-Path $RootDir "backend\$f") (Join-Path $BackendOut $f) -Force
}

# Bundle portable Agent Skill document
$SkillOut = Join-Path $AppDir "skills\baas-capture"
New-Item -ItemType Directory -Force -Path $SkillOut | Out-Null
Copy-Item (Join-Path $RootDir "skills\baas-capture\SKILL.md") (Join-Path $SkillOut "SKILL.md") -Force

if ($Zip) {
    $ZipPath = Join-Path $DistDir "BAASCapture-win-x64.zip"
    if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }
    Compress-Archive -Path "$AppDir\*" -DestinationPath $ZipPath -CompressionLevel Optimal
    Write-Host "==> Created archive: $ZipPath"
}

$ExePath = Join-Path $AppDir "BAASCapture.exe"
$ExeSizeKB = [Math]::Round((Get-Item $ExePath).Length / 1KB, 1)
Write-Host "==> Built Windows native app: $AppDir (BAASCapture.exe: ${ExeSizeKB} KB)"
