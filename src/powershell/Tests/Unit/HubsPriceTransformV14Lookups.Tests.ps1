# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for Prices_transform_v1_4() memory use (#2475 / PR #2478):
    the transform must not join the PricingUnits open data to every price row, because a join
    on the full row set makes large price sheet files fail with "Engine under memory pressure".
#>

Describe 'HubsPriceTransformV14Lookups' {

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $scriptPath = Join-Path $repoRoot 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/scripts/IngestionSetup_v1_4.kql'
        $script = Get-Content -Path $scriptPath -Raw
        $pricesTransform = [regex]::Match($script, "(?ms)^Prices_transform_v1_4\(\)\r?\n\{(.*?)^\}").Groups[1].Value
    }

    It 'Should find the function body' {
        $pricesTransform | Should -Not -BeNullOrEmpty
    }

    It 'Should not join the open-data tables to every price row' {
        $pricesTransform | Should -Not -Match '(lookup|join) kind=\w+ \(CommitmentDiscountEligibility' -Because 'a join on the full row set makes large price sheet files fail with "Engine under memory pressure"'
        $pricesTransform | Should -Not -Match '(lookup|join) kind=\w+ \(PricingUnits' -Because 'a join on the full row set makes large price sheet files fail with "Engine under memory pressure"'
    }

    It 'Should map pricing units by array index and guard a missing unit' {
        $pricesTransform | Should -Match 'array_index_of\(pricingUnitKeys, x_PricingUnitDescription\)'
        $pricesTransform | Should -Match 'iff\(tmp_PricingUnitIndex >= 0, toreal\(pricingUnitSizes\[tmp_PricingUnitIndex\]\), real\(null\)\)' -Because 'a negative array index counts from the end of the array'
        $pricesTransform | Should -Match "iff\(tmp_PricingUnitIndex >= 0, tostring\(pricingUnitNames\[tmp_PricingUnitIndex\]\), ''\)"
    }

    It 'Should keep the pricing unit lists aligned when a block size is null' {
        $pricesTransform | Should -Match 'make_list\(tostring\(x_PricingBlockSize\)\)' -Because 'make_list() skips null values, which would shift the sizes against the keys'
    }
}
