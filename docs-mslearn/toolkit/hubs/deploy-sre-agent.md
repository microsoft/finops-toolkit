---
title: Deploy Azure SRE Agent for FinOps
description: Deploy Azure SRE Agent with Azure Cost Management or an existing FinOps hub.
author: MSBrett
ms.author: brettwil
ms.date: 12/15/2026
ms.topic: tutorial
ms.service: finops
ms.subservice: finops-toolkit
ms.reviewer: brettwil
# customer intent: As a FinOps practitioner, I want to deploy Azure SRE Agent with my preferred cost data source so that I can investigate and review Azure costs.
---

# Tutorial: Deploy Azure SRE Agent for FinOps

Deploy [Azure SRE Agent](/azure/sre-agent/overview) to review spend, investigate cost changes, and run scheduled FinOps reviews. Select **Azure Cost Management** or **FinOps hubs** as the cost data source during deployment.

## Prerequisites

- An Azure subscription and permission to deploy to the agent's resource group and create role assignments on the scopes you select.
- A [supported Azure SRE Agent region](/azure/sre-agent/supported-regions).
- For **FinOps hubs**, an existing [FinOps hub](deploy.md) backed by Azure Data Explorer in the same Azure public cloud subscription as the agent, with configured scopes and ingested cost data. The identity running the deployment needs permission to create principal assignments on the hub's `Hub` and `Ingestion` databases (`Microsoft.Kusto/clusters/databases/principalAssignments/write`). This deployment doesn't support hubs backed by Microsoft Fabric or hubs in sovereign clouds.

## Deploy from the Azure portal

1. Open the [Azure SRE Agent preview release](https://github.com/microsoft/finops-toolkit/releases/tag/v16-preview) and select **Deploy to Azure**.
2. On the **Basics** tab, select the subscription, resource group, and location, and enter the agent name. To deploy to a new resource group, select **Create new** under **Resource group**.
3. On the **Configuration** tab, select **Azure Cost Management** or **FinOps hubs** in **Cost data source**.
4. For **FinOps hubs**, select the existing **FinOps hub Data Explorer cluster**. The form derives the Hub database URI and the cluster's resource group. The agent and the hub must be in different resource groups.
5. To opt out of anonymous deployment telemetry, clear **Enable deployment telemetry**.
6. Select **Review + create**, and then select **Create**.

The template specifies the recipe archive and checksum. The deployment verifies the checksum before extracting the archive and applying the selected profile.

For **FinOps hubs**, the deployment grants the agent's system-assigned identity **Viewer** on the `Hub` and `Ingestion` databases. It doesn't grant access to other databases on the cluster.

On redeployment, existing scheduled tasks retain their active or paused state, and existing tool approval and denial rules are preserved. Deploy a new agent to switch cost source profiles. An incremental deployment doesn't remove the previous profile's connectors, schedules, or database grants.

If you redeploy a Hub agent from an older preview, remove the legacy `azure-mcp-server` connector if it was installed by that preview. The current profile uses its configured Kusto connection instead.

For command-line deployments, see the [Azure CLI deployment instructions](https://github.com/microsoft/finops-toolkit/blob/dev/src/templates/sre-agent/README.md#deploy-with-the-azure-cli).

## Verify the deployment

1. Open [Azure SRE Agent](https://sre.azure.com/) and select the new agent.
2. Confirm the expected connectors, tools, skills, subagents, and schedules.
3. Confirm that scheduled automations are paused. On a new deployment, **FinOps hubs** enables only `HubsHealthCheck` by default.
4. Complete Microsoft Teams OAuth authorization in **Builder** > **Connectors** > **Microsoft Teams**. An OAuth or `Error` status before authorization is expected and doesn't indicate a deployment failure.
5. Run a read-only query on demand:

   - For **Azure Cost Management**, compare costs for a recent complete period in an authorized scope.
   - For **FinOps hubs**, request a recent cost trend and confirm the evidence came from the Hub database.

## Grant roles before enabling Native schedules

The deployment doesn't grant subscription or billing-scope access. All 17 **Azure Cost Management** (`Native`) scheduled automations are disabled by default so they don't fail without that access.

Before enabling a Native schedule, grant the least-privilege roles required by its tools on each target subscription or billing scope. The Azure Resource Manager MCP connector uses the system-assigned identity (`agentPrincipalId`). For schedules that use custom Python tools, grant the roles needed by those tools to the user-assigned managed identity (`managedIdentityId`).

| Native schedules | Required read roles | Optional write roles |
| --- | --- | --- |
| `Monthly`, `Semiannual`, `AIWorkloadCostAnalysis`, `CostOptimization`, `AlertCoverageAudit`, `BudgetCoverageAudit`, `BenefitRecommendationReview` | **Cost Management Reader** on target subscriptions or billing scopes, plus **Reader** on target subscriptions | **Cost Management Contributor** on target scopes to create budgets or anomaly alerts |
| `CapacityDailyMonitor`, `CapacityWeeklySupplyReview`, `CapacityMonthlyPlanning`, `CapacityQuarterlyStrategy`, `ComputeUtilizationTrend`, `DbQuotaAudit`, `NonComputeQuotaAudit`, `SkuAvailabilityAudit`, `StoragePaasGrowthForecast` | **Reader** on target subscriptions, plus **Cost Management Reader** for schedules that review commitment utilization and recommendations | — |
| `AdvisorSuppressionReview` | **Reader** on target subscriptions | **Advisor Contributor** (or **Contributor**) on target scopes to suppress recommendations |

## Remove the deployment script identity

After the deployment script succeeds, `cleanupPreference: 'OnSuccess'` removes the script container and storage account, but it doesn't remove the user-assigned identity (`<agentName>-apply-<suffix>`) or its two agent-scoped role assignments (**SRE Agent Administrator** and **Contributor**). To preserve least privilege after setup, an authorized administrator can remove the role assignments first and then delete the identity using the deployment outputs:

```bash
az role assignment delete --ids <applyRoleAssignmentIds>
az identity delete --ids <applyIdentityId>
```

Rerunning the deployment recreates the identity and role assignments automatically if you reapply a profile later.

## Related content

- [Configure scopes for FinOps hubs](configure-scopes.md)
- [Configure and use AI agents](configure-ai.md)
- [Schedule tasks with Azure SRE Agent](/azure/sre-agent/scheduled-tasks)
