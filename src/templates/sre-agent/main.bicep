// ═══════════════════════════════════════════════════════════════
// Azure SRE Agent — FinOps hubs deployment template
//
// Deploys the agent, its identity and RBAC, optional FinOps hub Kusto access,
// then applies the selected static extras profile with a deployment script.
//
// Usage:
//   az deployment sub create --location <region> \
//     --template-file main.bicep \
//     --parameters agentName=<name> agentResourceGroupName=<rg> \
//       costSourceMode=<Native|Hub> targetResourceGroups='["<target-rg>"]' \
//       finopsHubClusterUri=https://<cluster>.<region>.kusto.windows.net/Hub \
//       finopsHubResourceGroupName=<hub-rg> \
//       recipeArchiveUri=<release-zip-url> recipeArchiveSha256=<sha256>
// ═══════════════════════════════════════════════════════════════

targetScope = 'subscription'

// ═════════════════════════ REQUIRED ═════════════════════════

@description('Required. Agent name (lowercase, no spaces).')
param agentName string

@description('Required. Resource group that holds the agent + its identity + LAW + App Insights. Separate from the RGs the agent monitors.')
param agentResourceGroupName string

@description('Required. Cost data source profile. Native uses Azure Cost Management; Hub uses an existing FinOps hub.')
@allowed(['Native', 'Hub'])
param costSourceMode string

@description('Conditional. Required when costSourceMode=Hub. FinOps hub Data Explorer cluster URI including the database, for example https://<cluster>.<region>.kusto.windows.net/Hub.')
param finopsHubClusterUri string = ''

@description('Conditional. Required when costSourceMode=Hub. Resource group that contains the FinOps hub Data Explorer cluster.')
param finopsHubResourceGroupName string = ''

@description('Required. Versioned release ZIP containing extras-native.json, extras-hub.json, and apply-extras.sh.')
param recipeArchiveUri string

@description('Required. SHA-256 of the release ZIP.')
param recipeArchiveSha256 string

@description('Required. Region available to the target subscription for Azure SRE Agent. See https://learn.microsoft.com/azure/sre-agent/supported-regions')
param location string = 'eastus2'

@description('Required. Resource groups the agent is granted access to (read or act, depending on accessLevel).')
param targetResourceGroups array = []

@description('Optional. Low = read-only investigation. High = can take actions on target RGs.')
@allowed(['High', 'Low'])
param accessLevel string = 'Low'

@description('Optional. Review = human approval before actions. Autonomous = agent acts independently.')
@allowed(['Review', 'Autonomous'])
param actionMode string = 'Review'

@description('Optional. Upgrade channel for the agent runtime.')
@allowed(['Stable', 'Preview'])
param upgradeChannel string = 'Preview'

@description('Optional. Monthly agent unit consumption limit.')
param monthlyAgentUnitLimit int = 10000

@description('Optional. Default LLM provider (MicrosoftFoundry, Anthropic).')
param defaultModelProvider string = 'MicrosoftFoundry'

@description('Optional. Default LLM model name.')
param defaultModelName string = 'Automatic'

@description('Optional. Azure resource tags applied to the agent.')
param tags object = {}

@description('Optional. Resource ID of an existing UAMI. If provided, skips creating a new one.')
param existingManagedIdentityId string = ''

@description('Optional. Skip all role assignments. Use on redeploy or when RBAC is pre-configured to avoid RoleAssignmentExists errors.')
param skipRoleAssignments bool = false

@description('Optional. Resource ID of an existing Application Insights for agent telemetry. If provided, skips creating a new one.')
param existingAgentAppInsightsId string = ''

@description('Optional. Full ARM resource ID of a delegated subnet for VNet integration.')
param vnetSubnetId string = ''

@description('Optional. Sandbox egress mode: Unrestricted (default), Limited, or AzureVNet.')
param egressMode string = 'Unrestricted'

@description('Optional. Additional hosts the sandbox may reach.')
param allowedHosts array = []

@description('Optional. Registry catalog IDs (pypi, npmjs, nuget-org) to allow.')
param allowedRegistries array = []

@description('Optional. Code-repo providers (Github, AzureDevOps) to allow.')
param allowedCodeRepositories array = []

@description('Optional. Allow remote HTTP MCP server endpoints in sandbox egress.')
param allowHttpMcpServerNetworkAccess bool = true

@description('Optional. Use VNet private DNS resolver. Only for AzureVNet mode.')
param usePrivateDnsResolution bool = false

