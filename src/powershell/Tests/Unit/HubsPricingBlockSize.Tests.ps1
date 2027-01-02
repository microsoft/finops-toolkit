# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

Describe 'HubsPricingBlockSize' {
    BeforeAll {
        $scripts = Join-Path $PSScriptRoot '../../../../src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/scripts'
    }

    It 'Expands pricing blocks into consumed units in <File>' -ForEach @(
        @{ File = 'IngestionSetup_v1_0.kql'; Type = 'decimal' }
        @{ File = 'IngestionSetup_v1_2.kql'; Type = 'real' }
    ) {
        $kql = Get-Content -LiteralPath (Join-Path $scripts $File) -Raw
        $usage = "ChargeCategory == 'Usage', PricingQuantity * coalesce(x_PricingBlockSize, $Type(1))"
        $kql.Contains($usage) | Should -BeTrue -Because 'two 100-hour blocks are 200 consumed hours (#2522)'
    }

    It 'Applies the normalization ratio to consumed units in <File>' -ForEach @(
        @{ File = 'IngestionSetup_v1_2.kql' }
        @{ File = 'HubSetup_v1_2.kql' }
    ) {
        $kql = Get-Content -LiteralPath (Join-Path $scripts $File) -Raw
        $quantity = 'PricingQuantity * coalesce(x_PricingBlockSize, real(1)) * x_CommitmentDiscountNormalizedRatio'
        $kql.Contains($quantity) | Should -BeTrue -Because 'a ratio of 3 applied to 200 hours gives 600 normalized units'
    }

    It 'Recovers the ratio by dividing the supplied quantity by consumed units' {
        $kql = Get-Content -LiteralPath (Join-Path $scripts 'IngestionSetup_v1_2.kql') -Raw
        $ratio = 'CommitmentDiscountQuantity / PricingQuantity / coalesce(x_PricingBlockSize, real(1))'
        $kql.Contains($ratio) | Should -BeTrue -Because '600 normalized units divided by 200 hours gives a ratio of 3'
    }
}
