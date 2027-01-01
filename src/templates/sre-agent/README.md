# FinOps SRE Agent

Deploy an Azure SRE Agent for Microsoft Cost Management or an existing FinOps hub.

The template uses one infrastructure deployment and one packaged configuration flow. Select the `Native` or `Hub` cost source at deployment time. The release ZIP contains two static configuration files: `extras-native.json` and `extras-hub.json`.

## Prerequisites

- An Azure subscription with permission to deploy to the agent's resource group and create role assignments on the scopes you select
- Permission for the deploying identity to create a deployment script and its temporary storage account and container group. The required permissions include `Microsoft.Resources/deploymentScripts/write` and `Microsoft.ContainerInstance/containerGroups/write`. Azure Policy must allow Shared Key access on the temporary storage account. See [Minimum permissions for deployment scripts](https://learn.microsoft.com/azure/azure-resource-manager/bicep/deployment-script-bicep#configure-the-minimum-permissions).
- A supported Azure SRE Agent region
- For the `Hub` profile, an existing FinOps hub in Azure Data Explorer or Microsoft Fabric

## Deploy with the Azure CLI

Create or select a resource group. Use the published template URI in the following examples. The template references its matching recipe archive. To deploy the preview instead, use the deployment link in the [v16 preview release notes](https://github.com/microsoft/finops-toolkit/releases/tag/v16-preview). The `costSourceMode` parameter accepts `Native` or `Hub`.

```bash
az deployment group create \
  --resource-group finops-sre-rg \
  --name finops-sre-agent \
  --template-uri https://raw.githubusercontent.com/microsoft/finops-toolkit/main/docs/deploy/sre-agent-latest.json \
  --parameters \
    agentName=finops-sre \
    location=eastus2 \
    costSourceMode=Native
```

For **FinOps hubs (Azure Data Explorer)**, deploy the agent to a separate resource group in the same subscription as the hub. Set `finopsHubResourceGroupName` to the group that contains the Data Explorer cluster.

```bash
az deployment group create \
  --resource-group finops-sre-rg \
  --name finops-sre-agent \
  --template-uri https://raw.githubusercontent.com/microsoft/finops-toolkit/main/docs/deploy/sre-agent-latest.json \
  --parameters \
    agentName=finops-sre \
    location=eastus2 \
    costSourceMode=Hub \
    finopsHubClusterUri=https://example-cluster.eastus2.kusto.windows.net/Hub \
    finopsHubResourceGroupName=finops-hub-rg
```

For **FinOps hubs (Microsoft Fabric)**, use the [MCP Server URI](https://learn.microsoft.com/fabric/real-time-intelligence/mcp-remote-eventhouse#find-the-mcp-server-uri) for the `Hub` KQL database. Don't append `/Hub`. Omit `finopsHubResourceGroupName`.

```bash
az deployment group create \
  --resource-group finops-sre-rg \
  --name finops-sre-agent \
  --template-uri https://raw.githubusercontent.com/microsoft/finops-toolkit/main/docs/deploy/sre-agent-latest.json \
  --parameters \
    agentName=finops-sre \
    location=eastus2 \
    costSourceMode=Hub \
    finopsHubClusterUri=https://api.fabric.microsoft.com/v1/mcp/dataPlane/workspaces/11112222-bbbb-3333-cccc-4444dddd5555/items/b1b1b1b1-cccc-dddd-eeee-f2f2f2f2f2f2/kqlEndpoint
```

The template pins the recipe archive and its checksum. The deployment script verifies the checksum before extracting the archive and applying the selected profile.

## Portal deployment

On the **Basics** tab, select or create the agent's resource group. On the **Configuration** tab, choose **Microsoft Cost Management**, **FinOps hubs (Azure Data Explorer)**, or **FinOps hubs (Microsoft Fabric)**. For Azure Data Explorer, select the cluster. For Fabric, open the `Hub` KQL database. In **Database details** > **Overview**, copy the **MCP Server URI** and paste it into **Fabric MCP server URI**.

For prerequisites and step-by-step instructions, see [Deploy Azure SRE Agent for FinOps](../../../docs-mslearn/toolkit/sre-agent/deploy-sre-agent.md).

The Hub profile uses `finops-hub-kusto` for Azure Data Explorer and `finops-hub-fabric` for the Fabric eventhouse MCP server. The template selects the system-assigned identity by default. Don't override these connectors with the `connectors` parameter. Fabric specialists retrieve named KQL templates from `finops-hub-queries.md` and run them with `executeQuery`. If you used the earlier Fabric preview with a Kusto connector, deploy a new agent to use MCP.

For Fabric, [configure access after deployment](../../../docs-mslearn/toolkit/sre-agent/deploy-sre-agent.md#configure-fabric-access). Check which managed identity `finops-hub-fabric` uses and verify the token scope is `https://api.fabric.microsoft.com/.default`. The Fabric tenant setting **Service principals can call Fabric public APIs** must include that identity. It doesn't grant database access.

Grant **Viewer** on `Hub` and `Ingestion` to the same identity. The MCP endpoint targets `Hub`, but `Costs()` reads tables in `Ingestion`. Ask the agent to run `print details=current_principal_details()` through Fabric MCP to verify the caller, then run `Costs() | take 1 | count` through the same tool.

## Profiles

| Profile | Cost data source | Hub inputs | Database access |
|---|---|---|---|
| `Native` | Microsoft Cost Management through the Azure Resource Manager MCP connector | Not used | Not granted |
| `Hub` | Existing FinOps hub in Azure Data Explorer plus Azure Resource Manager MCP for live Azure evidence | Cluster selection in the portal, or cluster database URI and resource group in the Azure CLI | Grants the agent's system-assigned identity `Viewer` on the `Hub` and `Ingestion` databases |
| `Hub` | Existing FinOps hub in Microsoft Fabric | MCP Server URI for the `Hub` KQL database | Grant the connector's managed identity **Viewer** on `Hub` and `Ingestion`. The template doesn't grant Fabric permissions. |

Both profiles are Low access and Review mode by default. The release ZIP is the only agent configuration input used by either profile.

Neither profile installs hooks. The capacity and Hub specialists use their assigned tools instead of general-purpose Python or Azure CLI execution. If a Hub deployment or upgrade requires commands outside those tools, the specialist provides operator guidance rather than running the commands.

Both profiles install `azure-capacity-management` from the `microsoft/azcapman` marketplace and `azure-agent-skills` from `https://github.com/MicrosoftDocs/Agent-Skills`. The Hub profile also installs `microsoft-finops-toolkit` from `https://github.com/microsoft/finops-toolkit`. The recipe contains marketplace URIs, not skill content. The agent downloads and installs skills from those marketplaces. Automatic updates are disabled.

Both profiles use the hosted [Microsoft Learn MCP server](https://github.com/MicrosoftDocs/mcp) to search and fetch current documentation instead of indexing Microsoft Learn pages as knowledge sources. The connector doesn't require credentials. Reapplying a profile doesn't remove Microsoft Learn pages indexed by an earlier deployment.

## Automation state

New scheduled automations, including `HubsHealthCheck`, are paused by default. Enable the automations you want to run after reviewing their permissions, schedules, and delivery behavior.

To upgrade from `Native` to `Hub`, run the Azure Data Explorer or Fabric example with the same agent name, resource group, and region. To switch back to `Native` or change clusters or eventhouses, deploy a new agent. The deployment doesn't remove existing database grants.

Before updating the agent, the template reads and preserves the installer's profile, cluster, and pending-health tags. The `tags` and `tagsByResource` inputs can't override these state tags. A missing agent starts with no installer state; other read failures stop deployment.

An upgrade replaces the Native recipe's instructions, prompts, schedule definitions, subagents, and tools with the Hub versions. Redeployment reapplies the selected recipe. Use separate names for your own MCP servers, skills, tools, and schedules. The recipe leaves those additions alone.

You control permissions, connector security settings, and which schedules run. Existing schedules keep their active or paused state.

The template grants read-only access to the agent's runtime identities on target resource groups, even with `accessLevel` set to `High`. An authorized administrator grants any write permissions separately. For agents deployed from an older preview, review and remove any template-created Contributor grants on target groups before switching to `Low`. An incremental deployment doesn't revoke previous or manually assigned permissions.

The template doesn't grant subscription or billing-scope access. Before enabling a paused schedule, grant the required roles on each target subscription, management group, or billing scope. `HubsHealthCheck` requires read access to `Hub` and `Ingestion`.

- **Azure Resource Manager MCP connector**: Uses the agent's system-assigned managed identity (`agentPrincipalId` deployment output).
- **Custom Python tools** (`benefit-recommendations`, `capacity-reservation-groups`, `db-service-quotas`, `list-anomaly-alerts`, `non-compute-quotas`, `resource-graph-query`, `sku-availability`, `vm-quota-usage`, `zone-mapping`, and write tools): Run using the agent's user-assigned managed identity (`<agentName>-id-<suffix>`, resource ID output in `managedIdentityId`; select this managed identity in the portal or use its object/principal ID for CLI and billing-scope assignments). See [Agent identity in Azure SRE Agent](https://learn.microsoft.com/azure/sre-agent/agent-identity).

- **Cost, budget, alert, and benefit schedules** (`Monthly`, `Semiannual`, `AIWorkloadCostAnalysis`, `CostOptimization`, `AlertCoverageAudit`, `BudgetCoverageAudit`, `BenefitRecommendationReview`): `Reader` on target subscriptions, plus `Cost Management Reader` on target subscriptions or management groups in `Native` or when using `benefit-recommendations` in either profile (for agreement-level billing-scope queries, grant **Billing account reader**, **Billing profile reader**, or **Invoice section reader** for MCA, or **EnrollmentReader**/**DepartmentReader** for EA). Grant `Cost Management Contributor` on target subscriptions or resource groups only if creating budgets or anomaly alerts.
- **Capacity, quota, and SKU schedules** (`CapacityDailyMonitor`, `CapacityWeeklySupplyReview`, `CapacityMonthlyPlanning`, `CapacityQuarterlyStrategy`, `ComputeUtilizationTrend`, `DbQuotaAudit`, `NonComputeQuotaAudit`, `SkuAvailabilityAudit`, `StoragePaasGrowthForecast`): `Reader` on target subscriptions, plus `Cost Management Reader` (or the MCA/EA billing reader role for billing-scope queries) for schedules that review commitment utilization and recommendations (`CapacityDailyMonitor`, `CapacityWeeklySupplyReview`, `CapacityMonthlyPlanning`, `CapacityQuarterlyStrategy`).
- **Hub monitoring scope schedule** (`MonitoringScopeValidation`, `Hub` only): `Reader` on target subscriptions in addition to read access to `Hub` and `Ingestion`.
- **Advisor suppression schedule** (`AdvisorSuppressionReview`): `Reader` on target subscriptions (`Advisor Contributor` or `Contributor` only if creating or updating suppressions).

To compare availability zone mappings across subscriptions with `zone-mapping`:

1. [Register the `Microsoft.Resources/AvailabilityZonePeering` feature](https://learn.microsoft.com/azure/azure-resource-manager/management/preview-features) on the reference subscription, not on the peer subscriptions listed in the request.
2. On the reference subscription, assign the agent's user-assigned managed identity a [custom role](https://learn.microsoft.com/azure/role-based-access-control/custom-roles) that grants `Microsoft.Resources/checkZonePeers/action`. Also grant `Microsoft.Resources/subscriptions/locations/read`, either in that custom role or through **Reader**. Both profiles read the reference zones to check that peer mappings are complete. **Reader** alone doesn't grant the comparison action.

To assign roles after deployment, make sure you have the required assignment permissions at each target scope:

- **Subscriptions and management groups**: Requires **Role Based Access Control Administrator**, **User Access Administrator**, or **Owner** on the target scope. See [Assign Azure roles using the Azure portal](https://learn.microsoft.com/azure/role-based-access-control/role-assignments-portal) or [Assign Azure roles using Azure CLI](https://learn.microsoft.com/azure/role-based-access-control/role-assignments-cli).
- **Microsoft Customer Agreement (MCA) billing scopes**: Requires **Owner** on the billing account, billing profile, or invoice section. See [Manage billing roles in the Azure portal](https://learn.microsoft.com/azure/cost-management-billing/manage/understand-mca-roles#manage-billing-roles-in-the-azure-portal).
- **Enterprise Agreement (EA) billing scopes**: Requires **Enrollment writer** (or **Department writer** for department scope) permissions. See [Assign Enterprise Agreement roles to service principals](https://learn.microsoft.com/azure/cost-management-billing/manage/assign-roles-azure-service-principals).

## Post-deployment setup

### Set up Microsoft Teams (optional)

The FinOps template doesn't configure Teams. For scheduled delivery, set up Teams after deployment.

- [Set up Teams integration (preview)](https://learn.microsoft.com/en-us/azure/sre-agent/set-up-teams-integration) and follow the [Microsoft Entra Agent ID setup guide](https://learn.microsoft.com/en-us/azure/sre-agent/set-up-entra-agent-id).
- If you use the legacy connector, [set up the Teams connector](https://learn.microsoft.com/en-us/azure/sre-agent/set-up-teams-connector).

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
| `finopsHubClusterUri` | Hub only | Azure Data Explorer URI ending in `/Hub` or the Fabric `Hub` database MCP Server URI ending in `/kqlEndpoint` |
| `finopsHubResourceGroupName` | Azure Data Explorer only | Resource group containing the Data Explorer cluster |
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
| `bicep/agent-state.bicep` | Reads installer-owned state tags before the core deployment |
| `bicep/apply-recipe.sh` | Verifies and extracts the archive, then selects the profile |
| `createUiDefinition.json` | Azure portal deployment form |

## Validation

Run the offline tests from the repository root with Pester 6, Bash, jq, and Python 3. On Windows, the tests use Bash from Git for Windows. The tests simulate Azure and HTTP responses.

```powershell
Invoke-Pester -Path ./src/powershell/Tests/Unit/*SreAgent*.Tests.ps1
```

The Linux workflow also runs the shared KQL checks. It requires Bicep 0.48.1 or later and ShellCheck; local runs skip those checks if the tools aren't installed. Template compilation uses a temporary directory and doesn't change `release/sre-agent`. The additional minimal-recipe installer tests run on Linux and macOS.

To test the four Azure OpenAI reports with synthetic data, sign in to the correct tenant with the Azure CLI. Use an Azure Data Explorer cluster where you can query the `Hub` database. The tests don't read or change hub data.

```powershell
$container = New-PesterContainer -Path ./src/powershell/Tests/Integration/SreAgentKql.Tests.ps1 -Data @{
    ClusterUri = 'https://example-cluster.eastus2.kusto.windows.net'
}
Invoke-Pester -Container $container
```

From the repository root, build the template and validate the generated profiles before publishing a release:

```bash
pwsh -File src/scripts/Build-Toolkit.ps1 sre-agent
jq -e . release/sre-agent/createUiDefinition.json >/dev/null
jq -e . release/sre-agent/extras-{native,hub}.json >/dev/null
```

The build creates the recipe ZIP and embeds its URL and SHA-256 in the deployment template. A local build isn't a deployment source unless its exact recipe archive is available at the URL embedded in the template. Packaging copies that same ZIP to `release/` for upload. Publish the template and its matching `sre-agent-recipe-<sha256>.zip` together. Prerelease builds use the `v<version>-preview` release tag. Keep earlier recipe assets available while their templates are still in use.
