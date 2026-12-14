---
title: Deploy Azure SRE Agent for FinOps
description: Deploy Azure SRE Agent with Azure Cost Management or an existing FinOps hub.
author: MSBrett
ms.author: brettwil
ms.date: 12/14/2026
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
- The versioned release ZIP and its SHA-256 checksum. The ZIP contains `extras-native.json`, `extras-hub.json`, and `apply-extras.sh`.
- For **FinOps hubs**, an existing [FinOps hub](deploy.md) backed by Azure Data Explorer, with configured scopes and ingested cost data. Gather the cluster URI ending in `/Hub` and the cluster's resource group name.

## Deploy from the Azure portal

1. Open the Azure portal and deploy the FinOps SRE Agent template from the FinOps toolkit release.
2. On the **Basics** tab, enter the agent name and resource group.
3. In **Cost data source**, select one of the following options:

   - **Azure Cost Management**. The agent uses the Azure Resource Manager MCP connector to query cost data.
   - **FinOps hubs**. The agent queries an existing FinOps hub and keeps the Azure Resource Manager MCP connector for live Azure evidence.

4. For **FinOps hubs**, enter the Data Explorer Hub database URI and the resource group that contains the cluster.
5. Enter the target resource groups the agent can observe.
6. Enter the versioned release ZIP URI and its SHA-256 checksum.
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
