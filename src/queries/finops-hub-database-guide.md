# FinOps hubs database schema

This document provides a comprehensive overview of how to query and analyze data in the FinOps hubs database, including schema details for all major tables and functions.

---

## Table of contents

- [FinOps hubs database schema](#finops-hubs-database-schema)
  - [Table of contents](#table-of-contents)
  - [Getting started](#getting-started)
    - [Key benefits](#key-benefits)
    - [What's included](#whats-included)
    - [Prerequisites](#prerequisites)
  - [Overview](#overview)
  - [Query best practices](#query-best-practices)
    - [KQL language rules](#kql-language-rules)
  - [Key enrichment columns](#key-enrichment-columns)
  - [Column relationships](#column-relationships)
    - [Organization](#organization)
    - [Service](#service)
  - [Example queries](#example-queries)
    - [Example query: Cost by billing profile, invoice section, team, product, application](#example-query-cost-by-billing-profile-invoice-section-team-product-application)
    - [Example query: Reservation recommendation breakdown](#example-query-reservation-recommendation-breakdown)
    - [Example query: Quarterly cost by resource group](#example-query-quarterly-cost-by-resource-group)
    - [Example query: Top 5 resource groups by effective cost (last month)](#example-query-top-5-resource-groups-by-effective-cost-last-month)
    - [Example query: Commitment discount utilization pie chart](#example-query-commitment-discount-utilization-pie-chart)
    - [Example query: All available columns](#example-query-all-available-columns)
  - [Table reference](#table-reference)
    - [Costs()](#costs)
    - [Prices()](#prices)
    - [Recommendations()](#recommendations)
    - [Transactions()](#transactions)
  - [Glossary](#glossary)
  - [Change log](#change-log)
  - [References](#references)

---

## Getting started

FinOps hubs are a reliable, trustworthy platform for cost analytics, insights, and optimization—virtual command centers for leaders throughout the organization to report on, monitor, and optimize cost based on their organizational needs. FinOps hubs extend Cost Management to provide a scalable platform for advanced data reporting and analytics, through tools like Power BI and Microsoft Fabric.

---

### Key benefits

1. Report on cost and usage across multiple accounts and subscriptions—even across tenants.
2. Analyze negotiated and commitment discount savings for EA billing accounts and MCA billing profiles.
3. Run advanced analytical queries and report on year-over-year cost trends in seconds.
4. Ingest data into Microsoft Fabric Real-Time Intelligence (RTI) or Azure Data Explorer (ADX).
5. Full alignment with the [FinOps Open Cost and Usage Specification (FOCUS)](https://learn.microsoft.com/cloud-computing/finops/toolkit/focus/what-is-focus).
6. Expanded support for more clouds, accounts, and scopes (including Azure Government, China, and MOSA subscriptions).
7. Extensible via Data Factory, Data Explorer, Fabric, and Power BI to integrate business or other providers' cost data.
8. Backwards compatibility as future dataset versions add or change columns.
9. Convert exported data to parquet for faster data access.

---

### What's included

The FinOps hub template includes:

- **Azure Data Explorer (Kusto):** Scalable datastore for advanced analytics (optional, but recommended for >$100K spend).
- **Microsoft Fabric Real-Time Intelligence (RTI):** Alternative analytics platform.
- **Storage Account (Data Lake Storage Gen2):** Staging area for data ingestion.
- **Data Factory:** Manages data ingestion and cleanup.
- **Key Vault:** Stores Data Factory system managed identity credentials.

Once deployed, you can query data directly using KQL, visualize data using Data Explorer dashboards, Fabric RTI dashboards, or Power BI reports, or connect to the database/storage from your own tools.

---

### Prerequisites

- Access to the Azure Data Explorer cluster hosting the Hub database.
- Appropriate permissions (read access).
- Familiarity with Kusto Query Language (KQL).

You can run queries in:

- Azure Data Explorer Web UI
- Azure Monitor Workbooks
- Azure Synapse Studio

For deployment details, see the [FinOps hub deployment tutorial](https://learn.microsoft.com/cloud-computing/finops/toolkit/hubs/deploy).

---

## Overview

The FinOps hubs database is designed to support advanced cost and usage analytics for cloud FinOps (financial devops). It provides normalized, enriched data and a set of analytic functions to help you optimize, allocate, and report on cloud spend.

---

## Query Best Practices

- **Prefer scenario-specific aggregate queries first:**
  Use the query catalog to find the narrowest query that answers the question. Use [`costs-enriched-base`](./catalog/costs-enriched-base.kql) when you need scoped row-level enrichment or repeated drill-downs.

- **Use KQL (Kusto Query Language):**
  All queries should be written in KQL for compatibility with Azure Data Explorer.

- **Leverage Enrichment Columns:**
  Columns prefixed with `x_` provide additional context and enrichment for FinOps analysis.

### KQL language rules

Apply these rules to every query you write or modify. They mirror the project coding guidelines and come from real correctness bugs fixed across the toolkit ([#2189](https://github.com/microsoft/finops-toolkit/pull/2189), [#2220](https://github.com/microsoft/finops-toolkit/pull/2220), [#2225](https://github.com/microsoft/finops-toolkit/pull/2225)).

#### String matching

- Never wrap a column in `tolower()`/`toupper()` to compare it. KQL's string *matching* operators are case-insensitive by default (`=~`, `has`, `contains`, `startswith`, `in~`); case-sensitive matching is what you opt into via the `_cs` variants and the equality operators `==`/`in`. Write `Col =~ 'value'`, not `tolower(Col) == 'value'`.
- Prefer `has` when the needle is a whole term or a separator-bounded phrase (`ResourceId has '/microsoft.capacity/reservationorders/'`) — it uses the term index and matches an exact substring whose edges fall on term boundaries (so separators inside the needle must match the data exactly). Use `contains` only when the needle can be fused inside a larger token (`ConsumedUnit contains 'MB'` also matches `Mbps`).
- Collapse operator chains: `Col in~ ('a', 'b')` instead of repeated `=~` with `or`; `has_any`/`has_all` instead of `has` chains.

#### Joins and lookups

- Never write a bare `| join` — always state `kind=` explicitly. The default flavor is `innerunique`, which deduplicates the *left* side on the join key and silently drops rows.
- To enrich cost rows from a small reference table, use `lookup kind=leftouter` instead of `join kind=leftouter`. It broadcasts the small side and emits no duplicated key columns.
- Neither `join` nor `lookup` deduplicates the right side — a reference table with more than one row per key multiplies your fact rows. Guarantee one row per key with `summarize take_any(Col1), take_any(Col2) by Key` (`distinct` over multiple columns does *not* guarantee this).
- For exclusions ("rows with no match"), use `join kind=leftanti` — not `kind=leftouter` + `where isempty(...)`, which inflates counts when the right side has duplicate keys.
- For two-period comparisons, `join kind=fullouter` is correct, but coalesce the key columns afterwards (`| extend Key = coalesce(Key, Key1) | project-away Key1`) or right-only rows render with empty keys.
- For grand totals and percent-of-total, compute the total once with `let Total = toscalar(...)` instead of joining an aggregate subquery onto every row.

**Azure Resource Graph is different.** If you are writing ARG queries (resource inventory via `az graph query` — not the hub database), the bare-join `innerunique` trap is the same, but ARG supports *no* `lookup` and no semi/anti join flavors, and documents a limit of 3 `join`/`union` operations combined per query (enforcement has been observed to be lax, but don't design queries that rely on more). Exclusions in ARG must use the `join kind=leftouter` + `where isempty(...)` emulation with a key-unique right side.

---

## Key Enrichment Columns

Columns prefixed with `x_` are toolkit enrichments. Some of the most useful are:

| Column Name                 | Description                                                                      |
| --------------------------- | -------------------------------------------------------------------------------- |
| x_ChargeMonth               | Normalized month for charge period                                               |
| x_ConsumedCoreHours         | Total core hours consumed (for VMs)                                              |
| x_CommitmentDiscountSavings | Realized savings from commitment discounts (actual savings applied to your bill) |
| x_TotalSavings              | Realized total savings (negotiated + commitment, as actually applied)            |
| x_ResourceGroupName         | Resource group name (parsed from ResourceId)                                     |

---

## Column relationships

The table reference below defines each column on its own. This section covers how they nest, which
is what a drill-down needs.

### Organization

A strict tree. Each level partitions the one above it, so drilling down in this order is safe:

```
BillingAccountName -> SubAccountName -> x_ResourceGroupName -> ResourceName
```

The first three levels are identity columns. `ResourceName` is a display name: two resources of
different types can carry the same name in one resource group, and the same name recurs across
subscriptions. Keep it as the label, but group a resource-level breakdown by `ResourceId`, which is
globally unique.

### Service

Two **parallel** classifications, not one tree:

```
FOCUS:  ServiceCategory -> ServiceSubcategory -> ServiceName
Azure:  x_SkuMeterCategory -> x_SkuMeterSubcategory -> SkuMeter
```

The Azure meter chain does not sit underneath the FOCUS chain. A single meter category can appear
under several service categories, so drilling from `ServiceCategory` into `x_SkuMeterCategory` does
not partition the category, and a meter category's total is not a subset of any one service
category.

To see this on your own data:

```kusto
Costs()
| where ChargePeriodStart >= startofmonth(ago(30d))
| where isnotempty(x_SkuMeterCategory) and isnotempty(ServiceCategory)
| summarize ServiceCategories = dcount(ServiceCategory) by x_SkuMeterCategory
| where ServiceCategories > 1
| order by ServiceCategories desc
```

Pick one chain and stay on it within a single breakdown. When a question spans both, say which one
the numbers came from.

`x_SkuMeterCategory` is usually the more actionable axis for a cost breakdown; `ServiceCategory` is
the coarser one and the one that is portable across providers.

> **Note:**
> `ServiceSubcategory` and `SkuMeter` are FOCUS 1.2 columns, but rows from older exports are not
> simply blank. `Costs()` backfills both on the pre-1.2 path: `SkuMeter` is renamed from
> `x_SkuMeterName`, and `ServiceSubcategory` is looked up from the `Services` reference table on
> `x_ResourceType`. Treat them as sparse rather than universally empty — `SkuMeter` is empty only
> where the legacy meter name was, and `ServiceSubcategory` is empty wherever `x_ResourceType` has
> no match, which covers purchases and other non-resource charges. Either way an empty level is a
> gap in coverage, not a category, so measure it before grouping by it:
>
> ```kusto
> Costs()
> | where ChargePeriodStart >= startofmonth(ago(30d))
> | summarize Cost = sum(EffectiveCost) by IsPopulated = isnotempty(ServiceSubcategory)
> ```

---

## Example queries

---

### Example query: Cost by billing profile, invoice section, team, product, application

This example demonstrates how to report costs using the full financial hierarchy: **Billing Profile → Invoice Section → Team → Product → Application**. The last three levels are derived from resource tags. This query uses the `Costs()` table and the recommended enrichment columns.

```kusto
let numberOfMonths = 1; // Set to desired reporting period
let GrandTotal = toscalar(
    Costs()
    | where ChargePeriodStart >= monthsago(numberOfMonths)
    | summarize sum(EffectiveCost)
);
Costs()
| where ChargePeriodStart >= monthsago(numberOfMonths)
| extend Team = tostring(Tags['team']), Product = tostring(Tags['product']), Application = tostring(Tags['application'])
| summarize TotalCost = sum(EffectiveCost)
    by x_BillingProfileName, x_InvoiceSectionName, Team, Product, Application
| extend PercentOfTotal = 100.0 * TotalCost / GrandTotal
| project x_BillingProfileName, x_InvoiceSectionName, Team, Product, Application, TotalCost, PercentOfTotal
| order by TotalCost desc
```

**Column mapping:**

- **Billing Profile:** `x_BillingProfileName` or `x_BillingProfileId`
- **Invoice Section:** `x_InvoiceSectionName` or `x_InvoiceSectionId`
- **Team:** `Tags['team']`
- **Product:** `Tags['product']`
- **Application:** `Tags['application']`

> **Note:** Ensure all resources are consistently tagged. Missing tags will appear as blank values.

---

### Example query: Reservation recommendation breakdown

Shows how to analyze reservation recommendations for cost savings including break-even points.

```kusto
Recommendations()
| where x_SourceProvider == 'Microsoft' and x_SourceType == 'ReservationRecommendations'
| extend RegionId = tostring(x_RecommendationDetails.RegionId)
| extend RegionName = tostring(x_RecommendationDetails.RegionName)
| extend x_CommitmentDiscountSavings = x_EffectiveCostBefore - x_EffectiveCostAfter
| extend x_CommitmentDiscountScope = tostring(x_RecommendationDetails.CommitmentDiscountScope)
| extend x_CommitmentDiscountNormalizedSize  = tostring(x_RecommendationDetails.CommitmentDiscountNormalizedSize)
| extend x_SkuTerm = toint(x_RecommendationDetails.SkuTerm)
| extend x_SkuMeterId = tostring(x_RecommendationDetails.SkuMeterId)
| summarize arg_max(x_RecommendationDate, *) by  x_CommitmentDiscountNormalizedSize, x_SkuMeterId, x_SkuTerm, RegionId,tostring(x_RecommendationDetails.CommitmentDiscountNormalizedGroup)
| extend x_BreakEvenMonths = x_EffectiveCostAfter * x_SkuTerm / x_EffectiveCostBefore
| extend x_BreakEvenDate = startofday(now()) + 1d + toint(x_BreakEvenMonths * 30.437) * 1d
| project
    RegionId,
    RegionName = iff(isempty(RegionName), RegionId, RegionName),
    x_BreakEvenDate,
    x_BreakEvenMonths,
    x_CommitmentDiscountKey             = strcat(x_CommitmentDiscountNormalizedSize, x_SkuMeterId),
    x_CommitmentDiscountNormalizedGroup = tostring(x_RecommendationDetails.CommitmentDiscountNormalizedGroup),
    x_CommitmentDiscountNormalizedRatio = tostring(x_RecommendationDetails.CommitmentDiscountNormalizedRatio),
    x_CommitmentDiscountNormalizedSize,
    x_CommitmentDiscountPercent         = 1.0 * x_CommitmentDiscountSavings / x_EffectiveCostBefore * 100,
    x_CommitmentDiscountResourceType = tostring(x_RecommendationDetails.CommitmentDiscountResourceType),
    x_CommitmentDiscountSavings,
    x_CommitmentDiscountSavingsDailyRate = x_CommitmentDiscountSavings / (x_SkuTerm - x_BreakEvenMonths) / (365/12),
    x_CommitmentDiscountScope = case(
        x_CommitmentDiscountScope == 'Single', 'Subscription',
        x_CommitmentDiscountScope
    ),
    x_EffectiveCostAfter,
    x_EffectiveCostBefore,
    x_LookbackPeriodLabel = replace_regex(tostring(x_RecommendationDetails.LookbackPeriodDuration), 'P([0-9]+)D', @'\1 days'),
    x_RecommendationDate,
    x_RecommendedQuantity           = toreal(x_RecommendationDetails.RecommendedQuantity),
    x_RecommendedQuantityNormalized = toreal(x_RecommendationDetails.RecommendedQuantityNormalized),
    x_SkuMeterId,
    x_SkuTerm,
    x_SkuTermLabel = case(x_SkuTerm > 0 and x_SkuTerm < 12, strcat(x_SkuTerm, ' month', iff(x_SkuTerm != 1, 's', '')), x_SkuTerm >= 12, strcat(x_SkuTerm / 12, ' year', iff(x_SkuTerm != 12, 's', '')), tostring(x_RecommendationDetails.SkuTermText))
```

---

### Example query: Quarterly cost by resource group

```kusto
let numberOfMonths = 3;  // Look back 3 months for a quarterly report
Costs()
| where ChargePeriodStart >= monthsago(numberOfMonths)
| as filteredCosts
| extend x_ChargeMonth = startofmonth(ChargePeriodStart)
// ... (include all enrichment logic from the base query)
| summarize TotalEffectiveCost = sum(EffectiveCost) by x_ResourceGroupName, x_ChargeMonth
| order by x_ChargeMonth desc, TotalEffectiveCost desc
```

---

### Example query: Top 5 resource groups by effective cost (last month)

```kusto
let numberOfMonths = 1;
Costs()
| where ChargePeriodStart >= monthsago(numberOfMonths)
| summarize TotalEffectiveCost = sum(EffectiveCost) by x_ResourceGroupName
| top 5 by TotalEffectiveCost desc
```

---

### Example query: Commitment discount utilization pie chart

```kusto
let numberOfMonths = 1;
let base = Costs()
| where ChargePeriodStart >= monthsago(numberOfMonths)
| extend x_SkuCoreCount = toint(coalesce(x_SkuDetails.VCPUs, x_SkuDetails.vCores, ''))
| extend x_ConsumedCoreHours = iff(isnotempty(x_SkuCoreCount), x_SkuCoreCount * ConsumedQuantity, toreal(''));
let total = base | summarize Total=toreal(sum(x_ConsumedCoreHours));
base
| summarize TotalConsumedCoreHours = toreal(sum(x_ConsumedCoreHours)) by CommitmentDiscountType
| extend CommitmentDiscountType = iff(isempty(CommitmentDiscountType), 'On Demand', CommitmentDiscountType)
| extend PercentOfTotal = 100.0 * TotalConsumedCoreHours / toscalar(total)
| project CommitmentDiscountType, TotalConsumedCoreHours=todouble(TotalConsumedCoreHours), PercentOfTotal=todouble(PercentOfTotal)
| order by PercentOfTotal desc
| render piechart
```

---

### Example query: All available columns

```kusto
let numberOfMonths = 1;  // Number of months to look back.  Set numberOfMonths = 3 for a quarterly report
Costs()
//
// Apply summarization settings
| where ChargePeriodStart >= monthsago(numberOfMonths)
| as filteredCosts
| extend x_ChargeMonth = startofmonth(ChargePeriodStart)
//
//| extend x_SkuVMProperties = tostring(x_SkuDetails.VMProperties)
| extend x_CapacityReservationId = tostring(x_SkuDetails.VMCapacityReservationId)
//
// Hybrid Benefit
| extend tmp_SQLAHB = tolower(x_SkuDetails.AHB)
| extend tmp_IsVMUsage  = x_SkuMeterCategory in ('Virtual Machines', 'Virtual Machine Licenses') and ChargeCategory == 'Usage'
| extend x_SkuCoreCount = toint(coalesce(x_SkuDetails.VCPUs, x_SkuDetails.vCores, ''))
| extend x_SkuUsageType = tostring(x_SkuDetails.UsageType)
| extend x_SkuImageType = tostring(x_SkuDetails.ImageType)
| extend x_SkuType      = tostring(x_SkuDetails.ServiceType)
| extend x_ConsumedCoreHours = iff(isnotempty(x_SkuCoreCount), x_SkuCoreCount * ConsumedQuantity, toreal(''))
| extend x_SkuLicenseStatus = case(
    ChargeCategory != 'Usage', '',
    (x_SkuMeterCategory in ('Virtual Machines', 'Virtual Machine Licenses') and x_SkuMeterSubcategory contains 'Windows') or tmp_SQLAHB == 'false', 'Not Enabled',
    x_SkuDetails.ImageType contains 'Windows Server BYOL' or tmp_SQLAHB == 'true' or x_SkuMeterSubcategory == 'SQL Server Azure Hybrid Benefit', 'Enabled',
    ''
)
| extend x_SkuLicenseType = case(
    ChargeCategory != 'Usage', '',
    x_SkuMeterCategory in ('Virtual Machines', 'Virtual Machine Licenses') and (x_SkuMeterSubcategory contains 'Windows' or x_SkuDetails.ImageType contains 'Windows Server BYOL'), 'Windows Server',
    isnotempty(tmp_SQLAHB) or x_SkuMeterSubcategory == 'SQL Server Azure Hybrid Benefit', 'SQL Server',
    ''
)
| extend x_SkuLicenseQuantity = case(
    isempty(x_SkuCoreCount), toint(''),
    x_SkuCoreCount <= 8, 8,
    x_SkuCoreCount <= 16, 16,
    x_SkuCoreCount == 20, 24,
    x_SkuCoreCount > 20, x_SkuCoreCount,
    toint('')
)
| extend x_SkuLicenseUnit = iff(isnotempty(x_SkuLicenseQuantity), 'Cores', '')
| extend x_SkuLicenseUnusedQuantity = x_SkuLicenseQuantity - x_SkuCoreCount
//
| extend x_CommitmentDiscountKey = iff(tmp_IsVMUsage and isnotempty(x_SkuDetails.ServiceType), strcat(x_SkuDetails.ServiceType, x_SkuMeterId), '')
| extend x_CommitmentDiscountUtilizationPotential = case(
    ChargeCategory == 'Purchase', real(0),
    ProviderName == 'Microsoft' and isnotempty(CommitmentDiscountCategory), EffectiveCost,
    CommitmentDiscountCategory == 'Usage', ConsumedQuantity,
    CommitmentDiscountCategory == 'Spend', EffectiveCost,
    real(0)
)
| extend x_CommitmentDiscountUtilizationAmount = iff(CommitmentDiscountStatus == 'Used', x_CommitmentDiscountUtilizationPotential, real(0))
| extend x_SkuTermLabel = case(isempty(x_SkuTerm) or x_SkuTerm <= 0, '', x_SkuTerm < 12, strcat(x_SkuTerm, ' month', iff(x_SkuTerm != 1, 's', '')), strcat(x_SkuTerm / 12, ' year', iff(x_SkuTerm != 12, 's', '')))
//
// CSP partners
// x_PartnerBilledCredit = iff(x_PartnerCreditApplied, BilledCost * x_PartnerCreditRate, todouble(0))
// x_PartnerEffectiveCredit = iff(x_PartnerCreditApplied, EffectiveCost * x_PartnerCreditRate, todouble(0))
//
// Savings
| extend x_AmortizationCategory = case(
    ChargeCategory == 'Purchase' and isnotempty(CommitmentDiscountCategory), 'Principal',
    isnotempty(CommitmentDiscountCategory), 'Amortized Charge',
    ''
)
| extend x_CommitmentDiscountSavings = iff(ContractedCost == 0,      real(0), ContractedCost - EffectiveCost)
| extend x_NegotiatedDiscountSavings = iff(ListCost == 0,            real(0), ListCost - ContractedCost)
| extend x_TotalSavings              = iff(ListCost == 0,            real(0), ListCost - EffectiveCost)
| extend x_CommitmentDiscountPercent = iff(ContractedUnitPrice == 0, real(0), (ContractedUnitPrice - x_EffectiveUnitPrice) / ContractedUnitPrice)
| extend x_NegotiatedDiscountPercent = iff(ListUnitPrice == 0,       real(0), (ListUnitPrice - ContractedUnitPrice) / ListUnitPrice)
| extend x_TotalDiscountPercent      = iff(ListUnitPrice == 0,       real(0), (ListUnitPrice - x_EffectiveUnitPrice) / ListUnitPrice)
//
// Toolkit
| extend x_ToolkitTool = tostring(Tags['ftk-tool'])
| extend x_ToolkitVersion = tostring(Tags['ftk-version'])
| extend tmp_ResourceParent = database('Ingestion').parse_resourceid(Tags['cm-resource-parent'])
| extend x_ResourceParentId = tostring(tmp_ResourceParent.ResourceId)
| extend x_ResourceParentName = tostring(tmp_ResourceParent.ResourceName)
| extend x_ResourceParentType = tostring(tmp_ResourceParent.ResourceType)
//
// TODO: Only add differentiators when the name is not unique
| extend CommitmentDiscountNameUnique = iff(isempty(CommitmentDiscountId), '', strcat(CommitmentDiscountName, ' (', CommitmentDiscountType, ')'))
| extend ResourceNameUnique           = iff(isempty(ResourceId),           '', strcat(ResourceName,           ' (', ResourceType, ')'))
| extend x_ResourceGroupNameUnique    = iff(isempty(x_ResourceGroupName),  '', strcat(x_ResourceGroupName,    ' (', SubAccountName, ')'))
| extend SubAccountNameUnique         = iff(isempty(SubAccountId),         '', strcat(SubAccountName,         ' (', split(SubAccountId, '/')[3], ')'))
//
// Explain why cost is 0
| extend x_FreeReason = case(
    BilledCost != 0.0 or EffectiveCost != 0.0, '',
    PricingCategory == 'Committed', strcat('Unknown ', CommitmentDiscountStatus, ' Commitment'),
    x_BilledUnitPrice == 0.0 and x_EffectiveUnitPrice == 0.0 and ContractedUnitPrice == 0.0 and ListUnitPrice == 0.0 and isempty(CommitmentDiscountType), case(
        x_SkuDescription contains 'Trial', 'Trial',
        x_SkuDescription contains 'Preview', 'Preview',
        'Other'
    ),
    x_BilledUnitPrice > 0.0 or x_EffectiveUnitPrice > 0.0, case(
        PricingQuantity > 0.0, 'Low Usage',
        PricingQuantity == 0.0, 'No Usage',
        'Unknown Negative Quantity'
    ),
    'Unknown'
)
//
| project-away tmp_SQLAHB, tmp_IsVMUsage, tmp_ResourceParent
```

---

## Table reference

> **Note:**
> All columns prefixed with `x_` are toolkit enrichment columns, providing additional context for FinOps analysis.

> **Numeric column types — live Hub behavior:**
> Columns documented below as `real` are exposed by the live Hub as `real` (a 64-bit floating-point type, equivalent to KQL `double` / .NET `System.Double`). Earlier versions of this guide listed numeric columns as `decimal`, but the deployed Hub schemas across `Costs()`, `Prices()`, and `Recommendations()` use `real`. When writing literal numeric defaults in KQL queries (for example the `false`-branch of an `iff(...)` aggregate), use `real(0)` — not `decimal(0)` — to avoid `SEM0019` arithmetic type-mismatch errors.

Below are the column definitions for the main analytic tables in the FinOps hubs database. These definitions are based on Microsoft Learn, FinOps best practices, and common cloud cost management terminology.

---

### Costs()

The following table lists the columns produced in the `All available columns` query.

| Column Name                               | Data Type  | Description                                                                                                                                                                             |
| ----------------------------------------- | ---------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| AvailabilityZone                          | string     | Availability zone of the resource, if applicable.                                                                                                                                       |
| BilledCost                                | real       | The cost billed for the resource or usage.                                                                                                                                              |
| BillingAccountId                          | string     | Unique identifier for the billing account.                                                                                                                                              |
| BillingAccountName                        | string     | Name of the billing account.                                                                                                                                                            |
| BillingAccountType                        | string     | Type of billing account (e.g., EA, MCA).                                                                                                                                                |
| BillingCurrency                           | string     | Currency used for billing.                                                                                                                                                              |
| BillingPeriodEnd                          | datetime   | End date of the billing period.                                                                                                                                                         |
| BillingPeriodStart                        | datetime   | Start date of the billing period.                                                                                                                                                       |
| CapacityReservationId                     | string     | Unique identifier of the on-demand capacity reservation, if applicable. Not related to commitment discounts. Only available for virtual machines.                                       |
| CapacityReservationStatus                 | string     | Indicates whether the `CapacityReservationId` was used or not for this charge, if applicable. Extracted from `x_SkuDetails` or `SkuPriceDetails` when not provided by Cost Management.  |
| ChargeCategory                            | string     | Category of the charge (e.g., Usage, Purchase).                                                                                                                                         |
| ChargeClass                               | string     | Class of the charge (e.g., Service, Tax).                                                                                                                                               |
| ChargeDescription                         | string     | Description of the charge.                                                                                                                                                              |
| ChargeFrequency                           | string     | Frequency of the charge (e.g., Monthly, One-time).                                                                                                                                      |
| ChargePeriodEnd                           | datetime   | End date of the charge period.                                                                                                                                                          |
| ChargePeriodStart                         | datetime   | Start date of the charge period.                                                                                                                                                        |
| CommitmentDiscountCategory                | string     | Type of commitment discount (e.g., Reserved Instance, Savings Plan).                                                                                                                    |
| CommitmentDiscountId                      | string     | Unique identifier for the commitment discount.                                                                                                                                          |
| CommitmentDiscountName                    | string     | Name of the commitment discount.                                                                                                                                                        |
| CommitmentDiscountNameUnique              | string     | Unique name for the commitment discount.                                                                                                                                                |
| CommitmentDiscountQuantity                | real       | Amount of a commitment discount purchased or accounted for in commitment-discount-related rows, denominated in `CommitmentDiscountUnit`. Derived when not provided by Cost Management.  |
| CommitmentDiscountStatus                  | string     | Status of the commitment discount (e.g., Used, Unused).                                                                                                                                 |
| CommitmentDiscountType                    | string     | The specific type of discount (e.g., RI, SP).                                                                                                                                           |
| CommitmentDiscountUnit                    | string     | Provider-specified measurement unit indicating how a provider measures the CommitmentDiscountQuantity of a commitment discount. Derived when not provided by Cost Management.           |
| ConsumedQuantity                          | real       | Amount of resource usage consumed.                                                                                                                                                      |
| ConsumedUnit                              | string     | Unit of measure for consumed quantity.                                                                                                                                                  |
| ContractedCost                            | real       | Negotiated cost for the resource or usage.                                                                                                                                              |
| ContractedUnitPrice                       | real       | Negotiated unit price for the resource.                                                                                                                                                 |
| EffectiveCost                             | real       | Actual cost after all discounts and credits.                                                                                                                                            |
| InvoiceId                                 | string     | Unique identifier for the invoice the charge is included in. Only available for closed months after the invoice is published. Renamed from x_InvoiceId in hubs v12.                     |
| InvoiceIssuerName                         | string     | Name of the invoice issuer.                                                                                                                                                             |
| ListCost                                  | real       | List (retail) cost for the resource or usage.                                                                                                                                           |
| ListUnitPrice                             | real       | List (retail) unit price for the resource.                                                                                                                                              |
| PricingCategory                           | string     | Category of pricing (e.g., Standard, Spot).                                                                                                                                             |
| PricingCurrency                           | string     | Currency code used for internal pricing. Renamed from x_PricingCurrency in hubs v12.                                                                                                    |
| PricingQuantity                           | real       | Quantity used for pricing.                                                                                                                                                              |
| PricingUnit                               | string     | Unit of measure for pricing.                                                                                                                                                            |
| ProviderName                              | string     | Name of the cloud provider.                                                                                                                                                             |
| PublisherName                             | string     | Name of the publisher.                                                                                                                                                                  |
| RegionId                                  | string     | Identifier for the region.                                                                                                                                                              |
| RegionName                                | string     | Name of the region.                                                                                                                                                                     |
| ResourceId                                | string     | Unique identifier for the resource.                                                                                                                                                     |
| ResourceName                              | string     | Name of the resource.                                                                                                                                                                   |
| ResourceNameUnique                        | string     | Unique name for the resource.                                                                                                                                                           |
| ResourceType                              | string     | Type of resource (e.g., Virtual Machine, SQL Database).                                                                                                                                 |
| ServiceCategory                           | string     | High-level service category (e.g., Compute, Storage).                                                                                                                                   |
| ServiceName                               | string     | Name of the Azure service.                                                                                                                                                              |
| ServiceSubcategory                        | string     | Secondary classification of the ServiceCategory for a service based on its core function.                                                                                               |
| SkuId                                     | string     | Unique identifier for the SKU.                                                                                                                                                          |
| SkuMeter                                  | string     | Name of the usage meter. Not applicable for purchases. Renamed from x_SkuMeterName in hubs v12.                                                                                         |
| SkuPriceDetails                           | dynamic    | A set of properties of a SkuPriceId which are meaningful and common to all instances of that SkuPriceId. This column is formatted as a JSON object.                                     |
| SkuPriceId                                | string     | Unique identifier for the SKU price.                                                                                                                                                    |
| SubAccountId                              | string     | Identifier for the sub-account or subscription.                                                                                                                                         |
| SubAccountName                            | string     | Name of the sub-account or subscription.                                                                                                                                                |
| SubAccountNameUnique                      | string     | Unique name for the sub-account.                                                                                                                                                        |
| SubAccountType                            | string     | Type of sub-account.                                                                                                                                                                    |
| Tags                                      | dynamic    | Resource tags as a dynamic object.                                                                                                                                                      |
| x_AccountId                               | string     | Enriched account identifier.                                                                                                                                                            |
| x_AccountName                             | string     | Enriched account name.                                                                                                                                                                  |
| x_AccountOwnerId                          | string     | Owner ID for the account.                                                                                                                                                               |
| x_AmortizationCategory                    | string     | Amortization category (e.g., Principal, Amortized Charge).                                                                                                                              |
| x_AmortizationClass                       | string     | "Amortized Charge" or "Principal".                                                                                                                                                      |
| x_BilledCostInUsd                         | real       | Billed cost converted to USD.                                                                                                                                                           |
| x_BilledUnitPrice                         | real       | Billed unit price.                                                                                                                                                                      |
| x_BillingAccountAgreement                 | string     | Billing agreement reference.                                                                                                                                                            |
| x_BillingAccountId                        | string     | Enriched billing account ID.                                                                                                                                                            |
| x_BillingAccountName                      | string     | Enriched billing account name.                                                                                                                                                          |
| x_BillingExchangeRate                     | real       | Exchange rate used for billing.                                                                                                                                                         |
| x_BillingExchangeRateDate                 | datetime   | Date of the exchange rate.                                                                                                                                                              |
| x_BillingItemCode                         | string     | Internal billing line item code.                                                                                                                                                        |
| x_BillingItemName                         | string     | Internal billing line item name.                                                                                                                                                        |
| x_BillingProfileId                        | string     | Billing profile identifier.                                                                                                                                                             |
| x_BillingProfileName                      | string     | Name of the billing profile.                                                                                                                                                            |
| x_CapacityReservationId                   | string     | Capacity reservation identifier.                                                                                                                                                        |
| x_ChargeId                                | string     | Unique identifier for the charge.                                                                                                                                                       |
| x_ChargeMonth                             | datetime   | Normalized month for charge period.                                                                                                                                                     |
| x_CommitmentDiscountKey                   | string     | Key for commitment discount utilization.                                                                                                                                                |
| x_CommitmentDiscountNormalizedRatio       | real       | Normalization factor across VM sizes.                                                                                                                                                   |
| x_CommitmentDiscountPercent               | real       | Percent savings from commitment discount.                                                                                                                                               |
| x_CommitmentDiscountSavings               | real       | Realized savings from commitment discounts (actual savings applied to your bill).                                                                                                       |
| x_CommitmentDiscountSpendEligibility      | string     | Whether the SKU is eligible for a spend-based commitment discount (savings plan). Values are `Eligible` and `Not Eligible`. Empty on every row in `Costs()`; read it from `Prices()`.   |
| x_CommitmentDiscountUsageEligibility      | string     | Whether the SKU is eligible for a usage-based commitment discount (reservation). Values are `Eligible` and `Not Eligible`. Empty on every row in `Costs()`; read it from `Prices()`.    |
| x_CommitmentDiscountUtilizationAmount     | real       | Actual utilization amount for commitment discount.                                                                                                                                      |
| x_CommitmentDiscountUtilizationPotential  | real       | Potential utilization for commitment discount.                                                                                                                                          |
| x_CommodityCode                           | string     | Internal commodity code.                                                                                                                                                                |
| x_CommodityName                           | string     | Internal commodity name.                                                                                                                                                                |
| x_ComponentName                           | string     | Sub-resource component name.                                                                                                                                                            |
| x_ComponentType                           | string     | Sub-resource component type.                                                                                                                                                            |
| x_ConsumedCoreHours                       | real       | Total core hours consumed.                                                                                                                                                              |
| x_ContractedCostInUsd                     | real       | Contracted cost converted to USD.                                                                                                                                                       |
| x_CostAllocationRuleName                  | string     | Name of the cost allocation rule.                                                                                                                                                       |
| x_CostCategories                          | dynamic    | Cost categories as a dynamic object.                                                                                                                                                    |
| x_CostCenter                              | string     | Cost center for the transaction.                                                                                                                                                        |
| x_CostType                                | string     | Type of cost (e.g., Amortized, Principal).                                                                                                                                              |
| x_Credits                                 | dynamic    | Credits applied as a dynamic object.                                                                                                                                                    |
| x_CurrencyConversionRate                  | real       | Currency conversion rate used.                                                                                                                                                          |
| x_CustomerId                              | string     | Customer identifier.                                                                                                                                                                    |
| x_CustomerName                            | string     | Name of the customer.                                                                                                                                                                   |
| x_Discount                                | dynamic    | Discount details as a dynamic object.                                                                                                                                                   |
| x_EffectiveCostInUsd                      | real       | Effective cost converted to USD.                                                                                                                                                        |
| x_EffectiveUnitPrice                      | real       | Final unit price after all discounts.                                                                                                                                                   |
| x_ExportTime                              | datetime   | Time the record was exported.                                                                                                                                                           |
| x_FreeReason                              | string     | Reason why the cost is zero.                                                                                                                                                            |
| x_IngestionTime                           | datetime   | Timestamp when the record was ingested.                                                                                                                                                 |
| x_InstanceID                              | string     | Legacy CM resource ID. Prefer ResourceId.                                                                                                                                               |
| x_InvoiceIssuerId                         | string     | Invoice issuer identifier.                                                                                                                                                              |
| x_InvoiceSectionId                        | string     | Invoice section identifier.                                                                                                                                                             |
| x_InvoiceSectionName                      | string     | Invoice section name.                                                                                                                                                                   |
| x_ListCostInUsd                           | real       | List cost converted to USD.                                                                                                                                                             |
| x_Location                                | string     | Location of the resource.                                                                                                                                                               |
| x_NegotiatedDiscountPercent               | real       | Percent savings from negotiated discount.                                                                                                                                               |
| x_NegotiatedDiscountSavings               | real       | Realized savings from negotiated discounts (actual savings applied to your bill).                                                                                                       |
| x_Operation                               | string     | Operation performed.                                                                                                                                                                    |
| x_OwnerAccountID                          | string     | Account owner for CSP scenarios.                                                                                                                                                        |
| x_PartnerCreditApplied                    | string     | Whether partner credit was applied.                                                                                                                                                     |
| x_PartnerCreditRate                       | string     | Partner credit rate.                                                                                                                                                                    |
| x_PricingBlockSize                        | real       | Block size for pricing.                                                                                                                                                                 |
| x_PricingSubcategory                      | string     | Subcategory for pricing.                                                                                                                                                                |
| x_PricingUnitDescription                  | string     | Description of the pricing unit.                                                                                                                                                        |
| x_Project                                 | string     | Project name or identifier.                                                                                                                                                             |
| x_PublisherCategory                       | string     | Publisher category.                                                                                                                                                                     |
| x_PublisherId                             | string     | Publisher identifier.                                                                                                                                                                   |
| x_ResellerId                              | string     | Reseller identifier.                                                                                                                                                                    |
| x_ResellerName                            | string     | Name of the reseller.                                                                                                                                                                   |
| x_ResourceGroupName                       | string     | Name of the resource group.                                                                                                                                                             |
| x_ResourceGroupNameUnique                 | string     | Unique name for the resource group.                                                                                                                                                     |
| x_ResourceParentId                        | string     | Resource parent identifier.                                                                                                                                                             |
| x_ResourceParentName                      | string     | Resource parent name.                                                                                                                                                                   |
| x_ResourceParentType                      | string     | Resource parent type.                                                                                                                                                                   |
| x_ResourceType                            | string     | Enriched resource type.                                                                                                                                                                 |
| x_ServiceCode                             | string     | Service code.                                                                                                                                                                           |
| x_ServiceId                               | string     | Service identifier.                                                                                                                                                                     |
| x_ServiceModel                            | string     | Deployment model: "IaaS", "PaaS", "SaaS".                                                                                                                                               |
| x_ServicePeriodEnd                        | datetime   | End of the service period.                                                                                                                                                              |
| x_ServicePeriodStart                      | datetime   | Start of the service period.                                                                                                                                                            |
| x_SkuCoreCount                            | int        | Number of cores for the SKU.                                                                                                                                                            |
| x_SkuDescription                          | string     | Description of the SKU.                                                                                                                                                                 |
| x_SkuDetails                              | dynamic    | Details of the SKU as a dynamic object.                                                                                                                                                 |
| x_SkuImageType                            | string     | Image type for the SKU.                                                                                                                                                                 |
| x_SkuInstanceType                         | string     | VM size (e.g. "Standard_E4as_v5").                                                                                                                                                      |
| x_SkuIsCreditEligible                     | bool       | Whether the SKU is credit eligible.                                                                                                                                                     |
| x_SkuLicenseQuantity                      | int        | License quantity for the SKU.                                                                                                                                                           |
| x_SkuLicenseStatus                        | string     | License status for the SKU.                                                                                                                                                             |
| x_SkuLicenseType                          | string     | License type for the SKU.                                                                                                                                                               |
| x_SkuLicenseUnit                          | string     | License unit for the SKU.                                                                                                                                                               |
| x_SkuLicenseUnusedQuantity                | long       | Unused license quantity for the SKU.                                                                                                                                                    |
| x_SkuMeterCategory                        | string     | Meter category for the SKU.                                                                                                                                                             |
| x_SkuMeterId                              | string     | Meter ID for the SKU.                                                                                                                                                                   |
| x_SkuMeterSubcategory                     | string     | Meter subcategory for the SKU.                                                                                                                                                          |
| x_SkuOfferId                              | string     | Offer ID for the SKU.                                                                                                                                                                   |
| x_SkuOperatingSystem                      | string     | OS (e.g. "Windows", "Linux").                                                                                                                                                           |
| x_SkuOrderId                              | string     | Order ID for the SKU.                                                                                                                                                                   |
| x_SkuOrderName                            | string     | Name of the SKU order.                                                                                                                                                                  |
| x_SkuPartNumber                           | string     | Part number for the SKU.                                                                                                                                                                |
| x_SkuPlanName                             | string     | Marketplace plan name.                                                                                                                                                                  |
| x_SkuRegion                               | string     | Region for the SKU.                                                                                                                                                                     |
| x_SkuServiceFamily                        | string     | Service family for the SKU.                                                                                                                                                             |
| x_SkuTerm                                 | int        | Term length for the SKU (months).                                                                                                                                                       |
| x_SkuTermLabel                            | string     | Human-readable label for SKU term.                                                                                                                                                      |
| x_SkuTier                                 | string     | Tier for the SKU (e.g., Standard, Premium).                                                                                                                                             |
| x_SkuType                                 | string     | Service type for the SKU.                                                                                                                                                               |
| x_SkuUsageType                            | string     | Usage type for the SKU.                                                                                                                                                                 |
| x_SourceChanges                           | string     | Source changes or notes.                                                                                                                                                                |
| x_SourceName                              | string     | Name of the data source.                                                                                                                                                                |
| x_SourceProvider                          | string     | Provider of the data source.                                                                                                                                                            |
| x_SourceType                              | string     | Type of data source.                                                                                                                                                                    |
| x_SourceValues                            | dynamic    | Original source values before transformation (JSON).                                                                                                                                    |
| x_SourceVersion                           | string     | Version of the data source.                                                                                                                                                             |
| x_SubproductName                          | string     | Sub-product within the service.                                                                                                                                                         |
| x_ToolkitTool                             | string     | Toolkit tool name.                                                                                                                                                                      |
| x_ToolkitVersion                          | string     | Toolkit version.                                                                                                                                                                        |
| x_TotalDiscountPercent                    | real       | Total percent savings.                                                                                                                                                                  |
| x_TotalSavings                            | real       | Realized total savings (negotiated + commitment, as actually applied).                                                                                                                  |
| x_UsageType                               | string     | Usage type for the resource.                                                                                                                                                            |

> **Note:**
> The savings columns (`x_CommitmentDiscountSavings`, `x_NegotiatedDiscountSavings`, `x_TotalSavings`) represent realized savings—these are the actual discounts and savings that have been applied to your costs, not just potential or theoretical savings.

---

### Prices()

| Column Name                          | Data Type | Description                                     |
| ------------------------------------ | --------- | ----------------------------------------------- |
| BillingAccountId                     | string    | Unique identifier for the billing account.      |
| BillingAccountName                   | string    | Name of the billing account.                    |
| BillingCurrency                      | string    | Currency used for billing.                      |
| ChargeCategory                       | string    | Category of the charge (e.g., Usage, Purchase). |
| CommitmentDiscountCategory           | string    | Type of commitment discount.                    |
| CommitmentDiscountType               | string    | Specific type of discount.                      |
| ContractedUnitPrice                  | real      | Negotiated unit price for the resource.         |
| ListUnitPrice                        | real      | List (retail) unit price for the resource.      |
| PricingCategory                      | string    | Category of pricing (e.g., Standard, Spot).     |
| PricingUnit                          | string    | Unit of measure for pricing (e.g., hours, GB).  |
| SkuId                                | string    | Unique identifier for the SKU.                  |
| SkuPriceId                           | string    | Unique identifier for the SKU price.            |
| SkuPriceIdv2                         | string    | Alternate identifier for the SKU price.         |
| x_BaseUnitPrice                      | real      | Base unit price before discounts.               |
| x_BillingAccountAgreement            | string    | Billing agreement reference.                    |
| x_BillingAccountId                   | string    | Enriched billing account ID.                    |
| x_BillingProfileId                   | string    | Billing profile identifier.                     |
| x_CommitmentDiscountSpendEligibility | string    | Eligibility for spend-based discounts.          |
| x_CommitmentDiscountUsageEligibility | string    | Eligibility for usage-based discounts.          |
| x_ContractedUnitPriceDiscount        | real      | Discount amount from contracted price.          |
| x_ContractedUnitPriceDiscountPercent | real      | Discount percent from contracted price.         |
| x_EffectivePeriodEnd                 | datetime  | End of the effective pricing period.            |
| x_EffectivePeriodStart               | datetime  | Start of the effective pricing period.          |
| x_EffectiveUnitPrice                 | real      | Final unit price after all discounts.           |
| x_EffectiveUnitPriceDiscount         | real      | Discount amount from effective price.           |
| x_EffectiveUnitPriceDiscountPercent  | real      | Discount percent from effective price.          |
| x_IngestionTime                      | datetime  | Timestamp when the record was ingested.         |
| x_PricingBlockSize                   | real      | Block size for pricing (e.g., 1000 units).      |
| x_PricingCurrency                    | string    | Currency for pricing.                           |
| x_PricingSubcategory                 | string    | Subcategory for pricing.                        |
| x_PricingUnitDescription             | string    | Description of the pricing unit.                |
| x_SkuDescription                     | string    | Description of the SKU.                         |
| x_SkuId                              | string    | Enriched SKU ID.                                |
| x_SkuIncludedQuantity                | real      | Quantity included at no extra cost.             |
| x_SkuMeterCategory                   | string    | Meter category for the SKU.                     |
| x_SkuMeterId                         | string    | Meter ID for the SKU.                           |
| x_SkuMeterName                       | string    | Meter name for the SKU.                         |
| x_SkuMeterSubcategory                | string    | Meter subcategory for the SKU.                  |
| x_SkuMeterType                       | string    | Meter type for the SKU.                         |
| x_SkuPriceType                       | string    | Type of price (e.g., retail, negotiated).       |
| x_SkuProductId                       | string    | Product ID for the SKU.                         |
| x_SkuRegion                          | string    | Region for the SKU.                             |
| x_SkuServiceFamily                   | string    | Service family for the SKU.                     |
| x_SkuOfferId                         | string    | Offer ID for the SKU.                           |
| x_SkuPartNumber                      | string    | Part number for the SKU.                        |
| x_SkuTerm                            | int       | Term length for the SKU (months).               |
| x_SkuTier                            | real      | Tier for the SKU (e.g., Standard, Premium).     |
| x_SourceName                         | string    | Name of the data source.                        |
| x_SourceProvider                     | string    | Provider of the data source.                    |
| x_SourceType                         | string    | Type of data source.                            |
| x_SourceVersion                      | string    | Version of the data source.                     |
| x_TotalUnitPriceDiscount             | real      | Total discount amount.                          |
| x_TotalUnitPriceDiscountPercent      | real      | Total discount percent.                         |

---

### Recommendations()

> **Sparsely-populated columns:**
> The `Recommendations()` function is sourced from upstream optimization recommenders (for example, Azure Advisor reservation recommendations). Many string identifier columns below (`ResourceId`, `ResourceName`, `SubAccountId`, `SubAccountName`, `x_RecommendationId`, `x_RecommendationDescription`, `x_ResourceGroupName`) may be empty strings in practice if the source recommender does not surface them. Verify population with `Recommendations() | summarize count() by isnotempty(<column>)` before relying on a column as a join key or filter.

| Column Name                  | Data Type | Description                                                                                                                                                                                                                                                                                                                                                                                                          |
| ---------------------------- | --------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| ProviderName                 | string    | Name of the cloud provider.                                                                                                                                                                                                                                                                                                                                                                                          |
| ResourceId                   | string    | Unique identifier for the resource the recommendation applies to.                                                                                                                                                                                                                                                                                                                                                    |
| ResourceName                 | string    | Display name of the resource.                                                                                                                                                                                                                                                                                                                                                                                        |
| ResourceType                 | string    | Type of the resource (e.g., `virtualmachines`).                                                                                                                                                                                                                                                                                                                                                                      |
| SubAccountId                 | string    | Identifier for the sub-account or subscription.                                                                                                                                                                                                                                                                                                                                                                      |
| SubAccountName               | string    | Display name of the sub-account or subscription.                                                                                                                                                                                                                                                                                                                                                                     |
| x_EffectiveCostAfter         | real      | Projected cost after applying the recommendation.                                                                                                                                                                                                                                                                                                                                                                    |
| x_EffectiveCostBefore        | real      | Cost before applying the recommendation.                                                                                                                                                                                                                                                                                                                                                                             |
| x_EffectiveCostSavings       | real      | Estimated cost savings from the recommendation.                                                                                                                                                                                                                                                                                                                                                                      |
| x_IngestionTime              | datetime  | Timestamp when the record was ingested. Always populated.                                                                                                                                                                                                                                                                                                                                                            |
| x_RecommendationCategory     | string    | Category of the recommendation (e.g., `ReservationRecommendations`, `SavingsPlanRecommendations`).                                                                                                                                                                                                                                                                                                                   |
| x_RecommendationDate         | datetime  | Date the recommendation was generated by the source recommender. **Commonly null in live Hubs** — the upstream recommender may not stamp this field. Do not filter `Recommendations()` by `x_RecommendationDate` with a date-window predicate (e.g., `where x_RecommendationDate >= startDate`) — KQL `null >= datetime(…)` evaluates false, silently dropping every row. Use `x_IngestionTime` as the time anchor. |
| x_RecommendationDescription  | string    | Human-readable description of the recommendation.                                                                                                                                                                                                                                                                                                                                                                    |
| x_RecommendationDetails      | dynamic   | Structured details of the recommendation (dynamic object — shape varies by category).                                                                                                                                                                                                                                                                                                                                |
| x_RecommendationId           | string    | Unique identifier for the recommendation.                                                                                                                                                                                                                                                                                                                                                                            |
| x_ResourceGroupName          | string    | Resource group containing the resource (Azure only).                                                                                                                                                                                                                                                                                                                                                                 |
| x_SourceName                 | string    | Name of the data source.                                                                                                                                                                                                                                                                                                                                                                                             |
| x_SourceProvider             | string    | Provider of the data source.                                                                                                                                                                                                                                                                                                                                                                                         |
| x_SourceType                 | string    | Type of data source.                                                                                                                                                                                                                                                                                                                                                                                                 |
| x_SourceVersion              | string    | Version of the data source.                                                                                                                                                                                                                                                                                                                                                                                          |


#### Recommendation sources

Filter `Recommendations()` by `x_SourceType` before you aggregate. The shape of `x_RecommendationDetails` depends on the source.

| x_SourceType                 | Source                                                                                     | Key `x_RecommendationDetails` properties                                                                                                                                                       |
| ---------------------------- | ------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `ReservationRecommendations` | Reservation recommendations from Cost Management exports.                                  | `CommitmentDiscountScope`, `CommitmentDiscountNormalizedSize`, `RegionId`, `RegionName`, `SkuTerm`, `SkuMeterId`                                                                               |
| `SavingsPlanRecommendations` | Savings plan purchase recommendations from the Benefit Recommendations API (`2025-03-01`). | `CommitmentAmount`, `CommitmentGranularity`, `CommitmentDiscountScope`, `SkuName`, `SkuTerm`, `LookbackPeriodDuration`, `CurrencyCode`, `AllRecommendationDetails`, `UsageCharges`, `UsageGrain` |

Savings plan recommendations are optional (`enableSavingsPlanRecommendations`). For them:

- `ResourceId` is the scope the recommendation was requested for, like an EA billing account or a subscription. `SubAccountId` is only set for single-scope recommendations.
- `x_RecommendationDate` is set to the last usage date in the lookback period.
- Costs and savings cover the lookback period (`TotalHours` hours), not a month.
- Each lookback period and term is a separate recommendation for the same usage. Filter to one, for example `toint(x_RecommendationDetails.SkuTerm) == 36 and tostring(x_RecommendationDetails.LookbackPeriodDuration) == 'P30D'`, and group by `CurrencyCode`.
- Reservation and savings plan recommendations can cover the same usage. Don't add their savings.

---

### Transactions()

| Column Name                  | Data Type | Description                                        |
| ---------------------------- | --------- | -------------------------------------------------- |
| BilledCost                   | decimal   | Cost billed for the transaction.                   |
| BillingAccountId             | string    | Unique identifier for the billing account.         |
| BillingAccountName           | string    | Name of the billing account.                       |
| BillingCurrency              | string    | Currency used for billing.                         |
| BillingPeriodEnd             | datetime  | End date of the billing period.                    |
| BillingPeriodStart           | datetime  | Start date of the billing period.                  |
| ChargeCategory               | string    | Category of the charge (e.g., Usage, Purchase).    |
| ChargeClass                  | string    | Class of the charge (e.g., Service, Tax).          |
| ChargeDescription            | string    | Description of the charge.                         |
| ChargeFrequency              | string    | Frequency of the charge (e.g., Monthly, One-time). |
| ChargePeriodStart            | datetime  | Start date of the charge period.                   |
| PricingQuantity              | decimal   | Quantity used for pricing.                         |
| PricingUnit                  | string    | Unit of measure for pricing.                       |
| ProviderName                 | string    | Name of the cloud provider.                        |
| RegionId                     | string    | Identifier for the region.                         |
| RegionName                   | string    | Name of the region.                                |
| SubAccountId                 | string    | Identifier for the sub-account or subscription.    |
| SubAccountName               | string    | Name of the sub-account or subscription.           |
| x_AccountName                | string    | Enriched account name.                             |
| x_AccountOwnerId             | string    | Owner ID for the account.                          |
| x_CostCenter                 | string    | Cost center for the transaction.                   |
| x_InvoiceId                  | string    | Invoice identifier.                                |
| x_InvoiceNumber              | string    | Invoice number.                                    |
| x_InvoiceSectionId           | string    | Invoice section identifier.                        |
| x_InvoiceSectionName         | string    | Invoice section name.                              |
| x_IngestionTime              | datetime  | Timestamp when the record was ingested.            |
| x_MonetaryCommitment         | decimal   | Monetary value of the commitment.                  |
| x_Overage                    | decimal   | Overage amount (if any).                           |
| x_PurchasingBillingAccountId | string    | Purchasing billing account identifier.             |
| x_SkuOrderId                 | string    | Order ID for the SKU.                              |
| x_SkuOrderName               | string    | Name of the SKU order.                             |
| x_SkuSize                    | string    | Size of the SKU.                                   |
| x_SkuTerm                    | int       | Term length for the SKU (months).                  |
| x_SourceName                 | string    | Name of the data source.                           |
| x_SourceProvider             | string    | Provider of the data source.                       |
| x_SourceType                 | string    | Type of data source.                               |
| x_SourceVersion              | string    | Version of the data source.                        |
| x_SubscriptionId             | string    | Subscription identifier.                           |
| x_TransactionType            | string    | Type of transaction (e.g., Purchase, Refund).      |

---

## Glossary

| Term                      | Definition                                                                                                                                                                                                                                                                    |
| ------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| FinOps                    | FinOps is an operational framework and cultural practice which maximizes the business value of cloud and technology, enables timely data-driven decision making, and creates financial accountability through collaboration between engineering, finance, and business teams. |
| FOCUS                     | FinOps Open Cost and Usage Specification: a standard schema for cloud cost data.                                                                                                                                                                                              |
| KQL                       | Kusto Query Language: query language for Azure Data Explorer.                                                                                                                                                                                                                 |
| Commitment Discount       | Azure Reserved Instances or Savings Plans that provide discounted rates for commitment.                                                                                                                                                                                       |
| Effective Cost            | Actual cost after all discounts and credits are applied.                                                                                                                                                                                                                      |
| SKU                       | Stock Keeping Unit: unique identifier for a specific Azure resource or service offering.                                                                                                                                                                                      |
| Resource Group            | Logical container for Azure resources.                                                                                                                                                                                                                                        |
| Meter Category            | Category of usage meter (e.g., Compute, Storage).                                                                                                                                                                                                                             |
| Enrichment Column (x_*)   | Additional columns added by the toolkit for analytics and reporting.                                                                                                                                                                                                          |
| Data Ingestion            | Process of importing and normalizing data into the FinOps hub.                                                                                                                                                                                                                |
| Power BI                  | Microsoft analytics and visualization platform.                                                                                                                                                                                                                               |
| Azure Data Explorer (ADX) | Scalable analytics service for large data sets.                                                                                                                                                                                                                               |
| Microsoft Fabric RTI      | Real-Time Intelligence analytics platform.                                                                                                                                                                                                                                    |

---

## Change log

| Date       | Version | Author              | Notes                                                                                                                                                                                                                                                                                                                                                                                              |
| ---------- | ------- | ------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 2025-05-16 | 1.0     | FinOps Toolkit Team | Initial documentation                                                                                                                                                                                                                                                                                                                                                                              |
| 2025-05-16 | 1.1     | FinOps Toolkit Team | Expanded schema, glossary, references                                                                                                                                                                                                                                                                                                                                                              |
| 2026-05-28 | 1.2     | Sprint 3000 UAT     | Live-Hub schema audit: `Costs()`, `Prices()`, `Recommendations()` numeric columns retyped from `decimal` to `real` to match deployed Hub schema (cause of SEM0019 errors). `Recommendations()` table expanded from 12 to 20 columns to add the 8 columns present in the live schema. `x_RecommendationDate` documented as commonly-null in live Hubs (root cause of T-3000.13). |
| 2026-08-04 | 1.3     | FinOps Toolkit Team | Added KQL language rules (case-insensitive operators, explicit join kinds, `lookup` for dimension enrichment) distilled from the project coding guidelines so query-writing agents load them alongside the schema.                                                                                                                                                                                 |
| 2026-11-21 | 1.4     | FinOps Toolkit Team | Added recommendation sources for `Recommendations()`, including savings plan recommendations from the Benefit Recommendations API                                                                                                                                                                                                                                                                  |

---

## References

- [FinOps hubs overview](https://learn.microsoft.com/cloud-computing/finops/toolkit/hubs/finops-hubs-overview)
- [FinOps toolkit troubleshooting guide](https://learn.microsoft.com/cloud-computing/finops/toolkit/help/troubleshooting)
- [FinOps toolkit common errors](https://learn.microsoft.com/cloud-computing/finops/toolkit/help/errors)
- [FinOps Open Cost and Usage Specification (FOCUS)](https://learn.microsoft.com/cloud-computing/finops/toolkit/focus/what-is-focus)
- [Schema optimization best practices (Azure Data Explorer)](https://learn.microsoft.com/azure/data-explorer/schema-best-practice)
- [Kusto Query Language documentation](https://learn.microsoft.com/azure/data-explorer/kusto/query/)
