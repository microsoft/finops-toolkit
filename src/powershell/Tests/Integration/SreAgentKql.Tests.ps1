# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

# Run the shipped KQL on a synthetic Costs() table. No hub data or schema changes are needed.
param([string]$ClusterUri)

Describe 'SRE Agent KQL reports' -Skip:(!$ClusterUri) {
    BeforeAll {
        $ClusterUri | Should -Match '^https://[a-z0-9-]+\.[a-z0-9-]+\.kusto\.windows\.net/?$'
        $script:hub = Get-Content "$PSScriptRoot/../../../templates/sre-agent/extras-hub.json" -Raw | ConvertFrom-Json -Depth 100
        $script:fixture = @'
let Costs = () {
    datatable(ConsumedUnit:string, ConsumedQuantity:real, EffectiveCost:real, BillingCurrency:string) [
        "Tokens", 10, 1, "USD",
        "1K Tokens", 2, 2, "USD",
        "1M Tokens", 1, 3, "USD",
        "Hours", 5, 20, "USD",
        "", 4, 7, "USD",
        "Tokens", 0, 2, "EUR"
    ]
    | extend ChargePeriodStart = datetime(2026-01-10), x_SkuMeterSubcategory = "OpenAI",
        x_SkuDescription = "Model Input", BilledCost = EffectiveCost, ListCost = EffectiveCost * 2,
        Tags = dynamic({}), ResourceName = "test"
};
'@
    }

    It 'Disambiguates subscriptions with identical display names: <_>' -ForEach 'costs-enriched-base', 'top-commitment-transactions' {
        $name = $_
        $query = ($script:hub.tools | Where-Object { $_.metadata.name -eq $name }).spec.query
        $expression = [regex]::Match($query, '(?m)^\| extend SubAccountNameUnique[^\r\n]+').Value
        $expression | Should -Not -BeNullOrEmpty
        $csl = @"
datatable(SubAccountName:string, SubAccountId:string) [
    "Shared name", "/subscriptions/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
    "Shared name", "/subscriptions/bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
    "Shared name", ""
]
$expression
| project SubAccountId, SubAccountNameUnique
| order by SubAccountId asc
"@
        $body = Join-Path $TestDrive 'subscription-name-query.json'
        @{ db = 'Hub'; csl = $csl } | ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $rows = (($response | ConvertFrom-Json) | Where-Object TableKind -EQ 'PrimaryResult').Rows
        $rows.Count | Should -Be 3
        $rows[0] | Should -BeExactly @('', '')
        $rows[1] | Should -BeExactly @('/subscriptions/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'Shared name (aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa)')
        $rows[2] | Should -BeExactly @('/subscriptions/bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'Shared name (bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb)')
    }

    It 'Keeps recommendation freshness unverified: <Case>' -ForEach @(
        @{ Case = 'recent'; Date = 'now()'; Include = 'true'; Count = 1; Diagnostic = 'RECOMMENDATIONS_FRESHNESS_UNKNOWN' }
        @{ Case = 'old'; Date = 'ago(30d)'; Include = 'true'; Count = 1; Diagnostic = 'RECOMMENDATIONS_FRESHNESS_UNKNOWN' }
        @{ Case = 'empty'; Date = 'now()'; Include = 'false'; Count = 0; Diagnostic = 'RECOMMENDATIONS_ZERO_ROWS' }
    ) {
        $query = ($script:hub.tools | Where-Object { $_.metadata.name -eq 'data-freshness-check' }).spec.query
        $fixture = @"
let Costs = () { print BillingAccountId = "billing", SubAccountId = "/subscriptions/test", ChargePeriodStart = now() };
let Prices = () { print x_EffectivePeriodStart = now() };
let Recommendations = () { print x_RecommendationDate = $Date | where $Include };
let Transactions = () { print ChargePeriodStart = now(), x_IngestionTime = now() };
"@
        $csl = @"
$fixture
$query
| where function_name == 'Recommendations()'
| project row_count, has_data, diagnostic_code
"@
        $body = Join-Path $TestDrive 'recommendation-freshness-query.json'
        @{ db = 'Hub'; csl = $csl } | ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $rows = (($response | ConvertFrom-Json) | Where-Object TableKind -EQ 'PrimaryResult').Rows
        $rows.Count | Should -Be 1
        $rows[0] | Should -BeExactly @($Count, ($Count -gt 0), $Diagnostic)
    }

    It 'Returns usable anomaly flags without classifying flat costs as anomalous: <Name>' -ForEach @(
        @{ Name = 'anomaly-detection-rate' }
        @{ Name = 'cost-anomaly-detection' }
    ) {
        $fixture = @'
let Costs = () {
    range Day from 0 to 59 step 1
    | extend ChargePeriodStart = datetime(2026-01-01) + Day * 1d
    | extend Currencies = dynamic(["USD", "EUR"])
    | mv-expand BillingCurrency = Currencies to typeof(string)
    | extend EffectiveCost = iff(BillingCurrency == "USD",
        iff(Day == 30, 10000.0, 100.0 + todouble(Day % 5)), 100.0),
        ServiceCategory = "Compute", ChargeCategory = "Usage", CommitmentDiscountCategory = ""
};
'@
        $query = ($script:hub.tools | Where-Object { $_.metadata.name -eq $Name }).spec.query
        $query = $query.Replace('##startDate##', 'datetime(2026-01-01)').Replace('##endDate##', 'datetime(2026-03-02)')
        $query = $query.Replace('##sensitivity##', '1.5').Replace('##interval##', '1d')
        $body = Join-Path $TestDrive 'anomaly-output-query.json'
        @{ db = 'Hub'; csl = "$fixture`n$query" } | ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $frame = ($response | ConvertFrom-Json) | Where-Object TableKind -EQ 'PrimaryResult'
        $names = @($frame.Columns.ColumnName)
        $currencyIndex = $names.IndexOf('BillingCurrency')
        $currencyIndex | Should -BeGreaterOrEqual 0
        if ($Name -eq 'anomaly-detection-rate') {
            $names | Should -BeExactly @('BillingCurrency', 'ServiceCategory', 'AnomalyCost', 'TotalCost', 'AnomalyRatePercent')
            $frame.Rows.Count | Should -Be 4
            $categoryIndex = $names.IndexOf('ServiceCategory')
            $keys = @(foreach ($row in $frame.Rows) { "$($row[$currencyIndex])/$($row[$categoryIndex])" })
            @($keys | Sort-Object) | Should -BeExactly @('EUR/Compute', 'EUR/Overall', 'USD/Compute', 'USD/Overall')
            $anomalyIndex = $names.IndexOf('AnomalyCost')
            $totalIndex = $names.IndexOf('TotalCost')
            foreach ($row in $frame.Rows) {
                if ($row[$currencyIndex] -eq 'EUR') {
                    $row[$anomalyIndex] | Should -Be 0
                    $row[$totalIndex] | Should -Be 6000
                } else {
                    $row[$anomalyIndex] | Should -BeGreaterThan 0
                    $row[$anomalyIndex] | Should -BeLessThan $row[$totalIndex]
                }
            }
        } else {
            $names | Should -BeExactly @('BillingCurrency', 'ChargePeriodStart', 'CostSeries', 'anomalies')
            $frame.Rows.Count | Should -Be 2
            @($frame.Rows | ForEach-Object { $_[$currencyIndex] } | Sort-Object) | Should -BeExactly @('EUR', 'USD')
            $flagsIndex = $names.IndexOf('anomalies')
            $flagsIndex | Should -BeGreaterOrEqual 0
            foreach ($row in $frame.Rows) {
                $flags = $row[$flagsIndex]
                if ($flags -is [string]) { $flags = $flags | ConvertFrom-Json }
                $flags.Count | Should -Be 60
                @($flags | Where-Object { $_ -notin -1, 0, 1 }).Count | Should -Be 0
                if ($row[$currencyIndex] -eq 'EUR') {
                    @($flags | Where-Object { $_ -ne 0 }).Count | Should -Be 0
                } else {
                    @($flags | Where-Object { $_ -ne 0 }).Count | Should -BeGreaterThan 0
                }
            }
        }
    }

    It 'Normalizes token units and separates other charges in <Name>' -ForEach @(
        @{ Name = 'ai-cost-by-application'; Tokens = 'TokenCount'; Cost = 'EffectiveCost' }
        @{ Name = 'ai-daily-trend'; Tokens = 'DailyTokens'; Cost = 'DailyCost' }
        @{ Name = 'ai-model-cost-comparison'; Tokens = 'TokenCount'; Cost = 'EffectiveCost' }
        @{ Name = 'ai-token-usage-breakdown'; Tokens = 'TokenCount'; Cost = 'EffectiveCost' }
    ) {
        $tool = $script:hub.tools | Where-Object { $_.metadata.name -eq $Name }
        $query = $tool.spec.query.Replace('##startDate##', 'datetime(2026-01-01)').Replace('##endDate##', 'datetime(2026-02-01)')
        $csl = @"
$script:fixture
$query
| project BillingCurrency, UnsupportedUnit = column_ifexists("UnsupportedUnit", ""), $Tokens, $Cost, CostPer1KTokens, column_ifexists("ListPer1KTokens", real(null))
| order by BillingCurrency desc, UnsupportedUnit asc
"@
        $body = Join-Path $TestDrive 'query.json'
        @{ db = 'Hub'; csl = $csl } | ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $frames = $response | ConvertFrom-Json
        $rows = ($frames | Where-Object TableKind -EQ 'PrimaryResult').Rows
        $rows[0][0..3] | Should -BeExactly @('USD', '', 1002010, 6)
        $rows.Count | Should -Be 4
        [Math]::Abs($rows[0][4] - 6000 / 1002010) | Should -BeLessThan 1e-10
        if ($Name -eq 'ai-model-cost-comparison') {
            [Math]::Abs($rows[0][5] - 12000 / 1002010) | Should -BeLessThan 1e-10
        }
        $rows[1][0..3] | Should -BeExactly @('USD', 'Hours', $null, 20)
        $rows[2][0..3] | Should -BeExactly @('USD', 'Unknown', $null, 7)
        $rows[3][0..3] | Should -BeExactly @('EUR', '', 0, 2)
        foreach ($row in $rows[1..3]) {
            $row[4] | Should -BeNullOrEmpty
            $row[5] | Should -BeNullOrEmpty
        }
    }

    It 'Retains costs without reporting incomplete token quantities: <Name> <Case>' -ForEach @(
        foreach ($name in 'ai-cost-by-application', 'ai-daily-trend', 'ai-model-cost-comparison', 'ai-token-usage-breakdown') {
            foreach ($case in 'all-missing', 'mixed-missing') {
                @{ Name = $name; Case = $case }
            }
        }
    ) {
        $knownRow = if ($Case -eq 'mixed-missing') { '"Tokens", 1000, 1, "USD",' } else { '' }
        $fixture = @"
let Costs = () {
    datatable(ConsumedUnit:string, ConsumedQuantity:real, EffectiveCost:real, BillingCurrency:string) [
        "Tokens", real(null), 9, "USD",
        $knownRow
        "Tokens", 1000, 1, "EUR",
        "Hours", 5, 20, "USD"
    ]
    | extend ChargePeriodStart = datetime(2026-01-10), x_SkuMeterSubcategory = "OpenAI",
        x_SkuDescription = "Model Input", BilledCost = EffectiveCost, ListCost = EffectiveCost * 2,
        Tags = dynamic({}), ResourceName = "test"
};
"@
        $tokens = if ($Name -eq 'ai-daily-trend') { 'DailyTokens' } else { 'TokenCount' }
        $cost = if ($Name -eq 'ai-daily-trend') { 'DailyCost' } else { 'EffectiveCost' }
        $query = ($script:hub.tools | Where-Object { $_.metadata.name -eq $Name }).spec.query
        $query = $query.Replace('##startDate##', 'datetime(2026-01-01)').Replace('##endDate##', 'datetime(2026-02-01)')
        $csl = @"
$fixture
$query
| project BillingCurrency, UnsupportedUnit, $tokens, $cost, CostPer1KTokens,
    column_ifexists("ListPer1KTokens", real(null)), column_ifexists("UnitCostPerToken", real(null)),
    column_ifexists("DiscountPercent", real(null))
| order by BillingCurrency desc, UnsupportedUnit asc
"@
        $body = Join-Path $TestDrive 'missing-token-quantity-query.json'
        @{ db = 'Hub'; csl = $csl } | ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $rows = (($response | ConvertFrom-Json) | Where-Object TableKind -EQ 'PrimaryResult').Rows
        $rows.Count | Should -Be 3
        $rows[0][0..3] | Should -BeExactly @('USD', '', $null, $(if ($Case -eq 'mixed-missing') { 10 } else { 9 }))
        $rows[1][0..3] | Should -BeExactly @('USD', 'Hours', $null, 20)
        foreach ($row in $rows[0..1]) {
            foreach ($index in 4..6) {
                $row[$index] | Should -BeNullOrEmpty
            }
        }
        $rows[2][0..4] | Should -BeExactly @('EUR', '', 1000, 1, 1)
        if ($Name -eq 'ai-model-cost-comparison') {
            $rows[0][7] | Should -Be 50
            $rows[2][5] | Should -Be 2
        }
        if ($Name -eq 'ai-token-usage-breakdown') {
            $rows[2][6] | Should -Be 0.001
        }
    }

    It 'Retains compute costs without inventing a core-hour rate: <Case>' -ForEach @(
        @{ Case = 'missing-cores'; Details = '{}'; Quantity = '5.0'; CoreHours = 0; Hourly = $null; Average = $null }
        @{ Case = 'missing-quantity'; Details = '{"VCPUs":2}'; Quantity = 'real(null)'; CoreHours = 0; Hourly = $null; Average = $null }
        @{ Case = 'zero-quantity'; Details = '{"VCPUs":2}'; Quantity = '0.0'; CoreHours = 0; Hourly = $null; Average = $null }
        @{ Case = 'valid-vcpus'; Details = '{"VCPUs":2}'; Quantity = '5.0'; CoreHours = 10; Hourly = 1; Average = 1.5 }
        @{ Case = 'valid-vcores'; Details = '{"vCores":2}'; Quantity = '5.0'; CoreHours = 10; Hourly = 1; Average = 1.5 }
        @{ Case = 'mixed-missing-cores'; Details = '{"VCPUs":2}'; Quantity = '5.0'; CoreHours = 10; Hourly = $null; Average = $null; MissingDetails = '{}'; MissingQuantity = '5.0' }
        @{ Case = 'mixed-missing-quantity'; Details = '{"VCPUs":2}'; Quantity = '5.0'; CoreHours = 10; Hourly = $null; Average = $null; MissingDetails = '{"VCPUs":2}'; MissingQuantity = 'real(null)' }
    ) {
        $mixed = $Case -like 'mixed-*'
        $extraRows = if ($mixed) {
            @"
        100.0, $MissingQuantity, dynamic($MissingDetails), "Used", "Usage", "USD",
        10.0, 5.0, dynamic({"VCPUs":2}), "Used", "Usage", "EUR",
        5.0, 0.0, dynamic({}), "Unused", "Adjustment", "EUR",
"@
        } else { '' }
        $fixture = @"
let Costs = () {
    datatable(EffectiveCost:real, ConsumedQuantity:real, x_SkuDetails:dynamic, CommitmentDiscountStatus:string, ChargeCategory:string, BillingCurrency:string) [
$extraRows
        10.0, $Quantity, dynamic($Details), "Used", "Usage", "USD",
        5.0, 0.0, dynamic({}), "Unused", "Adjustment", "USD"
    ]
    | extend ChargePeriodStart = datetime(2026-01-10),
        x_SkuMeterCategory = "Virtual Machines",
        CommitmentDiscountCategory = "Reservation"
};
"@
        $query = ($script:hub.tools | Where-Object { $_.metadata.name -eq 'compute-cost-per-core' }).spec.query
        $query = $query.Replace('##startDate##', 'datetime(2026-01-01)').Replace('##endDate##', 'datetime(2026-02-01)')
        $body = Join-Path $TestDrive 'core-rate-query.json'
        @{ db = 'Hub'; csl = "$fixture`n$query" } | ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $rows = (($response | ConvertFrom-Json) | Where-Object TableKind -EQ 'PrimaryResult').Rows
        $rows.Count | Should -Be $(if ($mixed) { 2 } else { 1 })
        $usd = @($rows | Where-Object { $_[0] -eq 'USD' })
        $usd.Count | Should -Be 1
        $usd[0] | Should -BeExactly @('USD', $(if ($mixed) { 110 } else { 10 }), 5, $CoreHours, $Hourly, $Average)
        if ($mixed) {
            $eur = @($rows | Where-Object { $_[0] -eq 'EUR' })
            $eur.Count | Should -Be 1
            $eur[0] | Should -BeExactly @('EUR', 10, 5, 10, 1, 1.5)
        }
    }

    It 'Preserves known core hours without overstating incomplete commitment coverage: <Case>' -ForEach @(
        @{ Case = 'missing-cores'; Details = '{}'; Quantity = '5.0'; OnDemand = 0; Incomplete = $true }
        @{ Case = 'missing-quantity'; Details = '{"VCPUs":2}'; Quantity = 'real(null)'; OnDemand = 0; Incomplete = $true }
        @{ Case = 'mixed-missing'; Details = '{"VCPUs":2}'; Quantity = '5.0'; OnDemand = 10; Incomplete = $true }
        @{ Case = 'valid-vcpus'; Details = '{"VCPUs":2}'; Quantity = '5.0'; OnDemand = 10; Incomplete = $false }
        @{ Case = 'valid-vcores'; Details = '{"vCores":2}'; Quantity = '5.0'; OnDemand = 10; Incomplete = $false }
        @{ Case = 'zero-quantity'; Details = '{"VCPUs":2}'; Quantity = '0.0'; OnDemand = 0; Incomplete = $false }
        @{ Case = 'all-missing'; Details = '{}'; Quantity = '5.0'; OnDemand = 0; Incomplete = $true }
        @{ Case = 'non-core-charge'; Details = '{"VCPUs":2}'; Quantity = '5.0'; OnDemand = 10; Incomplete = $false }
        @{ Case = 'sql-missing-quantity'; Details = '{"vCores":2}'; Quantity = 'real(null)'; OnDemand = 0; Incomplete = $true }
        @{ Case = 'sql-invalid-cores'; Details = '{"vCores":"unknown"}'; Quantity = '5.0'; OnDemand = 0; Incomplete = $true }
        @{ Case = 'sql-null-cores'; Details = '{"vCores":null}'; Quantity = '5.0'; OnDemand = 0; Incomplete = $true }
        @{ Case = 'all-zero'; Details = '{"VCPUs":2}'; Quantity = '0.0'; OnDemand = 0; Incomplete = $false }
    ) {
        $reservedDetails = if ($Case -eq 'all-missing') { '{}' } else { '{"VCPUs":4}' }
        $reservedHours = if ($Case -in 'all-missing', 'all-zero') { 0 } else { 20 }
        $reservedQuantity = if ($Case -eq 'all-zero') { '0.0' } else { '5.0' }
        $meter = if ($Case -like 'sql-*') { 'SQL Database' } else { 'Virtual Machines' }
        $extra = switch ($Case) {
            'mixed-missing' { '"", "{}", 5.0, "Virtual Machines",' }
            'non-core-charge' { '"", "{}", 100.0, "Storage",' }
            default { '' }
        }
        $fixture = @"
let Costs = () {
    datatable(CommitmentDiscountType:string, Details:string, ConsumedQuantity:real, x_SkuMeterCategory:string) [
        "Reservation", '$reservedDetails', $reservedQuantity, "Virtual Machines",
        "", '$Details', $Quantity, "$meter",
        $extra
    ]
    | extend x_SkuDetails = parse_json(Details), ChargePeriodStart = datetime(2026-01-10), ChargeCategory = "Usage"
};
"@
        $query = ($script:hub.tools | Where-Object { $_.metadata.name -eq 'commitment-discount-utilization' }).spec.query
        $query = $query.Replace('##startDate##', 'datetime(2026-01-01)').Replace('##endDate##', 'datetime(2026-02-01)')
        $body = Join-Path $TestDrive 'commitment-coverage-query.json'
        @{ db = 'Hub'; csl = "$fixture`n$query" } | ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $frame = ($response | ConvertFrom-Json) | Where-Object TableKind -EQ 'PrimaryResult'
        @($frame.Columns.ColumnName) | Should -BeExactly @('CommitmentDiscountType', 'TotalConsumedCoreHours', 'PercentOfTotal')
        $frame.Rows.Count | Should -Be 2
        @($frame.Rows | ForEach-Object { $_[0] } | Sort-Object) | Should -BeExactly @('On Demand', 'Reservation')
        foreach ($row in $frame.Rows) {
            $hours = if ($row[0] -eq 'Reservation') { $reservedHours } else { $OnDemand }
            $row[1] | Should -Be $hours
            if ($Incomplete -or $Case -eq 'all-zero') {
                $row[2] | Should -BeNullOrEmpty
            } else {
                $row[2] | Should -Not -BeNullOrEmpty
                [Math]::Abs($row[2] - 100 * $hours / ($reservedHours + $OnDemand)) | Should -BeLessThan 1e-10
            }
        }
    }

    It 'Keeps distinct reservation opportunities and selects the latest matching snapshot' {
        $fixture = @'
let Recommendations = () {
    datatable(SubAccountId:string, Scope:string, Lookback:string, x_RecommendationDate:datetime, x_IngestionTime:datetime, Savings:real) [
        "/subscriptions/a", "Single", "P30D", datetime(2026-01-01), datetime(2026-01-06), 90,
        "/subscriptions/a", "Single", "P30D", datetime(2026-01-02), datetime(2026-01-03), 99,
        "/subscriptions/a", "Single", "P30D", datetime(2026-01-02), datetime(2026-01-04), 50,
        "/subscriptions/b", "Single", "P30D", datetime(2026-01-02), datetime(2026-01-04), 60,
        "/subscriptions/a", "Shared", "P30D", datetime(2026-01-02), datetime(2026-01-04), 70,
        "/subscriptions/a", "Single", "P7D", datetime(2026-01-02), datetime(2026-01-04), 80
    ]
    | extend x_SourceProvider = "Microsoft", x_SourceType = "ReservationRecommendations",
        x_EffectiveCostBefore = 100.0, x_EffectiveCostAfter = 100.0 - Savings,
        x_RecommendationDetails = bag_pack(
            "RegionId", "eastus", "RegionName", "East US", "CommitmentDiscountScope", Scope,
            "LookbackPeriodDuration", Lookback, "CommitmentDiscountNormalizedSize", "Standard_D2s_v5",
            "CommitmentDiscountNormalizedGroup", "Dv5", "SkuMeterId", "same-meter", "SkuTerm", 12)
};
'@
        $query = ($script:hub.tools | Where-Object { $_.metadata.name -eq 'reservation-recommendation-breakdown' }).spec.query
        $csl = @"
$fixture
$query
| project SubAccountId, x_CommitmentDiscountScope, x_LookbackPeriodLabel, x_CommitmentDiscountSavings
| order by SubAccountId asc, x_CommitmentDiscountScope asc, x_LookbackPeriodLabel asc
"@
        $body = Join-Path $TestDrive 'reservation-query.json'
        @{ db = 'Hub'; csl = $csl } | ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $rows = (($response | ConvertFrom-Json) | Where-Object TableKind -EQ 'PrimaryResult').Rows
        $rows.Count | Should -Be 4
        $rows[0] | Should -BeExactly @('/subscriptions/a', 'Shared', '30 days', 70)
        $rows[1] | Should -BeExactly @('/subscriptions/a', 'Subscription', '30 days', 50)
        $rows[2] | Should -BeExactly @('/subscriptions/a', 'Subscription', '7 days', 80)
        $rows[3] | Should -BeExactly @('/subscriptions/b', 'Subscription', '30 days', 60)
    }

    It 'Selects the latest reservation snapshots deterministically without comparing unverified currencies' {
        $fixture = @'
let Recommendations = () {
    range i from 0 to 12 step 1
    | extend SubAccountId = iff(i == 0, "/subscriptions/a", "/subscriptions/b"),
        x_RecommendationDate = iff(i == 0, datetime(2026-01-03), datetime(2026-01-02)),
        x_IngestionTime = datetime(2026-01-04),
        Savings = iff(i == 0, 1.0, 10000.0 + i),
        Size = strcat("size", iff(i < 10, "0", ""), tostring(i))
    | extend x_SourceProvider = "Microsoft", x_SourceType = "ReservationRecommendations",
        x_EffectiveCostBefore = 20000.0, x_EffectiveCostAfter = 20000.0 - Savings,
        x_RecommendationDetails = bag_pack(
            "RegionId", "eastus", "RegionName", "East US", "CommitmentDiscountScope", "Single",
            "LookbackPeriodDuration", "P30D", "CommitmentDiscountNormalizedSize", Size,
            "CommitmentDiscountNormalizedGroup", "Dv5", "SkuMeterId", "same-meter", "SkuTerm", 12)
};
'@
        $query = ($script:hub.tools | Where-Object { $_.metadata.name -eq 'reservation-recommendation-breakdown' }).spec.query
        $body = Join-Path $TestDrive 'reservation-currency-query.json'
        @{ db = 'Hub'; csl = "$fixture`n$query`n| project SubAccountId, x_CommitmentDiscountNormalizedSize, x_CommitmentDiscountSavings, CurrencyIssue" } |
            ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $rows = (($response | ConvertFrom-Json) | Where-Object TableKind -EQ 'PrimaryResult').Rows
        $rows.Count | Should -Be 10
        $issue = 'Recommendation currency is unavailable; results are the latest 10 snapshots, not ranked by savings'
        $rows[0] | Should -BeExactly @('/subscriptions/a', 'size00', 1, $issue)
        foreach ($index in 1..9) {
            $rows[$index] | Should -BeExactly @('/subscriptions/b', ('size{0:D2}' -f $index), (10000 + $index), $issue)
        }
    }

    It 'Selects the latest COIN snapshots without treating savings as reporting-period amounts' {
        $fixture = @'
let Recommendations = () {
    datatable(SubAccountId:string, Scope:string, Lookback:string, Meter:string, x_RecommendationDate:datetime, x_IngestionTime:datetime, x_EffectiveCostSavings:real) [
        "/subscriptions/a", "Single", "P30D", "meter1", datetime(2026-01-05), datetime(2026-01-25), 200,
        "/subscriptions/a", "Single", "P30D", "meter1", datetime(2026-01-20), datetime(2026-01-20), 150,
        "/subscriptions/a", "Single", "P30D", "meter1", datetime(2026-01-20), datetime(2026-01-21), 100,
        "/subscriptions/a", "Single", "P30D", "meter1", datetime(2026-01-20), datetime(2026-01-22), 100,
        "/subscriptions/a", "Single", "P30D", "meter1", datetime(2026-02-05), datetime(2026-02-05), 1000,
        "/subscriptions/b", "Single", "P30D", "meter1", datetime(2026-01-20), datetime(2026-01-20), 50,
        "/subscriptions/a", "Single", "P30D", "meter2", datetime(2026-01-20), datetime(2026-01-20), 25
    ]
    | extend x_SourceProvider = "Microsoft", x_SourceType = "ReservationRecommendations",
        x_RecommendationDetails = bag_pack(
            "RegionId", "eastus", "CommitmentDiscountScope", Scope, "LookbackPeriodDuration", Lookback,
            "CommitmentDiscountNormalizedSize", "Standard_D2s_v5", "CommitmentDiscountNormalizedGroup", "Dv5",
            "SkuMeterId", Meter, "SkuTerm", 12)
};
let Costs = () {
    datatable(ChargePeriodStart:datetime, EffectiveCost:real) [
        datetime(2025-12-10), 2000,
        datetime(2026-01-10), 1000,
        datetime(2026-02-10), 3000
    ]
    | extend ChargeCategory = "Usage", CommitmentDiscountCategory = "", BillingCurrency = "USD"
};
'@
        $query = ($script:hub.tools | Where-Object { $_.metadata.name -eq 'cost-optimization-index' }).spec.query
        $query = $query.Replace('##startDate##', 'datetime(2026-01-01)').Replace('##endDate##', 'datetime(2026-02-01)')
        $body = Join-Path $TestDrive 'coin-query.json'
        $snapshotQuery = $query.Substring(0, $query.IndexOf('let recommendationIssue'))
        $snapshotQuery += @'
latestRecommendations
| project SubAccountId, Meter = tostring(x_RecommendationDetails.SkuMeterId), x_EffectiveCostSavings
| order by SubAccountId asc, Meter asc
'@
        @{ db = 'Hub'; csl = "$fixture`n$snapshotQuery" } | ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $rows = (($response | ConvertFrom-Json) | Where-Object TableKind -EQ 'PrimaryResult').Rows
        $rows.Count | Should -Be 3
        $rows[0] | Should -BeExactly @('/subscriptions/a', 'meter1', 100)
        $rows[1] | Should -BeExactly @('/subscriptions/a', 'meter2', 25)
        $rows[2] | Should -BeExactly @('/subscriptions/b', 'meter1', 50)

        @{ db = 'Hub'; csl = "$fixture`n$query" } | ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $rows = (($response | ConvertFrom-Json) | Where-Object TableKind -EQ 'PrimaryResult').Rows
        $rows.Count | Should -Be 1
        $rows[0] | Should -BeExactly @('HubWide', $null, 1000, $null, 'Reservation savings are not normalized to the reporting period; COIN is unavailable.', 'USD', '')
    }

    It 'Keeps COIN unavailable for incomplete or alternative evidence: <Case>' -ForEach @(
        @{ Case = 'undated'; Reason = 'dates are missing' }
        @{ Case = 'mixed-dates'; Reason = 'dates are missing' }
        @{ Case = 'undated-zero-cost'; Reason = 'dates are missing' }
        @{ Case = 'alternative-term'; Reason = 'Alternative reservation' }
        @{ Case = 'alternative-scope'; Reason = 'Alternative reservation' }
        @{ Case = 'alternative-lookback'; Reason = 'Alternative reservation' }
        @{ Case = 'cross-subscription-alternative'; Reason = 'Alternative reservation' }
        @{ Case = 'missing-scope'; Reason = 'scenarios are missing' }
        @{ Case = 'missing-lookback'; Reason = 'scenarios are missing' }
        @{ Case = 'missing-term'; Reason = 'scenarios are missing' }
        @{ Case = 'missing-savings'; Reason = 'savings are missing' }
        @{ Case = 'empty'; Reason = '' }
        @{ Case = 'consistent'; Reason = 'not normalized to the reporting period' }
        @{ Case = 'zero-cost'; Reason = 'not normalized to the reporting period' }
        @{ Case = 'term-savings'; Reason = 'not normalized to the reporting period' }
        @{ Case = 'three-year'; Reason = 'not normalized to the reporting period' }
        @{ Case = 'multi-month'; Reason = 'not normalized to the reporting period' }
    ) {
        $date = 'datetime(2026-01-20)'
        $scope = 'Single'
        $lookback = 'P30D'
        $term = '12'
        $savings = '100.0'
        $cost = 1000
        $extra = ''
        switch ($Case) {
            'undated' { $date = 'datetime(null)' }
            'undated-zero-cost' { $date = 'datetime(null)'; $cost = 0 }
            'mixed-dates' { $extra = ', "b", "Single", "P30D", 12, datetime(null), 50.0' }
            'alternative-term' { $extra = ', "a", "Single", "P30D", 36, datetime(2026-01-20), 200.0' }
            'alternative-scope' { $extra = ', "a", "Shared", "P30D", 12, datetime(2026-01-20), 200.0' }
            'alternative-lookback' { $extra = ', "a", "Single", "P7D", 12, datetime(2026-01-20), 200.0' }
            'cross-subscription-alternative' { $extra = ', "b", "Single", "P30D", 36, datetime(2026-01-20), 200.0' }
            'missing-scope' { $scope = '' }
            'missing-lookback' { $lookback = '' }
            'missing-term' { $term = 'int(null)' }
            'missing-savings' { $savings = 'real(null)' }
            'zero-cost' { $cost = 0 }
            'term-savings' { $savings = '3600.0' }
            'three-year' { $term = '36'; $savings = '10800.0' }
        }
        $data = if ($Case -eq 'empty') { '' } else { "`"a`", `"$scope`", `"$lookback`", $term, $date, $savings$extra" }
        $fixture = @"
let Recommendations = () {
    datatable(SubAccountId:string, Scope:string, Lookback:string, Term:int, x_RecommendationDate:datetime, x_EffectiveCostSavings:real) [
        $data
    ]
    | extend x_SourceProvider = "Microsoft", x_SourceType = "ReservationRecommendations",
        x_IngestionTime = datetime(2026-01-25),
        x_RecommendationDetails = bag_pack(
            "RegionId", "eastus", "CommitmentDiscountScope", Scope, "LookbackPeriodDuration", Lookback,
            "CommitmentDiscountNormalizedSize", "Standard_D2s_v5", "CommitmentDiscountNormalizedGroup", "Dv5",
            "SkuMeterId", "meter", "SkuTerm", Term)
};
let Costs = () {
    print ChargePeriodStart = datetime(2026-01-10), EffectiveCost = todouble($cost),
        ChargeCategory = "Usage", CommitmentDiscountCategory = "", BillingCurrency = "USD"
};
"@
        $query = ($script:hub.tools | Where-Object { $_.metadata.name -eq 'cost-optimization-index' }).spec.query
        $endDate = if ($Case -eq 'multi-month') { 'datetime(2026-04-01)' } else { 'datetime(2026-02-01)' }
        $query = $query.Replace('##startDate##', 'datetime(2026-01-01)').Replace('##endDate##', $endDate)
        $body = Join-Path $TestDrive 'coin-evidence-query.json'
        @{ db = 'Hub'; csl = "$fixture`n$query" } | ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $rows = (($response | ConvertFrom-Json) | Where-Object TableKind -EQ 'PrimaryResult').Rows
        $rows.Count | Should -Be 1
        $rows[0][0] | Should -Be 'HubWide'
        $rows[0][2] | Should -Be $cost
        if ($Reason) {
            $rows[0][1] | Should -BeNullOrEmpty
            $rows[0][3] | Should -BeNullOrEmpty
            $rows[0][4] | Should -Match $Reason
        } else {
            $expectedSavings = if ($Case -eq 'empty') { 0 } else { 100 }
            $expectedScore = if ($cost -eq 0) { 0 } elseif ($Case -eq 'empty') { 100 } else { 90 }
            $rows[0][1] | Should -Be $expectedSavings
            $rows[0][3] | Should -Be $expectedScore
            $rows[0][4] | Should -BeNullOrEmpty
        }

    }

    It 'Keeps commitment purchases out of service savings: <Case>' -ForEach @(
        @{ Case = 'reservation purchase'; Charge = 'Purchase'; Commitment = 'Reservation'; ExpectedBaseline = 100; ExpectedSavings = 40 }
        @{ Case = 'savings plan purchase'; Charge = 'Purchase'; Commitment = 'Savings Plan'; ExpectedBaseline = 100; ExpectedSavings = 40 }
        @{ Case = 'ordinary purchase'; Charge = 'Purchase'; Commitment = ''; ExpectedBaseline = 1100; ExpectedSavings = 1040 }
        @{ Case = 'committed usage'; Charge = 'Usage'; Commitment = 'Reservation'; ExpectedBaseline = 1100; ExpectedSavings = 1040 }
    ) {
        $fixture = @"
let Costs = () {
    datatable(ChargeCategory:string, CommitmentDiscountCategory:string, BillingCurrency:string,
        ServiceName:string, ListCost:real, ContractedCost:real, EffectiveCost:real) [
        "$Charge", "$Commitment", "USD", "Compute", 1000, 1000, 0,
        "Usage", "Reservation", "USD", "Compute", 100, 100, 60,
        "Usage", "", "EUR", "Storage", 60, 50, 40
    ]
    | extend ChargePeriodStart = datetime(2026-01-10)
};
"@
        $query = ($script:hub.tools | Where-Object { $_.metadata.name -eq 'service-price-benchmarking' }).spec.query
        $query = $query.Replace('##startDate##', 'datetime(2026-01-01)').Replace('##endDate##', 'datetime(2026-02-01)')
        $body = Join-Path $TestDrive 'service-savings-query.json'
        @{ db = 'Hub'; csl = "$fixture`n$query`n| order by BillingCurrency desc" } |
            ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $frame = ($response | ConvertFrom-Json) | Where-Object TableKind -EQ 'PrimaryResult'
        @($frame.Columns.ColumnName) | Should -BeExactly @(
            'BillingCurrency', 'ServiceName', 'ListCost', 'ContractedCost', 'EffectiveCost',
            'NegotiatedSavings', 'CommitmentSavings', 'TotalSavings',
            'NegotiatedSavingsPct', 'CommitmentSavingsPct', 'TotalSavingsPct'
        )
        $frame.Rows.Count | Should -Be 2
        $usd = $frame.Rows[0]
        $usd[0..7] | Should -BeExactly @('USD', 'Compute', $ExpectedBaseline, $ExpectedBaseline, 60, 0, $ExpectedSavings, $ExpectedSavings)
        $usd[8] | Should -Be 0
        foreach ($index in 9, 10) {
            [Math]::Abs($usd[$index] - 100.0 * $ExpectedSavings / $ExpectedBaseline) | Should -BeLessThan 0.000001
        }
        $eur = $frame.Rows[1]
        $eur[0..7] | Should -BeExactly @('EUR', 'Storage', 60, 50, 40, 10, 10, 20)
        [Math]::Abs($eur[8] - 100.0 * 10 / 60) | Should -BeLessThan 0.000001
        $eur[9] | Should -Be 20
        [Math]::Abs($eur[10] - 100.0 * 20 / 60) | Should -BeLessThan 0.000001
    }

    It 'Keeps hub-wide COIN costs currency-safe: <Case>' -ForEach @(
        @{ Case = 'single'; Data = '100, "USD", 100, "USD"'; Cost = 200; Currency = 'USD'; Issue = '' }
        @{ Case = 'mixed'; Data = '100, "USD", 100, "EUR"'; Cost = $null; Currency = ''; Issue = 'Multiple billing currencies' }
        @{ Case = 'missing'; Data = '100, "USD", 100, ""'; Cost = $null; Currency = ''; Issue = 'Billing currency is missing' }
        @{ Case = 'empty'; Data = ''; Cost = 0; Currency = ''; Issue = '' }
    ) {
        $fixture = @"
let Recommendations = () {
    datatable(x_RecommendationDate:datetime, x_IngestionTime:datetime, x_SourceProvider:string,
        x_SourceType:string, SubAccountId:string, x_EffectiveCostSavings:real, x_RecommendationDetails:dynamic) []
};
let Costs = () {
    datatable(EffectiveCost:real, BillingCurrency:string) [$Data]
    | extend ChargePeriodStart = datetime(2026-01-10), ChargeCategory = "Usage", CommitmentDiscountCategory = ""
};
"@
        $query = ($script:hub.tools | Where-Object { $_.metadata.name -eq 'cost-optimization-index' }).spec.query
        $query = $query.Replace('##startDate##', 'datetime(2026-01-01)').Replace('##endDate##', 'datetime(2026-02-01)')
        $body = Join-Path $TestDrive 'coin-currency-query.json'
        @{ db = 'Hub'; csl = "$fixture`n$query" } | ConvertTo-Json | Set-Content $body -Encoding utf8
        $response = & az rest --method post --url "$($ClusterUri.TrimEnd('/'))/v2/rest/query" `
            --resource https://kusto.kusto.windows.net --headers Content-Type=application/json --body "@$body" --output json
        $LASTEXITCODE | Should -Be 0
        $rows = (($response | ConvertFrom-Json) | Where-Object TableKind -EQ 'PrimaryResult').Rows
        $rows.Count | Should -Be 1
        $rows[0][2] | Should -Be $Cost
        $rows[0][5] | Should -Be $Currency
        if ($Issue) {
            $rows[0][3] | Should -BeNullOrEmpty
            $rows[0][6] | Should -Match $Issue
        } else {
            $rows[0][3] | Should -Be $(if ($Case -eq 'empty') { 0 } else { 100 })
            $rows[0][6] | Should -BeNullOrEmpty
        }
    }
}
