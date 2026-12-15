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

- An Azure subscription and permission to deploy resources at subscription scope and create the required role assignments.
- A [supported Azure SRE Agent region](/azure/sre-agent/supported-regions).
- The release ZIP and its SHA-256 checksum. Until FinOps toolkit v16 is released, use the interim preview release at [Azure SRE Agent (v16 preview)](https://github.com/microsoft/finops-toolkit/releases/tag/v16-preview):
  - **Archive URI:** `https://github.com/microsoft/finops-toolkit/releases/download/v16-preview/sre-agent-v16-preview.zip`
  - **SHA-256 checksum:** `573daf13587fd2badbede0fb381dee9e576d110040dafdb14383c6f3d532c6b3`
- For **FinOps hubs**, an existing [FinOps hub](deploy.md) backed by Azure Data Explorer, with configured scopes and ingested cost data. Gather the cluster URI ending in `/Hub` and the cluster's resource group name.

> [!NOTE]
> This tutorial points to the interim [v16-preview release](https://github.com/microsoft/finops-toolkit/releases/tag/v16-preview) until FinOps toolkit v16 is published. After v16 ships, update the archive URI and checksum to the v16 release ZIP.

## Deploy from the Azure portal

1. Open the preview template in the Azure portal ([Deploy to Azure](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fmicrosoft%2Ffinops-toolkit%2Fdev%2Fdocs%2Fdeploy%2Fsre-agent-preview.json/createUIDefinitionUri/https%3A%2F%2Fraw.githubusercontent.com%2Fmicrosoft%2Ffinops-toolkit%2Fdev%2Fdocs%2Fdeploy%2Fsre-agent-preview.ui.json)).
2. On the **Basics** tab, enter the agent name and choose whether to create a new resource group or select an existing one.
3. In **Cost data source**, select one of the following options:

   - **Azure Cost Management**. The agent uses the Azure Resource Manager MCP connector to query cost data.
   - **FinOps hubs**. The agent queries an existing FinOps hub and keeps the Azure Resource Manager MCP connector for live Azure evidence.

4. For **FinOps hubs**, enter the Data Explorer Hub database URI and the resource group that contains the cluster.
5. Enter the target resource groups the agent can observe.
6. Enter the release ZIP URI (`https://github.com/microsoft/finops-toolkit/releases/download/v16-preview/sre-agent-v16-preview.zip`) and its SHA-256 checksum (`573daf13587fd2badbede0fb381dee9e576d110040dafdb14383c6f3d532c6b3`).
7. To opt out of anonymous deployment telemetry, clear **Enable deployment telemetry**.
8. Review and create the deployment.

The deployment validates the archive checksum, extracts the selected static profile, and applies that profile. It doesn't build or assemble agent configuration during deployment.

## Verify the deployment

1. Open [Azure SRE Agent](https://sre.azure.com/) and select the new agent.
2. Confirm the expected connectors, tools, skills, subagents, and schedules.
3. Confirm that scheduled automations are paused. The **Hubs** profile enables only `HubsHealthCheck` by default.
4. Complete Microsoft Teams OAuth authorization in **Builder** > **Connectors** > **Microsoft Teams**. An OAuth or `Error` status before authorization is expected and doesn't indicate a deployment failure.
5. Run a read-only query on demand:

   - For **Azure Cost Management**, compare costs for a recent complete period in an authorized scope.
   - For **FinOps hubs**, request a recent cost trend and confirm the evidence came from the Hub database.

## Grant roles before enabling Native schedules

By default, the deployment grants the agent's managed identity (`managedIdentityId`) **Reader** and **Log Analytics Reader** only on the resource groups you list in `targetResourceGroups`. All 17 **Azure Cost Management** (`Native`) scheduled automations are disabled by default so they don't fail without subscription or billing-scope access.

Before enabling a Native schedule, grant the agent's managed identity the least-privilege roles required on each target subscription or billing scope:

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

Re-running the deployment recreates the identity and role assignments automatically if you reapply a profile later.

## Related content

- [Configure scopes for FinOps hubs](configure-scopes.md)
- [Configure and use AI agents](configure-ai.md)
- [Schedule tasks with Azure SRE Agent](/azure/sre-agent/scheduled-tasks)
