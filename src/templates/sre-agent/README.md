# FinOps SRE Agent

Deploy an Azure SRE Agent for Azure Cost Management or an existing FinOps hub.

The template uses one infrastructure deployment and one packaged configuration flow. Select the `Native` or `Hub` cost source at deployment time. The release ZIP contains two static configuration files: `extras-native.json` and `extras-hub.json`.

## Prerequisites

- An Azure subscription with permission to deploy subscription-scoped resources and role assignments
- A supported Azure SRE Agent region
- For the `Hub` profile, an existing FinOps hub with its Azure Data Explorer cluster URI and resource group
- A versioned release ZIP containing:
  - `extras-native.json`
  - `extras-hub.json`
  - `apply-extras.sh`
- The SHA-256 checksum of that ZIP

For the interim preview before v16 is released, the versioned archive is published at <https://github.com/microsoft/finops-toolkit/releases/tag/v16-preview>.

## Deploy

Deploy `main.bicep` at subscription scope. The `costSourceMode` parameter accepts `Native` or `Hub`.

```bash
az deployment sub create \
  --location eastus2 \
  --name finops-sre-agent \
  --template-file main.bicep \
  --parameters \
    agentName=finops-sre \
    agentResourceGroupName=finops-sre-rg \
    costSourceMode=Native \
    'targetResourceGroups=["workload-rg"]' \
    recipeArchiveUri=https://github.com/microsoft/finops-toolkit/releases/download/v16-preview/sre-agent-v16-preview.zip \
    recipeArchiveSha256=<sha256>
```

For the `Hub` profile, also provide the existing hub values:

```bash
finopsHubClusterUri=https://<cluster>.<region>.kusto.windows.net/Hub
finopsHubResourceGroupName=<finops-hub-resource-group>
```

The deployment script validates the archive checksum, extracts the selected static extras file, and applies it. It does not assemble or generate agent configuration during deployment.

## Portal deployment

`createUiDefinition.json` collects the common deployment values and the selected cost source. FinOps hub values are shown only for the `Hub` profile. The form also collects the versioned release ZIP URI and its SHA-256 checksum.

## Profiles

| Profile | Cost data source | Hub inputs | Kusto access |
|---|---|---|---|
| `Native` | Azure Cost Management through the Azure Resource Manager MCP connector | Not used | Not granted |
| `Hub` | Existing FinOps hub in Azure Data Explorer plus Azure Resource Manager MCP for live Azure evidence | Cluster database URI and cluster resource group | Grants the agent identity `AllDatabasesViewer` on the selected cluster |

Both profiles are Low access and Review mode by default. The release ZIP is the only agent configuration input used by either profile.

