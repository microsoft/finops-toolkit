# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for Data Explorer dashboard savings formulas (#2093):

    1. Savings are netted from cost totals (List - Contracted, Contracted - Effective, List - Effective) so losses,
       like unused commitments, count. The row-level x_*Savings columns are floored at 0 and are not used.
    2. List and Contracted cost come from the data, never from Effective cost plus savings.
    3. Commitment purchases are excluded from savings, including the Effective cost used in the subtraction.
    4. Every Effective Savings Rate guards against a zero List cost (blank instead of NaN).
#>

Describe 'HubsDashboardSavings' {

    BeforeDiscovery {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $dashboard = Get-Content (Join-Path $repoRoot 'src/templates/finops-hub/dashboard.json') -Raw | ConvertFrom-Json
        $queries = @($dashboard.queries | ForEach-Object { @{ Id = $_.id.Substring(0, 8); Text = [string]$_.text } })
        # 3886b5cd and 90502e9a pivot Effective cost only; their savings are never displayed.
        $savingsQueries = @($queries | Where-Object { $_.Id -notin '3886b5cd', '90502e9a' -and $_.Text -match '(?i)(List|Contracted)Cost[^\r\n]*-\s*(sum(if)?\(\s*)?\w*EffectiveCost|ListCost\s*-\s*ContractedCost' })
    }

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $dashboard = Get-Content (Join-Path $repoRoot 'src/templates/finops-hub/dashboard.json') -Raw | ConvertFrom-Json
        $queries = @($dashboard.queries | ForEach-Object { @{ Id = $_.id.Substring(0, 8); Text = [string]$_.text } })
    }

    It 'Finds all savings queries to check' {
        @($queries | Where-Object { $_.Id -notin '3886b5cd', '90502e9a' -and $_.Text -match '(?i)(List|Contracted)Cost[^\r\n]*-\s*(sum(if)?\(\s*)?\w*EffectiveCost|ListCost\s*-\s*ContractedCost' }).Count | Should -BeGreaterOrEqual 19
    }

    It 'Finds the savings queries' {
        @($queries | Where-Object { $_.Text -match '(?i)(List|Contracted)Cost\s*-\s*\w*(Effective|Contracted)Cost' }).Count | Should -BeGreaterOrEqual 18
    }

    Context 'Query <Id>' -ForEach $queries {
        It 'Does not use the floored savings columns' {
            $Text | Should -Not -Match '(?i)x_(Negotiated|Commitment|Total)\w*Savings'
        }

        It 'Does not derive List or Contracted cost from other costs' {
            $Text | Should -Not -Match '(?i)(List|Contracted)Cost\s*=\s*(round\()?\s*(Effective|Contracted)Cost\s*\+'
        }
    }

    Context 'Savings query <Id>' -ForEach $savingsQueries {
        It 'Excludes commitment purchases or is limited to usage rows' {
            $Text | Should -Match "(?i)x_AmortizationClass\s*!=\s*'Principal'|ChargeCategory\s*==\s*'Usage'"
        }

        It 'Uses the same rows for Effective cost when List and Contracted cost are filtered' {
            if ($Text -match '(?i)sumif\(\s*(List|Contracted)Cost\s*,') {
                ($Text -replace '(?m)^\s*//.*$', '') | Should -Not -Match '(?i)(List|Contracted)Cost\s*-\s*EffectiveCost'
            }
        }

        It 'Guards the savings rate against zero list cost' {
            if ($Text -match '(?i)\b(EffectiveSavingsRate|ESR)\s*=') {
                $Text | Should -Match '(?i)ListCost\s*==\s*0'
            }
        }
    }
}
