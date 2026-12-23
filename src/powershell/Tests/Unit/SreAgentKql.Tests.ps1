# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

# Join kinds and string operators are checked by KqlJoinKinds and HubsKqlOperators.
Describe 'SRE Agent KQL enrichment' {
    BeforeDiscovery {
        $root = (Resolve-Path "$PSScriptRoot/../../../templates/sre-agent").Path
        $recipe = Get-Content "$root/extras-hub.json" -Raw | ConvertFrom-Json -Depth 100
        $script:queries = @($recipe.tools | Where-Object { $_.spec.type -eq 'KustoTool' } | ForEach-Object {
            @{ Name = $_.metadata.name; Query = [string]$_.spec.query }
        })
    }

    BeforeAll {
        $script:leftOuterPattern = [regex]'\|\s*join\s+kind\s*=\s*leftouter\b'
        $script:leftOuterAllowlist = @{
            'tagging-policy-compliance' = 'Existing embedded query; the catalog version uses lookup.'
        }
        $root = (Resolve-Path "$PSScriptRoot/../../../templates/sre-agent").Path
        $script:queryTools = @((Get-Content "$root/extras-hub.json" -Raw | ConvertFrom-Json -Depth 100).tools |
            Where-Object { $_.spec.type -eq 'KustoTool' })
    }

    It 'Finds the embedded queries' {
        $script:queryTools.Count | Should -BeGreaterThan 30
    }

    It 'Does not contain carriage returns: <Name>' -ForEach $script:queries {
        $Query.Contains("`r") | Should -BeFalse
    }

    It 'Uses lookup for dimension enrichment: <Name>' -ForEach $script:queries {
        if (-not $script:leftOuterAllowlist.ContainsKey($Name)) {
            $script:leftOuterPattern.Matches($Query).Count | Should -Be 0 -Because 'ADX supports lookup for dimension enrichment'
        }
    }

    It 'Keeps only current leftouter exceptions' {
        foreach ($name in $script:leftOuterAllowlist.Keys) {
            $query = @($script:queryTools | Where-Object { $_.metadata.name -eq $name })
            $query.Count | Should -Be 1 -Because "the exception for $name must still identify a query"
            $script:leftOuterPattern.Matches($query[0].spec.query).Count | Should -BeGreaterThan 0 -Because "the exception for $name must not be stale"
        }
    }

    It 'Keeps subscription, scope, and lookback in the reservation snapshot key' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'reservation-recommendation-breakdown' }).spec.query
        $snapshot = [regex]::Match($query, '(?m)^\| summarize arg_max\(x_RecommendationDate, \*\) by (?<keys>[^\r\n]+)')
        $snapshot.Success | Should -BeTrue
        foreach ($key in 'SubAccountId', 'x_CommitmentDiscountScope', 'x_LookbackPeriodDuration') {
            $snapshot.Groups['keys'].Value | Should -Match "\b$key\b" -Because 'distinct reservation opportunities must not collapse into one snapshot'
        }
        $query | Should -Match '\| extend x_LookbackPeriodDuration = tostring\(x_RecommendationDetails.LookbackPeriodDuration\)'
    }

    It 'Identifies the subscription and recommendation variants in reservation results' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'reservation-recommendation-breakdown' }).spec.query
        $projection = [regex]::Match($query, '(?s)\| project\n(?<columns>.*?)\n\| top').Groups['columns'].Value
        $projection | Should -Match '(?m)^\s*SubAccountId = tostring\(SubAccountId\)'
        $projection | Should -Match '(?m)^\s*x_CommitmentDiscountScope = '
        $projection | Should -Match '(?m)^\s*x_LookbackPeriodLabel = .*x_LookbackPeriodDuration'
    }
}
