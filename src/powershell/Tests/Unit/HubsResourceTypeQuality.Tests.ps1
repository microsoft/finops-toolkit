# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for ResourceType data quality in hubs:
    - Unknown types must fall back to one spelling (lowercase, matching the open data keys), not a mix of Cost
      Management's casing and the lowercased ID-derived value.
    - Resource ID fragments (GUID names) must never reach x_ResourceType / ResourceType.
    - The open data must carry the types seen in the wild so they resolve to display names.
#>

Describe 'HubsResourceTypeQuality' {

    BeforeDiscovery {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $scriptsPath = Join-Path $repoRoot 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/scripts'
        $transformFiles = @('IngestionSetup_v1_0.kql', 'IngestionSetup_v1_2.kql') | ForEach-Object {
            @{ Name = $_; FullName = (Join-Path $scriptsPath $_) }
        }
        $knownTypes = @(
            'microsoft.classicnetwork/ipv4vip'
            'microsoft.network/dnsresolvers/inboundendpoints'
            'microsoft.network/dnsresolvers/outboundendpoints'
        ) | ForEach-Object { @{ Type = $_ } }
    }

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $scriptsPath = Join-Path $repoRoot 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/scripts'
        $csv = Import-Csv (Join-Path $repoRoot 'src/open-data/ResourceTypes.csv')
        $json = Get-Content (Join-Path $repoRoot 'src/open-data/ResourceTypes.json') -Raw | ConvertFrom-Json
        $kqlFunctions = (Get-ChildItem $scriptsPath -Filter 'OpenDataFunctions_resource_type_*.kql' | ForEach-Object { Get-Content $_.FullName -Raw }) -join "`n"
        $svgDir = Join-Path $repoRoot 'docs/svg'

        # Pull the GUID-suffix regex out of the shipped KQL so the test fails if the KQL changes
        $infra = Get-Content (Join-Path $scriptsPath 'IngestionSetup_HubInfra.kql') -Raw
        $guidSuffix = [regex]::Match($infra, "replace_regex\(.*?@'(?<re>\(/\[0-9a-f\][^']+\+\$)', ''\)").Groups['re'].Value
    }

    Context 'Open data' {

        It 'Should include <Type> in the CSV, JSON, and KQL function' -ForEach $knownTypes {
            $csv.ResourceType | Should -Contain $Type
            $json.resourceType | Should -Contain $Type
            $kqlFunctions | Should -Match ([regex]::Escape("`"$Type`":"))
        }

        It 'Should have an icon for <Type>' -ForEach $knownTypes {
            Test-Path (Join-Path $svgDir "$Type.svg") | Should -BeTrue
        }

        It 'Should use lowercase, unique resource type keys' {
            @($csv | Where-Object { $_.ResourceType -cne $_.ResourceType.ToLower() }).Count | Should -Be 0 -Because 'the KQL lookup lowercases the input and compares to these keys'
            @($csv.ResourceType | Group-Object | Where-Object Count -gt 1).Count | Should -Be 0
        }

        It 'Should not include resource ID fragments' {
            @($csv | Where-Object { $_.ResourceType -match '/[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$' }).Count | Should -Be 0
        }
    }

    Context 'GUID suffix' {

        It 'Should be extracted from parse_resourceid' {
            $guidSuffix | Should -Not -BeNullOrEmpty
        }

        It 'Should trim <Raw> to <Expected>' -ForEach @(
            @{ Raw = 'microsoft.compute/virtualmachines/2d2e284b-0638-427e-b8c6-1b874d4f17c8'; Expected = 'microsoft.compute/virtualmachines' }
            @{ Raw = 'Microsoft.Compute/virtualMachines/2D2E284B-0638-427E-B8C6-1B874D4F17C8'; Expected = 'Microsoft.Compute/virtualMachines' }
            @{ Raw = 'microsoft.network/dnsresolvers/inboundendpoints'; Expected = 'microsoft.network/dnsresolvers/inboundendpoints' }
            @{ Raw = 'microsoft.classicnetwork/ipv4vip'; Expected = 'microsoft.classicnetwork/ipv4vip' }
        ) {
            [regex]::Replace($Raw, "(?i)$guidSuffix", '') | Should -BeExactly $Expected
        }
    }

    Context 'Transforms' {

        It 'Should trim GUID suffixes from x_ResourceType: <Name>' -ForEach $transformFiles {
            (Get-Content $FullName -Raw) | Should -Match "x_ResourceType = replace_regex\(case\(" -Because 'GUID fragments must not reach x_ResourceType or ResourceType'
        }

        It 'Should fall back to a lowercase type: <Name>' -ForEach $transformFiles {
            $content = Get-Content $FullName -Raw
            $content | Should -Match 'SingularDisplayName\)?, tolower\(x_ResourceType\)\)' -Because 'one spelling per unknown type'
            $content | Should -Not -Match 'SingularDisplayName\)?, ResourceType, x_ResourceType\)' -Because 'the source ResourceType spelling is not canonical'
        }
    }
}
