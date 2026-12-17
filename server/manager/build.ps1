param([Parameter(Mandatory=$true)][string]$ServerZip,
      [Parameter(Mandatory=$true)][string]$ServerSha256,
      [Parameter(Mandatory=$true)][string]$OutputZip)
$ErrorActionPreference = 'Stop'
python -B (Join-Path $PSScriptRoot 'assemble.py') $ServerZip $ServerSha256 $OutputZip
if ($LASTEXITCODE -ne 0) { throw "Integrated server assembly failed: $LASTEXITCODE" }
Get-Item -LiteralPath $OutputZip
