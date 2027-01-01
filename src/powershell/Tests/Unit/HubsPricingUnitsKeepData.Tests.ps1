# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for #2483: IngestionSetup_HubInfra.kql removed all columns of PricingUnits and added them
    again on every deployment. The rows stayed, but every value was empty until config_InitializeHub loaded the table again.
    - The table is created without a change to an existing table.
    - Only the type of x_PricingBlockSize is changed, which does nothing when the type is already real.

    Database scripts can't run locally, so these tests assert on the script text.
#>

Describe 'HubsPricingUnitsKeepData' {

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $hubInfra = Get-Content -Path (Join-Path $repoRoot 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/scripts/IngestionSetup_HubInfra.kql') -Raw

        # Commands only, so that a comment can't satisfy or break a test
        $commands = ($hubInfra -split '\r?\n' | Where-Object { $_ -notmatch '^\s*//' }) -join "`n"

        $createTable = [regex]::Match($commands, '(?s)\.create\s+table\s+PricingUnits\s*\(\s*x_PricingUnitDescription:\s*string,\s*x_PricingBlockSize:\s*real,\s*PricingUnit:\s*string\s*\)')
        $alterColumn = [regex]::Match($commands, '\.alter\s+column\s+PricingUnits\.x_PricingBlockSize\s+type\s*=\s*real')
    }

    It 'Should not remove the columns of PricingUnits' {
        $commands | Should -Not -Match '\.alter\s+table\s+PricingUnits\s*\(' -Because '.alter table deletes the data of every column that it does not list'
        $commands | Should -Not -Match 'table\s+PricingUnits\s*\(\s*ignore\s*:' -Because 'a placeholder column is only needed to remove the other columns'
    }

    It 'Should create PricingUnits without a change to an existing table' {
        $createTable.Success | Should -BeTrue -Because '.create table does nothing when the table exists, so the data stays'
    }

    It 'Should change the type of x_PricingBlockSize for hubs deployed before v12' {
        $alterColumn.Success | Should -BeTrue -Because '.create-merge and .alter table fail when the existing column is decimal'
        $alterColumn.Index | Should -BeGreaterThan $createTable.Index -Because 'the column must exist before its type is changed'
    }
}
