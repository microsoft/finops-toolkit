# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

if (-not (Get-Module -Name 'FinOpsToolkit'))
{
    $rootDirectory = ((Get-Item -Path $PSScriptRoot).Parent.Parent).FullName
    $modulePath = (Get-ChildItem -Path $rootDirectory -Include 'FinOpsToolKit.psm1' -Recurse).FullName
    Import-Module -FullyQualifiedName $modulePath
}

InModuleScope 'FinOpsToolkit' {
    BeforeAll {
        function New-MockResource
        {
            [CmdletBinding()]
            param
            (
                [Parameter()]
                [string]
                $SubscriptionId,

                [Parameter()]
                [string]
                $ResourceGroupName,

                [Parameter()]
                [string]
                $Name,

                [Parameter()]
                [string]
                $ResourceType = 'Microsoft.Storage/storageAccounts',

                [Parameter()]
                [string]
                $ResourceName = "$Name-store",

                [Parameter()]
                [string]
                $Version
            )

            $rg = "/subscriptions/$SubscriptionId/resourceGroups/$ResourceGroupName"
            $tags = @{
                'cm-resource-parent' = "$rg/providers/Microsoft.Cloud/hubs/$Name"
            }
            if ($Version)
            {
                $tags['ftk-version'] = $Version
            }

            return [PSCustomObject]@{
                Id           = "$rg/providers/$ResourceType/$ResourceName"
                Type         = $ResourceType
                ResourceType = $ResourceType
                Name         = $ResourceName
                Tags         = $tags
            }
        }

        function New-MockHub
        {
            [CmdletBinding()]
            param
            (
                [Parameter()]
                [string]
                $SubscriptionId,

                [Parameter()]
                [string[]]
                $Versions
            )

            # Hub with storage, Data Factory, Key Vault, managed identity, and Data Explorer
            $types = @(
                'Microsoft.Storage/storageAccounts',
                'Microsoft.DataFactory/factories',
                'Microsoft.KeyVault/vaults',
                'Microsoft.ManagedIdentity/userAssignedIdentities',
                'Microsoft.Kusto/clusters',
                'Microsoft.Network/virtualNetworks'
            )
            for ($i = 0; $i -lt $types.Count; $i++)
            {
                $version = if ($Versions) { $Versions[$i % $Versions.Count] } else { $null }
                New-MockResource `
                    -SubscriptionId $SubscriptionId `
                    -ResourceGroupName 'rg' `
                    -Name 'hub' `
                    -ResourceType $types[$i] `
                    -ResourceName "hub-$i" `
                    -Version $version
            }
        }
    }

    Describe 'Get-FinOpsHub' {
        BeforeAll {
            function Get-AzContext {}
            function Get-AzResource {}
        }

        Context 'AzContext' {
            BeforeAll {
                Mock -CommandName 'Get-AzContext'
            }

            It 'Should throw if Az context is not set' {
                { Get-FinOpsHub } | Should -Throw
            }
        }

        Context 'Tag Filtering' {
            BeforeDiscovery {
                $id = (New-Guid).Guid
                $hubPartial = 'hub'
                $hub1 = 'hub1'
                $hub2 = 'hub2'
                $newHub = 'newHub'
                $hubWild = 'hub*'
                $rgPartial = 'test'
                $rgFull = 'testRg'
                $newRg = 'newRg'
                $rgWild = 'test*'
                $noMatch = 'fake'
                $tagTemplate = "/subscriptions/$id/resourceGroups/{0}/providers/Microsoft.Cloud/hubs/{1}"
            }

            BeforeAll {
                $hubPartial = 'hub'
                $hub1 = 'hub1'
                $hub2 = 'hub2'
                $newHub = 'newHub'
                $hubWild = 'hub*'
                $rgPartial = 'test'
                $rgFull = 'testRg'
                $newRg = 'newRg'
                $rgWild = 'test*'
                $noMatch = 'fake'
                $tagTemplate = "/subscriptions/$id/resourceGroups/{0}/providers/Microsoft.Cloud/hubs/{1}"
                Mock -CommandName 'Get-AzContext' -MockWith { @{Subscription = @{Id = $id } } }
            }

            It "Returns 3 FinOps Hubs: '$hubPartial', '$hub1', '$hub2' [ResourceGroup]: '$rgFull' with [Name filter]: '$hubWild' and [ResourceGroup filter]: 'null'" {
                Mock -CommandName Get-AzResource -MockWith {
                    @(
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $hubPartial),
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $hub1),
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $hub2),
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $newRg -Name $newHub)
                    )
                }
                $result = Get-FinOpsHub -Name $hubWild
                $result.Count | Should -Be 3
            }

            It "Returns 1 FinOps Hub: '$hubPartial' [ResourceGroup]: '$rgFull' with [Name filter]: '$hubPartial' and [ResourceGroup filter]: 'null'" {
                Mock -CommandName Get-AzResource -MockWith {
                    @(
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $hubPartial),
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $hub1)
                    )
                }
                $result = Get-FinOpsHub -Name $hubPartial
                $result.Count | Should -Be 1
            }

            It "Returns 0 FinOps Hubs: '' [ResourceGroup]: '' with [Name filter]: '$noMatch' and [ResourceGroup filter]: 'null'" {
                Mock -CommandName Get-AzResource -MockWith {
                    @(
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $hubPartial),
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $hub1)
                    )
                }
                $result = Get-FinOpsHub -Name $noMatch
                $result.Count | Should -Be 0
            }

            It "Returns 4 FinOps Hubs: '$hubPartial', '$newHub', '$hub2', '$hub1' [ResourceGroup]: '$rgFull', 'newRg' with [Name filter]: 'null' and [ResourceGroup filter]: 'null'" {
                Mock -CommandName Get-AzResource -MockWith {
                    @(
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $hubPartial),
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $newHub),
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $hub2),
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $newRg -Name $hub1)
                    )
                }
                $result = Get-FinOpsHub
                $result.Count | Should -Be 4
            }

            It "Returns 0 FinOps Hubs: '' [ResourceGroup]: '' with [Name filter]: '$noMatch' and [ResourceGroup filter]: 'null'" {
                Mock -CommandName Get-AzResource -MockWith {
                    @(
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $hubPartial),
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $hub1)
                    )
                }
                $result = Get-FinOpsHub -Name $noMatch
                $result.Count | Should -Be 0
            }

            It "Returns 2 FinOps Hubs: '$hubPartial', '$hub1' [ResourceGroup]: '$rgFull', '$rgPartial' with [Name filter]: 'null' and [ResourceGroup filter]: '$rgWild'" {
                Mock -CommandName Get-AzResource -MockWith {
                    @(
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $hubPartial),
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgPartial -Name $hub1)
                    )
                }
                $result = Get-FinOpsHub -ResourceGroupName $rgWild
                $result.Count | Should -Be 2
            }

            It "Returns 2 FinOps Hubs: '$hubPartial', '$hub1', '$hub1' [ResourceGroup]: '$rgFull', '$rgPartial' with [Name filter]: '$hubWild' and [ResourceGroup filter]: '$rgWild'" {
                Mock -CommandName Get-AzResource -MockWith {
                    @(
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgFull -Name $hubPartial),
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgPartial -Name $hub1),
                        (New-MockResource -SubscriptionId $id -ResourceGroupName $rgPartial -Name $hub1)
                    )
                }
                $result = Get-FinOpsHub -ResourceGroupName $rgWild
                $result.Count | Should -Be 2
            }
        }

        Context 'Version' {
            BeforeAll {
                $id = (New-Guid).Guid
                Mock -CommandName 'Get-AzContext' -MockWith { @{Subscription = @{Id = $id } } }
            }

            It 'Returns the ftk-version tag value' {
                Mock -CommandName 'Get-AzResource' -MockWith { New-MockHub -SubscriptionId $id -Versions '16.0' }
                $result = Get-FinOpsHub
                $result.Version | Should -Be '16.0'
            }

            It 'Returns the highest ftk-version tag value when resources differ' {
                Mock -CommandName 'Get-AzResource' -MockWith { New-MockHub -SubscriptionId $id -Versions '0.12', '16.0', '9.0', '16.0-dev' }
                $result = Get-FinOpsHub
                $result.Version | Should -Be '16.0'
            }

            It 'Compares ftk-version tag values as versions, not strings' {
                Mock -CommandName 'Get-AzResource' -MockWith { New-MockHub -SubscriptionId $id -Versions '9.0', '10.0', '0.12' }
                $result = Get-FinOpsHub
                $result.Version | Should -Be '10.0'
            }

            It 'Returns a prerelease ftk-version tag value when it is the highest' {
                Mock -CommandName 'Get-AzResource' -MockWith { New-MockHub -SubscriptionId $id -Versions '15.0', '16.0-dev' }
                $result = Get-FinOpsHub
                $result.Version | Should -Be '16.0-dev'
            }

            It 'Falls back to resource counts when no resource has the ftk-version tag' {
                Mock -CommandName 'Get-AzResource' -MockWith { New-MockHub -SubscriptionId $id }
                $result = Get-FinOpsHub
                $result.Version | Should -Be '0.1'
                $result.Status | Should -Be 'DeployedWithExtraResources'
            }

            It 'Does not carry the version over to the next hub' {
                Mock -CommandName 'Get-AzResource' -MockWith {
                    @(New-MockHub -SubscriptionId $id -Versions '16.0')
                    New-MockResource -SubscriptionId $id -ResourceGroupName 'rg2' -Name 'storageOnly'
                }
                $result = Get-FinOpsHub
                $result.Count | Should -Be 2
                ($result | Where-Object Name -EQ 'hub').Version | Should -Be '16.0'
                ($result | Where-Object Name -EQ 'storageOnly').Version | Should -BeNullOrEmpty
            }
        }
    }
}
