# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

# Minimal recipes exercise installer guards independently of the shipped profile definitions.
Describe 'SRE Agent installer guards and policy ownership' {
    BeforeDiscovery {
        $script:canRun = (-not $IsWindows) -and (Get-Command bash -ErrorAction SilentlyContinue) -and (Get-Command jq -ErrorAction SilentlyContinue)
    }

    BeforeAll {
        $root = (Resolve-Path "$PSScriptRoot/../../../templates/sre-agent").Path
        $script:applyScript = "$root/bicep/apply-extras.sh"
        $script:binDir = (New-Item -ItemType Directory -Path "$TestDrive/bin").FullName

        function Write-TestStub([string]$Name, [string]$Code) {
            # Here-strings retain checkout line endings, including in the interpreter path.
            Set-Content -NoNewline -LiteralPath "$script:binDir/$Name" -Value $Code.Replace("`r`n", "`n")
        }

        Write-TestStub sleep "#!/bin/bash`nexit 0`n"
        Write-TestStub az @'
#!/bin/bash
echo "az $*" >> "$STUB_DIR/calls.log"
if [[ "$1 $2" == "account get-access-token" ]]; then
  [[ -f "$STUB_DIR/no-token" ]] && exit 1
  echo stub-token
  exit 0
fi
if [[ "$1" == rest ]]; then
  method=GET
  url=''
  while (( $# )); do
    case "$1" in
      -m|--method) method=$2; shift ;;
      --url) url=$2; shift ;;
    esac
    shift
  done
  if [[ "$method" != GET ]]; then
    printf '%s %s\n' "$method" "$url" >> "$STUB_DIR/mutations"
  fi
  case "$method $url" in
    'GET '*/connectors\?*) cat "$STUB_DIR/connectors.json"; exit ;;
    'GET '*/agents/agent\?*) cat "$STUB_DIR/agent.json"; exit ;;
    'PATCH '*/agents/agent\?*|'PUT '*/connectors/*) exit 0 ;;
  esac
fi
echo "Unexpected az call: $method $url" >> "$STUB_DIR/unexpected"
exit 97
'@
        Write-TestStub curl @'
#!/bin/bash
method=GET
url=''
body=''
headers=''
wfmt=''
dump=false
outfile=''
while (( $# )); do
  case "$1" in
    -X) method=$2; shift ;;
    -w) wfmt=$2; shift ;;
    -D-|-i) dump=true ;;
    -o) outfile=$2; shift ;;
    -H) headers+="$2"$'\n'; shift ;;
    -F) shift ;;
    --data|--data-raw|--data-binary)
      body=$2
      [[ "$body" != @* ]] || body=$(cat "${body:1}")
      shift ;;
    https://*) url=$1 ;;
  esac
  shift
done
echo "$method $url" >> "$STUB_DIR/calls.log"
if [[ "$method $url" == 'GET https://github.com/microsoft/finops-toolkit/releases/download/'* ]]; then
  cp "$STUB_DIR"/sre-agent-recipe-*.zip "$outfile"
  exit 0
fi
if [[ "$method" != GET ]]; then
  printf '%s %s\n' "$method" "$url" >> "$STUB_DIR/mutations"
fi
code=200
resp='{}'
etag=''
case "$method $url" in
  'GET '*/agent/settings/global)
    if [[ -f "$STUB_DIR/settings.json" ]]; then
      resp=$(cat "$STUB_DIR/settings.json")
      etag='"e1"'
    else
      code=404
    fi ;;
  'GET '*/extendedAgent/scheduledtasks/*)
    name="${url##*/}"
    if [[ -f "$STUB_DIR/tasks/$name.json" ]]; then
      resp=$(cat "$STUB_DIR/tasks/$name.json")
    else
      code=404
    fi ;;
  'GET '*/extendedAgent/scheduledtasks) resp=$(cat "$STUB_DIR/tasks-list.json") ;;
  'PUT '*/agent/settings/global|'PUT '*/extendedAgent/scheduledtasks/*)
    mkdir -p "$STUB_DIR/puts"
    n=$(find "$STUB_DIR/puts" -name '*.json' | wc -l | tr -d ' ')
    printf '%s' "$body" > "$STUB_DIR/puts/$n.json"
    printf '%s' "$url" > "$STUB_DIR/puts/$n.url"
    printf '%s' "$headers" > "$STUB_DIR/puts/$n.headers" ;;
  'POST '*/AgentMemory/upload\?triggerIndexing=true) ;;
  *)
    echo "Unexpected curl call: $method $url" >> "$STUB_DIR/unexpected"
    exit 97 ;;
