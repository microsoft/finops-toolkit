---
title: Remove-FinOpsHub command
description: Remove a FinOps hub instance using the Remove-FinOpsHub command in the FinOpsToolkit module, with an option to keep the storage account hosting cost data.
author: flanakin
ms.author: micflan
ms.date: 11/24/2026
ms.topic: reference
ms.service: finops
ms.subservice: finops-toolkit
ms.reviewer: micflan
#customer intent: As a FinOps user, I want to understand how to use the Remove-FinOpsHub command in the FinOpsToolkit module.
---

# Remove-FinOpsHub command

The **Remove-FinOpsHub** command deletes a FinOps hub instance and optionally deletes the storage account hosting cost data.

The command returns a boolean value indicating whether all resources were successfully deleted.

<br>

## Syntax

```powershell
Remove-FinOpsHub `
    -Name <string> `
    [-ResourceGroupName <string>] `
    [-KeepStorageAccount] `
    [-Force] `
    [-WhatIf] `
    [<CommonParameters>]
```

```powershell
Remove-FinOpsHub `
    -InputObject <PSObject> `
    [-KeepStorageAccount] `
    [-Force] `
    [-WhatIf] `
    [<CommonParameters>]
```

<br>

## Parameters

| Name                  | Description                                                                                                      |
| --------------------- | ---------------------------------------------------------------------------------------------------------------- |
| `‑Name`               | Required if not specifying InputObject. Name of the FinOps hub instance.                                         |
| `‑ResourceGroupName`  | Optional when specifying Name. Resource group name for the FinOps hub.                                           |
| `‑InputObject`        | Required if not specifying Name. Expected object is the output of Get-FinOpsHub.                                 |
| `‑KeepStorageAccount` | Optional. Indicates that the storage account associated with the FinOps hub should be retained. Default = false. |
| `‑Force`              | Optional. Deletes specified resources without asking for a confirmation. Default = false.                        |
| `‑WhatIf`             | Optional. Shows what would happen if the command runs without actually running it.                               |

<br>

## Examples

The following example demonstrates how to use the Remove-FinOpsHub command to delete a FinOps hub instance.

### Remove a FinOps hub instance

```powershell
Remove-FinOpsHub `
    -Name MyHub `
    -ResourceGroupName MyRG `
    -KeepStorageAccount
```

Deletes a FinOps hub named MyHub and deletes all associated resource except the storage account.

<br>

## Give feedback

Let us know how we're doing with a quick review. We use these reviews to improve and expand FinOps tools and resources.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Give feedback](https://portal.azure.com/#view/HubsExtension/InProductFeedbackBlade/extensionName/FinOpsToolkit/cesQuestion/How%20easy%20or%20hard%20is%20it%20to%20use%20the%20FinOps%20toolkit%20PowerShell%20module%3F/cvaQuestion/How%20valuable%20are%20the%20FinOps%20toolkit%20PowerShell%20module%3F/surveyId/FTK/bladeName/PowerShell/featureName/Hubs.RemoveHub)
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
