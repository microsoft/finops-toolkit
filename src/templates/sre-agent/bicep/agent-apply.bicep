// Applies the selected extras profile to the deployed agent with a deployment script.

@description('Required. Name of the agent to configure.')
param agentName string

@description('Required. Region for the deployment script identity and container.')
param location string

@description('Required. Suffix used to keep identity names unique.')
param suffix string

@description('Required. Tags for the deployment script and its managed identity.')
param tags {
  identity: object
  script: object
}

@description('Required. HTTPS URI for the versioned release ZIP containing both extras profiles and apply-extras.sh.')
@minLength(9)
param recipeArchiveUri string

@description('Required. SHA-256 of the release ZIP. The script stops when the download does not match.')
@minLength(64)
@maxLength(64)
param recipeArchiveSha256 string

@description('Required. Selects extras-native.json or extras-hub.json from the release ZIP.')
@allowed(['Native', 'Hub'])
param costSourceMode string

@description('Conditional. Validated Azure Data Explorer Hub database URI for the Hub profile.')
param finopsHubClusterUri string = ''

@description('Optional. Forces the script to run again when the value changes. Default = every deployment.')
param forceUpdateTag string = utcNow()

@description('Optional. Activates only a newly created Hub health schedule after its dependencies succeed.')
param activateHubHealthCheck bool = false

var validatedRecipeArchiveUri = startsWith(toLower(recipeArchiveUri), 'https://') ? recipeArchiveUri : fail('recipeArchiveUri must use an HTTPS URI.')

// SRE Agent Administrator - data-plane access to the agent
var sreAgentAdministratorRoleId = 'e79298df-d852-4c6d-84f9-5d13249d1e55'
// Contributor - write the agent's connectors through ARM. Scoped to the agent only.
var contributorRoleId = 'b24988ac-6180-42a0-ab88-20f7382dd24c'

resource agent 'Microsoft.App/agents@2026-07-01' existing = {
  name: agentName
}

// Identity that runs the script. It only has access to this agent.
resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: '${agentName}-apply-${suffix}'
  location: location
  tags: tags.identity
}

resource agentAdministrator 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(agent.id, identity.id, sreAgentAdministratorRoleId)
  scope: agent
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', sreAgentAdministratorRoleId)
    principalId: identity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

resource agentContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(agent.id, identity.id, contributorRoleId)
  scope: agent
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', contributorRoleId)
    principalId: identity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

resource script 'Microsoft.Resources/deploymentScripts@2023-08-01' = {
  name: activateHubHealthCheck ? '${agentName}_activateHubHealth' : '${agentName}_applyExtras'
  dependsOn: [
    agentAdministrator
    agentContributor
  ]
  kind: 'AzureCLI'
  location: location
  tags: tags.script
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${identity.id}': {}
    }
  }
  properties: {
    azCliVersion: '2.89.1'
    retentionInterval: 'PT1H'
    timeout: 'PT1H'
    cleanupPreference: 'OnSuccess'
    scriptContent: loadTextContent('apply-recipe.sh')
    forceUpdateTag: forceUpdateTag
    environmentVariables: [
      {
        name: 'subscriptionId'
        value: subscription().subscriptionId
      }
      {
        name: 'resourceGroupName'
        value: resourceGroup().name
      }
      {
        name: 'agentName'
        value: agentName
      }
      {
        name: 'recipeArchiveUri'
        value: validatedRecipeArchiveUri
      }
      {
        name: 'recipeArchiveSha256'
        value: recipeArchiveSha256
      }
      {
        name: 'costSourceMode'
        value: costSourceMode
      }
      {
        name: 'finopsHubClusterUri'
        value: finopsHubClusterUri
      }
      {
        name: 'activateHubHealthCheck'
        value: activateHubHealthCheck ? 'true' : 'false'
      }
    ]
  }
}

output applyIdentityId string = identity.id
output applyRoleAssignmentIds array = [
  agentAdministrator.id
  agentContributor.id
]
