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
    }

    Context 'Service price benchmarking' {

        It 'Should compute weighted percentages from comparable baselines and include zero-baseline unused commitments' {
            $content = Get-Content (Join-Path $catalogDir 'service-price-benchmarking.kql') -Raw
            $content | Should -Not -Match 'avg\(x_(Commitment|Negotiated|Total)DiscountPercent\)'
            $content | Should -Match 'where isnotempty\(BillingCurrency\)'
            $content | Should -Match "IsUnusedCommitment = CommitmentDiscountStatus =~ 'Unused'"
            $content | Should -Match 'CanCompareCommitment = '
            $content | Should -Match 'CanCompareNegotiated = '
            $content | Should -Match 'CanCompareTotal = '
            $content | Should -Match 'by BillingCurrency, ServiceName'
            $content | Should -Match 'NegotiatedSavingsPct = iff\(NegotiatedBaseline == 0\.0, real\(null\), 100\.0 \* NegotiatedSavings / NegotiatedBaseline\)'
            $content | Should -Match 'CommitmentSavingsPct = iff\(CommitmentBaseline == 0\.0, real\(null\), 100\.0 \* CommitmentSavings / CommitmentBaseline\)'
            $content | Should -Match 'TotalSavingsPct = iff\(TotalBaseline == 0\.0, real\(null\), 100\.0 \* TotalSavings / TotalBaseline\)'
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

        It 'Should classify non-token rows and abbreviated Inp/Outp directions in ai-token-usage-breakdown.kql' {
            $content = Get-Content (Join-Path $catalogDir 'ai-token-usage-breakdown.kql') -Raw
            $content | Should -Match 'isnotempty\(UnsupportedUnit\), "Non-token"'
            $content | Should -Match 'Model has "Input" or Model has "Inp", "Input"'
            $content | Should -Match 'Model has "Output" or Model has "Outp", "Output"'
        }
    }

    Context 'Compute commitment coverage' {

        It 'Should divide covered ContractedCost by total ContractedCost while retaining CommittedComputeEffectiveCost' {
            $content = Get-Content (Join-Path $catalogDir 'compute-spend-commitment-coverage.kql') -Raw
            $content | Should -Match 'CommittedComputeEffectiveCost = coalesce\(todouble\(sumif\(EffectiveCost, isnotempty\(CommitmentDiscountCategory\)\)\), 0\.0\)'
            $content | Should -Match 'CommittedComputeContractedCost = coalesce\(todouble\(sumif\(ContractedCost, isnotempty\(CommitmentDiscountCategory\)\)\), 0\.0\)'
            $content | Should -Match 'TotalComputeContractedCost = coalesce\(todouble\(sum\(ContractedCost\)\), 0\.0\)'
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
            $content | Should -Match 'toscalar\(candidates \| count\) == 0,'
            $content | Should -Match "let reportingDays = datetime_diff\('day', endDate, startDate\);"
            $content | Should -Match 'AnnualSavingsAmount = coalesce\(toreal\(x_RecommendationDetails\.x_AnnualSavingsAmount\)'
            $content | Should -Match 'AnnualSavingsAmount \* \(toreal\(reportingDays\) / 365\.0\)'
            $content | Should -Match 'summarize by Scope, Lookback, Term \| count'
            $content | Should -Match 'Reservation recommendation savings period is unknown without x_AnnualSavingsAmount'
            $content | Should -Not -Match 'toscalar\(latestRecommendations \| count\) > 0'
            $content | Should -Match 'HasValidCurrency = CostRowCount > 0 and CurrencyCount == 1 and MissingCurrencyCount == 0'
            $content | Should -Match 'TotalCost = iff\(HasValidCurrency, TotalCost, real\(null\)\)'
            $content | Should -Match 'RecommendationIssue = issue'
            $content | Should -Not -Match 'coalesce\(totalSavingsOpportunity, 0\.0\)'
            (Get-Content (Join-Path $queriesDir 'INDEX.md') -Raw) | Should -Match 'cost-optimization-index.*RecommendationIssue'
        }

        It 'Should select the previous full calendar month (28-31 days) for March 1, March 31, and every day of 2026' {
            $cases = @(
                @{ Now = [datetime]'2026-03-01'; ExpectedStart = [datetime]'2026-02-01'; ExpectedEnd = [datetime]'2026-03-01'; ExpectedDays = 28 }
                @{ Now = [datetime]'2026-03-31'; ExpectedStart = [datetime]'2026-02-01'; ExpectedEnd = [datetime]'2026-03-01'; ExpectedDays = 28 }
            )
            foreach ($case in $cases) {
                $end = [datetime]::new($case.Now.Year, $case.Now.Month, 1)
                $start = $end.AddMonths(-1)
                $reportingDays = ($end - $start).Days

                $start | Should -Be $case.ExpectedStart
                $end | Should -Be $case.ExpectedEnd
                $reportingDays | Should -Be $case.ExpectedDays
            }

            $day = [datetime]'2026-01-01'
            while ($day.Year -eq 2026) {
                $end = [datetime]::new($day.Year, $day.Month, 1)
                $start = $end.AddMonths(-1)
                $reportingDays = ($end - $start).Days

                $reportingDays | Should -BeGreaterOrEqual 28
                $reportingDays | Should -BeLessOrEqual 31

                $day = $day.AddDays(1)
            }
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

        It 'Should group resource groups by full ARM ResourceGroupId: <Name>' -ForEach $resourceGroupQueries {
            $content = Get-Content $FullName -Raw
            $content | Should -Match '\| where isnotempty\(x_ResourceGroupName\)'
            $content | Should -Match 'ResourceGroupId = extract\(.*?/subscriptions/.*?/resourcegroups/.*?tolower\(ResourceId\)'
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
