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

    It 'Excludes commitment purchases before calculating service savings and baselines' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'service-price-benchmarking' }).spec.query
        $filter = "| where not(ChargeCategory == 'Purchase' and isnotempty(CommitmentDiscountCategory))"
        $query.IndexOf($filter) | Should -BeGreaterOrEqual 0
        $query.IndexOf($filter) | Should -BeLessThan $query.IndexOf('| extend CanCompareCommitment')
        $query.IndexOf($filter) | Should -BeLessThan $query.IndexOf('| summarize')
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

    It 'Does not report unverified recommendation freshness as healthy or mask zero rows' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'data-freshness-check' }).spec.query
        $diagnostic = [regex]::Match($query, '(?m)^\| extend diagnostic_code = case\(.+').Value
        $diagnostic.StartsWith('| extend diagnostic_code = case(not(has_data),') | Should -BeTrue
        $diagnostic | Should -Match "dataset == 'Recommendations', 'RECOMMENDATIONS_FRESHNESS_UNKNOWN'"
    }

    It 'Identifies the subscription and recommendation variants in reservation results' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'reservation-recommendation-breakdown' }).spec.query
        $projection = [regex]::Match($query, '(?s)\| project\n(?<columns>.*?)(?:\n\||\z)').Groups['columns'].Value
        $projection | Should -Match '(?m)^\s*SubAccountId = tostring\(SubAccountId\)'
        $projection | Should -Match '(?m)^\s*x_CommitmentDiscountScope = '
        $projection | Should -Match '(?m)^\s*x_LookbackPeriodLabel = .*x_LookbackPeriodDuration'
    }

    It 'Selects bounded reservation snapshots without ranking unverified monetary amounts' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'reservation-recommendation-breakdown' }).spec.query
        $query | Should -Match "CurrencyIssue = 'Recommendation currency is unavailable; results are the latest 10 snapshots, not ranked by savings'"
        $query | Should -Not -Match '(?im)^\|\s*(top|order by|sort by).*(Savings|Cost)'
        $selection = [regex]::Match($query, '(?m)^\| order by (?<keys>[^\r\n]+)').Groups['keys'].Value
        $selection | Should -Match '^x_RecommendationDate desc, SubAccountId asc'
        foreach ($key in 'x_CommitmentDiscountScope', 'x_LookbackPeriodDuration', 'x_CommitmentDiscountNormalizedSize', 'x_SkuMeterId', 'x_SkuTerm', 'RegionId', 'x_CommitmentDiscountNormalizedGroup') {
            $selection | Should -Match "\b$key\b" -Because 'the cutoff must be deterministic for same-date variants'
        }
        $query.IndexOf('| take 10') | Should -BeGreaterThan $query.IndexOf('| order by')
        $query.IndexOf('| project') | Should -BeGreaterThan $query.IndexOf('| take 10')
    }

    It 'Counts each nonempty resource ID once and retains all charges' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'top-resource-types-by-cost' }).spec.query
        $query | Should -Match 'ResourceCost = sum\(EffectiveCost\) by BillingCurrency, ResourceType, ResourceId'
        $query | Should -Match 'ResourceCount = countif\(isnotempty\(ResourceId\)\), EffectiveCost = sum\(ResourceCost\)'
        $query | Should -Not -Match '\| where isnotempty\(ResourceId\)'
    }

    It 'Disambiguates subscription names with the subscription ID: <_>' -ForEach 'costs-enriched-base', 'top-commitment-transactions' {
        $name = $_
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq $name }).spec.query
        $expression = [regex]::Match($query, '(?m)^\| extend SubAccountNameUnique[^\r\n]+')
        $expression.Success | Should -BeTrue
        $expression.Value | Should -Match "split\(.*SubAccountId.*'/'\)\[2\]"
    }

    It 'Does not report partial token totals as complete evidence: <Name>' -ForEach @(
        @{ Name = 'ai-cost-by-application'; Tokens = 'TokenCount' }
        @{ Name = 'ai-daily-trend'; Tokens = 'DailyTokens' }
        @{ Name = 'ai-model-cost-comparison'; Tokens = 'TokenCount' }
        @{ Name = 'ai-token-usage-breakdown'; Tokens = 'TokenCount' }
    ) {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq $Name }).spec.query
        $summary = [regex]::Match($query, '(?s)\| summarize(?<aggregates>.*?)\s+by [^\r\n]*\bBillingCurrency\b').Groups['aggregates'].Value
        $summary | Should -Match 'IncompleteTokenQuantityRows = countif\(isnotnull\(TokensPerUnit\) and isnull\(toreal\(ConsumedQuantity\)\)\)'
        $query | Should -Match "$Tokens = iff\(isempty\(UnsupportedUnit\) and IncompleteTokenQuantityRows == 0, $Tokens, real\(null\)\)"
        $query | Should -Match '\| project-away IncompleteTokenQuantityRows'
    }

    It 'Keeps <_> unavailable without core-hour evidence' -ForEach 'HourlyCostPerCore', 'EffectiveAverageCostPerCore' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'compute-cost-per-core' }).spec.query
        $query | Should -Match "$_ = todouble\(iff\(IncompleteComputeUsageRows > 0 or isnull\(TotalCoreHours\) or TotalCoreHours == 0\.0, real\(null\),"
    }

    It 'Counts incomplete compute usage in the same billing-currency group as costs and hours' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'compute-cost-per-core' }).spec.query
        $summary = [regex]::Match($query, '(?s)\| summarize(?<aggregates>.*?)\s+by BillingCurrency').Groups['aggregates'].Value
        $summary | Should -Match 'IncompleteComputeUsageRows = countif\(tmp_IsVMUsage and isnull\(x_ConsumedCoreHours\)\)'
        $summary | Should -Match 'ComputeUsageEffectiveCost = todouble\(sumif\(EffectiveCost, tmp_IsVMUsage\)\)'
        $summary | Should -Match 'TotalCoreHours = todouble\(sum\(x_ConsumedCoreHours\)\)'
    }

    It 'Bounds COIN recommendations to the reporting end before selecting snapshots' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'cost-optimization-index' }).spec.query
        $query | Should -Match '\| where isnull\(x_RecommendationDate\) or x_RecommendationDate < endDate'
        $query.IndexOf('x_RecommendationDate < endDate') | Should -BeLessThan $query.IndexOf('arg_max(')
    }

    It 'Counts the latest COIN opportunity once, breaking snapshot ties by ingestion time' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'cost-optimization-index' }).spec.query
        $snapshots = [regex]::Matches($query, '(?m)^\s*\| summarize arg_max\((?<date>x_IngestionTime|x_RecommendationDate), \*\) by (?<keys>[^\r\n]+)')
        $snapshots.Count | Should -Be 2
        $snapshots[0].Groups['date'].Value | Should -Be 'x_IngestionTime'
        $snapshots[0].Groups['keys'].Value | Should -Match '\bx_RecommendationDate\b'
        $snapshots[1].Groups['date'].Value | Should -Be 'x_RecommendationDate'
        foreach ($snapshot in $snapshots) {
            foreach ($key in 'x_SourceProvider', 'SubAccountId', 'CommitmentDiscountScope', 'LookbackPeriodDuration',
                'CommitmentDiscountNormalizedSize', 'SkuMeterId', 'SkuTerm', 'RegionId', 'CommitmentDiscountNormalizedGroup') {
                $snapshot.Groups['keys'].Value | Should -Match "\b$key\b"
            }
        }
        $snapshots[1].Index | Should -BeLessThan $query.IndexOf('sum(x_EffectiveCostSavings)')
    }

    It 'Does not report an optimized COIN score from undated or alternative recommendations' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'cost-optimization-index' }).spec.query
        $query | Should -Match 'countif\(isnull\(x_RecommendationDate\)\)'
        $query | Should -Match 'summarize by Scope, Lookback, Term\s*\| count'
        $query | Should -Match 'iff\(isnotempty\(recommendationIssue\), real\(null\),'
        $query | Should -Match 'RecommendationIssue = recommendationIssue'
        $query | Should -Not -Match 'coalesce\(totalSavingsOpportunity, 0\.0\)'
    }

    It 'Keeps COIN unavailable when reservation savings have no comparable reporting period' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'cost-optimization-index' }).spec.query
        $guard = "toscalar(latestRecommendations | count) > 0"
        $query | Should -Match ([regex]::Escape($guard))
        $query.IndexOf($guard) | Should -BeGreaterThan $query.IndexOf('countif(isnull(x_EffectiveCostSavings))')
        $query.IndexOf($guard) | Should -BeLessThan $query.IndexOf('let totalSavingsOpportunity')
        $query | Should -Match 'Reservation savings are not normalized to the reporting period; COIN is unavailable\.'
        $query | Should -Match 'TotalSavingsOpportunity = iff\(isnotempty\(recommendationIssue\), real\(null\),'
        $query | Should -Match 'RawCOINScore = iff\(isnotempty\(recommendationIssue\) or isnotempty\(CurrencyIssue\), real\(null\),'
    }

    It 'Does not report a hub-wide COIN total across unknown or mixed billing currencies' {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq 'cost-optimization-index' }).spec.query
        $query | Should -Match 'Currencies = make_set\(BillingCurrency, 2\)'
        $query | Should -Match 'MissingCurrencyCount = countif\(isempty\(BillingCurrency\)\)'
        $query | Should -Match 'array_length\(Currencies\) > 1'
        $query | Should -Match 'TotalCost = iff\(isnotempty\(CurrencyIssue\), real\(null\), TotalCost\)'
        $query | Should -Match 'isnotempty\(CurrencyIssue\).*real\(null\)'
        $query | Should -Match 'BillingCurrency, CurrencyIssue$'
    }

    It 'Ranks resource groups by full ARM ID in <Name>' -ForEach @(
        @{ Name = 'top-resource-groups-by-cost'; Month = '' }
        @{ Name = 'quarterly-cost-by-resource-group'; Month = ', x_ChargeMonth' }
    ) {
        $query = ($script:queryTools | Where-Object { $_.metadata.name -eq $Name }).spec.query
        $query | Should -Match '\| where isnotempty\(x_ResourceGroupName\)'
        $query | Should -Match 'ResourceGroupId = extract\(.*?/subscriptions/.*?/resourcegroups/.*?tolower\(ResourceId\)'
        $query | Should -Match '\| where isnotempty\(ResourceGroupId\)'
        $query | Should -Match "(?m)^\| summarize .* by BillingCurrency, ResourceGroupId$Month$"
    }
}
