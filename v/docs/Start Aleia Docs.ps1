$ErrorActionPreference = 'Stop'
$port = 5173
$url = "http://127.0.0.1:$port/"

$listener = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
if (-not $listener) {
    $npm = Get-Command npm.cmd -ErrorAction SilentlyContinue
    if (-not $npm) {
        Write-Host 'Node.js and npm are required to run Aleia Docs locally.' -ForegroundColor Red
        Read-Host 'Press Enter to close'
        exit 1
    }
    Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c',"`"$($npm.Source)`" run dev") -WorkingDirectory $PSScriptRoot -WindowStyle Hidden
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        Start-Sleep -Milliseconds 250
        $listener = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
        if ($listener) { break }
    }
}

if (-not $listener) {
    Write-Host "Aleia Docs did not start on port $port." -ForegroundColor Red
    Read-Host 'Press Enter to close'
    exit 1
}

Start-Process $url
Write-Host "Aleia Docs is open at $url"
Write-Host 'Password: PVP'
Write-Host 'The Vite development server is running in the background.'
Start-Sleep -Seconds 3



