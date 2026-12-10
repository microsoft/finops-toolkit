# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for #2480: config_InitializeHub reported success when an open data load failed,
    which left the open data tables empty with nothing to load them later.
    - Saving the hub settings and the open data loads retry, because another ingestion can take the capacity after the capacity check.
    - A failed Data Explorer command fails the pipeline run instead of only ending the loop.

    Pipelines can't run locally, so these tests assert on the pipeline definition in app.bicep.
#>

Describe 'HubsInitializeHubFailure' {

    BeforeDiscovery {
        # Collect the loads from the pipeline, so a new load is covered without a change to this file
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $appBicep = Get-Content -Path (Join-Path $repoRoot 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/app.bicep') -Raw
        $pipeline = [regex]::Match($appBicep, '(?s)resource pipeline_InitializeHub .*?(?=resource pipeline_ToDataExplorer )').Value
        $openDataLoads = @([regex]::Matches($pipeline, "name: 'Update (\w+) in ADX'") | ForEach-Object {
                @{ Table = $_.Groups[1].Value }
            })

        # The collected list must have at least these loads
        $knownOpenDataLoads = @('PricingUnits', 'Regions', 'ResourceTypes', 'Services', 'InstanceSizeFlexibility', 'CommitmentDiscountEligibility') | ForEach-Object {
            @{ Table = $_ }
        }
    }

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $appBicep = Get-Content -Path (Join-Path $repoRoot 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/app.bicep') -Raw
        $pipeline = [regex]::Match($appBicep, '(?s)resource pipeline_InitializeHub .*?(?=resource pipeline_ToDataExplorer )').Value
        $openDataLoadNames = @([regex]::Matches($pipeline, "name: 'Update (\w+) in ADX'") | ForEach-Object { $_.Groups[1].Value })
    }

    It 'Should find the InitializeHub pipeline' {
        $pipeline | Should -Not -BeNullOrEmpty
    }

    Context 'Hub settings' {

        It 'Should retry saving the hub settings' {
            $match = [regex]::Match($pipeline, "(?s)name: 'Save Hub Settings in ADX'.*?retry: (\d+).*?retryIntervalInSeconds: (\d+)")
            $match.Success | Should -BeTrue
            $match.Value | Should -Not -Match "(?s)name: 'Update " -Because 'the retry policy must belong to this activity'
            [int]$match.Groups[1].Value | Should -BeGreaterOrEqual 2 -Because 'the append is an ingestion command, and a throttled one (429) must not skip the open data loads'
            [int]$match.Groups[2].Value | Should -BeGreaterOrEqual 60 -Because 'the retries must outlast an ingestion that holds the capacity'
        }
    }

    Context 'Open data loads' {

        It 'Should find the <Table> load' -ForEach $knownOpenDataLoads {
            $openDataLoadNames | Should -Contain $Table -Because 'the retry tests only cover the loads that are found in the pipeline'
        }

        It 'Should retry the <Table> load' -ForEach $openDataLoads {
            $match = [regex]::Match($pipeline, "(?s)name: 'Update $Table in ADX'.*?retry: (\d+).*?retryIntervalInSeconds: (\d+)")
            $match.Success | Should -BeTrue
            $match.Value | Should -Not -Match "(?s)name: 'Update .*name: 'Update " -Because 'the retry policy must belong to this activity'
            [int]$match.Groups[1].Value | Should -BeGreaterOrEqual 2 -Because 'a throttled load (429) must not end initialization'
            [int]$match.Groups[2].Value | Should -BeGreaterOrEqual 60 -Because 'the retries must outlast an ingestion that holds the capacity'
        }
    }

    Context 'Failed commands' {

        It 'Should record that a command failed when the loop is aborted' {
            $pipeline | Should -Match "(?s)name: 'Set Initialization Failed'\s+type: 'SetVariable'\s+dependsOn: \[\s*\{\s*activity: 'Abort On Error'\s+dependencyConditions: \[\s*'Succeeded'.*?variableName: 'initializationFailed'\s+value: true"
            $pipeline | Should -Match "(?s)initializationFailed: \{\s+type: 'Boolean'\s+defaultValue: false"
        }

        It 'Should fail the pipeline run after the loop' {
            $pipeline | Should -Match "(?s)name: 'If Initialization Failed'\s+type: 'IfCondition'\s+dependsOn: \[\s*\{\s*activity: 'Until Capacity Is Available'\s+dependencyConditions: \[\s*'Succeeded'" -Because 'Abort On Error ends the loop as succeeded'
            $pipeline | Should -Match "(?s)name: 'If Initialization Failed'.*?value: '@variables\(\\'initializationFailed\\'\)'.*?ifTrueActivities: \[\s*\{[^\n]*\s+name: 'Initialization Failed Error'\s+type: 'Fail'"
            $pipeline | Should -Match "errorCode: 'HubInitializationFailed'"
        }

        It 'Should keep the timeout error for a loop that never got capacity' {
            $pipeline | Should -Match "(?s)name: 'Timeout Error'\s+type: 'Fail'\s+dependsOn: \[\s*\{\s*activity: 'Until Capacity Is Available'\s+dependencyConditions: \[\s*'Failed'"
        }

        It 'Should document the error code' {
            Get-Content -Path (Join-Path $repoRoot 'docs-mslearn/toolkit/help/errors.md') -Raw | Should -Match '(?m)^## HubInitializationFailed\r?$'
        }
    }
}
