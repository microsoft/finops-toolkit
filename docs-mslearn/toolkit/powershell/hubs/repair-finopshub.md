---
title: Repair-FinOpsHub command
description: Repair known issues in a FinOps hub that an upgrade can't fix using the Repair-FinOpsHub command in the FinOpsToolkit module.
author: flanakin
ms.author: micflan
ms.date: 12/30/2026
ms.topic: reference
ms.service: finops
ms.subservice: finops-toolkit
ms.reviewer: micflan
#customer intent: As a FinOps user, I want to understand how to use the Repair-FinOpsHub command in the FinOpsToolkit module.
---

# Repair-FinOpsHub command

The **Repair-FinOpsHub** command checks a FinOps hub for known issues that an upgrade can't fix, and then repairs them. Each repair only changes the hub when it finds its issue, so you can safely run the command more than once.

The command repairs the following issue:

- **ExtraPriceColumn**: FinOps toolkit 16.0 development builds added the x_SkuOrderName column to the Prices_final_v1_0 and Prices_final_v1_2 tables in the Ingestion database. An upgrade doesn't remove columns, so the extra column makes it fail when it sets the update policy of these tables. Hubs that only ran released versions don't have this issue.

The command only removes the column when it's the last column of the table and all other columns match the released schema. If a table has any other difference, the command stops without changing either table. Removing the column permanently deletes the values stored in it.

If the command reports that the price transform still returns the column, upgrade the hub to replace the transform functions, then run the command again. After the command removes the column, upgrade the hub again to finish the deployment.

You need admin permissions on the Ingestion database and network access to the cluster or eventhouse.

<br>

## Syntax

```powershell
Repair-FinOpsHub `
    [-Name] <string> `
    [-ResourceGroupName <string>] `
    [-WhatIf] `
    [<CommonParameters>]
```

```powershell
Repair-FinOpsHub `
    -ClusterUri <string> `
    [-WhatIf] `
    [<CommonParameters>]
```

<br>

## Parameters

| Name                 | Description                                                                                                                                                                             |
| -------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `‑Name`              | Required. Name of the FinOps hub. Use this for hubs with an Azure Data Explorer cluster in the selected subscription.                                                                   |
| `‑ResourceGroupName` | Optional. Name of the resource group the FinOps hub was deployed to.                                                                                                                    |
| `‑ClusterUri`        | Required. Query URI of the Azure Data Explorer cluster or Microsoft Fabric eventhouse. Use this for hubs with Microsoft Fabric. For example, https://xxx.z0.kusto.fabric.microsoft.com. |
| `‑WhatIf`            | Optional. Shows what would happen if the command runs without actually running it.                                                                                                      |

<br>

## Return value

### FinOpsHubRepair object

| Property | Type   | Description                                                                              |
| -------- | ------ | ---------------------------------------------------------------------------------------- |
| `Issue`  | String | Name of the known issue.                                                                 |
| `Target` | String | Name of the table that was checked.                                                      |
| `Status` | String | `NotFound` if there's nothing to repair, `Skipped` if not repaired, or `Repaired`.      |

<br>

## Examples

### Preview the changes

```powershell
Repair-FinOpsHub -Name 'MyHub' -WhatIf
```

Checks the hub and shows what the command would repair, without changing anything.

### Repair a hub

```powershell
Repair-FinOpsHub -Name 'MyHub' -ResourceGroupName 'MyRG'
```

Repairs the hub after you confirm each change.

### Repair a hub with Microsoft Fabric

```powershell
Repair-FinOpsHub -ClusterUri 'https://xxx.z0.kusto.fabric.microsoft.com'
```

Repairs the databases in a Microsoft Fabric eventhouse.

<br>

## Give feedback

Let us know how we're doing with a quick review. We use these reviews to improve and expand FinOps tools and resources.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Give feedback](https://portal.azure.com/#view/HubsExtension/InProductFeedbackBlade/extensionName/FinOpsToolkit/cesQuestion/How%20easy%20or%20hard%20is%20it%20to%20use%20the%20FinOps%20toolkit%20PowerShell%20module%3F/cvaQuestion/How%20valuable%20are%20the%20FinOps%20toolkit%20PowerShell%20module%3F/surveyId/FTK/bladeName/PowerShell/featureName/Hubs.RepairHub)
<!-- prettier-ignore-end -->

If you're looking for something specific, vote for an existing idea or create a new one. Share ideas with others to get more votes. We focus on ideas with the most votes.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Vote on or suggest ideas](https://github.com/microsoft/finops-toolkit/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22Tool%3A%20PowerShell%22%20sort%3A"reactions-%2B1-desc")
<!-- prettier-ignore-end -->

<br>

## Related content

Related solutions:

- [FinOps toolkit Power BI reports](../../power-bi/reports.md)
- [FinOps hubs](../../hubs/finops-hubs-overview.md)

<br>
