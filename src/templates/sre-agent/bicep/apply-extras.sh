#!/usr/bin/env bash
# apply-extras.sh
#
# Applies agent configuration via ARM sub-resources (preferred) or data-plane.
#
# Two auth paths:
#
#   1. ARM resources (such as connectors) use `az rest` with a management-plane token.
#
#   2. Data-plane resources (such as scheduled tasks, plug-ins, and repos)
#      require a token for the audience https://azuresre.dev.
#      Native and Hub setup stop before making changes if this token is unavailable.
#
# Auth:
#   ARM calls         → `az login` (control-plane token, always available)
#   data-plane calls  → token with audience https://azuresre.dev
#                       (`az account get-access-token --resource ...`)
#
# Repo auth (GitHub / ADO):
#   GitHub — two paths, the script picks based on what env vars are set:
#     1. OAuth (default): no env vars needed. Script prints a sign-in URL at the
#        end. Click it, approve in the browser, GitHub redirects back to the
#        agent and the token is stored. No secrets in env.
#     2. PAT (optional, headless): export GITHUB_PAT=ghp_xxx before running.
#        Script POSTs the PAT silently — no browser.
#   ADO — set $ADO_PAT, $ADO_USE_AAD=1, or $ADO_USE_MI=1 (with $ADO_ORG).
#
# Usage:
#   costSourceMode=Native ./apply-extras.sh <subscription-id> <resource-group> <agent-name> extras-native.json
#   costSourceMode=Hub finopsHubClusterUri=https://example-cluster.eastus2.kusto.windows.net/Hub \
#     ./apply-extras.sh <subscription-id> <resource-group> <agent-name> extras-hub.json
#
# For a manual rerun, use the deployed costSourceMode and its matching extras JSON file.
# Set finopsHubClusterUri to the ADX database URI or Fabric Hub MCP Server URI.

set -euo pipefail

SUB="${1:?subscription-id required}"
RG="${2:?resource-group required}"
AGENT="${3:?agent-name required}"
FILE="${4:-extras.parameters.json}"
FORCE=""
for arg in "$@"; do
  if [[ "$arg" == "--force" ]]; then FORCE="true"; fi
done

[[ -f "$FILE" ]] || { echo "extras file not found: $FILE" >&2; exit 1; }
command -v jq    >/dev/null || { echo "jq is required"    >&2; exit 1; }
command -v curl  >/dev/null || { echo "curl is required"  >&2; exit 1; }
jq -e '(.skills // [] | length) == 0' "$FILE" >/dev/null ||
  { echo "Inline skill content is not supported. Install skills from their marketplaces." >&2; exit 1; }

API_VERSION="2025-05-01-preview"
ARM_BASE="https://management.azure.com/subscriptions/${SUB}/resourceGroups/${RG}/providers/Microsoft.App/agents/${AGENT}"

# Look up the data-plane endpoint and the agent's user-assigned MI (we use it
# as the connector identity).
AGENT_JSON=$(az rest -m GET --url "${ARM_BASE}?api-version=${API_VERSION}" -o json 2>/dev/null || echo "{}")
AGENT_ENDPOINT=$(echo "$AGENT_JSON" | jq -r '.properties.agentEndpoint // empty')
AGENT_UAMI=$(echo "$AGENT_JSON" | jq -r '.identity.userAssignedIdentities | keys[0] // empty')
if [[ -z "$AGENT_ENDPOINT" || "$AGENT_ENDPOINT" == "null" ]]; then
  echo "Could not resolve agent endpoint. Is ${AGENT} provisioned in ${RG}?" >&2
  exit 1
fi
echo "Agent endpoint: ${AGENT_ENDPOINT}"
[[ -n "$AGENT_UAMI" ]] && echo "Agent UAMI:     ${AGENT_UAMI##*/}"

