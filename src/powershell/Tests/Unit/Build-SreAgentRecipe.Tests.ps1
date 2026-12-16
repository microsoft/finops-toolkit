# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

Describe 'Build-SreAgentRecipe' {
    BeforeAll {
        $builder = Join-Path $PSScriptRoot '../../../scripts/Build-SreAgentRecipe.ps1'
        $inputs = @{
            'bicep/apply-extras.sh' = "#!/bin/sh`nprintf '%s\n' recipe`n"
            'extras-native.json'   = "{`n  `"mode`": `"native`"`n}`n"
            'extras-hub.json'      = "{`n  `"mode`": `"hub`"`n}`n"
        }
        $archives = @{}

        foreach ($variant in 'lf', 'repeat', 'crlf')
        {
            $destination = Join-Path $TestDrive $variant
            New-Item -Path (Join-Path $destination 'bicep') -ItemType Directory -Force | Out-Null
            foreach ($path in $inputs.Keys)
            {
                $text = $inputs[$path]
                if ($variant -eq 'crlf')
                {
                    $text = $text.Replace("`n", "`r`n")
                }
                [IO.File]::WriteAllText((Join-Path $destination $path), $text)
            }

            & $builder -DestDir $destination
            $archives[$variant] = Get-ChildItem -LiteralPath $destination -Filter '*.zip' -File
        }
    }

    It 'Extracts exactly the three recipe files at the archive root' {
        $extracted = Join-Path $TestDrive 'extracted'
        [IO.Compression.ZipFile]::ExtractToDirectory($archives.crlf.FullName, $extracted)

        Get-ChildItem -LiteralPath $extracted -Force -Name | Sort-Object |
            Should -BeExactly @('apply-extras.sh', 'extras-hub.json', 'extras-native.json')
        foreach ($path in $inputs.Keys)
        {
            $name = [IO.Path]::GetFileName($path)
            [IO.File]::ReadAllText((Join-Path $extracted $name)) | Should -BeExactly $inputs[$path]
        }
    }

    It 'Uses a zero host OS byte in each central directory header' {
        $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($archives.lf.FullName))
        try
        {
            # The end-of-central-directory record ends in a two-byte comment length.
            $reader.BaseStream.Position = $reader.BaseStream.Length - 22
            $reader.ReadUInt32() | Should -Be 0x06054b50
            $reader.BaseStream.Position += 6
            $entryCount = $reader.ReadUInt16()
            $entryCount | Should -Be 3
            $reader.BaseStream.Position += 4
            $reader.BaseStream.Position = $reader.ReadUInt32()

            for ($i = 0; $i -lt $entryCount; $i++)
            {
                $reader.ReadUInt32() | Should -Be 0x02014b50
                $reader.BaseStream.Position++
                $reader.ReadByte() | Should -Be 0

                # The fixed header is followed by the name, extra field, and comment.
                $reader.BaseStream.Position += 22
                $variableLength = $reader.ReadUInt16() + $reader.ReadUInt16() + $reader.ReadUInt16()
                $reader.BaseStream.Position += 12 + $variableLength
            }
        }
        finally
        {
            $reader.Dispose()
        }
    }

    It 'Publishes the archive SHA-256 and matching release asset URI' {
        $archive = $archives.lf
        $release = Get-Content -LiteralPath (Join-Path $archive.DirectoryName 'recipe-release.json') -Raw | ConvertFrom-Json
        $hash = (Get-FileHash -LiteralPath $archive.FullName -Algorithm SHA256).Hash.ToLowerInvariant()

        $release.sha256 | Should -BeExactly $hash
        $archive.Name | Should -BeExactly "sre-agent-recipe-$hash.zip"
        $release.uri | Should -MatchExactly "^https://github\.com/microsoft/finops-toolkit/releases/download/[^/]+/sre-agent-recipe-$hash\.zip$"
    }

    It 'Produces identical archive bytes across repeated builds and LF and CRLF inputs' {
        $expected = [Convert]::ToBase64String([IO.File]::ReadAllBytes($archives.lf.FullName))
        foreach ($variant in 'repeat', 'crlf')
        {
            [Convert]::ToBase64String([IO.File]::ReadAllBytes($archives[$variant].FullName)) |
                Should -BeExactly $expected -Because "the $variant build must match the first LF build"
        }
    }
}
