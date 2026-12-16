# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    Behavior tests for src/templates/sre-agent/bicep/apply-extras.sh.

    Runs the script with stub `az`, `curl` and `sleep` first on PATH. The real `jq` is used
    (the script depends on it heavily). Each test builds a fixture directory:
      agent.json       az rest GET agent
      connectors.json  az rest GET connectors
      settings.json    GET agent/settings/global (served with ETag)
      tasks/<name>.json  GET scheduledtasks/<name> (404 when absent)
    The curl stub records every call in calls.log and PUT bodies in puts/<n>.json.
#>

Describe 'SreAgentApplyExtras' {

    BeforeDiscovery {
        $canRun = (-not $IsWindows) -and (Get-Command bash -ErrorAction SilentlyContinue) -and (Get-Command jq -ErrorAction SilentlyContinue)
    }

    BeforeAll {
        $repoRoot = (Resolve-Path "$PSScriptRoot/../../../..").Path
        $script:applyScript = Join-Path $repoRoot 'src/templates/sre-agent/bicep/apply-extras.sh'

        $script:binDir = Join-Path ([System.IO.Path]::GetTempPath()) "sre-stubs-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $script:binDir | Out-Null

        # sleep: no waiting in retry loops.
        Set-Content -NoNewline -Path (Join-Path $script:binDir 'sleep') -Value "#!/bin/bash`nexit 0`n"

        Set-Content -NoNewline -Path (Join-Path $script:binDir 'az') -Value @'
#!/bin/bash
# Stub az. Fixtures come from $STUB_DIR.
args="$*"
echo "az $args" >> "$STUB_DIR/calls.log"
if [[ "$1 $2" == "account get-access-token" ]]; then
  [[ -f "$STUB_DIR/no-token" ]] && exit 1
  echo "stub-token"; exit 0
fi
if [[ "$1" == rest ]]; then
  method="GET"; url=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -m|--method) method="$2"; shift ;;
      --url) url="$2"; shift ;;
    esac
    shift
  done
  if [[ "$method" == GET ]]; then
    case "$url" in
      */connectors\?*) cat "$STUB_DIR/connectors.json" 2>/dev/null || echo '{"value":[]}' ;;
      *) cat "$STUB_DIR/agent.json" ;;
    esac
  fi
  exit 0
fi
exit 0
'@

        Set-Content -NoNewline -Path (Join-Path $script:binDir 'curl') -Value @'
#!/bin/bash
# Stub curl. Records calls, serves fixtures.
method="GET"; url=""; body=""; wfmt=false; dump=false; outfile=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -X) method="$2"; shift ;;
    -w) wfmt=true; shift ;;
    -D-) dump=true ;;
    -o) outfile="$2"; shift ;;
    --data|--data-raw) body="$2"; shift ;;
    --data-binary) body="$2"; [[ "$body" == @* ]] && body=$(cat "${body:1}"); shift ;;
    http*) url="$1" ;;
  esac
  shift
done
echo "$method $url" >> "$STUB_DIR/calls.log"
code=200; resp='{}'
if [[ "$method" == PUT ]]; then
  n=$(ls "$STUB_DIR/puts" 2>/dev/null | wc -l | tr -d ' ')
  mkdir -p "$STUB_DIR/puts"
  printf '%s' "$body" > "$STUB_DIR/puts/$n.json"
  echo "$url" > "$STUB_DIR/puts/$n.url"
fi
case "$method $url" in
  "GET "*/agent/settings/global)
    if [[ -f "$STUB_DIR/settings.json" ]]; then
      resp=$(cat "$STUB_DIR/settings.json")
      [[ -n "$outfile" ]] && printf '%s' "$resp" > "$outfile"
      $dump && printf 'HTTP/2 200\r\nETag: "e1"\r\n\r\n'
    else
      code=404
    fi ;;
  "GET "*/extendedAgent/scheduledtasks/*)
    name="${url##*/}"
    if [[ -f "$STUB_DIR/tasks/$name.json" ]]; then resp=$(cat "$STUB_DIR/tasks/$name.json"); else code=404; resp='{}'; fi ;;
  "GET "*/extendedAgent/scheduledtasks) resp='{"value":[]}' ;;
