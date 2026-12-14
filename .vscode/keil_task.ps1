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

# 编译时自动同步 compile_commands.json（供 clangd 全工程索引）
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
    -Wait -PassThru

if (Test-Path $logFile) {
    Get-Content $logFile
    Remove-Item $logFile -Force -ErrorAction SilentlyContinue
}

# Keil UV4 exit codes: 0 = no error/warning, 1 = warnings only, >=2 = errors
if ($proc.ExitCode -gt 1) {
    exit $proc.ExitCode
}
exit 0
