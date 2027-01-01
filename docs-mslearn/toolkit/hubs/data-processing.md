---
title: FinOps hubs data processing
description: Learn how FinOps hubs process data, including scope setup, data normalization, and optimization, to enhance cost management and analysis.
author: flanakin
ms.author: micflan
ms.date: 12/30/2026
ms.topic: concept-article
ms.service: finops
ms.subservice: finops-toolkit
ms.reviewer: micflan
#customer intent: As a FinOps user, I want to understand how data is processed in FinOps hubs so that I can better understand how to use the tool.
---

# How data is processed in FinOps hubs

FinOps hubs perform many data processing activities to clean up, normalize, and optimize data. The following sections show how data flows from Cost Management into a hub instance.

<br>

## Scope setup

A **scope** is a level within the cloud resource and account hierarchy that provides access to cost, usage, and carbon data. For FinOps hubs, we typically recommend using Enterprise Agreement (EA) billing accounts or Microsoft Customer Agreement (MCA) billing profiles, however any cloud scope is sufficient for basic analysis. The main concern is about whether price and reservation data is needed, since Cost Management only exposes the data for EA billing accounts and MCA billing profiles.

FinOps hubs support configuring scopes by manually configuring Cost Management exports or by granting FinOps hubs access to manage scopes on your behalf. Managed scopes are configured in the **config/settings.json** file in hub storage. The information describes what happens when a new, managed scope is added into this file. Unmanaged scopes, where Cost Management exports are manually configured, don't require other setup.

:::image type="content" source="./media/data-processing/scope-setup.png" border="false" alt-text="Diagram depicting the scope setup process." lightbox="./media/data-processing/scope-setup.png" :::

1. The **config_SettingsUpdated** trigger runs when the **settings.json** file is updated.
2. The **config_ConfigureExports** pipeline creates new exports for any new scopes that were added.

<br>

## Data ingestion

The following diagram shows the end-to-end data ingestion process within FinOps hubs:

:::image type="content" source="./media/data-processing/data-ingestion.png" border="false" alt-text="Diagram depicting the data ingestion process." lightbox="./media/data-processing/data-ingestion.png" :::

1. (Optional) If you're using managed exports:
   1. The **config_DailySchedule** and **config_MonthlySchedule** triggers run on their respective schedules to start data ingestion.
   2. The **config_StartExportProcess** pipeline gets the exports for the schedule that's running.
   3. The **config_RunExportJobs** pipeline runs each of the selected exports.
