# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $DestDir
)

$ErrorActionPreference = 'Stop'
$skills = Join-Path $PSScriptRoot '../templates/agent-plugin/skills'
foreach ($skill in Get-ChildItem -LiteralPath $skills -Directory)
{
    $dest = Join-Path $DestDir $skill.Name
    if (Test-Path -LiteralPath $dest -PathType Container)
    {
        continue
    }

    # Git checks out symbolic links as files when core.symlinks is disabled.
    $expected = "../agent-plugin/skills/$($skill.Name)"
    if (-not (Test-Path -LiteralPath $dest -PathType Leaf) -or (Get-Content -LiteralPath $dest -Raw).Trim() -ne $expected)
    {
        throw "Expected a standalone skill link to '$expected' at '$dest'."
    }

    Remove-Item -LiteralPath $dest -Force
    Copy-Item -LiteralPath $skill.FullName -Destination $dest -Recurse
}
