# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

& "$PSScriptRoot/../Initialize-Tests.ps1"

InModuleScope 'FinOpsToolkit' {
    Describe 'Repair-FinOpsHub' {
        BeforeAll {
            # Reads the released table schema from the setup script so the command can't drift from it
            function getReleasedSchema([string] $Version)
            {
                $path = Join-Path $PSScriptRoot "../../../templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/scripts/IngestionSetup_$Version.kql"
                $block = [regex]::Match((Get-Content $path -Raw), "(?s)\.create-merge table Prices_final_$Version \((.*?)\r?\n\)").Groups[1].Value
                return [regex]::Matches($block, '(?m)^\s+(\w+):\s+(\w+)') | ForEach-Object { "$($_.Groups[1].Value):$($_.Groups[2].Value)" }
            }

            $released = @{ v1_0 = @(getReleasedSchema 'v1_0'); v1_2 = @(getReleasedSchema 'v1_2') }
            $uri = 'https://myhub.westus.kusto.windows.net'

            Mock -CommandName 'Get-AzContext' -MockWith { @{ Name = 'test' } }
            Mock -CommandName 'Get-AzAccessToken' -MockWith { @{ Token = 'token' } }
            Mock -CommandName 'Invoke-RestMethod' -MockWith {
                $csl = ($Body | ConvertFrom-Json).csl
                $version = [regex]::Match($csl, 'v1_\d').Value
                $value = if ($csl -like '.show table*') { $script:schemas[$version] -join ',' } else { $script:transformColumns }
                $row = if ($csl -like '.show table*') { @('table', $value) } else { @($value) }
                return @{ Tables = @(@{ Rows = @(, $row) }) }
            }
        }

        BeforeEach {
            $script:transformColumns = 0
            $script:schemas = @{
                v1_0 = $released.v1_0 + 'x_SkuOrderName:string'
                v1_2 = $released.v1_2 + 'x_SkuOrderName:string'
            }
        }

        It 'Should read the released schemas' {
            $released.v1_0.Count | Should -Be 53
            $released.v1_2.Count | Should -Be 55
        }

        It 'Should drop the extra column from both tables' {
            $result = Repair-FinOpsHub -ClusterUri $uri -Confirm:$false

            $result.Target | Should -Be 'Prices_final_v1_0', 'Prices_final_v1_2'
            $result.Status | Should -Be 'Repaired', 'Repaired'
            foreach ($table in 'Prices_final_v1_0', 'Prices_final_v1_2')
            {
                Should -Invoke -CommandName 'Invoke-RestMethod' -Times 1 -Exactly -ParameterFilter {
                    $Uri -eq 'https://myhub.westus.kusto.windows.net/v1/rest/mgmt' -and ($Body | ConvertFrom-Json).csl -eq ".drop column $table.x_SkuOrderName"
                }
            }
        }

        It 'Should repair when the column is mid-table, as on hubs first deployed with a development build' {
            foreach ($version in 'v1_0', 'v1_2')
            {
                $index = $released[$version].IndexOf('x_SkuPartNumber:string')
                $script:schemas[$version] = @($released[$version][0..($index - 1)]) + 'x_SkuOrderName:string' + @($released[$version][$index..($released[$version].Count - 1)])
            }

            $result = Repair-FinOpsHub -ClusterUri $uri -Confirm:$false

            $result.Status | Should -Be 'Repaired', 'Repaired'
        }

        It 'Should not change anything with -WhatIf' {
            $result = Repair-FinOpsHub -ClusterUri $uri -WhatIf

            $result.Status | Should -Be 'NeedsRepair', 'NeedsRepair'
            Should -Invoke -CommandName 'Invoke-RestMethod' -Times 0 -ParameterFilter { $Body -like '*.drop*' }
        }

        It 'Should do nothing when the column is absent' {
            $script:schemas = $released

            $result = Repair-FinOpsHub -ClusterUri $uri -Confirm:$false

            $result.Status | Should -Be 'NotNeeded', 'NotNeeded'
            Should -Invoke -CommandName 'Invoke-RestMethod' -Times 0 -ParameterFilter { $Body -like '*.drop*' }
        }

        It 'Should change neither table when <Name>' -ForEach @(
            @{ Name = 'columns are out of order'; Change = { param($s) @($s[1], $s[0]) + @($s | Select-Object -Skip 2) + 'x_SkuOrderName:string' } }
            @{ Name = 'the extra column has a different type'; Change = { param($s) $s + 'x_SkuOrderName:int' } }
            @{ Name = 'another column was added'; Change = { param($s) $s + 'x_Custom:string' + 'x_SkuOrderName:string' } }
            @{ Name = 'a column is missing'; Change = { param($s) @($s | Select-Object -Skip 1) + 'x_SkuOrderName:string' } }
            @{ Name = 'a column name has different casing'; Change = { param($s) @('billingAccountId:string') + @($s | Select-Object -Skip 1) + 'x_SkuOrderName:string' } }
            @{ Name = 'a column type differs'; Change = { param($s) @('BillingAccountId:int') + @($s | Select-Object -Skip 1) + 'x_SkuOrderName:string' } }
        ) {
            # Only the second table differs, so this also checks the first one isn't changed
            $script:schemas.v1_2 = & $Change $released.v1_2

            { Repair-FinOpsHub -ClusterUri $uri -Confirm:$false } | Should -Throw '*Prices_final_v1_2*No tables were changed*'
            Should -Invoke -CommandName 'Invoke-RestMethod' -Times 0 -ParameterFilter { $Body -like '*.drop*' }
        }

        It 'Should change neither table when the other table has an unrelated difference and no extra column' {
            $script:schemas.v1_2 = $released.v1_2 + 'x_Custom:string'

            { Repair-FinOpsHub -ClusterUri $uri -Confirm:$false } | Should -Throw '*Prices_final_v1_2*No tables were changed*'
            Should -Invoke -CommandName 'Invoke-RestMethod' -Times 0 -ParameterFilter { $Body -like '*.drop*' }
        }

        It 'Should warn and still repair when the price transform returns the column' {
            $script:transformColumns = 1
            Mock -CommandName 'Write-Warning'

            $result = Repair-FinOpsHub -ClusterUri $uri -Confirm:$false

            $result.Status | Should -Be 'Repaired', 'Repaired'
            Should -Invoke -CommandName 'Write-Warning' -Times 2 -Exactly -ParameterFilter { $Message -like '*until you upgrade the hub*' }
        }

        It 'Should request a token for <Audience>' -ForEach @(
            @{ ClusterUri = 'https://a.westus.kusto.windows.net'; Audience = 'https://kusto.kusto.windows.net' }
            @{ ClusterUri = 'https://a.z0.kusto.fabric.microsoft.com'; Audience = 'https://kusto.kusto.windows.net' }
            @{ ClusterUri = 'https://a.usgovvirginia.kusto.usgovcloudapi.net'; Audience = 'https://kusto.kusto.usgovcloudapi.net' }
            @{ ClusterUri = 'https://a.chinaeast2.kusto.chinacloudapi.cn'; Audience = 'https://kusto.kusto.chinacloudapi.cn' }
        ) {
            Repair-FinOpsHub -ClusterUri $ClusterUri -WhatIf

            Should -Invoke -CommandName 'Get-AzAccessToken' -Times 1 -Exactly -ParameterFilter { $ResourceUrl -eq $Audience }
        }

        It 'Should not send a token to <ClusterUri>' -ForEach @(
            @{ ClusterUri = 'http://a.westus.kusto.windows.net' }
            @{ ClusterUri = 'https://example.com' }
            @{ ClusterUri = 'https://a.kusto.windows.net.example.com' }
        ) {
            { Repair-FinOpsHub -ClusterUri $ClusterUri } | Should -Throw
            Should -Invoke -CommandName 'Get-AzAccessToken' -Times 0
        }

        Context 'By hub name' {
            BeforeAll {
                Mock -CommandName 'Get-FinOpsHub' -MockWith { $script:hubs }
                Mock -CommandName 'Get-AzResource' -MockWith { @{ Properties = @{ uri = 'https://myhub.westus.kusto.windows.net' } } }
            }

            BeforeEach {
                $script:hubs = @{ Name = 'MyHub'; Resources = @(
                        @{ ResourceType = 'Microsoft.Storage/storageAccounts'; ResourceId = 'storage' }
                        @{ ResourceType = 'Microsoft.Kusto/clusters'; ResourceId = 'cluster' }
                    )
                }
            }

            It 'Should find the hub cluster' {
                $result = Repair-FinOpsHub -Name 'MyHub' -Confirm:$false

                $result.Status | Should -Be 'Repaired', 'Repaired'
                Should -Invoke -CommandName 'Get-AzResource' -Times 1 -Exactly -ParameterFilter { $ResourceId -eq 'cluster' }
            }

            It 'Should fail when the hub is not found' {
                $script:hubs = @()

                { Repair-FinOpsHub -Name 'MyHub' } | Should -Throw '*Found 0 FinOps hubs*'
            }

            It 'Should fail when the hub has no cluster' {
                $script:hubs.Resources = @($script:hubs.Resources[0])

                { Repair-FinOpsHub -Name 'MyHub' } | Should -Throw '*-ClusterUri*'
            }
        }
    }
}
