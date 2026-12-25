# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for the FinOps hub KQL query catalog fixes (#2491).
    Validates static structural and semantic contracts across src/queries/catalog, INDEX.md, and KPI.md
    without requiring a live Data Explorer cluster.
#>

Describe 'QueryCatalog' {

    BeforeDiscovery {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $catalogDir = Join-Path $repoRoot 'src/queries/catalog'

        $currencyQueries = @(
            'ai-cost-by-application.kql'
            'ai-daily-trend.kql'
            'ai-model-cost-comparison.kql'
            'ai-token-usage-breakdown.kql'
            'cost-anomaly-detection.kql'
            'cost-by-financial-hierarchy.kql'
            'cost-by-region-trend.kql'
            'cost-forecasting-model.kql'
            'monthly-cost-change-percentage.kql'
            'monthly-cost-trend.kql'
            'quarterly-cost-by-resource-group.kql'
            'service-price-benchmarking.kql'
            'top-resource-groups-by-cost.kql'
            'top-resource-types-by-cost.kql'
            'top-services-by-cost.kql'
        ) | ForEach-Object { @{ Name = $_; FullName = (Join-Path $catalogDir $_) } }

        $topNQueries = @(
            'cost-by-financial-hierarchy.kql'
            'quarterly-cost-by-resource-group.kql'
            'top-resource-groups-by-cost.kql'
            'top-resource-types-by-cost.kql'
            'top-services-by-cost.kql'
        ) | ForEach-Object { @{ Name = $_; FullName = (Join-Path $catalogDir $_) } }

        $aiQueries = @(
            'ai-cost-by-application.kql'
            'ai-daily-trend.kql'
            'ai-model-cost-comparison.kql'
            'ai-token-usage-breakdown.kql'
        ) | ForEach-Object { @{ Name = $_; FullName = (Join-Path $catalogDir $_) } }

        $storageQueries = @(
            'cost-per-gb-stored.kql'
            'storage-tier-distribution.kql'
        ) | ForEach-Object { @{ Name = $_; FullName = (Join-Path $catalogDir $_) } }
    }

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $queriesDir = Join-Path $repoRoot 'src/queries'
        $catalogDir = Join-Path $queriesDir 'catalog'
    }

    Context 'Catalog integrity and MACC removal' {

        It 'Should remove macc-consumption-vs-commitment.kql and all catalog references' {
            Test-Path (Join-Path $catalogDir 'macc-consumption-vs-commitment.kql') | Should -BeFalse
            (Get-Content (Join-Path $queriesDir 'INDEX.md') -Raw) | Should -Not -Match 'macc-consumption-vs-commitment'
            (Get-Content (Join-Path $queriesDir 'KPI.md') -Raw) | Should -Not -Match 'macc-consumption-vs-commitment'
        }

        It 'Should keep INDEX.md query count synchronized with src/queries/catalog' {
            $kqlCount = (Get-ChildItem $catalogDir -Filter '*.kql' -File).Count
            $index = Get-Content (Join-Path $queriesDir 'INDEX.md') -Raw
            $index | Should -Match "contains $kqlCount scenario-specific"
        }
    }

    Context 'Forecasting horizon' {

        It 'Should extend the make-series endpoint past endDate while keeping the exclusive historical filter' {
            $content = Get-Content (Join-Path $catalogDir 'cost-forecasting-model.kql') -Raw
            $content | Should -Match 'ChargePeriodStart >= startDate and ChargePeriodStart < endDate'
            $content | Should -Match 'let forecastEndDate = endDate \+ \(forecastPeriods - 1\) \* interval;'
            $content | Should -Match 'from startDate to forecastEndDate step interval by BillingCurrency'
        }
    }

    Context 'Storage capacity meters and binary unit conversion' {

        It 'Should restrict capacity math to verified /Month units and separate non-capacity charges: <Name>' -ForEach $storageQueries {
            $content = Get-Content $FullName -Raw
            $content | Should -Match "'GB/Month', 'GiB/Month'"
            $content | Should -Match "'TB/Month', 'TiB/Month'"
            $content | Should -Match "'PB/Month', 'PiB/Month'"
            $content | Should -Match "'MB/Month', 'MiB/Month'"
            $content | Should -Match "'KB/Month', 'KiB/Month'"
            $content | Should -Match 'sumif\(EffectiveCost, not\(tmp_IsCapacityMeter\)\)'
            $content | Should -Match 'sumif\(tmp_CapacityGBMonths, tmp_IsCapacityMeter\)'
            $content | Should -Not -Match '1\.073741824'
        }
    }

    Context 'Service price benchmarking' {

        It 'Should compute weighted percentages after aggregation and include zero-baseline unused commitments' {
            $content = Get-Content (Join-Path $catalogDir 'service-price-benchmarking.kql') -Raw
            $content | Should -Not -Match 'avg\(x_(Commitment|Negotiated|Total)DiscountPercent\)'
            $content | Should -Match "CommitmentDiscountStatus == 'Unused'"
            $content | Should -Match 'by BillingCurrency, ServiceName'
            $content | Should -Match 'iff\(ListCost == 0\.0, real\(null\), NegotiatedSavings \* 100\.0 / ListCost\)'
            $content | Should -Match 'iff\(ContractedCost == 0\.0, real\(null\), CommitmentSavings \* 100\.0 / ContractedCost\)'
            $content | Should -Match 'iff\(ListCost == 0\.0, real\(null\), TotalSavings \* 100\.0 / ListCost\)'
        }
    }

    Context 'AI OpenAI metadata, token units, and non-token separation' {

        It 'Should match OpenAI across service, subcategory, and product metadata and isolate token charges: <Name>' -ForEach $aiQueries {
            $content = Get-Content $FullName -Raw
            $content | Should -Match 'ServiceName has "OpenAI" or x_SkuMeterSubcategory has "OpenAI" or x_SkuDescription has "OpenAI"'
            $content | Should -Match 'tmp_IsTokenMeter'
            $content | Should -Match 'tmp_TokenMultiplier'
            $content | Should -Match 'NonTokenCost|NonTokenEffectiveCost'
            $content | Should -Match 'sumif\(tmp_NormalizedTokens, tmp_HasNormalizedTokenCount\)'
            $content | Should -Match 'sumif\(EffectiveCost, not\(tmp_HasNormalizedTokenCount\)\)'
        }

        It 'Should derive Model from SkuMeter before fallback metadata in model comparison and token breakdown' {
            foreach ($file in @('ai-model-cost-comparison.kql', 'ai-token-usage-breakdown.kql')) {
                $content = Get-Content (Join-Path $catalogDir $file) -Raw
                $content | Should -Match 'isnotempty\(SkuMeter\), SkuMeter'
                $content | Should -Match 'extend Model = iff\(isnotempty\(tmp_MeterText\), tmp_MeterText, "Unknown"\)'
                $content | Should -Not -Match 'extend Model = x_SkuDescription'
            }
        }

        It 'Should classify non-token meters and abbreviated Inp/Outp directions in ai-token-usage-breakdown.kql' {
            $content = Get-Content (Join-Path $catalogDir 'ai-token-usage-breakdown.kql') -Raw
            $content | Should -Match 'not\(tmp_IsTokenMeter\), "Non-token"'
            $content | Should -Match 'Model has "Input" or Model has "Inp", "Input"'
            $content | Should -Match 'Model has "Output" or Model has "Outp", "Output"'
        }
    }

    Context 'Compute commitment coverage' {

        It 'Should divide covered ContractedCost by total ContractedCost' {
            $content = Get-Content (Join-Path $catalogDir 'compute-spend-commitment-coverage.kql') -Raw
            $content | Should -Match 'CommittedComputeContractedCost = coalesce\(todouble\(sumif\(ContractedCost, isnotempty\(CommitmentDiscountCategory\)\)\), 0\.0\)'
            $content | Should -Match 'TotalComputeContractedCost = todouble\(sum\(ContractedCost\)\)'
            $content | Should -Not -Match 'CommittedComputeEffectiveCost'
        }
    }

    Context 'Cost Optimization Index (COIN)' {

        It 'Should suppress monetary totals on mixed/missing currencies, require recommendation evidence, and deduplicate overlaps' {
            $content = Get-Content (Join-Path $catalogDir 'cost-optimization-index.kql') -Raw
            $content | Should -Match 'HasSingleCurrency = CurrencyCount == 1 and MissingCurrencyRows == 0'
            $content | Should -Match 'TotalCost = iff\(HasSingleCurrency, TotalCostRaw, real\(null\)\)'
            $content | Should -Match 'TotalSavingsOpportunity = iff\(HasSingleCurrency and hasUnambiguousRecs, totalSavingsOpportunityRaw, real\(null\)\)'
            $content | Should -Match 'rawRecCount > 0'
            $content | Should -Match 'selectedScopeCount == 1'
            $content | Should -Match 'termMissingLookbackCount == 0'
            $content | Should -Match 'tmp_SkuTerm == targetTermMonths'
            $content | Should -Match 'arg_max\(tmp_SnapshotTime, tmp_Savings, tmp_Lookback\)'
            $content | Should -Not -Match 'coalesce\(totalSavingsOpportunity, 0\.0\)'
        }
    }

    Context 'Currency preservation across monetary cost queries' {

        It 'Should group or partition by BillingCurrency: <Name>' -ForEach $currencyQueries {
            $content = Get-Content $FullName -Raw
            $content | Should -Match '\bBillingCurrency\b'
        }

        It 'Should guard prev() comparisons against crossing BillingCurrency boundaries in monthly-cost-change-percentage.kql' {
            $content = Get-Content (Join-Path $catalogDir 'monthly-cost-change-percentage.kql') -Raw
            $content | Should -Match 'PreviousCurrency = prev\(BillingCurrency\)'
            $content | Should -Match 'PreviousCurrency == BillingCurrency'
            $content | Should -Match 'isnull\(PreviousBilledCost\) or PreviousBilledCost == 0\.0'
            $content | Should -Match 'isnull\(PreviousEffectiveCost\) or PreviousEffectiveCost == 0\.0'
        }

        It 'Should rank top N within each BillingCurrency: <Name>' -ForEach $topNQueries {
            $content = Get-Content $FullName -Raw
            $content | Should -Match 'row_number\(1, prev\(BillingCurrency\) != BillingCurrency\)'
            $content | Should -Match 'where tmp_Rank <= N'
        }
    }
}
