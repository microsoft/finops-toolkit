# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for commitment discount price fills: reservation usage with no effective price still gets a
    list price, unused commitments keep 0 list and contracted cost, and effective values are never filled.
#>

Describe 'HubsCommitmentPriceFill' {

    BeforeDiscovery {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $scriptsPath = Join-Path $repoRoot 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/scripts'
        $files = @('IngestionSetup_v1_0.kql', 'IngestionSetup_v1_2.kql') | ForEach-Object {
            @{ Name = $_; FullName = (Join-Path $scriptsPath $_) }
        }
    }

    It 'Should repair reservation usage that has no effective price: <Name>' -ForEach $files {
        $content = Get-Content -Path $FullName -Raw
        $content.Contains("and (x_EffectiveUnitPrice != 0 or CommitmentDiscountStatus == 'Used' or ChargeSubcategory == 'Used Commitment')") | Should -BeTrue
        foreach ($column in 'ListUnitPrice', 'ListCost')
        {
            $content.Contains("$column != 0) or (EffectiveCost == 0 and BilledCost == 0 and ((CommitmentDiscountStatus != 'Used' and ChargeSubcategory != 'Used Commitment') or ") | Should -BeTrue
        }
    }

    It 'Should not fill list values when contracted cost cannot be filled: <Name>' -ForEach $files {
        $content = Get-Content -Path $FullName -Raw
        foreach ($column in 'ListUnitPrice', 'ListCost')
        {
            $content.Contains("$column != 0) or (EffectiveCost == 0 and BilledCost == 0 and ((CommitmentDiscountStatus != 'Used' and ChargeSubcategory != 'Used Commitment') or isempty(coalesce(ContractedCost, x_OnDemandCost, x_Cost)) or coalesce(ContractedCost, x_OnDemandCost, x_Cost) == 0)), $column,") | Should -BeTrue
        }
    }

    It 'Should not fill list or contracted cost for unused commitments: <Name>' -ForEach $files {
        $content = Get-Content -Path $FullName -Raw
        $content.Contains("and not(CommitmentDiscountStatus == 'Unused' or ChargeSubcategory == 'Unused Commitment')") | Should -BeTrue
    }

    It 'Should use a delivered contracted cost as the list cost on unused commitments: <Name>' -ForEach $files {
        Get-Content -Path $FullName -Raw | Should -Match "\(CommitmentDiscountStatus == 'Unused' or ChargeSubcategory == 'Unused Commitment'\) and \(isempty\(ListCost\) or ListCost == 0\).*ListCost\)"
    }

    It 'Should flag used commitments with no effective cost: <Name>' -ForEach $files {
        Get-Content -Path $FullName -Raw | Should -Match "\(CommitmentDiscountStatus == 'Used' or ChargeSubcategory == 'Used Commitment'\) and \(isempty\(EffectiveCost\) or EffectiveCost == 0\).*'MissingEffectiveCost,'"
    }

    It 'Should flag used commitments with no effective unit price: <Name>' -ForEach $files {
        Get-Content -Path $FullName -Raw | Should -Match "\(CommitmentDiscountStatus == 'Used' or ChargeSubcategory == 'Used Commitment'\) and \(isempty\(x_EffectiveUnitPrice\) or x_EffectiveUnitPrice == 0\).*'MissingXEffectiveUnitPrice,'"
    }

    It 'Should treat null list or contracted unit prices as missing: <Name>' -ForEach $files {
        Get-Content -Path $FullName -Raw | Should -Match "and \(isempty\(ListUnitPrice\) or isempty\(ContractedUnitPrice\) or ListUnitPrice == 0 or ContractedUnitPrice == 0\)"
    }

    It 'Should use legacy contracted values for unused commitment list cost and used diagnostics: <Name>' -ForEach $files {
        $content = Get-Content -Path $FullName -Raw
        $content | Should -Match "ChargeSubcategory == 'Unused Commitment'\) and \(isempty\(ListCost\) or ListCost == 0\) and isnotempty\(coalesce\(ContractedCost, x_OnDemandCost, x_Cost\)\)"
        $content | Should -Match "ChargeSubcategory == 'Used Commitment'\) and \(isempty\(EffectiveCost\).*coalesce\(ContractedCost, x_OnDemandCost, x_Cost\) > 0"
    }

    It 'Should not recompute contracted cost on unused commitments: <Name>' -ForEach $files {
        Get-Content -Path $FullName -Raw | Should -Match "isnotempty\(ContractedUnitPrice\) and not\(CommitmentDiscountStatus == 'Unused' or ChargeSubcategory == 'Unused Commitment'\) and \(isempty\(ContractedCost\) or abs"
    }
}
