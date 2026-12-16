# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

[CmdletBinding()]
param([Parameter(Mandatory)][string]$DestDir)

$ErrorActionPreference = 'Stop'
$version = & "$PSScriptRoot/Get-Version.ps1" -AsSemVer
$tag = & "$PSScriptRoot/Get-Version.ps1" -AsTag
if ($version -match '-')
{
    $tag += '-preview'
}

$archivePath = Join-Path $DestDir 'sre-agent-recipe.zip'
Compress-Archive -LiteralPath @(
    (Join-Path $DestDir 'bicep/apply-extras.sh')
    (Join-Path $DestDir 'extras-native.json')
    (Join-Path $DestDir 'extras-hub.json')
) -DestinationPath $archivePath

$sha256 = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
$assetName = "sre-agent-recipe-$sha256.zip"
Rename-Item -LiteralPath $archivePath -NewName $assetName
@{
    uri = "https://github.com/microsoft/finops-toolkit/releases/download/$tag/$assetName"
    sha256 = $sha256
} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $DestDir 'recipe-release.json') -Encoding utf8
