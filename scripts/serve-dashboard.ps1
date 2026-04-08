[CmdletBinding()]
param(
    [string]$ConfigPath,
    [int]$Port = 8080,
    [switch]$RefreshFrames
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path $scriptRoot "..\config\laser-settings.json"
}

$root = Join-Path $scriptRoot ".."
$config = Get-Content $ConfigPath -Raw | ConvertFrom-Json
$dashboardRoot = Join-Path $root "dashboard"
$analysisScript = Join-Path $PSScriptRoot "analyze-samples.ps1"

& powershell.exe -ExecutionPolicy Bypass -File $analysisScript -ConfigPath $ConfigPath -RefreshFrames:$RefreshFrames

$listener = [System.Net.HttpListener]::new()
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()

Write-Host "Dashboard running at http://localhost:$Port/"

try {
    while ($listener.IsListening) {
        $context = $listener.GetContext()
        $request = $context.Request
        $response = $context.Response

        try {
            switch ($request.Url.AbsolutePath) {
                "/" {
                    $path = Join-Path $dashboardRoot "index.html"
                    $bytes = [System.IO.File]::ReadAllBytes($path)
                    $response.ContentType = "text/html; charset=utf-8"
                    $response.OutputStream.Write($bytes, 0, $bytes.Length)
                }
                "/app.js" {
                    $path = Join-Path $dashboardRoot "app.js"
                    $bytes = [System.IO.File]::ReadAllBytes($path)
                    $response.ContentType = "application/javascript; charset=utf-8"
                    $response.OutputStream.Write($bytes, 0, $bytes.Length)
                }
                "/styles.css" {
                    $path = Join-Path $dashboardRoot "styles.css"
                    $bytes = [System.IO.File]::ReadAllBytes($path)
                    $response.ContentType = "text/css; charset=utf-8"
                    $response.OutputStream.Write($bytes, 0, $bytes.Length)
                }
                "/api/analysis" {
                    $path = Join-Path $config.outputFolder "analysis.json"
                    $bytes = [System.IO.File]::ReadAllBytes($path)
                    $response.ContentType = "application/json; charset=utf-8"
                    $response.OutputStream.Write($bytes, 0, $bytes.Length)
                }
                "/api/refresh" {
                    & powershell.exe -ExecutionPolicy Bypass -File $analysisScript -ConfigPath $ConfigPath -RefreshFrames:$RefreshFrames | Out-Null
                    $payload = [System.Text.Encoding]::UTF8.GetBytes('{"ok":true}')
                    $response.ContentType = "application/json; charset=utf-8"
                    $response.OutputStream.Write($payload, 0, $payload.Length)
                }
                default {
                    $response.StatusCode = 404
                }
            }
        }
        finally {
            $response.OutputStream.Close()
        }
    }
}
finally {
    $listener.Stop()
    $listener.Close()
}
