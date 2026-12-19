# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    .SYNOPSIS
    Builds deterministic release archives declared in template .build.config files and pins their URI and SHA-256.

    .DESCRIPTION
    Templates declare archives in .build.config:

        "archives": [
          {
            "name": "sre-agent-recipe-{tag}.zip",
            "files": [ { "source": "extras-hub.json" }, { "source": "bicep/apply-extras.sh", "destination": "apply-extras.sh" } ],
            "pin": { "file": "recipe-release.json", "uriProperty": "uri", "hashProperty": "sha256" }
          }
        ]

    - name: Asset name. {tag} = version tag (for example, v16), {version} = full version.
      Must not match the template package name (<template>-{tag}.zip or <template>.zip) or another archive.
    - files: Files relative to the template folder. source supports wildcards. destination is optional.
    - pin: JSON file (relative to the template folder) that receives the release asset URI and SHA-256.

    Archives are byte-for-byte reproducible: stored (uncompressed) entries, sorted by path, LF line endings
    for text files, fixed timestamps and attributes. The URI is always versioned (releases/download/<tag>/<name>).

    .PARAMETER Template
    Optional. Template name. Default = * (all).

    .PARAMETER Check
    Optional. Does not write the pin file. Fails when the pinned URI or hash differs from the built archive.

    .PARAMETER OutDir
    Optional. Output folder for archives. Default = /release.

    .EXAMPLE
    ./Build-Archives

    Builds all declared archives and updates pin files.

    .EXAMPLE
    ./Build-Archives -Check

    Verifies pin files match the built archives.
#>
[CmdletBinding()]
param(
    [string]$Template = '*',
    [switch]$Check,
    [string]$OutDir = "$PSScriptRoot/../../release",
    [string]$TemplatesDir = "$PSScriptRoot/../templates"
)

$Repo = 'https://github.com/microsoft/finops-toolkit'

function Get-CrcTable
{
    $t = [uint32[]]::new(256)
    for ($n = 0; $n -lt 256; $n++)
    {
        [uint32]$c = $n
        for ($k = 0; $k -lt 8; $k++) { $c = if ($c -band 1) { [uint32]3988292384 -bxor ($c -shr 1) } else { $c -shr 1 } }
        $t[$n] = $c
    }
    return , $t
}

function Get-Crc32([byte[]]$Bytes, [uint32[]]$Table)
{
    [uint32]$crc = [uint32]::MaxValue
    foreach ($b in $Bytes) { $crc = $Table[($crc -bxor $b) -band 0xFF] -bxor ($crc -shr 8) }
    return [uint32]($crc -bxor [uint32]::MaxValue)
}

function Get-ArchiveEntryBytes([string]$Path)
{
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ([Array]::IndexOf($bytes, [byte]0) -ge 0) { return , $bytes }  # binary
    $out = [Collections.Generic.List[byte]]::new($bytes.Length)
    foreach ($b in $bytes) { if ($b -ne 13) { $out.Add($b) } }          # strip CR
    return , $out.ToArray()
}

# Writes a stored ZIP by hand so output does not depend on .NET version or OS.
function New-DeterministicZip([string]$Path, [hashtable]$Entries)
{
    $table = Get-CrcTable
    $ms = [IO.MemoryStream]::new()
    $w = [IO.BinaryWriter]::new($ms)
    $central = [Collections.Generic.List[object]]::new()
    $dosTime = [uint16]0
    $dosDate = [uint16]((0 -shl 9) -bor (1 -shl 5) -bor 1)  # 1980-01-01
    $names = [string[]]$Entries.Keys
    [Array]::Sort($names, [StringComparer]::Ordinal)
    foreach ($name in $names)
    {
        $data = [byte[]]$Entries[$name]
        $nameBytes = [Text.Encoding]::UTF8.GetBytes($name)
        $crc = Get-Crc32 $data $table
        $offset = [uint32]$ms.Position
        $w.Write([uint32]0x04034b50); $w.Write([uint16]20); $w.Write([uint16]0x0800); $w.Write([uint16]0)
        $w.Write($dosTime); $w.Write($dosDate); $w.Write($crc)
        $w.Write([uint32]$data.Length); $w.Write([uint32]$data.Length)
        $w.Write([uint16]$nameBytes.Length); $w.Write([uint16]0)
        $w.Write($nameBytes); $w.Write($data)
        $central.Add(@{ Name = $nameBytes; Crc = $crc; Size = [uint32]$data.Length; Offset = $offset; Exec = $name.EndsWith('.sh') })
    }
    $cdStart = [uint32]$ms.Position
    foreach ($e in $central)
    {
        $mode = if ($e.Exec) { 0x81ED } else { 0x81A4 }  # 0755 / 0644
        [uint32]$attr = [uint32]$mode * 65536
        $w.Write([uint32]0x02014b50); $w.Write([uint16]0x031E); $w.Write([uint16]20); $w.Write([uint16]0x0800); $w.Write([uint16]0)
        $w.Write($dosTime); $w.Write($dosDate); $w.Write([uint32]$e.Crc)
        $w.Write($e.Size); $w.Write($e.Size)
        $w.Write([uint16]$e.Name.Length); $w.Write([uint16]0); $w.Write([uint16]0)
        $w.Write([uint16]0); $w.Write([uint16]0); $w.Write($attr); $w.Write([uint32]$e.Offset)
        $w.Write($e.Name)
    }
    $cdSize = [uint32]($ms.Position - $cdStart)
    $w.Write([uint32]0x06054b50); $w.Write([uint16]0); $w.Write([uint16]0)
    $w.Write([uint16]$central.Count); $w.Write([uint16]$central.Count); $w.Write($cdSize); $w.Write($cdStart); $w.Write([uint16]0)
    $w.Flush()
    [IO.File]::WriteAllBytes($Path, $ms.ToArray())
}

