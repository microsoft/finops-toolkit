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
            'top-commitment-transactions.kql'
            'top-other-transactions.kql'
            'top-resource-groups-by-cost.kql'
            'top-resource-types-by-cost.kql'
            'top-services-by-cost.kql'
        ) | ForEach-Object { @{ Name = $_; FullName = (Join-Path $catalogDir $_) } }

        $topNQueries = @(
            'cost-by-financial-hierarchy.kql'
            'quarterly-cost-by-resource-group.kql'
            'top-commitment-transactions.kql'
            'top-other-transactions.kql'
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

        $resourceGroupQueries = @(
            @{ Name = 'top-resource-groups-by-cost.kql'; Month = '' }
            @{ Name = 'quarterly-cost-by-resource-group.kql'; Month = ', x_ChargeMonth' }
        ) | ForEach-Object {
            @{ Name = $_.Name; Month = $_.Month; FullName = (Join-Path $catalogDir $_.Name) }
        }

        $previousMonthDefaultQueries = @(
            'ai-cost-by-application.kql'
            'ai-model-cost-comparison.kql'
            'ai-token-usage-breakdown.kql'
            'compute-spend-commitment-coverage.kql'
            'cost-by-financial-hierarchy.kql'
            'cost-by-region-trend.kql'
            'cost-per-gb-stored.kql'
            'service-price-benchmarking.kql'
            'storage-tier-distribution.kql'
            'top-commitment-transactions.kql'
            'top-other-transactions.kql'
            'top-resource-groups-by-cost.kql'
            'top-resource-types-by-cost.kql'
            'top-services-by-cost.kql'
        ) | ForEach-Object { @{ Name = $_; FullName = (Join-Path $catalogDir $_) } }
    }

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $queriesDir = Join-Path $repoRoot 'src/queries'
        $catalogDir = Join-Path $queriesDir 'catalog'
    }

    Context 'Catalog integrity and MACC backward compatibility' {

        It 'Should preserve macc-consumption-vs-commitment.kql and its catalog references for backward compatibility' {
            Test-Path (Join-Path $catalogDir 'macc-consumption-vs-commitment.kql') | Should -BeTrue
            (Get-Content (Join-Path $queriesDir 'INDEX.md') -Raw) | Should -Match 'macc-consumption-vs-commitment'
            (Get-Content (Join-Path $queriesDir 'KPI.md') -Raw) | Should -Match 'macc-consumption-vs-commitment'
        }

        It 'Should keep INDEX.md query count synchronized with src/queries/catalog' {
            $kqlCount = (Get-ChildItem $catalogDir -Filter '*.kql' -File).Count
            $index = Get-Content (Join-Path $queriesDir 'INDEX.md') -Raw
            $index | Should -Match "contains $kqlCount scenario-specific"
        }
    }

    Context 'Forecasting horizon' {

        It 'Should extend the exclusive make-series endpoint by forecastPeriods * interval while keeping the historical filter' {
            $content = Get-Content (Join-Path $catalogDir 'cost-forecasting-model.kql') -Raw
            $content | Should -Match 'where isnotempty\(BillingCurrency\)'
            $content | Should -Match 'ChargePeriodStart >= startDate and ChargePeriodStart < endDate'
            $content | Should -Match 'let forecastEnd = endDate \+ forecastPeriods \* interval;'
            $content | Should -Match 'from startDate to forecastEnd step interval by BillingCurrency'
        }
    }

    Context 'Storage capacity meters and binary unit conversion' {

        It 'Should restrict capacity math to verified /Month units on a consistent binary GiB-month basis: <Name>' -ForEach $storageQueries {
            $content = Get-Content $FullName -Raw
            $content | Should -Match "CapacityUnit = extract\(@'\(\?i\)\^\\s\*\(\[KMGTP\]i\?B\)"
            $content | Should -Match "CapacityUnit in~ \('KB', 'KiB'\), 1\.0 / 1048576\.0"
            $content | Should -Match "CapacityUnit in~ \('MB', 'MiB'\), 1\.0 / 1024\.0"
            $content | Should -Match "CapacityUnit in~ \('GB', 'GiB'\), 1\.0"
            $content | Should -Match "CapacityUnit in~ \('TB', 'TiB'\), 1024\.0"
            $content | Should -Match "CapacityUnit in~ \('PB', 'PiB'\), 1048576\.0"
            $content | Should -Match 'CapacityStorageCost = coalesce\(todouble\(sumif\(EffectiveCost, isnotnull\(GBMonths\)\)\), 0\.0\)'
            $content | Should -Match 'OtherStorageCost = coalesce\(todouble\(sumif\(EffectiveCost, isnull\(GBMonths\)\)\), 0\.0\)'
            $content | Should -Not -Match '1\.073741824'
        }

        It 'Should project only the used columns inside materialize() in storage-tier-distribution.kql' {
            $content = Get-Content (Join-Path $catalogDir 'storage-tier-distribution.kql') -Raw
            $content | Should -Match '\|\s*project BillingCurrency, TierBucket, EffectiveCost, GBMonths\s*\r?\n\);'
        }
    }

    Context 'Anomaly detection query' {

        It 'Should keep the anomalychart render statement commented out in cost-anomaly-detection.kql' {
            $content = Get-Content (Join-Path $catalogDir 'cost-anomaly-detection.kql') -Raw
            $content | Should -Match '(?m)^// \| render anomalychart with \(xcolumn=ChargePeriodStart, ycolumns=CostSeries, series=BillingCurrency, anomalycolumns=anomalies\)\r?$'
            $content | Should -Not -Match '(?m)^\s*\| render\b'
        }
    }

    Context 'Service price benchmarking' {

        It 'Should compute rounded weighted percentages from comparable baselines and zero-baseline unused commitments' {
            $content = Get-Content (Join-Path $catalogDir 'service-price-benchmarking.kql') -Raw
            $content | Should -Not -Match 'avg\(x_(Commitment|Negotiated|Total)DiscountPercent\)'
            $content | Should -Match 'where isnotempty\(BillingCurrency\)'
            $content | Should -Match "IsUnusedCommitment = CommitmentDiscountStatus =~ 'Unused'"
            $content | Should -Match 'ListBaseline = iff\(IsUnusedCommitment, 0\.0, toreal\(ListCost\)\)'
            $content | Should -Match 'ContractedBaseline = iff\(IsUnusedCommitment, 0\.0, toreal\(ContractedCost\)\)'
            $content | Should -Match 'CanCompareCommitment = '
            $content | Should -Match 'CanCompareNegotiated = '
            $content | Should -Match 'CanCompareTotal = '
            $content | Should -Match 'CommitmentSavings = coalesce\(sumif\(ContractedBaseline - toreal\(EffectiveCost\), CanCompareCommitment\), 0\.0\)'
            $content | Should -Match 'NegotiatedSavings = coalesce\(sumif\(ListBaseline - ContractedBaseline, CanCompareNegotiated\), 0\.0\)'
            $content | Should -Match 'TotalSavings = coalesce\(sumif\(ListBaseline - toreal\(EffectiveCost\), CanCompareTotal\), 0\.0\)'
            $content | Should -Match 'CommitmentBaseline = coalesce\(sumif\(ContractedBaseline, CanCompareCommitment\), 0\.0\)'
            $content | Should -Match 'NegotiatedBaseline = coalesce\(sumif\(ListBaseline, CanCompareNegotiated\), 0\.0\)'
            $content | Should -Match 'TotalBaseline = coalesce\(sumif\(ListBaseline, CanCompareTotal\), 0\.0\)'
            $content | Should -Match 'by BillingCurrency, ServiceName'
            $content | Should -Match 'NegotiatedSavings = round\(NegotiatedSavings, 2\)'
            $content | Should -Match 'CommitmentSavings = round\(CommitmentSavings, 2\)'
            $content | Should -Match 'TotalSavings = round\(TotalSavings, 2\)'
            $content | Should -Match 'NegotiatedSavingsPct = iff\(NegotiatedBaseline == 0\.0, real\(null\), round\(100\.0 \* NegotiatedSavings / NegotiatedBaseline, 2\)\)'
            $content | Should -Match 'CommitmentSavingsPct = iff\(CommitmentBaseline == 0\.0, real\(null\), round\(100\.0 \* CommitmentSavings / CommitmentBaseline, 2\)\)'
            $content | Should -Match 'TotalSavingsPct = iff\(TotalBaseline == 0\.0, real\(null\), round\(100\.0 \* TotalSavings / TotalBaseline, 2\)\)'
            $content | Should -Match 'very large negative'
        }
    }

    Context 'AI OpenAI metadata, token units, and non-token separation' {

        It 'Should match OpenAI across service, subcategory, and product metadata and accept token Units: <Name>' -ForEach $aiQueries {
            $content = Get-Content $FullName -Raw
            $content | Should -Match 'tmp_ServiceName = tostring\(column_ifexists\("ServiceName", ""\)\)'
            $content | Should -Match 'tmp_SkuMeter = tostring\(column_ifexists\("SkuMeter", ""\)\)'
            $content | Should -Match 'tmp_ServiceName has "OpenAI" or x_SkuMeterSubcategory has "OpenAI" or x_SkuDescription has "OpenAI"'
            $content | Should -Match 'TokensPerUnit = case\('
            $content | Should -Match 'ConsumedUnit =~ "Units" and \(tmp_SkuMeter has_any \("Token", "Tokens"\) or x_SkuMeterSubcategory has_any \("Token", "Tokens"\)\), 1\.0'
            $content | Should -Match 'UnsupportedUnit = iff\(isnull\(TokensPerUnit\), coalesce\(trim\(" ", ConsumedUnit\), "Unknown"\), ""\)'
            $content | Should -Match 'by [^\r\n]+, UnsupportedUnit'
            $content | Should -Match 'iff\(isempty\(UnsupportedUnit\), (TokenCount|DailyTokens), real\(null\)\)'
        }

        It 'Should derive Model from SkuMeter before fallback metadata in model comparison and token breakdown' {
            foreach ($file in @('ai-model-cost-comparison.kql', 'ai-token-usage-breakdown.kql')) {
                $content = Get-Content (Join-Path $catalogDir $file) -Raw
                $content | Should -Match 'tmp_SkuMeter = tostring\(column_ifexists\("SkuMeter", ""\)\)'
                $content | Should -Match 'isnotempty\(tmp_SkuMeter\), tmp_SkuMeter'
                $content | Should -Not -Match 'extend Model = x_SkuDescription'
            }
        }

        It 'Should classify non-token rows and abbreviated Input/Output directions in ai-token-usage-breakdown.kql' {
            $content = Get-Content (Join-Path $catalogDir 'ai-token-usage-breakdown.kql') -Raw
            $content | Should -Match 'isnotempty\(UnsupportedUnit\), "Non-token"'
            $content | Should -Match 'Model has_any \("Input", "Inp", "Inpt"\), "Input"'
            $content | Should -Match 'Model has_any \("Output", "Outp", "Outpt", "Opt"\), "Output"'
        }
    }

    Context 'Compute commitment coverage' {

        It 'Should divide covered ContractedCost by total ContractedCost excluding unused commitments while retaining CommittedComputeEffectiveCost' {
            $content = Get-Content (Join-Path $catalogDir 'compute-spend-commitment-coverage.kql') -Raw
            $content | Should -Match 'CommittedComputeEffectiveCost = coalesce\(todouble\(sumif\(EffectiveCost, isnotempty\(CommitmentDiscountCategory\)\)\), 0\.0\)'
            $content | Should -Match "CommittedComputeContractedCost = coalesce\(todouble\(sumif\(ContractedCost, isnotempty\(CommitmentDiscountCategory\) and CommitmentDiscountStatus !~ 'Unused'\)\), 0\.0\)"
            $content | Should -Match "TotalComputeContractedCost = coalesce\(todouble\(sumif\(ContractedCost, CommitmentDiscountStatus !~ 'Unused'\)\), 0\.0\)"
            $content | Should -Match '100\.0 \* CommittedComputeContractedCost / TotalComputeContractedCost'
            $content | Should -Match 'project BillingCurrency, CommittedComputeEffectiveCost, CommittedComputeContractedCost, TotalComputeContractedCost, CoveragePercent'
        }
    }

    Context 'Cost Optimization Index (COIN)' {

        It 'Should bound recommendation snapshots to the reporting window, support Advisor and x_-prefixed details, deduplicate, normalize explicit annual savings, and guard unknown savings periods' {
            $content = Get-Content (Join-Path $catalogDir 'cost-optimization-index.kql') -Raw
            $content | Should -Match 'x_RecommendationDate >= startDate and x_RecommendationDate < endDate'
            $content | Should -Match 'isnull\(x_RecommendationDate\) and x_IngestionTime >= startDate and x_IngestionTime < endDate'
            $content | Should -Match "x_SourceType == 'Microsoft-AdvisorCost'"
            $content | Should -Match 'x_ReservedResourceType'
            $content | Should -Not -Match 'e10b1381-5f0a-47ff-8c7b-37bd13d7c974'
            $content | Should -Match "let reservationLookback = 'P30D';"
            $content | Should -Match 'let reservationTerm = 12;'
            $content.IndexOf("x_SourceType == 'Microsoft-AdvisorCost'") | Should -BeLessThan $content.IndexOf('x_RecommendationDate >= startDate')
            $content | Should -Match 'x_CommitmentDiscountScope'
            $content | Should -Match 'x_Scope'
            $content | Should -Match 'hasDatedExports'
            $content | Should -Match 'latestExportDate'
            $content.IndexOf('x_RecommendationDate < endDate') | Should -BeLessThan $content.IndexOf('arg_max(')
            $snapshots = [regex]::Matches($content, '(?m)^\s*\| summarize arg_max\((?<date>x_IngestionTime|x_RecommendationDate), \*\) by (?<keys>[^\r\n]+)')
            $snapshots.Count | Should -Be 2
            $snapshots[0].Groups['date'].Value | Should -Be 'x_IngestionTime'
            $snapshots[1].Groups['date'].Value | Should -Be 'x_RecommendationDate'
            $content | Should -Match 'let startDate = startofmonth\(now\(\), -1\);'
            $content | Should -Match 'let endDate = startofmonth\(now\(\)\);'
            $content | Should -Not -Match 'startofmonth\(ago\(30d\)\)'
            $content | Should -Not -Match '\bLookbackDays\b'
            $content | Should -Match '(?m)^let exportRecommendations =\r?$'
            $content | Should -Match '(?m)^let scopedRecommendations =\r?$'
            $content | Should -Match 'toscalar\(scopedRecommendations \| count\) == 0,'
            $content | Should -Match 'toscalar\(candidates \| count\) == 0,'
            $content | Should -Match 'No reservation recommendations match reservationScope, reservationLookback, and reservationTerm; COIN is unavailable\.'
            $content | Should -Match "let reportingDays = datetime_diff\('day', endDate, startDate\);"
            $content | Should -Match 'AnnualSavingsAmount = coalesce\(toreal\(x_RecommendationDetails\.x_AnnualSavingsAmount\)'
            $content | Should -Match 'AnnualSavingsAmount \* \(toreal\(reportingDays\) / 365\.0\)'
            $content | Should -Match 'summarize by Scope, Lookback, Term \| count'
            $content | Should -Match 'Reservation recommendation savings period is unknown without x_AnnualSavingsAmount'
            $content | Should -Match 'enableRecommendations set to true'
            $content | Should -Not -Match 'toscalar\(latestRecommendations \| count\) > 0'
            $content | Should -Match 'HasValidCurrency = CostRowCount > 0 and CurrencyCount == 1 and MissingCurrencyCount == 0'
            $content | Should -Match 'TotalCost = iff\(HasValidCurrency, TotalCost, real\(null\)\)'
            $content | Should -Match 'RecommendationIssue = issue'
            $content | Should -Not -Match 'coalesce\(totalSavingsOpportunity, 0\.0\)'
            (Get-Content (Join-Path $queriesDir 'INDEX.md') -Raw) | Should -Match 'cost-optimization-index.*RecommendationIssue'
        }
    }

    Context 'Default reporting window' {

        It 'Should use startofmonth(now(), -1) as the default startDate in changed monthly queries: <Name>' -ForEach $previousMonthDefaultQueries {
            $content = Get-Content $FullName -Raw
            $content | Should -Match 'let startDate = startofmonth\(now\(\), -1\);'
            $content | Should -Not -Match 'startofmonth\(ago\(30d\)\)'
        }
    }

    Context 'Reservation recommendation breakdown' {

        It 'Should keep subscription, scope, and lookback in the snapshot key and projection' {
            $content = Get-Content (Join-Path $catalogDir 'reservation-recommendation-breakdown.kql') -Raw
            $snapshot = [regex]::Match($content, '(?m)^\| summarize arg_max\(x_RecommendationDate, \*\) by (?<keys>[^\r\n]+)')
            $snapshot.Success | Should -BeTrue
            foreach ($key in 'SubAccountId', 'x_CommitmentDiscountScope', 'x_LookbackPeriodDuration') {
                $snapshot.Groups['keys'].Value | Should -Match "\b$key\b"
            }
            $content | Should -Match '(?m)^\s*SubAccountId = tostring\(SubAccountId\)'
        }
    }

    Context 'Currency preservation, entity grouping, and per-currency ranking' {

        It 'Should preserve BillingCurrency: <Name>' -ForEach $currencyQueries {
            $content = Get-Content $FullName -Raw
            $content | Should -Match '\bBillingCurrency\b'
        }

        It 'Should require consecutive months within the same currency in monthly-cost-change-percentage.kql' {
            $content = Get-Content (Join-Path $catalogDir 'monthly-cost-change-percentage.kql') -Raw
            $content | Should -Match 'where isnotempty\(BillingCurrency\)'
            $content | Should -Match "prev\(BillingCurrency\) == BillingCurrency"
            $content | Should -Match "prev\(ChargePeriodStart\) == datetime_add\('month', -1, ChargePeriodStart\)"
            $content | Should -Match 'isnull\(PreviousBilledCost\) or PreviousBilledCost == 0\.0'
            $content | Should -Match 'isnull\(PreviousEffectiveCost\) or PreviousEffectiveCost == 0\.0'
        }

        It 'Should rank top N within each BillingCurrency: <Name>' -ForEach $topNQueries {
            $content = Get-Content $FullName -Raw
            $content | Should -Match 'where isnotempty\(BillingCurrency\)'
            $content | Should -Match 'CurrencyRank = row_number\(1, BillingCurrency != prev\(BillingCurrency\)\)'
            $content | Should -Match 'where CurrencyRank <= N'
        }

        It 'Should group resource groups by full ARM ResourceGroupId without regex and document exclusion of empty resource groups: <Name>' -ForEach $resourceGroupQueries {
            $content = Get-Content $FullName -Raw
            $content | Should -Match 'Rows without a resource group .* are excluded\.'
            $content | Should -Match '\| where isnotempty\(x_ResourceGroupName\)'
            $content | Should -Match 'ResourceGroupId = tolower\(strcat\(SubAccountId, "/resourcegroups/", x_ResourceGroupName\)\)'
            $content | Should -Not -Match 'extract\('
            $content | Should -Match '\| where isnotempty\(ResourceGroupId\)'
            $content | Should -Match "(?m)^\| summarize .* by BillingCurrency, ResourceGroupId$Month\r?$"
        }

        It 'Should count distinct non-empty ResourceId values in top-resource-types-by-cost.kql' {
            $content = Get-Content (Join-Path $catalogDir 'top-resource-types-by-cost.kql') -Raw
            $content | Should -Match 'ResourceCost = sum\(EffectiveCost\) by BillingCurrency, ResourceType, ResourceId'
            $content | Should -Match 'ResourceCount = countif\(isnotempty\(ResourceId\)\), EffectiveCost = sum\(ResourceCost\)'
        }

        It 'Should use case-insensitive !~ instead of tolower() in top-*-transactions.kql' {
            foreach ($file in @('top-commitment-transactions.kql', 'top-other-transactions.kql')) {
                $content = Get-Content (Join-Path $catalogDir $file) -Raw
                $content | Should -Match "ChargeCategory !~ 'Usage'"
                $content | Should -Not -Match 'tolower\(tostring\(ChargeCategory\)\)'
            }
        }
    }
}
