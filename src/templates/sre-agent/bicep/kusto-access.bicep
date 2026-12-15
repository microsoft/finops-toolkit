// Grants the agent's system-assigned identity read access to every database on the FinOps hub
// Data Explorer cluster. Scope this module to the resource group that contains the cluster.

@description('Required. Name of the FinOps hub Data Explorer cluster.')
param clusterName string

@description('Required. Object ID of the agent system-assigned identity.')
param principalId string

@description('Optional. Tenant ID of the identity. Default = current tenant.')
param tenantId string = tenant().tenantId

resource cluster 'Microsoft.Kusto/clusters@2023-08-15' existing = {
  name: clusterName
}

resource viewer 'Microsoft.Kusto/clusters/principalAssignments@2023-08-15' = {
  parent: cluster
  name: guid(cluster.id, principalId, 'AllDatabasesViewer')
  properties: {
    principalId: principalId
    principalType: 'App'
    role: 'AllDatabasesViewer'
    tenantId: tenantId
  }
}
