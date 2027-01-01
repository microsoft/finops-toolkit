# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

BeforeAll {
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../../../..')).Path
    $script:Script = Join-Path $script:RepoRoot 'src/scripts/Build-Archives.ps1'

    function New-Fixture
    {
        $root = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid())
        New-Item "$root/templates/demo/bicep", "$root/out" -ItemType Directory -Force | Out-Null
        [IO.File]::WriteAllText("$root/templates/demo/a.json", "{`r`n}`r`n")
        [IO.File]::WriteAllText("$root/templates/demo/bicep/run.sh", "#!/bin/sh`r`n")
        '{ "uri": "old", "sha256": "old" }' | Out-File "$root/templates/demo/pin.json"
        '{ "archives": [ { "name": "demo-recipe-{tag}.zip", "files": [ { "source": "a.json" }, { "source": "bicep/run.sh", "destination": "run.sh" } ], "pin": { "file": "pin.json" } } ] }' | Out-File "$root/templates/demo/.build.config"
        return $root
    }
}

Describe 'Build-Archives' {
    BeforeEach { $script:fx = New-Fixture }
    AfterEach { Remove-Item $script:fx -Recurse -Force -ErrorAction SilentlyContinue }

    It 'Writes a versioned release URI and the archive hash to the pin file' {
        $r = & $script:Script -TemplatesDir "$($script:fx)/templates" -OutDir "$($script:fx)/out"
        $pin = Get-Content "$($script:fx)/templates/demo/pin.json" -Raw | ConvertFrom-Json
        $pin.sha256 | Should -Be (Get-FileHash $r.Path -Algorithm SHA256).Hash.ToLower()
        $pin.uri | Should -Match '/releases/download/v\d+[^/]*/demo-recipe-v\d+[^/]*\.zip$'
        $pin.uri | Should -Not -Match 'latest'
    }

    It 'Is deterministic, LF-normalized, and sorted' {
        $a = & $script:Script -TemplatesDir "$($script:fx)/templates" -OutDir "$($script:fx)/out"
        Start-Sleep -Seconds 2
        (Get-Item $a.Path).LastWriteTime = Get-Date
        $b = & $script:Script -TemplatesDir "$($script:fx)/templates" -OutDir "$($script:fx)/out"
        $b.Sha256 | Should -Be $a.Sha256
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead($a.Path)
        try
        {
            ($zip.Entries.FullName -join ',') | Should -Be 'a.json,run.sh'
            $sr = [IO.StreamReader]::new($zip.Entries[0].Open()); $text = $sr.ReadToEnd(); $sr.Dispose()
            $text | Should -Not -Match "`r"
        }
        finally { $zip.Dispose() }
    }

    It 'Writes the pin file with LF only, even if ConvertTo-Json would use CRLF' {
        & $script:Script -TemplatesDir "$($script:fx)/templates" -OutDir "$($script:fx)/out" | Out-Null
        $pinBytes = [IO.File]::ReadAllBytes("$($script:fx)/templates/demo/pin.json")
        $pinBytes | Should -Not -Contain ([byte]13)
    }

    It 'Fails -Check when the pinned hash differs from the built archive' {
        & $script:Script -TemplatesDir "$($script:fx)/templates" -OutDir "$($script:fx)/out" | Out-Null
        { & $script:Script -TemplatesDir "$($script:fx)/templates" -OutDir "$($script:fx)/out" -Check } | Should -Not -Throw
        [IO.File]::WriteAllText("$($script:fx)/templates/demo/a.json", '{ "changed": true }')
        { & $script:Script -TemplatesDir "$($script:fx)/templates" -OutDir "$($script:fx)/out" -Check 6>$null } | Should -Throw
    }

    It 'Rejects an archive name that collides with the template package' {
        '{ "archives": [ { "name": "demo-{tag}.zip", "files": [ { "source": "a.json" } ] } ] }' | Out-File "$($script:fx)/templates/demo/.build.config"
        { & $script:Script -TemplatesDir "$($script:fx)/templates" -OutDir "$($script:fx)/out" } | Should -Throw '*collides*'
    }

    It 'Keeps destinations that differ only by case' {
        '{ "archives": [ { "name": "demo-recipe-{tag}.zip", "files": [ { "source": "a.json", "destination": "A.json" }, { "source": "a.json", "destination": "a.json" } ] } ] }' | Out-File "$($script:fx)/templates/demo/.build.config"
        $r = & $script:Script -TemplatesDir "$($script:fx)/templates" -OutDir "$($script:fx)/out"
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead($r.Path)
        try { ($zip.Entries.FullName -join ',') | Should -Be 'A.json,a.json' }
        finally { $zip.Dispose() }
    }

    It 'Writes to a relative -OutDir after Set-Location' {
        Push-Location $script:fx
        try { $r = & $script:Script -TemplatesDir "$($script:fx)/templates" -OutDir 'rel-out' }
        finally { Pop-Location }
        $r.Path | Should -Be (Join-Path $script:fx 'rel-out' $r.Name)
        Test-Path $r.Path | Should -BeTrue
    }
}

Describe 'Pinned archives in the repo' {
    It 'Match the archives built from repo files' {
        $out = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid())
        try { { & $script:Script -Check -OutDir $out 6>$null | Out-Null } | Should -Not -Throw }
        finally { Remove-Item $out -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
