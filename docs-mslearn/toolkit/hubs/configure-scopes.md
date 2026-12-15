---
title: Configure scopes for FinOps hubs
description: Connect FinOps hubs to billing accounts and subscriptions by configuring Cost Management exports manually or give FinOps hubs access to manage exports for you.
author: flanakin
ms.author: micflan
ms.date: 12/09/2026
ms.topic: how-to
ms.service: finops
ms.subservice: finops-toolkit
ms.reviewer: micflan
# customer intent: As a FinOps toolkit user, I want to learn about how to connect FinOps hubs to billing accounts and subscriptions so that I can do it.
---

# Configure scopes

Connect FinOps hubs to your billing accounts and subscriptions by configuring Cost Management exports manually or granting FinOps hubs access to manage exports for you.

FinOps hubs use Cost Management exports to import cost data for the billing accounts and subscriptions you want to monitor. **You can configure multiple billing accounts, subscriptions, and even data from other cloud providers** within a single FinOps hub instance. You can either configure Cost Management exports manually or grant FinOps hubs access to manage exports for you.

<br>

## Multi-scope and multi-cloud capabilities

FinOps hubs are designed to handle multiple scopes and even data from multiple cloud providers:

- **Multiple Azure scopes**: You can configure a single FinOps hub to monitor multiple EA billing accounts, MCA billing profiles, subscriptions, and resource groups simultaneously.
- **Cross-cloud support**: FinOps hubs support the [FinOps Open Cost and Usage Specification (FOCUS)](https://focus.finops.org), which enables ingestion of cost data from other cloud providers like AWS, Google Cloud, and others.
- **Extensible platform**: The open architecture allows you to extend FinOps hubs to ingest custom data sources beyond standard cloud billing data.

> [!TIP]
> When configuring multiple scopes, ensure each scope has a unique directory path in your exports to avoid data conflicts. See the [Settings.json scope examples](#settingsjson-scope-examples) section for detailed configuration guidance. A unique path doesn't separate two exports of the same dataset and scope. For details, see [Use one export per dataset and scope](#use-one-export-per-dataset-and-scope).

> [!WARNING]
> Avoid configuring overlapping export scopes as this leads to duplicate cost data. For example, if you configure both a billing account-level export and a subscription-level export for the same subscription, costs for that subscription will be duplicated in your hub. Always ensure your export scopes are mutually exclusive.

<br>

## Prerequisites

Before you begin, you must have:

- [Deployed a FinOps hub instance](finops-hubs-overview.md#create-a-new-hub).

This walkthrough will trigger the following indirect costs:

- Cost Management exports do not have a direct cost, but push data to storage, which does incur cost for the number of GB stored.
- When exports complete, Data Factory pipelines start to process the data, which incurs cost for the time the pipelines are running.

<br>

## Find your billing account and scope IDs

Before configuring exports, you need to identify the billing account and scope IDs you want to monitor. The specific ID format depends on your billing account type.

### Enterprise Agreement (EA) accounts

For EA accounts, you need your enrollment number (billing account ID):

1. Sign in to the [Azure portal](https://portal.azure.com).
2. Search for and select **Cost Management + Billing**.
3. Select **Billing scopes** from the left menu.
4. Select your billing account.
5. On the **Properties** page, copy the **Billing account ID** (enrollment number).
   - Use this format for billing account scope: `/providers/Microsoft.Billing/billingAccounts/{enrollment-number}`
   - For departments, append the department ID: `/providers/Microsoft.Billing/billingAccounts/{enrollment-number}/departments/{department-id}`

### Microsoft Customer Agreement (MCA) accounts

For MCA accounts, you should set up exports using the billing profile, not the billing account. You need your billing profile ID:

1. Sign in to the [Azure portal](https://portal.azure.com).
2. Search for and select **Cost Management + Billing**.
3. Select **Billing scopes** from the left menu.
4. Select your billing account, then select the billing profile you want to monitor.
5. On the billing profile **Properties** page, copy the **Billing profile ID**.
   - Use this format: `/providers/Microsoft.Billing/billingAccounts/{billing-account-id}/billingProfiles/{billing-profile-id}`

> [!IMPORTANT]
> For MCA contracts, always use the billing profile scope for exports, not the billing account scope. Certain datasets (price sheets, reservation recommendations, and reservation details) are only available at the billing profile level.

### Subscriptions and resource groups

For subscriptions and resource groups:

1. Sign in to the [Azure portal](https://portal.azure.com).
2. Search for and select **Subscriptions**.
3. Select the subscription you want to monitor.
4. On the **Overview** page, copy the **Subscription ID**.
   - For subscription scope: `/subscriptions/{subscription-id}`
   - For resource group scope: `/subscriptions/{subscription-id}/resourceGroups/{resource-group-name}`

For more information about finding your billing account and scope information, see [View all your billing accounts in Azure portal](/azure/cost-management-billing/manage/view-all-accounts).

<br>

## About Cost Management exports

Cost Management provides the following 5 types of exports:

- Cost and usage details (FOCUS)
  - Exports all costs using the FOCUS version of the cost and usage details file as they're defined in the FinOps Open Cost and Usage Specification (FOCUS) project.
  - Maps to the Costs folder in the ingestion container.
- Price sheet
  - Exports prices for your Azure services.
  - Maps to the Prices folder in the ingestion container.
- Reservation details
  - Exports reservation details for Azure services, including used and unused reservation hours.
  - Maps to the CommitmentDiscountUsage folder in the ingestion container.
- Reservation recommendations
  - Exports all of the reservation recommendation details for savings. The savings are calculated in addition to your negotiated, or discounted, if applicable, prices.
  - Maps to the Recommendations folder in the ingestion container.
- Reservation transactions
  - Exports reservation transaction for the Azure reservations bought.
  - Maps to the Transactions folder in the ingestion container.

FinOps hubs support the following dataset types, versions, and API versions:

- FocusCost: 1.2-preview, 1.0r2, 1.0, 1.0-preview(v1)
- PriceSheet: 2023-05-01 (EA and MCA), 2024-08-01 (MCA only), 2026-10-01 (EA and MCA)
- ReservationDetails: 2023-03-01
- ReservationRecommendations: 2023-05-01
- ReservationTransactions: 2023-05-01
- API versions: 2023-07-01-preview

For the most seamless experience, we recommend [allowing FinOps hubs to manage exports](#configure-managed-exports) for you. This option requires the least effort to maintain over time. Please note that Cost Management does not support managed exports for Microsoft Customer Agreement billing accounts or billing profiles.

### Use one export per dataset and scope

A FinOps hub keeps data from one export per dataset and scope. The ingestion folder doesn't include the export name or export path, so two exports of the same dataset and scope write to the same folder. Each ingestion replaces any other data in that folder.

> [!WARNING]
> Two exports of the same dataset and scope that cover the same month replace each other's data, even when they use different storage paths or FOCUS versions. Both exports succeed and no error is reported, but only the data from the export processed last stays in your hub. Reservation recommendations are the exception because their ingestion folder also includes the export name.

The daily month-to-date and monthly last-month exports recommended in [Configure exports manually](#configure-exports-manually) work together because they cover different months. When the monthly export runs, it replaces the data for last month, as intended.

To change the FOCUS version of an export, stop the old export and then re-export the history with the new one. Don't run both side by side.

<br>

## Configure exports manually

If you can't grant permissions for your scope, you can create Cost Management exports manually to accomplish the same goal.

<!-- prettier-ignore-start -->

1. Determine the scope for your data export.

   - For information about finding your billing account and scope IDs, see [Find your billing account and scope IDs](#find-your-billing-account-and-scope-ids).
   - We recommend exporting from either an **EA billing account** or **MCA billing profile** scope to access additional datasets, including price sheets and reservation recommendations.
   - Price sheet exports are required to populate missing prices and costs.
   - Reservation recommendation exports are used on the Rate optimization Reservation recommendations page.

   > [!IMPORTANT]
   > **Microsoft Customer Agreement (MCA) scope requirements**
   >
   > For MCA contracts, certain datasets are **only available at the billing profile level**, not at the billing account level:
   >
   > - Price sheet data
   > - Reservation recommendations
   > - Reservation details
   >
   > You must use the billing profile scope (`/providers/Microsoft.Billing/billingAccounts/###/billingProfiles/###`) for these exports. This is a Cost Management limitation.

   - We recommend creating daily exports for each export type supported at your chosen billing scope:
     - Enterprise Agreement billing account: FocusCosts, Pricesheet, ReservationTransactions, ReservationDetails, ReservationRecommendations
     - Microsoft Customer Agreement billing profile: FocusCosts, Pricesheet, ReservationTransactions, ReservationDetails, ReservationRecommendations
     - Subscription: FocusCosts

2. [Create a new FOCUS cost export](/azure/cost-management-billing/costs/tutorial-export-acm-data) using the following settings:
   - **Type of data** = `Cost and usage details (FOCUS)`¹
   - **Dataset version** = `1.0`, `1.0r2`, or `1.2-preview`²
   - **Frequency** = `Daily export of month-to-date costs`³
   - **Storage account** = (Use subscription/resource deployed with your hub)
   - **Container** = `msexports`
   - **Format** = `Parquet` (when available)
   - **Compression Type** = `Snappy` (when available)
   - **Directory** = (Specify a unique path for this scope⁵)
     - _**EA billing account:** `billingAccounts/{enrollment-number}`_
     - _**MCA billing profile:** `billingProfiles/{billing-profile-id}`_
     - _**Subscription:** `subscriptions/{subscription-id}`_
     - _**Resource group:** `subscriptions/{subscription-id}/resourceGroups/{rg-name}`_
   - **File partitioning** = On
   - **Overwrite data** = Off⁴
3. Create another export with the same settings except set **Frequency** to `Monthly export of last month's costs`.
4. Create exports for any other data you would like to include in your reports.
   - Supported datasets and versions:
     - Price sheet `2026-10-01` (`2023-05-01` and, for MCA, `2024-08-01` are also supported)
       - Required to populate missing prices/costs and calculate savings when using Azure Data Explorer.
     - Reservation details `2023-03-01`
     - Reservation recommendations `2023-05-01`
       - Virtual machine reservation recommendations are required on the Reservation recommendations page of the Rate optimization report. If you do not create an export, the page will be empty.
     - Reservation transactions `2023-05-01`
   - Supported formats: Parquet (preferred) or CSV
   - Supported compression: Snappy (preferred), GZip, or uncompressed
5. To initialize the dataset, run your exports.
   - Exports can take up to a day to show up after first created.
   - Use the **Run now** command at the top of the Cost Management Exports page.
   - Your data should be available within 15 minutes or so, depending on how large your account is.
   - If you want to backfill data, open the export details and select the **Export selected dates** command to export one month at a time or use the [Start-FinOpsCostExport PowerShell command](../powershell/cost/Start-FinOpsCostExport.md) to export a larger date range with either the `-Backfill` parameter or specific start and end dates.
6. **Repeat steps 1-5 for each additional scope you want to monitor** (multiple billing accounts, subscriptions, etc.).

<!-- prettier-ignore-end -->

<!-- prettier-ignore-start -->
> [!IMPORTANT]
> **Configuring multiple scopes**: When setting up multiple scopes, ensure each has a unique directory path to prevent data conflicts. You can monitor multiple EA billing accounts, MCA billing profiles, subscriptions, and resource groups within a single FinOps hub instance.
<!-- prettier-ignore-end -->

_¹ FinOps hubs 0.2 and later requires FOCUS cost data. As of July 2024, the option to export FOCUS cost data is only accessible from the central Cost Management experience in the Azure portal. If you don't see this option, search for or navigate to [Cost Management Exports](https://portal.azure.com/#blade/Microsoft_Azure_CostManagement/Menu/open/exports)._

_² The only difference in FOCUS 1.0r2 compared to 1.0 is the inclusion of seconds in date columns. If seconds are not required for the system you are ingested data into, there is no need to change existing 1.0 exports to leverage 1.0r2._

_³ Configuring a daily export starts in the current month._

_⁴ While most settings are required, overwriting is optional. We recommend **not** overwriting files so you can monitor your ingestion pipeline using the [Data ingestion](../power-bi/data-ingestion.md) report. If you don't plan to use that report, enable overwriting._

_⁵ Export paths can be any value but must be unique per scope. We recommended using a path that identifies the source scope, for example, subscription or billing account. If two scopes share the same path, there could be ingestion errors._

<br>

## Configure managed exports

Managed exports allow FinOps hubs to set up and maintain Cost Management exports for you. To enable managed exports, you must grant Azure Data Factory access to read data across each scope you want to monitor.

:::image type="content" source="./media/configure-scopes/hubs-scopes.png" border="false" alt-text="Diagram showing the supported scopes for hubs." lightbox="./media/configure-scopes/hubs-scopes.png" :::

> [!NOTE]
> Managed exports are only available in FinOps hubs 0.4 and later.

Managed exports use a managed identity (MI) to configure the exports automatically. To set it up, use the following steps:

1. **Grant access to Azure Data Factory.**

   - From the FinOps hub resource group, navigate to **Deployments** > **hub** > **Outputs**, and make note of the values for **managedIdentityId** and **managedIdentityTenantId**. You'll use them in the next step.
   - Use the following guides to assign access to each scope you want to monitor:
     - EA enrollments – [Assign enrollment reader role permission](/azure/cost-management-billing/manage/assign-roles-azure-service-principals#assign-enrollment-account-role-permission-to-the-spn).
     - EA departments – [Assign department reader role permission](/azure/cost-management-billing/manage/assign-roles-azure-service-principals#assign-enrollment-account-role-permission-to-the-spn).
     - Subscriptions and resource groups – Assign the **Cost Management Contributor** role to the hub managed identity on each scope. [Learn more](/azure/role-based-access-control/role-assignments-portal).

   <!--
   ### Enterprise agreement billing accounts and departments

   1. [Find your enrollment (and department) Id](/azure/cost-management-billing/manage/view-all-accounts#switch-billing-scope-in-the-azure-portal).
   2. Load the FinOps Toolkit PowerShell module.
   3. Grant reader permissions to the data factory

      ```powershell
      # Grants enrollment reader permissions to the specified service principal or managed identity
      Add-FinOpsServicePrincipal `
         -ObjectId aaaaaaaa-0000-1111-2222-bbbbbbbbbbbb ` # Object Id of data factory managed identity
         -TenantId aaaabbbb-0000-cccc-1111-dddd2222eeee ` # Azure Active Directory tenant Id
         -BillingAccountId 12345                          # Enrollment ID

      # Grants department reader permissions to the specified service principal or managed identity
      Add-FinOpsServicePrincipal `
         -ObjectId aaaaaaaa-0000-1111-2222-bbbbbbbbbbbb ` # Object Id of data factory managed identity
         -TenantId aaaabbbb-0000-cccc-1111-dddd2222eeee ` # Azure Active Directory tenant Id
         -BillingAccountId 12345 `                        # Enrollment Id
         -DepartmentId 67890                              # Department Id
   ```
   -->

2. **Add the desired scopes.**

   1. From the FinOps hub resource group, open the storage account and navigate to **Storage browser** > **Blob containers** > **config**.
   2. Select the **settings.json** file, then select **⋯** > **View/edit** to open the file.
   3. Update the **scopes** property to include the scopes you want to monitor. For more information, see [Settings.json scope examples](#settingsjson-scope-examples).
   4. Select the **Save** command to save your changes. FinOps hubs should process the change within a few minutes and data should be available within 30 minutes or so, depending on the size of your account.

   > [!IMPORTANT]
   > Do not add duplicate or overlapping scopes as this will lead to duplication of data.

3. **Backfill historical data.**

   As soon as you configure a new scope, FinOps hubs will start to monitor current and future costs. To backfill historical data, you have several options:

   #### Option 1: Using the backfill pipelines

   Use the backfill pipelines to run the managed exports for past months. For more information about running Azure Data Factory pipelines, see [Azure Data Factory pipelines](/azure/data-factory/concepts-pipelines-activities).

   - **config_StartBackfillProcess** runs **config_RunBackfillJob** once per month, from last month back to the number of months in your ingestion retention setting (`ingestionRetentionInMonths`). It doesn't need any parameters. The current month is covered by the daily managed export.
   - **config_RunBackfillJob** backfills one calendar month. It requires the `StartDate` and `EndDate` parameters, and both dates must be in the same month, for example `2026-09-01` and `2026-09-30`. Cost Management runs an export for one calendar month at a time and rejects a date range that spans months.

   > [!IMPORTANT]
   > This option relies on managed exports and is **not supported for Microsoft Customer Agreement (MCA) billing accounts or billing profiles**. The pipeline calls the Cost Management `exports/run` API using the Data Factory managed identity, which Cost Management rejects on MCA scopes regardless of role assignments — typically with an `RBACAccessDenied` error. For MCA, use [Option 2](#option-2-using-cost-management-exports) or [Option 3](#option-3-using-start-finopscostexport-powershell-command) instead.

   To run the pipeline from the Azure portal:

   1. From the FinOps hub resource group, open the Data Factory instance, select **Launch Studio**, and navigate to **Author** > **Pipelines** > **config_StartBackfillProcess**.
   2. Select **Debug** in the command bar to run the pipeline. The total run time varies depending on the retention period and number of scopes you're monitoring.

   To backfill the months covered by your ingestion retention setting from PowerShell:

   ```powershell
   Get-AzDataFactoryV2 `
     -ResourceGroupName "{hub-resource-group}" `
     -ErrorAction SilentlyContinue `
   | ForEach-Object {
       Invoke-AzDataFactoryV2Pipeline `
         -ResourceGroupName $_.ResourceGroupName `
         -DataFactoryName $_.DataFactoryName `
         -PipelineName 'config_StartBackfillProcess'
   }
   ```

   To backfill one month from PowerShell:

   ```powershell
   Get-AzDataFactoryV2 `
     -ResourceGroupName "{hub-resource-group}" `
     -ErrorAction SilentlyContinue `
   | ForEach-Object {
       Invoke-AzDataFactoryV2Pipeline `
         -ResourceGroupName $_.ResourceGroupName `
         -DataFactoryName $_.DataFactoryName `
         -PipelineName 'config_RunBackfillJob' `
         -Parameter @{ StartDate = '2026-09-01'; EndDate = '2026-09-30' }
   }
   ```

   #### Option 2: Using Cost Management exports

   You can backfill multiple months of data directly using the Cost Management UI. Learn more about exports in the [Cost Management exports documentation](/azure/cost-management-billing/costs/tutorial-export-acm-data).

   1. Open the Azure portal and navigate to **Cost Management** > **Exports**.
   2. Select the managed export created by your FinOps hub.
   3. Select **Export selected dates** from the top menu.
   4. Select the date range you want to backfill (you can specify multiple months at once).
   5. Select **Run** to start the export.

   #### Option 3: Using Start-FinOpsCostExport PowerShell command

   The most efficient approach for backfilling large date ranges is to use the [Start-FinOpsCostExport PowerShell command](../powershell/cost/Start-FinOpsCostExport.md). For information about working with Cost Management via PowerShell, see [Cost Management cmdlets](/powershell/module/az.costmanagement/).

   ```powershell
   # Backfill the previous 12 months for a specific export
   Start-FinOpsCostExport -Name 'ftk-monthly-costdetails' `
     -Scope '/providers/Microsoft.Billing/billingAccounts/1234567/departments/56789' `
     -Backfill 12

   # Or specify a specific date range
   Start-FinOpsCostExport -Name 'ftk-monthly-costdetails' `
     -Scope '/providers/Microsoft.Billing/billingAccounts/1234567/departments/56789' `
     -StartDate '2023-01-01' -EndDate '2023-12-31'
   ```

   This command handles exporting data for multiple months at once and handles any API throttling issues that might occur.

### Settings.json scope examples

- EA billing account

  ```json
  "scopes": [
    {
      "scope": "/providers/Microsoft.Billing/billingAccounts/1234567"
    }
  ]
  ```

- EA department

  ```json
  "scopes": [
    {
      "scope": "/providers/Microsoft.Billing/billingAccounts/1234567/departments/56789"
    }
  ]
  ```

- Subscription

  ```json
  "scopes": [
    {
      "scope": "/subscriptions/aaaa0a0a-bb1b-cc2c-dd3d-eeeeee4e4e4e"
    }
  ]
  ```

- Multiple subscriptions

  ```json
  "scopes": [
    {
      "scope": "/subscriptions/aaaa0a0a-bb1b-cc2c-dd3d-eeeeee4e4e4e"
    },
    {
      "scope": "/subscriptions/bbbb1b1b-cc2c-dd3d-ee4e-ffffff5f5f5f"
    }
  ]
  ```

- Multiple EA billing accounts

  ```json
  "scopes": [
    {
      "scope": "/providers/Microsoft.Billing/billingAccounts/1234567"
    },
    {
      "scope": "/providers/Microsoft.Billing/billingAccounts/7654321"
    }
  ]
  ```

- Mixed scopes (EA billing account and subscriptions)

  ```json
  "scopes": [
    {
      "scope": "/providers/Microsoft.Billing/billingAccounts/1234567"
    },
    {
      "scope": "/subscriptions/aaaa0a0a-bb1b-cc2c-dd3d-eeeeee4e4e4e"
    },
    {
      "scope": "/subscriptions/bbbb1b1b-cc2c-dd3d-ee4e-ffffff5f5f5f"
    }
  ]
  ```

- Resource group

  ```json
  "scopes": [
    {
      "scope": "/subscriptions/aaaa0a0a-bb1b-cc2c-dd3d-eeeeee4e4e4e/resourceGroups/ftk-finops-hub"
    }
  ]
  ```

<br>

## Configure exports via PowerShell

If it's the first time you're using the FinOps toolkit PowerShell module, refer to the [PowerShell](../powershell/powershell-commands.md) deployment guide to install the module.

1. Install the FinOps toolkit PowerShell module.

   ```powershell
   Import-Module -Name FinOpsToolkit
   ```

2. Create the export and run it now to backfill up to 12 months of data.

   ```powershell
   New-FinOpsCostExport -Name 'ftk-FinOpsHub-costs' `
     -Scope "{scope-id}" `
     -StorageAccountId "{storage-resource-id}" `
     -StorageContainer "msexports" `
     -SystemAssignedIdentity `
     -Location "{storage-location}" `
     -Backfill 12 `
     -Execute
   ```

   The `-SystemAssignedIdentity` option creates the export with a managed identity and assigns it access to the container. To learn more, see [Use a managed identity for exports](#use-a-managed-identity-for-exports).

<br>

## Use a managed identity for exports

Every Cost Management export needs permission to write to the storage account. An export gets that permission in one of two ways:

- **With a system-assigned managed identity**: The export has its own identity with the **Storage Blob Data Contributor** role on the destination container. Runs don't depend on the permissions of a person. A managed identity is also required for storage accounts behind a firewall.
- **Without a managed identity**: The export uses the storage permissions of the person who created or last updated it. Cost Management checks those permissions on every run, not only when the export is saved.

Exports without a managed identity work until the person's access changes. When the person leaves the organization, loses the role, or has the role only through an eligible Privileged Identity Management (PIM) assignment that isn't active, scheduled runs fail with [AccessToStorageAccountDenied](../help/errors.md#accesstostorageaccountdenied). The export itself doesn't change, so the failure can look random. Runs succeed whenever the person happens to have the role activated and fail the rest of the time.

We recommend a system-assigned managed identity for every export that feeds a FinOps hub.

When you create an export in the Azure portal and you have permission to assign roles on the storage account, Cost Management adds the managed identity and the role assignment for you. When you create or update an export through the API or a script, the request must include the identity:

```json
{
  "location": "{location}",
  "identity": { "type": "SystemAssigned" },
  "properties": { ... }
}
```

Assigning the role requires **Owner**, **User Access Administrator**, or **Role Based Access Control Administrator** on the storage account, or a custom role with `Microsoft.Authorization/roleAssignments/write`. You need this permission only while you create or update the export, not for scheduled runs.

### Create new exports with a managed identity

Use the `-SystemAssignedIdentity` option of [New-FinOpsCostExport](../powershell/cost/new-finopscostexport.md). The command creates the export with a managed identity and assigns the Storage Blob Data Contributor role to the identity on the destination container.

### Switch existing exports to a managed identity

You don't need to delete and re-create an export to add a managed identity. Cost Management accepts the identity as an in-place update, so the schedule, run history, and the export's other settings stay as they are.

1. Find the exports that don't use a managed identity:

   ```powershell
   Get-FinOpsCostExport -Scope "{scope-id}" `
     | Where-Object { -not $_.PrincipalId } `
     | Select-Object Name, Dataset, StorageContainer
   ```

2. Preview the change, and then apply it:

   ```powershell
   Enable-FinOpsCostExportIdentity -Name '*' -Scope "{scope-id}" -WhatIf
   Enable-FinOpsCostExportIdentity -Name '*' -Scope "{scope-id}"
   ```

   [Enable-FinOpsCostExportIdentity](../powershell/cost/enable-finopscostexportidentity.md) adds the identity to each export and assigns the Storage Blob Data Contributor role to the identity on the destination container.

3. Run one export to confirm the change. New role assignments can take a few minutes to take effect.

   ```powershell
   Start-FinOpsCostExport -Name "{export-name}" -Scope "{scope-id}"
   ```

If you don't use PowerShell, read the export with the [Exports - Get API](/rest/api/cost-management/exports/get), add `identity` and `location` to the response body, and send it back with the [Exports - Create Or Update API](/rest/api/cost-management/exports/create-or-update), including the `eTag`. Then assign the **Storage Blob Data Contributor** role to the export's `identity.principalId` on the destination container.

<br>

## Give feedback

Let us know how we're doing with a quick review. We use these reviews to improve and expand FinOps tools and resources.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Give feedback](https://portal.azure.com/#view/HubsExtension/InProductFeedbackBlade/extensionName/FinOpsToolkit/cesQuestion/How%20easy%20or%20hard%20is%20it%20to%20use%20FinOps%20hubs%3F/cvaQuestion/How%20valuable%20are%20FinOps%20hubs%3F/surveyId/FTK/bladeName/Hubs/featureName/ConfigureScopes)
<!-- prettier-ignore-end -->

If you're looking for something specific, vote for an existing or create a new idea. Share ideas with others to get more votes. We focus on ideas with the most votes.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Vote on or suggest ideas](https://github.com/microsoft/finops-toolkit/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22Tool%3A%20FinOps%20hubs%22%20sort%3Areactions-%2B1-desc)
<!-- prettier-ignore-end -->

<br>

## Related content

- [Connect to Power BI](../power-bi/setup.md)
- [Learn more](finops-hubs-overview.md#why-finops-hubs)

<br>