2. Cost Management exports raw cost details to the **msexports** container. [Learn more](#about-exports).
3. The **msexports_ExecuteETL** pipeline queues the extract-transform-load (ETL) pipeline when files are added to the **msexports** container.
4. The **msexports_ETL_ingestion** pipeline transforms the data to parquet format and moves it to the **ingestion** container using a scalable file structure. [Learn more](#about-the-ingestion-container).
5. (Optional) If you're using Azure Data Explorer:
   1. The **ingestion_ExecuteETL** pipeline queues the Data Explorer ingestion pipeline when **manifest.json** files are added to the **ingestion** container.
      - If you're ingesting custom datasets outside of Cost Management exports, create a **manifest.json** file in the target ingestion folder after all other files are ready (don't add this file when files are still uploading). The **manifest.json** file isn't parsed, but it must contain at least `{}` because the storage event trigger ignores zero-byte files. Its sole purpose is to indicate that all files for this ingestion job are added.
      - If the cluster isn't running, the pipeline starts it. Azure Data Explorer can take 15 minutes or more to start.
   2. The **ingestion_ETL_dataExplorer** pipeline ingests data into the `{dataset}_raw` table in Data Explorer.
      - The dataset name is the first folder in the **ingestion** container.
      - All raw tables are in the **Ingestion** database in Data Explorer.
   3. When data is ingested into raw tables in Data Explorer, an update policy copies the data into the corresponding `{dataset}_final_v1_0` table by using the `{dataset}_transform_v1_0()` function to normalize all data to align to FOCUS 1.0.
   4. After ingestion, the **ingestion_ETL_dataExplorer** pipeline performs some cleanup, including purging data in the final table that's past the data retention period.
      - As of 0.7, Data Explorer applies data retention in raw tables while data retention in final tables is applied by the ingestion pipeline. If data ingestion stops, historical data isn't purged.
      - You can configure data retention during the template deployment or manually in the **config/settings.json** file in storage.
      - When you redeploy or upgrade a hub, retention parameters you don't specify keep their current values in **config/settings.json**. New hubs use the default values. In the Azure portal, values left at the default keep the current settings. To set a value back to the default on an existing hub, edit **config/settings.json** or specify the value by using [Deploy-FinOpsHub](../powershell/hubs/deploy-finopshub.md). Data Explorer raw table retention from **config/settings.json** is applied on the next deployment.
6. (Optional) The **queries_DailySchedule** trigger runs the **queries_ExecuteETL** pipeline once per day to query Azure Resource Graph for more recommendations and saves results to the **ingestion/Recommendations** folder. [Learn more](#azure-resource-graph-recommendations).
7. (Optional) The **savingsPlanRecommendations_DailySchedule** trigger runs the **savingsPlanRecommendations_ExecuteETL** pipeline once per day to get savings plan purchase recommendations from Cost Management and saves results to the **ingestion/Recommendations** folder. [Learn more](#savings-plan-recommendations).
8. Reports and other tools like Power BI read data from Data Explorer or the **ingestion** container.
   - You can read data in Data Explorer from the **Hub** database.
     - Use the `{dataset}()` function to use the latest schema.
       - This function is useful for quick exploration, but it might introduce breaking changes as the FinOps hub instance is updated.
     - Use the `{dataset}_v1_0()` function to use the FOCUS 1.0 schema.
       - Versioned function schemas shouldn't change over time but values might change if the data source changes those values.
     - Avoid using the **Ingestion** database for queries. While not explicitly prohibited, consider the **Ingestion** database as an internal area for staging and data preparation.
   - You can read data in storage from `ingestion/<dataset>/<year>/<month>/<scope-path>`.
     - Data should be read recursively from the dataset folder and optionally including more as needed for specificity.
     - Files in each dataset folder might have different schemas based on the data source and account type. Be prepared to transform data if ingesting in other systems, like Microsoft Fabric.
     - Reading from storage is discouraged due to performance reasons. Data Explorer is recommended when reporting on more than $1 million in cost.

<br>

## Azure Resource Graph recommendations

When you deploy FinOps hubs with Azure Data Explorer or Microsoft Fabric, an extra pipeline runs daily to query Azure Resource Graph for cost optimization recommendations. This pipeline includes Azure Advisor cost recommendations and custom queries for common cost optimization scenarios.

The following diagram shows the HubsRecommendations data flow:

1. The **queries_DailySchedule** trigger runs once per day.
2. The **queries_ExecuteETL** pipeline goes through all query files in the **config/queries** storage folder.
3. The **queries_ETL_ingestion** pipeline runs each query against Azure Resource Graph, removes duplicate results, and saves data as parquet in the **ingestion/Recommendations** folder.
4. If you're using Azure Data Explorer, the data is ingested into the `Recommendations_raw` table and transformed by using the `Recommendations_transform_v1_2()` function.

HubsRecommendations includes the following query types:

- **Azure Advisor cost recommendations** - Cost optimization recommendations from Azure Advisor.
- **Backendless Application Gateways** - Application Gateways without backend pools.
- **Backendless Load Balancers** - Load Balancers without backend pools.
- **Empty SQL Elastic Pools** - SQL Elastic Pools with no associated databases.
- **Non-Spot AKS Clusters** - AKS clusters with autoscaling but not using Spot VMs.
- **SQL VMs without Azure Hybrid Benefit** - SQL virtual machines that don't use Azure Hybrid Benefit.
- **Stopped VMs** - Virtual machines that are stopped but not deallocated.
- **Unattached Disks** - Unattached (orphaned) managed disks.
- **Unattached Public IPs** - Unattached static public IP addresses.
- **VMs without Azure Hybrid Benefit** - Windows VMs that don't use Azure Hybrid Benefit.

> [!NOTE]
> The Data Factory managed identity needs the **Reader** role on management groups or subscriptions to run Resource Graph queries. You must configure this permission separately from the FinOps hub deployment.

<br>

## Savings plan recommendations

When the `enableSavingsPlanRecommendations` template parameter is enabled, an additional pipeline runs daily to get savings plan purchase recommendations from the Cost Management Benefit Recommendations API:

1. The **savingsPlanRecommendations_DailySchedule** trigger runs once per day.
2. The **savingsPlanRecommendations_ExecuteETL** pipeline reads the scopes, lookback periods, and terms from the **recommendations.savingsPlans** property in **config/settings.json**. These scopes are separate from the scopes used for managed exports. Only EA billing accounts, MCA billing profiles, subscriptions, and resource groups are supported.
3. The **savingsPlanRecommendations_ExecuteScope** pipeline runs the **queries_ETL_ingestion** pipeline for each lookback period and term, using the **queries_CostManagement_ExecuteQuery** engine pipeline to call the API.
4. Results are saved as parquet in the **ingestion/Recommendations/{scope}/Microsoft-SavingsPlans-{term}-{lookbackPeriod}** folder. Each run replaces the previous result for the same folder.
5. (If using Azure Data Explorer or Microsoft Fabric) Data is ingested into the `Recommendations_raw` table and transformed using the `Recommendations_transform_v1_2()` function.

An empty response doesn't fail the pipeline. When the API returns no recommendations, no new data is ingested, and the previous recommendation for that folder is removed from Data Explorer or Microsoft Fabric.

> [!NOTE]
> The Data Factory managed identity requires read access to each billing scope. This permission must be configured separately from the FinOps hub deployment. For more information, see [Configure savings plan recommendations](configure-recommendations.md#savings-plan-recommendations).

<br>

## About Data Explorer ingestion

When you ingest data into Data Explorer, the `{dataset}_transform_v1_0()` functions apply transform rules in the **Ingestion** database. Each dataset has a different set of transform rules, which the following sections describe.

For a list of requested changes, ideas under consideration, and open questions about the underlying Cost Management datasets, see [issue #1111](https://github.com/microsoft/finops-toolkit/issues/1111). Leave comments on that issue if you find opportunities to address any concerns or to voice your support for any of the specific issues.

### Cost data transforms

Supported datasets:

- Microsoft FocusCost: `1.2-preview`, `1.0r2`, `1.0`, `1.0-preview(v1)`

The following datasets were accounted for in the design but aren't natively supported. To ingest these datasets, create a data pipeline or external process that pushes parquet files into the `ingestion/Costs/yyyy/mm/{scope-path}` folder in storage. The `{scope-path}` can be any unique path, like `aws/123` or `gcp/projects/foo`. The only requirement is to ensure each scope is in a separate folder. After copying external content, also create a **manifest.json** file to trigger Data Explorer ingestion.

- Alibaba Cloud FOCUS 1.0
- Amazon Web Services (AWS) FOCUS 1.0
- Google Cloud Platform (GCP) FOCUS 1.0
- Oracle Cloud Infrastructure (OCI) FOCUS 1.0
- Tencent Cloud FOCUS 1.0

Transforms:

- v0.7+:
  - Align FOCUS 1.0-preview column names to FOCUS 1.0.
    - Includes converting FOCUS 1.0 preview to 1.0.
  - Add `x_IngestionTime` to indicate when the row was last updated.
  - Add `x_SourceChanges` to identify when data in a row is changed by hubs.
  - Update `ProviderName` and `PublisherName` when not specified.
  - Add `x_SourceName`, `x_SourceProvider`, `x_SourceType`, and `x_SourceVersion` to identify the original ingested dataset.
  - Populate missing `ListCost`, `ListUnitPrice`, `ContractedCost`, and `ContractedUnitPrice` values based on the price sheet.
    - This process requires prices to be exported before the cost. Prices are missing for the first day of the month if you ingest costs before prices are available for the month.
  - Fix `ContractedCost` when set incorrectly due to a bug in Cost Management.
  - Lowercase `ResourceName` and `x_ResourceGroupName` to address casing consistency issues that break grouping and filtering.
  - Add `x_BillingAccountAgreement` based on the account type.
- v0.8+:
  - Fix any `ResourceType` values that use internal resource type IDs (for example, microsoft.compute/virtualmachines).
- v0.9+:
  - Lowercase `BillingAccountId` to ensure the price join matches all rows.
  - Lowercase `CommitmentDiscountId` to avoid duplicate rows when aggregating data.
  - Add new `x_SourceChanges` checks for `ListCostLessThanContractedCost` and `ContractedCostLessThanEffectiveCost`.
- v0.10+:
  - Fix `x_EffectiveUnitPrice` when it's calculated and there is a rounding error compared to `x_BilledUnitPrice` or `ContractedUnitPrice`.
  - Calculate PricingQuantity and ConsumedQuantity when there is cost but no quantity.
  - Set `ContractedCost` to `EffectiveCost` when it's not set.
  - Set `ListCost` to `ContractedCost` when it's not set.
  - Remove "-2" in the `x_InvoiceSectionId` column.
  - Remove "Unassigned" in the `x_InvoiceSectionName` column.
  - Corrected `x_EffectiveUnitPrice` when it's calculated and has a rounding error.
  - Add new `x_SourceChanges` checks for `MissingConsumedQuantity`, `MissingPricingQuantity`, and `XEffectiveUnitPriceRoundingError`.
- v0.11+:
  - Change `BillingPeriodStart` and `BillingPeriodEnd` to be the first of the month.
- v12+:
  - Convert FOCUS 1.0-preview and 1.0 data to FOCUS 1.2.
    - Renamed `x_InvoiceId` to `InvoiceId`.
    - Renamed `x_PricingCurrency` to `PricingCurrency`.
    - Renamed `x_SkuMeterName` to `SkuMeter`.
    - Transformed `x_SkuDetails` into `SkuPriceDetails`:
      - Added `CoreCount` key for the number of cores for the SKU based on `x_SkuDetails.VCPUs`, `x_SkuDetails.VCores`, and `x_SkuDetails.vCores`.
      - Added `InstanceType` key for the SKU size based on `x_SkuDetails.ServiceType` and `x_SkuDetails.ServerSku`.
      - Added `OperatingSystem` key for the VM operating system based on `x_SkuDetails.ImageType`.
      - Prefixed all other keys with `x_`.
  - Implemented the following columns when not set by Cost Management:
    - `CapacityReservationId`
    - `CapacityReservationStatus`
    - `CommitmentDiscountQuantity`
    - `CommitmentDiscountUnit`
    - `x_CommitmentDiscountNormalizedRatio`
  - Added `x_AmortizationClass` to filter out amortized purchases and avoid double-counting `ListCost` and `ContractedCost` for savings calculations.
  - Added `x_CommitmentDiscountUtilizationPotential` and `x_CommitmentDiscountUtilizationAmount` for calculating commitment discount utilization.
  - Added `x_SkuCoreCount` and `x_ConsumedCoreHours` for the number of cores and core hours for the SKU based on `x_SkuDetails.VCPUs`, `x_SkuDetails.VCores`, and `x_SkuDetails.vCores`.
  - Added `x_SkuInstanceType` for the SKU size based on `x_SkuDetails.ServiceType` and `x_SkuDetails.ServerSku`.
  - Added `x_SkuOperatingSystem` for the VM operating system based on `x_SkuDetails.ImageType`.
  - Added Azure Hybrid Benefit columns:
    - `x_SkuLicenseQuantity`
    - `x_SkuLicenseStatus`
    - `x_SkuLicenseType`
    - `x_SkuLicenseUnit`
  - Added discount and savings columns:
    - `x_NegotiatedDiscountSavings`
    - `x_CommitmentDiscountSavings`
    - `x_TotalSavings`
    - `x_NegotiatedDiscountPercent`
    - `x_CommitmentDiscountPercent`
    - `x_TotalDiscountPercent`
  - Added `x_SourceValues` to track data changes during ingestion.
- v15+:
  - Select the highest on-demand price when duplicate price rows collapse under a single reservation price lookup key, so commitment discount savings aren't understated.
  - Only recompute `ContractedCost` when it differs beyond a null-safe tolerance, avoiding no-op rewrites that polluted the `x_SourceValues` audit trail.
  - Enrich dimensions (`PricingUnits`, `Regions`, `ResourceTypes`, `Services`) with `lookup` instead of `join`.
  - Deduplicate the `Services` mapping per resource type to prevent cost row fan-out.

### Price data transforms

Supported datasets:

- Microsoft PriceSheet: `2023-05-01` (EA and MCA), `2024-08-01` (MCA only), `2026-10-01` (EA and MCA)

Transforms:

- v0.7+
  - Align column names to FOCUS 1.0.
    - Includes enforcing EA and MCA column name consistency.
    - Doesn't change the underlying values, which may differ across EA and MCA.
  - Convert `x_SkuTerm` ISO duration to the specific number of months to match cost details.
    - We're waiting for FOCUS to make a determination for how to define durations before changing this value to ISO or another format.
  - Replace `ContractedUnitPrice` for savings plan usage with the on-demand equivalent.
  - Set `ListUnitPrice` for savings plan usage set to the on-demand equivalent.
  - Add `SkuPriceIdv2` as a more accurate `SkuPriceId` value than what is currently in cost details.
  - Add `x_IngestionTime` to indicate when the row was last updated.
  - Add `x_CommitmentDiscountSpendEligibility` and `x_CommitmentDiscountUsageEligibility`.
  - Expand `x_PricingUnitDescription` into `PricingUnit` and `x_PricingBlockSize`.
  - Add `x_BillingAccountAgreement` based on the account type.
  - Change `x_EffectivePeriodEnd` to be an exclusive end date.
  - Add `x_EffectiveUnitPriceDiscount`, `x_ContractedUnitPriceDiscount`, and `x_TotalUnitPriceDiscount` to summarize available discounts per SKU.
  - Add `x_EffectiveUnitPriceDiscountPercent`, `x_ContractedUnitPriceDiscountPercent`, and `x_TotalUnitPriceDiscountPercent` to summarize the percentage of the discount per SKU.
  - Add `x_SourceName`, `x_SourceProvider`, `x_SourceType`, and `x_SourceVersion` to identify the original ingested dataset.
- v0.9+:
  - Lowercase `BillingAccountId` to ensure the cost join matches all rows.
- v12+:
  - Align column names to FOCUS 1.2:
    - Renamed `x_PricingCurrency` to `PricingCurrency`.
    - Renamed `x_SkuMeterName` to `SkuMeter`.
  - Implemented the following columns when not set by Cost Management:
    - `CommitmentDiscountUnit`
- v15+:
  - Fix `x_CommitmentDiscountSpendEligibility` and `x_CommitmentDiscountUsageEligibility` values. Prices ingested before upgrading keep the old values until they're re-ingested.
- v16+:
  - Added support for the MCA `2024-08-01` price sheet schema, which replaces `discount` and `includedQuantity` with `productOrderName` ([#2311](https://github.com/microsoft/finops-toolkit/issues/2311)).
    - `productOrderName` is ingested into `Prices_raw` but not exposed in `Prices`, to keep the FinOps hubs v1_2 schema compatible.
    - EA doesn't have a `2024-08-01` version.
  - Added support for the EA and MCA `2026-10-01` price sheet schemas, which add `priceFactors` and Flex Plan prices (`PriceType` = `FlexPlan`, `Term` = `P1M` or `P2M`).
    - `priceFactors` is ingested into `Prices_raw` but not exposed in `Prices`, to keep the FinOps hubs v1_2 schema compatible.
    - Flex Plan price rows (`PriceType` = `FlexPlan`, `Term` = `P1M` or `P2M`) are ingested as-is. They have an empty `ChargeCategory`, no commitment discount type, and a `SkuPriceIdv2` that starts with `XX`. They are not used to enrich costs.
    - Managed exports now use the `2026-10-01` price sheet version.
  - `x_SkuTerm` is empty when `Term` isn't a `P<n>Y` or `P<n>M` duration, like the purchase quantity that pre-purchase plans report as their term. Before, these values were stored as -1.

### Recommendation data transforms

Supported datasets:

- Microsoft ReservationRecommendations: `2023-05-01` (EA and MCA)
- HubsRecommendations: `1.0` (Azure Advisor and Azure Resource Graph)
- Microsoft SavingsPlanRecommendations: `2025-03-01` (Benefit Recommendations API)

Transforms:

- v0.7+:
  - Align column names to FOCUS 1.0.
    - Includes enforcing EA and MCA column name consistency.
    - Doesn't change the underlying values, which may differ across EA and MCA.
  - Add `x_SourceName`, `x_SourceProvider`, `x_SourceType`, and `x_SourceVersion` to identify the original ingested dataset.
  - Preserve incoming `x_RecommendationDetails` from HubsRecommendations queries (contains recommendation metadata like provider, solution, type ID, and resource type).
- v16+:
  - `x_RecommendationDetails.SkuTerm` is empty when `Term` isn't a `P<n>Y` or `P<n>M` duration. Before, these values were stored as -1.
  - Added `x_RecommendationDetails.SkuTermText` with the original `Term` value.
  - Map savings plan recommendations to the Recommendations dataset with `x_SourceType` set to `SavingsPlanRecommendations`. The recommended commitment, commitment scenarios, and usage history are in `x_RecommendationDetails`.

### Transaction data transforms

Supported datasets:

- Microsoft ReservationTransactions: `2023-05-01` (EA and MCA)

Transforms:

- v0.7+:
  - Align column names to FOCUS 1.0.
    - Includes enforcing EA and MCA column name consistency.
    - Doesn't change the underlying values, which may differ across EA and MCA.
  - Add `x_SourceName`, `x_SourceProvider`, `x_SourceType`, and `x_SourceVersion` to identify the original ingested dataset.
- v12+:
  - Align column names to FOCUS 1.2:
    - Renamed `x_InvoiceId` to `InvoiceId`.
- v16+:
  - `x_SkuTerm` is empty when `Term` isn't a `P<n>Y` or `P<n>M` duration. Before, these values were stored as -1.

### Commitment discount usage data transforms

Supported datasets:

- Microsoft ReservationDetails: `2023-03-01` (EA and MCA)

Transforms:

1. Align column names to FOCUS 1.0.
   - Includes enforcing EA and MCA column name consistency.
   - Doesn't change the underlying values, which may differ across EA and MCA.
2. Add `ResourceType` column with the resource type display name.
3. Add `ServiceName`, `ServiceCategory`, and `x_ServiceModel` columns.
4. Replace "NA" with null for `x_CommitmentDiscountNormalizedGroup`.
5. Add `x_CommitmentDiscountQuantity` based on FOCUS 1.1.

<br>

## About the ingestion container

FinOps hubs rely on a specific folder path and file name format in the **ingestion** storage container:

```text
ingestion/{dataset}/{date-folder-path}/{scope-id-path}/{ingestion-id}__{original-file-name}.parquet
```

- `ingestion` is the container where the data pipeline saves data.
- `{dataset}` is the exported dataset type. If ingesting into Azure Data Explorer, the **Ingestion** database must have a matching, case-sensitive "\_raw" table (for example, "Costs_raw"). FinOps hubs support the following datasets in this release:
  - **CommitmentDiscountUsage** - Cost Management reservation details export.
  - **Costs** - FOCUS cost and usage data.
  - **Prices** - Cost Management price sheet export.
  - **Recommendations** - Cost Management reservation recommendations export.
  - **Transactions** - Cost Management reservation transactions export.
  - To ingest custom datasets, create a matching `{dataset}_raw` table and parquet ingestion mapping in the **Ingestion** database.
- `{date-folder-path}` can be one or more folders that indicate how many ingested datasets to retain. Examples:
  - `all` (or any placeholder) to not track history for the dataset. Every ingestion replaces the previous data. Not supported in storage-based Power BI reports.
  - `{yyyy}` as a four-digit year of the exported dataset to only retain the latest ingestion per year. Not supported in storage-based Power BI reports.
  - `{yyyy}/{mm}` as a four-digit year and two-digit month of the exported dataset to retain the latest ingestion per month.
  - `{yyyy}/{mm}/{dd}` as a four-digit year, two-digit month, and two-digit day of the exported dataset to retain the latest ingestion per day. Not supported in storage-based Power BI reports.
- `{scope-id-path}` is the fully qualified resource ID of the scope the data is from. If ingesting non-Azure data, we recommend using a logical hierarchy based on the scope of data (for example, `aws/{account-id}`, `gcp/{project-name}`, `oci/{component-id}/{component-id}`).
- `{ingestion-id}` is a unique ID for the ingested dataset. This ID can be a GUID, a timestamp, or any value as long as it's consistent across all files for the ingested dataset. This value is used to remove previously ingested data in the same folder path.
- `{original-file-name}` is intended to be the original file name or other identifier to indicate where the data in the file originated. This value is for your troubleshooting purposes only.

The full folder path and ingestion ID are both used to ensure data isn't duplicated in storage or in Azure Data Explorer. The original file name is added to Azure Data Explorer extents for troubleshooting purposes, but isn't otherwise tracked or used by FinOps hubs.

If you need to use hubs to monitor non-Azure data, convert the data to [FOCUS](../../focus/what-is-focus.md) and drop it into the **ingestion** container using this guidance. Note support for non-Azure data hasn't been explicitly tested in the latest release. If you experience any issues, [create an issue](https://aka.ms/ftk/idea).

<br>

## About exports

FinOps hubs use Cost Management exports to get cost data. Cost Management controls the folder structure for the exported data in the **msexports** storage container. A typical path looks like:

```text
{container}/{path}/{date-range}/{export-name}/{export-time}/{guid}/{file}
```

FinOps hubs use the manifest file to identify the scope, dataset, month, and other details. The only important part of the path for hubs is the container, which must be **msexports**.

Don't export data to the **ingestion** container. Exported CSVs must be published to the **msexports** container for the hubs engine to process them.

To ingest custom data, save parquet files in the **ingestion** container for the FinOps toolkit Power BI reports to work as expected. After you add all parquet files, add a **manifest.json** file that contains at least `{}` to trigger ingestion. The storage event trigger ignores zero-byte files.

To ingest CSV file from Cost Management exports, save files in a specific folder in the **msexports** container. After all files are added, add a **manifest.json** file based on the below template. Make the following changes to ensure successful ingestion:

1. Change `<export-name>` to a unique value within the scope for the dataset you're ingesting.
   - This value is only used for recommendations to differentiate the many different types of recommendations that aren't identifiable from the export manifest alone. For reservation recommendations, ideally include the service, scope (single/shared), and lookback period.
2. Change `<dataset>` and `<version>` to the Cost Management export type and version. See the list below for supported datasets.
3. Change `<scope>` to the Azure resource ID for the scope the data came from.
4. Change `<guid>` to a unique GUID.
5. Change `<yyyy-MM>` to the year and month of the dataset.
6. Change `<path-to-file>` to the full folder path under the container (do not include "msexports").
7. Change `<file-name>` to the name of the first file you uploaded to storage.
8. If you have more than one CSV file, copy the blob object for each file you uploaded and update the file name.

```json
{
  "blobCount": 1,
  "dataRowCount": 1,
  "exportConfig": {
    "exportName": "<export-name>",
    "type": "<dataset>",
    "dataVersion": "<version>",
    "resourceId": "<scope>/providers/Microsoft.CostManagement/exports/export-name"
  },
  "runInfo": {
    "runId": "<guid>",
    "startDate": "<yyyy-MM>-01T00:00:00"
  },
  "blobs": [
    {
      "blobName": "<path-to-file>/<file-name>.csv"
    }
  ]
}
```

<a name="datasets"></a>FinOps hubs support the following dataset types, versions, and API versions:

- FocusCost: `1.2-preview`, `1.0r2`, `1.0`, `1.0-preview(v1)`
- PriceSheet: `2023-05-01` (EA and MCA), `2024-08-01` (MCA only), `2026-10-01` (EA and MCA)
- ReservationDetails: `2023-03-01`
- ReservationRecommendations: `2023-05-01`
- ReservationTransactions: `2023-05-01`
- API versions: `2023-07-01-preview`

<br>

## FinOps hubs v0.6

The following sections explain the data process in FinOps hubs 0.6.

### Scope setup in v0.6

The following steps happen when a new, managed scope is added to a hub instance. Unmanaged scopes (where Cost Management exports are manually configured) don't require any setup in hubs.

<!--
```mermaid
sequenceDiagram
    config->>config: ① config_SettingsUpdated
    config->>config: ② config_ConfigureExports
    config->>Cost Management: ② PUT .../exports/foo
```

<br>
-->

1. The **config_SettingsUpdated** trigger runs when the **settings.json** file is updated.
2. The **config_ConfigureExports** pipeline creates new exports for any new scopes that were added.

<br>

### Data ingestion in v0.6

Data ingestion breaks down into two parts:

1. Exports push data to storage.
2. Hubs process and ingest data.

<!--
```mermaid
sequenceDiagram
    config->>config: ① config_Daily/MonthlySchedule
    config->>config: ② config_StartExportProcess
    config->>config: ③ config_RunExportJobs
    config->>Cost Management: ③ POST /exports/foo/run
    Cost Management->>msexports: ④ Export data
    msexports->>msexports: ⑤ msexports_ExecuteETL
    msexports->>ingestion: ⑥ msexports_ETL_ingestion
    Power BI-
    ->>ingestion: ⑨ Read data
```

<br>
-->

For managed scopes, hubs perform the following steps:

1. The **config_DailySchedule** and **config_MonthlySchedule** triggers run on their respective schedules to start data ingestion.
1. The **config_StartExportProcess** pipeline gets the applicable exports for the schedule that is running.
1. The **config_RunExportJobs** pipeline executes each of the selected exports.
1. Cost Management exports raw cost details to the **msexports** container. [Learn more](#about-exports-in-v06).
1. The **msexports_ExecuteETL** pipeline queues the extract-transform-load (ETL) pipeline when files are added to the **msexports** container.
1. The **msexports_ETL_ingestion** pipeline transforms the data to parquet format and moves it to the **ingestion** container using a scalable file structure. [Learn more](#about-ingestion-in-v06).
1. Power BI or other tools read data from the **ingestion** container.

After exports run, whether managed or unmanaged, hubs perform the following steps:

1. The **msexports_ExecuteETL** pipeline kicks off the extract-transform-load (ETL) process when files are added to storage.
2. The **msexports_ETL_ingestion** pipeline transforms the data to parquet format and moves it to the **ingestion** container using a scalable file structure. [Learn more](#about-ingestion-in-v06).
3. Power BI or other tools read data from the **ingestion** container.

<br>

### About ingestion in v0.6

FinOps hubs rely on a specific folder path and file name format in the **ingestion** container:

```text
ingestion/{dataset}/{date-folder-path}/{scope-id-path}/{ingestion-id}__{original-file-name}.parquet
```

- `ingestion` is the container where the data pipeline saves data.
- `{dataset}` is the exported dataset type.
- `{date-folder-path}` can be one or more folders that indicate how many ingested datasets to retain. Examples:
  - `all` (or any placeholder) to not track history for the dataset. Every ingestion replaces the previous data. Not supported in storage-based Power BI reports.
  - `{yyyy}` as a four-digit year of the exported dataset to only retain the latest ingestion per year. Not supported in storage-based Power BI reports.
  - `{yyyy}/{mm}` as a four-digit year and two-digit month of the exported dataset to retain the latest ingestion per month.
  - `{yyyy}/{mm}/{dd}` as a four-digit year, two-digit month, and two-digit day of the exported dataset to retain the latest ingestion per day. Not supported in storage-based Power BI reports.
- `{scope-id-path}` is the fully qualified resource ID of the scope the data is from. If ingesting non-Azure data, we recommend using a logical hierarchy based on the scope of data (for example, "aws/{account-id}", "gcp/{project-name}", "oci/{component-id}/{component-id}").
- `{ingestion-id}` is a unique ID for the ingested dataset. This ID can be a GUID, a timestamp, or any value as long as it's consistent across all files for the ingested dataset. This value is used to remove previously ingested data in the same folder path.
- `{original-file-name}` is intended to be the original file name or other identifier to indicate where the data in the file originated. This value is for your troubleshooting purposes only.

The full folder path and ingestion ID are both used to ensure data isn't duplicated in storage or in Azure Data Explorer. The original file name is added to Azure Data Explorer extents for troubleshooting purposes, but isn't otherwise tracked or used by FinOps hubs.

If you need to use hubs to monitor non-Azure data, convert the data to [FOCUS](../../focus/what-is-focus.md) and drop it into the **ingestion** container using this guidance. Note support for non-Azure data hasn't been explicitly tested in the latest release. If you experience any issues, [create an issue](https://aka.ms/ftk/idea).

<br>

### About exports in v0.6

FinOps hubs use Cost Management exports to get cost data. Cost Management controls the folder structure for the exported data in the **msexports** container. A typical path looks like:

```text
{container}/{path}/{date-range}/{export-name}/{export-time}/{guid}/{file}
```

As of 0.4, FinOps hubs don't rely on file paths. Hubs use the manifest file to find the scope, dataset, month, and other details. The only important part of the path for hubs is the container, which must be **msexports**.

<!-- markdownlint-disable blanks-around-lists -->
<!-- prettier-ignore-start -->
> [!WARNING]
> - Don't export data to the **ingestion** container. Exported CSVs **must** be published to the **msexports** container for the hubs engine to process them.
> - To ingest custom data, save FOCUS-aligned parquet files in the **ingestion** container for the FinOps toolkit Power BI reports to work as expected.
<!-- prettier-ignore-end -->

Export manifests can change with API versions. Here's an example with API version `2023-07-01-preview`:

```json
{
  "exportConfig": {
    "exportName": "<export-name>",
    "resourceId": "/<scope>/providers/Microsoft.CostManagement/exports/<export-name>",
    "dataVersion": "<dataset-version>",
    "apiVersion": "<api-version>",
    "type": "<dataset-type>",
    "timeFrame": "OneTime|TheLastMonth|MonthToDate",
    "granularity": "Daily"
  },
  "deliveryConfig": {
    "partitionData": true,
    "dataOverwriteBehavior": "CreateNewReport|OverwritePreviousReport",
    "fileFormat": "Csv",
    "containerUri": "<storage-resource-id>",
    "rootFolderPath": "<path>"
  },
  "runInfo": {
    "executionType": "Scheduled",
    "submittedTime": "2024-02-03T18:33:03.1032074Z",
    "runId": "af754a8e-30fc-4ef3-bfc6-71bd1efb8598",
    "startDate": "2024-01-01T00:00:00",
    "endDate": "2024-01-31T00:00:00"
  },
  "blobs": [
    {
      "blobName": "<path>/<export-name>/<date-range>/<export-time>/<guid>/<file-name>.<file-type>",
      "byteCount": ###
    }
  ]
}
```

FinOps hubs use the following properties:

- `exportConfig.resourceId` to identify the scope.
- `exportConfig.type` to identify the dataset type.
- `exportConfig.dataVersion` to identify the dataset version.
- `runInfo.startDate` to identify the exported month.

FinOps hubs support the following dataset types, versions, and API versions:

- FocusCost: `1.0`, `1.0-preview(v1)`
- PriceSheet: `2023-05-01`
- ReservationDetails: `2023-03-01`
- ReservationRecommendations: `2023-05-01`
- ReservationTransactions: `2023-05-01`
- API versions: `2023-07-01-preview`

<br>

## FinOps hubs v0.4-0.5

The following information describes how FinOps hubs v0.4 and v0.5 process data.

### Scope setup in v0.4-0.5

1. The **config_SettingsUpdated** trigger runs when the **settings.json** file is updated.
2. The **config_ConfigureExports** pipeline creates new exports for any new scopes that were added.

### Data ingestion in v0.4-0.5

For managed scopes:

1. The **config_DailySchedule** and **config_MonthlySchedule** triggers run on their respective schedules to start data ingestion.
2. The **config_ExportData** pipeline gets the applicable exports for the schedule that is running.
3. The **config_RunExports** pipeline executes each of the selected exports.
4. Cost Management exports raw cost details to the **msexports** container. For more information, see [About exports in v04-05](#about-exports-in-v04-05).

After exports are completed, for both managed and unmanaged scopes:

1. The **msexports_ExecuteETL** pipeline kicks off the extract-transform-load (ETL) process when files are added to storage.
2. The **msexports_ETL_ingestion** pipeline transforms the data to a standard schema and saves the raw data in parquet format to the **ingestion** container. For more information, see [About ingestion in v04-05](#about-ingestion-in-v04-05).
3. Power BI reads cost data from the **ingestion** container.

### About ingestion in v0.4-0.5

FinOps hubs rely on a specific folder path in the **ingestion** container:

```text
ingestion/{dataset}/{yyyy}/{mm}/{scope-id}
```

- `ingestion` is the container where the data pipeline saves data.
- `{dataset}` is the exported dataset type.
- `{month}` is the year and month of the exported data formatted as `yyyyMM`.
- `{scope-id}` is expected to be the fully qualified resource ID of the scope the data is from.

If you need to use hubs to monitor non-Azure data, convert the data to [FOCUS](../../focus/what-is-focus.md) and drop it into the **ingestion** container. This process wasn't explicitly tested in the latest release. If you experience any issues, [create an issue](https://aka.ms/ftk/ideas).

### About exports in v0.4-0.5

FinOps hubs use Cost Management exports to get cost data. Cost Management controls the folder structure for the exported data in the **msexports** container. A typical path looks like:

```text
{container}/{path}/{date-range}/{export-name}/{export-time}/{guid}/{file}
```

As of 0.4, FinOps hubs don't rely on file paths. Hubs use the manifest file to identify the scope, dataset, month, and so on. The only important part of the path for hubs is the container, which must be **msexports**.

> [!NOTE]
> Don't export data to the **ingestion** container. Exported CSVs **must** be published to the **msexports** container for the hubs engine to process them.
>
> To ingest custom data, save FOCUS-aligned parquet files in the **ingestion** container for the FinOps toolkit Power BI reports to work as expected.

Export manifests can change with API versions. Here's an example with API version `2023-07-01-preview`:

```json
{
  "exportConfig": {
    "exportName": "<export-name>",
    "resourceId": "/<scope>/providers/Microsoft.CostManagement/exports/<export-name>",
    "dataVersion": "<dataset-version>",
    "apiVersion": "<api-version>",
    "type": "<dataset-type>",
    "timeFrame": "OneTime|TheLastMonth|MonthToDate",
    "granularity": "Daily"
  },
  "deliveryConfig": {
    "partitionData": true,
    "dataOverwriteBehavior": "CreateNewReport|OverwritePreviousReport",
    "fileFormat": "Csv",
    "containerUri": "<storage-resource-id>",
    "rootFolderPath": "<path>"
  },
  "runInfo": {
    "executionType": "Scheduled",
    "submittedTime": "2024-02-03T18:33:03.1032074Z",
    "runId": "af754a8e-30fc-4ef3-bfc6-71bd1efb8598",
    "startDate": "2024-01-01T00:00:00",
    "endDate": "2024-01-31T00:00:00"
  },
  "blobs": [
    {
      "blobName": "<path>/<export-name>/<date-range>/<export-time>/<guid>/<file-name>.csv",
      "byteCount": ###
    }
  ]
}
```

FinOps hubs use the following properties:

- `exportConfig.resourceId` to identify the scope.
- `exportConfig.type` to identify the dataset type.
- `exportConfig.dataVersion` to identify the dataset version.
- `runInfo.startDate` to identify the exported month.

FinOps hubs support the following dataset types, versions, and API versions:

- FocusCost: `1.0`, `1.0-preview(v1)`
- PriceSheet: `2023-05-01`
- ReservationDetails: `2023-03-01`
- ReservationRecommendations: `2023-05-01`
- ReservationTransactions: `2023-05-01`
- API versions: `2023-07-01-preview`

<br>

## FinOps hubs v0.2-0.3

The following steps outline the process for exporting and processing cost data by using FinOps hubs versions 0.2-0.3:

1. Cost Management exports raw cost details to the **msexports** container.
2. The **msexports_ExecuteETL** pipeline kicks off the extract-transform-load (ETL) process when files are added to storage.
3. The **msexports_ETL_ingestion** pipeline saves exported data in parquet format in the **ingestion** container.
4. Power BI reads cost data from the **ingestion** container.

FinOps hubs 0.2-0.3 use the export path to determine the exported scope and month. This point is important as updates to the path can break the data pipelines. To avoid this problem, we recommend updating to FinOps hubs 0.4. The expected path should mimic:

```text
msexports/{scope-id}/{export-name}/{date-range}/{export-time}/{guid}/{file}
```

- `msexports` is the container specified on the export.
- `{scope-id}` is the folder path specified on the export.
  > Hubs 0.3 and earlier use this to identify which scope the data is coming from. We recommend using the scope ID but any value can be used. Example scope IDs include:
  >
  > | Scope type      | Example value                                                          |
  > | --------------- | ---------------------------------------------------------------------- |
  > | Subscription    | `/subscriptions/###`                                                   |
  > | Resource group  | `/subscriptions/###/resourceGroups/###`                                |
  > | Billing account | `/providers/Microsoft.Billing/billingAccounts/###`                     |
  > | Billing profile | `/providers/Microsoft.Billing/billingAccounts/###/billingProfiles/###` |
- `{export-name}` is the name of the export.
  > Hubs ignore this folder.
- `{date-range}` is the date range data being exported.
  > Hubs 0.3 and earlier use this to identify the month. Format for this folder is `yyyyMMdd-yyyyMMdd`. Hubs 0.4 uses the manifest instead.
- `{export-time}` is a timestamp of when the export ran.
  > Hubs ignore this folder. Format for this folder is `yyyyMMddHHmm`.
- `{guid}` is a unique GUID and isn't always present.
  > Hubs ignore this folder. Cost Management doesn't always include this folder. Whether or not it's included depends on the API version used to create the export.
- `{file}` is either a manifest or exported data.
  > Version 0.3 and earlier ignore manifest files and only monitor **\*.csv** files. In a future release, hubs will monitor the manifest.

<br>

## FinOps hubs v0.1

The following steps outline the process for exporting and processing cost data by using FinOps hubs version 0.1:

1. Cost Management exports raw cost details to the **msexports** container.
2. The **msexports_transform** pipeline saves the raw data in parquet format to the **ingestion** container.
3. Power BI reads cost data from the **ingestion** container.

<br>

## Give feedback

Let us know how we're doing with a quick review. We use these reviews to improve and expand FinOps tools and resources.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Give feedback](https://portal.azure.com/#view/HubsExtension/InProductFeedbackBlade/extensionName/FinOpsToolkit/cesQuestion/How%20easy%20or%20hard%20is%20it%20to%20use%20FinOps%20hubs%3F/cvaQuestion/How%20valuable%20are%20FinOps%20hubs%3F/surveyId/FTK/bladeName/Hubs/featureName/DataProcessing)
<!-- prettier-ignore-end -->

If you're looking for something specific, vote for an existing idea or create a new one. Share ideas with others to get more votes. We focus on ideas with the most votes.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Vote on or suggest ideas](https://github.com/microsoft/finops-toolkit/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22Tool%3A%20FinOps%20hubs%22%20sort%3Areactions-%2B1-desc)
<!-- prettier-ignore-end -->

<br>

## Related content

- [Deploy FinOps hubs](finops-hubs-overview.md#create-a-new-hub)
- [Learn more](finops-hubs-overview.md#why-finops-hubs)

<br>
