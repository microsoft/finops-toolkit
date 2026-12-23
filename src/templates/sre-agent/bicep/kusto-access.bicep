// Grants the agent's system-assigned identity read access to the FinOps hub databases.

@description('Required. Name of the FinOps hub Data Explorer cluster.')
param clusterName string

@description('Required. Object ID of the agent system-assigned identity.')
param principalId string

@description('Optional. Tenant ID of the identity. Default = current tenant.')
param tenantId string = tenant().tenantId

resource cluster 'Microsoft.Kusto/clusters@2023-08-15' existing = {
  name: clusterName
}

var databaseNames = ['Hub', 'Ingestion']

resource databases 'Microsoft.Kusto/clusters/databases@2023-08-15' existing = [for name in databaseNames: {
  parent: cluster
  name: name
}]

resource viewer 'Microsoft.Kusto/clusters/databases/principalAssignments@2023-08-15' = [for (name, i) in databaseNames: {
  parent: databases[i]
  name: guid(cluster.id, name, principalId, 'Viewer')
  properties: {
    principalId: principalId
    principalType: 'App'
    role: 'Viewer'
    tenantId: tenantId
  }
}]
