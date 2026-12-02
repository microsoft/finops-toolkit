# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

Describe 'release-automerge GitHub Action' {
    BeforeAll {
        $repoRoot = (Get-Item -Path $PSScriptRoot).Parent.Parent.Parent.Parent.FullName
        $workflowPath = Join-Path $repoRoot '.github/workflows/release-automerge.yml'
        $workflowContent = Get-Content -Path $workflowPath -Raw

        # Strip comments so documentation about forbidden operations does not trigger the guards below
        $workflowCode = ($workflowContent -split '\r?\n' | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
        $mergeCommands = [regex]::Matches($workflowCode, '(?m)gh\s+pr\s+merge[^\r\n]*') | ForEach-Object { $_.Value }
    }

    Context 'Triggers' {
        It 'Should exist' {
            Test-Path $workflowPath | Should -BeTrue
        }

        It 'Should run on pull_request into main, not pull_request_target or push' {
            $workflowCode | Should -Match '(?m)^  pull_request:\s*$'
            $workflowCode | Should -Match '(?s)pull_request:\s+branches:\s+- main'
            $workflowCode | Should -Not -Match '(?m)^\s+(pull_request_target|push|workflow_run):'
        }

        It 'Should run on label and push events' {
            foreach ($type in 'labeled', 'unlabeled', 'synchronize', 'ready_for_review')
            {
                $workflowCode | Should -Match "(?m)^\s+- $type\s*$" -Because "auto-merge must react to '$type'"
            }
        }

        It 'Should only set auto-merge for same-repo bot/release-* branches' {
            $workflowCode | Should -Match "(?s)auto-merge:.*?if: \`$\{\{ github\.event\.pull_request\.head\.repo\.full_name == github\.repository && startsWith\(github\.event\.pull_request\.head\.ref, 'bot/release-'\) \}\}"
        }

        It 'Should not check out or run PR code' {
            $workflowCode | Should -Not -Match 'actions/checkout'
        }
    }

    Context 'Merge' {
        It 'Should enable auto-merge with a merge commit' {
            $mergeCommands | Should -Contain 'gh pr merge $env:PR_NUMBER --merge --auto'
        }

        It 'Should never squash, rebase, merge immediately, or bypass rules' {
            $mergeCommands | Should -Not -BeNullOrEmpty
            foreach ($pattern in '--squash', '--rebase', '\s-s\b', '\s-r\b', '--admin')
            {
                $workflowCode | Should -Not -Match $pattern -Because "workflow must not use '$pattern'"
            }
            # Every merge call either enables auto-merge with --merge or disables it
            $mergeCommands | ForEach-Object { $_ | Should -Match '--merge --auto$|--disable-auto$' }
        }

        It 'Should disable auto-merge when Blocked is added or Autopilot is removed' {
            $mergeCommands | Should -Contain 'gh pr merge $env:PR_NUMBER --disable-auto'
            $workflowCode | Should -Match '(?s)if \(\$isAutopilot -and -not \$isBlocked\).*?--merge --auto.*?else.*?--disable-auto'
        }

        It 'Should never add or remove labels' {
            foreach ($pattern in '--add-label', '--remove-label', 'gh\s+label', '/labels', 'addLabel')
            {
                $workflowCode | Should -Not -Match $pattern -Because "humans own the labels; workflow must not use '$pattern'"
            }
        }
    }

    Context 'No Blocked label check' {
        It 'Should have a job named exactly "No Blocked label"' {
            $workflowCode | Should -Match '(?m)^    name: No Blocked label\s*$'
        }

        It 'Should run on every PR into main' {
            $job = [regex]::Match($workflowCode, '(?s)  no-blocked-label:\n(.*?)\n  [a-z-]+:\n').Groups[1].Value
            $job | Should -Not -BeNullOrEmpty
            $job | Should -Not -Match '(?m)^    if:'
        }

        It 'Should fail while the Blocked label is present' {
            $workflowCode | Should -Match "contains\(github\.event\.pull_request\.labels\.\*\.name, 'Status: ⛔ Blocked'\)"
            $workflowCode | Should -Match "(?s)if \(\`$env:BLOCKED -eq 'true'\)\s*\{.*?exit 1"
        }
    }

    Context 'Supply chain' {
        It 'Should pin every action to a full commit SHA' {
            $uses = [regex]::Matches($workflowCode, '(?m)^\s*-?\s*uses:\s*(\S+)') | ForEach-Object { $_.Groups[1].Value }
            $uses | ForEach-Object { $_ | Should -Match '@[0-9a-f]{40}$' }
        }

        It 'Should not expand untrusted event data in run steps' {
            $runBlocks = [regex]::Matches($workflowCode, '(?s)run: \|\n(.*?)(?=\n\s*- name:|\n  [a-z-]+:\n|\z)') | ForEach-Object { $_.Groups[1].Value }
            $runBlocks | Should -Not -BeNullOrEmpty
            $runBlocks | ForEach-Object { $_ | Should -Not -Match '\$\{\{' }
        }

        It 'Should default to read-only permissions' {
            $workflowCode | Should -Match '(?m)^permissions:\s+contents: read\s*$'
        }

        It 'Should not cancel in-progress runs' {
            $workflowCode | Should -Match 'cancel-in-progress: false'
        }
    }
}
