# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    KQL rules for queries embedded in the Azure SRE Agent template.

    src/templates/sre-agent/extras-hub.json embeds KustoTool queries (tools[].spec.query).
    They run on ADX, so they follow the same rules as src/queries/catalog:
    1. Every join states kind= (KqlJoinKinds.Tests.ps1).
    2. No tolower()/toupper() in comparison position (HubsKqlOperators.Tests.ps1).
    3. contains only for genuine substring needles, listed in the allowlist below.
    4. Prefer lookup over kind=leftouter for dimension enrichment (ADX only).

    Pre-existing violations are listed in the allowlists with reasons. Fix the query,
    then remove the entry (the test fails on stale entries).
#>

Describe 'SreAgentKql' {

    BeforeDiscovery {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $extras = Get-Content -Raw (Join-Path $repoRoot 'src/templates/sre-agent/extras-hub.json') | ConvertFrom-Json -Depth 100
        $queries = @($extras.tools | Where-Object { $_.spec.type -eq 'KustoTool' } | ForEach-Object {
                @{ Name = $_.metadata.name; Query = [string]$_.spec.query }
            })
    }

    BeforeAll {
        $bareJoinPattern = [regex]'\|\s*join\b(?![^(\r\n]*\bkind\s*=)'
        $cmp = '==|!=|=~|!~|!?contains(_cs)?|!?has(_cs)?|startswith|endswith'
        $caseFoldPattern = [regex]"(tolower|toupper)\((?:[^()]|\([^()]*\))*\)\s*($cmp|!?in~?)|($cmp|!?in~?)\s*(tolower|toupper)\("
        $containsPattern = [regex]"!?contains(?:_cs)?\s+['`"](?<needle>[^'`"]*)['`"]"
        $leftOuterPattern = [regex]'\|\s*join\s+kind\s*=\s*leftouter\b'
        $queryCount = @(Get-Content -Raw (Join-Path (Resolve-Path "$PSScriptRoot/../../../..").Path "src/templates/sre-agent/extras-hub.json") | ConvertFrom-Json -Depth 100 | ForEach-Object { $_.tools } | Where-Object { $_.spec.type -eq "KustoTool" }).Count

        # Pre-existing violations. Key = tool name. Value = reason.
        $bareJoinAllowlist = @{}
        $caseFoldAllowlist = @{}
        $leftOuterAllowlist = @{
            # Catalog version uses lookup. Embedded copy has drifted.
            "tagging-policy-compliance" = "Pre-existing in PR 2433: catalog uses lookup; align the embedded query"
        }
        # Key = tool name; value = allowed needles.
        $containsAllowlist = @{}  # tool name -> allowed needles. Add a comment with the reason on each entry.
    }

    It 'Should find the embedded KQL tools' {
        $queryCount | Should -BeGreaterThan 30
    }

    It 'Should not contain carriage returns: <Name>' -ForEach $queries {
        $Query.Contains("`r") | Should -BeFalse
    }

    It 'Should state a join kind: <Name>' -ForEach $queries {
        $hits = @($bareJoinPattern.Matches($Query))
        if ($bareJoinAllowlist.ContainsKey($Name)) {
            $hits.Count | Should -BeGreaterThan 0 -Because 'allowlist entry is stale; remove it'
        } else {
            $hits.Count | Should -Be 0 -Because 'a bare join defaults to innerunique and silently drops rows. Use kind=... or lookup (see KqlJoinKinds.Tests.ps1)'
        }
    }

    It 'Should not use tolower()/toupper() in comparisons: <Name>' -ForEach $queries {
        $hits = @($caseFoldPattern.Matches($Query) | ForEach-Object { $_.Value })
        if ($caseFoldAllowlist.ContainsKey($Name)) {
            $hits.Count | Should -BeGreaterThan 0 -Because 'allowlist entry is stale; remove it'
        } else {
            $hits -join '; ' | Should -BeNullOrEmpty -Because 'KQL comparison operators are already case-insensitive (see HubsKqlOperators.Tests.ps1)'
        }
    }

    It 'Should only use contains for allowlisted needles: <Name>' -ForEach $queries {
        $allowed = if ($containsAllowlist.ContainsKey($Name)) { @($containsAllowlist[$Name]) } else { @() }
        $bad = @($containsPattern.Matches($Query) | Where-Object { $allowed -notcontains $_.Groups['needle'].Value } | ForEach-Object { $_.Value })
        $bad -join '; ' | Should -BeNullOrEmpty -Because 'use has for whole terms; allowlist genuine substring needles with a reason'
    }

    It 'Should prefer lookup over kind=leftouter: <Name>' -ForEach $queries {
        $hits = @($leftOuterPattern.Matches($Query))
        if ($leftOuterAllowlist.ContainsKey($Name)) {
            $hits.Count | Should -BeGreaterThan 0 -Because 'allowlist entry is stale; remove it'
        } else {
            $hits.Count | Should -Be 0 -Because 'ADX supports lookup for dimension enrichment; it keeps all fact rows and avoids join-kind surprises (see Coding-guidelines.md)'
        }
    }
}
