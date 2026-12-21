# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

Describe 'SRE Agent profile installation' {
    BeforeAll {
        $bash = if ($IsWindows) { Join-Path $env:ProgramFiles 'Git/bin/bash.exe' } else { (Get-Command bash -ErrorAction Stop).Source }
        $root = (Resolve-Path "$PSScriptRoot/../../../templates/sre-agent").Path.Replace('\', '/')
        $cluster = 'https://example.eastus.kusto.windows.net/Hub'
        $fabric = 'https://api.fabric.microsoft.com/v1/mcp/dataPlane/workspaces/11112222-bbbb-3333-cccc-4444dddd5555/items/b1b1b1b1-cccc-dddd-eeee-f2f2f2f2f2f2/kqlEndpoint'

        # Source the installer in a child shell. Only external calls are stubbed, and unexpected requests fail.
        $fixture = @'
unset GITHUB_PAT ADO_PAT ADO_USE_AAD ADO_USE_MI
cd "$1"
installer=$2
costSourceMode=$3
finopsHubClusterUri=$4
scenario=$5
sleep() { :; }
if [[ "$OSTYPE" == msys* ]]; then
  # Windows jq writes CRLF to pipes, unlike jq in the deployment container.
  jq() { command jq "$@" | tr -d '\r'; }
fi
az() {
  case "$*" in
    'account get-access-token '*)
      [[ "$scenario" != no-token ]] || return 1
      echo mock ;;
    'rest -m GET '*/connectors\?*) cat connectors.json ;;
    'rest -m GET '*/agents/test\?*) cat agent.json ;;
    'rest -m PATCH '*) echo "$3 $5" >> writes ;;
    'rest -m PUT '*)
      echo "$3 $5" >> writes
      cat "${7#@}" > connector.json
      ;;
    *) return 1 ;;
  esac
}
curl() {
  local method=GET url='' body='' headers='' output=''
  while (( $# )); do
    case "$1" in
      -X) method=$2; shift ;;
      -H) headers+="$2;"; shift ;;
      -o) output=$2; shift ;;
      --data|--data-binary) body=$2; shift ;;
      https://*) url=$1 ;;
    esac
    shift
  done
  if [[ "$method" != GET ]]; then echo "$method $url" >> writes; fi
  case "$method $url" in
    'GET '*/scheduledtasks) printf '{"value":[]}\n200' ;;
    'GET '*/scheduledtasks/Monthly)
      if [[ "$scenario" == fresh ]]; then printf '{}\n404'; return; fi
      printf 'HTTP/2 200\r\n'
      if [[ "$scenario" == etag ]]; then
        printf 'ETag: "v1"\r\n\r\n{"properties":{"status":"Paused"}}\n200'
      else
        printf '\r\n{"properties":{"status":"Active"}}\n200'
      fi ;;
    'GET '*/scheduledtasks/HubsHealthCheck) printf '{}\n404' ;;
    'PUT '*/scheduledtasks/*)
      printf '%s' "$body" > "${url##*/}.json"
      printf '%s' "$headers" > "${url##*/}.headers"
      if [[ "$scenario" == conflict ]]; then printf 412; else printf 200; fi ;;
    'GET '*/agent/settings/global)
      if [[ "$scenario" == fresh ]]; then printf '\n404'; return; fi
      echo '{"permissions":{"allow":[],"ask":[],"deny":["deploy-budget"]}}' > "$output"
      printf 'HTTP/2 200\r\nETag: "saved"\r\n\r\n\n200' ;;
    'PUT '*/agent/settings/global) cat "${body#@}" > policy.json; printf '{}\n200' ;;
    'POST '*/AgentMemory/upload\?triggerIndexing=true) return 0 ;;
    *) echo "Unexpected $method $url" >&2; return 1 ;;
  esac
}
source "$installer" sub rg test extras.json
'@

        function Invoke-Profile {
            param($Mode = 'Hub', $Uri = $cluster, $Scenario = 'upgrade', $Tags = @{}, $Connectors = @())

            $dir = (New-Item -ItemType Directory -Path "$TestDrive/$([guid]::NewGuid())").FullName.Replace('\', '/')
            @{
                properties = @{ agentEndpoint = 'https://agent.test' }
                identity   = @{ userAssignedIdentities = @{ 'test-identity' = @{} } }
                tags       = $Tags
            } | ConvertTo-Json -Depth 5 | Set-Content "$dir/agent.json"
            @{ value = $Connectors } | ConvertTo-Json -Depth 5 | Set-Content "$dir/connectors.json"
            $recipe = Get-Content "$root/extras-$($Mode.ToLowerInvariant()).json" -Raw | ConvertFrom-Json -Depth 100
            $extras = @{
                scheduledTasks  = @($recipe.scheduledTasks | Where-Object { $_.metadata.name -in 'Monthly', 'HubsHealthCheck' })
                toolPermissions = $recipe.toolPermissions
                tools           = @()
                subagents       = @()
                toolOverrides   = @()
            }
            if ($Scenario -eq 'upgrade') { $extras.connectorV2 = $recipe.connectorV2 }
            if ($Uri -eq $fabric) {
                $extras.tools = @($recipe.tools | Where-Object { $_.metadata.name -eq 'data-freshness-check' })
            }
            $extras | ConvertTo-Json -Depth 20 | Set-Content "$dir/extras.json"
            $log = & $bash -eu -c ($fixture.Replace("`r`n", "`n")) test $dir "$root/bicep/apply-extras.sh" $Mode $Uri $Scenario 2>&1
            @{ Code = $LASTEXITCODE; Log = $log -join "`n"; Dir = $dir }
        }
    }

    It 'Bootstraps Native with paused schedules and approval required for writes' {
        $result = Invoke-Profile -Mode Native -Scenario fresh
        $result.Code | Should -Be 0 -Because $result.Log
        (Get-Content "$($result.Dir)/Monthly.json" -Raw | ConvertFrom-Json).properties.status | Should -Be 'Paused'
        $policy = (Get-Content "$($result.Dir)/policy.json" -Raw | ConvertFrom-Json).permissions
        foreach ($name in 'deploy-budget', 'deploy-bulk-budgets', 'deploy-anomaly-alert', 'deploy-bulk-anomaly-alerts', 'suppress-advisor-recommendations', 'azure-resource-manager-mcp_create_budget') {
            $policy.ask | Should -Contain $name
            $policy.allow | Should -Not -Contain $name
        }
        Get-Content "$($result.Dir)/writes" -Raw | Should -Not -Match '/connectors/'
    }

    It 'Upgrades Native to ADX without replacing Teams, saved permissions, or the active status of an unversioned task' {
        $teams = @{ name = 'cost-management-teams'; properties = @{ dataConnectorType = 'Teams' } }
        $result = Invoke-Profile -Tags @{ 'finops-toolkit-cost-source' = 'Native' } -Connectors @($teams)
        $result.Code | Should -Be 0 -Because $result.Log
        $writes = Get-Content "$($result.Dir)/writes" -Raw
        $writes | Should -Match 'PUT .*/connectors/finops-hub-kusto\?'
        $writes | Should -Not -Match 'connectorV2|settings/global'
        $connector = (Get-Content "$($result.Dir)/connector.json" -Raw | ConvertFrom-Json).properties
        $connector.dataSource | Should -BeExactly $cluster
        $connector.identity | Should -BeExactly 'system'
        $monthly = Get-Content "$($result.Dir)/Monthly.json" -Raw | ConvertFrom-Json
        $monthly.properties.status | Should -Be 'Active'
        $monthly.properties.agentPrompt | Should -Match 'ftk-database-query'
        Get-Content "$($result.Dir)/Monthly.headers" -Raw | Should -Not -Match 'If-(None-)?Match'
        (Get-Content "$($result.Dir)/HubsHealthCheck.json" -Raw | ConvertFrom-Json).properties.status | Should -Be 'Paused'
        Get-Content "$($result.Dir)/HubsHealthCheck.headers" -Raw | Should -Match 'If-None-Match: \*'
    }

    It 'Keeps an existing ADX connector and sends the paused task status with its ETag on redeployment' {
        $connector = @{ name = 'finops-hub-kusto'; properties = @{ dataSource = $cluster.ToUpperInvariant() } }
        $result = Invoke-Profile -Scenario etag -Connectors @($connector)
        $result.Code | Should -Be 0 -Because $result.Log
        Get-Content "$($result.Dir)/writes" -Raw | Should -Not -Match '/connectors/'
        (Get-Content "$($result.Dir)/Monthly.json" -Raw | ConvertFrom-Json).properties.status | Should -Be 'Paused'
        Get-Content "$($result.Dir)/Monthly.headers" -Raw | Should -Match 'If-Match: "v1"'
    }

    It 'Installs only the Fabric MCP connector for a Fabric hub and uploads the query catalog' {
        $result = Invoke-Profile -Uri $fabric -Scenario fresh
        $result.Code | Should -Be 0 -Because $result.Log
        $writes = Get-Content "$($result.Dir)/writes" -Raw
        $writes | Should -Match 'POST .*/AgentMemory/upload'
        $writes | Should -Match 'PUT .*/connectors/finops-hub-fabric\?'
        $writes | Should -Not -Match 'finops-hub-kusto|/tools/data-freshness-check'
        $connector = (Get-Content "$($result.Dir)/connector.json" -Raw | ConvertFrom-Json).properties
        $connector.dataConnectorType | Should -BeExactly 'Mcp'
        $connector.extendedProperties.endpoint | Should -BeExactly $fabric
        (Get-Content "$($result.Dir)/policy.json" -Raw | ConvertFrom-Json).permissions.allow | Should -Not -Contain 'KustoClient'
    }

    It 'Stops on a concurrent schedule change instead of retrying an unconditional write' {
        $result = Invoke-Profile -Mode Native -Scenario conflict
        $result.Code | Should -Be 1
        $result.Log | Should -Match 'scheduledtasks/Monthly \(HTTP 412\)'
        @(Get-Content "$($result.Dir)/writes" | Where-Object { $_ -match '/scheduledtasks/Monthly' }).Count | Should -Be 1
    }

    It 'Rejects <Scenario> before writing any configuration' -ForEach @(
        @{ Scenario = 'missing token'; Expected = 'data-plane token' }
        @{ Scenario = 'Hub downgrade'; Expected = 'switch from FinOps hubs' }
        @{ Scenario = 'cluster change'; Expected = 'different FinOps hub cluster' }
        @{ Scenario = 'backend change'; Expected = 'change Hub backends' }
    ) {
        $adx = @{ name = 'finops-hub-kusto'; properties = @{ dataSource = $cluster } }
        $result = switch ($Scenario) {
            'missing token'  { Invoke-Profile -Scenario no-token }
            'Hub downgrade'  { Invoke-Profile -Mode Native -Connectors @($adx) }
            'cluster change' { Invoke-Profile -Uri 'https://other.eastus.kusto.windows.net/Hub' -Connectors @($adx) }
            'backend change' { Invoke-Profile -Uri $fabric -Connectors @($adx) }
        }
        $result.Code | Should -Be 1
        $result.Log | Should -Match $Expected
        Test-Path "$($result.Dir)/writes" | Should -BeFalse
    }
}
