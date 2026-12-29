---
title: Deploy Azure SRE Agent for FinOps
description: Deploy Azure SRE Agent with Microsoft Cost Management or an existing FinOps hub.
author: MSBrett
ms.author: brettwil
ms.date: 12/29/2026
ms.topic: tutorial
ms.service: finops
ms.subservice: finops-toolkit
ms.reviewer: brettwil
# customer intent: As a FinOps practitioner, I want to deploy Azure SRE Agent with my preferred cost data source so that I can investigate and review Azure costs.
---

# Tutorial: Deploy Azure SRE Agent for FinOps

Deploy [Azure SRE Agent](/azure/sre-agent/overview) to review spend, investigate cost changes, and run scheduled FinOps reviews. Select **Microsoft Cost Management** or **FinOps hubs** as the cost data source during deployment.

## Prerequisites

- An Azure subscription and permission to deploy to the agent's resource group and create role assignments on the scopes you select.
- Permission for the deploying identity to create a deployment script and its temporary storage account and container group. The required permissions include `Microsoft.Resources/deploymentScripts/write` and `Microsoft.ContainerInstance/containerGroups/write`. Azure Policy must allow Shared Key access on the temporary storage account. See [Minimum permissions for deployment scripts](/azure/azure-resource-manager/bicep/deployment-script-bicep#configure-the-minimum-permissions).
- A [supported Azure SRE Agent region](/azure/sre-agent/supported-regions).
- For **FinOps hubs**, an existing [FinOps hub](../hubs/deploy.md) with configured scopes and ingested cost data. This deployment doesn't support sovereign clouds.
  - **Azure Data Explorer**: Use a cluster in the same subscription as the agent but in a different resource group. The deploying identity needs `Microsoft.Kusto/clusters/databases/principalAssignments/write` on the `Hub` and `Ingestion` databases.
  - **Microsoft Fabric**: Open the `Hub` KQL database in Fabric. In **Database details** > **Overview**, copy the [MCP Server URI](/fabric/real-time-intelligence/mcp-remote-eventhouse#find-the-mcp-server-uri) for the database.

## Deploy from the Azure portal

[![Deploy to Azure](https://raw.githubusercontent.com/Azure/azure-quickstart-templates/master/1-CONTRIBUTION-GUIDE/images/deploytoazure.svg?sanitize=true)][deploy-to-azure]

[deploy-to-azure]: https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fmicrosoft%2Ffinops-toolkit%2Fmain%2Fdocs%2Fdeploy%2Fsre-agent-latest.json/createUIDefinitionUri/https%3A%2F%2Fraw.githubusercontent.com%2Fmicrosoft%2Ffinops-toolkit%2Fmain%2Fdocs%2Fdeploy%2Fsre-agent-latest.ui.json

1. Select [**Deploy to Azure**][deploy-to-azure].
2. On the **Basics** tab, select the subscription, resource group, and location, and enter the agent name. To deploy to a new resource group, select **Create new** under **Resource group**.
3. On the **Configuration** tab, select **Microsoft Cost Management**, **FinOps hubs (Azure Data Explorer)**, or **FinOps hubs (Microsoft Fabric)** in **Cost data source**.
4. For Azure Data Explorer, select the **FinOps hub Data Explorer cluster**. For Microsoft Fabric, paste the database URI into **Fabric MCP server URI**. Use the URI that includes the workspace and item IDs and ends in `/kqlEndpoint`. Don't use the eventhouse query URI or append `/Hub`.
5. To opt out of anonymous deployment telemetry, clear **Enable deployment telemetry**.
6. On the **Tags** tab, add any tags you want to apply to the resources the deployment creates. The deployment doesn't tag existing resources that you reuse.
7. Select **Review + create**, and then select **Create**.

The template specifies the recipe archive and checksum. The deployment verifies the checksum before extracting the archive and applying the selected profile.

For **Azure Data Explorer**, the deployment grants the agent's system-assigned identity **Viewer** on the `Hub` and `Ingestion` databases. For **Microsoft Fabric**, the deployment configures the remote eventhouse MCP server but doesn't grant access. [Configure Fabric access](#configure-fabric-access) before you run queries or enable schedules.

## Configure Fabric access

The connector needs permission to call Fabric APIs and permission to query the databases. The tenant setting doesn't grant access to data. The MCP endpoint targets `Hub`, but standard [FinOps hub functions](../hubs/data-model.md) such as `Costs()` also read tables in `Ingestion`.

1. In Azure SRE Agent, go to **Build + configure** > **Connectors** and edit `finops-hub-fabric`. Verify the **MCP Server URI** for `Hub`, the **Azure AD token scope** (`https://api.fabric.microsoft.com/.default`), and the selected **Managed identity**. The template selects **System assigned** by default. If you use a user-assigned identity, check the resource identified by `managedIdentityId`. Don't use the deployment script identity.
2. Record the selected identity's application (client) ID and object (principal) ID. For the system-assigned identity, `agentPrincipalId` is the object ID, not the client ID. In Microsoft Entra ID, find the managed identity under **Enterprise applications** and match the object ID to get its application ID.
3. Ask a Fabric administrator to check **Tenant settings** > **Developer settings** > [Service principals can call Fabric public APIs](/fabric/admin/service-admin-portal-developer#service-principals-can-call-fabric-public-apis). Make sure the setting includes the connector's identity. If you need to enable access, use a security group scoped to the identities that need it.
4. Ask a database administrator to run these commands separately in the Fabric eventhouse. Replace `<client-id>` and `<tenant-id>` with the managed identity's application ID and Microsoft Entra tenant ID.

   <!-- cSpell:ignore aadapp -->

   ```kusto
   .add database Hub viewers ('aadapp=<client-id>;<tenant-id>')
   ```

   ```kusto
   .show database Hub principals
   ```

   ```kusto
   .add database Ingestion viewers ('aadapp=<client-id>;<tenant-id>')
   ```

   ```kusto
   .show database Ingestion principals
   ```

   For each database, verify that the **Viewer** row's `PrincipalObjectId` matches the identity's object ID. You don't need to grant a workspace role or create a second connector.
5. In the connector, select **Test connection**. If initialization fails, check the MCP error even if the HTTP status is 200. Check the Microsoft Entra sign-in logs for the identity that called Fabric.
6. Confirm that `executeQuery` appears. Ask the agent to run `print details=current_principal_details()` through Fabric MCP. Compare `ObjectId` and `Authority` with the managed identity's object ID and tenant ID. Then ask the agent to run `Costs() | take 1 | count` through the same tool. Running the query yourself tests your own access, not the agent's.

## Upgrade or redeploy the agent

To upgrade from **Microsoft Cost Management** to **FinOps hubs**, repeat the deployment with the same agent name, resource group, and region. Select your Azure Data Explorer cluster or enter your Fabric MCP server URI. The upgrade replaces the recipe's instructions, prompts, schedule definitions, subagents, and tools with their Hub versions. To switch back to **Microsoft Cost Management**, change backends, or use a different cluster or database, deploy a new agent.

Redeployment reapplies the selected recipe. For example, if you disable a tool that the recipe enables, redeployment enables it again. Use separate names for your own MCP servers, skills, tools, and schedules. The recipe leaves those additions alone.

You control permissions, connector security settings, and which schedules run. Existing schedules keep their active or paused state during upgrades and redeployments. New schedules start paused.

If an older preview installed the legacy `azure-mcp-server` connector, remove it when you redeploy. If you used the earlier Fabric preview with a Kusto connector, deploy a new agent to use the Fabric MCP server.

For command-line deployments, see the [Azure CLI deployment instructions](https://github.com/microsoft/finops-toolkit/blob/dev/src/templates/sre-agent/README.md#deploy-with-the-azure-cli).

## Grant permissions after deployment

The deployment doesn't grant subscription or billing-scope access. New schedules start paused in both profiles. `HubsHealthCheck` requires read access to `Hub` and `Ingestion`.

After deployment finishes, grant only the roles needed for the tools and schedules you plan to use on each target subscription, management group, or billing scope:

- **Azure Resource Manager MCP connector**: Uses the agent's system-assigned managed identity (`agentPrincipalId` deployment output).
- **Custom Python tools** (`benefit-recommendations`, `capacity-reservation-groups`, `db-service-quotas`, `list-anomaly-alerts`, `non-compute-quotas`, `resource-graph-query`, `sku-availability`, `vm-quota-usage`, `zone-mapping`, and write tools): Run using the agent's user-assigned managed identity (`<agentName>-id-<suffix>`, resource ID output in `managedIdentityId`). When assigning roles in the Azure portal, select this managed identity; for CLI or billing-scope assignments, use its object (principal) ID. See [Agent identity in Azure SRE Agent](/azure/sre-agent/agent-identity).

| Schedules | Required read roles | Optional write roles |
| --- | --- | --- |
| `Monthly`, `Semiannual`, `AIWorkloadCostAnalysis`, `CostOptimization`, `AlertCoverageAudit`, `BudgetCoverageAudit`, `BenefitRecommendationReview` | **Reader** on target subscriptions. In **Microsoft Cost Management** (`Native`), or when using `benefit-recommendations` in either profile, also grant **Cost Management Reader** on target subscriptions or management groups (for agreement-level billing-scope queries, grant **Billing account reader**, **Billing profile reader**, or **Invoice section reader** for Microsoft Customer Agreement (MCA), or **EnrollmentReader**/**DepartmentReader** for Enterprise Agreement (EA)). | **Cost Management Contributor** on target subscriptions or resource groups to create budgets or anomaly alerts |
| `CapacityDailyMonitor`, `CapacityWeeklySupplyReview`, `CapacityMonthlyPlanning`, `CapacityQuarterlyStrategy`, `ComputeUtilizationTrend`, `DbQuotaAudit`, `NonComputeQuotaAudit`, `SkuAvailabilityAudit`, `StoragePaasGrowthForecast` | **Reader** on target subscriptions, plus **Cost Management Reader** (or the MCA/EA billing reader role for billing-scope queries) for schedules that review commitment utilization and recommendations (`CapacityDailyMonitor`, `CapacityWeeklySupplyReview`, `CapacityMonthlyPlanning`, `CapacityQuarterlyStrategy`) | — |
| `MonitoringScopeValidation` (`Hub` only) | **Reader** on target subscriptions and read access to `Hub` and `Ingestion` | — |
| `AdvisorSuppressionReview` | **Reader** on target subscriptions | **Advisor Contributor** (or **Contributor**) on target scopes to suppress recommendations |

To compare availability zone mappings across subscriptions with `zone-mapping`:

1. [Register the `Microsoft.Resources/AvailabilityZonePeering` feature](/azure/azure-resource-manager/management/preview-features) on the reference subscription, not on the peer subscriptions listed in the request.
2. On the reference subscription, assign the agent's user-assigned managed identity a [custom role](/azure/role-based-access-control/custom-roles) that grants `Microsoft.Resources/checkZonePeers/action`. Also grant `Microsoft.Resources/subscriptions/locations/read`, either in that custom role or through **Reader**. Both profiles read the reference zones to check that peer mappings are complete. **Reader** alone doesn't grant the comparison action.

To assign roles after deployment, make sure you have the required assignment permissions at each target scope and follow the Azure guidance:

- **Subscriptions and management groups**: Requires **Role Based Access Control Administrator**, **User Access Administrator**, or **Owner** on the target scope. See [Assign Azure roles using the Azure portal](/azure/role-based-access-control/role-assignments-portal) or [Assign Azure roles using Azure CLI](/azure/role-based-access-control/role-assignments-cli).
- **MCA billing scopes**: Requires **Owner** on the billing account, billing profile, or invoice section. See [Manage billing roles in the Azure portal](/azure/cost-management-billing/manage/understand-mca-roles#manage-billing-roles-in-the-azure-portal).
- **EA billing scopes**: Requires **Enrollment writer** (or **Department writer** for department scope) permissions. See [Assign Enterprise Agreement roles to service principals](/azure/cost-management-billing/manage/assign-roles-azure-service-principals).

## Set up Microsoft Teams (optional)

The FinOps template doesn't configure Teams. For scheduled delivery, set up Teams after deployment.

- [Set up Teams integration (preview)](/azure/sre-agent/set-up-teams-integration) and follow the [Microsoft Entra Agent ID setup guide](/azure/sre-agent/set-up-entra-agent-id).
- If you use the legacy connector, [set up the Teams connector](/azure/sre-agent/set-up-teams-connector).

## Remove the deployment script identity

After the deployment script succeeds, `cleanupPreference: 'OnSuccess'` removes the script container and storage account, but it doesn't remove the user-assigned identity (`<agentName>-apply-<suffix>`) or its two agent-scoped role assignments (**SRE Agent Administrator** and **Contributor**). To preserve least privilege after setup, an authorized administrator can remove the role assignments first and then delete the identity using the deployment outputs:

```bash
az role assignment delete --ids <applyRoleAssignmentIds>
az identity delete --ids <applyIdentityId>
```

Rerunning the deployment recreates the identity and role assignments automatically if you reapply a profile later.

## Related content

- [Configure scopes for FinOps hubs](../hubs/configure-scopes.md)
- [Configure and use AI agents](../hubs/configure-ai.md)
- [Schedule tasks with Azure SRE Agent](/azure/sre-agent/scheduled-tasks)
