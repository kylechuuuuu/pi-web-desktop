# Build Pi Web Desktop (Windows) with the .NET Framework 4.x C# compiler.
# Requirements: Windows 10/11 x64, .NET Framework 4.8 (csc.exe), WebView2 SDK DLLs in .\lib.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { throw "csc.exe not found: $csc" }
$dist = Join-Path $root 'dist'
New-Item -ItemType Directory -Force -Path $dist | Out-Null
$out = Join-Path $dist 'Pi Web Desktop.exe'
Push-Location $root
try {
    & $csc /nologo /target:winexe /platform:x64 /optimize+ "/out:$out" `
        /win32icon:"pi-web.ico" /win32manifest:"src\app.manifest" `
        /r:System.dll /r:System.Core.dll /r:System.Drawing.dll /r:System.Windows.Forms.dll `
        /r:"lib\Microsoft.Web.WebView2.Core.dll" /r:"lib\Microsoft.Web.WebView2.WinForms.dll" `
        "src\Program.cs"
    if ($LASTEXITCODE -ne 0) { throw "csc failed with exit code $LASTEXITCODE" }
    Copy-Item "lib\*.dll" $dist -Force
    Copy-Item "done.wav" $dist -Force
    Write-Host "Built: $out"
} finally {
    Pop-Location
}
