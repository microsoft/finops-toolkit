# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for Data Explorer dashboard savings formulas (#2093):

    1. Savings are one total cost minus another (List - Contracted, Contracted - Effective, List - Effective), so losses,
       like unused commitments, reduce the total. The per-row x_*Savings columns are 0 when a row has a loss, so adding
       them up hides losses and overstates savings.
    2. List and Contracted cost come from the data, never from Effective cost plus savings.
    3. Savings leave out commitment purchases, including from the Effective cost that is subtracted. The two commitment
       discount usage tables only read usage rows of commitment discounts, so they have no purchases to leave out.
    4. Every Effective Savings Rate is blank when List cost is 0.
#>

Describe 'HubsDashboardSavings' {

    BeforeDiscovery {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $dashboard = Get-Content (Join-Path $repoRoot 'src/templates/finops-hub/dashboard.json') -Raw | ConvertFrom-Json
        $queries = @($dashboard.queries | ForEach-Object { @{ Id = $_.id.Substring(0, 8); Text = [string]$_.text } })
        # Not shown as savings: 3886b5cd and 90502e9a only show Effective cost; 56fd8707 compares costs to find bad data.
        $savingsQueries = @($queries | Where-Object { $_.Id -notin '3886b5cd', '90502e9a', '56fd8707' -and $_.Text -match '(?i)(List|Contracted)Cost[^\r\n]*-\s*(sum(if)?\(\s*)?\w*EffectiveCost|ListCost\s*-\s*ContractedCost' })
    }

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $dashboard = Get-Content (Join-Path $repoRoot 'src/templates/finops-hub/dashboard.json') -Raw | ConvertFrom-Json
        $queries = @($dashboard.queries | ForEach-Object { @{ Id = $_.id.Substring(0, 8); Text = [string]$_.text } })
    }

    It 'Finds all savings queries to check' {
        @($queries | Where-Object { $_.Id -notin '3886b5cd', '90502e9a', '56fd8707' -and $_.Text -match '(?i)(List|Contracted)Cost[^\r\n]*-\s*(sum(if)?\(\s*)?\w*EffectiveCost|ListCost\s*-\s*ContractedCost' }).Count | Should -BeGreaterOrEqual 18
    }

    It 'Finds the savings queries' {
        @($queries | Where-Object { $_.Text -match '(?i)(List|Contracted)Cost\s*-\s*\w*(Effective|Contracted)Cost' }).Count | Should -BeGreaterOrEqual 18
    }

    Context 'Query <Id>' -ForEach $queries {
        It 'Does not add up the per-row savings columns, which leave out losses' {
            $Text | Should -Not -Match '(?i)x_(Negotiated|Commitment|Total)\w*Savings'
        }

        It 'Reads List and Contracted cost from the data instead of calculating them' {
            $Text | Should -Not -Match '(?i)(List|Contracted)Cost\s*=\s*(round\()?\s*(Effective|Contracted)Cost\s*\+'
        }
    }

    Context 'Savings query <Id>' -ForEach $savingsQueries {
        It 'Leaves out commitment purchases' {
            $code = $Text -replace '(?m)^\s*//.*$', ''
            if ($Id -in 'd7f31381', '13cad52d')
            {
                # Both filters must be together, so a 'Usage' filter elsewhere in a query does not count
                $code | Should -Match "(?i)\|\s*where\s+ChargeCategory\s*==\s*'Usage'\s*\|\s*where\s+isnotempty\(CommitmentDiscountId\)"
            }
            else
            {
                $code | Should -Match "(?i)x_AmortizationClass\s*!=\s*'Principal'"
            }
        }

        It 'Subtracts Effective cost from the same rows as List and Contracted cost' {
            if ($Text -match '(?i)sumif\(\s*(List|Contracted)Cost\s*,') {
                ($Text -replace '(?m)^\s*//.*$', '') | Should -Not -Match '(?i)(List|Contracted)Cost\s*-\s*EffectiveCost'
            }
        }

        It 'Shows a blank savings rate when List cost is 0' {
            if ($Text -match '(?i)\b(EffectiveSavingsRate|ESR)\s*=') {
                $divisions = @($Text -split '\r?\n' | Where-Object { $_ -notmatch '^\s*//' -and $_ -match '(?i)/\s*ListCost\b' })
                $divisions.Count | Should -BeGreaterThan 0
                # Each division by List cost must be the "else" value of a check for 0 on the same line
                $divisions | ForEach-Object {
                    $_ | Should -Match "(?i)iff\(\s*ListCost\s*==\s*0\s*,\s*(real\(null\)|'')\s*,[^\r\n]*/\s*ListCost\b"
                }
            }
        }
    }
}
