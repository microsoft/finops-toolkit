# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

Describe 'SRE Agent marketplace installation' {
    BeforeAll {
        function Invoke-MarketplaceRequest(
            $Failures = 1,
            $Message = "Plugin repo at subPath 'marketplaces/microsoft-agent-skills' has no commit hash available (status: NotStarted). Install cannot proceed without a deterministic source commit pin.",
            $Url = 'https://example.org/api/v2/plugins/marketplaces/microsoft-agent-skills/plugins/azure-agent-skills/install'
        )
        {
            $bash = if ($IsWindows) { Join-Path $env:ProgramFiles 'Git/bin/bash.exe' } else { (Get-Command bash -ErrorAction Stop).Source }
            $installer = Get-Content "$PSScriptRoot/../../../templates/sre-agent/bicep/apply-extras.sh" -Raw
            $request = [regex]::Match($installer, '(?ms)^dataplane_request\(\) \{.*?^\}').Value
            $fixture = @'
_dp_token() { echo mock; }
sleep() { :; }
curl() {
  if (( attempt > failures )); then
    printf 'installed\n200'
  else
    printf '{"success":false,"error":"%s","attempt":%s}\n400' "$message" "$attempt"
  fi
}
failures=$1
message=$2
dataplane_request POST "$3" 2>/dev/null
'@
            $scriptText = ($request + "`n" + $fixture).Replace("`r`n", "`n")
            & $bash -eu -c $scriptText test $Failures $Message $Url
        }
    }

    It 'Retries the rejected installation until the marketplace has a commit' {
        $result = Invoke-MarketplaceRequest -Failures 2
        $result | Should -BeExactly @('installed', '200')
    }

    It 'Returns the final rejection if the marketplace never starts' {
        $result = Invoke-MarketplaceRequest -Failures 100
        ($result[0] | ConvertFrom-Json).attempt | Should -Be 61
        $result[1] | Should -Be '400'
    }

    It 'Does not replay unrelated bad requests' {
        $result = Invoke-MarketplaceRequest -Message 'Invalid plugin'
        $result[1] | Should -Be '400'
        $result = Invoke-MarketplaceRequest -Url 'https://example.org/api/v2/plugins/install-direct'
        $result[1] | Should -Be '400'
    }
}

Describe 'Fabric eventhouse MCP' {
    It 'Routes the Hub queries through the database MCP endpoint without binding ADX tools' {
        $bash = if ($IsWindows) { Join-Path $env:ProgramFiles 'Git/bin/bash.exe' } else { (Get-Command bash -ErrorAction Stop).Source }
        $root = (Resolve-Path "$PSScriptRoot/../../../templates/sre-agent").Path
        $installer = Get-Content "$root/bicep/apply-extras.sh" -Raw
        $functions = [regex]::Match($installer, '(?ms)^canonical_hub_uri\(\) \{.*?^configure_fabric_recipe\(\) \{.*?^\}').Value
        $uri = 'https://api.fabric.microsoft.com/v1/mcp/dataPlane/workspaces/11112222-bbbb-3333-cccc-4444dddd5555/items/b1b1b1b1-cccc-dddd-eeee-f2f2f2f2f2f2/kqlEndpoint'
        $run = @'
FILE=$1
REQUESTED_CLUSTER=$(canonical_hub_uri "$2")
configure_fabric_recipe "$3"
'@
        $output = (Join-Path $TestDrive 'extras-fabric.json').Replace('\', '/')
        & $bash -eu -c (($functions + "`n" + $run).Replace("`r`n", "`n")) test "$root/extras-hub.json".Replace('\', '/') $uri $output
        $LASTEXITCODE | Should -Be 0
        $fabric = Get-Content $output -Raw | ConvertFrom-Json -Depth 100
        $hub = Get-Content "$root/extras-hub.json" -Raw | ConvertFrom-Json -Depth 100
        $connector = $fabric.connectors | Where-Object name -EQ 'finops-hub-fabric'
        $connector.properties.extendedProperties.endpoint | Should -BeExactly $uri
        $connector.properties.dataConnectorType | Should -BeExactly 'Mcp'
        $fabric.tools.spec.type | Should -Not -Contain 'KustoTool'
        $fabric.scheduledTasks.spec.prompt -join "`n" | Should -Not -Match 'finops-hub-kusto'
        foreach ($agent in $hub.subagents)
        {
            $target = $fabric.subagents | Where-Object { $_.metadata.name -eq $agent.metadata.name }
            $queries = $hub.tools | Where-Object { $_.spec.type -eq 'KustoTool' -and $_.metadata.name -in $agent.spec.tools }
            if ($queries)
            {
                $target.spec.mcpTools | Should -Contain 'finops-hub-fabric_executeQuery'
                foreach ($query in $queries)
                {
                    $target.spec.tools | Should -Not -Contain $query.metadata.name
                    $fabric.knowledge[0].content.Contains($query.spec.query) | Should -BeTrue
                }
            }
            else
            {
                $target.spec.mcpTools | Should -Not -Contain 'finops-hub-fabric_executeQuery'
            }
        }
    }
}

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
