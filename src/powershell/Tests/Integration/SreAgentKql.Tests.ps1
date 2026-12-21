# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

# Run the shipped KQL on a synthetic Costs() table. No hub data or schema changes are needed.
param([string]$ClusterUri)

Describe 'SRE Agent Azure OpenAI reports' -Skip:(!$ClusterUri) {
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
}