esac
if $wfmt; then printf '%s\n%s' "$resp" "$code"; else printf '%s' "$resp"; fi
[[ "$code" =~ ^2 ]] || [[ "$wfmt" == true ]] || exit 22
exit 0
'@

        # Per-run parent for fixtures, so cleanup never touches another run.
        $script:caseRoot = Join-Path ([System.IO.Path]::GetTempPath()) "sre-cases-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $script:caseRoot | Out-Null

        if (-not $IsWindows) { & chmod +x (Join-Path $script:binDir 'az') (Join-Path $script:binDir 'curl') (Join-Path $script:binDir 'sleep') }

        # Runs the script. Returns exit code, output and the PUT bodies.
        function Invoke-Apply {
            param(
                [hashtable]$Agent = @{ properties = @{ agentEndpoint = 'https://agent.test' }; identity = @{ userAssignedIdentities = @{ '/uami/x' = @{} } }; tags = @{} },
                $Connectors = @{ value = @() },
                $Settings = $null,
                [hashtable]$Tasks = @{},
                [hashtable]$Extras = @{},
                [hashtable]$Env = @{},
                [switch]$NoToken
            )
            $dir = Join-Path $script:caseRoot "sre-case-$([guid]::NewGuid().ToString('N'))"
            New-Item -ItemType Directory -Path "$dir/tasks" | Out-Null
            $Agent | ConvertTo-Json -Depth 20 | Set-Content "$dir/agent.json"
            $Connectors | ConvertTo-Json -Depth 20 | Set-Content "$dir/connectors.json"
            if ($Settings) { $Settings | ConvertTo-Json -Depth 20 | Set-Content "$dir/settings.json" }
            foreach ($k in $Tasks.Keys) { $Tasks[$k] | ConvertTo-Json -Depth 20 | Set-Content "$dir/tasks/$k.json" }
            if ($NoToken) { Set-Content "$dir/no-token" 'x' }
            $Extras | ConvertTo-Json -Depth 20 | Set-Content "$dir/extras.json"

            $saved = @{}
            $vars = @{ STUB_DIR = $dir; PATH = "$($script:binDir):$env:PATH" } + $Env
            foreach ($k in $vars.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $vars[$k]) }
            try { $out = & bash $script:applyScript sub rg agent "$dir/extras.json" 2>&1; $code = $LASTEXITCODE }
            finally { foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) } }

            $puts = @(Get-ChildItem "$dir/puts/*.json" -ErrorAction SilentlyContinue | Sort-Object { [int]$_.BaseName } | ForEach-Object {
                    @{ Url = (Get-Content -Raw ($_.FullName -replace '\.json$', '.url')).Trim(); Body = (Get-Content -Raw $_.FullName) }
                })
            [pscustomobject]@{ ExitCode = $code; Output = ($out -join "`n"); Puts = $puts; Dir = $dir }
        }
    }

    AfterAll {
        Remove-Item -Recurse -Force $script:caseRoot -ErrorAction SilentlyContinue
        Remove-Item -Recurse -Force $script:binDir -ErrorAction SilentlyContinue
    }

    Context 'Profile guards' -Skip:(-not $canRun) {

        It 'Should exit 1 when the installed profile differs from the requested profile' {
            $agent = @{ properties = @{ agentEndpoint = 'https://agent.test' }; identity = @{ userAssignedIdentities = @{ '/uami/x' = @{} } }; tags = @{ 'finops-toolkit-cost-source' = 'Hub' } }
            $r = Invoke-Apply -Agent $agent -Env @{ costSourceMode = 'Native' }
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'different FinOps profile'
        }

        It 'Should infer the Hub profile from an existing Hub connector' {
            $conn = @{ value = @(@{ name = 'finops-hub-kusto'; properties = @{ dataSource = 'https://a.kusto.windows.net/Hub' } }) }
            $r = Invoke-Apply -Connectors $conn -Env @{ costSourceMode = 'Native' }
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'different FinOps profile'
        }

        It 'Should exit 1 when the Hub cluster differs from the installed cluster' {
            $agent = @{ properties = @{ agentEndpoint = 'https://agent.test' }; identity = @{ userAssignedIdentities = @{ '/uami/x' = @{} } }
                tags = @{ 'finops-toolkit-cost-source' = 'Hub'; 'finops-toolkit-hub-cluster' = 'https://old.eastus.kusto.windows.net/Hub' }
            }
            $r = Invoke-Apply -Agent $agent -Env @{ costSourceMode = 'Hub'; finopsHubClusterUri = 'https://new.eastus.kusto.windows.net/Hub' }
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'different FinOps hub cluster'
        }

        It 'Should accept the same Hub cluster with different host case' {
            $agent = @{ properties = @{ agentEndpoint = 'https://agent.test' }; identity = @{ userAssignedIdentities = @{ '/uami/x' = @{} } }
                tags = @{ 'finops-toolkit-cost-source' = 'Hub'; 'finops-toolkit-hub-cluster' = 'https://Old.EastUS.kusto.windows.net/hub' }
            }
            $r = Invoke-Apply -Agent $agent -Env @{ costSourceMode = 'Hub'; finopsHubClusterUri = 'https://old.eastus.kusto.windows.net/Hub' }
            $r.ExitCode | Should -Be 0 -Because $r.Output
            $r.Output | Should -Not -Match 'different FinOps hub cluster'
        }
    }

    Context 'Data-plane token' -Skip:(-not $canRun) {

        It 'Should exit 1 and list skipped items when no data-plane token is available' {
            $extras = @{ toolPermissions = @{ ask = @('deploy-budget') }
                scheduledTasks = @(@{ metadata = @{ name = 'T1' }; spec = @{ name = 'T1'; schedule = '0 9 * * *'; prompt = 'p'; agent = 'a'; mode = 'Review' } })
            }
            $r = Invoke-Apply -NoToken -Extras $extras
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'toolPermissions'
            $r.Output | Should -Match 'scheduledTask/T1'
            $r.Puts.Count | Should -Be 0
        }
    }

    Context 'toolPermissions merge' -Skip:(-not $canRun) {

        It 'Should keep existing deny and ask entries and add recipe entries' {
            $settings = @{ permissions = @{ allow = @('KeepAllow'); ask = @('keep-ask'); deny = @('keep-deny', 'deploy-budget') } }
            $extras = @{ toolPermissions = @{ allow = @('RecipeAllow'); ask = @('deploy-budget', 'new-ask'); deny = @() } }
            $r = Invoke-Apply -Settings $settings -Extras $extras
            $r.ExitCode | Should -Be 0 -Because $r.Output
            $put = $r.Puts | Where-Object { $_.Url -like '*/agent/settings/global' } | Select-Object -First 1
            $put | Should -Not -BeNullOrEmpty
            $perm = ($put.Body | ConvertFrom-Json).permissions
            $perm.deny | Should -Contain 'keep-deny'
            $perm.deny | Should -Contain 'deploy-budget'
            $perm.ask | Should -Contain 'keep-ask'
            $perm.ask | Should -Contain 'new-ask'
            $perm.ask | Should -Not -Contain 'deploy-budget' -Because 'deny wins over ask'
            $perm.allow | Should -Contain 'KeepAllow'
            $perm.allow | Should -Not -Contain 'RecipeAllow' -Because 'recipe allow is only applied when bootstrapping'
        }

        It 'Should bootstrap recipe allow entries when no settings exist' {
            $extras = @{ toolPermissions = @{ allow = @('RecipeAllow'); ask = @('deploy-budget'); deny = @() } }
            $r = Invoke-Apply -Extras $extras
            $r.ExitCode | Should -Be 0 -Because $r.Output
            $put = $r.Puts | Where-Object { $_.Url -like '*/agent/settings/global' } | Select-Object -First 1
            $perm = ($put.Body | ConvertFrom-Json).permissions
            $perm.allow | Should -Contain 'RecipeAllow'
            $perm.ask | Should -Contain 'deploy-budget'
        }
    }

    Context 'Scheduled tasks' -Skip:(-not $canRun) {

        It 'Should preserve existing status and default new tasks to Paused' {
            $tasks = @{ Existing = @{ properties = @{ status = 'Active' } } }
            $extras = @{ scheduledTasks = @(
                    @{ metadata = @{ name = 'Existing' }; spec = @{ name = 'Existing'; schedule = '0 9 * * *'; prompt = 'p'; agent = 'a'; mode = 'Review'; enabled = $false } }
                    @{ metadata = @{ name = 'Fresh' }; spec = @{ name = 'Fresh'; schedule = '0 9 * * *'; prompt = 'p'; agent = 'a'; mode = 'Review'; enabled = $false } }
                ) }
            $r = Invoke-Apply -Tasks $tasks -Extras $extras
            $r.ExitCode | Should -Be 0 -Because $r.Output
            $status = @{}
            foreach ($p in ($r.Puts | Where-Object { $_.Url -like '*/scheduledtasks/*' })) {
                $b = $p.Body | ConvertFrom-Json
                $status[$b.name] = $b.properties.status
            }
            $status['Existing'] | Should -Be 'Active'
            $status['Fresh'] | Should -Be 'Paused'
        }
    }
}
