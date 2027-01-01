// ═══════════════════════════════════════════════════════════════
// Azure SRE Agent — FinOps hubs deployment template
//
// Deploys the agent, its identity and RBAC, optional FinOps hub Kusto access,
// then applies the selected static extras profile with a deployment script.
//
// Usage:
//   az deployment group create --resource-group <rg> \
//     --template-file main.bicep \
//     --parameters agentName=<name> location=<region> \
//       costSourceMode=<Native|Hub> targetResourceGroups='["<target-rg>"]' \
//       finopsHubClusterUri=https://<cluster>.<region>.kusto.windows.net/Hub \
//       finopsHubResourceGroupName=<hub-rg>
// ═══════════════════════════════════════════════════════════════

targetScope = 'resourceGroup'

// ═════════════════════════ REQUIRED ═════════════════════════

@description('Required. Agent name (3 to 32 lowercase letters, digits, or hyphens, starting with a letter and ending with a letter or digit).')
@minLength(3)
@maxLength(32)
param agentName string

@description('Required. Cost data source profile. Native uses Microsoft Cost Management; Hub uses an existing FinOps hub.')
@allowed(['Native', 'Hub'])
param costSourceMode string

@description('Conditional. Required when costSourceMode=Hub. Azure Data Explorer database URI ending in /Hub or the Microsoft Fabric Hub database MCP Server URI.')
param finopsHubClusterUri string = ''

@description('Conditional. Required only for Azure Data Explorer. Resource group that contains the FinOps hub cluster.')
param finopsHubResourceGroupName string = ''

@description('Optional. Region available to the target subscription for Azure SRE Agent. Default = eastus2. See https://learn.microsoft.com/azure/sre-agent/supported-regions')
param location string = 'eastus2'

@description('Optional. Resource groups the agent can read. The template does not grant write access to these groups.')
param targetResourceGroups array = []

@description('Optional. Low restricts agent capabilities. High permits actions if an administrator has independently granted the required Azure permissions.')
@allowed(['High', 'Low'])
param accessLevel string = 'Low'

@description('Optional. Review = human approval before actions. Autonomous = agent acts independently.')
@allowed(['Review', 'Autonomous'])
param actionMode string = 'Review'

@description('Optional. Upgrade channel for the agent runtime.')
@allowed(['Stable', 'Preview'])
param upgradeChannel string = 'Preview'

@description('Optional. Default LLM provider (MicrosoftFoundry, Anthropic).')
param defaultModelProvider string = 'MicrosoftFoundry'

@description('Optional. Default LLM model name.')
param defaultModelName string = 'Automatic'

@description('Optional. Tags to apply to all resources created by this deployment that support tags.')
param tags object = {}

@description('Optional. Tags to apply by Azure resource type. These tags override matching tags for all resources.')
param tagsByResource object = {}

@description('Optional. Resource ID of an existing UAMI. Configure its target resource group and deployment group permissions separately.')
param existingManagedIdentityId string = ''

@description('Optional. Skip deployer and runtime role assignments and Hub database grants when access is preconfigured. The setup identity still needs its deployment-time roles.')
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

// ═════════ FEATURE TOGGLES — common starter features ═════════
// Flip a toggle to true, fill the conditional strings below it.
// Each toggle synthesizes a single connector or prompt entry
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

// ═════════════ ADVANCED — author array entries ═════════════

@description('Optional. Connector definitions for any kind not covered by toggles above (kusto, mcp, github, azuredevops, teams, outlook, servicenow, pagerduty, grafana) or to override a toggle-generated entry.')
param connectors array = []

@description('Optional. Enable telemetry to track anonymous module usage trends, monitor for bugs, and improve future releases.')
param enableDefaultTelemetry bool = true

// ═══════════════════════════════════════════════════════════════
// DEPLOYMENT — you don't need to edit below this line
// ═══════════════════════════════════════════════════════════════

var subscriptionId = subscription().subscriptionId
var agentResourceGroupName = resourceGroup().name
var fabricPrefix = 'https://api.fabric.microsoft.com/v1/mcp/dataPlane/workspaces/'
var useFabric = startsWith(finopsHubClusterUri, fabricPrefix)
var hubResourceGroupName = costSourceMode == 'Hub' && !useFabric && (empty(finopsHubResourceGroupName) || toLower(finopsHubResourceGroupName) == toLower(agentResourceGroupName))
  ? fail('For Azure Data Explorer, specify a FinOps hub resource group different from the agent resource group.')
  : finopsHubResourceGroupName
