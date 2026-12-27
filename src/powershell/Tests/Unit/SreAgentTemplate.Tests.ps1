# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

Describe 'SRE Agent template' {
    BeforeDiscovery {
        $root = (Resolve-Path "$PSScriptRoot/../../../templates/sre-agent").Path
        $script:profiles = 'hub', 'native' | ForEach-Object { @{ Profile = $_; Path = "$root/extras-$_.json" } }
        $script:scripts = 'apply-extras.sh', 'apply-recipe.sh' | ForEach-Object { @{ Script = $_; Path = "$root/bicep/$_" } }
        $script:hasBicep = [bool](Get-Command bicep -ErrorAction SilentlyContinue)
        $script:hasShellcheck = [bool](Get-Command shellcheck -ErrorAction SilentlyContinue)
        $script:hasBash = [bool](Get-Command bash -ErrorAction SilentlyContinue)
    }

    BeforeAll {
        $script:repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $script:writeTools = @(
            'deploy-budget'
            'deploy-bulk-budgets'
            'deploy-anomaly-alert'
            'deploy-bulk-anomaly-alerts'
            'suppress-advisor-recommendations'
            'azure-resource-manager-mcp_create_budget'
        )

        function Find-CarriageReturn($Node, [string]$Path = '$') {
            if ($Node -is [string]) {
                if ($Node.Contains("`r")) { $Path }
            } elseif ($Node -is [System.Collections.IList]) {
                for ($i = 0; $i -lt $Node.Count; $i++) { Find-CarriageReturn $Node[$i] "$Path[$i]" }
            } elseif ($Node -is [pscustomobject]) {
                foreach ($property in $Node.psobject.Properties) { Find-CarriageReturn $property.Value "$Path.$($property.Name)" }
            }
        }
    }

    Context 'Deployment script line endings' {
        It 'Keeps shell scripts in LF: <Script>' -ForEach $script:scripts {
            [IO.File]::ReadAllText($Path).Contains("`r") | Should -BeFalse
        }

        It 'Does not embed carriage returns in the published preview' {
            $json = Get-Content "$script:repoRoot/docs/deploy/sre-agent-preview.json" -Raw | ConvertFrom-Json -Depth 100
            @(Find-CarriageReturn $json) -join '; ' | Should -BeNullOrEmpty -Because 'embedded scripts run in a Linux container'
        }

        It 'Reads prior installer state before core writes in the published preview' {
            $json = Get-Content "$script:repoRoot/docs/deploy/sre-agent-preview.json" -Raw | ConvertFrom-Json -Depth 100
            $state = @($json.resources | Where-Object name -Match "'state-")
            $core = $json.resources | Where-Object name -Match "'core-"
            $state.Count | Should -Be 1
            $state[0].properties.template.resources.agent.existing | Should -BeTrue
            $state[0].properties.template.resources.agent.'@options'.psobject.Properties.Name | Should -Contain 'nullIfNotFound'
            $core.properties.parameters.tags.value.agent | Should -Match "'state-"
            $core.dependsOn -join "`n" | Should -Match "'state-"
        }

        It 'Does not embed carriage returns in a newly compiled template' -Skip:(-not $script:hasBicep) {
            $stage = Join-Path $TestDrive 'template'
            Copy-Item "$script:repoRoot/src/templates/sre-agent" $stage -Recurse
            & "$script:repoRoot/src/scripts/Build-SreAgentRecipe.ps1" -DestDir $stage
            $path = Join-Path $TestDrive 'azuredeploy.json'
            $output = & bicep build "$stage/main.bicep" --outfile $path 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
            $json = Get-Content $path -Raw | ConvertFrom-Json -Depth 100
            @(Find-CarriageReturn $json) -join '; ' | Should -BeNullOrEmpty -Because 'embedded scripts run in a Linux container'
            $state = @($json.resources | Where-Object name -Match "'state-")
            $core = $json.resources | Where-Object name -Match "'core-"
            $state.Count | Should -Be 1 -Because 'installer state must be read before core replaces agent tags'
            $stateTemplate = $state[0].properties.template
            $stateTemplate.languageVersion | Should -Be '2.0'
            $stateTemplate.resources.agent.existing | Should -BeTrue
            $stateTemplate.resources.agent.'@options'.psobject.Properties.Name | Should -Contain 'nullIfNotFound'
            @($stateTemplate.variables.stateTagNames).Count | Should -Be 3
            foreach ($key in 'finops-toolkit-cost-source', 'finops-toolkit-hub-cluster', 'finops-toolkit-hub-health-pending') {
                $stateTemplate.variables.stateTagNames | Should -Contain $key
            }
            $stateTemplate.variables.declaredTags | Should -Match "not\(contains\(variables\('stateTagNames'\), toLower"
            $stateTemplate.outputs.agentTags.value | Should -Match "coalesce\(tryGet\(reference\('agent'"
            $stateTemplate.outputs.agentTags.value | Should -Match "lambda\('tag', toLower\(lambdaVariables\('tag'\).key\)\)"
            $core.properties.parameters.tags.value.agent | Should -Match "'state-"
            $core.dependsOn -join "`n" | Should -Match "'state-"
            $validation = $json.resources | Where-Object name -Match "'validate-hub-"
            $grants = $json.resources | Where-Object name -Match "'kusto-"
            $apply = $json.resources | Where-Object name -Match "'apply-hub-"
            $validation.Count | Should -Be 1
            $validation.condition | Should -BeExactly $grants.condition
            $validation.condition | Should -BeExactly "[and(and(equals(parameters('costSourceMode'), 'Hub'), not(variables('useFabric'))), not(parameters('skipRoleAssignments')))]"
            $json.variables.useFabric | Should -BeExactly "[startsWith(parameters('finopsHubClusterUri'), variables('fabricPrefix'))]"
            $apply.condition | Should -BeExactly "[equals(parameters('costSourceMode'), 'Hub')]"
            $validation.properties.parameters.validateProfileOnly.value | Should -BeTrue
            $validationScript = $validation.properties.template.resources.script
            ($validationScript.properties.environmentVariables | Where-Object name -EQ 'validateProfileOnly').value |
                Should -BeExactly "[if(parameters('validateProfileOnly'), 'true', 'false')]"
            $grants.dependsOn -join "`n" | Should -Match "'validate-hub-"
            $grants.dependsOn -join "`n" | Should -Not -Match "'apply-hub-"
            $apply.dependsOn -join "`n" | Should -Match "'kusto-"
            $apply.dependsOn -join "`n" | Should -Match "'ext-"
        }
    }

    Context 'Recipe definitions' {
        It 'Defines Python functions with executable code: <Profile>' -ForEach $script:profiles {
            $json = Get-Content $Path -Raw | ConvertFrom-Json -Depth 100
            $python = @($json.tools | Where-Object { $_.spec.type -eq 'PythonFunctionTool' })
            $python.Count | Should -Be 13
            @($python | Where-Object { [string]::IsNullOrWhiteSpace($_.spec.functionCode) } |
                ForEach-Object { $_.metadata.name }) -join ', ' | Should -BeNullOrEmpty
        }

        It 'Defines only supported tool types: <Profile>' -ForEach $script:profiles {
            $json = Get-Content $Path -Raw | ConvertFrom-Json -Depth 100
            @($json.tools | Where-Object { $_.spec.type -notin 'KustoTool', 'PythonFunctionTool' } |
                ForEach-Object { $_.metadata.name }) -join ', ' | Should -BeNullOrEmpty
        }

        It 'Includes Kusto tools only in the Hub profile: <Profile>' -ForEach $script:profiles {
            $json = Get-Content $Path -Raw | ConvertFrom-Json -Depth 100
            $count = @($json.tools | Where-Object { $_.spec.type -eq 'KustoTool' }).Count
            if ($Profile -eq 'hub') { $count | Should -BeGreaterThan 0 } else { $count | Should -Be 0 }
        }

        It 'Ships ordinary scheduled tasks disabled: <Profile>' -ForEach $script:profiles {
            $json = Get-Content $Path -Raw | ConvertFrom-Json -Depth 100
            @($json.scheduledTasks).Count | Should -BeGreaterThan 0
            $enabled = @($json.scheduledTasks | Where-Object { $_.spec.enabled -ne $false -or $_.spec.status -eq 'Active' } |
                ForEach-Object { $_.metadata.name })
            $expected = if ($Profile -eq 'hub') { @('HubsHealthCheck') } else { @() }
            $enabled -join ', ' | Should -Be ($expected -join ', ')
        }

        It 'Requires approval for write tools: <Profile>' -ForEach $script:profiles {
            $json = Get-Content $Path -Raw | ConvertFrom-Json -Depth 100
            foreach ($tool in $script:writeTools) {
                $json.toolPermissions.ask | Should -Contain $tool
                $json.toolPermissions.allow | Should -Not -Contain $tool
            }
        }
    }

    Context 'Shell scripts' {
        It 'Passes bash syntax validation: <Script>' -ForEach $script:scripts -Skip:(-not $script:hasBash) {
            $bash = if ($IsWindows) { Join-Path $env:ProgramFiles 'Git/bin/bash.exe' } else { (Get-Command bash).Source }
            $output = & $bash -n $Path.Replace('\', '/') 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
        }

        It 'Passes shellcheck: <Script>' -ForEach $script:scripts -Skip:(-not $script:hasShellcheck) {
            # Environment variables come from the deployment script; unused variables are outside this check.
            $output = & shellcheck -S warning --exclude=SC2034,SC2154 $Path 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
        }
    }
}
