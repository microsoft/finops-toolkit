# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for #2500: Cost Management writes a null dataRowCount for reservation details exports,
    whether the file has rows or not. An export without data rows must be skipped, and an export with data rows
    must be ingested (#2173).
    - When the manifest has no row count, msexports_ExecuteETL reads the first row of the exported file.
    - A failed Data Explorer ingestion must not remove the data that was ingested before.
    - The error activities must read the error of the failed activity, which always exists.

    Pipelines can't run locally, so these tests assert on the pipeline definitions in app.bicep.
#>

Describe 'HubsEmptyExport' {

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $exportsBicep = Get-Content -Path (Join-Path $repoRoot 'src/templates/finops-hub/modules/Microsoft.CostManagement/Exports/app.bicep') -Raw
        $exportsPipeline = [regex]::Match($exportsBicep, '(?s)resource pipeline_ExecuteExportsETL .*?(?=resource pipeline_ToIngestion )').Value
        $dataRowsCheck = [regex]::Match($exportsPipeline, "(?s)name: 'Check for Data Rows'.*?(?=\{ // Set Export Dataset Type)").Value

        $analyticsBicep = Get-Content -Path (Join-Path $repoRoot 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/app.bicep') -Raw
        $ingestionPipeline = [regex]::Match($analyticsBicep, '(?s)resource pipeline_ToDataExplorer .*?(?=resource pipeline_ExecuteIngestionETL )').Value
    }

    It 'Should find the pipelines' {
        $exportsPipeline | Should -Not -BeNullOrEmpty
        $dataRowsCheck | Should -Not -BeNullOrEmpty
        $ingestionPipeline | Should -Not -BeNullOrEmpty
    }

    Context 'Exports without a row count' {

        It 'Should keep treating a row count of 0 as no rows and a null row count as unknown' {
            $exportsPipeline | Should -Match "(?s)name: 'Set Has No Rows'.*?variableName: 'hasNoRows'\s+value: \{\s+value: '@or\(equals\(activity\(\\'Read Manifest\\'\)\.output\.firstRow\.blobCount, null\), equals\(activity\(\\'Read Manifest\\'\)\.output\.firstRow\.blobCount, 0\), and\(contains\(activity\(\\'Read Manifest\\'\)\.output\.firstRow, \\'dataRowCount\\'\), equals\(activity\(\\'Read Manifest\\'\)\.output\.firstRow\.dataRowCount, 0\)\)\)'"
        }

        It 'Should check the file only when the row count is missing and the export has one file' {
            $dataRowsCheck | Should -Match "(?s)type: 'Switch'\s+dependsOn: \[\s*\{\s*activity: 'Set Has No Rows'\s+dependencyConditions: \[\s*'Succeeded'"
            $on = [regex]::Match($dataRowsCheck, "(?s)on: \{\s+value: '([^\n]+)'\s+type: 'Expression'").Groups[1].Value
            $on | Should -Match ([regex]::Escape("not(variables(\'hasNoRows\'))")) -Because 'an export that the manifest reports as empty is skipped without reading the file'
            $on | Should -Match ([regex]::Escape("equals(activity(\'Read Manifest\').output.firstRow.blobCount, 1)")) -Because 'the first file says nothing about the other files of a partitioned export'
            $on | Should -Match ([regex]::Escape("not(contains(activity(\'Read Manifest\').output.firstRow, \'dataRowCount\'))"))
            $on | Should -Match ([regex]::Escape("equals(activity(\'Read Manifest\').output.firstRow.dataRowCount, null)"))
            $on | Should -Match ([regex]::Escape(", \'ignore\')")) -Because 'every other export keeps the result of the manifest check'
        }

        It 'Should read the first row of a <Label> file and skip the export when there is none' -ForEach @(
            @{ Extension = 'csv'; Label = 'CSV'; Dataset = 'dataset_msexports' }
            @{ Extension = 'gz'; Label = 'Gzip CSV'; Dataset = 'dataset_msexports_gzip' }
            @{ Extension = 'parquet'; Label = 'Parquet'; Dataset = 'dataset_msexports_parquet' }
        ) {
            $case = [regex]::Match($dataRowsCheck, "(?s)value: '$Extension'\s+activities: \[.*?name: 'Set Has No Rows for $Label'.*?type: 'Expression'").Value
            $case | Should -Not -BeNullOrEmpty
            $case | Should -Match "(?s)name: 'Read First Row in $Label'.*?type: 'Lookup'.*?referenceName: dataFactory::$Dataset\.name"
            $case | Should -Match ([regex]::Escape("variableName: 'hasNoRows'"))
            $case | Should -Match ([regex]::Escape("value: '@not(contains(activity(\'Read First Row in $Label\').output, \'firstRow\'))'"))
        }

        It 'Should detect the channel only after the file check' {
            $exportsPipeline | Should -Match "(?s)name: 'Detect Channel'.*?type: 'Switch'\s+dependsOn: \[\s*\{\s*activity: 'Check for Data Rows'\s+dependencyConditions: \[\s*'Succeeded'"
        }
    }

    Context 'Failed ingestion' {

        It 'Should run the post-ingestion cleanup only after a successful ingestion' {
            $dependency = [regex]::Match($ingestionPipeline, "(?s)name: 'Post-Ingest Cleanup'.*?dependsOn: \[\s*\{\s*activity: 'Ingest Data'\s+dependencyConditions: \[(.*?)\]").Groups[1].Value
            $dependency.Trim() | Should -Be "'Succeeded'" -Because 'the cleanup removes the data of earlier ingestions for the same month, which a failed ingestion did not replace'
        }

        It 'Should read the error of the failed activity in <Name>' -ForEach @(
            @{ Name = 'Ingestion Failed Error'; Activity = 'Ingest Data' }
            @{ Name = 'Pre-Ingest Drop Failed Error'; Activity = 'Pre-Ingest Cleanup' }
            @{ Name = 'Post-Ingest Drop Failed Error'; Activity = 'Post-Ingest Cleanup' }
        ) {
            $message = [regex]::Match($ingestionPipeline, "(?s)name: '$Name'\s+type: 'Fail'.*?message: \{\s+value: '([^\n]+)'\s+type: 'Expression'").Groups[1].Value
            $message | Should -Not -BeNullOrEmpty
            $message | Should -Match ([regex]::Escape("coalesce(activity(\'$Activity\').error?.message, \'Unknown\')"))
            $message | Should -Match ([regex]::Escape("coalesce(activity(\'$Activity\').error?.errorCode, \'None\')"))
            $message | Should -Not -Match 'output\.errors' -Because 'a failed command has no errors property in its output, so the expression fails and hides the real error'
        }
    }
}
