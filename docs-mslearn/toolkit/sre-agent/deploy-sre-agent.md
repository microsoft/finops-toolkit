---
title: Deploy Azure SRE Agent for FinOps
description: Deploy Azure SRE Agent with Microsoft Cost Management or an existing FinOps hub.
author: MSBrett
ms.author: brettwil
ms.date: 12/16/2026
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
- For **FinOps hubs**, an existing [FinOps hub](../hubs/deploy.md) backed by Azure Data Explorer in the same Azure public cloud subscription as the agent, with configured scopes and ingested cost data. The identity running the deployment needs permission to create principal assignments on the hub's `Hub` and `Ingestion` databases (`Microsoft.Kusto/clusters/databases/principalAssignments/write`). This deployment doesn't support hubs backed by Microsoft Fabric or hubs in sovereign clouds.

## Deploy from the Azure portal

[![Deploy to Azure](https://raw.githubusercontent.com/Azure/azure-quickstart-templates/master/1-CONTRIBUTION-GUIDE/images/deploytoazure.svg?sanitize=true)][deploy-to-azure]

[deploy-to-azure]: https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fmicrosoft%2Ffinops-toolkit%2Fmain%2Fdocs%2Fdeploy%2Fsre-agent-latest.json/createUIDefinitionUri/https%3A%2F%2Fraw.githubusercontent.com%2Fmicrosoft%2Ffinops-toolkit%2Fmain%2Fdocs%2Fdeploy%2Fsre-agent-latest.ui.json

1. Select [**Deploy to Azure**][deploy-to-azure].
2. On the **Basics** tab, select the subscription, resource group, and location, and enter the agent name. To deploy to a new resource group, select **Create new** under **Resource group**.
3. On the **Configuration** tab, select **Microsoft Cost Management** or **FinOps hubs** in **Cost data source**.
4. For **FinOps hubs**, select the existing **FinOps hub Data Explorer cluster**. The form derives the Hub database URI and the cluster's resource group. The agent and the hub must be in different resource groups.
5. To opt out of anonymous deployment telemetry, clear **Enable deployment telemetry**.
6. On the **Tags** tab, add any tags you want to apply to the resources the deployment creates. The deployment doesn't tag existing resources that you reuse.
7. Select **Review + create**, and then select **Create**.

The template specifies the recipe archive and checksum. The deployment verifies the checksum before extracting the archive and applying the selected profile.

For **FinOps hubs**, the deployment grants the agent's system-assigned identity **Viewer** on the `Hub` and `Ingestion` databases. It doesn't grant access to other databases on the cluster.

Deploy a new agent to switch cost source profiles or use a different FinOps hub cluster. Redeployment fails if you try to change either setting on an existing agent.

The recipe owns the agent configuration. Operators control what the agent can connect to and what it's allowed to do through permissions and connector security settings.

The recipe configures scheduled tasks so they can run. Operators decide which schedules run by enabling or pausing them. The active or paused state of existing schedules is an operator setting, not a recipe default to reapply on redeployment.

Redeployment reapplies the selected profile's schedule definitions, prompts, subagents, and tool settings. If you disable a tool that the profile enables, redeployment enables it again. For **Microsoft Cost Management**, redeployment also reapplies the agent's custom instructions. Redeployment preserves existing Microsoft Teams connector settings, including approval requirements and destination restrictions. The recipe supplies defaults only when it creates those connector resources.

If you redeploy a Hub agent from an older preview, remove the legacy `azure-mcp-server` connector if it was installed by that preview. The current profile uses its configured Kusto connection instead.

For command-line deployments, see the [Azure CLI deployment instructions](https://github.com/microsoft/finops-toolkit/blob/dev/src/templates/sre-agent/README.md#deploy-with-the-azure-cli).

## Grant permissions after deployment

The deployment doesn't grant subscription or billing-scope access. New schedules start paused in both profiles. `HubsHealthCheck` uses the FinOps hub database `Viewer` access granted during Hub deployment.

After deployment finishes, grant only the roles needed for the tools and schedules you plan to use on each target subscription, management group, or billing scope:

- **Azure Resource Manager MCP connector**: Uses the agent's system-assigned managed identity (`agentPrincipalId` deployment output).
- **Custom Python tools** (`benefit-recommendations`, `capacity-reservation-groups`, `db-service-quotas`, `non-compute-quotas`, `resource-graph-query`, `sku-availability`, `vm-quota-usage`, `zone-mapping`, and write tools): Run using the agent's user-assigned managed identity (`<agentName>-id-<suffix>`, resource ID output in `managedIdentityId`). When assigning roles in the Azure portal, select this managed identity; for CLI or billing-scope assignments, use its object (principal) ID. See [Agent identity in Azure SRE Agent](/azure/sre-agent/agent-identity).

| Schedules | Required read roles | Optional write roles |
| --- | --- | --- |
| `Monthly`, `Semiannual`, `AIWorkloadCostAnalysis`, `CostOptimization`, `AlertCoverageAudit`, `BudgetCoverageAudit`, `BenefitRecommendationReview` | **Reader** on target subscriptions. In **Microsoft Cost Management** (`Native`), or when using `benefit-recommendations` in either profile, also grant **Cost Management Reader** on target subscriptions or management groups (for agreement-level billing-scope queries, grant **Billing account reader**, **Billing profile reader**, or **Invoice section reader** for Microsoft Customer Agreement (MCA), or **EnrollmentReader**/**DepartmentReader** for Enterprise Agreement (EA)). | **Cost Management Contributor** on target subscriptions or resource groups to create budgets or anomaly alerts |
| `CapacityDailyMonitor`, `CapacityWeeklySupplyReview`, `CapacityMonthlyPlanning`, `CapacityQuarterlyStrategy`, `ComputeUtilizationTrend`, `DbQuotaAudit`, `NonComputeQuotaAudit`, `SkuAvailabilityAudit`, `StoragePaasGrowthForecast` | **Reader** on target subscriptions, plus **Cost Management Reader** (or the MCA/EA billing reader role for billing-scope queries) for schedules that review commitment utilization and recommendations (`CapacityDailyMonitor`, `CapacityWeeklySupplyReview`, `CapacityMonthlyPlanning`, `CapacityQuarterlyStrategy`) | — |
| `MonitoringScopeValidation` (`Hub` only) | **Reader** on target subscriptions (in addition to the `Viewer` access on `Hub` and `Ingestion` granted during deployment) | — |
| `AdvisorSuppressionReview` | **Reader** on target subscriptions | **Advisor Contributor** (or **Contributor**) on target scopes to suppress recommendations |

To compare availability zone mappings across subscriptions with `zone-mapping`:

1. [Register the `Microsoft.Resources/AvailabilityZonePeering` feature](/azure/azure-resource-manager/management/preview-features) on the reference subscription, not on the peer subscriptions listed in the request.
2. On the reference subscription, assign the agent's user-assigned managed identity a [custom role](/azure/role-based-access-control/custom-roles) that grants `Microsoft.Resources/checkZonePeers/action`. **Reader** alone doesn't grant this action.

To assign roles after deployment, make sure you have the required assignment permissions at each target scope and follow the Azure guidance:

- **Subscriptions and management groups**: Requires **Role Based Access Control Administrator**, **User Access Administrator**, or **Owner** on the target scope. See [Assign Azure roles using the Azure portal](/azure/role-based-access-control/role-assignments-portal) or [Assign Azure roles using Azure CLI](/azure/role-based-access-control/role-assignments-cli).
- **MCA billing scopes**: Requires **Owner** on the billing account, billing profile, or invoice section. See [Manage billing roles in the Azure portal](/azure/cost-management-billing/manage/understand-mca-roles#manage-billing-roles-in-the-azure-portal).
- **EA billing scopes**: Requires **Enrollment writer** (or **Department writer** for department scope) permissions. See [Assign Enterprise Agreement roles to service principals](/azure/cost-management-billing/manage/assign-roles-azure-service-principals).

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
- [Authorize Microsoft Teams for scheduled delivery (optional)](https://github.com/microsoft/finops-toolkit/blob/dev/src/templates/sre-agent/README.md#authorize-microsoft-teams)