// ═════════ FEATURE TOGGLES — common starter features ═════════
// Flip a toggle to true, fill the conditional strings below it.
// Each toggle synthesizes a single connector / hook / prompt entry
// and merges it with the matching advanced array further down.

// ── Connector: Application Insights ──
@description('Optional. Enable an Application Insights connector. Requires appInsightsResourceId + appInsightsAppId.')
param enableAppInsightsConnector bool = false
@description('Conditional. Required when enableAppInsightsConnector=true. Full Azure resource ID of the App Insights component.')
param appInsightsResourceId string = ''
@description('Conditional. Required when enableAppInsightsConnector=true. App Insights Application ID (GUID from the Overview blade).')
param appInsightsAppId string = ''

// ── Connector: Log Analytics ──
@description('Optional. Enable a Log Analytics connector. Requires lawResourceId.')
param enableLogAnalyticsConnector bool = false
@description('Conditional. Required when enableLogAnalyticsConnector=true. Full Azure resource ID of the LAW workspace.')
param lawResourceId string = ''

// ── Connector: Azure Monitor (subscription-scoped alerts) ──
@description('Optional. Enable an Azure Monitor connector that reads alerts at the subscription level.')
param enableAzureMonitorConnector bool = false
@description('Optional. Lookback window in days for the Azure Monitor connector.')
param azureMonitorLookbackDays int = 7

// ── Scheduled task: daily health check ──
@description('Optional. Enable a daily 8am health summary scheduled task.')
param enableDailyHealthCheckTask bool = false

@description('Deprecated. The assembler converts it to the deny-prod-deletes data-plane hook; apply-extras deploys it. Direct Bicep deployment alone does not install hooks.')
param enableDenyProdDeletesHook bool = false

// ── Common prompt: safety rules ──
@description('Optional. Enable a "safety-rules" common prompt (no restarts without paging on-call, confirm subscription before destructive ops).')
param enableSafetyRulesPrompt bool = false

// ═════════════ ADVANCED — author array entries ═════════════
// Use these for anything not exposed as a toggle above, or to override.
// Entries here are concatenated with toggle output. See parameters.reference.json.

@description('Optional. Subagent definitions (array). Shape: see parameters.reference.json.')
param subagents array = []

@description('Optional. Tool definitions (KustoTool / HttpClientTool / PythonFunctionTool / LinkTool).')
param tools array = []

@description('Optional. Skill definitions (Markdown playbooks bound to tools).')
param skills array = []

@description('Optional. Scheduled task definitions (cron-triggered runs).')
param scheduledTasks array = []

@description('Optional. Incident filter definitions (AzMonitor / PagerDuty / ServiceNow rules + handling subagent).')
param incidentFilters array = []

@description('Optional. Connector definitions for any kind not covered by toggles above (kusto, mcp, github, azuredevops, teams, outlook, servicenow, pagerduty, grafana) or to override a toggle-generated entry.')
param connectors array = []

@description('Deprecated compatibility parameter. Entries are only returned by pendingHooks, not deployed. Use config/hooks and apply-extras.sh.')
param hooks array = []

@description('Optional. Common prompt definitions for any prompt beyond the toggles above.')
param commonPrompts array = []

@description('Optional. Plugin configuration definitions. Plugin installations themselves are wired via apply-extras.sh.')
param pluginConfigs array = []

// NOTE: repos, repoInstructions, knowledge, plugin marketplaces/installations,
// and connector auth (PATs, OAuth) are NOT part of this Bicep template — they
// are applied by `./apply-extras.sh` after deployment using extras.parameters.json.

// ═══════════════════════════════════════════════════════════════
// DEPLOYMENT — you don't need to edit below this line
// ═══════════════════════════════════════════════════════════════

var subscriptionId = subscription().subscriptionId
var suffix = uniqueString(subscriptionId, agentResourceGroupName, agentName)

// Create the agent RG if it doesn't already exist (idempotent — ARM no-op if present).
resource rg 'Microsoft.Resources/resourceGroups@2021-04-01' = {
  name: agentResourceGroupName
  location: location
}

