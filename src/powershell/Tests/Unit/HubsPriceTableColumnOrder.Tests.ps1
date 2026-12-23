# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for #2499: an update policy requires the transform function and the target table to
    have the same columns in the same order. `.create-merge table` adds a new column to the end of an existing
    table, so a column that is added in the middle of the list breaks the update policy when a hub is upgraded.
    The final price tables must set their column order with `.alter table`.
#>

Describe 'Final price table column order (#2499)' {
    BeforeAll {
        $script:scriptsPath = Join-Path (Resolve-Path "$PSScriptRoot/../../../..").Path 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/scripts'

        # Returns the column names of the column list that follows the given command
        function script:Get-TableColumns([string]$Text, [string]$Command)
        {
            $start = $Text.IndexOf("$Command (")
            if ($start -lt 0) { return @() }
            $end = $Text.IndexOf("`n)", $start)
            return @([regex]::Matches($Text.Substring($start, $end - $start), '(?m)^\s+(\w+):\s*\w+') | ForEach-Object { $_.Groups[1].Value })
        }

        # Returns the column names of the last project operator of the given function
        function script:Get-FunctionColumns([string]$Text, [string]$Function)
        {
            $start = $Text.IndexOf("`n$Function()")
            $end = $Text.IndexOf("`n}", $start)
            $body = $Text.Substring($start, $end - $start)
            $project = $body.Substring($body.LastIndexOf('| project') + '| project'.Length)

            # Split on the commas that are not inside parentheses, strings, or comments
            $columns = [System.Collections.Generic.List[string]]::new()
            $current = [System.Text.StringBuilder]::new()
            $depth = 0
            $quote = $null
            for ($i = 0; $i -lt $project.Length; $i++)
            {
                $char = $project[$i]
                if ($quote)
                {
                    if ($char -eq $quote) { $quote = $null }
                }
                elseif ($char -eq "'" -or $char -eq '"') { $quote = $char }
                elseif ($char -eq '/' -and $i + 1 -lt $project.Length -and $project[$i + 1] -eq '/')
                {
                    while ($i -lt $project.Length -and $project[$i] -ne "`n") { $i++ }
                    continue
                }
                elseif ($char -eq '(') { $depth++ }
                elseif ($char -eq ')') { $depth-- }
                elseif ($char -eq ',' -and $depth -eq 0)
                {
                    $columns.Add($current.ToString())
                    $null = $current.Clear()
                    continue
                }
                $null = $current.Append($char)
            }
            $columns.Add($current.ToString())
            return @($columns | ForEach-Object { ($_.Trim() -split '\s*=', 2)[0].Trim() } | Where-Object { $_ })
        }
    }

    Context '<Table>' -ForEach @(
        @{ File = 'IngestionSetup_v1_0.kql'; Table = 'Prices_final_v1_0'; Function = 'Prices_transform_v1_0' }
        @{ File = 'IngestionSetup_v1_2.kql'; Table = 'Prices_final_v1_2'; Function = 'Prices_transform_v1_2' }
    ) {
        BeforeAll {
            $script:text = (Get-Content (Join-Path $script:scriptsPath $File) -Raw) -replace "`r`n", "`n"
            $script:tableColumns = Get-TableColumns -Text $script:text -Command ".alter table $Table"
            $script:functionColumns = Get-FunctionColumns -Text $script:text -Function $Function
        }

        It 'Sets the column order with .alter table' {
            $script:tableColumns.Count | Should -BeGreaterThan 50
        }

        It 'Does not define the columns with .create-merge table' {
            # .create-merge only creates the table. A column list here would add new columns to the end of an existing table.
            $createMerge = [regex]::Match($script:text, "(?m)^\.create-merge table $Table \((.*)$").Groups[1].Value
            $createMerge.Trim() | Should -Be 'BillingAccountId: string )'
        }

        It 'Sets the column order before the update policy' {
            $script:text.IndexOf(".alter table $Table (") | Should -BeLessThan $script:text.IndexOf(".alter table $Table policy update")
        }

        It 'Has the same columns in the same order as the transform function' {
            ($script:tableColumns -join ', ') | Should -Be ($script:functionColumns -join ', ')
        }
    }
}
