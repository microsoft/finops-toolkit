# FinOps SRE Agent

Deploy an Azure SRE Agent for Microsoft Cost Management or an existing FinOps hub.

The template uses one infrastructure deployment and one packaged configuration flow. Select the `Native` or `Hub` cost source at deployment time. The release ZIP contains two static configuration files: `extras-native.json` and `extras-hub.json`.

## Prerequisites

- An Azure subscription with permission to deploy to the agent's resource group and create role assignments on the scopes you select
- A supported Azure SRE Agent region
- For the `Hub` profile, an existing FinOps hub with its Azure Data Explorer cluster URI and resource group

## Deploy with the Azure CLI

Create or select a resource group. Build the toolkit template by following the [validation instructions](#validation), then deploy the generated ARM template from the repository root. The `costSourceMode` parameter accepts `Native` or `Hub`.

```bash
az deployment group create \
  --resource-group finops-sre-rg \
  --name finops-sre-agent \
  --template-file release/sre-agent/azuredeploy.json \
  --parameters \
    agentName=finops-sre \
    location=eastus2 \
    costSourceMode=Native
```

For the `Hub` profile, deploy the agent to a separate resource group in the same subscription as the hub. This keeps permissions on the hub and on the agent at separate scopes. Set `--resource-group` to the agent's resource group and `finopsHubResourceGroupName` to the group that contains the Data Explorer cluster.

```bash
az deployment group create \
  --resource-group finops-sre-rg \
  --name finops-sre-agent \
  --template-file release/sre-agent/azuredeploy.json \
  --parameters \
    agentName=finops-sre \
    location=eastus2 \
    costSourceMode=Hub \
    finopsHubClusterUri=https://example-cluster.eastus2.kusto.windows.net/Hub \
    finopsHubResourceGroupName=finops-hub-rg
```

The template pins the recipe archive and its checksum. The deployment script verifies the checksum before extracting the archive and applying the selected profile.

## Portal deployment

On the **Basics** tab, use Azure's **Resource group** picker to select or create the agent's resource group. On the **Configuration** tab, select **Microsoft Cost Management** or **FinOps hubs**. For **FinOps hubs**, select the existing Data Explorer cluster in the selected subscription. The form derives the Hub database URI and the cluster's resource group from your selection. To keep permissions separate, deploy the agent to a different resource group from the hub.

For prerequisites and step-by-step instructions, see [Deploy Azure SRE Agent for FinOps](../../../docs-mslearn/toolkit/sre-agent/deploy-sre-agent.md).

The Hub profile manages the `finops-hub-kusto` connector so queries use the same database endpoint and identity as the deployment's Viewer grants. Don't override this connector with the `connectors` parameter.

## Profiles

| Profile | Cost data source | Hub inputs | Kusto access |
|---|---|---|---|
| `Native` | Microsoft Cost Management through the Azure Resource Manager MCP connector | Not used | Not granted |
| `Hub` | Existing FinOps hub in Azure Data Explorer plus Azure Resource Manager MCP for live Azure evidence | Cluster selection in the portal, or cluster database URI and resource group in the Azure CLI | Grants the agent's system-assigned identity `Viewer` on the `Hub` and `Ingestion` databases |

Both profiles are Low access and Review mode by default. The release ZIP is the only agent configuration input used by either profile.

Neither profile installs hooks. The capacity and Hub specialists use their assigned tools instead of general-purpose Python or Azure CLI execution. If a Hub deployment or upgrade requires commands outside those tools, the specialist provides operator guidance rather than running the commands.

Both profiles install `azure-capacity-management` from the `microsoft/azcapman` marketplace and `azure-agent-skills` from `https://github.com/MicrosoftDocs/Agent-Skills`. The Hub profile also installs `microsoft-finops-toolkit` from `https://github.com/microsoft/finops-toolkit`. The recipe contains marketplace URIs, not skill content. The agent downloads and installs skills from those marketplaces. Automatic updates are disabled.

Both profiles use the hosted [Microsoft Learn MCP server](https://github.com/MicrosoftDocs/mcp) to search and fetch current documentation instead of indexing Microsoft Learn pages as knowledge sources. The connector doesn't require credentials. Reapplying a profile doesn't remove Microsoft Learn pages indexed by an earlier deployment.

## Automation state

New scheduled automations are paused by default. Enable other automations explicitly after reviewing their permissions, schedules, and delivery behavior. A new Hub deployment automatically activates `HubsHealthCheck` only after the connector, database grants, and other dependencies succeed. The activation step only applies to schedules marked pending by setup and leaves existing schedule states unchanged.

On redeployment, existing schedules retain their active or paused state. Deploy a new agent to change cost source profiles or Hub clusters. Existing database grants aren't removed when a different cluster is selected. If deployment fails, review the Azure deployment record for resources that ARM created before recipe setup.

The template grants read-only access to the agent's runtime identities on target resource groups, even with `accessLevel` set to `High`. An authorized administrator grants any write permissions separately. For agents deployed from an older preview, review and remove any template-created Contributor grants on target groups before switching to `Low`. An incremental deployment doesn't revoke previous or manually assigned permissions.

The template doesn't grant subscription or billing-scope access. All 17 `Native` schedules and 18 of the 19 `Hub` schedules are paused by default so they don't fail without that access (`HubsHealthCheck` uses the `Viewer` access on `Hub` and `Ingestion` granted during `Hub` deployment). Before enabling a paused schedule, grant the required roles on each target subscription, management group, or billing scope:

- **Azure Resource Manager MCP connector**: Uses the agent's system-assigned managed identity (`agentPrincipalId` deployment output).
- **Custom Python tools** (`benefit-recommendations`, `capacity-reservation-groups`, `db-service-quotas`, `non-compute-quotas`, `resource-graph-query`, `sku-availability`, `vm-quota-usage`, `zone-mapping`, and write tools): Run using the agent's user-assigned managed identity (`<agentName>-id-<suffix>`, resource ID output in `managedIdentityId`; select this managed identity in the portal or use its object/principal ID for CLI and billing-scope assignments). See [Agent identity in Azure SRE Agent](https://learn.microsoft.com/azure/sre-agent/agent-identity).

- **Cost, budget, alert, and benefit schedules** (`Monthly`, `Semiannual`, `AIWorkloadCostAnalysis`, `CostOptimization`, `AlertCoverageAudit`, `BudgetCoverageAudit`, `BenefitRecommendationReview`): `Reader` on target subscriptions, plus `Cost Management Reader` on target subscriptions or management groups in `Native` or when using `benefit-recommendations` in either profile (for agreement-level billing-scope queries, grant **Billing account reader**, **Billing profile reader**, or **Invoice section reader** for MCA, or **EnrollmentReader**/**DepartmentReader** for EA). Grant `Cost Management Contributor` on target subscriptions or resource groups only if creating budgets or anomaly alerts.
- **Capacity, quota, and SKU schedules** (`CapacityDailyMonitor`, `CapacityWeeklySupplyReview`, `CapacityMonthlyPlanning`, `CapacityQuarterlyStrategy`, `ComputeUtilizationTrend`, `DbQuotaAudit`, `NonComputeQuotaAudit`, `SkuAvailabilityAudit`, `StoragePaasGrowthForecast`): `Reader` on target subscriptions, plus `Cost Management Reader` (or the MCA/EA billing reader role for billing-scope queries) for schedules that review commitment utilization and recommendations (`CapacityDailyMonitor`, `CapacityWeeklySupplyReview`, `CapacityMonthlyPlanning`, `CapacityQuarterlyStrategy`).
- **Hub monitoring scope schedule** (`MonitoringScopeValidation`, `Hub` only): `Reader` on target subscriptions (in addition to the `Viewer` access on `Hub` and `Ingestion` granted during deployment).
- **Advisor suppression schedule** (`AdvisorSuppressionReview`): `Reader` on target subscriptions (`Advisor Contributor` or `Contributor` only if creating or updating suppressions).

To assign roles after deployment, make sure you have the required assignment permissions at each target scope:

- **Subscriptions and management groups**: Requires **Role Based Access Control Administrator**, **User Access Administrator**, or **Owner** on the target scope. See [Assign Azure roles using the Azure portal](https://learn.microsoft.com/azure/role-based-access-control/role-assignments-portal) or [Assign Azure roles using Azure CLI](https://learn.microsoft.com/azure/role-based-access-control/role-assignments-cli).
- **Microsoft Customer Agreement (MCA) billing scopes**: Requires **Owner** on the billing account, billing profile, or invoice section. See [Manage billing roles in the Azure portal](https://learn.microsoft.com/azure/cost-management-billing/manage/understand-mca-roles#manage-billing-roles-in-the-azure-portal).
- **Enterprise Agreement (EA) billing scopes**: Requires **Enrollment writer** (or **Department writer** for department scope) permissions. See [Assign Enterprise Agreement roles to service principals](https://learn.microsoft.com/azure/cost-management-billing/manage/assign-roles-azure-service-principals).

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

Rerunning the template recreates the apply identity and role assignments automatically if needed later.

## Main parameters

| Parameter | Required | Description |
|---|---|---|
| `agentName` | Yes | Agent name |
| `costSourceMode` | Yes | `Native` or `Hub` |
| `targetResourceGroups` | No | Resource groups the agent can observe |
| `finopsHubClusterUri` | Hub only | FinOps hub Data Explorer database URI ending in `/Hub` |
| `finopsHubResourceGroupName` | Hub only | Resource group containing the Data Explorer cluster |
| `existingManagedIdentityId` | No | Use an existing user-assigned managed identity. Set up its target group and deployment group permissions separately. |
| `skipRoleAssignments` | No | Skips role assignments for the deployer and runtime identities, including Hub database grants. Use only if that access is already configured. The setup identity still receives its deployment-time roles. |
| `defaultModelProvider` | No | `MicrosoftFoundry` or `Anthropic` |
| `defaultModelName` | No | Model name; defaults to `Automatic` |
| `enableDefaultTelemetry` | No | Enables anonymous deployment telemetry by default. Set to `false` to opt out. |

## Package contents

| File | Purpose |
|---|---|
| `extras-native.json` | Preassembled Microsoft Cost Management profile |
| `extras-hub.json` | Preassembled FinOps hubs profile |
| `apply-extras.sh` | Applies the selected profile through the SRE Agent control and data planes |
| `main.bicep` | Resource group deployment entry point |
| `recipe-release.json` | Build-generated archive URI and SHA-256 embedded in the deployment template |
| `bicep/agent-apply.bicep` | Deployment-script identity, RBAC, and script resource |
| `bicep/apply-recipe.sh` | Verifies and extracts the archive, then selects the profile |
| `createUiDefinition.json` | Azure portal deployment form |

## Validation

From the repository root, build the template and validate the generated profiles before publishing a release:

```bash
pwsh -File src/scripts/Build-Toolkit.ps1 sre-agent
jq -e . release/sre-agent/createUiDefinition.json >/dev/null
jq -e . release/sre-agent/extras-{native,hub}.json >/dev/null
```

The build creates the recipe ZIP and embeds its URL and SHA-256 in the deployment template. Packaging copies that same ZIP to `release/` for upload. Publish the template and its matching `sre-agent-recipe-<sha256>.zip` together. Prerelease builds use the `v<version>-preview` release tag. Keep earlier recipe assets available while their templates are still in use.