# ---------------------------------------------------------------------------
# The deployment script identity can take time to obtain a data-plane token.
# ---------------------------------------------------------------------------
DP_TOKEN_AVAILABLE=false
DP_SKIPPED_ITEMS=()
_dp_token() { az account get-access-token --resource https://azuresre.dev --query accessToken -o tsv 2>/dev/null; }
for attempt in $(seq 1 12); do
  if token=$(_dp_token) && [[ "$token" == *[![:space:]]* ]]; then
    DP_TOKEN_AVAILABLE=true
    echo "Data-plane:     token available"
    break
  fi
  [[ "$attempt" -eq 12 ]] || sleep 5
done
unset token
if [[ "$DP_TOKEN_AVAILABLE" != true ]]; then
  if [[ "${costSourceMode:-}" == Native || "${costSourceMode:-}" == Hub ]]; then
    echo "FAILED — The ${costSourceMode} profile requires an Azure SRE Agent data-plane token (audience https://azuresre.dev). Restore data-plane access and rerun setup." >&2
    exit 1
  fi
  echo "Data-plane:     token unavailable; setup will fail if any profile items are skipped." >&2
fi

# ---------------------------------------------------------------------------
# Helper: PUT an ARM sub-resource with base64-encoded value envelope.
# Used for incidentFilters, scheduledTasks, commonPrompts.
# Body: { properties: { value: "<base64 of JSON spec>" } }
# ---------------------------------------------------------------------------
arm_put_subresource() {
  local type="$1" name="$2" spec_json="$3"
  local url="${ARM_BASE}/${type}/${name}?api-version=${API_VERSION}"
  local encoded
  encoded=$(printf '%s' "$spec_json" | base64)
  local tmp
  tmp=$(mktemp)
  printf '{"properties":{"value":"%s"}}' "$encoded" > "$tmp"
  echo "  ARM PUT ${type}/${name}"
  local result
  result=$(az rest -m PUT --url "$url" --body "@${tmp}" \
       --headers "Content-Type=application/json" -o json 2>&1) && {
    echo "    ok"
  } || {
    echo "    FAILED — $(echo "$result" | grep -o '"message":"[^"]*"' | head -1 | cut -d'"' -f4)"
  }
  rm -f "$tmp"
}

# ---------------------------------------------------------------------------
# Helper: PUT an ARM connector sub-resource (native properties, no base64).
# Used for MCP connectors, KnowledgeFile connectors.
# Body: { properties: { dataConnectorType, dataSource, extendedProperties, ... } }
# ---------------------------------------------------------------------------
arm_put_connector() {
  local name="$1" body_json="$2" api_version="${3:-$API_VERSION}"
  local url="${ARM_BASE}/connectors/${name}?api-version=${api_version}"
  local headers=("Content-Type=application/json")
  if [[ "${4:-}" == "create-only" ]]; then
    headers+=("If-None-Match=*")
  fi
  local tmp
  tmp=$(mktemp)
  printf '%s' "$body_json" > "$tmp"
  echo "  ARM PUT connectors/${name}"
  local status=0
  az rest -m PUT --url "$url" --body "@${tmp}" \
       --headers "${headers[@]}" --output none >/dev/null 2>&1 || status=$?
  rm -f "$tmp"
  if [[ "$status" -ne 0 ]]; then
    echo "    FAILED to configure connector ${name} (Azure CLI exit code ${status})." >&2
    return "$status"
  fi
  echo "    ok"
}

# ---------------------------------------------------------------------------
# Helper: build tar.gz from an inline files array, upload to data-plane.
# files JSON shape: [ { "path": "general.md", "content": "..." }, ... ]
# ---------------------------------------------------------------------------
dataplane_upload_tarball() {
  local label="$1" url="$2" files_json="$3"
  local stage tarball token
  stage=$(mktemp -d)
  trap 'rm -rf "$stage"' RETURN

  local n
  n=$(printf '%s' "$files_json" | jq 'length')
  for i in $(seq 0 $((n - 1))); do
    local p c full
    p=$(printf '%s' "$files_json" | jq -r --argjson i "$i" '.[$i].path')
    c=$(printf '%s' "$files_json" | jq -r --argjson i "$i" '.[$i].content')
    full="${stage}/${p}"
    mkdir -p "$(dirname "$full")"
    printf '%s' "$c" > "$full"
  done

  tarball=$(mktemp -t extras.XXXXXX.tar.gz)
  tar -czf "$tarball" -C "$stage" .

  token=$(az account get-access-token --resource https://azuresre.dev \
    --query accessToken -o tsv 2>/dev/null) || {
      echo "    FAILED — could not get data-plane token (audience https://azuresre.dev)"
      rm -f "$tarball"
      return 1
    }

  echo "  data-plane POST ${label}  ($n file$([[ $n -eq 1 ]] || echo s))"
  if curl -sS -f -X POST "$url" \
       -H "Authorization: Bearer ${token}" \
       -H "Content-Type: application/gzip" \
       --data-binary "@${tarball}" >/dev/null; then
    echo "    ok"
  else
    echo "    FAILED — POST ${url}"
  fi
  rm -f "$tarball"
}

# ---------------------------------------------------------------------------
# Helper: upload one file via multipart/form-data to AgentMemory.
# Used for `knowledge` entries (RAG-indexed via Azure AI Search).
# Each call uploads ONE file; service caps: ≤16MB/file, ≤100MB/request.
# Supports inline `content` (text) or `localPath` (binary).
# ---------------------------------------------------------------------------
dataplane_upload_multipart() {
  local label="$1" url="$2" filename="$3" mime="$4" trigger="$5" src_path="$6"
  local token
  token=$(_dp_token) || { echo "    FAILED — could not get data-plane token"; return 1; }

  echo "  data-plane multipart POST ${label} (${filename})"
  if curl -sS -f -X POST "${url}?triggerIndexing=${trigger}" \
       -H "Authorization: Bearer ${token}" \
       -F "files=@${src_path};filename=${filename};type=${mime}" >/dev/null; then
    echo "    ok"
  else
    echo "    FAILED — POST ${url}"
    return 1
  fi
}

# ---------------------------------------------------------------------------
# Helper: POST a plugin marketplace or installation document (data-plane v2).
# ---------------------------------------------------------------------------
dataplane_post_json() {
  local label="$1" url="$2" body_json="$3"
  local token
  token=$(_dp_token) || { echo "    FAILED — could not get data-plane token"; return 1; }
  echo "  data-plane POST ${label}"
  if curl -sS -f -X POST "$url" \
       -H "Authorization: Bearer ${token}" \
       -H "Content-Type: application/json" \
       --data "$body_json" >/dev/null; then
    echo "    ok"
  else
    echo "    FAILED — POST ${url}"
  fi
}

dataplane_request() {
  local method="$1" url="$2" token result status attempt
  shift 2
  if ! token=$(_dp_token) || [[ "$token" != *[![:space:]]* ]]; then
    echo "FAILED — Could not get an Azure SRE Agent data-plane token." >&2
    return 1
  fi
  local attempts=12 retry_status='503|429'
  if [[ "$url" == */plugins/marketplaces/*/skills ]]; then
    attempts=61
    retry_status='503|429|404'
  elif [[ "$method" == POST && "$url" == */plugins/marketplaces/*/install ]]; then
    attempts=61
  fi
  for attempt in $(seq 1 "$attempts"); do
    result=$(curl -sS -w "\n%{http_code}" -X "$method" "$url" \
      -H "Authorization: Bearer ${token}" "$@") || return 1
    status=${result##*$'\n'}
    [[ "$attempt" -lt "$attempts" ]] || break
    if [[ "$method" == GET && "$status" =~ ^($retry_status)$ ]]; then
      sleep 5
    # Skills can be listed before the marketplace clone has a commit to pin.
    elif [[ "$method" == POST && "$url" == */plugins/marketplaces/*/install && "$status" == 400 &&
            "$result" == *"has no commit hash available (status: NotStarted)"* ]]; then
      echo "  Waiting for the marketplace source commit before installation." >&2
      sleep 5
    else
      break
    fi
  done
  printf '%s\n' "$result"
}

dataplane_json() {
  local method="$1" url="$2" body="${3:-}" body_file result status
  body_file=$(mktemp)
  printf '%s' "$body" > "$body_file"
  result=$(dataplane_request "$method" "$url" -H "Content-Type: application/json" \
    --data-binary "@${body_file}" "${@:4}") || { rm -f "$body_file"; return 1; }
  rm -f "$body_file"
  status=${result##*$'\n'}
  if [[ ! "$status" =~ ^2 ]]; then
    printf 'FAILED - %s %s (HTTP %s)\n%s\n' "$method" "$url" "$status" "$(printf '%s\n' "$result" | sed '$d')" >&2
    return 1
  fi
  printf '%s\n' "$result" | sed '$d'
}

profile_conflict() {
  echo "FAILED — Deploy a new agent to switch from FinOps hubs to Microsoft Cost Management." >&2
  exit 1
}

canonical_hub_uri() {
  local uri="$1" authority host port path path_lower
  local guid='[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}'
  if [[ "$uri" =~ ^https://api\.fabric\.microsoft\.com/v1/mcp/dataPlane/workspaces/$guid/items/$guid/kqlEndpoint$ ]]; then
    printf '%s' "$uri"
    return
  fi
  [[ "$uri" =~ ^[Hh][Tt][Tt][Pp][Ss]://([^/?#]+)(/[^?#]*)$ ]] || return 1
  authority="${BASH_REMATCH[1]}"
  path="${BASH_REMATCH[2]}"
  [[ "$authority" =~ ^([A-Za-z0-9.-]+)(:([0-9]+))?$ ]] || return 1
  host=$(printf '%s' "${BASH_REMATCH[1]}" | tr '[:upper:]' '[:lower:]')
  port="${BASH_REMATCH[3]:-}"
  host="${host%.}"
  path="${path%/}"
  path_lower=$(printf '%s' "$path" | tr '[:upper:]' '[:lower:]')
  [[ "$host" == *.kusto.windows.net && "$host" != *..* && "$host" != .* && "$path_lower" == "/hub" ]] || return 1
  if [[ -n "$port" && "$port" != 443 ]]; then host="${host}:${port}"; fi
  printf 'https://%s/Hub' "$host"
}

connector_cluster_uri() {
  jq -r '.properties | .dataSource // .extendedProperties.clusterUri // .extendedProperties.databaseUri // .extendedProperties.endpoint // .endpoint // empty'
}

configure_fabric_recipe() {
  local output="$1"
  jq --arg endpoint "$REQUESTED_CLUSTER" '
    [.tools[] | select(.spec.type == "KustoTool")] as $queries |
    [$queries[].metadata.name] as $names |
    .knowledge += [{
      filename:"finops-hub-queries.md", mimeType:"text/markdown",
      content:($queries | map("## \(.metadata.name)\n\(.spec.description)\n```kql\n\(.spec.query)\n```") | join("\n\n"))
    }] |
    .tools |= map(select(.spec.type != "KustoTool")) |
    .toolOverrides |= map(select(.name != "KustoClient")) |
    .toolPermissions.allow -= ["KustoClient"] |
    .connectors += [{name:"finops-hub-fabric",properties:{
      dataConnectorType:"Mcp",dataSource:$endpoint,identity:"system",
      extendedProperties:{type:"http",endpoint:$endpoint,authType:"AzureARM",
        armScope:"https://api.fabric.microsoft.com/.default",selectedTools:["executeQuery"]}
    }}] |
    (.subagents[] | select(.metadata.name == "ftk-database-query" or .metadata.name == "ftk-hubs-agent") | .spec) |= (
      .tools -= $names |
      .mcpTools += ["finops-hub-fabric_executeQuery"] |
      .instructions |= (gsub("attached FinOps Hub Kusto query tooling|attached Kusto tools|direct REST tool"; "Fabric eventhouse MCP server") +
        "\nFor Fabric, named Hub queries are KQL templates, not callable tools. Find the requested template in finops-hub-queries.md with SearchMemory. Substitute the scoped ##parameters## and call finops-hub-fabric_executeQuery with kqlQuery and maxRecords. Use only the configured Hub item. Report missing templates or query failures explicitly.")
    ) |
    (.scheduledTasks[].spec.prompt) |= (
      gsub("an assigned read-only Kusto tool through `finops-hub-kusto`"; "`finops-hub-fabric_executeQuery` for a read-only query") |
      gsub("Kusto connector|direct REST|FinOps Hub cluster URI and Hub database|connected cluster URI, database"; "Fabric eventhouse MCP server") |
      . + "\nOn Fabric, ask the assigned specialist to run named Hub queries as KQL templates through Fabric MCP, not as Kusto tools."
    )
  ' "$FILE" > "$output"
}

PROFILE_TAG="finops-toolkit-cost-source"
CLUSTER_TAG="finops-toolkit-hub-cluster"
HEALTH_TAG="finops-toolkit-hub-health-pending"
INSTALLED_PROFILE=""
INSTALLED_CLUSTER=""
REQUESTED_CLUSTER=""
set_profile_tags() {
  local setup_complete="${1:-false}" profile_tags tag_file
  profile_tags=$(jq -c --arg profile "${costSourceMode:-}" --arg profile_tag "$PROFILE_TAG" \
    --arg cluster_tag "$CLUSTER_TAG" --arg cluster "$REQUESTED_CLUSTER" \
    --arg health_tag "$HEALTH_TAG" --argjson setup_complete "$setup_complete" \
    '(.tags // {}) | if $profile != "" then .[$profile_tag] = $profile else . end |
      if $profile == "Hub" and $cluster != "" then .[$cluster_tag] = $cluster else . end |
      if $setup_complete then del(.[$health_tag]) else . end' <<< "$AGENT_JSON")
  if [[ "$profile_tags" != "$(jq -c '.tags // {}' <<< "$AGENT_JSON")" ]]; then
    tag_file=$(mktemp)
    jq -n --argjson tags "$profile_tags" '{tags:$tags}' > "$tag_file"
    if ! az rest -m PATCH --url "${ARM_BASE}?api-version=${API_VERSION}" --headers "Content-Type=application/json" \
      --body "@${tag_file}" --output none; then
      rm -f "$tag_file"
      echo "FAILED — Could not record FinOps state on the agent." >&2
      return 1
    fi
    rm -f "$tag_file"
    AGENT_JSON=$(jq -c --argjson tags "$profile_tags" '.tags = $tags' <<< "$AGENT_JSON")
  fi
}
if [[ "${costSourceMode:-}" == Native || "${costSourceMode:-}" == Hub ]]; then
  # Profile-specific schedules and access aren't removed by incremental deployments.
  connectors=$(az rest -m GET --url "${ARM_BASE}/connectors?api-version=2026-07-01" -o json)
  jq -e 'if (.value | type) != "array" or (.nextLink // "") != "" then
    error("Could not verify the full list of existing connectors.") else true end' <<< "$connectors" >/dev/null
  INSTALLED_PROFILE=$(jq -r --arg tag "$PROFILE_TAG" '.tags[$tag] // empty' <<< "$AGENT_JSON")
  INSTALLED_CLUSTER=$(jq -r --arg tag "$CLUSTER_TAG" '.tags[$tag] // empty' <<< "$AGENT_JSON")
  if [[ -n "$INSTALLED_PROFILE" ]]; then
    case "$(printf '%s' "$INSTALLED_PROFILE" | tr '[:upper:]' '[:lower:]')" in
      native) INSTALLED_PROFILE="Native" ;;
      hub) INSTALLED_PROFILE="Hub" ;;
      *) echo "FAILED — Invalid ${PROFILE_TAG} agent tag: ${INSTALLED_PROFILE}." >&2; exit 1 ;;
    esac
  fi
  hub_connector=$(jq -c '[.value[] | select((.name | ascii_downcase) == "finops-hub-kusto" or (.name | ascii_downcase) == "finops-hub-fabric")][0] // null' <<< "$connectors")
  # An upgrade keeps the Native Teams connection, so its name doesn't identify the profile.
  if [[ "$costSourceMode" == Native ]]; then
    if [[ "$INSTALLED_PROFILE" == Hub || -n "$INSTALLED_CLUSTER" || "$hub_connector" != null ]] ||
      jq -e 'any(.value[]; (.name | ascii_downcase) == "finops-hubs-teams")' <<< "$connectors" >/dev/null; then
      profile_conflict
    fi
    existing_tasks=$(dataplane_json GET "${AGENT_ENDPOINT}/api/v2/extendedAgent/scheduledtasks")
    has_hub_health_task=$(jq -r 'if (.value | type) != "array" or (.nextLink // "") != "" then
      error("Could not verify the full list of existing scheduled tasks.") else
      any(.value[]; (.name | ascii_downcase) == "hubshealthcheck") end' <<< "$existing_tasks")
    if [[ "$has_hub_health_task" == true ]]; then
      profile_conflict
    fi
  fi
  if [[ "$costSourceMode" == Hub ]]; then
    REQUESTED_CLUSTER="${finopsHubClusterUri:?Hub mode requires a configured database URI}"
    if ! canonical_requested=$(canonical_hub_uri "$REQUESTED_CLUSTER"); then
      echo "FAILED — Invalid FinOps hub database URI: ${REQUESTED_CLUSTER}." >&2
      exit 1
    fi
    connector_name=finops-hub-kusto
    if [[ "$REQUESTED_CLUSTER" == https://api.fabric.microsoft.com/* ]]; then
      connector_name=finops-hub-fabric
      fabric_recipe=$(mktemp)
      trap 'rm -f "$fabric_recipe"' EXIT
      configure_fabric_recipe "$fabric_recipe"
      FILE="$fabric_recipe"
    fi
    if [[ "$hub_connector" != null ]]; then
      if [[ "$(jq -r '.name | ascii_downcase' <<< "$hub_connector")" != "$connector_name" ]]; then
        echo "FAILED — Deploy a new agent to change Hub backends." >&2
        exit 1
      fi
      if [[ -z "$INSTALLED_CLUSTER" ]]; then
        INSTALLED_CLUSTER=$(connector_cluster_uri <<< "$hub_connector")
        if [[ -z "$INSTALLED_CLUSTER" ]]; then
          existing_hub=$(dataplane_json GET "${AGENT_ENDPOINT}/api/v2/extendedAgent/connectors/${connector_name}")
          INSTALLED_CLUSTER=$(connector_cluster_uri <<< "$existing_hub")
        fi
      fi
      if [[ -z "$INSTALLED_CLUSTER" ]]; then
        echo "FAILED — Cannot verify the installed Hub cluster. ARM hides the connector URI; restore data-plane access or set ${CLUSTER_TAG} to the verified URI before redeploying." >&2
        exit 1
      fi
    fi
    if [[ -n "$INSTALLED_CLUSTER" ]]; then
      if ! canonical_installed=$(canonical_hub_uri "$INSTALLED_CLUSTER"); then
        echo "FAILED — Invalid installed FinOps hub database URI: ${INSTALLED_CLUSTER}." >&2
        exit 1
      fi
      if [[ "$canonical_installed" != "$canonical_requested" ]]; then
        echo "FAILED — This agent is already configured for a different FinOps hub cluster. Deploy a new agent or restore the original cluster URI; existing database grants are not removed." >&2
        exit 1
      fi
    fi
  fi
  # Record the selected profile before applying its definitions.
  set_profile_tags
  if [[ "$costSourceMode" == Hub && "$connector_name" == finops-hub-kusto && "$hub_connector" == null ]]; then
    hub_connector=$(jq -nc --arg uri "$REQUESTED_CLUSTER" \
      '{properties:{dataConnectorType:"Kusto", dataSource:$uri, identity:"system"}}')
    arm_put_connector finops-hub-kusto "$hub_connector" 2026-07-01 create-only
  fi
fi

custom_instructions=$(jq -c '.customInstructions | select(type == "string") | {instructions: .}' "$FILE")
if [[ -n "$custom_instructions" ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == true ]]; then
    dataplane_json PUT "${AGENT_ENDPOINT}/api/v2/agent/customInstructions" "$custom_instructions" >/dev/null
    echo "  ok custom instructions"
  else
    DP_SKIPPED_ITEMS+=("customInstructions")
  fi
fi

test_plugin_installation() {
  local installations="$1" spec="$2" commit="$3"
  printf '%s\n%s\n' "$installations" "$spec" | jq -e --arg commit "$commit" -s '
    (.[0].value // .[0]) as $items | .[1] as $wanted |
    [$items[] | select(.spec.pluginName == $wanted.pluginName) |
      select(if $wanted.marketplaceName then .spec.marketplaceName == $wanted.marketplaceName
        else .spec.marketplaceName == null and .spec.source.repo == $wanted.sourceUrl end)] |
    length == 1 and (.[0].spec |
      .autoUpdate == false and (.sourceCommit | type == "string" and length > 0) and
      ($commit == "" or .sourceCommit == $commit) and
      ([.importedSkills[] | .sourceSkillName // .skillName] | unique) as $actual |
      all($wanted.expectedSkills[]; . as $skill | $actual | index($skill) != null))
  ' >/dev/null
}

install_plugin() {
  local item="$1" operation spec name url current plugin marketplace actual body commit="" refs source_ref source_url remote existing install_url attempt
  operation=$(printf '%s' "$item" | jq -r '.operation // "record"')
  spec=$(printf '%s' "$item" | jq -c '.spec')
  name=$(printf '%s' "$item" | jq -r '.name')
  url="${AGENT_ENDPOINT}/api/v2/plugins/installations"
  if [[ "$operation" != "install-direct" && "$operation" != "install-from-marketplace" ]]; then
    body=$(printf '%s' "$item" | jq -c '{metadata:{name:.name},spec:.spec}')
    dataplane_json POST "$url" "$body" >/dev/null
    return
  fi
  printf '%s' "$spec" | jq -e '.pluginName != null and (.expectedSkills | length > 0) and (.autoUpdate // false) == false' >/dev/null ||
    { echo "Invalid commit-pinned plugin installation: $name" >&2; return 1; }
  plugin=$(printf '%s' "$spec" | jq -r '.pluginName | @uri')
  if [[ "$operation" == "install-direct" ]]; then
    source_url=$(printf '%s' "$spec" | jq -er '.sourceUrl')
    source_ref=$(printf '%s' "$spec" | jq -r '.sourceRef // empty')
    if [[ -n "$source_ref" ]]; then
      remote="${source_url#https://github.com/}"
      remote="${remote%.git}"
      [[ "$remote" =~ ^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$ ]] ||
        { echo "sourceRef requires a github.com owner/repo sourceUrl" >&2; return 1; }
      refs=$(git ls-remote --symref "https://github.com/${remote}.git" HEAD "refs/heads/${source_ref}")
      [[ "$(printf '%s\n' "$refs" | awk '$1 == "ref:" {print $2}')" == "refs/heads/${source_ref}" ]] ||
        { echo "$source_url must use $source_ref as its default branch for install-direct" >&2; return 1; }
      commit=$(printf '%s\n' "$refs" | awk -v ref="refs/heads/${source_ref}" '$1 != "ref:" && $2 == ref {print $1}')
      [[ "$commit" =~ ^[0-9a-fA-F]{40}$ ]] || { echo "Could not resolve $source_ref" >&2; return 1; }
    fi
    body=$(printf '%s' "$spec" | jq -c '{sourceUrl,pathInRepo:(.pathInRepo // "")}')
    install_url="${AGENT_ENDPOINT}/api/v2/plugins/install-direct"
  fi
  current=$(dataplane_json GET "$url")
  if test_plugin_installation "$current" "$spec" "$commit"; then
    echo "  installation/${name}: already installed"
    return
  fi
  existing=$(printf '%s\n%s\n' "$current" "$spec" | jq -rs '
    (.[0].value // .[0]) as $items | .[1] as $wanted |
    $items[] | select(.spec.pluginName == $wanted.pluginName) |
    select(if $wanted.marketplaceName then .spec.marketplaceName == $wanted.marketplaceName
      else .spec.marketplaceName == null and .spec.source.repo == $wanted.sourceUrl end) | .metadata.name | @uri')
  if [[ -n "$existing" ]]; then
    if [[ -n "$commit" ]] && test_plugin_installation "$current" "$spec" ""; then
      dataplane_json DELETE "${url}/${existing}" >/dev/null
    else
      echo "Installation $name exists with unexpected skills or pinning" >&2
      return 1
    fi
  fi
  if [[ "$operation" == "install-from-marketplace" ]]; then
    marketplace=$(printf '%s' "$spec" | jq -er '.marketplaceName | select(length > 0) | @uri')
    install_url="${AGENT_ENDPOINT}/api/v2/plugins/marketplaces/${marketplace}/plugins/${plugin}"
    actual=$(dataplane_json GET "${install_url}/skills")
    printf '%s\n%s\n' "$spec" "$actual" | jq -es '
      (.[1].skills | map(if type == "string" then . else .name end) | unique) as $actual |
      all(.[0].expectedSkills[]; . as $skill | $actual | index($skill) != null)
    ' >/dev/null || { echo "Plugin $name does not expose the required skills" >&2; return 1; }
    install_url="${install_url}/install"
    body='{"autoUpdate":false}'
  fi
  dataplane_json POST "$install_url" "$body" >/dev/null
  for attempt in $(seq 1 12); do
    current=$(dataplane_json GET "$url")
    if test_plugin_installation "$current" "$spec" "$commit"; then
      echo "  installation/${name}: installed"
      return
    fi
    sleep 5
  done
  echo "Installation $name was not recorded with the expected commit-pinned skills" >&2
  return 1
}

# ---------------------------------------------------------------------------
# Helper: PUT to v2 extendedAgent dataplane (skills/subagents/commonprompts/etc.).
# Body shape (from Agent.Web/ApiResources/ApiRequestEnvelope.cs):
#   { name, type, tags, properties: <spec> }
# Routes (from Agent.Web/Controllers/v2/ExtendedAgentApiController.cs):
#   PUT /api/v2/extendedAgent/{kind}/{name}
# ---------------------------------------------------------------------------
dataplane_put_extended() {
  local kind="$1" name="$2" type="$3" tags_json="$4" props_json="$5"
  local TOKEN body_file props_file tags_file url
  TOKEN=$(_dp_token)
  props_file=$(mktemp)
  tags_file=$(mktemp)
  body_file=$(mktemp)
  printf '%s' "$props_json" > "$props_file"
  printf '%s' "$tags_json" > "$tags_file"
  jq -nc --arg n "$name" --arg t "$type" \
    --slurpfile tags "$tags_file" --slurpfile props "$props_file" \
    '{name:$n, type:$t, tags:$tags[0], properties:$props[0]}' > "$body_file"
  url="${AGENT_ENDPOINT}/api/v2/extendedAgent/${kind}/$(printf %s "$name" | jq -sRr @uri)"
  local put_result
  put_result=$(curl -sS -w "\n%{http_code}" -X PUT "$url" \
       -H "Authorization: Bearer ${TOKEN}" \
       -H "Content-Type: application/json" \
       --data-binary "@${body_file}" 2>&1)
  local http_code
  http_code=$(echo "$put_result" | tail -1)
  if [[ "$http_code" =~ ^2 ]]; then
    echo "  ok ${kind}/${name}"
    rm -f "$body_file" "$props_file" "$tags_file"
  else
    echo "  FAILED — PUT ${kind}/${name} (HTTP ${http_code})" >&2
    rm -f "$body_file" "$props_file" "$tags_file"
    return 1
  fi
}

# Generic processor for commonPrompts and pluginConfigs entries.
# Each entry: { name, type, tags?, properties }
_process_extended() {
  local jq_key="$1" kind="$2"
  local count name type tags props
  count=$(jq "(.${jq_key} // []) | length" "$FILE")
  [[ "$count" -gt 0 ]] || return 0
  echo "${jq_key}: ${count}"
  for i in $(seq 0 $((count - 1))); do
    name=$(jq -r --argjson i "$i" ".${jq_key}[\$i].name" "$FILE")
    type=$(jq -r --argjson i "$i" ".${jq_key}[\$i].type // \"\"" "$FILE")
    tags=$(jq -c --argjson i "$i" ".${jq_key}[\$i].tags // []" "$FILE")
    props=$(jq -c --argjson i "$i" ".${jq_key}[\$i].properties // {}" "$FILE")
    dataplane_put_extended "$kind" "$name" "$type" "$tags" "$props"
  done
}

echo "Applying extras to ${AGENT} in ${RG}..."

# 1. incidentPlatforms — ARM PATCH on agent resource (not sub-resource PUT)
# This sets the incident management type (AzMonitor, PagerDuty, ServiceNow, etc.)
count=$(jq '.incidentPlatforms // [] | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  echo "incidentPlatforms: ${count}"
  # Use the first platform (agent only supports one at a time)
  platform_type=$(jq -r '.incidentPlatforms[0].spec.platformType // .incidentPlatforms[0].spec.incidentPlatform // empty' "$FILE")
  if [[ -n "$platform_type" ]]; then
    # Check for connectionKey (PagerDuty/ServiceNow need API key)
    conn_key=$(jq -r '.incidentPlatforms[0].spec.connectionKey // empty' "$FILE")
    conn_url=$(jq -r '.incidentPlatforms[0].spec.connectionUrl // empty' "$FILE")
    echo "  ARM PATCH → incidentManagementConfiguration.type=${platform_type}"
    conn_name=$(echo "$platform_type" | tr '[:upper:]' '[:lower:]')
    _patch_file=$(mktemp)
    if [[ -n "$conn_key" ]]; then
      jq -n \
        --arg pt "$platform_type" \
        --arg ck "$conn_key" \
        --arg cn "$conn_name" \
        --arg cu "$conn_url" \
        '{properties:{incidentManagementConfiguration:{type:$pt, connectionKey:$ck, connectionName:$cn, connectionUrl:$cu}}}' > "$_patch_file"
    else
      jq -n \
        --arg pt "$platform_type" \
        --arg cn "$conn_name" \
        --arg cu "$conn_url" \
        '{properties:{incidentManagementConfiguration:{type:$pt, connectionName:$cn, connectionUrl:$cu}}}' > "$_patch_file"
    fi
    if az rest --method PATCH \
      --url "${ARM_BASE}?api-version=${API_VERSION}" \
      --headers "Content-Type=application/json" \
      --body @"$_patch_file" \
      --output none 2>&1; then
      echo "    ok"
    else
      echo "    FAILED — could not set incident platform"
    fi
    rm -f "$_patch_file"
    # Wait for platform to initialize
    echo "  Waiting 30s for platform to initialize..."
    sleep 30
  fi
fi

# 1b. incidentFilters — data-plane PUT
# Route: PUT /api/v2/extendedAgent/incidentFilters/{name}
# Body: { name, type: "IncidentFilter", tags: [], properties: { incidentPlatform, priorities, agentMode, ... } }
count=$(jq '.incidentFilters // [] | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    echo "incidentFilters (response plans): ${count}"
    for i in $(seq 0 $((count - 1))); do
      name=$(jq -r --argjson i "$i" '.incidentFilters[$i].metadata.name' "$FILE")
      spec=$(jq -c --argjson i "$i" '.incidentFilters[$i].spec' "$FILE")

      # Build filter properties
      platform=$(echo "$spec" | jq -r '.incidentPlatform // .platformType // "AzureMonitor"')
      handling=$(echo "$spec" | jq -r 'if .handlingAgent == "" or .handlingAgent == null then "default" else .handlingAgent end')
      props=$(echo "$spec" | jq -c --arg p "$platform" --arg h "$handling" \
        '. + {incidentPlatform: $p, handlingAgent: $h, isEnabled: true}')

      # Data-plane PUT with retry — platform init may still be in progress after PATCH
      filter_ok=false
      for attempt in 1 2 3 4; do
        TOKEN=$(_dp_token)
        body=$(jq -nc --arg n "$name" --argjson props "$props" \
          '{name:$n, type:"IncidentFilter", tags:[], properties:$props}')
        url="${AGENT_ENDPOINT}/api/v2/extendedAgent/incidentFilters/$(printf %s "$name" | jq -sRr @uri)"
        if curl -sS -f -X PUT "$url" \
             -H "Authorization: Bearer ${TOKEN}" \
             -H "Content-Type: application/json" \
             --data "$body" >/dev/null 2>&1; then
          echo "  ok incidentFilters/${name}"
          filter_ok=true
          break
        else
          if [[ $attempt -lt 4 ]]; then
            echo "  incidentFilters/${name} — retry ${attempt}/4 in 30s (platform init)..."
            sleep 30
          else
            echo "  FAILED — PUT incidentFilters/${name}"
          fi
        fi
      done
    done
  else
    echo "incidentFilters: ${count} — ⚠ skipped (no data-plane token)"
    for i in $(seq 0 $((count - 1))); do
      fname=$(jq -r --argjson i "$i" '.incidentFilters[$i].metadata.name' "$FILE")
      DP_SKIPPED_ITEMS+=("incidentFilter/${fname}")
    done
  fi
fi

# 1c. scheduledTasks — data-plane PUT
# Route: PUT /api/v2/extendedAgent/scheduledtasks/{name}
# Body: { name, type: "ScheduledTask", tags: [], properties: { description, cronExpression, agentPrompt, agentMode } }
count=$(jq '.scheduledTasks // [] | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    echo "scheduledTasks: ${count}"
    for i in $(seq 0 $((count - 1))); do
      name=$(jq -r --argjson i "$i" '.scheduledTasks[$i].metadata.name' "$FILE")
      spec=$(jq -c --argjson i "$i" '.scheduledTasks[$i].spec' "$FILE")
      task_name=$(printf '%s' "$name" | jq -sRr @uri)
      task_url="${AGENT_ENDPOINT}/api/v2/extendedAgent/scheduledtasks/${task_name}"
      existing_task=$(dataplane_request GET "$task_url" -i)
      task_code=$(printf '%s\n' "$existing_task" | tail -1)
      task_status=""
      task_condition=""
      case "$task_code" in
        200)
          task_etag=$(printf '%s\n' "$existing_task" | tr -d '\r' | sed -n '1,/^$/ { /^[Ee][Tt][Aa][Gg]:/ { s/^[^:]*:[[:space:]]*//; s/[[:space:]]*$//; p; }; }')
          if [[ -n "$task_etag" && "$task_etag" != '*' ]]; then
            task_condition="If-Match: ${task_etag}"
          fi
          if ! task_status=$(printf '%s\n' "$existing_task" | sed '1,/^\r\{0,1\}$/d; $d' | jq -er '
            (.properties.status // .spec.status // .status) | select(type == "string" and length > 0)'); then
            echo "FAILED — Could not read existing status for scheduledtasks/${name}." >&2
            exit 1
          fi
          ;;
        404) task_condition='If-None-Match: *' ;;
        *) echo "FAILED — GET scheduledtasks/${name} (HTTP ${task_code})" >&2; exit 1 ;;
      esac
      # Normalize field names
      props=$(jq -c --arg n "$name" --arg status "$task_status" '{
        name: (.name // ""),
        description: (.description // ""),
        cronExpression: (.schedule // .cronExpression // ""),
        agentPrompt: (.prompt // .agentPrompt // ""),
        agent: (.handlingAgent // .agent // ""),
        agentMode: (.mode // .agentMode // "Review"),
        status: (if $status != "" then $status else "Paused" end)
      }' <<< "$spec")
      task_body=$(jq -nc --arg name "$name" --argjson props "$props" \
        '{name:$name,type:"ScheduledTask",tags:[],properties:$props}')
      task_write_code=$(curl -sS -o /dev/null -w '%{http_code}' -X PUT "$task_url" \
        -H "Authorization: Bearer $(_dp_token)" -H 'Content-Type: application/json' \
        ${task_condition:+-H "$task_condition"} --data "$task_body")
      case "$task_write_code" in
        2??) echo "  ok scheduledtasks/${name}" ;;
        409|412)
          echo "FAILED — PUT scheduledtasks/${name} (HTTP ${task_write_code}). The schedule changed during deployment. Rerun setup to apply the recipe against its current state." >&2
          exit 1
          ;;
        *) echo "FAILED — PUT scheduledtasks/${name} (HTTP ${task_write_code})" >&2; exit 1 ;;
      esac
    done
  else
    echo "scheduledTasks: ${count} — ⚠ skipped (no data-plane token)"
    for i in $(seq 0 $((count - 1))); do
      tname=$(jq -r --argjson i "$i" '.scheduledTasks[$i].metadata.name' "$FILE")
      DP_SKIPPED_ITEMS+=("scheduledTask/${tname}")
    done
  fi
fi

# 2. repos — data-plane only (requires azuresre.dev token)
# Split repos into two buckets:
#   - byoapp_repos: domain has a GitHubApp entry in githubDomains → push directly after githubDomains are applied
#   - oauth_repos:  domain uses OAuth/PAT → pushed in the OAuth sign-in block (step 5)
count=$(jq '[.repos // [] | .[] | select(.spec.url // "" | length > 0)] | length' "$FILE")
oauth_repos=()
byoapp_repos=()
# Build a set of domains that use GitHubApp auth (BYO App)
_byoapp_domains=$(jq -r '[.githubDomains // [] | .[] | select(.spec.authType == "GitHubApp") | .metadata.name // .name] | join("|")' "$FILE" 2>/dev/null)
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    for i in $(seq 0 $((count - 1))); do
      name=$(jq -r --argjson i "$i" '[.repos[] | select(.spec.url // "" | length > 0)][$i].name' "$FILE")
      rurl=$(jq -r --argjson i "$i" '[.repos[] | select(.spec.url // "" | length > 0)][$i].spec.url' "$FILE")
      # Determine the domain: full URL → extract host; short "org/repo" → github.com
      if [[ "$rurl" == http* ]]; then
        rdomain=$(echo "$rurl" | sed 's|https\?://||' | cut -d/ -f1)
      else
        rdomain="github.com"
      fi
      if [[ -n "$_byoapp_domains" ]] && echo "$rdomain" | grep -qE "^(${_byoapp_domains})$"; then
        byoapp_repos+=("$name")
      else
        oauth_repos+=("$name")
      fi
    done
    if [[ ${#byoapp_repos[@]} -gt 0 ]]; then
      echo "repos: ${#byoapp_repos[@]} via BYO App (will be wired after githubDomains)"
    fi
    if [[ ${#oauth_repos[@]} -gt 0 ]]; then
      echo "repos: ${#oauth_repos[@]} via OAuth (will be wired after GitHub sign-in below)"
    fi
  else
    echo "repos: ${count} — ⚠ skipped (no data-plane token)"
    for i in $(seq 0 $((count - 1))); do
      name=$(jq -r --argjson i "$i" '.repos[$i].name' "$FILE")
      DP_SKIPPED_ITEMS+=("repo/${name}")
    done
  fi
fi

# 3. repoInstructions (data-plane tar.gz, one per repo)
count=$(jq '.repoInstructions // [] | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    echo "repoInstructions: ${count}"
    for i in $(seq 0 $((count - 1))); do
      repo=$(jq -r --argjson i "$i" '.repoInstructions[$i].repo' "$FILE")
      files=$(jq -c --argjson i "$i" '.repoInstructions[$i].files' "$FILE")
      url="${AGENT_ENDPOINT}/api/v1/WorkspaceMemory/repo-instructions?repo=$(printf %s "$repo" | jq -sRr @uri)"
      dataplane_upload_tarball "repo-instructions/${repo}" "$url" "$files"
    done
  else
    echo "repoInstructions: ${count} — ⚠ skipped (no data-plane token)"
    DP_SKIPPED_ITEMS+=("repoInstructions (${count} items)")
  fi
fi

# 4. knowledge — AgentMemory multipart upload (data-plane only)
count=$(jq '.knowledge // [] | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    echo "knowledge: ${count} file(s)"
    url="${AGENT_ENDPOINT}/api/v1/AgentMemory/upload"
    for i in $(seq 0 $((count - 1))); do
      fname=$(jq -r --argjson i "$i" '.knowledge[$i].filename' "$FILE")
      mime=$(jq -r --argjson i "$i" '.knowledge[$i].mimeType // "application/octet-stream"' "$FILE")
      trig=$(jq -r --argjson i "$i" '.knowledge[$i].triggerIndexing // true' "$FILE")
      lpath=$(jq -r --argjson i "$i" '.knowledge[$i].localPath // empty' "$FILE")
      if [[ -n "$lpath" ]]; then
        [[ -f "$lpath" ]] || { echo "    FAILED — localPath not found: $lpath"; continue; }
        dataplane_upload_multipart "knowledge#${i}" "$url" "$fname" "$mime" "$trig" "$lpath"
      else
        tmpf=$(mktemp)
        jq -r --argjson i "$i" '.knowledge[$i].content // ""' "$FILE" > "$tmpf"
        dataplane_upload_multipart "knowledge#${i}" "$url" "$fname" "$mime" "$trig" "$tmpf"
        rm -f "$tmpf"
      fi
    done
  else
    echo "knowledge: ${count} file(s) — ⚠ skipped (no data-plane token)"
    DP_SKIPPED_ITEMS+=("knowledge (${count} files)")
  fi
fi

# 4a-2. knowledgeItems — data-plane PUT as KnowledgeItem connectors (Knowledge Sources)
count=$(jq '.knowledgeItems // [] | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    echo "knowledgeItems: ${count} file(s) → Knowledge Sources (data-plane)"
    for i in $(seq 0 $((count - 1))); do
      fname=$(jq -r --argjson i "$i" '.knowledgeItems[$i].name' "$FILE")
      item_type=$(jq -r --argjson i "$i" '.knowledgeItems[$i] | .dataConnectorType // .properties.dataConnectorType // .type // "KnowledgeFile"' "$FILE")
      if [[ "$item_type" == "KnowledgeWebPage" ]]; then
        body=$(jq -ce --argjson i "$i" '.knowledgeItems[$i] |
          (.url // .sourceUrl // .properties.extendedProperties.url // .properties.dataSource) as $url |
          if ($url | type) != "string" or ($url | length) == 0 then error("knowledge URL required") else
          {name:.name,type:"KnowledgeItem",tags:[],properties:{
            dataConnectorType:"KnowledgeWebPage",dataSource:$url,identity:"",
            extendedProperties:{url:$url,displayName:(.displayName // .name),description:(.description // "")}}} end' "$FILE")
        dataplane_json PUT "${AGENT_ENDPOINT}/api/v2/extendedAgent/connectors/$(printf %s "$fname" | jq -sRr @uri)" "$body" >/dev/null
        echo "  ok knowledgeItems/${fname} (KnowledgeWebPage)"
        [[ $i -lt $((count - 1)) ]] && sleep 5
        continue
      fi
      content=$(jq -er --argjson i "$i" '.knowledgeItems[$i].content | select(type == "string" and length > 0)' "$FILE")
      sanitized=$(echo "$fname" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9-]/-/g' | sed 's/--*/-/g' | sed 's/^-//;s/-$//')
      if [[ ${#sanitized} -gt 32 ]]; then
        if command -v sha256sum >/dev/null 2>&1; then
          name_hash=$(printf '%s' "$sanitized" | sha256sum | cut -c1-7)
        else
          name_hash=$(printf '%s' "$sanitized" | shasum -a 256 | cut -c1-7)
        fi
        sanitized="${sanitized:0:24}-${name_hash}"
      fi
      b64=$(echo "$content" | base64)
      case "$fname" in
        *.md)   ctype="text/markdown" ;;
        *.txt)  ctype="text/plain" ;;
        *.pdf)  ctype="application/pdf" ;;
        *.json) ctype="application/json" ;;
        *)      ctype="application/octet-stream" ;;
      esac
      body=$(jq -nc \
        --arg name "$sanitized" \
        --arg displayName "$fname" \
        --arg fileName "$fname" \
        --arg fileContent "$b64" \
        --arg contentType "$ctype" \
        '{
          name: $name,
          type: "KnowledgeItem",
          tags: [],
          properties: {
            dataConnectorType: "KnowledgeFile",
            dataSource: $name,
            extendedProperties: {
              displayName: $displayName,
              fileName: $fileName,
              fileContent: $fileContent,
              contentType: $contentType
            }
          }
        }')
      TOKEN=$(_dp_token)
      url="${AGENT_ENDPOINT}/api/v2/extendedAgent/connectors/$(printf %s "$sanitized" | jq -sRr @uri)"
      result=$(curl -sS -w "\n%{http_code}" -X PUT "$url" \
        -H "Authorization: Bearer ${TOKEN}" \
        -H "Content-Type: application/json" \
        --data "$body" 2>&1)
      http_code=$(echo "$result" | tail -1)
      if [[ "$http_code" =~ ^2 ]]; then
        echo "  ok knowledgeItems/${sanitized}"
      elif [[ "$http_code" == "400" ]]; then
        existing_code=$(curl -sS -o /dev/null -w "%{http_code}" "$url" \
          -H "Authorization: Bearer ${TOKEN}" 2>/dev/null || echo "000")
        if [[ "$existing_code" =~ ^2 ]]; then
          echo "  ok knowledgeItems/${sanitized} (already exists)"
        else
          echo "  FAILED — PUT knowledgeItems/${sanitized} (HTTP ${http_code})"
          echo "    $(echo "$result" | sed '$d' | head -2)"
        fi
      else
        echo "  FAILED — PUT knowledgeItems/${sanitized} (HTTP ${http_code})"
        echo "    $(echo "$result" | sed '$d' | head -2)"
      fi
      [[ $i -lt $((count - 1)) ]] && sleep 5
    done
  else
    echo "knowledgeItems: ${count} — ⚠ skipped (no data-plane token)"
    DP_SKIPPED_ITEMS+=("knowledgeItems (${count} files)")
  fi
fi

# 4a-3. synthesizedKnowledge — tar.gz upload to WorkspaceMemory (data-plane)
synth_dir=$(jq -r '.synthesizedKnowledgeDir // empty' "$FILE")
if [[ -n "$synth_dir" && -d "$synth_dir" ]]; then
  sk_count=$(find "$synth_dir" -type f ! -name '.*' | wc -l | tr -d ' ')
  if [[ "$sk_count" -gt 0 ]]; then
    if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
      echo "synthesizedKnowledge: ${sk_count} file(s)"
      tarball=$(mktemp -t synth.XXXXXX.tar.gz)
      tar -czf "$tarball" -C "$synth_dir" --exclude='.*' .
      token=$(_dp_token) || { echo "    FAILED — token"; rm -f "$tarball"; }
      if [[ -n "$token" ]]; then
        echo "  data-plane POST WorkspaceMemory/synthesized-knowledge (${sk_count} files)"
        if curl -sS -f -X POST "${AGENT_ENDPOINT}/api/v1/WorkspaceMemory/synthesized-knowledge" \
             -H "Authorization: Bearer ${token}" \
             -H "Content-Type: application/gzip" \
             --data-binary "@${tarball}" >/dev/null 2>&1; then
          echo "    ok"
        else
          echo "    FAILED"
        fi
        rm -f "$tarball"
      fi
    else
      echo "synthesizedKnowledge: ${sk_count} file(s) — ⚠ skipped (no data-plane token)"
      DP_SKIPPED_ITEMS+=("synthesizedKnowledge (${sk_count} files)")
    fi
  fi
fi

# 4b. plugins.marketplaces (data-plane v2)
count=$(jq '.plugins.marketplaces // [] | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    echo "plugins.marketplaces: ${count}"
    url="${AGENT_ENDPOINT}/api/v2/plugins/marketplaces"
    for i in $(seq 0 $((count - 1))); do
      body=$(jq -c --argjson i "$i" '{ metadata: { name: .plugins.marketplaces[$i].name }, spec: .plugins.marketplaces[$i].spec }' "$FILE")
      name=$(jq -r --argjson i "$i" '.plugins.marketplaces[$i].name' "$FILE")
      dataplane_json POST "$url" "$body" >/dev/null
      echo "  ok marketplaces/${name}"
    done
  else
    echo "plugins.marketplaces: ${count} — ⚠ skipped (no data-plane token)"
    DP_SKIPPED_ITEMS+=("plugins.marketplaces (${count} items)")
  fi
fi

# 4c. plugins.installations (data-plane v2)
count=$(jq '.plugins.installations // [] | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    echo "plugins.installations: ${count}"
    url="${AGENT_ENDPOINT}/api/v2/plugins/installations"
    for i in $(seq 0 $((count - 1))); do
      install_plugin "$(jq -c --argjson i "$i" '.plugins.installations[$i]' "$FILE")"
    done
  else
    echo "plugins.installations: ${count} — ⚠ skipped (no data-plane token)"
    DP_SKIPPED_ITEMS+=("plugins.installations (${count} items)")
  fi
fi

# 4e. commonPrompts — data-plane PUT
count=$(jq '(.commonPrompts // []) | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    _process_extended "commonPrompts" "commonprompts"
  else
    echo "commonPrompts: ${count} — ⚠ skipped (no data-plane token)"
    for i in $(seq 0 $((count - 1))); do
      cpname=$(jq -r --argjson i "$i" '.commonPrompts[$i].name' "$FILE")
      DP_SKIPPED_ITEMS+=("commonPrompt/${cpname}")
    done
  fi
fi

# 4f. pluginConfigs — data-plane only
count=$(jq '(.pluginConfigs // []) | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    _process_extended "pluginConfigs" "plugins"
  else
    echo "pluginConfigs: ${count} — ⚠ skipped (no data-plane token)"
    DP_SKIPPED_ITEMS+=("pluginConfigs (${count} items)")
  fi
fi

# 4f-2. toolPermissions — data-plane PUT /api/v2/agent/settings/global
# Body: { permissions: { allow: [...], ask: [...], deny: [...] } }
# Apply defaults only when the agent has no saved policy.
tp_has=$(jq 'has("toolPermissions") and (.toolPermissions | length > 0)' "$FILE")
if [[ "$tp_has" == "true" ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    echo "toolPermissions: configuring"
    TOKEN=$(_dp_token)
    tp_file=$(mktemp)
    if ! tp_resp=$(curl -sS -w "\n%{http_code}" -D- -o "$tp_file" \
      "${AGENT_ENDPOINT}/api/v2/agent/settings/global" -H "Authorization: Bearer ${TOKEN}"); then
      rm -f "$tp_file"
      exit 1
    fi
    tp_get_code=$(printf '%s\n' "$tp_resp" | tail -1)
    tp_bootstrap=false
    case "$tp_get_code" in
      200)
        tp_etag=$(printf '%s\n' "$tp_resp" | tr -d '\r' | sed -n 's/^[Ee][Tt][Aa][Gg]:[[:space:]]*//p')
        if [[ -n "$tp_etag" ]]; then
          echo "  Keeping existing tool permissions."
        elif jq -e '(.properties // .) | .permissions == {allow: [], ask: [], deny: []}' "$tp_file" >/dev/null; then
          # A new agent can return an empty policy with HTTP 200 and no ETag.
          # The service requires If-Match and treats "*" as create-only.
          tp_bootstrap=true
        else
          rm -f "$tp_file"
          echo "FAILED — Global settings did not return an ETag. Existing tool permissions were not changed." >&2
          exit 1
        fi
        ;;
      404) tp_bootstrap=true; printf '%s\n' '{}' > "$tp_file" ;;
      *) rm -f "$tp_file"; echo "FAILED — GET settings/global (HTTP ${tp_get_code})" >&2; exit 1 ;;
    esac
    if [[ "$tp_bootstrap" == true ]]; then
      tp_body=$(jq -ce --slurpfile current "$tp_file" '
        ($current[0].properties // $current[0]) + {permissions: .toolPermissions}
      ' "$FILE")
    fi
    rm -f "$tp_file"
    if [[ "$tp_bootstrap" == true ]]; then
      dataplane_json PUT "${AGENT_ENDPOINT}/api/v2/agent/settings/global" "$tp_body" \
        -H 'If-Match: *' -H 'If-None-Match: *' >/dev/null
      echo "  ok toolPermissions"
    fi
  else
    echo "toolPermissions — ⚠ skipped (no data-plane token)"
    DP_SKIPPED_ITEMS+=("toolPermissions")
  fi
fi

# 4f-3. githubDomains — data-plane PUT /api/v2/github/domains/{domain}
# Supports authType: Pat (github.com only) and GitHubApp (BYO App for GHE)
# Each entry: { metadata: { name: "github.com" }, spec: { authType, pat?, clientId?, privateKeySecretUri?, keyVaultManagedIdentityId? } }
count=$(jq '.githubDomains // [] | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    echo "githubDomains: ${count}"
    for i in $(seq 0 $((count - 1))); do
      domain=$(jq -r --argjson i "$i" '.githubDomains[$i].metadata.name // .githubDomains[$i].name' "$FILE")
      spec=$(jq -c --argjson i "$i" '.githubDomains[$i].spec // .githubDomains[$i]' "$FILE")
      # Resolve env vars in spec (secrets like clientId, privateKeySecretUri)
      auth_type=$(echo "$spec" | jq -r '.authType // "Pat"')
      # Skip entries that are OAuth/empty — those use the normal OAuth sign-in flow (step 5)
      if [[ "$auth_type" == "OAuth" || -z "$auth_type" ]]; then
        echo "  skip githubDomains/${domain} (authType=${auth_type:-empty}, using OAuth flow)"
        continue
      fi
      # For GitHubApp entries, require clientId
      client_id=$(echo "$spec" | jq -r '.clientId // empty')
      if [[ "$auth_type" == "GitHubApp" && -z "$client_id" ]]; then
        echo "  skip githubDomains/${domain} (GitHubApp but no clientId — set githubAppClientId)"
        continue
      fi
      # Encode domain for URL: github.com → github_com (dots to underscores)
      domain_encoded=$(echo "$domain" | tr '.' '_')
      TOKEN=$(_dp_token)
      ghd_result=$(curl -sS -w "\n%{http_code}" -X PUT \
        "${AGENT_ENDPOINT}/api/v2/github/domains/${domain_encoded}" \
        -H "Authorization: Bearer ${TOKEN}" \
        -H "Content-Type: application/json" \
        --data "$spec" 2>&1)
      ghd_code=$(echo "$ghd_result" | tail -1)
      if [[ "$ghd_code" =~ ^2 ]]; then
        echo "  ok githubDomains/${domain} (${auth_type})"
      else
        echo "  FAILED — PUT github/domains/${domain_encoded} (HTTP ${ghd_code})"
        echo "    $(echo "$ghd_result" | sed '$d' | head -2)"
      fi
    done
  else
    echo "githubDomains: ${count} — ⚠ skipped (no data-plane token)"
    for i in $(seq 0 $((count - 1))); do
      gd=$(jq -r --argjson i "$i" '.githubDomains[$i].metadata.name // .githubDomains[$i].name' "$FILE")
      DP_SKIPPED_ITEMS+=("githubDomain/${gd}")
    done
  fi
fi

# 4f-3b. BYO App repos — push repos that use GitHubApp auth directly (no OAuth needed)
# These were identified in step 2 above. The githubDomains PUT above already configured
# the BYO App auth, so the agent can access repos using the app's installation token.
if [[ ${#byoapp_repos[@]} -gt 0 && "$DP_TOKEN_AVAILABLE" == "true" ]]; then
  echo "byoapp repos: ${#byoapp_repos[@]}"
  TOKEN=$(_dp_token)
  repo_count=$(jq '.repos // [] | length' "$FILE")
  for rname in "${byoapp_repos[@]}"; do
    rurl=$(jq -r --arg n "$rname" '[.repos[] | select(.name == $n)][0].spec.url' "$FILE")
    rdesc=$(jq -r --arg n "$rname" '[.repos[] | select(.name == $n)][0].spec.description // ""' "$FILE")
    rbranch=$(jq -r --arg n "$rname" '[.repos[] | select(.name == $n)][0].spec.branch // ""' "$FILE")
    rtype_in=$(jq -r --arg n "$rname" '[.repos[] | select(.name == $n)][0].spec.type // "github"' "$FILE")
    case "$(printf %s "$rtype_in" | tr "[:upper:]" "[:lower:]")" in
      ado|azuredevops|azure-devops) rtype="AzureDevOps" ;;
      *)                            rtype="GitHub" ;;
    esac
    # Normalize short "org/repo" to full URL
    if [[ "$rurl" != http* && "$rurl" == */* ]]; then
      rurl="https://github.com/${rurl}"
    fi
    rbody=$(jq -nc --arg n "$rname" --arg u "$rurl" --arg t "$rtype" --arg d "$rdesc" --arg b "$rbranch" '{
      name: $n,
      type: "CodeRepo",
      properties: ({ url: $u, type: $t }
        + (if $d == "" then {} else { description: $d } end)
        + (if $b == "" then {} else { branch: $b } end))
    }')
    if curl -sS -f -X PUT "${AGENT_ENDPOINT}/api/v2/repos/$(printf %s "$rname" | jq -sRr @uri)" \
         -H "Authorization: Bearer ${TOKEN}" \
         -H "Content-Type: application/json" \
         --data "$rbody" >/dev/null 2>&1; then
      echo "  ok repo/${rname} (${rurl}) [BYO App]"
    else
      echo "  FAILED — PUT /api/v2/repos/${rname} (try the portal Repos blade)"
    fi
  done
fi

# 4f-4. connectorV2 — data-plane multi-step setup via /api/v2/connectorV2
# Each entry: { metadata: { name }, spec: { apiName, displayName, connectionName?,
#   parameterValueSet?: { name, values }, requireApprovalTools?: [...] } }
# Flow: 1) ensure connection  2) grant runtime access  3) ensure MCP server config  4) report OAuth status
count=$(jq '.connectorV2 // [] | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    echo "connectorV2: ${count}"
    for i in $(seq 0 $((count - 1))); do
      cv2_name=$(jq -r --argjson i "$i" '.connectorV2[$i].metadata.name // .connectorV2[$i].name' "$FILE")
      cv2_spec=$(jq -c --argjson i "$i" '.connectorV2[$i].spec // .connectorV2[$i]' "$FILE")
      cv2_api=$(echo "$cv2_spec" | jq -r '.apiName')
      cv2_display=$(echo "$cv2_spec" | jq -r '.displayName // .apiName')
      cv2_conn=$(echo "$cv2_spec" | jq -r '.connectionName // .apiName | ascii_downcase')
      if [[ "$cv2_api" == teams && -n "${connectors:-}" ]] &&
        jq -e 'any(.value[]; (.properties.dataConnectorType // "" | ascii_downcase) == "teams")' <<< "$connectors" >/dev/null; then
        echo "  Keeping the existing Teams connection and its permissions."
        continue
      fi
      cv2_pvs=$(echo "$cv2_spec" | jq -c '.parameterValueSet // null')
      cv2_pv=$(echo "$cv2_spec" | jq -c '.parameterValues // null')
      cv2_rat=$(echo "$cv2_spec" | jq -c '.requireApprovalTools // null')
      cv2_ops=$(echo "$cv2_spec" | jq -c '.operations // null')

      TOKEN=$(_dp_token)

      # Step 1: Create the connection only when missing.
      conn_body=$(jq -nc --arg dn "$cv2_display" --arg cn "$cv2_api" \
        --argjson pvs "$cv2_pvs" --argjson pv "$cv2_pv" \
        '{displayName: $dn, connectorName: $cn} + (if $pvs != null then {parameterValueSet: $pvs} else {} end) + (if $pv != null then {parameterValues: $pv} else {} end)')
      conn_url="${AGENT_ENDPOINT}/api/v2/connectorV2/connections/${cv2_conn}"
      conn_result=$(curl -sS -w "\n%{http_code}" "$conn_url" \
        -H "Authorization: Bearer ${TOKEN}" 2>&1)
      conn_code=$(echo "$conn_result" | tail -1)
      if [[ "$conn_code" =~ ^2 ]]; then
        echo "  Keeping the existing connection ${cv2_conn} and its permissions."
        continue
      fi
      if [[ "$conn_code" != "404" ]]; then
        echo "  FAILED — GET connection/${cv2_conn} (HTTP ${conn_code})" >&2
        exit 1
      fi
      conn_result=$(curl -sS -w "\n%{http_code}" -X PUT "$conn_url" \
        -H "Authorization: Bearer ${TOKEN}" \
        -H "Content-Type: application/json" \
        -H "If-None-Match: *" \
        --data "$conn_body" 2>&1)
      conn_code=$(echo "$conn_result" | tail -1)
      if [[ ! "$conn_code" =~ ^2 ]]; then
        echo "  FAILED — ensure connection/${cv2_conn} (HTTP ${conn_code})" >&2
        exit 1
      fi
      echo "  ok connectorV2/connection/${cv2_conn}"

      # Step 2: Grant runtime access only for the new connection.
      policy_result=$(curl -sS -w "\n%{http_code}" -X PUT \
        "${AGENT_ENDPOINT}/api/v2/connectorV2/connections/${cv2_conn}/accessPolicies/${cv2_conn}-policy" \
        -H "Authorization: Bearer ${TOKEN}" 2>&1)
      policy_code=$(echo "$policy_result" | tail -1)
      if [[ "$policy_code" =~ ^2 ]]; then
        echo "  ok connectorV2/accessPolicy/${cv2_conn}-policy"
      else
        echo "  FAILED — PUT accessPolicies/${cv2_conn}-policy (HTTP ${policy_code})" >&2
        exit 1
      fi

      # Step 3: Preserve existing MCP server settings, including approvals and locked inputs.
      mcp_body=$(jq -nc --arg desc "$cv2_display" --arg cn "$cv2_conn" --arg api "$cv2_api" \
        --argjson rat "$cv2_rat" --argjson ops "$cv2_ops" \
        '{properties: {description: $desc, connectors: [{name: $api, connectionName: $cn} + (if $ops != null then {operations: $ops} else {} end)]}} + (if $rat != null then {runtimeMcpConfiguration: {requireApprovalTools: $rat}} else {} end)')
      TOKEN=$(_dp_token)
      mcp_url="${AGENT_ENDPOINT}/api/v2/connectorV2/mcpservers/${cv2_conn}"
      mcp_result=$(curl -sS -w "\n%{http_code}" "$mcp_url" \
        -H "Authorization: Bearer ${TOKEN}" 2>&1)
      mcp_code=$(echo "$mcp_result" | tail -1)
      if [[ "$mcp_code" == "404" ]]; then
        mcp_result=$(curl -sS -w "\n%{http_code}" -X PUT "$mcp_url" \
          -H "Authorization: Bearer ${TOKEN}" \
          -H "Content-Type: application/json" \
          -H "If-None-Match: *" \
          --data "$mcp_body" 2>&1)
        mcp_code=$(echo "$mcp_result" | tail -1)
      fi
      if [[ "$mcp_code" =~ ^2 ]]; then
        echo "  ok connectorV2/mcpserver/${cv2_conn}"
      else
        echo "  FAILED — ensure mcpservers/${cv2_conn} (HTTP ${mcp_code})" >&2
        exit 1
      fi

      # Step 4: Report when the connection still needs OAuth consent
      conn_status=$(echo "$conn_result" | sed '$d' | jq -r '.properties.overallStatus // "Unknown"' 2>/dev/null)
      if [[ "$conn_status" == "Error" || "$conn_status" == "Unauthenticated" ]]; then
        echo "  ⚠ Connection ${cv2_conn} needs OAuth consent. Complete in the portal:"
        echo "    https://sre.azure.com → Connectors → ${cv2_display} → Authorize"
      fi
    done
  else
    echo "connectorV2: ${count} — ⚠ skipped (no data-plane token)"
    for i in $(seq 0 $((count - 1))); do
      cn=$(jq -r --argjson i "$i" '.connectorV2[$i].metadata.name // .connectorV2[$i].name' "$FILE")
      DP_SKIPPED_ITEMS+=("connectorV2/${cn}")
    done
  fi
fi

# 4g. httpTriggers — data-plane only
count=$(jq '.httpTriggers // [] | length' "$FILE")
HTTP_TRIGGER_URL=""
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    echo "httpTriggers: ${count}"
    TOKEN=$(_dp_token)
    EXISTING_TRIGGERS=$(curl -sS "${AGENT_ENDPOINT}/api/v1/httpTriggers" \
      -H "Authorization: Bearer ${TOKEN}" 2>/dev/null || echo '[]')
    for i in $(seq 0 $((count - 1))); do
      name=$(jq -r --argjson i "$i" '.httpTriggers[$i].name' "$FILE")
      spec=$(jq -c --argjson i "$i" '.httpTriggers[$i].spec // .httpTriggers[$i]' "$FILE")
      # Map YAML field names to API field names: prompt→agentPrompt, handlingAgent→agent
      body=$(jq -n --arg name "$name" --argjson spec "$spec" '
        {name: $name} + $spec
        | if .prompt then .agentPrompt = .prompt | del(.prompt) else . end
        | if .handlingAgent then .agent = .handlingAgent | del(.handlingAgent) else . end
      ')
      existing_id=$(echo "$EXISTING_TRIGGERS" | jq -r --arg n "$name" '[.[] | select(.name == $n)] | first | .id // empty')
      if [[ -n "$existing_id" ]]; then
        # PUT to update existing trigger (preserves trigger ID, threads, execution history)
        existing_url="${AGENT_ENDPOINT}/api/v1/httptriggers/trigger/${existing_id}"
        resp=$(curl -sS -w "\n%{http_code}" -X PUT "${AGENT_ENDPOINT}/api/v1/httptriggers/${existing_id}" \
          -H "Authorization: Bearer ${TOKEN}" -H "Content-Type: application/json" -d "$body" 2>&1)
        http_code=$(echo "$resp" | tail -1)
        if [[ "$http_code" =~ ^2 ]]; then
          echo "  httpTrigger/${name}: ${existing_url} (updated)"
          [[ -z "$HTTP_TRIGGER_URL" ]] && HTTP_TRIGGER_URL="$existing_url"
        else
          echo "  httpTrigger/${name}: FAILED update (HTTP ${http_code})"
        fi
      else
        resp=$(curl -sS -w "\n%{http_code}" -X POST "${AGENT_ENDPOINT}/api/v1/httptriggers/create" \
          -H "Authorization: Bearer ${TOKEN}" -H "Content-Type: application/json" -d "$body" 2>&1)
        http_code=$(echo "$resp" | tail -1)
        if [[ "$http_code" =~ ^2 ]]; then
          trigger_url=$(echo "$resp" | sed '$d' | jq -r '.triggerUrl // "created"')
          echo "  httpTrigger/${name}: ${trigger_url}"
          [[ -z "$HTTP_TRIGGER_URL" ]] && HTTP_TRIGGER_URL="$trigger_url"
        else
          echo "  httpTrigger/${name}: FAILED (HTTP ${http_code})"
        fi
      fi
    done
  else
    echo "httpTriggers: ${count} — ⚠ skipped (no data-plane token)"
    for i in $(seq 0 $((count - 1))); do
      hname=$(jq -r --argjson i "$i" '.httpTriggers[$i].name' "$FILE")
      DP_SKIPPED_ITEMS+=("httpTrigger/${hname}")
    done
  fi
fi

# 4h. MCP connectors — ARM create-only. Existing connector settings are operator-owned.
count=$(jq '.connectors // [] | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  echo "connectors: ${count} (ARM)"
  existing_connectors=$(az rest -m GET --url "${ARM_BASE}/connectors?api-version=2026-07-01" -o json)
  existing_connector_names=$(jq -ce '
    if (.value | type) != "array" or (.nextLink // "") != "" or
       (all(.value[]; (.name | type) == "string" and (.name | length) > 0) | not) then
      error("Could not verify the full list of existing connectors.")
    else [.value[].name | ascii_downcase] end
  ' <<< "$existing_connectors")
  for i in $(seq 0 $((count - 1))); do
    cname=$(jq -r --argjson i "$i" '.connectors[$i].name' "$FILE")
    connector_exists=$(jq -r --arg n "$cname" 'index($n | ascii_downcase) != null' <<< "$existing_connector_names")
    if [[ "$connector_exists" == true ]]; then
      echo "  ok connectors/${cname} (kept existing settings)"
      continue
    fi
    body=$(jq -c --argjson i "$i" '{properties: .connectors[$i].properties}' "$FILE")
    arm_put_connector "$cname" "$body" "$API_VERSION" create-only
  done
fi

# Tools must exist before skills and subagents bind their tool names.
count=$(jq '.tools // [] | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    echo "tools: ${count}"
    for i in $(seq 0 $((count - 1))); do
      name=$(jq -r --argjson i "$i" '.tools[$i].metadata.name' "$FILE")
      props=$(jq -c --argjson i "$i" '.tools[$i].spec' "$FILE")
      object_type=$(jq -r --argjson i "$i" '.tools[$i].kind // "Tool"' "$FILE")
      dataplane_put_extended "tools" "$name" "$object_type" "[]" "$props"
    done
  else
    echo "tools: ${count} — ⚠ skipped (no data-plane token)"
    for i in $(seq 0 $((count - 1))); do
      tname=$(jq -r --argjson i "$i" '.tools[$i].metadata.name' "$FILE")
      DP_SKIPPED_ITEMS+=("tool/${tname}")
    done
  fi
fi

# 4i-2. subagents — data-plane PUT
# Route: PUT /api/v2/extendedAgent/agents/{name}
# Body: { name, type: "ExtendedAgent", tags: [], properties: { instructions, handoffDescription, tools, ... } }
count=$(jq '.subagents // [] | length' "$FILE")
if [[ "$count" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then
    echo "subagents: ${count}"
    for i in $(seq 0 $((count - 1))); do
      name=$(jq -r --argjson i "$i" '.subagents[$i].metadata.name' "$FILE")
      props=$(jq -c --argjson i "$i" '.subagents[$i].spec' "$FILE")
      dataplane_put_extended "agents" "$name" "ExtendedAgent" "[]" "$props"
    done
  else
    echo "subagents: ${count} — ⚠ skipped (no data-plane token)"
    for i in $(seq 0 $((count - 1))); do
      saname=$(jq -r --argjson i "$i" '.subagents[$i].metadata.name' "$FILE")
      DP_SKIPPED_ITEMS+=("subagent/${saname}")
    done
  fi
fi

if [[ "$(jq '.toolOverrides // [] | length' "$FILE")" -gt 0 ]]; then
  if [[ "$DP_TOKEN_AVAILABLE" == true ]]; then
    dataplane_json POST "${AGENT_ENDPOINT}/api/v2/agent/tools/configure" "$(jq -c '{overrides:.toolOverrides}' "$FILE")" >/dev/null
    echo "  ok toolOverrides"
  else
    DP_SKIPPED_ITEMS+=("toolOverrides")
  fi
fi


# ---------------------------------------------------------------------------
# 5. Post-deploy auth wiring (data-plane). All optional — driven by env vars
#    so secrets never sit in JSON. Requires data-plane token.
# ---------------------------------------------------------------------------

if [[ "$DP_TOKEN_AVAILABLE" == "true" ]]; then

# Reusable: get a data-plane bearer (already defined above for multipart helper)

# 5a. GitHub auth
#   - GITHUB_PAT set  → install PAT silently (no browser)
#   - GITHUB_PAT unset → print OAuth login URL at the end (browser sign-in, no secret in env)
if [[ -n "${GITHUB_PAT:-}" ]]; then
  echo "GitHub auth: installing PAT (no browser needed)"
  TOKEN=$(_dp_token)
  if curl -sS -f -X PUT "${AGENT_ENDPOINT}/api/v2/github/domains/github.com" \
       -H "Authorization: Bearer ${TOKEN}" \
       -H "Content-Type: application/json" \
       --data "{\"AuthType\":\"Pat\",\"Pat\":\"${GITHUB_PAT}\"}" >/dev/null; then
    echo "  ok"
  else
    echo "  FAILED — PUT /api/v2/github/domains/github.com"
  fi
elif [[ ${#oauth_repos[@]} -gt 0 ]]; then
  echo "GitHub auth: will use OAuth (browser sign-in) — see URL below"
fi

# 5b. Azure DevOps PAT
if [[ -n "${ADO_PAT:-}" && -n "${ADO_ORG:-}" ]]; then
  echo "post_deploy: ADO PAT detected — wiring up for ${ADO_ORG}"
  TOKEN=$(_dp_token)
  if curl -sS -f -X POST "${AGENT_ENDPOINT}/api/v1/AzureDevOps/auth/pat?organization=${ADO_ORG}" \
       -H "Authorization: Bearer ${TOKEN}" \
       -H "Content-Type: application/json" \
       --data "{\"accessToken\":\"${ADO_PAT}\"}" >/dev/null; then
    echo "  ok"
  else
    echo "  FAILED — POST /api/v1/AzureDevOps/auth/pat"
  fi
fi

# 5c. Azure DevOps via AAD (uses your `az login` token, no PAT needed)
if [[ "${ADO_USE_AAD:-0}" == "1" && -n "${ADO_ORG:-}" ]]; then
  echo "post_deploy: wiring ADO via your AAD token for ${ADO_ORG}"
  AAD_TOKEN=$(az account get-access-token --resource 499b84ac-1321-427f-aa17-267ca6975798 --query accessToken -o tsv 2>/dev/null)
  TOKEN=$(_dp_token)
  if curl -sS -f -X POST "${AGENT_ENDPOINT}/api/v1/AzureDevOps/aadauth/complete?organization=${ADO_ORG}" \
       -H "Authorization: Bearer ${TOKEN}" \
       -H "Content-Type: application/json" \
       --data "{\"aadAccessToken\":\"${AAD_TOKEN}\"}" >/dev/null; then
    echo "  ok"
  else
    echo "  FAILED — POST /api/v1/AzureDevOps/aadauth/complete"
  fi
fi

# 5d. Azure DevOps via Managed Identity
if [[ "${ADO_USE_MI:-0}" == "1" && -n "${ADO_ORG:-}" ]]; then
  echo "post_deploy: wiring ADO via agent MI for ${ADO_ORG}"
  TOKEN=$(_dp_token)
  if curl -sS -f -X POST "${AGENT_ENDPOINT}/api/v1/AzureDevOps/auth/mi?organization=${ADO_ORG}" \
       -H "Authorization: Bearer ${TOKEN}" >/dev/null; then
    echo "  ok"
  else
    echo "  FAILED — POST /api/v1/AzureDevOps/auth/mi"
  fi
fi

echo

# ---------------------------------------------------------------------------
# GitHub: OAuth sign-in + repo wiring.
# Three-state flow:
#   - No repos requested              → skip
#   - Repos requested, OAuth NOT done → print sign-in URL, instruct re-run
#   - Repos requested, OAuth DONE     → PUT repos
# NOTE: The old GitHubOAuth connector type was deprecated in platform build
#   26.4.216.0 (April 2026). Auth is now stored via /api/v2/github/domains.
#   We no longer PUT /api/v2/extendedAgent/connectors/github.
# ---------------------------------------------------------------------------
if [[ ${#oauth_repos[@]} -gt 0 ]]; then
  TOKEN=$(_dp_token 2>/dev/null || true)
  # Check if OAuth is configured via domains endpoint
  GH_STATUS=$(curl -sS -H "Authorization: Bearer ${TOKEN}" \
    "${AGENT_ENDPOINT}/api/v2/github/domains" 2>/dev/null || echo '{}')
  if echo "$GH_STATUS" | jq empty 2>/dev/null; then
    GH_CONFIGURED=$(echo "$GH_STATUS" | jq -r 'if (.values // []) | length > 0 then "true" else "false" end')
  else
    GH_CONFIGURED="false"
  fi

  if [[ "$GH_CONFIGURED" == "true" || -n "${GITHUB_PAT:-}" ]]; then
    # ── OAuth (or PAT) is in place — wire repos ──
    echo "── Wiring GitHub repos ──"

    # If GITHUB_PAT is provided, store it via the domains API so the agent
    # can use it for GitHub API calls (replaces deprecated connector PUT).
    if [[ -n "${GITHUB_PAT:-}" && "$GH_CONFIGURED" != "true" ]]; then
      if curl -sS -f -X PUT "${AGENT_ENDPOINT}/api/v2/github/domains/github_com" \
           -H "Authorization: Bearer ${TOKEN}" \
           -H "Content-Type: application/json" \
           --data "{\"AuthType\":\"Pat\",\"Pat\":\"${GITHUB_PAT}\"}" >/dev/null; then
        echo "  ok github/domains/github_com (PAT)"
      else
        echo "  FAILED — PUT /api/v2/github/domains/github_com"
      fi
    fi

    # Attach each repo via the v2 repos dataplane (CodeRepoApiController).
    # Route: PUT /api/v2/repos/{name}
    # Body : { name, type:"CodeRepo", properties:{ url, type:"GitHub"|"AzureDevOps", description? } }
    count=$(jq '.repos // [] | length' "$FILE")
    for i in $(seq 0 $((count - 1))); do
      rname=$(jq -r --argjson i "$i" '.repos[$i].name' "$FILE")
      rurl=$(jq -r  --argjson i "$i" '.repos[$i].spec.url' "$FILE")
      # Normalize short "org/repo" to full URL (API requires valid URL format)
      if [[ "$rurl" != http* && "$rurl" == */* ]]; then
        rurl="https://github.com/${rurl}"
      fi
      # Map our spec.type ("github"/"ado") to the View enum ("GitHub"/"AzureDevOps").
      rtype_in=$(jq -r --argjson i "$i" '.repos[$i].spec.type // "github"' "$FILE")
      case "$(printf %s "$rtype_in" | tr "[:upper:]" "[:lower:]")" in
        ado|azuredevops|azure-devops) rtype="AzureDevOps" ;;
        *)                            rtype="GitHub" ;;
      esac
      rdesc=$(jq -r --argjson i "$i" '.repos[$i].spec.description // ""' "$FILE")
      rbranch=$(jq -r --argjson i "$i" '.repos[$i].spec.branch // ""' "$FILE")
      rbody=$(jq -nc --arg n "$rname" --arg u "$rurl" --arg t "$rtype" --arg d "$rdesc" --arg b "$rbranch" '{
        name: $n,
        type: "CodeRepo",
        properties: ({ url: $u, type: $t }
          + (if $d == "" then {} else { description: $d } end)
          + (if $b == "" then {} else { branch: $b } end))
      }')
      if curl -sS -f -X PUT "${AGENT_ENDPOINT}/api/v2/repos/$(printf %s "$rname" | jq -sRr @uri)" \
           -H "Authorization: Bearer ${TOKEN}" \
           -H "Content-Type: application/json" \
           --data "$rbody" >/dev/null; then
        echo "  ok repo/${rname} (${rurl})"
      else
        echo "  FAILED — PUT /api/v2/repos/${rname} (try the portal Repos blade)"
      fi
    done
    echo
  else
    # ── OAuth not done — print sign-in URL ──
    echo "── GitHub OAuth sign-in required ──"
    echo "Repos waiting: ${oauth_repos[*]}"
    OAUTH_URL=""
    if [[ -n "$TOKEN" ]]; then
      _gh_config=$(curl -sS -f -H "Authorization: Bearer ${TOKEN}" \
        "${AGENT_ENDPOINT}/api/v2/github/oauth/config" 2>/dev/null || echo '{}')
      if echo "$_gh_config" | jq empty 2>/dev/null; then
        OAUTH_URL=$(echo "$_gh_config" | jq -r '.oAuthUrl // .OAuthUrl // empty')
      fi
    fi
    if [[ -n "${OAUTH_URL:-}" ]]; then
      echo "  1. Open this URL in a browser:"
      echo "     ${OAUTH_URL}"
      echo "  2. Sign in to GitHub and approve the SRE Agent app."
      echo
      echo "  Waiting for GitHub authorization (Ctrl-C to skip)..."
      auth_ok=false
      for attempt in $(seq 1 24); do
        sleep 10
        TOKEN=$(_dp_token 2>/dev/null || true)
        # Poll domains endpoint — non-empty means OAuth callback was received
        _poll=$(curl -sS -H "Authorization: Bearer ${TOKEN}" \
          "${AGENT_ENDPOINT}/api/v2/github/domains" 2>/dev/null || echo '{}')
        _has_domain=$(echo "$_poll" | jq -r 'if (.values // []) | length > 0 then "true" else "false" end' 2>/dev/null)
        if [[ "$_has_domain" == "true" ]]; then
          echo "  GitHub authorized!"
          auth_ok=true
          break
        fi
        printf "  ... waiting (%d/240s)\r" $((attempt * 10))
      done
      echo

      if [[ "$auth_ok" == "true" ]]; then
        # OAuth token stored by platform callback — wire repos
        echo "── Wiring GitHub repos ──"
        TOKEN=$(_dp_token)
        count=$(jq '.repos // [] | length' "$FILE")
        for i in $(seq 0 $((count - 1))); do
          rname=$(jq -r --argjson i "$i" '.repos[$i].name' "$FILE")
          rurl=$(jq -r --argjson i "$i" '.repos[$i].spec.url' "$FILE")
          # Normalize short "org/repo" to full URL (API requires valid URL format)
          if [[ "$rurl" != http* && "$rurl" == */* ]]; then
            rurl="https://github.com/${rurl}"
          fi
          rtype_in=$(jq -r --argjson i "$i" '.repos[$i].spec.type // "github"' "$FILE")
          case "$(printf %s "$rtype_in" | tr "[:upper:]" "[:lower:]")" in ado*) rtype="AzureDevOps" ;; *) rtype="GitHub" ;; esac
          rbranch=$(jq -r --argjson i "$i" '.repos[$i].spec.branch // ""' "$FILE")
          rbody=$(jq -nc --arg n "$rname" --arg u "$rurl" --arg t "$rtype" --arg b "$rbranch" \
            '{name:$n,type:"CodeRepo",properties:({url:$u,type:$t} + (if $b == "" then {} else {branch:$b} end))}')
          curl -sS -f -X PUT "${AGENT_ENDPOINT}/api/v2/repos/$(printf %s "$rname" | jq -sRr @uri)" \
            -H "Authorization: Bearer ${TOKEN}" -H "Content-Type: application/json" --data "$rbody" >/dev/null && \
            echo "  ok repo/${rname}" || echo "  FAILED repo/${rname}"
        done
      else
        echo "  Timed out. Re-run apply-extras after authorizing."
        echo "  Headless alternative: export GITHUB_PAT=ghp_xxx && re-run"
      fi
    else
      echo "  Could not fetch OAuth URL from ${AGENT_ENDPOINT}/api/v2/github/oauth/config."
      echo "  Fallback: Azure portal → agent → Repos → 'Authorize' next to each repo."
    fi
    echo
  fi
fi

if [[ -z "${ADO_PAT:-}" && "${ADO_USE_AAD:-0}" != "1" && "${ADO_USE_MI:-0}" != "1" ]]; then
  echo "Optional Azure DevOps auth (only needed if you have ADO repos / connectors):"
  echo "  PAT:  export ADO_ORG=https://dev.azure.com/<org> ADO_PAT=<pat> && re-run"
  echo "  AAD:  export ADO_ORG=https://dev.azure.com/<org> ADO_USE_AAD=1 && re-run"
  echo "  MI:   export ADO_ORG=https://dev.azure.com/<org> ADO_USE_MI=1  && re-run"
  echo
fi

fi  # end DP_TOKEN_AVAILABLE block

# ---------------------------------------------------------------------------
# Summary of skipped items (data-plane token unavailable)
# ---------------------------------------------------------------------------
if [[ ${#DP_SKIPPED_ITEMS[@]} -gt 0 ]]; then
  echo ""
  echo "══════════════════════════════════════════════════════════════"
  echo "  Setup failed: ${#DP_SKIPPED_ITEMS[@]} item(s) require an Azure SRE Agent data-plane token." >&2
  echo ""
  echo "  To apply the remaining items:"
  echo "    1. From a compliant machine: az login && re-run this script"
  echo "    2. Or configure in the portal: https://sre.azure.com"
  echo ""
  echo "  Skipped:"
  for item in "${DP_SKIPPED_ITEMS[@]}"; do
    echo "    - ${item}" >&2
  done
  echo "══════════════════════════════════════════════════════════════"
  exit 1
fi

if [[ "${costSourceMode:-}" == Native || "${costSourceMode:-}" == Hub ]]; then
  set_profile_tags true
fi

echo ""
echo "── Your agent ──"
echo "  Open agent:    https://sre.azure.com/#/agent/${SUB}/${RG}/${AGENT}"
echo "  Resource group: https://portal.azure.com/#@/resource/subscriptions/${SUB}/resourceGroups/${RG}/overview"
echo "  Data plane:    ${AGENT_ENDPOINT}"
echo
echo "Done."
