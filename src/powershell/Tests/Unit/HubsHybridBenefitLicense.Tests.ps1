# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for the Azure Hybrid Benefit license columns (#2292):

    1. SQL Server uses a minimum of 4 core licenses; Windows Server uses a minimum of 8.
    2. Rows without a license type have no license quantity, unit, or status.
    3. Every producer writes 'Not enabled'. Consumers also accept 'Not Enabled', because rows ingested
       before the fix keep that spelling.

    The rules are implemented once per producer, so these tests compare the copies with each other. A change
    to one copy has to be made in all of them.
#>

Describe 'HubsHybridBenefitLicense' {

    BeforeDiscovery {
        $scripts = 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/scripts'
        $kqlCopies = @(
            @{ Name = 'IngestionSetup_v1_2.kql'; Path = "$scripts/IngestionSetup_v1_2.kql" }
            @{ Name = 'HubSetup_v1_2.kql'; Path = "$scripts/HubSetup_v1_2.kql" }
            @{ Name = 'costs-enriched-base.kql'; Path = 'src/queries/catalog/costs-enriched-base.kql' }
            @{ Name = 'finops-hub-database-guide.md'; Path = 'src/queries/finops-hub-database-guide.md' }
        )
        $reports = @(@{ Name = 'kql' }, @{ Name = 'storage' })
    }

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path

        function Get-RepoFile([string] $path)
        {
            return Get-Content -Path (Join-Path $repoRoot $path) -Raw
        }

        # Returns the case() block that sets a column, without comments and whitespace differences. Each copy reads the
        # Azure Hybrid Benefit flag and image type its own way, so those expressions are replaced with common names.
        function Get-LicenseRule([string] $path, [string] $column)
        {
            $found = [regex]::Matches((Get-RepoFile $path), "(?ms)^[ \t]*\| extend $column = case\((.*?)^[ \t]*\)[ \t]*\r?$")
            $found.Count | Should -Be 1 -Because "$path must set $column exactly once"
            $rule = $found[0].Groups[1].Value -replace '(?m)^\s*//.*$', ''
            $rule = $rule.Replace('coalesce(SkuPriceDetails.x_ImageType, x_SkuDetails.ImageType)', '<image>').Replace('x_SkuDetails.ImageType', '<image>')
            $rule = $rule -replace "<image> (==|has) 'Windows Server BYOL'", '<byol>'
            $rule = $rule.Replace('isnotempty(tostring(x_SkuDetails.AHB))', '<ahb-set>') -replace '(?i)isnotempty\(tmp_SqlAhb\)', '<ahb-set>'
            $rule = $rule.Replace('tmp_IsSQLAHB', '<ahb-true>') -replace "(?i)tmp_SqlAhb == 'true'", '<ahb-true>'
            $rule = $rule.Replace("x_SkuDetails.AHB =~ 'false'", '<ahb-false>') -replace "(?i)tmp_SqlAhb == 'false'", '<ahb-false>'
            $rule = $rule.Replace("(x_SkuMeterSubcategory has 'Windows') or", "x_SkuMeterSubcategory has 'Windows' or")
            return ($rule -replace '\s+', ' ').Trim()
        }
    }

    Context 'KQL rules in <Name>' -ForEach $kqlCopies {

        It 'Should use a minimum of 4 cores for SQL Server and 8 for Windows Server' {
            Get-LicenseRule $Path 'x_SkuLicenseQuantity' | Should -BeExactly "isempty(x_SkuCoreCount) or isempty(x_SkuLicenseType), int(null), x_SkuLicenseType == 'SQL Server', max_of(x_SkuCoreCount, int(4)), max_of(x_SkuCoreCount, int(8))"
        }

        It 'Should only set a license type for eligible usage' {
            Get-LicenseRule $Path 'x_SkuLicenseType' | Should -BeExactly "ChargeCategory != 'Usage', '', x_SkuMeterCategory in ('Virtual Machines', 'Virtual Machine Licenses') and (x_SkuMeterSubcategory has 'Windows' or <byol>), 'Windows Server', <ahb-set> or x_SkuMeterSubcategory == 'SQL Server Azure Hybrid Benefit', 'SQL Server', ''"
        }

        It 'Should only set a status for rows with a license type' {
            Get-LicenseRule $Path 'x_SkuLicenseStatus' | Should -BeExactly "isempty(x_SkuLicenseType), '', <byol> or <ahb-true> or x_SkuMeterSubcategory has 'Azure Hybrid Benefit', 'Enabled', x_SkuMeterSubcategory has 'Windows' or <ahb-false>, 'Not enabled', ''"
        }

        It 'Should set the type before the columns that depend on it' {
            $content = Get-RepoFile $Path
            $type = $content.IndexOf('| extend x_SkuLicenseType =')
            $type | Should -BeGreaterThan -1
            $type | Should -BeLessThan $content.IndexOf('| extend x_SkuLicenseStatus =')
            $type | Should -BeLessThan $content.IndexOf('| extend x_SkuLicenseQuantity =')
        }

        It 'Should only set a unit for rows with a license quantity' {
            (Get-RepoFile $Path).Contains("| extend x_SkuLicenseUnit = iff(isnotempty(x_SkuLicenseQuantity), 'Cores', '')") | Should -BeTrue
        }
    }

    Context 'Data Explorer dashboard' {

        BeforeAll {
            $dashboard = Get-RepoFile 'src/templates/finops-hub/dashboard.json' | ConvertFrom-Json
            $queryText = @($dashboard.queries | ForEach-Object { [string]$_.text }) -join "`n"
        }

        It 'Should accept both spellings in every license status filter' {
            [regex]::Matches($queryText, "x_SkuLicenseStatus =~ 'Not enabled'").Count | Should -Be 3
            [regex]::Matches($queryText, "x_SkuLicenseStatus =~ 'Enabled'").Count | Should -Be 6
            $queryText | Should -Not -Match 'x_SkuLicenseStatus\s*(==|!=|in\s*\()'
        }

        It 'Should not use the old spelling' {
            $queryText | Should -Not -MatchExactly 'Not Enabled'
        }
    }

    Context 'Power BI' {

        BeforeAll {
            $storageCosts = Get-RepoFile 'src/power-bi/storage/Shared.Dataset/definition/tables/Costs.tmdl'
            $kqlCosts = Get-RepoFile 'src/power-bi/kql/Shared.Dataset/definition/tables/Costs.tmdl'
        }

        It 'Should use the same minimums in the storage dataset' {
            $storageCosts | Should -MatchExactly 'each if \[x_SkuCoreCount\] = null or \[x_SkuLicenseType\] = "" then null\s+else if \[x_SkuLicenseType\] = "SQL Server" then List\.Max\(\{\[x_SkuCoreCount\], 4\}\)\s+else List\.Max\(\{\[x_SkuCoreCount\], 8\}\)'
        }

        It 'Should only write the shared status values in the storage dataset' {
            $status = [regex]::Match($storageCosts, '(?s)"x_SkuLicenseStatus",\s+each (.*?)\r?\n\s*\),').Groups[1].Value
            $status | Should -MatchExactly '^if \[x_SkuLicenseType\] = "" then ""'
            $values = @([regex]::Matches($status, '(?:then|else) "([^"]*)"') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
            $values -join '|' | Should -BeExactly '|Enabled|Not enabled'
        }

        It 'Should keep the license type in the storage dataset, which the report filters on' {
            $storageCosts | Should -MatchExactly '(?m)^\tcolumn x_SkuLicenseType\r?$'
            $storageCosts | Should -MatchExactly '"x_SkuLicenseType",\s+each if \[ChargeCategory\]'
            $removed = [regex]::Match($storageCosts, '\{ ("tmp_AddlReservationOrderId"[^}]*)\}').Groups[1].Value
            $removed | Should -Not -BeNullOrEmpty
            $removed | Should -Not -Match 'x_SkuLicenseType'
        }

        It 'Should normalize the old spelling in the KQL dataset, which uses case-sensitive filters' {
            $kqlCosts.Contains("| extend x_SkuLicenseStatus = iff(x_SkuLicenseStatus =~ 'Not enabled', 'Not enabled', x_SkuLicenseStatus)") | Should -BeTrue
        }

        It 'Should only filter on status values that exist in the <Name> report' -ForEach $reports {
            $report = Get-RepoFile "src/power-bi/$Name/RateOptimization.Report/report.json"
            $report | Should -MatchExactly "'Not enabled'"
            $report | Should -Not -MatchExactly "'Not Enabled'|'Not supported'"
        }

        It 'Should only apply the 8-core minimum to Windows Server in the <Name> report' -ForEach $reports {
            $report = Get-RepoFile "src/power-bi/$Name/RateOptimization.Report/report.json" | ConvertFrom-Json
            $page = $report.sections | Where-Object { $_.displayName -eq 'Hybrid Benefit' }
            $charts = @($page.visualContainers | Where-Object { $_.filters -match '"Value":"8L"' })
            $charts.Count | Should -Be 2
            foreach ($chart in $charts)
            {
                $type = @($chart.filters | ConvertFrom-Json | Where-Object { $_.expression.Column.Property -eq 'x_SkuLicenseType' })
                $type.Count | Should -Be 1
                $type[0].filter.Where[0].Condition.Comparison.ComparisonKind | Should -Be 0
                $type[0].filter.Where[0].Condition.Comparison.Right.Literal.Value | Should -BeExactly "'Windows Server'"
            }
        }
    }
}
