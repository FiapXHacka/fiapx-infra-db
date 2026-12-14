param(
    [string[]]$TerraformArgs = @()
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if (-not (Get-Command terraform -ErrorAction SilentlyContinue)) {
    throw "terraform is required."
}

& terraform apply @TerraformArgs
if ($LASTEXITCODE -ne 0) {
    throw "terraform apply failed with exit code $LASTEXITCODE."
}

& (Join-Path $PSScriptRoot 'create-databases.ps1')
if ($LASTEXITCODE -ne 0) {
    throw "Database initialization failed with exit code $LASTEXITCODE."
}
