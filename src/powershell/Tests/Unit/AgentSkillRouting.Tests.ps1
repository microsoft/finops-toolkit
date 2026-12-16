# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

& "$PSScriptRoot/../Initialize-Tests.ps1"

Describe 'Agent skill routing' {

    # Scoped to this Describe: Initialize-Tests.ps1 already declares a root-level
    # BeforeAll, and Pester 6 rejects a second one during discovery.
    BeforeAll {
        $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../../../..')).Path
        $script:PluginSkillRoot = Join-Path $script:RepoRoot 'src/templates/agent-plugin/skills'

        # A skill only counts as shipped when it has content. An empty directory
        # survives on disk but is absent from git, so it reaches nobody.
        function Get-ShippedSkill {
            param([string]$Root)
            if (-not (Test-Path $Root)) { return @() }
            Get-ChildItem $Root -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path (Join-Path $_.FullName 'SKILL.md') } |
            Select-Object -ExpandProperty Name
        }

        $script:Shipped = @(Get-ShippedSkill $script:PluginSkillRoot)

        $script:SkillDocs = @(
            Get-ChildItem $script:PluginSkillRoot -Recurse -Include '*.md' -File
        )
    }

    It 'Finds skill documentation to check' {
        $script:SkillDocs.Count | Should -BeGreaterThan 0
        $script:Shipped.Count | Should -BeGreaterThan 0
    }

    It 'Does not route to a skill directory that ships no SKILL.md' {
        # Backtick-quoted kebab-case names are how the docs reference sibling skills.
        $referenced = $script:SkillDocs |
        Select-String -Pattern '`([a-z][a-z0-9]*(?:-[a-z0-9]+)+)`' -AllMatches |
        ForEach-Object { $_.Matches } |
        ForEach-Object { $_.Value.Trim('`') } |
        Sort-Object -Unique

        # Only names that look like a skill folder are routing targets; the same
        # pattern also matches the MCP server and connector IDs used by the FinOps toolkit skill.
        $connectorIds = @('azure-mcp-server', 'finops-hub-kusto')
        $candidates = @($referenced | Where-Object {
            $_ -match '^(azure|finops|cost|unit|anomaly|forecasting|focus|sustainability|power|rate)-' -and $_ -notin $connectorIds
        })

        $dead = @($candidates | Where-Object { $script:Shipped -notcontains $_ })
        $dead | Should -BeNullOrEmpty -Because "every routed skill must ship a SKILL.md (dead: $($dead -join ', '))"
    }

    It 'Does not reference the deprecated azure-cost-management skill' {
        $hits = @($script:SkillDocs | Select-String -Pattern 'azure-cost-management' -SimpleMatch)
        $hits | Should -BeNullOrEmpty -Because 'AgentPlugins.Tests.ps1 asserts that skill no longer ships'
    }

    Context 'Azure SRE Agent recipes' {
        BeforeAll {
            $sreSource = Join-Path $script:RepoRoot 'src/templates/sre-agent'
            $sreBundle = Join-Path $TestDrive 'sre-agent'
            Copy-Item -LiteralPath $sreSource -Destination $sreBundle -Recurse

            Mock Invoke-WebRequest {
                if ($Uri.AbsoluteUri -notmatch '\Ahttps://raw\.githubusercontent\.com/MicrosoftDocs/Agent-Skills/[0-9a-f]{40}/skills/(azure-cost-management|azure-quotas)/SKILL\.md\z') {
                    throw "Unexpected skill source: $Uri"
                }
                @{ Content = "---`nname: $($Matches[1])`ndescription: Skill fixture`n---`n" }
            }

            & (Join-Path $script:RepoRoot 'src/scripts/Build-SreAgentSkills.ps1') -DestDir $sreBundle
        }

        It 'Packages the skills and their tool routes for the <Profile> profile' -ForEach @(
            @{ Profile = 'native'; InlineSkills = @('azure-cost-management', 'azure-quotas') }
            @{ Profile = 'hub'; InlineSkills = @('azure-cost-management', 'azure-quotas', 'finops-toolkit') }
        ) {
            $recipe = Get-Content -LiteralPath (Join-Path $sreBundle "extras-$Profile.json") -Raw |
                ConvertFrom-Json -AsHashtable
            ($recipe.skills.metadata.name | Sort-Object) | Should -Be $InlineSkills

            $installedSkills = @($recipe.plugins.installations.spec.expectedSkills)
            $installedSkills | Should -Be @('azure-capacity-management')
            foreach ($installation in $recipe.plugins.installations) {
                $recipe.plugins.marketplaces.name | Should -Contain $installation.spec.marketplaceName
            }

            $toolNames = $recipe.tools.metadata.name
            foreach ($skill in $recipe.skills) {
                $skill.skillContent | Should -Match ('(?m)^name: ' + [regex]::Escape($skill.metadata.name) + '\r?$')
                foreach ($tool in $skill.metadata.spec.tools) {
                    $toolNames | Should -Contain $tool -Because "$($skill.metadata.name) must route to a tool in the $Profile recipe"
                }
                if ($skill.metadata.name -eq 'finops-toolkit') {
                    $canonical = Join-Path $script:PluginSkillRoot 'finops-toolkit/SKILL.md'
                    $skill.skillContent | Should -BeExactly (Get-Content -LiteralPath $canonical -Raw)
                    $referenceRoot = Join-Path $script:PluginSkillRoot 'finops-toolkit/references'
                    $expected = @(Get-ChildItem -LiteralPath $referenceRoot -File -Recurse | ForEach-Object {
                        'references/' + [IO.Path]::GetRelativePath($referenceRoot, $_.FullName).Replace('\', '/')
                    } | Sort-Object)
                    ($skill.additionalFiles.filePath | Sort-Object) | Should -Be $expected
                    $skill.additionalFiles.filePath | Should -Contain 'references/queries/INDEX.md'
                }
            }
            foreach ($task in $recipe.scheduledTasks) {
                $task.spec.prompt | Should -Not -Match 'ExecutePythonCode|execute_python'
            }
            if ($Profile -eq 'hub') {
                $aiTask = $recipe.scheduledTasks | Where-Object { $_.metadata.name -eq 'AIWorkloadCostAnalysis' }
                $aiTask.spec.prompt | Should -Match 'startofmonth\(now\(\), -1\)'
                $aiTask.spec.prompt | Should -Match 'startofmonth\(now\(\), -2\)'
                $aiTask.spec.prompt | Should -Not -Match 'startofmonth\(ago\((30|60)d\)\)'
            }
        }

        It 'Rejects unsupported skills rather than creating an empty payload' {
            $destination = Join-Path $TestDrive 'unsupported-sre-agent'
            Copy-Item -LiteralPath $sreBundle -Destination $destination -Recurse
            $recipe = Join-Path $destination 'extras-native.json'
            $data = Get-Content -LiteralPath $recipe -Raw | ConvertFrom-Json -AsHashtable
            $data.skills[0].metadata.name = 'unrecognized-skill'
            $data | ConvertTo-Json -Depth 100 -Compress | Set-Content -LiteralPath $recipe -Encoding utf8NoBOM
            { & (Join-Path $script:RepoRoot 'src/scripts/Build-SreAgentSkills.ps1') -DestDir $destination } |
                Should -Throw '*Unsupported SRE Agent skill*'
        }

        It 'Rejects linked toolkit reference files' {
            $destination = Join-Path $TestDrive 'linked-sre-agent'
            Copy-Item -LiteralPath $sreBundle -Destination $destination -Recurse
            Mock Get-ChildItem {
                [pscustomobject]@{ LinkType = 'SymbolicLink'; Name = 'fake.kql'; FullName = $LiteralPath }
            } -ParameterFilter { $LiteralPath -like '*agent-plugin*finops-toolkit*references' -and $Recurse }
            { & (Join-Path $script:RepoRoot 'src/scripts/Build-SreAgentSkills.ps1') -DestDir $destination } |
                Should -Throw '*must be a regular file*'
        }
    }
}
