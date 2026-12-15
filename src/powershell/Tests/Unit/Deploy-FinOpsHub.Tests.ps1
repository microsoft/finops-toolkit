# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

& "$PSScriptRoot/../Initialize-Tests.ps1"

InModuleScope 'FinOpsToolkit' {
    Describe 'Deploy-FinOpsHub' {
        BeforeAll {
            function Get-AzResourceGroup {}
            function New-AzResourceGroup {}
            function New-AzResourceGroupDeployment {
                param($TemplateFile, $TemplateParameterObject, $ResourceGroupName)
            }

            [Diagnostics.CodeAnalysis.SuppressMessageAttribute("PSUseDeclaredVarsMoreThanAssignments", "")]
            $hubName = 'ftk-test-Deploy-FinOpsHub'

            [Diagnostics.CodeAnalysis.SuppressMessageAttribute("PSUseDeclaredVarsMoreThanAssignments", "")]
            $rgName = 'ftk-test'

            [Diagnostics.CodeAnalysis.SuppressMessageAttribute("PSUseDeclaredVarsMoreThanAssignments", "")]
            $location = 'eastus'
        }

        Context "WhatIf" {
            It 'Should run without error' {
                # Arrange
                Mock -CommandName 'Test-ShouldProcess' { return $false }
                Mock -CommandName 'Get-AzResourceGroup' { return $null }
                Mock -CommandName 'Initialize-FinOpsHubDeployment' { }

                # Act
                Deploy-FinOpsHub -WhatIf -Name $hubName -ResourceGroupName $rgName -Location $location

                # Assert
                Should -Invoke -CommandName 'Initialize-FinOpsHubDeployment' -Times 1 -ParameterFilter { $WhatIf -eq $true }
                @('CreateResourceGroup', 'CreateTempDirectory', 'DownloadTemplate', 'DeployFinOpsHub') | ForEach-Object {
                    Should -Invoke -CommandName 'Test-ShouldProcess' -Times 1 -ParameterFilter { $Action -eq $_ }
                }
            }
        }

        Context 'Resource groups' {
            BeforeAll {
                Mock -CommandName 'Initialize-FinOpsHubDeployment'
            }

            It 'Should create RG if it does not exist' {
                # Arrange
                Mock -CommandName 'Get-AzResourceGroup' -MockWith { return $null }
                Mock -CommandName 'New-AzResourceGroup' -MockWith { }
                Mock -CommandName 'Test-ShouldProcess' -MockWith { return $Action -eq 'CreateResourceGroup' }

                # Act
                Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location

                # Assert
                Should -Invoke -CommandName 'Get-AzResourceGroup' -Times 1
                Should -Invoke -CommandName 'New-AzResourceGroup' -Times 1
            }

            It 'Should use RG if it exists' {
                # Arrange
                Mock -CommandName 'Get-AzResourceGroup' -MockWith { return $rgName }
                Mock -CommandName 'New-AzResourceGroup' -MockWith { }
                Mock -CommandName 'Test-ShouldProcess' -MockWith { return $Action -eq 'CreateResourceGroup' }

                # Act
                Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location

                # Assert
                Should -Invoke -CommandName 'Get-AzResourceGroup' -Times 1
                Should -Invoke -CommandName 'New-AzResourceGroup' -Times 0
            }
        }

        Context 'Initialize' {
            It 'Should call Initialize-FinOpsHubDeployment' {
                # Arrange
                Mock -CommandName 'Get-AzResourceGroup' -MockWith { return $rgName }
                Mock -CommandName 'Initialize-FinOpsHubDeployment'
                Mock -CommandName 'Test-ShouldProcess' -MockWith { return $false }

                # Act
                Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location

                # Assert
                Should -Invoke -CommandName 'Initialize-FinOpsHubDeployment' -Times 1
            }
        }

        Context 'Download template' {
            It 'Should save the template from GitHub' -Skip {
            }
            It 'Should clean up template after deployment' -Skip {
            }
        }

        Context 'Deploy' {
            BeforeAll {
                Mock -CommandName 'Initialize-FinOpsHubDeployment'
            }

            It 'Should deploy the template' {
                # Arrange
                Mock -CommandName 'Get-AzResourceGroup' -MockWith { return $rgName }
                Mock -CommandName 'New-AzResourceGroupDeployment'
                Mock -CommandName 'Test-ShouldProcess' -MockWith { return $Action -eq 'DeployFinOpsHub' }

                # Act
                Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location

                # Assert
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -Times 1
            }
            It 'Should warn and still return the deployment when the Data Factory lookup fails' {
                # Arrange
                Mock -CommandName 'Get-AzResourceGroup' -MockWith { return $rgName }
                Mock -CommandName 'New-AzResourceGroupDeployment' -MockWith { return [pscustomobject]@{ Outputs = @{ dataFactoryName = [pscustomobject]@{ Value = 'adf' } } } }
                Mock -CommandName 'Test-ShouldProcess' -MockWith { return $Action -eq 'DeployFinOpsHub' }
                Mock -CommandName 'Get-AzDataFactoryV2' -MockWith { throw 'lookup failed' }
                Mock -CommandName 'Grant-FinOpsHubFabricAccess'

                # Act
                $result = Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -FabricQueryUri 'https://x.kusto.fabric.microsoft.com' -WarningVariable warn -WarningAction SilentlyContinue

                # Assert
                $result | Should -Not -BeNullOrEmpty
                $warn | Should -Not -BeNullOrEmpty
                Should -Invoke -CommandName 'Grant-FinOpsHubFabricAccess' -Times 0
            }
            It 'Should add tags to the deployment' -Skip {
            }
            It 'Should deploy' -Skip {
            }
        }

        Context 'Old tests' {
            BeforeAll {
                Mock -CommandName 'Get-AzResourceGroup' -MockWith { return @{ ResourceGroupName = $rgName } }
                Mock -CommandName 'New-AzResourceGroup'
                Mock -CommandName 'Save-FinOpsHubTemplate'
                Mock -CommandName 'Initialize-FinOpsHubDeployment'
            }

            It 'Should throw if template file is not found' {
                Mock -CommandName 'Get-ChildItem'
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version 'latest' } | Should -Throw
                Should -Invoke -CommandName 'Get-ChildItem' -Times 1
            }

            Context 'More' {
                BeforeAll {
                    $templateFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'FinOps/finops-hub-v1.0.0/main.bicep'
                    Mock -CommandName 'Get-ChildItem' -MockWith { return @{ FullName = $templateFile } }
                    Mock -CommandName 'New-AzResourceGroupDeployment'
                }

                It 'Should deploy the template without throwing' {
                    { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version 'latest' } | Should -Not -Throw
                    Should -Invoke -CommandName 'Get-ChildItem' -Times 1
                    Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter { @{ TemplateFile = $templateFile } } -Times 1
                }

                It 'Should deploy the template with tags' {
                    { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Tags @{ Test = 'Tag' } -Version 'latest' } | Should -Not -Throw
                    Should -Invoke -CommandName 'Get-ChildItem' -Times 1
                    Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                        @{
                            TemplateParameterObject = @{
                                tags = @{
                                    Test = 'Tag'
                                }
                            }
                        }
                    } -Times 1
                }

                It 'Should deploy the template with StorageSku' {
                    $storageSku = 'Premium_ZRS'
                    { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -StorageSku $storageSku -Version 'latest' } | Should -Not -Throw
                    Should -Invoke -CommandName 'Get-ChildItem' -Times 1
                    Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                        @{
                            TemplateParameterObject = @{
                                storageSku = $storageSku
                            }
                        }
                    } -Times 1
                }

                It 'Should deploy the template with RemoteHubStorageUri' {
                    $remoteHubStorageUri = 'https://primaryhub.dfs.core.windows.net/'
                    { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -RemoteHubStorageUri $remoteHubStorageUri -Version 'latest' } | Should -Not -Throw
                    Should -Invoke -CommandName 'Get-ChildItem' -Times 1
                    Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                        $TemplateParameterObject.remoteHubStorageUri -eq $remoteHubStorageUri
                    } -Times 1
                }

                It 'Should deploy the template with RemoteHubStorageKey' {
                    $remoteHubStorageKey = 'abc123...xyz789=='
                    { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -RemoteHubStorageKey $remoteHubStorageKey -Version 'latest' } | Should -Not -Throw
                    Should -Invoke -CommandName 'Get-ChildItem' -Times 1
                    Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                        $TemplateParameterObject.remoteHubStorageKey -eq $remoteHubStorageKey
                    } -Times 1
                }

                It 'Should deploy the template with both RemoteHub parameters' {
                    $remoteHubStorageUri = 'https://primaryhub.dfs.core.windows.net/'
                    $remoteHubStorageKey = 'abc123...xyz789=='
                    { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -RemoteHubStorageUri $remoteHubStorageUri -RemoteHubStorageKey $remoteHubStorageKey -Version 'latest' } | Should -Not -Throw
                    Should -Invoke -CommandName 'Get-ChildItem' -Times 1
                    Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                        $TemplateParameterObject.remoteHubStorageUri -eq $remoteHubStorageUri -and $TemplateParameterObject.remoteHubStorageKey -eq $remoteHubStorageKey
                    } -Times 1
                }
            }
        }

        Context 'Network mode' {
            BeforeAll {
                Mock -CommandName 'Get-AzResourceGroup' -MockWith { return @{ ResourceGroupName = $rgName } }
                Mock -CommandName 'New-AzResourceGroup'
                Mock -CommandName 'Save-FinOpsHubTemplate'
                Mock -CommandName 'Initialize-FinOpsHubDeployment'
                $templateFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'FinOps/finops-hub-v1.0.0/main.bicep'
                Mock -CommandName 'Get-ChildItem' -MockWith { return @{ FullName = $templateFile } }
                Mock -CommandName 'New-AzResourceGroupDeployment'
            }

            It 'Should default to public access without a NAT Gateway' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version 'latest' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    $TemplateParameterObject.enablePublicAccess -eq $true -and -not $TemplateParameterObject.ContainsKey('enableNatGateway')
                } -Times 1
            }

            It "Should map -NetworkMode 'public' to enablePublicAccess and no NAT Gateway" {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -NetworkMode 'public' -Version 'latest' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    $TemplateParameterObject.enablePublicAccess -eq $true -and -not $TemplateParameterObject.ContainsKey('enableNatGateway')
                } -Times 1
            }

            It "Should map -NetworkMode 'vnet' to private access without a NAT Gateway" {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -NetworkMode 'vnet' -Version 'latest' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    $TemplateParameterObject.enablePublicAccess -eq $false -and -not $TemplateParameterObject.ContainsKey('enableNatGateway')
                } -Times 1
            }

            It "Should map -NetworkMode 'private' to private access with a NAT Gateway" {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -NetworkMode 'private' -Version 'latest' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    $TemplateParameterObject.enablePublicAccess -eq $false -and $TemplateParameterObject.enableNatGateway -eq $true
                } -Times 1
            }

            It 'Should map deprecated -DisablePublicAccess to vnet (no NAT Gateway)' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -DisablePublicAccess -Version 'latest' -WarningAction 'SilentlyContinue' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    $TemplateParameterObject.enablePublicAccess -eq $false -and -not $TemplateParameterObject.ContainsKey('enableNatGateway')
                } -Times 1
            }

            It 'Should let -NetworkMode win over deprecated -DisablePublicAccess' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -NetworkMode 'private' -DisablePublicAccess -Version 'latest' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    $TemplateParameterObject.enablePublicAccess -eq $false -and $TemplateParameterObject.enableNatGateway -eq $true
                } -Times 1
            }

            It 'Should throw when private mode targets a version older than 15.0' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -NetworkMode 'private' -Version '14.0' } | Should -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -Times 0
            }

            It 'Should download each deployment to its own folder' {
                $script:destinations = @()
                Mock -CommandName 'Save-FinOpsHubTemplate' -MockWith { $script:destinations += $Destination }
                Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version '14' | Out-Null
                Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version '14' | Out-Null
                $script:destinations.Count | Should -Be 2
                ($script:destinations | Select-Object -Unique).Count | Should -Be 2
            }

            It 'Should accept release versions listed without a minor number' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version '14' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    $TemplateParameterObject.ContainsKey('enableManagedExports') -and $TemplateParameterObject.ContainsKey('enablePurgeProtection')
                } -Times 1
            }

            It 'Should not pass parameters a release version does not have' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version '0.7' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    -not $TemplateParameterObject.ContainsKey('enableManagedExports') -and -not $TemplateParameterObject.ContainsKey('fabricQueryUri')
                } -Times 1
            }

            It 'Should pass enableNatGateway when private mode targets version 15.0 or later' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -NetworkMode 'private' -Version '15.0' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    $TemplateParameterObject.enableNatGateway -eq $true
                } -Times 1
            }

            It 'Should throw when private mode targets single-component version "14"' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -NetworkMode 'private' -Version '14' } | Should -Throw -ExpectedMessage '*requires hub template version 15.0*'
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -Times 0
            }

            It 'Should pass enableNatGateway when private mode targets single-component version "15"' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -NetworkMode 'private' -Version '15' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    $TemplateParameterObject.enableNatGateway -eq $true
                } -Times 1
            }

            It 'Should pass enableKeyVaultRbacAuthorization when the switch is set on version <Version>' -TestCases @(
                @{ Version = '16.0' }
                @{ Version = '16' }
                @{ Version = 'v16' }
            ) {
                param($Version)
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -EnableKeyVaultRbacAuthorization -Version $Version } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    $TemplateParameterObject.enableKeyVaultRbacAuthorization -eq $true
                } -Times 1
            }

            It 'Should throw a friendly error when -EnableKeyVaultRbacAuthorization targets version <Version>' -TestCases @(
                @{ Version = '15.0' }
                @{ Version = '14' }
            ) {
                param($Version)
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -EnableKeyVaultRbacAuthorization -Version $Version } | Should -Throw -ExpectedMessage '*16*'
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -Times 0
            }

            It 'Should pass fabricCapacityUnits 0 (F0) on version <Version>' -TestCases @(
                @{ Version = 'latest' }
                @{ Version = '16.0' }
            ) {
                param($Version)
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -FabricCapacityUnits 0 -Version $Version } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    $TemplateParameterObject.fabricCapacityUnits -eq 0
                } -Times 1
            }

            It 'Should throw a friendly error when -FabricCapacityUnits 0 targets version <Version>' -TestCases @(
                @{ Version = '15.0' }
                @{ Version = '14' }
            ) {
                param($Version)
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -FabricCapacityUnits 0 -Version $Version } | Should -Throw -ExpectedMessage '*F0*16.0*'
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -Times 0
            }

            It 'Should not pass enableKeyVaultRbacAuthorization when the switch is not set' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version 'latest' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    -not $TemplateParameterObject.ContainsKey('enableKeyVaultRbacAuthorization')
                } -Times 1
            }
        }

        Context 'Version parsing' {
            BeforeAll {
                Mock -CommandName 'Get-AzResourceGroup' -MockWith { return @{ ResourceGroupName = $rgName } }
                Mock -CommandName 'New-AzResourceGroup'
                Mock -CommandName 'Save-FinOpsHubTemplate'
                Mock -CommandName 'Initialize-FinOpsHubDeployment'
                $templateFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'FinOps/finops-hub-v1.0.0/main.bicep'
                Mock -CommandName 'Get-ChildItem' -MockWith { return @{ FullName = $templateFile } }
            }

            BeforeEach {
                $script:capturedParams = $null
                Mock -CommandName 'New-AzResourceGroupDeployment' -MockWith { $script:capturedParams = $TemplateParameterObject }
            }

            It 'Should not throw for a single-component version like "13"' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version '13' } | Should -Not -Throw
            }

            It 'Should pass the raw single-component version to Save-FinOpsHubTemplate' {
                Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version '13'
                Should -Invoke -CommandName 'Save-FinOpsHubTemplate' -ParameterFilter { $Version -eq '13' } -Times 1
            }

            It 'Should produce the same parameter set for "13" as for "13.0"' {
                Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version '13'
                $shortKeys = ($script:capturedParams.Keys | Sort-Object) -join ','

                Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version '13.0'
                $dottedKeys = ($script:capturedParams.Keys | Sort-Object) -join ','

                $shortKeys | Should -Be $dottedKeys
                $shortKeys | Should -Match 'enablePurgeProtection'
            }

            It 'Should produce the same parameter set for "12" as for "12.0"' {
                Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version '12'
                $shortKeys = ($script:capturedParams.Keys | Sort-Object) -join ','

                Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version '12.0'
                $dottedKeys = ($script:capturedParams.Keys | Sort-Object) -join ','

                $shortKeys | Should -Be $dottedKeys
                $shortKeys | Should -Match 'enableManagedExports'
                $shortKeys | Should -Not -Match 'enablePurgeProtection'
            }

            It 'Should accept a "v" prefix like "<version>" and match the unprefixed version' -ForEach @(
                @{ version = 'v13'; plain = '13' }
                @{ version = 'v13.0'; plain = '13.0' }
                @{ version = 'v12'; plain = '12.0' }
            ) {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version $version } | Should -Not -Throw
                $prefixedKeys = ($script:capturedParams.Keys | Sort-Object) -join ','

                Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version $plain
                $plainKeys = ($script:capturedParams.Keys | Sort-Object) -join ','

                $prefixedKeys | Should -Be $plainKeys
            }

            It 'Should pass "<version>" to Save-FinOpsHubTemplate as "<expected>" so the release is found' -ForEach @(
                @{ version = 'v13'; expected = '13' }
                @{ version = 'v13.0'; expected = '13.0' }
                @{ version = '13'; expected = '13' }
                @{ version = 'latest'; expected = 'latest' }
            ) {
                Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version $version
                Should -Invoke -CommandName 'Save-FinOpsHubTemplate' -ParameterFilter { $Version -ceq $expected } -Times 1 -Exactly
            }

            It 'Should gate private mode on a "v" prefixed version like "<version>"' -ForEach @(
                @{ version = 'v14'; shouldThrow = $true }
                @{ version = 'v14.0'; shouldThrow = $true }
                @{ version = 'v15'; shouldThrow = $false }
                @{ version = 'v15.1'; shouldThrow = $false }
            ) {
                $call = { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -NetworkMode 'private' -Version $version }
                if ($shouldThrow) { $call | Should -Throw -ExpectedMessage '*requires hub template version 15.0*' }
                else { $call | Should -Not -Throw }
            }

            It 'Should treat a two-digit minor version like "0.10" as newer than "0.7"' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version '0.10' } | Should -Not -Throw
                $script:capturedParams.Keys | Should -Contain 'fabricQueryUri'
                $script:capturedParams.Keys | Should -Not -Contain 'enableManagedExports'
            }

            It 'Should skip version checks and include the latest parameters for "latest"' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version 'latest' } | Should -Not -Throw
                $script:capturedParams.Keys | Should -Contain 'enablePurgeProtection'
            }

            It 'Should not break an already-dotted version like "0.4"' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version '0.4' } | Should -Not -Throw
                $script:capturedParams.Keys | Should -Contain 'remoteHubStorageUri'
                $script:capturedParams.Keys | Should -Not -Contain 'enableInfrastructureEncryption'
            }
        }

        Context 'Retention' {
            BeforeAll {
                Mock -CommandName 'Get-AzResourceGroup' -MockWith { return @{ ResourceGroupName = $rgName } }
                Mock -CommandName 'New-AzResourceGroup'
                Mock -CommandName 'Save-FinOpsHubTemplate'
                Mock -CommandName 'Initialize-FinOpsHubDeployment'
                $templateFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'FinOps/finops-hub-v1.0.0/main.bicep'
                Mock -CommandName 'Get-ChildItem' -MockWith { return @{ FullName = $templateFile } }
                Mock -CommandName 'New-AzResourceGroupDeployment'
            }

            It 'Should not pass retention when not specified so a redeploy keeps stored values (#2206, #2348)' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version 'latest' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    -not $TemplateParameterObject.ContainsKey('exportRetentionInDays') `
                        -and -not $TemplateParameterObject.ContainsKey('ingestionRetentionInMonths') `
                        -and -not $TemplateParameterObject.ContainsKey('dataExplorerRawRetentionInDays') `
                        -and -not $TemplateParameterObject.ContainsKey('dataExplorerFinalRetentionInMonths')
                } -Times 1
            }

            It 'Should pass retention when specified, including 0' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version 'latest' -ExportRetentionInDays 0 -IngestionRetentionInMonths 36 -DataExplorerRawRetentionInDays 30 -DataExplorerFinalRetentionInMonths 60 } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    $TemplateParameterObject.ContainsKey('exportRetentionInDays') -and $TemplateParameterObject.exportRetentionInDays -eq 0 `
                        -and $TemplateParameterObject.ingestionRetentionInMonths -eq 36 `
                        -and $TemplateParameterObject.dataExplorerRawRetentionInDays -eq 30 `
                        -and $TemplateParameterObject.dataExplorerFinalRetentionInMonths -eq 60
                } -Times 1
            }
        }

        Context 'Storage shared key access' {
            BeforeAll {
                Mock -CommandName 'Get-AzResourceGroup' -MockWith { return @{ ResourceGroupName = $rgName } }
                Mock -CommandName 'New-AzResourceGroup'
                Mock -CommandName 'Save-FinOpsHubTemplate'
                Mock -CommandName 'Initialize-FinOpsHubDeployment'
                $templateFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'FinOps/finops-hub-v1.0.0/main.bicep'
                Mock -CommandName 'Get-ChildItem' -MockWith { return @{ FullName = $templateFile } }
                Mock -CommandName 'New-AzResourceGroupDeployment'
            }

            It 'Should omit disableStorageSharedKeyAccess by default' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -Version 'latest' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    -not $TemplateParameterObject.ContainsKey('disableStorageSharedKeyAccess')
                } -Times 1
            }

            It 'Should pass disableStorageSharedKeyAccess when -DisableStorageSharedKeyAccess is specified' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -DisableStorageSharedKeyAccess -Version 'latest' } | Should -Not -Throw
                Should -Invoke -CommandName 'New-AzResourceGroupDeployment' -ParameterFilter {
                    $TemplateParameterObject.disableStorageSharedKeyAccess -eq $true
                } -Times 1
            }

            It 'Should throw when -DisableStorageSharedKeyAccess targets a version older than 16.0' {
                { Deploy-FinOpsHub -Name $hubName -ResourceGroup $rgName -Location $location -DisableStorageSharedKeyAccess -Version '15.0' } | Should -Throw '*requires hub template version 16.0*'
            }
        }
    }
}