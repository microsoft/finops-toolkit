# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

Describe 'SRE Agent marketplace installation' {
    BeforeAll {
        function Invoke-MarketplaceRequest(
            $Failures = 1,
            $Message = "Plugin repo at subPath 'marketplaces/microsoft-agent-skills' has no commit hash available (status: NotStarted). Install cannot proceed without a deterministic source commit pin.",
            $Url = 'https://example.org/api/v2/plugins/marketplaces/microsoft-agent-skills/plugins/azure-agent-skills/install'
        )
        {
            $bash = if ($IsWindows) { Join-Path $env:ProgramFiles 'Git/bin/bash.exe' } else { (Get-Command bash -ErrorAction Stop).Source }
            $installer = Get-Content "$PSScriptRoot/../../../templates/sre-agent/bicep/apply-extras.sh" -Raw
            $request = [regex]::Match($installer, '(?ms)^dataplane_request\(\) \{.*?^\}').Value
            $fixture = @'
_dp_token() { echo mock; }
sleep() { :; }
curl() {
  if (( attempt > failures )); then
    printf 'installed\n200'
  else
    printf '{"success":false,"error":"%s","attempt":%s}\n400' "$message" "$attempt"
  fi
}
failures=$1
message=$2
dataplane_request POST "$3" 2>/dev/null
'@
            $scriptText = ($request + "`n" + $fixture).Replace("`r`n", "`n")
            & $bash -eu -c $scriptText test $Failures $Message $Url
        }
    }

    It 'Retries the rejected installation until the marketplace has a commit' {
        $result = Invoke-MarketplaceRequest -Failures 2
        $result | Should -BeExactly @('installed', '200')
    }

    It 'Returns the final rejection if the marketplace never starts' {
        $result = Invoke-MarketplaceRequest -Failures 100
        ($result[0] | ConvertFrom-Json).attempt | Should -Be 61
        $result[1] | Should -Be '400'
    }

    It 'Does not replay unrelated bad requests' {
        $result = Invoke-MarketplaceRequest -Message 'Invalid plugin'
        $result[1] | Should -Be '400'
        $result = Invoke-MarketplaceRequest -Url 'https://example.org/api/v2/plugins/install-direct'
        $result[1] | Should -Be '400'
    }
}

