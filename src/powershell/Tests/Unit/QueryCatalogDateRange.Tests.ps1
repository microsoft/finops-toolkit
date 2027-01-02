# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for the default date range in the KQL query catalog (#2521).

    startofmonth(ago(30d)) isn't always the start of the previous month. On the 31st, it returns the current month, so
    the range is empty. On March 1, it returns January, so the range has two months. Use startofmonth(now(), -1).
#>

Describe 'QueryCatalogDateRange' {

    BeforeDiscovery {
        $queriesDir = Join-Path (Resolve-Path "$PSScriptRoot/../../../..").Path 'src/queries'

        $monthlyQueries = @(
            'allocation-accuracy-index.kql'
            'anomaly-detection-rate.kql'
            'commitment-discount-utilization.kql'
            'commitment-discount-waste.kql'
            'commitment-utilization-score.kql'
            'compute-cost-per-core.kql'
            'cost-visibility-delay.kql'
            'costs-enriched-base.kql'
            'macc-consumption-vs-commitment.kql'
            'percentage-unallocated-costs.kql'
            'percentage-untagged-costs.kql'
            'savings-summary-report.kql'
            'tagging-policy-compliance.kql'
        ) | ForEach-Object { @{ Name = $_; FullName = (Join-Path $queriesDir "catalog/$_") } }

        $filesWithoutOldDefault = $monthlyQueries + @{
            Name     = 'finops-hub-database-guide.md'
            FullName = (Join-Path $queriesDir 'finops-hub-database-guide.md')
        }
    }

    It 'Should default to the previous full calendar month: <Name>' -ForEach $monthlyQueries {
        $content = Get-Content $FullName -Raw
        $content | Should -Match '(?m)^let startDate = startofmonth\(now\(\), -1\);'
        $content | Should -Match '(?m)^let endDate = startofmonth\(now\(\)\);'
    }

    It 'Should not use startofmonth(ago(30d)): <Name>' -ForEach $filesWithoutOldDefault {
        Get-Content $FullName -Raw | Should -Not -Match 'startofmonth\(ago\(30d\)\)'
    }
}
