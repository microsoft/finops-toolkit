param agentName string
param tags object

// Read before core replaces tags. Only the installer may change these state values.
@nullIfNotFound()
resource agent 'Microsoft.App/agents@2026-07-01' existing = {
  name: agentName
}

var stateTagNames = [
  'finops-toolkit-cost-source'
  'finops-toolkit-hub-cluster'
  'finops-toolkit-hub-health-pending'
]
var declaredTags = toObject(
  filter(items(tags), tag => !contains(stateTagNames, toLower(tag.key))),
  tag => tag.key,
  tag => tag.value
)
var installedTags = toObject(
  filter(items(agent.?tags ?? {}), tag => contains(stateTagNames, toLower(tag.key))),
  tag => toLower(tag.key),
  tag => tag.value
)

output agentTags object = union(declaredTags, installedTags)
