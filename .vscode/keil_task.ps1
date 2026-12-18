param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("build", "rebuild", "flash")]
    [string]$Action,

    [Parameter(Mandatory = $true)]
    [string]$ProjectPath
)

$uv4 = "D:\Software\MDK529\UV4\UV4.exe"
if (-not (Test-Path $uv4)) {
    Write-Error "Keil UV4.exe not found at: $uv4"
    exit 1
}

$projDir = Split-Path -Parent $ProjectPath
$logFile = Join-Path $projDir "$Action.log"

# Sync compile_commands.json for clangd indexing during build/rebuild
if ($Action -in @("build", "rebuild")) {
    $genScript = Join-Path $PSScriptRoot "gen_compile_commands.py"
    if (Test-Path $genScript) {
        python $genScript --project $ProjectPath
    }
}

$flag = switch ($Action) {
    "build"   { "-b" }
    "rebuild" { "-r" }
    "flash"   { "-f" }
}

if (Test-Path $logFile) {
    Remove-Item $logFile -Force -ErrorAction SilentlyContinue
}

$proc = Start-Process -FilePath $uv4 `
    -ArgumentList @("-j0", $flag, $ProjectPath, "-o", $logFile) `
    -PassThru

# Cache process handle so ExitCode is reliably available in Windows PowerShell 5.1
$null = $proc.Handle

$encoding = [System.Text.Encoding]::Default
$position = [long]0
$pending = ""

function Read-LogProgress {
    param([bool]$Final = $false)

    if (Test-Path $logFile) {
        try {
            $fs = [System.IO.File]::Open(
                $logFile,
                [System.IO.FileMode]::Open,
                [System.IO.FileAccess]::Read,
                [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
            )
            try {
                if ($fs.Length -gt $script:position) {
                    $fs.Seek($script:position, [System.IO.SeekOrigin]::Begin) | Out-Null
                    $bytesToRead = [int]($fs.Length - $script:position)
                    $buffer = New-Object byte[] $bytesToRead
                    $read = $fs.Read($buffer, 0, $bytesToRead)
                    if ($read -gt 0) {
                        $script:position += $read
                        $script:pending += $encoding.GetString($buffer, 0, $read)
                    }
                }
            }
            finally {
                $fs.Dispose()
            }
        }
        catch {
            # Log file not ready or temporarily locked; retry next tick
        }
    }

    if ($script:pending.Length -gt 0) {
        $lines = $script:pending -split "`r?`n", -1
        if ($Final) {
            for ($i = 0; $i -lt $lines.Count; $i++) {
                if ($i -lt $lines.Count - 1 -or $lines[$i].Length -gt 0) {
                    Write-Output $lines[$i]
                }
            }
            $script:pending = ""
        }
        elseif ($lines.Count -gt 1) {
            for ($i = 0; $i -lt $lines.Count - 1; $i++) {
                Write-Output $lines[$i]
            }
            $script:pending = $lines[$lines.Count - 1]
        }
    }
}

while (-not $proc.HasExited) {
    Read-LogProgress
    Start-Sleep -Milliseconds 100
}

$proc.WaitForExit()
Read-LogProgress -Final $true

if (Test-Path $logFile) {
    Remove-Item $logFile -Force -ErrorAction SilentlyContinue
}

# Keil UV4 exit codes: 0 = no error/warning, 1 = warnings only, >=2 = errors
if ($proc.ExitCode -gt 1) {
    exit $proc.ExitCode
}
exit 0