var hubUriParts = split(toLower(finopsHubClusterUri), '/')
var hubHostParts = split(hubUriParts[?2] ?? '', '.')
var hubClusterName = hubHostParts[0]
var hubClusterRegion = hubHostParts[?1] ?? ''
var hubDnsCharacters = 'abcdefghijklmnopqrstuvwxyz0123456789-'
var hubDnsLabels = '${hubClusterName}${hubClusterRegion}'
var validHubDns = empty(filter(range(0, length(hubDnsLabels)), i => !contains(hubDnsCharacters, substring(hubDnsLabels, i, 1))))
var expectedHubUri = 'https://${hubClusterName}.${hubClusterRegion}.kusto.windows.net/Hub'
var workspaceId = hubUriParts[?7] ?? ''
var itemId = hubUriParts[?9] ?? ''
var validFabricIds = empty(filter([workspaceId, itemId], id =>
  length(id) != 36 || !empty(filter(range(0, length(id)), i =>
    !contains(contains([8, 13, 18, 23], i) ? '-' : '0123456789abcdef', substring(id, i, 1))
  ))
))
var fabricUri = '${fabricPrefix}${workspaceId}/items/${itemId}/kqlEndpoint'
var hubUri = costSourceMode != 'Hub'
  ? ''
  : useFabric
    ? (validFabricIds && toLower(finopsHubClusterUri) == toLower(fabricUri) ? fabricUri : fail('Enter the MCP Server URI for the Hub KQL database in Microsoft Fabric.'))
    : !empty(hubResourceGroupName) && !empty(hubClusterName) && !empty(hubClusterRegion) && validHubDns && toLower(finopsHubClusterUri) == toLower(expectedHubUri)
      ? expectedHubUri
      : fail('Enter the Azure Data Explorer URI ending in /Hub or the Fabric MCP Server URI.')
var validatedConnectors = empty(filter(connectors, connector => contains(['finops-hub-kusto', 'finops-hub-fabric'], toLower(connector.name))))
  ? connectors
  : fail('The Hub profile manages finops-hub-kusto and finops-hub-fabric. Use the built-in Hub inputs instead.')
var suffix = uniqueString(subscriptionId, agentResourceGroupName, agentName)
var telemetryId = '00f120b5-2007-6120-0000-52ea6e170000'
var finOpsToolkitVersion = '$$ftkver$$'
var recipe = loadJsonContent('recipe-release.json')

var toolkitTags = {
  'ftk-tool': 'FinOps agent for Azure SRE Agent'
  'ftk-version': finOpsToolkitVersion
}
var tagsByType = toObject([
  'Microsoft.App/agents'
  'Microsoft.OperationalInsights/workspaces'
  'Microsoft.Insights/components'
  'Microsoft.ManagedIdentity/userAssignedIdentities'
  'Microsoft.Resources/deploymentScripts'
], resourceType => resourceType, resourceType => union(tags, tagsByResource[?resourceType] ?? {}, toolkitTags))

var applyTags = {
  identity: tagsByType['Microsoft.ManagedIdentity/userAssignedIdentities']
  script: tagsByType['Microsoft.Resources/deploymentScripts']
}

resource defaultTelemetry 'Microsoft.Resources/deployments@2022-09-01' = if (enableDefaultTelemetry) {
  name: 'pid-${telemetryId}-${uniqueString(deployment().name, location)}'
  properties: {
    mode: 'Incremental'
    template: {
      '$schema': 'https://schema.management.azure.com/schemas/2019-04-01/deploymentTemplate.json#'
      contentVersion: '1.0.0.0'
      metadata: {
        _generator: {
          name: 'FinOps toolkit'
          version: '$$ftkver$$'
        }
      }
      resources: []
    }
  }
}

module state 'bicep/agent-state.bicep' = {
  name: 'state-${uniqueString(deployment().name)}'
  params: {
    agentName: agentName
    tags: tagsByType['Microsoft.App/agents']
  }
}

