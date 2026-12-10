# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for #1736 (Prices_transform row fan-out) and #1625 (commitment discount eligibility
    computed from a per-invocation partial view of Prices_raw).
    Text-pattern checks, like HubsReservationPriceBackfill.Tests.ps1.
#>

Describe 'HubsPriceTransformLookups' {

    BeforeDiscovery {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $scriptsPath = Join-Path $repoRoot 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/scripts'
        $ingestionFiles = @('IngestionSetup_v1_0.kql', 'IngestionSetup_v1_2.kql') | ForEach-Object {
            @{ Name = $_; FullName = (Join-Path $scriptsPath $_) }
        }
    }

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $analyticsPath = Join-Path $repoRoot 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics'
    }

    Context 'Savings plan price lookup (#1736)' {

        It 'Should dedupe the Consumption side with take_any, not distinct: <Name>' -ForEach $ingestionFiles {
            $content = Get-Content -Path $FullName -Raw
            $content | Should -Match "lookup kind=leftouter \(prices \| where x_SkuPriceType == 'Consumption'[^\n]*summarize take_any\(ListUnitPrice\), take_any\(ContractedUnitPrice\), take_any\(x_BaseUnitPrice\) by tmp_SavingsPlanKey\)" -Because 'distinct over price columns leaves several rows per key and fans out SavingsPlan rows'
            $content | Should -Not -Match '\| distinct tmp_SavingsPlanKey' -Because 'distinct over price columns is the #1736 fan-out bug'
        }

        It 'Should keep the savings plan meter prefilter on the dimension side: <Name>' -ForEach $ingestionFiles {
            $content = Get-Content -Path $FullName -Raw
            $content | Should -Match "'Consumption' \| where x_SkuMeterId in \(spMeters\) \| summarize take_any" -Because 'limits the aggregation to savings plan meters on the ingestion hot path'
        }

        It 'Should include billing profile and currency in the savings plan key: <Name>' -ForEach $ingestionFiles {
            $content = Get-Content -Path $FullName -Raw
            $content | Should -Match 'tmp_SavingsPlanKey = strcat\([^\n]*x_BillingProfileId[^\n]*Currency' -Because 'one billing profile or currency must not pick up another one''s price'
        }
    }

    Context 'Commitment discount eligibility (#1625)' {

        It 'Should source eligibility from the CommitmentDiscountEligibility table: <Name>' -ForEach $ingestionFiles {
            $content = Get-Content -Path $FullName -Raw
            # The meter is tested against sets built from the table instead of joining it (#2475)
            $because = 'deriving eligibility only from the invocation''s partial Prices_raw gives wrong results for multi-file exports'
            $content | Should -Match "let spendEligibleMeters = materialize\(CommitmentDiscountEligibility \| where x_CommitmentDiscountSpendEligibility == 'Eligible' \| project MeterId\)" -Because $because
            $content | Should -Match "let spendNotEligibleMeters = materialize\(CommitmentDiscountEligibility \| where x_CommitmentDiscountSpendEligibility == 'Not Eligible' \| project MeterId\)" -Because $because
            $content | Should -Match "let usageEligibleMeters = materialize\(CommitmentDiscountEligibility \| where x_CommitmentDiscountUsageEligibility == 'Eligible' \| project MeterId\)" -Because $because
            $content | Should -Match "let usageNotEligibleMeters = materialize\(CommitmentDiscountEligibility \| where x_CommitmentDiscountUsageEligibility == 'Not Eligible' \| project MeterId\)" -Because $because
            $content | Should -Match "tmp_MeterId in \(spendEligibleMeters\), 'Eligible'"
            $content | Should -Match "tmp_MeterId in \(spendNotEligibleMeters\), 'Not Eligible'"
            $content | Should -Match "tmp_MeterId in \(usageEligibleMeters\), 'Eligible'"
            $content | Should -Match "tmp_MeterId in \(usageNotEligibleMeters\), 'Not Eligible'"
        }

        It 'Should lowercase the price sheet meter ID before the set test: <Name>' -ForEach $ingestionFiles {
            $content = Get-Content -Path $FullName -Raw
            $content | Should -Match 'extend tmp_MeterId = tolower\(x_SkuMeterId\)' -Because '`in` is case-sensitive and the open data has lowercase meter IDs'
        }

        It 'Should only have lowercase meter IDs in the open data' {
            $csv = Join-Path $repoRoot 'src/open-data/CommitmentDiscountEligibility.csv'
            $upper = @(Get-Content -Path $csv | Select-Object -Skip 1 | Where-Object { $_ -cmatch '^"?[^",]*[A-Z]' } | Select-Object -First 5)
            $upper | Should -BeNullOrEmpty -Because 'the price transform tests lowercase meter IDs against this data with the case-sensitive `in` operator'
        }

        It 'Should fall back to pricesheet-derived eligibility when the meter is missing: <Name>' -ForEach $ingestionFiles {
            $content = Get-Content -Path $FullName -Raw
            $content | Should -Match "iff\(x_SkuMeterId in \(spMeters\), 'Eligible', 'Not Eligible'\)" -Because 'Azure Government/China and new meters are not in the open data'
            $content | Should -Match "x_SkuPriceType == 'ReservedInstance', 'Not Eligible'," -Because 'a reservation price row is never eligible for a reservation itself'
            $content | Should -Match "iff\(x_SkuMeterId in \(riMeters\), 'Eligible', 'Not Eligible'\)"
        }

        It 'Should create and populate the table for ADF, Fabric, and local hubs' {
            Get-Content -Path (Join-Path $analyticsPath 'scripts/IngestionSetup_HubInfra.kql') -Raw | Should -Match '\.create-merge table CommitmentDiscountEligibility'
            Get-Content -Path (Join-Path $analyticsPath 'scripts/IngestionSetup_OpenDataExternal.kql') -Raw | Should -Match '\.set-or-replace CommitmentDiscountEligibility'
            Get-Content -Path (Join-Path $analyticsPath 'app.bicep') -Raw | Should -Match '\.set-or-replace CommitmentDiscountEligibility'
        }

        It 'Should run the ADF activity before Ingestion Complete' {
            $bicep = Get-Content -Path (Join-Path $analyticsPath 'app.bicep') -Raw
            $bicep | Should -Match "name: 'Update CommitmentDiscountEligibility in ADX'"
            $bicep | Should -Match "(?s)\{ // Ingestion Complete.*?activity: 'Update CommitmentDiscountEligibility in ADX'"
        }
    }

    Context 'Open data without a join on the full row set (#2475)' {

        BeforeDiscovery {
            $transforms = @(
                @{ Name = 'Prices_transform_v1_0'; File = 'IngestionSetup_v1_0.kql'; BlockSize = 'todecimal\(tostring\(pricingUnitSizes\[tmp_PricingUnitIndex\]\)\), decimal\(null\)' }
                @{ Name = 'Prices_transform_v1_2'; File = 'IngestionSetup_v1_2.kql'; BlockSize = 'toreal\(pricingUnitSizes\[tmp_PricingUnitIndex\]\), real\(null\)' }
            )
        }

        Context '<Name>' -ForEach $transforms {

            BeforeAll {
                $script = Get-Content -Path (Join-Path $analyticsPath "scripts/$File") -Raw
                $pricesTransform = [regex]::Match($script, "(?ms)^$Name\(\)\r?\n\{(.*?)^\}").Groups[1].Value
            }

            It 'Should find the function body' {
                $pricesTransform | Should -Not -BeNullOrEmpty
            }

            It 'Should not join the open-data tables to every price row' {
                $pricesTransform | Should -Not -Match '(lookup|join) kind=\w+ \(commitmentEligibility\)' -Because 'a join on the full row set makes large price sheet files fail with "Engine under memory pressure"'
                $pricesTransform | Should -Not -Match '(lookup|join) kind=\w+ \(CommitmentDiscountEligibility' -Because 'a join on the full row set makes large price sheet files fail with "Engine under memory pressure"'
                $pricesTransform | Should -Not -Match '(lookup|join) kind=\w+ \(PricingUnits' -Because 'a join on the full row set makes large price sheet files fail with "Engine under memory pressure"'
            }

            It 'Should map pricing units by array index and guard a missing unit' {
                $pricesTransform | Should -Match 'array_index_of\(pricingUnitKeys, x_PricingUnitDescription\)'
                $pricesTransform | Should -Match "iff\(tmp_PricingUnitIndex >= 0, $BlockSize\)" -Because 'a negative array index counts from the end of the array'
                $pricesTransform | Should -Match "iff\(tmp_PricingUnitIndex >= 0, tostring\(pricingUnitNames\[tmp_PricingUnitIndex\]\), ''\)"
            }

            It 'Should keep the pricing unit lists aligned when a block size is null' {
                $pricesTransform | Should -Match 'make_list\(tostring\(x_PricingBlockSize\)\)' -Because 'make_list() skips null values, which would shift the sizes against the keys'
            }
        }
    }
}