esac
if $dump; then
  printf 'HTTP/2 %s\r\n' "$code"
  [[ -z "$etag" ]] || printf 'ETag: %s\r\n' "$etag"
  printf '\r\n'
fi
if [[ -n "$outfile" ]]; then
  printf '%s' "$resp" > "$outfile"
else
  printf '%s' "$resp"
fi
printf '%b' "${wfmt//%\{http_code\}/$code}"
'@
        & chmod +x "$script:binDir/az" "$script:binDir/curl" "$script:binDir/sleep"

        function Invoke-Apply {
            param(
                [hashtable]$Tags = @{},
                $Connectors = @(),
                $Settings = $null,
                [hashtable]$Tasks = @{},
                [hashtable]$Extras = @{},
                [hashtable]$Environment = @{},
                [switch]$NoToken,
                [switch]$Packaged
            )
            $dir = (New-Item -ItemType Directory -Path "$TestDrive/$([guid]::NewGuid())").FullName
            New-Item -ItemType Directory -Path "$dir/tasks" | Out-Null
            @{
                properties = @{ agentEndpoint = 'https://agent.test' }
                identity = @{ userAssignedIdentities = @{ '/uami/x' = @{} } }
                tags = $Tags
            } | ConvertTo-Json -Depth 20 | Set-Content "$dir/agent.json"
            @{ value = @($Connectors) } | ConvertTo-Json -Depth 20 | Set-Content "$dir/connectors.json"
            if ($null -ne $Settings) { $Settings | ConvertTo-Json -Depth 20 | Set-Content "$dir/settings.json" }
            foreach ($name in $Tasks.Keys) { $Tasks[$name] | ConvertTo-Json -Depth 20 | Set-Content "$dir/tasks/$name.json" }
            @{ value = @($Tasks.Keys | ForEach-Object { @{ name = $_ } }) } |
                ConvertTo-Json -Depth 20 | Set-Content "$dir/tasks-list.json"
            if ($NoToken) { Set-Content "$dir/no-token" 'x' }
            $Extras | ConvertTo-Json -Depth 20 | Set-Content "$dir/extras.json"
            if ($Packaged) {
                New-Item -ItemType Directory -Path "$dir/bicep" | Out-Null
                Copy-Item $script:applyScript "$dir/bicep/apply-extras.sh"
                Copy-Item "$dir/extras.json" "$dir/extras-native.json"
                Copy-Item "$dir/extras.json" "$dir/extras-hub.json"
                & "$root/../../scripts/Build-SreAgentRecipe.ps1" -DestDir $dir
                $release = Get-Content "$dir/recipe-release.json" -Raw | ConvertFrom-Json
            }

            $saved = @{}
            $vars = @{
                STUB_DIR = $dir
                PATH = "$script:binDir$([IO.Path]::PathSeparator)$env:PATH"
                costSourceMode = $null
                finopsHubClusterUri = $null
                GITHUB_PAT = $null
                ADO_PAT = $null
                ADO_USE_AAD = $null
                ADO_USE_MI = $null
                validateProfileOnly = $null
            }
            if ($Packaged) {
                $vars.recipeArchiveUri = $release.uri
                $vars.recipeArchiveSha256 = $release.sha256
                $vars.subscriptionId = 'sub'
                $vars.resourceGroupName = 'rg'
                $vars.agentName = 'agent'
            }
            foreach ($name in $Environment.Keys) { $vars[$name] = $Environment[$name] }
            foreach ($name in $vars.Keys) {
                $saved[$name] = [Environment]::GetEnvironmentVariable($name)
                [Environment]::SetEnvironmentVariable($name, $vars[$name])
            }
            try {
                if ($Packaged) {
                    Push-Location $dir
                    try {
                        $output = & bash "$root/bicep/apply-recipe.sh" 2>&1
                    } finally {
                        Pop-Location
                    }
                } else {
                    $output = & bash $script:applyScript sub rg agent "$dir/extras.json" 2>&1
                }
                $code = $LASTEXITCODE
            } finally {
                foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
            }
            Test-Path "$dir/unexpected" | Should -BeFalse -Because ((Get-Content "$dir/unexpected" -ErrorAction SilentlyContinue) -join "`n")
            $puts = @(Get-ChildItem "$dir/puts/*.json" -ErrorAction SilentlyContinue | Sort-Object { [int]$_.BaseName } | ForEach-Object {
                @{
                    Url = Get-Content ($_.FullName -replace '\.json$', '.url') -Raw
                    Body = Get-Content $_.FullName -Raw
                    Headers = Get-Content ($_.FullName -replace '\.json$', '.headers') -Raw
                }
            })
            [pscustomobject]@{ ExitCode = $code; Output = $output -join "`n"; Puts = $puts; Dir = $dir }
        }
    }

    Context 'Profile guards' -Skip:(-not $script:canRun) {
        It 'Rejects a Native downgrade detected by <Trigger> before any write' -ForEach @(
            @{ Trigger = 'profile tag' }
            @{ Trigger = 'cluster tag' }
            @{ Trigger = 'ADX connector' }
            @{ Trigger = 'Fabric connector' }
            @{ Trigger = 'Hub Teams connector' }
            @{ Trigger = 'health schedule' }
        ) {
            $parameters = @{
                Environment = @{ costSourceMode = 'Native' }
                Extras = @{ toolPermissions = @{ ask = @('deploy-budget') } }
            }
            switch ($Trigger) {
                'profile tag' { $parameters.Tags = @{ 'finops-toolkit-cost-source' = 'Hub' } }
                'cluster tag' { $parameters.Tags = @{ 'finops-toolkit-hub-cluster' = 'https://old.kusto.windows.net/Hub' } }
                'ADX connector' { $parameters.Connectors = @(@{ name = 'finops-hub-kusto' }) }
                'Fabric connector' { $parameters.Connectors = @(@{ name = 'finops-hub-fabric' }) }
                'Hub Teams connector' { $parameters.Connectors = @(@{ name = 'finops-hubs-teams' }) }
                'health schedule' { $parameters.Tasks = @{ HubsHealthCheck = @{ properties = @{ status = 'Paused' } } } }
            }
            $result = Invoke-Apply @parameters
            $result.ExitCode | Should -Be 1 -Because $result.Output
            $result.Output | Should -Match 'switch from FinOps hubs to Microsoft Cost Management'
            Test-Path "$($result.Dir)/mutations" | Should -BeFalse
        }

        It 'Rejects a different Hub cluster recorded in the tags during <Phase>' -ForEach @(
            @{ Phase = 'apply'; ValidateOnly = 'false' }
            @{ Phase = 'validation'; ValidateOnly = 'true' }
        ) {
            $result = Invoke-Apply -Tags @{
                'finops-toolkit-cost-source' = 'Hub'
                'finops-toolkit-hub-cluster' = 'https://old.eastus.kusto.windows.net/Hub'
            } -Environment @{ costSourceMode = 'Hub'; finopsHubClusterUri = 'https://new.eastus.kusto.windows.net/Hub'; validateProfileOnly = $ValidateOnly } -Packaged:($ValidateOnly -eq 'true') -Extras @{
                toolPermissions = @{ ask = @('deploy-budget') }
            }
            $result.ExitCode | Should -Be 1 -Because $result.Output
            $result.Output | Should -Match 'different FinOps hub cluster'
            Test-Path "$($result.Dir)/mutations" | Should -BeFalse
        }

        It 'Validates a Native-to-Hub upgrade without changing the agent or its profile' {
            $result = Invoke-Apply -Packaged -Tags @{ 'finops-toolkit-cost-source' = 'Native' } -Environment @{
                costSourceMode = 'Hub'
                finopsHubClusterUri = 'https://new.eastus.kusto.windows.net/Hub'
                validateProfileOnly = 'true'
            }
            $result.ExitCode | Should -Be 0 -Because $result.Output
            $result.Output | Should -Match 'Profile validation complete'
            Test-Path "$($result.Dir)/mutations" | Should -BeFalse
        }

        It 'Rejects Fabric-to-ADX validation before any profile writes' {
            $result = Invoke-Apply -Packaged -Connectors @(@{ name = 'finops-hub-fabric' }) -Environment @{
                costSourceMode = 'Hub'
                finopsHubClusterUri = 'https://new.eastus.kusto.windows.net/Hub'
                validateProfileOnly = 'true'
            }
            $result.ExitCode | Should -Be 1 -Because $result.Output
            $result.Output | Should -Match 'Deploy a new agent to change Hub backends'
            Test-Path "$($result.Dir)/mutations" | Should -BeFalse
        }

        It 'Accepts Fabric UUID case differences from <Source> during <Phase>: <Case>' -ForEach @(
            foreach ($phase in 'apply', 'validation') {
                @{ Phase = $phase; Source = 'tag'; Case = 'workspace' }
                @{ Phase = $phase; Source = 'connector'; Case = 'item' }
                @{ Phase = $phase; Source = 'tag'; Case = 'requested IDs' }
            }
        ) {
            $workspace = '11112222-bbbb-3333-cccc-4444dddd5555'
            $item = 'b1b1b1b1-cccc-dddd-eeee-f2f2f2f2f2f2'
            $uri = "https://api.fabric.microsoft.com/v1/mcp/dataPlane/workspaces/$workspace/items/$item/kqlEndpoint"
            $installed = switch ($Case) {
                'workspace' { $uri.Replace($workspace, $workspace.ToUpperInvariant()) }
                'item' { $uri.Replace($item, $item.ToUpperInvariant()) }
                default { $uri }
            }
            $requested = if ($Case -eq 'requested IDs') {
                $uri.Replace($workspace, $workspace.ToUpperInvariant()).Replace($item, $item.ToUpperInvariant())
            } else { $uri }
            $tags = @{ 'finops-toolkit-cost-source' = 'Hub' }
            $connectors = @()
            if ($Source -eq 'tag') {
                $tags['finops-toolkit-hub-cluster'] = $installed
            } else {
                $connectors = @(@{ name = 'finops-hub-fabric'; properties = @{ dataSource = $installed } })
            }
            $result = Invoke-Apply -Tags $tags -Connectors $connectors -Packaged:($Phase -eq 'validation') -Environment @{
                costSourceMode = 'Hub'; finopsHubClusterUri = $requested
                validateProfileOnly = ($Phase -eq 'validation').ToString().ToLowerInvariant()
            } -Extras @{
                tools = @(); toolOverrides = @(); subagents = @(); scheduledTasks = @()
                toolPermissions = @{ allow = @() }
            }
            $result.ExitCode | Should -Be 0 -Because $result.Output
            if ($Phase -eq 'validation') {
                $result.Output | Should -Match 'Profile validation complete'
                Test-Path "$($result.Dir)/mutations" | Should -BeFalse
            }
        }

        It 'Rejects a genuinely different Fabric <_> before any writes' -ForEach @('workspace', 'item') {
            $uri = 'https://api.fabric.microsoft.com/v1/mcp/dataPlane/workspaces/11112222-bbbb-3333-cccc-4444dddd5555/items/b1b1b1b1-cccc-dddd-eeee-f2f2f2f2f2f2/kqlEndpoint'
            $requested = if ($_ -eq 'workspace') { $uri.Replace('11112222', '99992222') } else { $uri.Replace('b1b1b1b1', 'c1c1c1c1') }
            $result = Invoke-Apply -Tags @{
                'finops-toolkit-cost-source' = 'Hub'; 'finops-toolkit-hub-cluster' = $uri
            } -Environment @{ costSourceMode = 'Hub'; finopsHubClusterUri = $requested } -Extras @{
                tools = @(); toolOverrides = @(); subagents = @(); scheduledTasks = @()
                toolPermissions = @{ allow = @() }
            }
            $result.ExitCode | Should -Be 1 -Because $result.Output
            $result.Output | Should -Match 'different FinOps hub cluster'
            Test-Path "$($result.Dir)/mutations" | Should -BeFalse
        }

        It 'Rejects altered Fabric path casing in <_> before any writes' -ForEach @('dataPlane', 'kqlEndpoint') {
            $uri = 'https://api.fabric.microsoft.com/v1/mcp/dataPlane/workspaces/11112222-bbbb-3333-cccc-4444dddd5555/items/b1b1b1b1-cccc-dddd-eeee-f2f2f2f2f2f2/kqlEndpoint'
            $result = Invoke-Apply -Environment @{
                costSourceMode = 'Hub'; finopsHubClusterUri = $uri.Replace($_, $_.ToLowerInvariant())
            }
            $result.ExitCode | Should -Be 1 -Because $result.Output
            $result.Output | Should -Match 'Invalid FinOps hub database URI'
            Test-Path "$($result.Dir)/mutations" | Should -BeFalse
        }

        It 'Accepts case differences in the same Hub cluster' {
            $result = Invoke-Apply -Tags @{
                'finops-toolkit-cost-source' = 'Hub'
                'finops-toolkit-hub-cluster' = 'https://Old.EastUS.kusto.windows.net/hub'
            } -Environment @{ costSourceMode = 'Hub'; finopsHubClusterUri = 'https://old.eastus.kusto.windows.net/Hub' }
            $result.ExitCode | Should -Be 0 -Because $result.Output
        }
    }

    Context 'Data-plane token' -Skip:(-not $script:canRun) {
        It 'Reports skipped items and makes no writes without a token' {
            $result = Invoke-Apply -NoToken -Extras @{
                toolPermissions = @{ ask = @('deploy-budget') }
                scheduledTasks = @(@{ metadata = @{ name = 'T1' }; spec = @{ name = 'T1'; schedule = '0 9 * * *'; prompt = 'p'; agent = 'a'; mode = 'Review' } })
            }
            $result.ExitCode | Should -Be 1 -Because $result.Output
            $result.Output | Should -Match 'toolPermissions'
            $result.Output | Should -Match 'scheduledTask/T1'
            $result.Puts.Count | Should -Be 0
        }
    }

    Context 'Tool permission ownership' -Skip:(-not $script:canRun) {
        It 'Keeps the saved allow, ask, and deny policy without merging recipe defaults' {
            $settings = @{ permissions = @{ allow = @('KeepAllow'); ask = @('keep-ask'); deny = @('keep-deny', 'deploy-budget') } }
            $result = Invoke-Apply -Settings $settings -Extras @{
                toolPermissions = @{ allow = @('RecipeAllow'); ask = @('deploy-budget', 'new-ask'); deny = @() }
            }
            $result.ExitCode | Should -Be 0 -Because $result.Output
            $result.Output | Should -Match 'Keeping existing tool permissions'
            $result.Puts.Count | Should -Be 0
            Get-Content "$($result.Dir)/calls.log" -Raw | Should -Match 'GET .*/agent/settings/global'
        }

        It 'Bootstraps recipe allow and ask entries when no policy exists' {
            $result = Invoke-Apply -Extras @{
                toolPermissions = @{ allow = @('RecipeAllow'); ask = @('deploy-budget'); deny = @() }
            }
            $result.ExitCode | Should -Be 0 -Because $result.Output
            $put = @($result.Puts | Where-Object { $_.Url -like '*/agent/settings/global' })
            $put.Count | Should -Be 1
            $put[0].Headers | Should -Match '(?m)^If-Match: \*$'
            $put[0].Headers | Should -Match '(?m)^If-None-Match: \*$'
            $permissions = ($put[0].Body | ConvertFrom-Json).permissions
            $permissions.allow | Should -Contain 'RecipeAllow'
            $permissions.ask | Should -Contain 'deploy-budget'
        }
    }

    Context 'Scheduled tasks' -Skip:(-not $script:canRun) {
        It 'Preserves an active task and starts a new task paused' {
            $result = Invoke-Apply -Tasks @{ Existing = @{ properties = @{ status = 'Active' } } } -Extras @{
                scheduledTasks = @(
                    @{ metadata = @{ name = 'Existing' }; spec = @{ name = 'Existing'; schedule = '0 9 * * *'; prompt = 'p'; agent = 'a'; mode = 'Review'; enabled = $false } }
                    @{ metadata = @{ name = 'Fresh' }; spec = @{ name = 'Fresh'; schedule = '0 9 * * *'; prompt = 'p'; agent = 'a'; mode = 'Review'; enabled = $false } }
                )
            }
            $result.ExitCode | Should -Be 0 -Because $result.Output
            $status = @{}
            foreach ($put in ($result.Puts | Where-Object { $_.Url -like '*/scheduledtasks/*' })) {
                $body = $put.Body | ConvertFrom-Json
                $status[$body.name] = $body.properties.status
            }
            $status.Existing | Should -Be 'Active'
            $status.Fresh | Should -Be 'Paused'
        }
    }
}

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
      if [[ "$scenario" == fail-connector && "$5" == */connectors/azure-resource-manager-mcp\?* ]]; then return 1; fi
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
    'PUT '*/extendedAgent/tools/*|'PUT '*/extendedAgent/agents/*)
      if [[ "$scenario" == fail-tool && "$url" == */tools/* ||
            "$scenario" == fail-subagent && "$url" == */agents/* ]]; then
        printf '{}\n500'
      else
        printf '{}\n200'
      fi ;;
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
            param($Mode = 'Hub', $Uri = $cluster, $Scenario = 'upgrade', $Tags = @{}, $Connectors = @(), [switch]$WithDependencies)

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
            if ($Uri -eq $fabric) {
                $extras.tools = @($recipe.tools | Where-Object { $_.metadata.name -eq 'data-freshness-check' })
            }
            if ($WithDependencies) {
                $extras.connectors = @($recipe.connectors | Where-Object { $_.name -eq 'azure-resource-manager-mcp' })
                $extras.tools = @($recipe.tools | Where-Object { $_.metadata.name -eq 'data-freshness-check' })
                $extras.subagents = @($recipe.subagents | Where-Object { $_.metadata.name -eq 'ftk-database-query' })
            }
            $extras | ConvertTo-Json -Depth 20 | Set-Content "$dir/extras.json"
            $log = & $bash -eu -c ($fixture.Replace("`r`n", "`n")) test $dir "$root/bicep/apply-extras.sh" $Mode $Uri $Scenario 2>&1
            @{ Code = $LASTEXITCODE; Log = $log -join "`n"; Dir = $dir }
        }
    }

    It 'Leaves Teams setup to the operator in <_>' -ForEach @('hub', 'native') {
        $recipe = Get-Content "$root/extras-$_.json" -Raw | ConvertFrom-Json -Depth 100
        $recipe.PSObject.Properties.Name | Should -Not -Contain 'connectorV2'
        $recipe.connectors.properties.dataConnectorType | Should -Not -Contain 'Teams'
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

    It 'Installs schedule dependencies before updating an active task' {
        $result = Invoke-Profile -WithDependencies -Tags @{ 'finops-toolkit-cost-source' = 'Native' }
        $result.Code | Should -Be 0 -Because $result.Log
        $writes = @(Get-Content "$($result.Dir)/writes")
        $schedule = [array]::IndexOf($writes, ($writes | Where-Object { $_ -match '/scheduledtasks/Monthly$' } | Select-Object -First 1))
        $schedule | Should -BeGreaterOrEqual 0
        foreach ($dependency in '/connectors/azure-resource-manager-mcp\?', '/tools/data-freshness-check$', '/agents/ftk-database-query$') {
            $index = [array]::IndexOf($writes, ($writes | Where-Object { $_ -match $dependency } | Select-Object -First 1))
            $index | Should -BeGreaterOrEqual 0
            $index | Should -BeLessThan $schedule
        }
        (Get-Content "$($result.Dir)/Monthly.json" -Raw | ConvertFrom-Json).properties.status | Should -Be 'Active'
    }

    It 'Leaves schedule definitions unchanged when <Scenario> installation fails' -ForEach @(
        @{ Scenario = 'fail-connector'; Endpoint = '/connectors/azure-resource-manager-mcp\?' }
        @{ Scenario = 'fail-tool'; Endpoint = '/tools/data-freshness-check$' }
        @{ Scenario = 'fail-subagent'; Endpoint = '/agents/ftk-database-query$' }
    ) {
        $result = Invoke-Profile -WithDependencies -Scenario $Scenario -Tags @{ 'finops-toolkit-cost-source' = 'Native' }
        $result.Code | Should -Be 1
        $writes = Get-Content "$($result.Dir)/writes" -Raw
        $writes | Should -Match $Endpoint.Replace('$', '(?=\r?$)')
        $writes | Should -Not -Match '/scheduledtasks/'
        $result.Log | Should -Match 'FAILED'
    }

    It 'Installs only the Fabric MCP connector and uploads the query catalog with <Case> UUIDs' -ForEach @(
        @{ Case = 'lowercase'; Uppercase = $false }
        @{ Case = 'uppercase'; Uppercase = $true }
    ) {
        $uri = if ($Uppercase) {
            $fabric.Replace('11112222-bbbb-3333-cccc-4444dddd5555', '11112222-BBBB-3333-CCCC-4444DDDD5555').
                Replace('b1b1b1b1-cccc-dddd-eeee-f2f2f2f2f2f2', 'B1B1B1B1-CCCC-DDDD-EEEE-F2F2F2F2F2F2')
        } else { $fabric }
        $result = Invoke-Profile -Uri $uri -Scenario fresh
        $result.Code | Should -Be 0 -Because $result.Log
        $writes = Get-Content "$($result.Dir)/writes" -Raw
        $writes | Should -Match 'POST .*/AgentMemory/upload'
        $writes | Should -Match 'PUT .*/connectors/finops-hub-fabric\?'
        $writes | Should -Not -Match 'finops-hub-kusto|/tools/data-freshness-check'
        $connector = (Get-Content "$($result.Dir)/connector.json" -Raw | ConvertFrom-Json).properties
        $connector.dataConnectorType | Should -BeExactly 'Mcp'
        $connector.dataSource | Should -BeExactly $uri
        $connector.extendedProperties.endpoint | Should -BeExactly $uri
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