$version = & "$PSScriptRoot/Get-Version"
$tag = & "$PSScriptRoot/Get-Version" -AsTag
$OutDir = (New-Item -ItemType Directory -Path $OutDir -Force).FullName
$failed = $false
$results = @()
$names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

Get-ChildItem $TemplatesDir -Directory | Where-Object { $Template -eq '*' -or $_.Name -eq $Template } | ForEach-Object {
    $dir = $_
    $cfgPath = Join-Path $dir '.build.config'
    if (-not (Test-Path $cfgPath)) { return }
    $cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json -Depth 10
    foreach ($a in @($cfg.archives))
    {
        if (-not $a) { continue }
        $name = $a.name.Replace('{tag}', $tag).Replace('{version}', $version)
        if ($name -in "$($dir.Name)-$tag.zip", "$($dir.Name).zip") { throw "$($dir.Name): archive '$name' collides with the template package name. Use a distinct name, such as '$($dir.Name)-recipe-{tag}.zip'." }
        if (-not $names.Add($name)) { throw "$($dir.Name): archive '$name' is declared more than once." }
        $entries = [hashtable]::new([StringComparer]::Ordinal)
        foreach ($f in @($a.files))
        {
            $files = @(Get-ChildItem (Join-Path $dir $f.source) -File | Where-Object { $_.Name -notlike ".*" })
            if (-not $files) { throw "$($dir.Name): archive '$name' source '$($f.source)' matched no files." }
            foreach ($m in $files)
            {
                $rel = $m.FullName.Substring($dir.FullName.Length + 1).Replace('\', '/')
                if ($f.destination -and $files.Count -gt 1) { throw "$($dir.Name): destination needs a source that matches one file: $($f.source)" }
                $dest = if ($f.destination) { $f.destination } else { $rel }
                $entries[$dest] = Get-ArchiveEntryBytes $m.FullName
            }
        }
        $zip = Join-Path $OutDir $name
        New-DeterministicZip $zip $entries
        $hash = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant()
        $uri = "$Repo/releases/download/$tag/$name"
        Write-Host "✅ $($dir.Name): $name ($($entries.Count) files) sha256=$hash"

        if ($a.pin)
        {
            $pinPath = Join-Path $dir $a.pin.file
            $uriProp = if ($a.pin.uriProperty) { $a.pin.uriProperty } else { 'uri' }
            $hashProp = if ($a.pin.hashProperty) { $a.pin.hashProperty } else { 'sha256' }
            $pin = if (Test-Path $pinPath) { Get-Content $pinPath -Raw | ConvertFrom-Json } else { [pscustomobject]@{} }
            if ($Check)
            {
                if ($pin.$uriProp -ne $uri -or $pin.$hashProp -ne $hash)
                {
                    Write-Host "❌ $($a.pin.file) is stale. Expected $uriProp=$uri $hashProp=$hash. Run ./Build-Toolkit to update pins and rebuild templates." -ForegroundColor Red
                    $failed = $true
                }
            }
            else
            {
                $pin | Add-Member -NotePropertyName $uriProp -NotePropertyValue $uri -Force
                $pin | Add-Member -NotePropertyName $hashProp -NotePropertyValue $hash -Force
                # ConvertTo-Json uses Environment.NewLine for formatting, which is CRLF on Windows. Strip any
                # CR so pin files are always LF, regardless of OS, matching the archive entries themselves.
                $pinJson = ($pin | ConvertTo-Json -Depth 10) -replace "`r", ''
                [IO.File]::WriteAllText($pinPath, "$pinJson`n")
            }
        }
        $results += [pscustomobject]@{ Template = $dir.Name; Name = $name; Path = $zip; Uri = $uri; Sha256 = $hash }
    }
}

if ($failed) { throw 'One or more pinned archive files are stale.' }
return $results
