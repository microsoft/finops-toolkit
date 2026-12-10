# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Regression coverage for the hub numberstring() KQL function: negative numbers must
    abbreviate like positive ones (for example -83.4M) instead of falling through to a raw number.
#>

Describe 'HubsNumberString' {
    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $content = Get-Content -Path (Join-Path $repoRoot 'src/templates/finops-hub/modules/Microsoft.FinOpsHubs/Analytics/scripts/Common.kql') -Raw
        $start = $content.IndexOf('numberstring(num: double')
        $body = $content.Substring($start, $content.IndexOf("`n}", $start) - $start)
    }

    It 'Should format the absolute value so negative numbers abbreviate' {
        $body | Should -Match 'abs\(num\) >= 1000000,'
        $body | Should -Match "iff\(num < 0, '-', ''\)"
    }

    It 'Should group only the integer part so fractional values keep their decimals' {
        $body | Should -Match ([regex]::Escape('^([0-9]+)([0-9]{3})(\.[0-9]+)?$'))
        $body | Should -Not -Match ([regex]::Escape('@''([0-9]{3})$'''))
    }

    It 'Should not compare the signed value against abbreviation thresholds' {
        $body | Should -Not -Match 'num >= 1000000,'
    }
}
