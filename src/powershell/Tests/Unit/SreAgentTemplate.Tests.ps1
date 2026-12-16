# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Static checks for the Azure SRE Agent template (src/templates/sre-agent).

    1. No carriage returns in generated template strings or the checked-in preview template.
    2. Extras JSON sanity for the Hub and Native profiles.
    3. Shell syntax (bash -n) and shellcheck, when available.

    KQL rules for embedded queries live in SreAgentKql.Tests.ps1.
    apply-extras.sh behavior lives in SreAgentApplyExtras.Tests.ps1.
#>

Describe 'SreAgentTemplate' {

    BeforeDiscovery {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $profiles = @('hub', 'native') | ForEach-Object { @{ Profile = $_; Path = Join-Path $repoRoot "src/templates/sre-agent/extras-$_.json" } }
        $scripts = @('apply-extras.sh', 'apply-recipe.sh') | ForEach-Object { @{ Script = $_; Path = Join-Path $repoRoot "src/templates/sre-agent/bicep/$_" } }
        $hasBash = [bool](Get-Command bash -ErrorAction SilentlyContinue)
        $hasShellcheck = [bool](Get-Command shellcheck -ErrorAction SilentlyContinue)
        $hasBicep = [bool](Get-Command bicep -ErrorAction SilentlyContinue)
    }

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path

        # Returns JSON paths of every string value that contains a carriage return.
        function Find-CarriageReturn($Node, [string]$Path = '$') {
            if ($Node -is [string]) {
                if ($Node.Contains([string][char]13)) { $Path }
            } elseif ($Node -is [System.Collections.IList]) {
                for ($i = 0; $i -lt $Node.Count; $i++) { Find-CarriageReturn $Node[$i] "$Path[$i]" }
            } elseif ($Node -is [pscustomobject]) {
                foreach ($p in $Node.psobject.Properties) { Find-CarriageReturn $p.Value "$Path.$($p.Name)" }
            }
        }

        # Same content-sensitive tool names in both profiles.
        $writeTools = @(
            'deploy-budget'
            'deploy-bulk-budgets'
            'deploy-anomaly-alert'
            'deploy-bulk-anomaly-alerts'
            'suppress-advisor-recommendations'
            'azure-resource-manager-mcp_create_budget'
        )
    }

    Context 'Carriage returns' {

        It 'Should not have carriage returns in the checked-in preview template' {
            $path = Join-Path $repoRoot 'docs/deploy/sre-agent-preview.json'
            $json = Get-Content -Raw $path | ConvertFrom-Json -Depth 100
            @(Find-CarriageReturn $json) -join '; ' | Should -BeNullOrEmpty -Because 'CRLF in embedded scripts breaks bash on the deployment script container'
        }

        It 'Should not have carriage returns in the generated template' -Skip:(-not $hasBicep) {
            $path = Join-Path $repoRoot 'release/sre-agent/azuredeploy.json'
            Remove-Item (Split-Path $path) -Recurse -Force -ErrorAction SilentlyContinue
            $null = & pwsh -NoProfile -File (Join-Path $repoRoot "src/scripts/Build-Toolkit.ps1") sre-agent 2>&1
            $LASTEXITCODE | Should -Be 0
            Test-Path $path | Should -BeTrue
            $json = Get-Content -Raw $path | ConvertFrom-Json -Depth 100
            @(Find-CarriageReturn $json) -join '; ' | Should -BeNullOrEmpty -Because 'CRLF in embedded scripts breaks bash on the deployment script container'
        }

        It 'Should keep shell scripts in LF: <Script>' -ForEach $scripts {
            [System.IO.File]::ReadAllText($Path).Contains([string][char]13) | Should -BeFalse
        }
    }

    Context 'Extras JSON' {

        It 'Should be valid JSON: <Profile>' -ForEach $profiles {
            { Get-Content -Raw $Path | ConvertFrom-Json -Depth 100 } | Should -Not -Throw
        }

        It 'Should define 13 PythonFunctionTool entries with functionCode: <Profile>' -ForEach $profiles {
            $json = Get-Content -Raw $Path | ConvertFrom-Json -Depth 100
            $py = @($json.tools | Where-Object { $_.spec.type -eq 'PythonFunctionTool' })
            $py.Count | Should -Be 13
            $missing = @($py | Where-Object { [string]::IsNullOrWhiteSpace($_.spec.functionCode) } | ForEach-Object { $_.metadata.name })
            $missing -join ', ' | Should -BeNullOrEmpty
        }

        It 'Should have only KustoTool and PythonFunctionTool tools: <Profile>' -ForEach $profiles {
            $json = Get-Content -Raw $Path | ConvertFrom-Json -Depth 100
            @($json.tools | Where-Object { $_.spec.type -notin 'KustoTool', 'PythonFunctionTool' } | ForEach-Object { $_.metadata.name }) -join ', ' | Should -BeNullOrEmpty
        }

        It 'Should have KustoTool entries only in the Hub profile: <Profile>' -ForEach $profiles {
            $json = Get-Content -Raw $Path | ConvertFrom-Json -Depth 100
            $kusto = @($json.tools | Where-Object { $_.spec.type -eq 'KustoTool' }).Count
            if ($Profile -eq 'hub') { $kusto | Should -BeGreaterThan 0 } else { $kusto | Should -Be 0 }
        }

        It 'Should ship scheduled tasks disabled (HubsHealthCheck excepted): <Profile>' -ForEach $profiles {
            $json = Get-Content -Raw $Path | ConvertFrom-Json -Depth 100
            $tasks = @($json.scheduledTasks)
            $tasks.Count | Should -BeGreaterThan 0
            $enabled = @($tasks | Where-Object { $_.spec.enabled -ne $false -or $_.spec.status -eq 'Active' } | ForEach-Object { $_.metadata.name })
            $expected = if ($Profile -eq 'hub') { @('HubsHealthCheck') } else { @() }
            $enabled -join ', ' | Should -Be ($expected -join ', ')
        }

        It 'Should require approval for write tools: <Profile>' -ForEach $profiles {
            $json = Get-Content -Raw $Path | ConvertFrom-Json -Depth 100
            foreach ($tool in $writeTools) {
                $json.toolPermissions.ask | Should -Contain $tool
                $json.toolPermissions.allow | Should -Not -Contain $tool
            }
        }
    }

    Context 'Shell scripts' {

        It 'Should pass bash -n: <Script>' -ForEach $scripts -Skip:(-not $hasBash) {
            $out = & bash -n $Path 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ($out -join "`n")
        }

        # SC2034 (unused variable) is dead code in apply-extras.sh, tracked separately.
        # SC2154 (unassigned variable) is env set by the deployment script resource.
        It 'Should pass shellcheck (warning and above): <Script>' -ForEach $scripts -Skip:(-not $hasShellcheck) {
            $out = & shellcheck -S warning --exclude=SC2034,SC2154 $Path 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ($out -join "`n")
        }
    }
}
