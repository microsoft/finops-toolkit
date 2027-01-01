# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    The DQ page summary counts a fixed list of x_SourceChanges flags, so every flag hubs or storage reports write must be listed.
#>

Describe 'PowerBIDataQualityFlags' {

    BeforeDiscovery {
        $models = 'kql', 'storage' | ForEach-Object { @{ Model = $_ } }
    }

    It 'Should list every data quality flag: <Model>' -ForEach $models {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $scripts = Join-Path $repoRoot 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/scripts'
        $model = Join-Path $repoRoot "src/power-bi/$Model/Shared.Dataset/definition/tables"
        $written = @(
            Get-Content "$scripts/IngestionSetup_v1_*.kql" -Raw | Select-String "'((?:Missing|Invalid)\w+|\w+(?:LessThan|ShouldBe|FocusVersion|RoundingError)\w*)'?,?'" -AllMatches
            Get-Content "$repoRoot/src/power-bi/storage/Shared.Dataset/definition/tables/Costs.tmdl" -Raw | Select-String 'then "(Missing\w+|\w+ShouldBe\w+)"' -AllMatches
        ) | ForEach-Object { $_.Matches } | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
        $listed = (Get-Content "$model/Data quality flags.tmdl" -Raw | Select-String '\{"(\w+)"\}' -AllMatches).Matches | ForEach-Object { $_.Groups[1].Value }

        $written | Should -Not -BeNullOrEmpty
        $written | Where-Object { $_ -notin $listed } | Should -BeNullOrEmpty
    }
}
