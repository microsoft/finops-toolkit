# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Coverage for the Amazon S3 app (issue #1545). These rules fail silently when broken: pipelines
    report success, but data is missing from Data Explorer.
#>

Describe 'HubsAmazonS3' {
    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $modules = Join-Path $repoRoot 'src/templates/finops-hub/modules'
        $app = Get-Content (Join-Path $modules 'Microsoft.FinOpsHubs/AmazonS3/app.bicep') -Raw
        $hub = Get-Content (Join-Path $modules 'hub.bicep') -Raw

        # Returns the text of an activity, from its name to the next activity comment
        function Get-Activity([string]$Name)
        {
            [regex]::Match($app, "(?s)name: '$Name'.*?(?=\r?\n\s*\{ // |\r?\n\s*parameters: \{\r?\n\s*\w+: \{\r?\n\s*type: '(String|Int)'|\z)").Value
        }
    }

    It 'Uses the lowercase partition folder that AWS writes' {
        $app | Should -MatchExactly "var partitionFolder = 'billing_period='"
        $app | Should -Not -MatchExactly 'BILLING_PERIOD='
    }

    It 'Copies files as is to keep parquet MAP columns' {
        $app | Should -Not -Match "type: 'Parquet"
    }

    It 'Deletes old files only after new files are copied' {
        (Get-Activity 'If Files Copied') | Should -Match "activity: 'Copy Files'"
        $app.IndexOf("name: 'Delete Old Ingested Files'") | Should -BeGreaterThan $app.IndexOf("name: 'If Files Copied'")
    }

    It 'Only deletes parquet files from before the current run' {
        $delete = Get-Activity 'Delete Old Ingested Files'
        $delete | Should -Match "wildcardFileName: '\*\.parquet'"
        $delete | Should -Match "(?s)modifiedDatetimeEnd: \{\s*value: '@pipeline\(\)\.TriggerTime'"
    }

    It 'Writes the manifest after old files are deleted' {
        $manifest = Get-Activity 'Copy Manifest'
        $manifest | Should -Match "(?s)activity: 'Delete Old Ingested Files'\s*dependencyConditions: \['Succeeded'\]"
        $manifest | Should -Match "fileName: 'manifest\.json'"
    }

    It 'Is only deployed when a secret access key is specified' {
        $hub | Should -Match "module amazonS3 'Microsoft\.FinOpsHubs/AmazonS3/app\.bicep' = if \(!empty\(awsS3SecretAccessKey\)\)"
    }

    It 'Deploys before triggers are started' {
        [regex]::Match($hub, '(?s)module startTriggers.*?dependsOn: \[(.*?)\]').Groups[1].Value | Should -Match '\bamazonS3\b'
    }

    It 'Marks the secret access key as secure' {
        foreach ($file in @((Join-Path $repoRoot 'src/templates/finops-hub/main.bicep'), (Join-Path $modules 'hub.bicep')))
        {
            Get-Content $file -Raw | Should -Match '@secure\(\)\r?\nparam awsS3SecretAccessKey string'
        }
        $app | Should -Match '@secure\(\)\r?\nparam secretAccessKey string'
    }
}