Both profiles install `azure-capacity-management` from the `microsoft/azcapman` marketplace with automatic updates disabled. The Hub profile also installs `finops-toolkit` from the `microsoft/finops-toolkit` marketplace with automatic updates disabled. The build packages only `azure-cost-management` and `azure-quotas` from a pinned revision of [MicrosoftDocs/Agent-Skills](https://github.com/MicrosoftDocs/Agent-Skills) and adds them individually.

Both profiles use the hosted [Microsoft Learn MCP server](https://github.com/MicrosoftDocs/mcp) to search and fetch current documentation instead of indexing Microsoft Learn pages as knowledge sources. The connector doesn't require credentials. Reapplying a profile doesn't remove Microsoft Learn pages indexed by an earlier deployment.

## Automation state

Scheduled automations are disabled by default. `HubsHealthCheck` remains enabled in the Hub profile. Enable other automations explicitly after reviewing their permissions, schedules, and delivery behavior.

The template grants **Reader** and **Log Analytics Reader** only on `targetResourceGroups`. Before enabling any of the 17 `Native` scheduled tasks, grant the agent's managed identity (`managedIdentityId`) the required subscription or billing-scope roles:

- **Cost, budget, alert, and benefit schedules** (`Monthly`, `Semiannual`, `AIWorkloadCostAnalysis`, `CostOptimization`, `AlertCoverageAudit`, `BudgetCoverageAudit`, `BenefitRecommendationReview`): `Cost Management Reader` on target subscriptions or billing scopes, plus `Reader` on target subscriptions (`Cost Management Contributor` only if creating budgets or anomaly alerts).
- **Capacity, quota, and SKU schedules** (`CapacityDailyMonitor`, `CapacityWeeklySupplyReview`, `CapacityMonthlyPlanning`, `CapacityQuarterlyStrategy`, `ComputeUtilizationTrend`, `DbQuotaAudit`, `NonComputeQuotaAudit`, `SkuAvailabilityAudit`, `StoragePaasGrowthForecast`): `Reader` on target subscriptions, plus `Cost Management Reader` for schedules that review commitment utilization and recommendations.
- **Advisor suppression schedule** (`AdvisorSuppressionReview`): `Reader` on target subscriptions (`Advisor Contributor` or `Contributor` only if creating or updating suppressions).

## Post-deployment setup

### Authorize Microsoft Teams

1. Open [Azure SRE Agent](https://sre.azure.com).
2. Select the deployed agent, then open **Builder** > **Connectors**.
3. Open **Microsoft Teams** and complete interactive OAuth authorization.

Until authorization is complete, the Teams connector can report an OAuth or `Error` status. This is expected and does not indicate a failed agent deployment. The template does not collect, store, or automate user credentials.

### Clean up the apply identity

The deployment script removes its own container and storage on success, but the temporary apply identity (`<agentName>-apply-<suffix>`) and its agent-scoped `SRE Agent Administrator` and `Contributor` role assignments remain. After verifying the agent, an authorized administrator can remove the role assignments first and then delete the identity using the `applyRoleAssignmentIds` and `applyIdentityId` deployment outputs:

```bash
az role assignment delete --ids <applyRoleAssignmentIds>
az identity delete --ids <applyIdentityId>
```

Re-running the template recreates the apply identity and role assignments automatically if needed later.

## Main parameters

| Parameter | Required | Description |
|---|---|---|
| `agentName` | Yes | Agent name |
| `agentResourceGroupName` | Yes | Resource group for agent resources |
| `costSourceMode` | Yes | `Native` or `Hub` |
| `recipeArchiveUri` | Yes | HTTPS URI for the versioned release ZIP |
| `recipeArchiveSha256` | Yes | SHA-256 checksum for the ZIP |
| `targetResourceGroups` | No | Resource groups the agent can observe |
| `finopsHubClusterUri` | Hub only | FinOps hub Data Explorer database URI ending in `/Hub` |
| `finopsHubResourceGroupName` | Hub only | Resource group containing the Data Explorer cluster |
| `defaultModelProvider` | No | `MicrosoftFoundry` or `Anthropic` |
| `defaultModelName` | No | Model name; defaults to `Automatic` |
| `enableDefaultTelemetry` | No | Enables anonymous deployment telemetry by default. Set to `false` to opt out. |

## Package contents

| File | Purpose |
|---|---|
| `extras-native.json` | Preassembled Azure Cost Management profile |
| `extras-hub.json` | Preassembled FinOps hubs profile |
| `apply-extras.sh` | Applies the selected profile through the SRE Agent control and data planes |
| `main.bicep` | Subscription deployment entry point |
| `bicep/agent-apply.bicep` | Deployment-script identity, RBAC, and script resource |
| `bicep/apply-recipe.sh` | Verifies and extracts the archive, then selects the profile |
| `createUiDefinition.json` | Azure portal deployment form |

## Validation

From the repository root, build the template and validate the generated profiles before publishing a release:

```bash
pwsh -File src/scripts/Build-Toolkit.ps1 sre-agent
jq -e . release/sre-agent/createUiDefinition.json >/dev/null
jq -e 'all(.skills[]; .skillContent | length > 0)' release/sre-agent/extras-{native,hub}.json >/dev/null
```

Confirm that the release ZIP contains both extras files and `apply-extras.sh`, then record its SHA-256 checksum for deployment.