module core 'bicep/agent-core.bicep' = {
  name: 'core-${uniqueString(deployment().name)}'
  scope: rg
  params: {
    agentName: agentName
    location: location
    suffix: suffix
    accessLevel: accessLevel
    actionMode: actionMode
    targetResourceGroups: targetResourceGroups
    subscriptionId: subscriptionId
    upgradeChannel: upgradeChannel
    monthlyAgentUnitLimit: monthlyAgentUnitLimit
    defaultModelProvider: defaultModelProvider
    defaultModelName: defaultModelName
    tags: tags
    existingManagedIdentityId: existingManagedIdentityId
    existingAgentAppInsightsId: existingAgentAppInsightsId
    skipRoleAssignments: skipRoleAssignments
    vnetSubnetId: vnetSubnetId
    egressMode: egressMode
    allowedHosts: allowedHosts
    allowedRegistries: allowedRegistries
    allowedCodeRepositories: allowedCodeRepositories
    allowHttpMcpServerNetworkAccess: allowHttpMcpServerNetworkAccess
    usePrivateDnsResolution: usePrivateDnsResolution
  }
}

var finopsHubConnector = {
  name: 'finops-hub-kusto'
  properties: {
    dataConnectorType: 'Kusto'
    dataSource: finopsHubClusterUri
    identity: 'system'
  }
}

module extensions 'bicep/agent-extensions.bicep' = {
  name: 'ext-${uniqueString(deployment().name)}'
  scope: rg
  params: {
    agentName: agentName
    subagents: subagents
    tools: tools
    skills: skills
    scheduledTasks: scheduledTasks
    incidentFilters: incidentFilters
    connectors: concat(costSourceMode == 'Hub' ? [finopsHubConnector] : [], connectors)
    hooks: hooks
    commonPrompts: commonPrompts
    pluginConfigs: pluginConfigs
    enableAppInsightsConnector: enableAppInsightsConnector
    appInsightsResourceId: appInsightsResourceId
    appInsightsAppId: appInsightsAppId
    enableLogAnalyticsConnector: enableLogAnalyticsConnector
    lawResourceId: lawResourceId
    enableAzureMonitorConnector: enableAzureMonitorConnector
    azureMonitorLookbackDays: azureMonitorLookbackDays
    enableDailyHealthCheckTask: enableDailyHealthCheckTask
    enableDenyProdDeletesHook: enableDenyProdDeletesHook
    enableSafetyRulesPrompt: enableSafetyRulesPrompt
  }
  dependsOn: [ core ]
}

// Let the agent identity read the FinOps hub Data Explorer cluster.
module kustoAccess 'bicep/kusto-access.bicep' = if (costSourceMode == 'Hub') {
  name: 'kusto-${uniqueString(deployment().name)}'
  scope: resourceGroup(subscriptionId, finopsHubResourceGroupName)
  params: {
    clusterName: split(split(finopsHubClusterUri, '/')[2], '.')[0]
    principalId: core.outputs.agentPrincipalId
  }
}

// Apply the selected static extras profile to the agent.
module applyNative 'bicep/agent-apply.bicep' = if (costSourceMode == 'Native') {
  name: 'apply-native-${uniqueString(deployment().name)}'
  scope: rg
  params: {
    agentName: agentName
    location: location
    suffix: suffix
    recipeArchiveUri: recipeArchiveUri
    recipeArchiveSha256: recipeArchiveSha256
    costSourceMode: costSourceMode
  }
  dependsOn: [ core, extensions ]
}

module applyHub 'bicep/agent-apply.bicep' = if (costSourceMode == 'Hub') {
  name: 'apply-hub-${uniqueString(deployment().name)}'
  scope: rg
  params: {
    agentName: agentName
    location: location
    suffix: suffix
    recipeArchiveUri: recipeArchiveUri
    recipeArchiveSha256: recipeArchiveSha256
    costSourceMode: costSourceMode
  }
  dependsOn: [ core, extensions, kustoAccess ]
}

output agentId string = core.outputs.agentId
output agentDataPlaneUrl string = core.outputs.agentDataPlaneUrl
output managedIdentityId string = core.outputs.managedIdentityId
output lawId string = core.outputs.lawId

// Quick links to open the agent / its resource group in the portal.
output agentPortalUrl string = 'https://sre.azure.com/#/agent/${subscription().subscriptionId}/${agentResourceGroupName}/${agentName}'
output resourceGroupPortalUrl string = 'https://portal.azure.com/#@/resource/subscriptions/${subscription().subscriptionId}/resourceGroups/${agentResourceGroupName}/overview'

// Hooks are supplied in config/hooks and applied by apply-extras.sh.
// commonPrompts/pluginConfigs aren't ARM-exposed at 2025-05-01-preview.
// Apply post-deploy with apply-extras.sh.
@description('Deprecated compatibility output. Returned entries are not deployed hooks.')
output pendingHooks array = extensions.outputs.pendingHooks
output pendingPluginConfigs array = extensions.outputs.pendingPluginConfigs