module core 'bicep/agent-core.bicep' = {
  name: 'core-${uniqueString(deployment().name)}'
  params: {
    agentName: agentName
    location: location
    suffix: suffix
    accessLevel: accessLevel
    actionMode: actionMode
    targetResourceGroups: targetResourceGroups
    subscriptionId: subscriptionId
    upgradeChannel: upgradeChannel
    defaultModelProvider: defaultModelProvider
    defaultModelName: defaultModelName
    tags: {
      agent: state.outputs.agentTags
      workspace: tagsByType['Microsoft.OperationalInsights/workspaces']
      appInsights: tagsByType['Microsoft.Insights/components']
      identity: applyTags.identity
    }
    existingManagedIdentityId: existingManagedIdentityId
    existingAgentAppInsightsId: existingAgentAppInsightsId
    skipRoleAssignments: skipRoleAssignments
    vnetSubnetId: vnetSubnetId
    egressMode: egressMode
    allowedHosts: allowedHosts
    allowedRegistries: allowedRegistries
    allowedCodeRepositories: allowedCodeRepositories
    allowHttpMcpServerNetworkAccess: allowHttpMcpServerNetworkAccess
  }
}

module extensions 'bicep/agent-extensions.bicep' = {
  name: 'ext-${uniqueString(deployment().name)}'
  params: {
    agentName: agentName
    connectors: validatedConnectors
    enableAppInsightsConnector: enableAppInsightsConnector
    appInsightsResourceId: appInsightsResourceId
    appInsightsAppId: appInsightsAppId
    enableLogAnalyticsConnector: enableLogAnalyticsConnector
    lawResourceId: lawResourceId
    enableAzureMonitorConnector: enableAzureMonitorConnector
    azureMonitorLookbackDays: azureMonitorLookbackDays
  }
  dependsOn: [ core ]
}

// Validate the installed profile before changing access to a Hub cluster.
module validateHub 'bicep/agent-apply.bicep' = if (costSourceMode == 'Hub' && !useFabric && !skipRoleAssignments) {
  name: 'validate-hub-${uniqueString(deployment().name)}'
  params: {
    agentName: agentName
    location: location
    suffix: suffix
    tags: applyTags
    recipeArchiveUri: recipe.uri
    recipeArchiveSha256: recipe.sha256
    costSourceMode: costSourceMode
    finopsHubClusterUri: hubUri
    validateProfileOnly: true
  }
  dependsOn: [core, extensions]
}

// Complete database grants before replacing active schedule definitions.
module kustoAccess 'bicep/kusto-access.bicep' = if (costSourceMode == 'Hub' && !useFabric && !skipRoleAssignments) {
  name: 'kusto-${uniqueString(deployment().name)}'
  scope: resourceGroup(subscriptionId, hubResourceGroupName)
  params: {
    clusterName: split(split(hubUri, '/')[2], '.')[0]
    principalId: core.outputs.agentPrincipalId
  }
  dependsOn: [validateHub]
}

// Apply the selected static extras profile to the agent.
module applyNative 'bicep/agent-apply.bicep' = if (costSourceMode == 'Native') {
  name: 'apply-native-${uniqueString(deployment().name)}'
  params: {
    agentName: agentName
    location: location
    suffix: suffix
    tags: applyTags
    recipeArchiveUri: recipe.uri
    recipeArchiveSha256: recipe.sha256
    costSourceMode: costSourceMode
  }
  dependsOn: [ core, extensions ]
}

module applyHub 'bicep/agent-apply.bicep' = if (costSourceMode == 'Hub') {
  name: 'apply-hub-${uniqueString(deployment().name)}'
  params: {
    agentName: agentName
    location: location
    suffix: suffix
    tags: applyTags
    recipeArchiveUri: recipe.uri
    recipeArchiveSha256: recipe.sha256
    costSourceMode: costSourceMode
    finopsHubClusterUri: hubUri
  }
  dependsOn: [core, extensions, kustoAccess]
}

output agentId string = core.outputs.agentId
output agentDataPlaneUrl string = core.outputs.agentDataPlaneUrl
output managedIdentityId string = core.outputs.managedIdentityId
output agentPrincipalId string = core.outputs.agentPrincipalId
output applyIdentityId string = costSourceMode == 'Native' ? applyNative!.outputs.applyIdentityId : applyHub!.outputs.applyIdentityId
output applyRoleAssignmentIds array = costSourceMode == 'Native' ? applyNative!.outputs.applyRoleAssignmentIds : applyHub!.outputs.applyRoleAssignmentIds
output lawId string = core.outputs.lawId

// Quick links to open the agent / its resource group in the portal.
output agentPortalUrl string = 'https://sre.azure.com/#/agent/${subscription().subscriptionId}/${agentResourceGroupName}/${agentName}'
output resourceGroupPortalUrl string = 'https://portal.azure.com/#@/resource/subscriptions/${subscription().subscriptionId}/resourceGroups/${agentResourceGroupName}/overview'
