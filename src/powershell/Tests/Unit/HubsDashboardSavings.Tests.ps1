# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for Data Explorer dashboard savings formulas (#2093):

    1. Savings are one total cost minus another (List - Contracted, Contracted - Effective, List - Effective), so losses,
       like unused commitments, reduce the total. The per-row x_*Savings columns are 0 when a row has a loss, so adding
       them up hides losses and overstates savings.
    2. List and Contracted cost come from the data, never from Effective cost plus savings.
    3. Every savings calculation leaves out commitment purchases, including from the Effective cost that is subtracted.
    4. Every Effective Savings Rate is blank when List cost is 0.
    5. Savings are not shown in pie charts, which cannot show losses.
#>

Describe 'HubsDashboardSavings' {

    BeforeDiscovery {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $dashboard = Get-Content (Join-Path $repoRoot 'src/templates/finops-hub/dashboard.json') -Raw | ConvertFrom-Json
        $queries = @($dashboard.queries | ForEach-Object { @{ Id = $_.id.Substring(0, 8); Text = [string]$_.text } })
        # Not shown as savings: 56fd8707 compares costs to find bad data.
        $savingsQueries = @($queries | Where-Object { $_.Id -notin '56fd8707' -and $_.Text -match '(?i)(List|Contracted)Cost[^\r\n]*-\s*(sum(if)?\(\s*)?\w*EffectiveCost|ListCost\s*-\s*ContractedCost' })
    }

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $dashboard = Get-Content (Join-Path $repoRoot 'src/templates/finops-hub/dashboard.json') -Raw | ConvertFrom-Json
        $queries = @($dashboard.queries | ForEach-Object { @{ Id = $_.id.Substring(0, 8); Text = [string]$_.text } })
    }

    It 'Finds all savings queries to check' {
        @($queries | Where-Object { $_.Id -notin '56fd8707' -and $_.Text -match '(?i)(List|Contracted)Cost[^\r\n]*-\s*(sum(if)?\(\s*)?\w*EffectiveCost|ListCost\s*-\s*ContractedCost' }).Count | Should -BeGreaterOrEqual 18
    }

    It 'Does not show savings in pie charts' {
        $piesWithSavings = @($dashboard.tiles | Where-Object { $_.visualType -eq 'pie' } | Where-Object {
                $queryId = $_.queryRef.queryId
                ($dashboard.queries | Where-Object { $_.id -eq $queryId }).text -match '(?i)\bSavings\b'
            })
        $piesWithSavings.title | Should -BeNullOrEmpty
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
            $code | Should -Match "(?i)x_AmortizationClass\s*!=\s*'Principal'"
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
