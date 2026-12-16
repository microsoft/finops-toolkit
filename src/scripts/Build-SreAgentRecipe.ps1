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

$files = 'bicep/apply-extras.sh', 'extras-native.json', 'extras-hub.json'
$timestamp = [DateTimeOffset]::new(2000, 1, 1, 0, 0, 0, [TimeSpan]::Zero)
$archiveBytes = [IO.MemoryStream]::new()
try
{
    $archive = [IO.Compression.ZipArchive]::new($archiveBytes, 'Create', $true)
    try
    {
        foreach ($file in $files)
        {
            # Use stored entries to avoid differences between compression libraries.
            $entry = $archive.CreateEntry([IO.Path]::GetFileName($file), 'NoCompression')
            $entry.LastWriteTime = $timestamp
            $entry.ExternalAttributes = 0
            $text = [IO.File]::ReadAllText((Join-Path $DestDir $file))
            $bytes = [Text.Encoding]::UTF8.GetBytes($text.Replace("`r`n", "`n").Replace("`r", "`n"))
            $entryStream = $entry.Open()
            try
            {
                $entryStream.Write($bytes, 0, $bytes.Length)
            }
            finally
            {
                $entryStream.Dispose()
            }
        }
    }
    finally
    {
        $archive.Dispose()
    }

    # ZipArchive writes the host OS into each central directory header. Use the same value on all platforms.
    $reader = [IO.BinaryReader]::new($archiveBytes, [Text.Encoding]::UTF8, $true)
    try
    {
        # With no archive comment, the central directory offset starts six bytes from the end.
        $archiveBytes.Position = $archiveBytes.Length - 6
        $entryOffset = $reader.ReadUInt32()
        foreach ($file in $files)
        {
            $archiveBytes.Position = $entryOffset + 5
            $archiveBytes.WriteByte(0)
            $archiveBytes.Position = $entryOffset + 28
            $entryOffset += 46 + $reader.ReadUInt16() + $reader.ReadUInt16() + $reader.ReadUInt16()
        }
    }
    finally
    {
        $reader.Dispose()
    }

    $archiveBytes.Position = 0
    $sha256 = (Get-FileHash -InputStream $archiveBytes -Algorithm SHA256).Hash.ToLowerInvariant()
    $assetName = "sre-agent-recipe-$sha256.zip"
    [IO.File]::WriteAllBytes((Join-Path $DestDir $assetName), $archiveBytes.ToArray())
}
finally
{
    $archiveBytes.Dispose()
}

@{
    uri = "https://github.com/microsoft/finops-toolkit/releases/download/$tag/$assetName"
    sha256 = $sha256
} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $DestDir 'recipe-release.json') -Encoding utf8
