// modules/agent-extensions.bicep
//
// Two input layers:
//   (1) Toggle params (enable*) + their conditional inputs synthesize one
//       built-in entry each (e.g. builtInConnectors).
//   (2) Caller-supplied arrays (connectors, etc.) — advanced authoring.
// The two layers are concat-merged before the resource loop, so a customer
// can flip a toggle, fill in two strings, and skip array authoring entirely.
//
// Note: only sub-resource types currently registered with the regional SRE
// Agent ARM RP are deployed here. Script-only types (repos, repoInstructions,
// knowledge, plugin marketplaces/installations) live in apply-extras.sh.

param agentName string

// ── Caller arrays (advanced) ──
param connectors array = []

// ── Toggles (forwarded from main.bicep) ──
param enableAppInsightsConnector bool = false
param appInsightsResourceId string = ''
param appInsightsAppId string = ''
param enableLogAnalyticsConnector bool = false
param lawResourceId string = ''
param enableAzureMonitorConnector bool = false
param azureMonitorLookbackDays int = 7

// ─────────── Synthesize built-in entries from toggles ───────────
// Connector shape:
//   properties: { dataConnectorType, dataSource, extendedProperties, identity }
// identity: 'system' = system-assigned MI, '' = none, '<UAMI resourceId>' = user-assigned.

var builtInConnectors = concat(
  enableAppInsightsConnector ? [
    {
      name: 'app-insights'
      properties: {
        dataConnectorType: 'AppInsights'
        dataSource: appInsightsResourceId
        extendedProperties: {
          armResourceId: appInsightsResourceId
          resource: { name: empty(appInsightsResourceId) ? '' : last(split(appInsightsResourceId, '/')) }
          appId: appInsightsAppId
        }
        identity: 'system'
      }
    }
  ] : [],
  enableLogAnalyticsConnector ? [
    {
      name: 'log-analytics'
      properties: {
        dataConnectorType: 'LogAnalytics'
        dataSource: lawResourceId
        extendedProperties: {
          armResourceId: lawResourceId
          resource: { name: empty(lawResourceId) ? '' : last(split(lawResourceId, '/')) }
        }
        identity: 'system'
      }
    }
  ] : [],
  enableAzureMonitorConnector ? [
    {
      name: 'azure-monitor'
      properties: {
        dataConnectorType: 'AzureMonitor'
        dataSource: subscription().id
        extendedProperties: {
          armResourceId: subscription().id
          lookbackDays: azureMonitorLookbackDays
        }
        identity: 'system'
      }
    }
  ] : []
)

// ─────────── Merge built-in + caller-supplied ───────────

var callerConnectorNames = map(connectors, connector => toLower(connector.name))
var allConnectors = concat(
  filter(builtInConnectors, connector => !contains(callerConnectorNames, toLower(connector.name))),
  connectors
)

// ─────────── Resource loops ───────────

resource parent 'Microsoft.App/agents@2026-07-01' existing = {
  name: agentName
}

// ─────────── NOT deployed via Bicep ───────────────────────────
// All child resources except connectors are deployed via data-plane
// (apply-extras.sh) to avoid ARM tenant restrictions that block 3P tenants.

// Connectors (working typed shape — see comment above builtInConnectors).
@batchSize(1)
resource connectorRes 'Microsoft.App/agents/connectors@2026-07-01' = [for c in allConnectors: {
  parent: parent
  name: c.name
  properties: c.properties
}]