Describe 'Fabric eventhouse MCP' {
    It 'Routes the Hub queries through the database MCP endpoint without binding ADX tools' {
        $bash = if ($IsWindows) { Join-Path $env:ProgramFiles 'Git/bin/bash.exe' } else { (Get-Command bash -ErrorAction Stop).Source }
        $root = (Resolve-Path "$PSScriptRoot/../../../templates/sre-agent").Path
        $installer = Get-Content "$root/bicep/apply-extras.sh" -Raw
        $functions = [regex]::Match($installer, '(?ms)^canonical_hub_uri\(\) \{.*?^configure_fabric_recipe\(\) \{.*?^\}').Value
        $uri = 'https://api.fabric.microsoft.com/v1/mcp/dataPlane/workspaces/11112222-bbbb-3333-cccc-4444dddd5555/items/b1b1b1b1-cccc-dddd-eeee-f2f2f2f2f2f2/kqlEndpoint'
        $run = @'
FILE=$1
REQUESTED_CLUSTER=$(canonical_hub_uri "$2")
configure_fabric_recipe "$3"
'@
        $output = (Join-Path $TestDrive 'extras-fabric.json').Replace('\', '/')
        & $bash -eu -c (($functions + "`n" + $run).Replace("`r`n", "`n")) test "$root/extras-hub.json".Replace('\', '/') $uri $output
        $LASTEXITCODE | Should -Be 0
        $fabric = Get-Content $output -Raw | ConvertFrom-Json -Depth 100
        $hub = Get-Content "$root/extras-hub.json" -Raw | ConvertFrom-Json -Depth 100
        $connector = $fabric.connectors | Where-Object name -EQ 'finops-hub-fabric'
        $connector.properties.extendedProperties.endpoint | Should -BeExactly $uri
        $connector.properties.dataConnectorType | Should -BeExactly 'Mcp'
        $connector.properties.identity | Should -BeExactly 'system'
        $connector.properties.extendedProperties.armScope | Should -BeExactly 'https://api.fabric.microsoft.com/.default'
        $connector.properties.extendedProperties.selectedTools | Should -BeExactly @('executeQuery')
        $fabric.toolPermissions.allow | Should -Not -Contain 'KustoClient'
        $fabric.toolOverrides.name | Should -Not -Contain 'KustoClient'
        $fabric.tools.spec.type | Should -Not -Contain 'KustoTool'
        $fabric.scheduledTasks.spec.prompt -join "`n" | Should -Not -Match 'finops-hub-kusto'
        foreach ($agent in $hub.subagents)
        {
            $target = $fabric.subagents | Where-Object { $_.metadata.name -eq $agent.metadata.name }
            $queries = $hub.tools | Where-Object { $_.spec.type -eq 'KustoTool' -and $_.metadata.name -in $agent.spec.tools }
            if ($queries)
            {
                $target.spec.mcpTools | Should -Contain 'finops-hub-fabric_executeQuery'
                foreach ($query in $queries)
                {
                    $target.spec.tools | Should -Not -Contain $query.metadata.name
                    $fabric.knowledge[0].content.Contains($query.spec.query) | Should -BeTrue
                }
            }
            else
            {
                $target.spec.mcpTools | Should -Not -Contain 'finops-hub-fabric_executeQuery'
            }
        }
    }
}

Describe 'SRE Agent deployment artifacts' {
    BeforeAll {
        $root = (Resolve-Path "$PSScriptRoot/../../../templates/sre-agent").Path
        $script:bash = if ($IsWindows) { Join-Path $env:ProgramFiles 'Git/bin/bash.exe' } else { (Get-Command bash -ErrorAction Stop).Source }
        $script:preview = Get-Content "$root/../../../docs/deploy/sre-agent-preview.json" -Raw | ConvertFrom-Json -Depth 100
    }

    It 'Ships a Linux-compatible <_> script' -ForEach 'apply-recipe.sh', 'apply-extras.sh' {
        $path = "$root/bicep/$_".Replace('\', '/')
        (Get-Content $path -Raw) | Should -Not -Match "`r"
        & $script:bash -n $path
        $LASTEXITCODE | Should -Be 0
    }

    It 'Embeds the same recipe launcher in the preview validation and apply deployments' {
        $launcher = Get-Content "$root/bicep/apply-recipe.sh" -Raw
        $embedded = foreach ($module in $script:preview.resources.properties.template) {
            $module.variables.PSObject.Properties.Value | Where-Object { $_ -is [string] -and $_.StartsWith('#!/bin/bash') }
        }
        $embedded | Should -BeExactly @($launcher, $launcher, $launcher)
    }

    It 'Publishes the current portal form with outputs matching the deployment parameters' {
        $form = Get-Content "$root/createUiDefinition.json" -Raw | ConvertFrom-Json
        $published = Get-Content "$root/../../../docs/deploy/sre-agent-preview.ui.json" -Raw | ConvertFrom-Json
        ($published | ConvertTo-Json -Depth 100) | Should -BeExactly ($form | ConvertTo-Json -Depth 100)
        $outputs = $form.parameters.outputs.PSObject.Properties.Name
        foreach ($name in $outputs) {
            $script:preview.parameters.PSObject.Properties.Name | Should -Contain $name
        }
        foreach ($parameter in $script:preview.parameters.PSObject.Properties) {
            if ('defaultValue' -notin $parameter.Value.PSObject.Properties.Name) {
                $outputs | Should -Contain $parameter.Name
            }
        }
    }

    It 'Provides Hub replacements for Native schedules, tools, and subagents on upgrade' {
        $native = Get-Content "$root/extras-native.json" -Raw | ConvertFrom-Json -Depth 100
        $hub = Get-Content "$root/extras-hub.json" -Raw | ConvertFrom-Json -Depth 100
        foreach ($kind in 'scheduledTasks', 'tools', 'subagents') {
            foreach ($name in $native.$kind.metadata.name) {
                $hub.$kind.metadata.name | Should -Contain $name -Because "the installer updates $kind by name"
            }
        }
    }
}

Describe 'SRE Agent bulk deployments' {
    It 'Writes each target exactly once across Resource Graph pages: <Profile> <Tool>' -ForEach @(
        @{ Profile = 'native'; Tool = 'deploy-bulk-budgets' }
        @{ Profile = 'native'; Tool = 'deploy-bulk-anomaly-alerts' }
        @{ Profile = 'native'; Tool = 'suppress-advisor-recommendations' }
        @{ Profile = 'hub'; Tool = 'deploy-bulk-budgets' }
        @{ Profile = 'hub'; Tool = 'deploy-bulk-anomaly-alerts' }
        @{ Profile = 'hub'; Tool = 'suppress-advisor-recommendations' }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, re, sys
from unittest.mock import Mock
from urllib.parse import urlsplit
from uuid import UUID

with open(sys.argv[1], encoding="utf-8") as recipe:
    tools = json.load(recipe)["tools"]
code = next(t["spec"]["functionCode"] for t in tools if t["metadata"]["name"] == sys.argv[2])
advisor = sys.argv[2] == "suppress-advisor-recommendations"
key = "id" if advisor else "subscriptionId"
prefix = f"/subscriptions/{UUID(int=1)}/providers/Microsoft.Advisor/recommendations/" if advisor else ""
expected = [prefix + str(UUID(int=i)) for i in range(1, 2002)]

def graph(url, *, json, **kwargs):
    assert json["managementGroups"] == ["test-group"]
    skip = json["options"]["$skip"]
    size = json["options"]["$top"]
    assert 0 < size <= 1000 and skip == (http.post.call_count - 1) * size, "Paging did not advance"
    # Unordered results can change order between requests even for the same inventory.
    ordered = re.search(rf"\b(?:order|sort)\s+by\s+{key}\b", json["query"], re.I)
    ids = expected if ordered or not skip else expected[::-1]
    start = max(0, skip - 1)
    rows = [{key: target} for target in ids[start:start + size]]
    # A full overlapping page must not prevent traversal to the third page.
    if skip == size:
        rows[0][key] = rows[0][key].upper()
    return Mock(**{"json.return_value": {"data": rows}})

written = set()
def write(url, **kwargs):
    written.add(url.lower())
    return Mock(status_code=201)

def existing(url, **kwargs):
    status = 200 if sys.argv[2] == "deploy-bulk-anomaly-alerts" and url.lower() in written else 404
    return Mock(status_code=status)

sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.post.side_effect = graph
http.get.side_effect = existing
http.put.side_effect = write
scope = {}
exec(code, scope)
if advisor:
    result = scope["main"](management_group_id="test-group")
    targets = [urlsplit(call.args[0]).path.split("/suppressions/")[0] for call in http.put.call_args_list]
else:
    args = {"amount": "100", "contact_emails": "test@example.org"} if sys.argv[2] == "deploy-bulk-budgets" else {"email_recipients": "test@example.org"}
    result = scope["main"](management_group="test-group", **args)
    assert result["created_or_updated"] == len(expected), result.get("error")
    assert result["subscription_count"] == len(expected) and result["failed"] == 0, {
        key: result[key] for key in ("subscription_count", "created_or_updated", "failed")
    }
    assert http.get.call_count == len(expected), http.get.call_count
    targets = [call.args[0].split("/subscriptions/")[1].split("/")[0] for call in http.put.call_args_list]
assert sorted(targets) == expected, f"{len(targets)} writes, {len(set(t.lower() for t in targets))} distinct targets for {len(expected)} expected"
if advisor:
    assert result["found_count"] == result["suppressed_count"] == len(expected)
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-$Profile.json" $Tool 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent anomaly alert coverage' {
    It 'Reports coverage without claiming absence from unreadable lists: <Profile> <Case>' -ForEach @(
        foreach ($recipeProfile in 'hub', 'native') {
            foreach ($case in 'covered', 'none', 'email-only', 'disabled', 'expired', 'not-started', 'no-recipients', 'denied', 'bad-payload', 'bad-alert', 'bad-and-active',
                'second-page', 'failed-second-page', 'foreign-next-link', 'paging', 'long-names', 'slow-subscriptions', 'slow-pages',
                'invalid-input') {
                @{ Profile = $recipeProfile; Case = $case }
            }
        }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, sys
from datetime import datetime, timedelta, timezone
from unittest.mock import Mock
from uuid import UUID

case = sys.argv[2]
with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == "list-anomaly-alerts")

def stamp(hours):
    return (datetime.now(timezone.utc) + timedelta(hours=hours)).strftime("%Y-%m-%dT%H:%M:%S.1234567Z")

def rule(kind="InsightAlert", status="Enabled", start=-48, end=48, to=("owner@example.org",)):
    return {"name": "n" * 100, "kind": kind, "properties": {"status": status,
        "schedule": {"startDate": stamp(start), "endDate": stamp(end)}, "notification": {"to": list(to)}}}

subscriptions = [str(UUID(int=i)) for i in range(1, {"paging": 26, "slow-subscriptions": 4}.get(case, 2))]
clock = [0.0]

def get(url, **kwargs):
    if case.startswith("slow-"):
        clock[0] += 70
    assert kwargs["allow_redirects"] is False
    assert url.startswith("https://management.azure.com/subscriptions/")
    assert "/providers/microsoft.costmanagement/scheduledactions?" in url.lower()
    second = "skiptoken" in url
    actions, link, status = {
        "covered": [rule()],
        "email-only": [rule(kind="Email")],
        "disabled": [rule(status="Disabled")] * 3,
        "expired": [rule(end=-1)],
        "not-started": [rule(start=1)],
        "no-recipients": [rule(to=())],
        "bad-alert": [{"kind": "InsightAlert"}],
        "bad-and-active": [{"kind": "InsightAlert"}, rule()],
        "bad-payload": None,
        "paging": [rule(status="Disabled")] * 2,
        "long-names": [dict(rule(status="Disabled"), name="\u8cbb" * 64)] * 2,
    }.get(case, []), None, 403 if case == "denied" else 200
    if case == "slow-pages":
        link = url + "&$skiptoken=next"
    if case in ("second-page", "failed-second-page") and not second:
        link = url.replace("Microsoft.CostManagement/scheduledActions", "microsoft.costmanagement/scheduledactions") + "&$skiptoken=next"
    if case == "foreign-next-link":
        link = url.replace(subscriptions[0], str(UUID(int=99))) + "&$skiptoken=next"
    if case == "second-page" and second:
        actions = [rule()]
    if case == "failed-second-page" and second:
        status = 429
    return Mock(status_code=status, **{"json.return_value": {"value": actions, "nextLink": link}})

sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.get.side_effect = get
scope = {}
exec(code, scope)
if case.startswith("slow-"):
    import time
    time.monotonic = lambda: clock[0]

if case == "invalid-input":
    for args in ({}, {"subscription_ids": "not-a-subscription"}, {"subscription_ids": subscriptions[0], "offset": 1},
            {"subscription_ids": subscriptions[0], "offset": "x"}):
        assert "error" in scope["main"](**args), args
    assert not http.get.called
    sys.exit()

rows, offset, calls = [], 0, 0
ids = ", ".join(subscriptions + [subscriptions[0].upper()])
while offset is not None:
    calls += 1
    started = clock[0]
    text = scope["main"](subscription_ids=ids, offset=offset)
    assert clock[0] - started <= 210, clock[0] - started
    assert len(text) < 900, len(text)
    result = json.loads(text)
    assert result["total"] == len(subscriptions) and result["subscriptions"], result
    rows += result["subscriptions"]
    offset = result.get("next_offset")
assert [row["subscription_id"] for row in rows] == subscriptions, rows
assert not (http.put.called or http.post.called or http.delete.called or http.patch.called)
expected = {"covered": "covered", "bad-and-active": "covered", "second-page": "covered", "none": "missing", "email-only": "missing",
    "disabled": "inactive", "expired": "inactive", "not-started": "inactive", "no-recipients": "inactive", "paging": "inactive",
    "long-names": "inactive", "slow-subscriptions": "missing"}.get(case, "unverified")
if case == "long-names":
    assert rows[0]["alert_count"] == 2 and "alerts" not in rows[0], rows
if case == "slow-subscriptions":
    assert calls == 2, calls
assert {row["coverage"] for row in rows} == {expected}, rows
assert "owner@example.org" not in json.dumps(rows)
if case == "disabled":
    assert rows[0]["alert_count"] == 3 and len(rows[0]["alerts"]) == 2, rows
if case in ("denied", "failed-second-page"):
    assert rows[0]["status_code"] == (403 if case == "denied" else 429), rows
if case == "foreign-next-link":
    assert http.get.call_count == 1
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-$Profile.json" $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent Resource Graph result formatting' {
    It 'Preserves object rows on every provider request: <Profile> <Case>' -ForEach @(
        @{ Profile = 'native'; Case = 'objects' }
        @{ Profile = 'native'; Case = 'empty' }
        @{ Profile = 'native'; Case = 'provider-page' }
        @{ Profile = 'native'; Case = 'continuation' }
        @{ Profile = 'hub'; Case = 'objects' }
        @{ Profile = 'hub'; Case = 'empty' }
        @{ Profile = 'hub'; Case = 'provider-page' }
        @{ Profile = 'hub'; Case = 'continuation' }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, sys
from unittest.mock import Mock

profile, case = sys.argv[2:4]
with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == "resource-graph-query")

def graph(url, *, json, **kwargs):
    options = json.get("options", {})
    token = options.get("$skipToken")
    rows = [] if case == "empty" else [{"name": "vm-b" if token else "vm-a", "type": "virtualMachines"}]
    data = rows if options.get("resultFormat") == "objectArray" else {
        "columns": [{"name": "name", "type": "string"}, {"name": "type", "type": "string"}],
        "rows": [list(row.values()) for row in rows],
    }
    payload = {"data": data, "count": len(rows), "totalRecords": len(rows)}
    if case == "provider-page" and not token:
        payload["$skipToken"] = "next"
    return Mock(**{"json.return_value": payload})

sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.post.side_effect = graph
scope = {}
exec(code, scope)
args = {"query": "Resources | project name, type", "subscription_ids": ["aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"]}
if case == "continuation":
    args["continuation_token"] = "resume"

def invoke(**kwargs):
    result = scope["main"](**kwargs)
    return json.loads(result) if isinstance(result, str) else result

result = invoke(**args)
assert not result["errors"], result
assert result["count"] == len(result["rows"]), result
rows = result["rows"]
if case == "provider-page" and profile == "hub":
    assert result["continuation_token"] == "next", result
    result = invoke(**args, continuation_token=result["continuation_token"])
    assert not result["errors"] and result["count"] == len(result["rows"]), result
    rows += result["rows"]
expected = [] if case == "empty" else [{"name": "vm-b" if case == "continuation" else "vm-a", "type": "virtualMachines"}]
if case == "provider-page":
    expected.append({"name": "vm-b", "type": "virtualMachines"})
assert rows == expected, rows
tokens = [call.kwargs["json"].get("options", {}).get("$skipToken") for call in http.post.call_args_list]
assert tokens == ([None, "next"] if case == "provider-page" else ["resume"] if case == "continuation" else [None]), tokens
assert all(call.kwargs["json"]["options"]["resultFormat"] == "objectArray" for call in http.post.call_args_list)
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-$Profile.json" $Profile $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent non-compute quota scopes' {
    It 'Preserves regional counts and subscription-wide controls: <Profile> <Case>' -ForEach @(
        foreach ($recipeProfile in 'hub', 'native') {
            foreach ($case in 'multi-region', 'selected-region', 'named-region', 'zero-region', 'warning', 'table', 'missing-region', 'graph-failed', 'locations-failed', 'empty') {
                @{ Profile = $recipeProfile; Case = $case }
            }
        }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, re, sys
from unittest.mock import Mock
from urllib.parse import urlsplit

profile, case = sys.argv[2:4]
with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == "non-compute-quotas")
regions = ["eastus", "westus", "northeurope"]
sql, bus = "microsoft.sql/servers", "microsoft.servicebus/namespaces"
app, vault = "microsoft.web/serverfarms", "microsoft.keyvault/vaults"
inventory = [
    {"type": kind, "location": region, "current_count": count}
    for region in regions
    for kind, count in ((sql, 150), (bus, 600), (app, 200), (vault, 1000))
]
if case in ("warning", "named-region"):
    for row in inventory:
        if row["location"] == "eastus" and row["type"] in (sql, bus):
            row["current_count"] = 200 if row["type"] == sql else 800
if case == "missing-region":
    inventory[0]["location"] = ""

def get(url, **kwargs):
    path = urlsplit(url).path
    if path == "/subscriptions/test/locations":
        if case == "locations-failed":
            raise RuntimeError("Location enumeration unavailable")
        payload = {"value": [] if case == "empty" else [{"name": region} for region in regions]}
    elif "/Microsoft.Storage/locations/" in path:
        if case == "named-region":
            assert "/locations/eastus/usages" in path, path
        payload = {"value": [{"name": {"value": "StorageAccounts"}, "currentValue": 2, "limit": 250}]}
    elif "/Microsoft.Network/locations/" in path:
        if case == "named-region":
            assert "/locations/eastus/usages" in path, path
        payload = {"value": [{"name": {"value": "NetworkWatchers"}, "currentValue": 1, "limit": 1}]}
    else:
        raise AssertionError(f"Unexpected endpoint: {path}")
    return Mock(**{"json.return_value": payload})

def graph(url, *, json, **kwargs):
    assert urlsplit(url).path == "/providers/Microsoft.ResourceGraph/resources"
    assert json["subscriptions"] == ["test"]
    if case == "graph-failed":
        raise RuntimeError("Resource Graph unavailable")
    rows = [] if case == "empty" else inventory
    if not re.search(r"\bsummarize\b[^\n]*\bby\b[^\n]*\blocation\b", json["query"], re.I):
        totals = {}
        for row in rows:
            totals[row["type"]] = totals.get(row["type"], 0) + row["current_count"]
        rows = [{"type": kind, "current_count": count} for kind, count in totals.items()]
    # Offset pages re-run ARG, whose aggregate rows have no guaranteed order.
    if http.post.call_count % 2 == 0:
        rows = rows[::-1]
    data = rows
    if case == "table":
        columns = ["type", "location", "current_count"]
        data = {"columns": [{"name": name} for name in columns],
                "rows": [[row.get(name) for name in columns] for row in rows]}
    return Mock(**{"json.return_value": {"data": data}})

sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.get.side_effect = get
http.post.side_effect = graph
scope = {}
exec(code, scope)
args = {"subscription_id": "test", "include_zero_usage": True}
if case in ("selected-region", "zero-region"):
    args["location"] = "WestUS" if case == "selected-region" else "centralus"
elif case == "named-region":
    args["location"] = "East US"

quotas, pages = [], []
while True:
    result = scope["main"](**args)
    if isinstance(result, str):
        assert len(result) < 880, result
        result = json.loads(result)
    assert "error" not in result, result
    pages.append(result)
    if profile == "hub":
        quotas = result["quotas"]
    else:
        for row in result["quotas"]:
            provider = result["summary"]["providers_checked"][row[0]]
            quotas.append({"service_name": provider, "current": row[2], "limit": row[3],
                           "location": row[6] if len(row) > 6 else "subscription",
                           "flag": row[5] if len(row) > 5 else None})
    if "next_offset" not in result:
        break
    assert result["next_offset"] > args.get("offset", -1) and len(pages) < 30, result
    args["offset"] = result["next_offset"]

expected_regions = ["westus"] if case == "selected-region" else ["eastus"] if case == "named-region" else ["centralus"] if case == "zero-region" else ["unknown"] if case == "empty" else sorted(regions)
fallback = {name: [q for q in quotas if q["service_name"] == name]
            for name in ("SQL servers", "Service Bus namespaces", "App Service plans", "Key Vault vaults")}
for name, kind, limit, count in (("SQL servers", sql, 250, 150), ("Service Bus namespaces", bus, 1000, 600)):
    rows = fallback[name]
    assert [q["location"] for q in rows] == expected_regions, (name, rows)
    for quota in rows:
        expected = None if case in ("graph-failed", "empty") or (case == "missing-region" and kind == sql) else 0 if case == "zero-region" else count
        if case in ("warning", "named-region") and quota["location"] == "eastus":
            expected = 200 if kind == sql else 800
        assert quota["current"] == expected and quota["limit"] == limit, quota
        if profile == "hub":
            assert quota["scope"] == "regional", quota
            assert quota["utilization_pct"] == (None if expected is None else expected / limit * 100), quota
            assert "estimated regional limit" in quota["quota_name"], quota
        elif expected is None:
            assert quota["flag"] == "unknown_read_error", quota
for name, total in (("App Service plans", 600), ("Key Vault vaults", 3000)):
    rows = fallback[name]
    assert len(rows) == 1 and rows[0]["location"] == "subscription", rows
    assert rows[0]["current"] == (None if case == "graph-failed" else 0 if case == "empty" else total), rows
    if name == "App Service plans":
        assert rows[0]["limit"] is None, rows
        if profile == "hub":
            assert rows[0]["utilization_pct"] is None and rows[0]["limit_type"] == "unknown" and not rows[0]["at_risk"], rows
        else:
            assert rows[0]["flag"] == ("unknown_read_error" if case == "graph-failed" else "no_comparable_limit"), rows
if case not in ("locations-failed", "empty"):
    for service, current in (("Storage", 2), ("Network", 1)):
        rows = [q for q in quotas if q["service_name"] == service]
        assert len(rows) == len(expected_regions) and all(q["current"] == current for q in rows), rows
if case == "missing-region":
    errors = [error for page in pages for error in page.get("errors", [])]
    assert errors, pages
    assert all(error["service_name"] == "SQL servers" for error in errors), errors
expected_risk = 2 if case in ("warning", "named-region") else 0
if profile == "hub":
    assert result["at_risk_count"] == expected_risk, result
    assert result["suppressed_count"] == (0 if case in ("locations-failed", "empty") else len(expected_regions)), result
    if case in ("missing-region", "graph-failed", "locations-failed", "empty"):
        assert result["errors"], result
else:
    assert result["summary"]["warning_count_ge_80pct"] == expected_risk, result
    assert result["summary"]["critical_count_ge_95pct"] == 0, result
    assert result["summary"]["total_checked"] == len(quotas), (result, quotas)
    if case in ("multi-region", "table"):
        assert len(pages) > 1, pages
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-$Profile.json" $Profile $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent provider quota usage evidence' {
    It 'Preserves unknown usage and valid sibling readings: <Profile> <Tool> <Case>' -ForEach @(
        foreach ($recipeProfile in 'hub', 'native') {
            foreach ($tool in 'non-compute-quotas', 'vm-quota-usage') {
                foreach ($case in 'missing', 'null', 'invalid', 'nonfinite', 'boolean', 'overflow', 'zero', 'active', 'numeric-string', 'alias') {
                    @{ Profile = $recipeProfile; Tool = $tool; Case = $case }
                }
            }
        }
        @{ Profile = 'native'; Tool = 'vm-quota-usage'; Case = 'pressure' }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, sys
from unittest.mock import Mock
from urllib.parse import urlsplit

profile, tool, case = sys.argv[2:5]
with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == tool)
unknown = case in ("missing", "null", "invalid", "nonfinite", "boolean", "overflow", "pressure")
values = {"null": None, "invalid": "unavailable", "nonfinite": "NaN", "boolean": False,
          "overflow": 10**400, "zero": 0, "active": 85, "numeric-string": "0", "alias": 3}
expected = None if unknown else float(values[case])

def reading(name, current, limit=100):
    return {"name": {"value": name}, "currentValue": current, "limit": limit}

def incomplete(name):
    row = reading(name, None)
    if case in ("missing", "pressure"):
        row.pop("currentValue")
    elif case == "alias":
        row.pop("currentValue")
        row["current_value"] = values[case]
    else:
        row["currentValue"] = values[case]
    return row

unknown_names = [f"NC{i}" for i in range(12)] if case == "pressure" else ["NC"]
def get(url, **kwargs):
    path = urlsplit(url).path
    if "/Microsoft.Compute/locations/eastus/usages" in path:
        rows = [incomplete(f"Standard {name} Family vCPUs") for name in unknown_names]
        if case == "null":
            rows[0]["limit"] = 0
        rows += [reading("Standard Dv5 Family vCPUs", 85), reading("Standard ND Family vCPUs", 0, 0)]
        if case == "pressure":
            rows.append(reading("Standard NV Family vCPUs", 0))
    elif "/Microsoft.Storage/locations/eastus/usages" in path:
        rows = [incomplete("StorageAccounts"), reading("HealthyStorage", 85), reading("UnusedStorage", 0)]
    elif "/Microsoft.Network/locations/eastus/usages" in path:
        rows = [incomplete("PublicIPAddresses"), reading("NetworkWatchers", 1, 1), reading("UnusedNetwork", 0)]
    else:
        raise AssertionError(f"Unexpected endpoint: {path}")
    return Mock(**{"json.return_value": {"value": rows}})

sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.get.side_effect = get
http.post.return_value = Mock(**{"json.return_value": {"data": []}})
scope = {}
exec(code, scope)

for include_zero in ([False, True] if profile == "native" else [True]):
    args = {"subscription_id": "test", "location": "eastus", "include_zero_usage": include_zero}
    quotas, pages = [], []
    while True:
        result = scope["main"](**args)
        if isinstance(result, str):
            if tool == "non-compute-quotas" or not include_zero:
                assert len(result) < 880, result
            result = json.loads(result, parse_constant=lambda value: (_ for _ in ()).throw(AssertionError(value)))
        assert "error" not in result, result
        pages.append(result)
        if profile == "hub":
            quotas += result["quotas"]
        elif tool == "vm-quota-usage":
            quotas += [dict(zip(result["quota_columns"], row)) for row in result["quotas"]]
        else:
            providers = result["summary"]["providers_checked"]
            quotas += [{"service_name": providers[row[0]], "name": row[1], "current": row[2],
                        **({"utilization_pct": row[4]} if len(row) > 4 else {}),
                        "flag": row[5] if len(row) > 5 else None}
                       for row in result["quotas"]]
        if "next_offset" not in result:
            break
        assert result["next_offset"] > args.get("offset", -1) and len(pages) < 50, result
        args["offset"] = result["next_offset"]

    if tool == "vm-quota-usage":
        if profile == "hub":
            by_name = {row["name"].removeprefix("Standard ").removesuffix(" Family vCPUs"): row for row in quotas}
        else:
            by_name = {row["name"]: row for row in quotas}
        targets = unknown_names
        assert "Dv5" in by_name and float(by_name["Dv5"]["current"]) == 85, quotas
        if profile == "hub" or include_zero:
            assert by_name["ND"]["current"] == 0, quotas
        if profile == "native":
            summary = result["summary"]
            assert summary["total_families"] == len(targets) + 2 + int(case == "pressure"), result
            assert summary["active_count"] == 1 + int(not unknown and expected > 0), result
            assert summary["warning_count_ge_80pct"] == 1 + int(case == "active"), result
            assert summary["critical_count_ge_95pct"] == 0, result
            omitted = 1 + int(case == "pressure") + int(not unknown and expected == 0)
            assert summary["zero_usage_omitted_count"] == (0 if include_zero else omitted), result
            for page in pages:
                gpu = page["gpu_and_key_zero_families"]
                assert gpu["zero_limit_gpu_families"] == ["ND"], page
                assert ("NC" in gpu) == (not unknown and expected == 0), page
                if case == "pressure":
                    assert gpu["NV"] == "0/100", page
        else:
            assert result["warning_count"] == 1 + int(case == "active"), result
            assert result["critical_count"] == 0, result
    else:
        by_name = {row["name"]: row for row in quotas}
        targets = ["StorageAccounts", "PublicIPAddresses"]
        assert by_name["HealthyStorage"]["current"] == 85, quotas
        assert by_name["NetworkWatchers"]["current"] == 1, quotas
        if profile == "hub":
            assert result["at_risk_count"] == 1 + 2 * int(case == "active"), result
            assert result["suppressed_count"] == 1, result
        else:
            assert result["summary"]["warning_count_ge_80pct"] == 1 + 2 * int(case == "active"), result
            assert result["summary"]["critical_count_ge_95pct"] == 0, result

    for name in targets:
        if profile == "native" and not include_zero and expected == 0 and not unknown:
            assert name not in by_name, (name, quotas)
            continue
        assert name in by_name, (name, quotas)
        row = by_name[name]
        if unknown:
            assert row["current"] is None, row
            if "utilization_pct" in row:
                assert row["utilization_pct"] is None, row
            if tool == "non-compute-quotas" and profile == "native":
                assert row["flag"] == "unknown_read_error", row
        else:
            assert float(row["current"]) == expected, row
            if "utilization_pct" in row:
                assert row["utilization_pct"] == expected, row

    for page in pages:
        errors = page.get("errors", [])
        if unknown:
            assert errors or page.get("metadata_omitted", {}).get("errors") == len(targets), page
            if errors:
                assert len(errors) == len(targets), errors
                assert all(error["location"] == "eastus" and "usage" in error["error"].lower() for error in errors), errors
        else:
            assert not errors, page
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-$Profile.json" $Profile $Tool $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent provider quota usage paging' {
    It 'Reads later usage pages and reports incomplete lists: <Profile> <Tool> <Case>' -ForEach @(
        foreach ($recipeProfile in 'hub', 'native') {
            foreach ($tool in 'non-compute-quotas', 'vm-quota-usage') {
                foreach ($case in 'complete', 'later-page-failed', 'foreign-next-link') {
                    @{ Profile = $recipeProfile; Tool = $tool; Case = $case }
                }
            }
        }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, sys
from unittest.mock import Mock

tool, case = sys.argv[2:4]
with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == tool)

def get(url, **kwargs):
    assert url.startswith("https://management.azure.com/"), url
    later = "skiptoken" in url
    provider = "Compute" if "Microsoft.Compute" in url else "Network" if "Microsoft.Network" in url else "Storage"
    if later and case == "later-page-failed":
        raise RuntimeError("429 Client Error: Too Many Requests for url: " + url + "x" * 600)
    name = f"{provider}Later" if later else f"{provider}First"
    link = None
    if not later:
        link = url + "&$skiptoken=next" if case != "foreign-next-link" else "https://example.org/usages?$skiptoken=next"
    return Mock(**{"json.return_value": {"value": [{"name": {"value": name}, "currentValue": 99 if later else 1, "limit": 100}], "nextLink": link}})

sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.get.side_effect = get
http.post.return_value = Mock(**{"json.return_value": {"data": []}})
scope = {}
exec(code, scope)
result = scope["main"](subscription_id="test", location="eastus")
if isinstance(result, str):
    result = json.loads(result)
assert "next_offset" not in result, result
text = json.dumps(result)
providers = ["Compute"] if tool == "vm-quota-usage" else ["Storage", "Network"]
for provider in providers:
    assert f"{provider}First" in text, result
    assert (f"{provider}Later" in text) == (case == "complete"), result
errors = result.get("errors", [])
if case == "complete":
    assert not errors and "metadata_omitted" not in result, result
else:
    assert len(errors) == len(providers), result
    assert all("incomplete" in error["error"] for error in errors), errors
    if case == "later-page-failed":
        assert all(error["error"].endswith("429 Client Error: Too Many Requests") for error in errors), errors
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-$Profile.json" $Tool $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent database quota usage paging' {
    It 'Reads later SQL Managed Instance usage pages: <Profile> <Case>' -ForEach @(
        foreach ($recipeProfile in 'hub', 'native') {
            foreach ($case in 'complete', 'later-page-failed') {
                @{ Profile = $recipeProfile; Case = $case }
            }
        }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, sys
from unittest.mock import Mock

case = sys.argv[2]
with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == "db-service-quotas")

def get(url, **kwargs):
    later = "skiptoken" in url
    link = None
    if "/usages" not in url:
        rows = [{"name": "eastus", "availabilityZoneMappings": []}]
    else:
        name = "ManagedInstanceVCoreQuota" + ("Later" if later else "First")
        rows = [{"name": name, "properties": {"currentValue": 99 if later else 1, "limit": 100}}]
        link = None if later else url + "&$skiptoken=next"
    status = 429 if later and case == "later-page-failed" else 200
    return Mock(status_code=status, text="Too Many Requests", reason="Too Many Requests",
                **{"json.return_value": {"value": rows, "nextLink": link}})

sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.get.side_effect = get
scope = {}
exec(code, scope)
result = scope["main"](subscription_id="test", location="eastus", services="SQLMI")
if isinstance(result, str):
    result = json.loads(result)
metrics = [row["metric"] for row in result["quotas"]]
errors = result.get("errors", [])
if case == "complete":
    assert sorted(metrics) == ["ManagedInstanceVCoreQuotaFirst", "ManagedInstanceVCoreQuotaLater"], result
    assert not errors, result
else:
    assert [(error["service"], error["status_code"]) for error in errors] == [("SQL MI", 429)], result
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-$Profile.json" $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent database quota usage evidence' {
    It 'Retains unknown database usage without counting it as zero: <Profile> <Service> <Case>' -ForEach @(
        foreach ($recipeProfile in 'hub', 'native') {
            foreach ($service in 'SQLMI', 'POSTGRESQL') {
                $cases = @('missing', 'null', 'invalid', 'boolean', 'nonfinite', 'overflow',
                    'zero', 'active', 'string-zero', 'string-active', 'string-decimal')
                foreach ($case in $cases) {
                    @{ Profile = $recipeProfile; Service = $service; Case = $case }
                }
            }
        }
        @{ Profile = 'native'; Service = 'SQLMI'; Case = 'pressure' }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, sys
from unittest.mock import Mock
from urllib.parse import urlsplit

profile, service, case = sys.argv[2:5]
with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == "db-service-quotas")
unknown = case not in ("zero", "active", "string-zero", "string-active", "string-decimal")
values = {"null": None, "invalid": "unavailable", "boolean": False, "nonfinite": "NaN",
          "overflow": 10**400, "zero": 0, "active": 85,
          "string-zero": "0", "string-active": "85", "string-decimal": "85.5"}
expected = None if unknown else float(values[case])
prefix = "ManagedInstanceVCoreQuota" if service == "SQLMI" else "vCores"
targets = [prefix + str(i) for i in range(12 if case == "pressure" else 1)]

def reading(name, value):
    fields = {"currentValue": value, "limit": 100, "unit": "Count"}
    return {"name": name, "properties": fields} if service == "SQLMI" else {"name": name, **fields}

def get(url, **kwargs):
    path = urlsplit(url).path
    if path == "/subscriptions/test/locations":
        payload = {"value": [{"name": "eastus", "availabilityZoneMappings": []}]}
    elif path.endswith("/capabilities"):
        payload = {"properties": {"status": "Available"}, "value": [{
            "name": "FlexibleServerCapabilities", "properties": {"restricted": "Disabled"},
        }]}
    elif path.endswith("/usages"):
        rows = []
        for name in targets:
            row = reading(name, values.get(case))
            if case in ("missing", "pressure"):
                (row["properties"] if service == "SQLMI" else row).pop("currentValue")
            rows.append(row)
        rows += [reading(prefix + "Healthy", 85), reading(prefix + "Unused", 0.0)]
        payload = {"value": rows}
    else:
        raise AssertionError(f"Unexpected endpoint: {path}")
    return Mock(status_code=200, **{"json.return_value": payload})

def reject_nonfinite(value):
    raise AssertionError(f"Invalid JSON numeric constant: {value}")

sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.get.side_effect = get
scope = {}
exec(code, scope)
for include_zero in ([False, True] if profile == "native" else [True]):
    args = {"subscription_id": "test", "location": "eastus", "services": service,
            "include_zero_usage": include_zero}
    quotas, pages = [], []
    while True:
        result = scope["main"](**args)
        if isinstance(result, str):
            if not include_zero:
                assert len(result) < 880, result
            result = json.loads(result, parse_constant=reject_nonfinite)
        assert "error" not in result and not result.get("errors"), result
        pages.append(result)
        quotas += result["quotas"]
        if "next_offset" not in result:
            break
        assert result["next_offset"] > args.get("offset", -1) and len(pages) < 20, result
        args["offset"] = result["next_offset"]
    by_name = {row["metric"]: row for row in quotas}
    assert by_name[prefix + "Healthy"]["current_value"] == 85, quotas
    assert by_name[prefix + "Healthy"]["utilization_pct"] == 85, quotas
    if profile == "hub" or include_zero:
        assert by_name[prefix + "Unused"]["current_value"] == 0, quotas
        assert type(by_name[prefix + "Unused"]["current_value"]) is float, quotas
    else:
        assert prefix + "Unused" not in by_name, quotas
    for name in targets:
        if profile == "native" and not include_zero and expected == 0 and not unknown:
            assert name not in by_name, quotas
            continue
        row = by_name[name]
        assert row["current_value"] == (values[case] if profile == "hub" and case.startswith("string-") else expected), row
        assert row["utilization_pct"] == (None if unknown else expected), row
        if not unknown:
            assert isinstance(row["current_value"], str if profile == "hub" and case.startswith("string-") else (int, float)), row
            if case in ("zero", "active"):
                assert isinstance(row["current_value"], int), row
        if unknown:
            assert row["flag"] == "unknown_read_error", row
            if profile == "hub":
                assert row["available"] is None and row["limit"] == 100, row
    if profile == "native":
        assert result["summary"]["total_checked"] == len(targets) + 2, result
        assert result["summary"]["zero_usage_count"] == 1 + int(case in ("zero", "string-zero")), result
        assert result["summary"]["warning_count_ge_80pct"] == 1 + int(case in ("active", "string-active", "string-decimal")), result
        assert result["summary"]["critical_count_ge_95pct"] == 0, result
        if case == "pressure" and not include_zero:
            assert len(pages) > 1, pages
    else:
        assert result["at_risk_count"] == 1 + int(case in ("active", "string-active", "string-decimal")), result
    assert http.get.call_count % 3 == 0, http.get.call_args_list
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-$Profile.json" $Profile $Service $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent provider quota limit evidence' {
    It 'Distinguishes unknown limits from verified zero limits: <Profile> <Tool> <Case>' -ForEach @(
        foreach ($recipeProfile in 'hub', 'native') {
            foreach ($tool in 'non-compute-quotas', 'vm-quota-usage') {
                foreach ($case in 'missing', 'null', 'invalid', 'boolean', 'nonfinite', 'overflow',
                    'zero', 'numeric-string', 'string-zero', 'positive') {
                    @{ Profile = $recipeProfile; Tool = $tool; Case = $case }
                }
            }
        }
        foreach ($tool in 'non-compute-quotas', 'vm-quota-usage') {
            @{ Profile = 'native'; Tool = $tool; Case = 'pressure' }
        }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, sys
from unittest.mock import Mock
from urllib.parse import urlsplit

profile, tool, case = sys.argv[2:5]
with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == tool)
unknown = case in ("missing", "null", "invalid", "boolean", "nonfinite", "overflow", "pressure")
values = {"null": None, "invalid": "unavailable", "boolean": True, "nonfinite": "NaN",
          "overflow": 10**400, "zero": 0, "numeric-string": "1", "string-zero": "0", "positive": 100}
target_count = (40 if tool == "vm-quota-usage" else 12) if case == "pressure" else 1
vm_names = ["NC"] + [f"NC{i}" for i in range(1, target_count)]
storage_names = ["StorageAccounts"] + [f"StorageQuota{i}" for i in range(1, target_count)]
network_names = ["NetworkWatchers"] + [f"NetworkQuota{i}" for i in range(1, target_count)]

def reading(name, current, limit):
    return {"name": {"value": name}, "currentValue": current, "limit": limit}

def target(name, current):
    row = reading(name, current, values.get(case))
    if case in ("missing", "pressure"):
        row.pop("limit")
    return row

def get(url, **kwargs):
    path = urlsplit(url).path
    if "/Microsoft.Compute/locations/eastus/usages" in path:
        rows = [target(f"Standard {name} Family vCPUs", 0) for name in vm_names]
        rows += [reading("Standard Dv5 Family vCPUs", 85, 100),
                 reading("Standard ND Family vCPUs", 0, 0), reading("Standard NV Family vCPUs", 0, 100)]
    elif "/Microsoft.Storage/locations/eastus/usages" in path:
        rows = [target(name, 0) for name in storage_names] + [reading("HealthyStorage", 85, 100)]
    elif "/Microsoft.Network/locations/eastus/usages" in path:
        rows = [target(name, 1) for name in network_names] + [reading("HealthyNetwork", 85, 100)]
    else:
        raise AssertionError(f"Unexpected endpoint: {path}")
    return Mock(**{"json.return_value": {"value": rows}})

sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.get.side_effect = get
http.post.return_value = Mock(**{"json.return_value": {"data": []}})
scope = {}
exec(code, scope)
for include_zero in ([False, True] if profile == "native" else [True]):
    args = {"subscription_id": "test", "location": "eastus", "include_zero_usage": include_zero}
    quotas, pages = [], []
    while True:
        result = scope["main"](**args)
        if isinstance(result, str):
            if tool == "non-compute-quotas" or not include_zero:
                assert len(result) < 880, result
            result = json.loads(result, parse_constant=lambda value: (_ for _ in ()).throw(AssertionError(value)))
        assert "error" not in result, result
        pages.append(result)
        if profile == "hub":
            quotas += result["quotas"]
        elif tool == "vm-quota-usage":
            quotas += [dict(zip(result["quota_columns"], row)) for row in result["quotas"]]
        else:
            providers = result["summary"]["providers_checked"]
            quotas += [{"service_name": providers[row[0]], "name": row[1], "current": row[2], "limit": row[3],
                        "utilization_pct": row[4] if len(row) > 4 else None,
                        "flag": row[5] if len(row) > 5 else None} for row in result["quotas"]]
        if "next_offset" not in result:
            break
        assert result["next_offset"] > args.get("offset", -1) and len(pages) < 50, result
        args["offset"] = result["next_offset"]
    if tool == "vm-quota-usage":
        for row in quotas:
            row["name"] = row["name"].removeprefix("Standard ").removesuffix(" Family vCPUs")
        targets, healthy = vm_names, ["Dv5"]
        expected_names = targets + ["Dv5", "ND", "NV"]
        if profile == "native" and not include_zero:
            expected_names = (targets if unknown else []) + ["Dv5"]
        assert [row["name"] for row in quotas] == expected_names, quotas
        if profile == "native":
            assert result["summary"]["zero_usage_omitted_count"] == (0 if include_zero else 2 + (0 if unknown else target_count)), result
            assert result["summary"]["warning_count_ge_80pct"] == 1, result
            assert result["summary"]["active_count"] == 1, result
            for page in pages:
                gpu = page.get("gpu_and_key_zero_families")
                if gpu is not None:
                    assert gpu["zero_limit_gpu_families"] == (["ND"] if unknown or float(values[case]) != 0 else targets + ["ND"]), gpu
                    if unknown:
                        assert "NC" not in gpu, gpu
        else:
            assert result["warning_count"] == 1 and result["critical_count"] == 0, result
    else:
        targets, healthy = storage_names + network_names, ["HealthyStorage", "HealthyNetwork"]
        if profile == "hub":
            expected_names = storage_names + ["HealthyStorage"] + network_names + ["HealthyNetwork"]
            assert [row["name"] for row in quotas[:len(expected_names)]] == expected_names, quotas
            for collection in ("services", "quotas"):
                selected = [row for row in result[collection] if row.get("name", row.get("quota_name")) in targets]
                assert len(selected) == len(targets), selected
                assert all(row["limit"] is None and row["limit_source"] is None and row["limit_type"] == "unknown"
                           for row in selected) if unknown else all(row["limit_source"] == "api_reported_limit"
                           and row["limit_type"] == "api_reported" for row in selected), selected
            assert result["api_reported_limit_count"] == (2 if unknown else 2 + len(targets)), result
            assert result["estimated_limit_count"] == 3, result
            assert result["suppressed_count"] == int(case == "numeric-string"), result
            assert result["at_risk_count"] == 2, result
        else:
            for page in pages:
                providers = page["summary"]["providers_checked"]
                assert {providers[index] for index in page["estimated_providers"]} == {
                    "SQL servers", "Service Bus namespaces", "Key Vault vaults",
                }, page
            expected_names = (storage_names if unknown or include_zero else []) + ["HealthyStorage"] + network_names + ["HealthyNetwork"]
            if not include_zero:
                assert [row["name"] for row in quotas] == expected_names, quotas
            assert result["summary"]["warning_count_ge_80pct"] == 2, result
    by_name = {row["name"]: row for row in quotas}
    assert len(by_name) == len(quotas), quotas
    for name in healthy:
        assert by_name[name]["current"] == 85 and float(by_name[name]["limit"]) == 100, by_name
    for name in targets:
        if profile == "native" and not include_zero and not unknown and (tool == "vm-quota-usage" or name in storage_names):
            assert name not in by_name, (name, quotas)
            continue
        row = by_name[name]
        expected_limit = None if unknown else values[case] if tool == "vm-quota-usage" else float(values[case])
        assert row["limit"] == expected_limit, row
        assert row["current"] == (1 if tool == "non-compute-quotas" and name in network_names else 0), row
        if unknown:
            if "utilization_pct" in row:
                assert row["utilization_pct"] is None, row
            if profile == "native" and tool == "non-compute-quotas":
                assert row["flag"] == "unknown_read_error", row
    for page in pages:
        errors = page.get("errors", [])
        if unknown:
            assert len(errors) == len(targets) or page.get("metadata_omitted", {}).get("errors") == len(targets), page
            assert all(error["location"] == "eastus" and "limit" in error["error"].lower() for error in errors), errors
        else:
            assert not errors, page
    if case == "pressure" and not include_zero:
        assert len(pages) > 1 and any(page.get("metadata_omitted", {}).get("errors") == len(targets) for page in pages), pages
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-$Profile.json" $Profile $Tool $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent Compute SKU restriction regions' {
    It 'Scopes restriction details and counts to the requested region: <Profile> <Case>' -ForEach @(
        foreach ($recipeProfile in 'hub', 'native') {
            foreach ($case in 'foreign-zone', 'foreign-location-values', 'foreign-location-info',
                'target-zone', 'target-location', 'multi-region', 'unscoped-zone', 'untyped', 'mixed') {
                @{ Profile = $recipeProfile; Case = $case }
            }
        }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, sys
from unittest.mock import Mock

profile, case = sys.argv[2:4]
with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == "sku-availability")
foreign = {"type": "Zone", "values": ["1"], "reasonCode": "QuotaId",
           "restrictionInfo": {"locations": ["westus"], "zones": ["1"]}}
target = {"type": "Zone", "values": ["1"], "reasonCode": "NotAvailableForSubscription",
          "restrictionInfo": {"locations": ["EASTUS"], "zones": ["1"]}}
cases = {
    "foreign-zone": ([foreign], []),
    "foreign-location-values": ([{"type": "Location", "values": ["westus"], "reasonCode": "QuotaId"}], []),
    "foreign-location-info": ([{"type": "Location", "reason_code": "QuotaId",
                               "restriction_info": {"locations": ["westus"]}}], []),
    "target-zone": ([target], [target]),
    "target-location": ([{"type": "Location", "values": ["EASTUS"], "reasonCode": "QuotaId"}],
                        [{"type": "Location", "values": ["EASTUS"], "reasonCode": "QuotaId"}]),
    "multi-region": ([{**target, "restrictionInfo": {"locations": ["westus", "EASTUS"], "zones": ["1"]}}],
                     [{**target, "restrictionInfo": {"locations": ["westus", "EASTUS"], "zones": ["1"]}}]),
    "unscoped-zone": ([{"type": "Zone", "values": ["1"], "reasonCode": "QuotaId",
                        "restrictionInfo": {"zones": ["1"]}}],
                      [{"type": "Zone", "values": ["1"], "reasonCode": "QuotaId",
                        "restrictionInfo": {"zones": ["1"]}}]),
    "untyped": ([{"values": ["1"], "reasonCode": "QuotaId"}],
                [{"values": ["1"], "reasonCode": "QuotaId"}]),
    "mixed": ([foreign, target], [target]),
}
restrictions, expected = cases[case]
names = [f"Standard_D{i + 2}_v5" for i in range(9 if case == "mixed" else 1)]
skus = [{"name": name, "capabilities": [{"name": "vCPUs", "value": "2"}],
         "locationInfo": [{"location": "westus", "zones": ["2"]}, {"location": "eastus", "zones": ["1", "3"]}],
         "restrictions": restrictions} for name in names]
endpoint = "https://management.azure.com/subscriptions/test/providers/Microsoft.Compute/skus"
next_link = endpoint + "?api-version=2021-07-01&$skiptoken=page2"

def get(url, **kwargs):
    if url == endpoint:
        assert kwargs["params"] == {"api-version": "2021-07-01", "$filter": "location eq 'EaStUs'"}, kwargs
        payload = {"value": skus[:1], "nextLink": next_link}
    elif url == next_link:
        assert kwargs["params"] is None, kwargs
        payload = {"value": skus[1:]}
    else:
        raise AssertionError(f"Unexpected endpoint: {url}")
    return Mock(**{"json.return_value": payload})

sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.get.side_effect = get
scope = {}
exec(code, scope)
args = {"subscription_id": "test", "location": "EaStUs"}
rows, pages = [], []
while True:
    before = http.get.call_count
    result = scope["main"](**args)
    if isinstance(result, str):
        assert len(result) < 900, result
        result = json.loads(result)
    assert "error" not in result, result
    assert http.get.call_count == before + 2, http.get.call_args_list
    pages.append(result)
    if profile == "native":
        assert result["summary"] == {"total_matching_skus": len(names),
                                      "unrestricted_count": 0 if expected else len(names),
                                      "restricted_count": len(names) if expected else 0}, result
        assert not result["unrestricted_skus" if expected else "restricted_skus"], result
        rows += result["restricted_skus" if expected else "unrestricted_skus"]
        offset = result["pagination"]["next_offset"]
        if offset is not None:
            assert offset > args.get("offset", 0) and len(pages) < 20, result
            args["offset"] = offset
            continue
    else:
        rows += result["skus"]
        assert result["restriction_summary"] == {
            "total_skus": len(names), "restricted_skus": len(names) if expected else 0,
            "restriction_count": len(expected) * len(names),
            "reason_codes": {expected[0]["reasonCode"]: len(names)} if expected else {},
        }, result
    break
assert [row["sku" if profile == "native" else "name"] for row in rows] == names, rows
if profile == "native" and case == "mixed":
    assert len(pages) > 1, pages
for row in rows:
    assert row["zones" if profile == "native" else "zones_available"] == ("1,3" if profile == "native" else ["1", "3"]), row
    if profile == "native":
        assert row["restricted"] == bool(expected), row
    actual = row.get("restrictions", [])
    assert len(actual) == len(expected), row
    for item, original in zip(actual, expected):
        assert item["type"] == original.get("type"), item
        assert item["values"] == original.get("values", []), item
        assert item["reason_code"] == original["reasonCode"], item
        info = original.get("restrictionInfo")
        if info:
            assert item["restriction_info"] == {"locations": info.get("locations", []),
                                               "zones": info.get("zones", [])}, item
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-$Profile.json" $Profile $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent database quota warning boundary' {
    It 'Counts warning quotas consistently with the inclusive audit threshold: <Profile> <Case>' -ForEach @(
        foreach ($recipeProfile in 'hub', 'native') {
            foreach ($case in 'below', 'exact', 'above', 'critical-exact', 'critical', 'missing-usage', 'zero-limit') {
                @{ Profile = $recipeProfile; Case = $case }
            }
        }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, sys
from unittest.mock import Mock
from urllib.parse import urlsplit

profile, case = sys.argv[2:4]
with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == "db-service-quotas")
current, limit, percentage, at_risk, critical = {
    "below": (7999, 10000, 79.99, False, False),
    "exact": (8000, 10000, 80.0, True, False),
    "above": (8001, 10000, 80.01, True, False),
    "critical-exact": (9500, 10000, 95.0, True, profile == "native"),
    "critical": (9600, 10000, 96.0, True, True),
    "missing-usage": (None, 10000, None, False, False),
    "zero-limit": (0, 0, None, False, False),
}[case]

def get(url, **kwargs):
    path = urlsplit(url).path
    if path == "/subscriptions/test/locations":
        payload = {"value": [{"name": "eastus", "availabilityZoneMappings": []}]}
    elif path.endswith("/capabilities"):
        payload = {"properties": {"status": "Available"}}
    elif path.endswith("/usages"):
        payload = {"value": [{"name": "ManagedInstanceVCoreQuota", "properties": {
            "currentValue": current, "limit": limit, "unit": "Count",
        }}]}
    else:
        raise AssertionError(f"Unexpected endpoint: {path}")
    return Mock(status_code=200, **{"json.return_value": payload})

sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.get.side_effect = get
scope = {}
exec(code, scope)
result = scope["main"](subscription_id="test", location="eastus", services="SQLMI", include_zero_usage=True)
if isinstance(result, str):
    result = json.loads(result)
assert "error" not in result and not result["errors"], result
assert http.get.call_count == 3, http.get.call_args_list
assert len(result["quotas"]) == 1, result
quota = result["quotas"][0]
assert quota["current_value"] == current and quota["limit"] == limit, quota
assert quota["utilization_pct"] == percentage, quota
if profile == "hub":
    assert quota["at_risk_80"] is at_risk and quota["at_risk_95"] is critical, quota
    assert result["at_risk_count"] == int(at_risk), result
    assert result["warning_count"] == int(at_risk and not critical), result
    assert result["critical_count"] == int(critical), result
else:
    assert result["summary"]["total_checked"] == 1, result
    assert result["summary"]["warning_count_ge_80pct"] == int(at_risk), result
    assert result["summary"]["critical_count_ge_95pct"] == int(critical), result
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-$Profile.json" $Profile $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent database quota zone evidence' {
    It 'Preserves verified and unknown AZ access: <Profile> <Case>' -ForEach @(
        foreach ($recipeProfile in 'hub', 'native') {
            foreach ($case in 'request-error', 'http-error', 'invalid-json', 'absent-region', 'zones-supported', 'zones-unsupported', 'blocked') {
                @{ Profile = $recipeProfile; Case = $case }
            }
        }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, sys
from unittest.mock import Mock
from urllib.parse import urlsplit

profile, case = sys.argv[2:4]
with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == "db-service-quotas")

message = "Subscription location read failed"
def get(url, **kwargs):
    path = urlsplit(url).path
    status = 200
    if path == "/subscriptions/test/locations":
        if case in ("request-error", "blocked"):
            raise RuntimeError(message)
        if case == "http-error":
            status = 403
        if case == "invalid-json":
            return Mock(status_code=200, **{"json.side_effect": ValueError(message)})
        payload = {"value": [{
            "name": "westus" if case == "absent-region" else "eastus",
            "availabilityZoneMappings": [] if case == "zones-unsupported" else [{"logicalZone": "1", "physicalZone": "eastus-az1"}],
        }]}
    elif "/Microsoft.Sql/" in path and path.endswith("/capabilities"):
        payload = {"properties": {
            "status": "Unavailable" if case == "blocked" else "Available",
            "supportedManagedInstanceVersions": [{"supportedEditions": [{"supportedFamilies": [{"name": "Gen5", "zoneRedundant": True}]}]}],
        }}
    elif "/Microsoft.DBforPostgreSQL/" in path and path.endswith("/capabilities"):
        payload = {"value": [{"name": "FlexibleServerCapabilities", "properties": {
            "restricted": "Enabled" if case == "blocked" else "Disabled",
            "zoneRedundantHaSupported": "Enabled",
        }}]}
    elif "/Microsoft.DBforMySQL/" in path and path.endswith("/capabilities"):
        payload = {"value": [] if case == "blocked" else [{"properties": {"supportedHAMode": ["ZoneRedundant"]}}]}
    elif path.endswith("/usages"):
        payload = {"value": []}
    else:
        raise AssertionError(f"Unexpected endpoint: {path}")
    return Mock(status_code=status, text=message if status == 403 else "", reason="Forbidden" if status == 403 else "OK",
                **{"json.return_value": payload})

sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.get.side_effect = get
scope = {}
exec(code, scope)
expected = True if case == "zones-supported" else "AZNotSupported" if case == "zones-unsupported" else False if case == "blocked" else None
error_kind = {"request-error": "request_failed", "blocked": "request_failed", "http-error": "http_error", "invalid-json": "json_parse_failed"}.get(case)
for details in ([False, True] if profile == "native" else [True]):
    http.reset_mock()
    result = scope["main"](subscription_id="test", location="eastus", services="SQLMI,POSTGRESQL,MYSQL", include_capabilities=details)
    if isinstance(result, str):
        result = json.loads(result)
    assert "error" not in result, result
    assert http.get.call_count == 6, http.get.call_args_list
    access = result["region_access"]
    if profile == "hub":
        assert len(access) == 3, access
        rows = {row["service"]: row for row in access}
        az_key, region_key = "access_allowed_for_az", "access_allowed_for_region"
    else:
        rows = access
        az_key, region_key = "az_allowed", "region_allowed"
    assert set(rows) == {"SQL MI", "PostgreSQL Flex", "MySQL Flex"}, rows
    for row in rows.values():
        assert az_key in row and row[az_key] == expected, row
        assert row[region_key] is (case != "blocked"), row
        if profile == "hub":
            assert row["supports_availability_zone"] is (True if case == "zones-supported" else False if case == "zones-unsupported" else None), row
        if expected is None and (details or profile == "hub"):
            assert "availability-zone evidence is unavailable" in row["notes"], row
    errors = result["errors"]
    assert len(errors) == (1 if error_kind else 0), errors
    if error_kind:
        error = errors[0]
        assert error["kind"] == error_kind and error["service"] == "Azure Resource Manager", error
        assert error["message"] == message, error
        if case == "http-error":
            assert error["status_code"] == 403, error
        if profile == "hub":
            assert urlsplit(error["source_endpoint"]).path == "/subscriptions/test/locations", error
    assert result["quotas"] == [], result
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-$Profile.json" $Profile $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent Native zone comparison evidence' {
    It 'Requires complete matching peer evidence: <Case>' -ForEach @(
        @{ Case = 'complete' }
        @{ Case = 'canonical-ids' }
        @{ Case = 'complete-multi-zone' }
        @{ Case = 'partial-zone-peers' }
        @{ Case = 'missing-zone-row' }
        @{ Case = 'empty-mappings' }
        @{ Case = 'missing-mappings' }
        @{ Case = 'invalid-payload' }
        @{ Case = 'invalid-mapping' }
        @{ Case = 'missing-reference-zone' }
        @{ Case = 'invalid-peers-list' }
        @{ Case = 'invalid-peer' }
        @{ Case = 'missing-peer' }
        @{ Case = 'missing-peer-zone' }
        @{ Case = 'invalid-peer-id' }
        @{ Case = 'missing-reference' }
        @{ Case = 'wrong-reference' }
        @{ Case = 'missing-location' }
        @{ Case = 'wrong-location' }
        @{ Case = 'invalid-json' }
        @{ Case = 'partial-multi-location' }
        @{ Case = 'empty-reference-inventory' }
        @{ Case = 'missing-reference-inventory' }
        @{ Case = 'invalid-reference-inventory' }
        @{ Case = 'invalid-reference-mapping' }
        @{ Case = 'missing-reference-logical-zone' }
        @{ Case = 'blank-reference-logical-zone' }
        @{ Case = 'numeric-reference-logical-zone' }
        @{ Case = 'missing-reference-physical-zone' }
        @{ Case = 'partial-reference-inventory' }
        @{ Case = 'partial-reference-multi-location' }
        @{ Case = 'mixed-location-entry' }
        @{ Case = 'missing-location-name' }
        @{ Case = 'blank-location-name' }
        @{ Case = 'numeric-location-name' }
        @{ Case = 'false-location-continuation' }
        @{ Case = 'object-location-continuation' }
        @{ Case = 'invalid-location-list' }
        @{ Case = 'invalid-location-json' }
        @{ Case = 'paginated-reference-locations' }
        @{ Case = 'locations-request-error' }
        @{ Case = 'later-locations-request-error' }
        @{ Case = 'peer-request-error' }
        @{ Case = 'partial-peer-request-error' }
        @{ Case = 'partial-peer-http-error' }
        @{ Case = 'partial-peer-fallback-request-error' }
        @{ Case = 'local-only-locations-request-error' }
        @{ Case = 'local-only-malformed-inventory' }
        @{ Case = 'unsupported-malformed-inventory' }
        @{ Case = 'local-only-empty-reference' }
        @{ Case = 'unsupported-empty-reference' }
        @{ Case = 'local-only' }
        @{ Case = 'unsupported' }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, sys
from unittest.mock import Mock

class RequestException(Exception):
    pass

class HTTPError(RequestException):
    pass

case = sys.argv[2]
reference = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
peers = ["bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", "cccccccc-cccc-4ccc-8ccc-cccccccccccc"]
global_inventory_cases = (
    "mixed-location-entry", "missing-location-name", "blank-location-name", "numeric-location-name",
    "false-location-continuation", "object-location-continuation", "invalid-location-list", "invalid-location-json",
)
multi_location_cases = global_inventory_cases + (
    "partial-multi-location", "partial-reference-multi-location", "paginated-reference-locations",
    "later-locations-request-error", "partial-peer-request-error", "partial-peer-http-error",
    "partial-peer-fallback-request-error",
)
locations = ["eastus", "centralus", "westus"] if case in multi_location_cases else ["eastus"]
zones = ["1", "2"] if case in ("complete-multi-zone", "partial-zone-peers", "missing-zone-row") else ["1"]

def compare(url, *, json, **kwargs):
    location = json["location"]
    assert json["subscriptionIds"] == [f"subscriptions/{peer}" for peer in peers]
    assert f"/subscriptions/{reference}/" in url
    if case == "peer-request-error" or (
        case in ("partial-peer-request-error", "partial-peer-fallback-request-error") and location == "centralus"
    ):
        raise RequestException("Peer request failed")
    payload = {
        "subscriptionId": reference, "location": location,
        "availabilityZonePeers": [{"availabilityZone": "1", "peers": [
            {"subscriptionId": peer, "availabilityZone": "2"} for peer in peers
        ]}],
    }
    response = Mock(status_code=200)
    if case == "partial-peer-http-error" and location == "centralus":
        response.status_code = 500
        response.raise_for_status.side_effect = HTTPError("Peer request returned HTTP 500")
    if case == "canonical-ids":
        payload["subscriptionId"] = f"/subscriptions/{reference.upper()}"
        payload["location"] = location.upper()
        payload["availabilityZonePeers"][0]["peers"][0]["subscriptionId"] = f"subscriptions/{peers[0].upper()}"
    elif case in ("complete-multi-zone", "partial-zone-peers"):
        zone_peers = peers if case == "complete-multi-zone" else peers[:1]
        payload["availabilityZonePeers"].append({"availabilityZone": "2", "peers": [
            {"subscriptionId": peer, "availabilityZone": "1"} for peer in zone_peers
        ]})
    elif case == "empty-mappings":
        payload["availabilityZonePeers"] = []
    elif case == "missing-mappings":
        del payload["availabilityZonePeers"]
    elif case == "invalid-payload":
        payload = []
    elif case == "invalid-mapping":
        payload["availabilityZonePeers"] = [None]
    elif case == "missing-reference-zone":
        del payload["availabilityZonePeers"][0]["availabilityZone"]
    elif case == "invalid-peers-list":
        payload["availabilityZonePeers"][0]["peers"] = None
    elif case == "invalid-peer":
        payload["availabilityZonePeers"][0]["peers"][0] = None
    elif case == "missing-peer":
        payload["availabilityZonePeers"][0]["peers"].pop()
    elif case == "missing-peer-zone":
        del payload["availabilityZonePeers"][0]["peers"][0]["availabilityZone"]
    elif case == "invalid-peer-id":
        payload["availabilityZonePeers"][0]["peers"][0]["subscriptionId"] = "invalid"
    elif case == "missing-reference":
        del payload["subscriptionId"]
    elif case == "wrong-reference":
        payload["subscriptionId"] = peers[0]
    elif case == "missing-location":
        del payload["location"]
    elif case == "wrong-location":
        payload["location"] = "northeurope"
    elif case in ("unsupported", "unsupported-empty-reference", "unsupported-malformed-inventory") or (
        case == "partial-peer-fallback-request-error" and location == "eastus"
    ):
        response.status_code = 404
    response.json.return_value = payload
    if case == "invalid-json" or (case == "partial-multi-location" and location == "centralus"):
        response.json.side_effect = ValueError("Invalid zone comparison JSON")
    return response

with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == "zone-mapping")
sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock(RequestException=RequestException)
inventory = [
    {"name": location, "availabilityZoneMappings": [
        {"logicalZone": zone, "physicalZone": f"{location}-az{zone}"} for zone in zones
    ]}
    for location in locations
]
empty_reference_cases = ("empty-reference-inventory", "local-only-empty-reference", "unsupported-empty-reference")
invalid_inventory = {
    "invalid-reference-inventory": None,
    "invalid-reference-mapping": [None],
    "missing-reference-logical-zone": [{"physicalZone": "eastus-az1"}],
    "blank-reference-logical-zone": [{"logicalZone": " ", "physicalZone": "eastus-az1"}],
    "numeric-reference-logical-zone": [{"logicalZone": 1, "physicalZone": "eastus-az1"}],
    "missing-reference-physical-zone": [{"logicalZone": "1"}],
}
if case in empty_reference_cases:
    inventory[0]["availabilityZoneMappings"] = []
elif case == "missing-reference-inventory":
    del inventory[0]["availabilityZoneMappings"]
elif case in invalid_inventory:
    inventory[0]["availabilityZoneMappings"] = invalid_inventory[case]
elif case in ("partial-reference-inventory", "partial-reference-multi-location"):
    inventory[1 if len(locations) > 1 else 0]["availabilityZoneMappings"].append({"physicalZone": "unknown"})
pages = [{"value": inventory}]
malformed_entries = {
    "mixed-location-entry": None,
    "missing-location-name": {},
    "blank-location-name": {"name": " "},
    "numeric-location-name": {"name": 1},
}
if case in malformed_entries:
    pages[0]["value"] = inventory + [malformed_entries[case]]
elif case in ("false-location-continuation", "local-only-malformed-inventory", "unsupported-malformed-inventory"):
    pages[0]["nextLink"] = False
elif case == "object-location-continuation":
    pages[0]["nextLink"] = {}
elif case in ("invalid-location-list", "invalid-location-json", "paginated-reference-locations"):
    pages[0]["nextLink"] = f"https://management.azure.com/subscriptions/{reference}/locations?next=1"
    if case == "paginated-reference-locations":
        pages[0]["value"] = inventory[:1]
        pages.append({"value": inventory[1:]})
    else:
        pages.append({"value": None})
responses = [Mock(**{"json.return_value": page}) for page in pages]
if case == "invalid-location-json":
    responses[-1].json.side_effect = ValueError("Invalid location inventory JSON")
if case in ("locations-request-error", "local-only-locations-request-error"):
    responses = [RequestException("Location inventory request failed")]
elif case == "later-locations-request-error":
    pages[0]["nextLink"] = f"https://management.azure.com/subscriptions/{reference}/locations?next=1"
    responses.append(RequestException("Later location inventory request failed"))
http.get.side_effect = responses
http.post.side_effect = compare
scope = {}
exec(code, scope)
local_only_cases = ("local-only", "local-only-empty-reference", "local-only-malformed-inventory", "local-only-locations-request-error")
peer_inputs = [reference] if case in local_only_cases else peers + [peers[0], reference]
result = json.loads(scope["main"](
    reference_subscription_id=reference, peer_subscription_ids=peer_inputs, location=",".join(locations)
))
if case in ("locations-request-error", "local-only-locations-request-error"):
    assert result["subscription_zone_mappings"] == {}, result
elif case in empty_reference_cases or case in invalid_inventory or case == "missing-reference-inventory":
    assert result["subscription_zone_mappings"]["eastus"] == {}, result
else:
    assert all(result["subscription_zone_mappings"][loc] == {zone: f"{loc}-az{zone}" for zone in zones} for loc in locations), result
comparison = result["cross_subscription_peer_comparison"]
if case in local_only_cases:
    assert not http.post.called and comparison["status"] == "not_applicable_single_subscription", result
elif case in ("locations-request-error", "later-locations-request-error"):
    comparisons = [comparison[loc] for loc in locations] if len(locations) > 1 else [comparison]
    assert all(item == {"status": "evidence_gap", "data": None} for item in comparisons), result
    assert not http.post.called, result
elif case == "peer-request-error" or case.startswith("partial-peer-"):
    failed_location = "centralus" if len(locations) > 1 else "eastus"
    if len(locations) > 1:
        assert set(comparison) == set(locations), result
        first_status = "feature_not_registered_used_locations_api" if case == "partial-peer-fallback-request-error" else "success"
        assert comparison["eastus"]["status"] == first_status and comparison["westus"]["status"] == "success", result
        comparison = comparison[failed_location]
        assert http.post.call_count == 3, result
    assert comparison == {"status": "evidence_gap", "data": None}, result
    assert any(e.get("stage") == "request" and e.get("location") == failed_location for e in result["errors"]), result
elif case == "unsupported-malformed-inventory":
    assert comparison["status"] == "feature_not_registered_used_locations_api", result
elif case in ("unsupported", "unsupported-empty-reference"):
    assert comparison["status"] == "feature_not_registered_used_locations_api" and not result["errors"], result
elif case in ("complete", "canonical-ids", "complete-multi-zone"):
    assert comparison["status"] == "success" and not result["errors"], result
elif case == "paginated-reference-locations":
    assert all(comparison[loc]["status"] == "success" for loc in locations) and not result["errors"], result
    assert http.get.call_count == 2, result
elif case in global_inventory_cases:
    assert set(comparison) == set(locations), result
    assert all(comparison[loc]["status"] == "evidence_gap" for loc in locations), result
    assert any(e.get("stage") == "evidence_gap" for e in result["errors"]), result
    if case == "invalid-location-json":
        assert not http.post.called, result
else:
    if case in ("partial-multi-location", "partial-reference-multi-location"):
        assert comparison["eastus"]["status"] == comparison["westus"]["status"] == "success", result
        comparison = comparison["centralus"]
        assert http.post.call_count == 3, result
    assert comparison["status"] == "evidence_gap", result
    assert any(e.get("stage") == "evidence_gap" for e in result["errors"]), result
    if case in ("partial-zone-peers", "missing-zone-row"):
        expected = peers[1:] if case == "partial-zone-peers" else peers
        assert result["errors"][0]["missing_zone_peer_mappings"] == [
            {"availability_zone": "2", "peer_subscription_id": peer} for peer in expected
        ], result
    if case in ("invalid-json", "partial-multi-location"):
        assert comparison["data"] is None, result
if case in ("local-only-malformed-inventory", "unsupported-malformed-inventory"):
    assert any(e.get("stage") == "evidence_gap" for e in result["errors"]), result
if case in ("locations-request-error", "later-locations-request-error", "local-only-locations-request-error"):
    assert any(e.get("stage") == "request" for e in result["errors"]), result
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-native.json" $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent Hub zone comparison evidence' {
    It 'Requires every known reference-zone and peer pair: <Case>' -ForEach @(
        @{ Case = 'complete' }
        @{ Case = 'partial-zone-peers' }
        @{ Case = 'missing-zone-row' }
        @{ Case = 'missing-locations' }
        @{ Case = 'invalid-locations' }
        @{ Case = 'paginated-locations' }
        @{ Case = 'false-continuation' }
        @{ Case = 'object-continuation' }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import json, sys
from unittest.mock import Mock

case = sys.argv[2]
reference = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
peers = ["bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", "cccccccc-cccc-4ccc-8ccc-cccccccccccc"]
with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == "zone-mapping")
payload = {"subscriptionId": reference, "location": "eastus", "availabilityZonePeers": [
    {"availabilityZone": zone, "peers": [{"subscriptionId": peer, "availabilityZone": "1"} for peer in peers]}
    for zone in ("1", "2")
]}
if case == "partial-zone-peers":
    payload["availabilityZonePeers"][1]["peers"].pop()
elif case == "missing-zone-row":
    payload["availabilityZonePeers"].pop()
locations = {"value": [{"name": "eastus", "availabilityZoneMappings": [
    {"logicalZone": zone, "physicalZone": f"eastus-az{zone}"} for zone in ("1", "2")
]}]}
if case == "missing-locations":
    locations["value"].clear()
elif case == "invalid-locations":
    locations["value"][0]["availabilityZoneMappings"] = [{"physicalZone": "eastus-az1"}]
elif case == "false-continuation":
    locations["nextLink"] = False
elif case == "object-continuation":
    locations["nextLink"] = {}
sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
sys.modules["azure.core"] = Mock()
sys.modules["azure.core.exceptions"] = Mock(AzureError=RuntimeError)
http = sys.modules["requests"] = Mock(HTTPError=RuntimeError, RequestException=OSError)
http.post.return_value = Mock(**{"json.return_value": payload})
http.get.return_value = Mock(**{"json.return_value": locations})
if case == "paginated-locations":
    first_page = {"value": [], "nextLink": f"https://management.azure.com/subscriptions/{reference}/locations?next=1"}
    http.get.side_effect = [Mock(**{"json.return_value": first_page}), Mock(**{"json.return_value": locations})]
scope = {}
exec(code, scope)
result = scope["main"](reference_subscription_id=reference, peer_subscription_ids=peers, location="eastus")
if case in ("complete", "paginated-locations"):
    assert not result["errors"] and result["mapping_count"] == 2, result
    assert http.get.call_count == (2 if case == "paginated-locations" else 1), result
else:
    assert any(e.get("stage") == "evidence_gap" for e in result["errors"]), result
    if case in ("partial-zone-peers", "missing-zone-row"):
        expected = peers[1:] if case == "partial-zone-peers" else peers
        assert result["errors"][-1]["missing_zone_peer_mappings"] == [
            {"availability_zone": "2", "peer_subscription_id": peer} for peer in expected
        ], result
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-hub.json" $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent Native capacity utilization evidence' {
    It 'Reports only valid reservation evidence and continues pagination: <Case>' -ForEach @(
        @{ Case = 'boolean-capacity' }
        @{ Case = 'negative-capacity' }
        @{ Case = 'fractional-capacity' }
        @{ Case = 'missing-allocated' }
        @{ Case = 'null-allocated' }
        @{ Case = 'invalid-allocated' }
        @{ Case = 'invalid-vm' }
        @{ Case = 'blank-vm' }
        @{ Case = 'malformed-vm' }
        @{ Case = 'mixed-reservations' }
        @{ Case = 'empty' }
        @{ Case = 'allocated' }
        @{ Case = 'scale-set' }
        @{ Case = 'duplicate-vm' }
        @{ Case = 'mixed-case-duplicate' }
        @{ Case = 'mixed-case-distinct' }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import copy, json, sys
from unittest.mock import Mock

case = sys.argv[2]
prefix = "/subscriptions/sub/resourceGroups/rg/providers/Microsoft.Compute/capacityReservationGroups/"
valid = {"sku": {"name": "Standard_D2s_v5"}, "properties": {"instanceView": {
    "utilizationInfo": {"currentCapacity": 8, "virtualMachinesAllocated": [
        {"id": "/subscriptions/sub/resourceGroups/rg/providers/Microsoft.Compute/virtualMachines/a"}
    ]}
}}}
detail = copy.deepcopy(valid)
utilization = detail["properties"]["instanceView"]["utilizationInfo"]
if case == "boolean-capacity": utilization["currentCapacity"] = True
elif case == "negative-capacity": utilization["currentCapacity"] = -1
elif case == "fractional-capacity": utilization["currentCapacity"] = 1.5
elif case == "missing-allocated": utilization.pop("virtualMachinesAllocated")
elif case == "null-allocated": utilization["virtualMachinesAllocated"] = None
elif case == "invalid-allocated": utilization["virtualMachinesAllocated"] = {"id": "/vm/a"}
elif case == "invalid-vm": utilization["virtualMachinesAllocated"] = [{}]
elif case == "blank-vm": utilization["virtualMachinesAllocated"] = [{"id": " "}]
elif case == "malformed-vm": utilization["virtualMachinesAllocated"] = [{"id": "not-an-arm-resource-id"}]
elif case == "mixed-reservations": utilization["virtualMachinesAllocated"] = [{}]
elif case == "empty": utilization.update(currentCapacity=0, virtualMachinesAllocated=[])
elif case == "scale-set": utilization["virtualMachinesAllocated"] = [
    {"id": "/subscriptions/sub/resourceGroups/rg/providers/Microsoft.Compute/virtualMachineScaleSets/vmss/virtualMachines/0"}
]
elif case in ("duplicate-vm", "mixed-case-duplicate", "mixed-case-distinct"):
    vm_id = utilization["virtualMachinesAllocated"][0]["id"]
    utilization["virtualMachinesAllocated"].append({
        "id": vm_id if case == "duplicate-vm" else (vm_id if case == "mixed-case-duplicate" else vm_id[:-1] + "b").upper()
    })

def get(url, **kwargs):
    if "/capacityReservationGroups?" in url:
        payload = {"value": [{"name": name, "id": prefix + name} for name in ("first", "second")]}
    elif "/capacityReservations?" in url:
        names = ("r0", "r1") if case == "mixed-reservations" else ("r1",)
        payload = {"value": [{"name": name, "id": prefix + url.split("/")[-2] + "/capacityReservations/" + name} for name in names]}
    elif "/capacityReservations/" in url:
        payload = valid if "/second/" in url or "/r0?" in url else detail
    else:
        payload = {"properties": {"virtualMachinesAssociated": []}}
    return Mock(**{"json.return_value": payload})

with open(sys.argv[1], encoding="utf-8") as recipe:
    code = next(t["spec"]["functionCode"] for t in json.load(recipe)["tools"] if t["metadata"]["name"] == "capacity-reservation-groups")
sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.get.side_effect = get
scope = {}
exec(code, scope)
result = json.loads(scope["main"](subscription_id="sub"))
assert "error" not in result and result["next_offset"] == 1, result
item = result["groups"][0]
if case in ("empty", "allocated", "scale-set", "duplicate-vm", "mixed-case-duplicate", "mixed-case-distinct"):
    assert "detail_error" not in item and len(item["reservations"]) == 1, result
    expected = (0, 0) if case == "empty" else (8, 2 if case == "mixed-case-distinct" else 1)
    assert tuple(item["reservations"][0][k] for k in ("reserved", "allocated")) == expected, result
else:
    assert item.get("detail_error") and not item["reservations"], result
second = json.loads(scope["main"](subscription_id="sub", offset=result["next_offset"]))
assert second["groups"][0]["name"] == "second" and "detail_error" not in second["groups"][0], second
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-native.json" $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'SRE Agent Native delivery policy' {
    It 'Uses configured delivery through the schedule owner without requiring unavailable tools' {
        $recipe = Get-Content "$PSScriptRoot/../../../templates/sre-agent/extras-native.json" -Raw | ConvertFrom-Json -Depth 100
        $instructions = $recipe.customInstructions
        $instructions | Should -Not -Match 'cost-management-teams_teams_'
        $instructions | Should -Match 'schedule owner makes one final delivery attempt'
        $instructions | Should -Match 'If Teams is not configured or available, return the completed report in the run output'
        $instructions | Should -Match 'Do not prompt for a channel during a scheduled run'
        $instructions | Should -Match 'If a configured delivery attempt fails, mark the task/run failed'
        $instructions | Should -Match 'Do not silently fall back'
    }
}

Describe 'SRE Agent capacity utilization evidence' {
    It 'Reports complete utilization or an explicit group error: <Case>' -ForEach @(
        @{ Case = 'missing-view' }
        @{ Case = 'missing-reservations' }
        @{ Case = 'null-reservations' }
        @{ Case = 'missing-utilization' }
        @{ Case = 'missing-capacity' }
        @{ Case = 'boolean-capacity' }
        @{ Case = 'negative-capacity' }
        @{ Case = 'missing-allocated' }
        @{ Case = 'null-allocated' }
        @{ Case = 'invalid-vm' }
        @{ Case = 'blank-vm' }
        @{ Case = 'malformed-vm' }
        @{ Case = 'mixed-reservations' }
        @{ Case = 'mixed-malformed' }
        @{ Case = 'empty-group' }
        @{ Case = 'empty' }
        @{ Case = 'idle' }
        @{ Case = 'allocated' }
        @{ Case = 'scale-set' }
        @{ Case = 'mixed-case' }
        @{ Case = 'duplicate-vm' }
        @{ Case = 'mixed-case-duplicate' }
        @{ Case = 'mixed-case-reservations' }
    ) {
        $python = if ($IsWindows) { 'python' } else { 'python3' }
        $fixture = @'
import copy, json, sys
from unittest.mock import Mock

with open(sys.argv[1], encoding="utf-8") as recipe:
    tools = json.load(recipe)["tools"]
code = next(t["spec"]["functionCode"] for t in tools if t["metadata"]["name"] == "capacity-reservation-groups")
case = sys.argv[2]
prefix = "/subscriptions/sub/resourceGroups/rg/providers/Microsoft.Compute/capacityReservationGroups/"
groups = [{"name": name, "id": prefix + name} for name in ("first", "second")]
vm_prefix = "/subscriptions/sub/resourceGroups/rg/providers/Microsoft.Compute/"
valid = {"name": "r1", "utilizationInfo": {"currentCapacity": 8, "virtualMachinesAllocated": [
    {"id": vm_prefix + "virtualMachines/a"}, {"id": vm_prefix + "virtualMachines/b"}
]}}
detail = {"properties": {"instanceView": {"capacityReservations": [copy.deepcopy(valid)]}}}
reservations = detail["properties"]["instanceView"]["capacityReservations"]
utilization = reservations[0]["utilizationInfo"]
if case == "missing-view": detail["properties"].pop("instanceView")
elif case == "missing-reservations": detail["properties"]["instanceView"].pop("capacityReservations")
elif case == "null-reservations": detail["properties"]["instanceView"]["capacityReservations"] = None
elif case == "missing-utilization": reservations[0].pop("utilizationInfo")
elif case == "missing-capacity": utilization.pop("currentCapacity")
elif case == "boolean-capacity": utilization["currentCapacity"] = True
elif case == "negative-capacity": utilization["currentCapacity"] = -1
elif case == "missing-allocated": utilization.pop("virtualMachinesAllocated")
elif case == "null-allocated": utilization["virtualMachinesAllocated"] = None
elif case == "invalid-vm": utilization["virtualMachinesAllocated"] = [{}]
elif case == "blank-vm": utilization["virtualMachinesAllocated"] = [{"id": " "}]
elif case == "malformed-vm": utilization["virtualMachinesAllocated"] = [{"id": "not-an-arm-resource-id"}]
elif case == "mixed-reservations": reservations.append({"name": "r2", "utilizationInfo": {"currentCapacity": 8}})
elif case == "mixed-malformed": reservations.append({"name": "r2", "utilizationInfo": {
    "currentCapacity": 8, "virtualMachinesAllocated": [{"id": "not-an-arm-resource-id"}]
}})
elif case == "empty-group": reservations.clear()
elif case == "empty": utilization.update(currentCapacity=0, virtualMachinesAllocated=[])
elif case == "idle": utilization["virtualMachinesAllocated"] = []
elif case == "scale-set": utilization["virtualMachinesAllocated"] = [
    {"id": vm_prefix + "virtualMachineScaleSets/vmss/virtualMachines/0"}
]
elif case == "mixed-case": utilization["virtualMachinesAllocated"] = [
    {"id": (vm_prefix + "virtualMachines/a").upper()}
]
elif case in ("duplicate-vm", "mixed-case-duplicate", "mixed-case-reservations"):
    vm_id = vm_prefix + "virtualMachines/a"
    utilization["virtualMachinesAllocated"] = [{"id": vm_id}]
    duplicate = {"id": vm_id if case == "duplicate-vm" else vm_id.upper()}
    if case == "mixed-case-reservations":
        reservations.append({"name": "r2", "utilizationInfo": {
            "currentCapacity": 8, "virtualMachinesAllocated": [duplicate]
        }})
    else:
        utilization["virtualMachinesAllocated"].append(duplicate)

def get(url, **kwargs):
    if "/capacityReservationGroups?" in url:
        payload = {"value": groups}
    elif "/first?" in url:
        payload = detail
    elif "/second?" in url:
        payload = {"properties": {"instanceView": {"capacityReservations": [copy.deepcopy(valid)]}}}
    else:
        raise AssertionError(url)
    return Mock(**{"json.return_value": payload})

sys.modules["azure"] = Mock()
sys.modules["azure.identity"] = Mock()
http = sys.modules["requests"] = Mock()
http.get.side_effect = get
scope = {}
exec(code, scope)
result = scope["main"](subscription_id="sub")
assert "error" not in result, result
items = result["capacity_reservation_groups"]
assert items[-1]["name"] == "second", result
if case in ("empty-group", "empty", "idle", "allocated", "scale-set", "mixed-case",
            "duplicate-vm", "mixed-case-duplicate", "mixed-case-reservations"):
    assert len(items) == 2 and not result.get("errors"), result
    expected = {"empty-group": (0, 0, 0), "empty": (0, 0, 0), "idle": (8, 0, 8),
                "allocated": (8, 2, 6), "scale-set": (8, 1, 7), "mixed-case": (8, 1, 7),
                "duplicate-vm": (8, 1, 7), "mixed-case-duplicate": (8, 1, 7),
                "mixed-case-reservations": (16, 1, 14)}[case]
    assert tuple(items[0][key] for key in ("reserved_count", "allocated_count", "waste_count")) == expected, result
    expected_pct = round(expected[1] / expected[0] * 100, 2) if expected[0] else None
    assert items[0]["utilization_pct"] == expected_pct, result
    if case in ("duplicate-vm", "mixed-case-duplicate", "mixed-case-reservations"):
        assert len(items[0]["virtual_machines_allocated"]) == 1, result
        assert items[0]["virtual_machines_allocated"][0] in (vm_id, vm_id.upper()), result
        assert all(row["allocated_count"] == 1 and row["waste_count"] == 7
                   and row["utilization_pct"] == 12.5 for row in items[0]["reservation_utilization"]), result
else:
    assert len(items) == 1, result
    assert len(result.get("errors", [])) == 1 and result["errors"][0]["name"] == "first", result
    assert "utilization" in result["errors"][0]["error"].lower(), result
'@
        $output = & $python -I -c $fixture "$PSScriptRoot/../../../templates/sre-agent/extras-hub.json" $Case 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
    }
}

Describe 'Build-SreAgentRecipe' {
    BeforeAll {
        $builder = Join-Path $PSScriptRoot '../../../scripts/Build-SreAgentRecipe.ps1'
        $inputs = @{
            'bicep/apply-extras.sh' = "#!/bin/sh`nprintf '%s\n' recipe`n"
            'extras-native.json'   = "{`n  `"mode`": `"native`"`n}`n"
            'extras-hub.json'      = "{`n  `"mode`": `"hub`"`n}`n"
        }
        $archives = @{}

        foreach ($variant in 'lf', 'repeat', 'crlf')
        {
            $destination = Join-Path $TestDrive $variant
            New-Item -Path (Join-Path $destination 'bicep') -ItemType Directory -Force | Out-Null
            foreach ($path in $inputs.Keys)
            {
                $text = $inputs[$path]
                if ($variant -eq 'crlf')
                {
                    $text = $text.Replace("`n", "`r`n")
                }
                [IO.File]::WriteAllText((Join-Path $destination $path), $text)
            }

            & $builder -DestDir $destination
            $archives[$variant] = Get-ChildItem -LiteralPath $destination -Filter '*.zip' -File
        }
    }

    It 'Extracts exactly the three recipe files at the archive root' {
        $extracted = Join-Path $TestDrive 'extracted'
        [IO.Compression.ZipFile]::ExtractToDirectory($archives.crlf.FullName, $extracted)

        Get-ChildItem -LiteralPath $extracted -Force -Name | Sort-Object |
            Should -BeExactly @('apply-extras.sh', 'extras-hub.json', 'extras-native.json')
        foreach ($path in $inputs.Keys)
        {
            $name = [IO.Path]::GetFileName($path)
            [IO.File]::ReadAllText((Join-Path $extracted $name)) | Should -BeExactly $inputs[$path]
        }
    }

    It 'Uses a zero host OS byte in each central directory header' {
        $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($archives.lf.FullName))
        try
        {
            # The end-of-central-directory record ends in a two-byte comment length.
            $reader.BaseStream.Position = $reader.BaseStream.Length - 22
            $reader.ReadUInt32() | Should -Be 0x06054b50
            $reader.BaseStream.Position += 6
            $entryCount = $reader.ReadUInt16()
            $entryCount | Should -Be 3
            $reader.BaseStream.Position += 4
            $reader.BaseStream.Position = $reader.ReadUInt32()

            for ($i = 0; $i -lt $entryCount; $i++)
            {
                $reader.ReadUInt32() | Should -Be 0x02014b50
                $reader.BaseStream.Position++
                $reader.ReadByte() | Should -Be 0

                # The fixed header is followed by the name, extra field, and comment.
                $reader.BaseStream.Position += 22
                $variableLength = $reader.ReadUInt16() + $reader.ReadUInt16() + $reader.ReadUInt16()
                $reader.BaseStream.Position += 12 + $variableLength
            }
        }
        finally
        {
            $reader.Dispose()
        }
    }

    It 'Publishes the archive SHA-256 and matching release asset URI' {
        $archive = $archives.lf
        $release = Get-Content -LiteralPath (Join-Path $archive.DirectoryName 'recipe-release.json') -Raw | ConvertFrom-Json
        $hash = (Get-FileHash -LiteralPath $archive.FullName -Algorithm SHA256).Hash.ToLowerInvariant()

        $release.sha256 | Should -BeExactly $hash
        $archive.Name | Should -BeExactly "sre-agent-recipe-$hash.zip"
        $release.uri | Should -MatchExactly "^https://github\.com/microsoft/finops-toolkit/releases/download/[^/]+/sre-agent-recipe-$hash\.zip$"
    }

    It 'Produces identical archive bytes across repeated builds and LF and CRLF inputs' {
        $expected = [Convert]::ToBase64String([IO.File]::ReadAllBytes($archives.lf.FullName))
        foreach ($variant in 'repeat', 'crlf')
        {
            [Convert]::ToBase64String([IO.File]::ReadAllBytes($archives[$variant].FullName)) |
                Should -BeExactly $expected -Because "the $variant build must match the first LF build"
        }
    }
}
