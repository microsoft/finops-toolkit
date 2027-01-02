---
title: FinOps toolkit changelog
description: Review the latest features and enhancements in the FinOps toolkit, including updates to FinOps hubs, Power BI reports, and more.
author: MSBrett
ms.author: brettwil
ms.date: 01/02/2027
ms.topic: reference
ms.service: finops
ms.subservice: finops-toolkit
ms.reviewer: brettwil
#customer intent: As a FinOps practitioner, I want to understand what changes were made in the latest FinOps toolkit releases.
---

<!-- cSpell:ignore nextstepaction -->
<!-- markdownlint-disable no-emphasis-as-heading -->

# FinOps toolkit changelog

This article summarizes the features and enhancements in each release of the FinOps toolkit.

<!--
<br>

## Unreleased

The following section lists features and enhancements that are currently in development.

-->

<br><a name="latest"></a>

## v16

_Released November 2026_

### [FinOps Explorer](explorer/finops-explorer-overview.md) v16

- **Added**
  - Added FinOps Explorer, which scans an Azure environment for cost optimization, governance, and FinOps insights through a PowerShell 7 terminal UI ([#2155](https://github.com/microsoft/finops-toolkit/pull/2155)).
    - Included 30 read-only scan modules, with 26 available in the menu, covering orphaned resources, idle VMs, storage tier advice, Azure Hybrid Benefit, tag and policy inventory and recommendations, cost data, cost trend, cost by tag, resource costs, reservation advice, commitment utilization, estimated savings, budget status and history, anomaly alerts, Advisor recommendations, billing structure, and contract info.
    - Added a companion set of agent skills that carry the investigation routing, the queries, and the interpretation rules so AI agents can run the same analysis through Azure CLI or an Azure MCP server.
    - Added engine-side aggregation through the FinOps hub's Azure Data Explorer or Microsoft Fabric Kusto database for large environments, with a storage reader as a small-dataset fallback.
    - Added a non-interactive mode for an already-authenticated pipeline or scheduled job, and automatic private CSV, HTML, and text reports. Consoles that can't render the arrow-key menus, such as PowerShell remoting sessions, fall back to numbered prompts.
    - Added `-Accessible` to select numbered prompts without clearing the screen or repainting menus in cursor-capable terminals.
    - Added a searchable KPI reference and in-report calculation details for cost shares, unit rates, VM and storage screening, and budget coverage and forecast availability.
    - Added aggregate and per-subscription cost trend views with captured UTC periods, partial-month labels, and separate empty and unverified coverage states.
    - Added sticky table headers, row numbers, sorting, resizable columns, and expanded views to the local HTML report without changing CSV data.
    - Added an explicit ordinary Cost Management CSV export source without requiring a FinOps hub, with selected-scope coverage, reads limited to the chosen export folder, manifest-verified partitions, and no silent live-cost fallback. Discovery reports progress per scope and per storage account. If you choose exports from the menu and none can be verified, you're asked whether to use the Cost Management API instead. Interactive runs ask before scanning more than 100 storage accounts for exports.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download](https://github.com/microsoft/finops-toolkit/releases/tag/v16)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v15...v16)
<!-- prettier-ignore-end -->

<br>

### [FinOps hubs](hubs/finops-hubs-overview.md) v16

- **Added**
  - Added support for the Microsoft Customer Agreement (MCA) `2024-08-01` price sheet schema, which Cost Management now uses by default. The new `productOrderName` field is ingested into `Prices_raw` but not exposed in `Prices`, to keep it compatible with the v1_2 schema; EA doesn't have a `2024-08-01` version ([#2311](https://github.com/microsoft/finops-toolkit/issues/2311)).
  - Added support for the EA and MCA `2026-10-01` price sheet schemas, which add `priceFactors` and Flex Plan prices. Managed exports and the `New-FinOpsCostExport` default now use `2026-10-01` for price sheets, which requires FinOps hubs 16 or later; `priceFactors` is not added to the `Prices` schema to keep it compatible with the v1_2 schema ([#2311](https://github.com/microsoft/finops-toolkit/issues/2311)).
  - Added Azure Data Explorer disk and double encryption options for FinOps hub deployments ([#2196](https://github.com/microsoft/finops-toolkit/issues/2196)).
  - Added an opt-in `enableKeyVaultRbacAuthorization` parameter to switch the remote hub Key Vault from access policies to Azure RBAC, satisfying Cloud Adoption Framework / Enterprise-Scale landing zone guardrails that require RBAC-authorized key vaults; the Data Factory managed identity is granted an equivalent Key Vault Secrets User role assignment so secret access keeps working when enabled ([#1067](https://github.com/microsoft/finops-toolkit/issues/1067)).
  - Added an opt-in `disableStorageSharedKeyAccess` parameter to disable Shared Key (storage account key) authentication on hub storage accounts. Power BI storage reports must then sign in with Microsoft Entra ID; SAS tokens and account keys stop working ([#2312](https://github.com/microsoft/finops-toolkit/issues/2312)).
    - Data Factory authenticates with managed identity and RBAC, so data processing in the hub isn't affected.
    - Cost Management exports that write to the hub must use a managed identity. Exports without one fail with [AccessToStorageAccountDenied](help/errors.md#accesstostorageaccountdenied). To switch an existing export, use [Enable-FinOpsCostExportIdentity](powershell/cost/enable-finopscostexportidentity.md).
    - Defaults to false to avoid changing the authentication model on existing deployments.
  - Added optional guidance to scope FinOps hub data by team with row-level security, so each team sees only its own scopes in KQL queries, dashboards, and AI agents ([#2374](https://github.com/microsoft/finops-toolkit/pull/2374)).
  - Added the [instance size flexibility](open-data.md#instance-size-flexibility) open data to the Data Explorer database. The hub initialization pipeline loads it into a new `InstanceSizeFlexibility` table, and the `InstanceSizeFlexibility()` function exposes it in the Hub database.
  - Added support for Microsoft Fabric F0 capacities with on-demand billing. Select **F0 (on-demand billing)** in the deployment UI or set `fabricCapacityUnits` to `0`. Data ingestion uses the same concurrency as an F2 capacity ([#2451](https://github.com/microsoft/finops-toolkit/issues/2451)).
- **Changed**
  - Updated the [InternalServiceError](help/errors.md#internalserviceerror) mitigation to use the Fabric eventhouse **Capacity Planner**, which replaced the minimum consumption sizes like Medium (18 CUs).
  - Documented that two exports of the same dataset and scope that cover the same month replace each other's data with no error. For guidance, see [Use one export per dataset and scope](hubs/configure-scopes.md#use-one-export-per-dataset-and-scope) ([#2383](https://github.com/microsoft/finops-toolkit/issues/2383)).
  - Documented Microsoft Fabric on-demand billing (preview) with F0 and hybrid capacities for FinOps hubs, including cost considerations, prerequisites, Power BI licensing for viewers, and a warning that the InternalServiceError workaround is billed around the clock on on-demand capacities ([#2451](https://github.com/microsoft/finops-toolkit/issues/2451)).
  - Updated the FinOps hub cost estimate to ~$330/mo for a default Data Explorer hub (was $120/mo) in the deployment UI and docs, based on measured costs that include the managed VM, load balancer, storage, and public IP. Updated the Data Explorer SKU price estimates in the deployment UI dropdown to current Azure retail pricing ([#2229](https://github.com/microsoft/finops-toolkit/issues/2229)).
  - Changed the Data Explorer dashboard's Cost summary, Savings summary, Savings breakdown by month, savings pie and trend, stacked cost + savings, and Effective Savings Rate tiles to derive their displayed List cost and Contracted cost operands from the same clamped, row-level savings basis as the results shown alongside them, so the on-screen equations (for example, "List − Contracted = Negotiated savings") always reconcile. This changes the Effective Savings Rate definition on the affected tiles from `(sum(ListCost) − sum(EffectiveCost)) / sum(ListCost)` to a derived List cost built from Effective cost plus the clamped Negotiated and Commitment savings sums. Total savings is now the sum of the clamped Negotiated and Commitment savings everywhere it is shown, commitment discount purchases are excluded from savings on every Summary and Rate optimization tile using the same `x_AmortizationClass != 'Principal'` filter, and the Effective Savings Rate shows blank instead of NaN when List cost is 0 ([#2093](https://github.com/microsoft/finops-toolkit/issues/2093)).
- **Fixed**
  - Fixed the `numberstring()` Data Explorer function returning an unabbreviated raw number for negative values. Negative numbers now abbreviate like positive ones (for example, -83.4M).
  - Fixed FinOps hub triggers in New Zealand North running on UTC. The region now maps to New Zealand Standard Time ([#2442](https://github.com/microsoft/finops-toolkit/issues/2442)).
  - Fixed the FinOps hub `scopesToMonitor` parameter to require an array of scope ID strings, so passing `settings.json` scope objects fails early with a clear validation error instead of a template `join` error ([#2443](https://github.com/microsoft/finops-toolkit/issues/2443)).
  - Fixed FOCUS 1.2 and 1.2-preview rows being flagged `LegacyFocusVersion` in `x_SourceChanges`. Only versions older than 1.2 are flagged now ([#2384](https://github.com/microsoft/finops-toolkit/issues/2384)).
    - FOCUS 1.0 rows (including `1.0r2` and 1.0 previews) are now flagged `LegacyFocusVersion` on newly ingested data. This is expected, since 1.0 is older than 1.2.
  - Fixed price transforms in FinOps hubs that created more rows than were ingested ([#1736](https://github.com/microsoft/finops-toolkit/issues/1736)).
    - The savings plan price lookup now returns one row per key.
    - The lookup key now includes billing profile and currency.
  - Fixed incorrect commitment discount eligibility (`x_CommitmentDiscountSpendEligibility`, `x_CommitmentDiscountUsageEligibility`) when a pricesheet export has multiple files ([#1625](https://github.com/microsoft/finops-toolkit/issues/1625)).
    - Eligibility now comes from the [Commitment discount eligibility](open-data.md#commitment-discount-eligibility) open data in a new `CommitmentDiscountEligibility` table.
    - If a meter is missing from the open data, the transform uses the pricesheet-derived value.
    - Fabric users must rerun the `finops-hub-fabric-setup-Ingestion.kql` script on an existing eventhouse to create the new table.
  - Fixed high memory use in the price transform, which made large price sheet files fail to ingest on small Data Explorer clusters and Fabric eventhouses with "Engine under memory pressure" ([#2475](https://github.com/microsoft/finops-toolkit/issues/2475)).
    - The price transform no longer joins the commitment discount eligibility and pricing units open data to every price row.
    - Measured on a 6 GB eventhouse node: a file with 487,000 price rows now ingests and failed before, and a file with 185,000 rows needs about 30% less memory.
    - Files with more rows are not measured and can still be too large for a small node.
  - Fixed services that share a resource type showing as one service ([#1751](https://github.com/microsoft/finops-toolkit/issues/1751)).
    - Backup charges on Recovery Services vaults now show as Azure Backup instead of Azure Site Recovery.
    - Functions and Logic Apps Standard charges on App Service sites now show as Functions and Logic Apps instead of Azure App Service.
    - Uses the new `x_SkuMeterCategory` column in [Services](open-data.md#services) open data. Already-ingested rows keep the old label until they're reingested.
  - Fixed hub initialization reporting success when an open data load failed, which left open data tables like `PricingUnits` empty with nothing to load them later ([#2480](https://github.com/microsoft/finops-toolkit/issues/2480)).
    - The `config_InitializeHub` pipeline run now fails with the new [HubInitializationFailed](help/errors.md#hubinitializationfailed) error when one of its Data Explorer commands fails.
    - Saving the hub settings and the open data loads now retry, so a command that is throttled because another ingestion holds the capacity no longer ends initialization.
    - If open data columns like `PricingUnit` are empty on an existing hub, re-run the `config_InitializeHub` pipeline, then reingest the affected data.
  - Fixed non-FOCUS actual cost exports failing to ingest into Data Explorer because the amortized cost update policy replaced the actual cost one ([#2177](https://github.com/microsoft/finops-toolkit/issues/2177)).
    - Reingest actual cost months that were exported before upgrading.
  - Fixed the Azure Resource Graph query pipeline only ingesting the first 1,000 rows of any query (for example, `Recommendations-Microsoft-AdvisorCost`). The pipeline now pages through all results, writing each page to its own Parquet file ([#2320](https://github.com/microsoft/finops-toolkit/issues/2320)).
  - Fixed reservation prices not backfilling when Actual and Amortized costs carried the full billing profile path instead of the short ID ([#2356](https://github.com/microsoft/finops-toolkit/issues/2356)).
    - Billing account ID, billing account type, and pricing currency now use the short billing profile ID too.
  - Fixed reservation details exports being skipped with no error when the export manifest has a null `dataRowCount` ([#2173](https://github.com/microsoft/finops-toolkit/issues/2173)).
    - Runs of `msexports_ExecuteETL` reported success while `CommitmentDiscountUsage` stopped updating. Exports with a `dataRowCount` of 0 are still skipped.
    - When the manifest has no row count and the export has one file, the pipeline reads the first row of that file. An export without data rows is skipped, like an export with a `dataRowCount` of 0 ([#2500](https://github.com/microsoft/finops-toolkit/issues/2500)).
  - Fixed a failed Data Explorer ingestion removing the data that was ingested before for the same month and scope. The post-ingestion cleanup now runs only after the ingestion succeeds ([#2500](https://github.com/microsoft/finops-toolkit/issues/2500)).
  - Fixed failed Data Explorer ingestion runs ending with "Failed to interpret Ingestion Failed Error fail message or error code". The run now ends with the [DataExplorerIngestionFailed](help/errors.md#dataexploreringestionfailed) error and the error of the failed activity ([#2500](https://github.com/microsoft/finops-toolkit/issues/2500)).
  - Fixed FinOps hub deployments failing when Data Factory has leftover triggers from older versions (for example, v0.7) with an invalid time zone. Deployment now only starts the triggers the hub creates ([#1995](https://github.com/microsoft/finops-toolkit/issues/1995)).
  - Fixed reservation recommendations missing `x_RecommendationDate` and `x_RecommendationDetails` after ingestion.
  - Fixed the `monthly-cost-change-percentage` query returning `inf` when the prior month's cost was zero, which can happen when a month is fully covered by commitment discounts. The change percentage is now empty when there's no prior month or the prior month's cost was zero ([#2323](https://github.com/microsoft/finops-toolkit/issues/2323)).
  - Fixed KQL query catalog correctness issues raised during review ([#2491](https://github.com/microsoft/finops-toolkit/issues/2491)):
    - Extended `cost-forecasting-model` past `endDate` so it forecasts future periods instead of historical dates.
    - Restricted `cost-per-gb-stored` and `storage-tier-distribution` capacity calculations to verified monthly capacity units using consistent binary GiB-month conversions, separating non-capacity charges.
    - Updated `service-price-benchmarking` to calculate weighted savings percentages from comparable cost totals and include zero-baseline unused commitment charges.
    - Updated the four Azure OpenAI queries to match OpenAI charges across service, subcategory, and product metadata, derive model and token direction from meter details, normalize explicit token units (plus `ConsumedUnit == "Units"` when the meter or subcategory identifies tokens), and separate non-token charges.
    - Updated `compute-spend-commitment-coverage` to divide covered contracted cost by total compute contracted cost while retaining `CommittedComputeEffectiveCost` alongside the new `CommittedComputeContractedCost` column for backward compatibility.
    - Updated `cost-optimization-index` to use the current Azure Advisor reservation recommendations (`Microsoft-AdvisorCost`) for one lookback period and term via the new `reservationScope`, `reservationLookback`, and `reservationTerm` parameters (30 days and one year by default), normalize explicit `x_AnnualSavingsAmount` values to the reporting window, bound Cost Management `ReservationRecommendations` exports to the latest snapshot in the reporting window, and withhold monetary totals and scores (with `RecommendationIssue`) when currencies differ or are missing, when recommendation evidence is missing or incomparable, or when only Cost Management `ReservationRecommendations` exports are ingested (because those exports don't include annual savings or identify the savings period).
    - Preserved `BillingCurrency` across aggregations, trends, anomaly detection, forecasts, consecutive month-over-month comparisons, and per-currency top-N rankings, and aligned resource group, resource type, and reservation recommendation grouping with the SRE Agent hub queries.
  - Fixed `ListCost`/`ContractedCost` never being repaired for rows without a Microsoft meter or offer ID (for example, third-party Marketplace/ISV purchases), which left `ListCost` at 0 despite a real `EffectiveCost` and corrupted Effective Savings Rate reporting; also cleared the `MissingListCost` data-quality flag once a row is successfully repaired instead of leaving it flagged as broken ([#2214](https://github.com/microsoft/finops-toolkit/issues/2214), [#2235](https://github.com/microsoft/finops-toolkit/issues/2235)).
  - Fixed commitment terms that aren't ISO 8601 durations being stored as -1 months in `x_SkuTerm` for prices, reservation recommendations, and reservation transactions. Values like `P10Y` and `P120M` still convert to months. Anything else, like the purchase quantity that pre-purchase plans report as their term, is now empty. Reservation recommendations keep the original term in `x_RecommendationDetails.SkuTermText`.
    - Removed the `SkuTermShouldBeAnInteger` data quality check from cost transforms. `x_SkuTerm` is ingested as an integer, so the check could never match.

### [Power BI reports](power-bi/reports.md) v16

_**Breaking change**_

- **Added**
  - Added support for incremental refresh on the **Costs** table in storage reports. Power BI can now detect the **RangeStart**/**RangeEnd** filter on the `x_IncrementalRefreshDate` column. To learn more, see [Configure incremental refresh](power-bi/setup.md#configure-incremental-refresh) ([#2314](https://github.com/microsoft/finops-toolkit/issues/2314)).
- **Changed**
  - Changed the `x_IncrementalRefreshDate` column in storage reports from text to Date/Time. Update any custom filters, measures, or visuals that treat it as text or a number ([#2314](https://github.com/microsoft/finops-toolkit/issues/2314)).
- **Fixed**
  - Replaced dead `aka.ms/ftk/pbi/invoicing` links in the Invoicing and chargeback report with direct Microsoft Learn links. Reports already installed (v15 and earlier) keep the dead link until the `aka.ms/ftk/pbi/invoicing` redirect is repaired ([#2319](https://github.com/microsoft/finops-toolkit/issues/2319)).
  - Fixed the term label in the Data Explorer **ReservationRecommendations** query showing " years" or "-1 months" when the term is empty or isn't an ISO 8601 duration. The label now shows the original term in that case, or nothing when the term is empty.
  - Fixed the storage-based **Costs** query failing to refresh with `Type mismatch (DISP_E_TYPEMISMATCH 0x80020005)` when a row's SKU details don't have a numeric VCPUs or vCores value, or when the commitment term is text. Unreadable values are now empty ([#2297](https://github.com/microsoft/finops-toolkit/issues/2297)).

### [FinOps workbooks](workbooks/finops-workbooks-overview.md) v16

- **Added**
  - Added Export to Excel to the storage queries in the optimization workbook.
- **Changed**
  - Clarified in the Azure Hybrid Benefit workbook tile text that each VM counts as at least 8 cores, so the total can exceed the sum of vCPUs ([#2067](https://github.com/microsoft/finops-toolkit/issues/2067)).

### [Optimization engine](optimization-engine/overview.md) v16

- **Fixed**
  - Changed the Benefits simulation, Reservations potential, and Reservations usage workbooks to read the instance size flexibility file from the release that matches your Optimization engine version instead of the dev branch, so they only get released data ([#2414](https://github.com/microsoft/finops-toolkit/issues/2414)).

### [PowerShell module](powershell/powershell-commands.md) v16

- **Added**
  - Added a `-MeterCategory` parameter to [Get-FinOpsService](powershell/data/get-finopsservice.md) to split resource types shared by multiple services, like Azure Backup and Azure Site Recovery ([#1751](https://github.com/microsoft/finops-toolkit/issues/1751)).
  - Added a `-EnableKeyVaultRbacAuthorization` switch to [Deploy-FinOpsHub](powershell/hubs/Deploy-FinOpsHub.md) that moves the hub Key Vault from access policies to Azure RBAC. Requires hub template version 16.0 or later ([#1067](https://github.com/microsoft/finops-toolkit/issues/1067)).
  - Added a `-DisableStorageSharedKeyAccess` switch to [Deploy-FinOpsHub](powershell/hubs/Deploy-FinOpsHub.md) that disables Shared Key authentication on hub storage accounts. Power BI storage reports must then sign in with Microsoft Entra ID; SAS tokens and account keys stop working. Requires hub template version 16.0 or later ([#2312](https://github.com/microsoft/finops-toolkit/issues/2312)).
  - Added support for Microsoft Fabric F0 capacities to [Deploy-FinOpsHub](powershell/hubs/Deploy-FinOpsHub.md). Set `-FabricCapacityUnits 0` for an F0 capacity with on-demand billing. Requires hub template version 16.0 or later ([#2451](https://github.com/microsoft/finops-toolkit/issues/2451)).
  - Added the [Enable-FinOpsCostExportIdentity](powershell/cost/enable-finopscostexportidentity.md) command to switch existing Cost Management exports to a system-assigned managed identity in place and assign the Storage Blob Data Contributor role on the destination container.
  - Added `Location`, `IdentityType`, and `PrincipalId` properties to [Get-FinOpsCostExport](powershell/cost/get-finopscostexport.md) to show which exports use a managed identity.
- **Changed**
  - Changed the `-HubName` and `-Scope` parameters of [Add-FinOpsHubScope](powershell/hubs/add-finopshubscope.md) to required. Scripts that omit them now prompt or fail.
  - Generated the PowerShell command reference pages from command help with `Build-Documentation`.
  - Updated [New-FinOpsCostExport](powershell/cost/new-finopscostexport.md) to assign the Storage Blob Data Contributor role to the export's managed identity when `-SystemAssignedIdentity` or `-Location` is set, and to keep the managed identity of an existing export when it's updated.

- **Fixed**
  - Fixed Fabric eventhouse deployments leaving the Data Factory identity without access to the Ingestion and Hub databases. [Deploy-FinOpsHub](powershell/hubs/Deploy-FinOpsHub.md) `-FabricQueryUri` now grants the admin role automatically, and warns that Fabric ingestion might not pass the storage firewall in VNet or private modes. Approach informed by [Zahir Hussain Shah](https://github.com/zhshah/Azure-FinOps-Automation-Deployment-Utility) (MIT) ([#2061](https://github.com/microsoft/finops-toolkit/issues/2061)).

### [Open data](open-data.md) v16

- **Added**
  - Added an optional `x_SkuMeterCategory` column to [Services](open-data.md#services) to split resource types shared by multiple services ([#1751](https://github.com/microsoft/finops-toolkit/issues/1751)).
    - Empty means the row applies to all meter categories for that resource type.
    - Added Azure Backup on Recovery Services vaults, and Functions and Logic Apps on App Service sites.

<br>

## v15

_Released October 28, 2026_

### [Implementing FinOps guide](../implementing-finops-guide.md) v15

- **Added**
  - Added a [FinOps toolkit ecosystem page](https://microsoft.github.io/finops-toolkit/ecosystem) listing independent tools and organizations that build on or support the FinOps toolkit.
- **Changed**
  - Updated guidance to use current FinOps Framework capability names, like Usage optimization and Governance, policy, and risk.
    - Capability names and links were aligned across the guidance.
- **Fixed**
  - Fixed outdated descriptions of several cost and billing columns in the [data dictionary](help/data-dictionary.md) to match FOCUS 1.2.
    - Affected columns are `BilledCost`, `EffectiveCost`, `BillingCurrency`, `BillingProfileId`, `BillingProfileName`, `CommitmentDiscountQuantity`, `ListUnitPrice`, `PricingQuantity`, `PricingUnitDescription`, and `TotalSavingsRunningTotal`.

### [FinOps toolkit agent plugins](agent-plugin/finops-toolkit-agent-plugin-overview.md) v15

- **Added**
  - Added a FinOps Toolkit plugin for Claude Code and GitHub Copilot CLI.
    - Includes 5 agents: CFO, FinOps practitioner, database query, hubs agent, and Azure capacity manager.
    - Includes 4 commands: `/ftk/hubs-connect`, `/ftk/hubs-health-check`, `/ftk/mom-report`, and `/ftk/ytd-report`.
    - Includes a FinOps hubs KQL skill and a read-only Azure MCP server.
  - Added marketplace entries so the plugin installs with `copilot plugin install microsoft/finops-toolkit`.

### [FinOps hubs](hubs/finops-hubs-overview.md) v15

- **Added**
  - Added a [Run hubs locally](hubs/run-hubs-locally.md) guide for running a FinOps hub in a local Kusto emulator container.
    - Ingests cost data with the same KQL, transforms, and open data as a deployed hub.
  - Added a `finops-hub-local-opendata.kql` release artifact that loads open data tables into a local hub.
    - Generated at build time from the open data CSV files, so the local hub stays in sync with published open data.
  - Added VNet and private network modes, including opt-in NAT Gateway support for private mode ([#2161](https://github.com/microsoft/finops-toolkit/issues/2161)).
    - NAT Gateway adds cost when enabled.
- **Changed**
  - Updated the hub database guide to explain how columns are organized and corrected the `Costs()` column reference to match the deployed schema ([#2325](https://github.com/microsoft/finops-toolkit/issues/2325), [#2329](https://github.com/microsoft/finops-toolkit/issues/2329)).
    - Documents the organization chain and the two parallel service chains.
    - Added 27 missing columns and corrected three columns still listed under names that hubs v12 renamed.
    - Fixed one column typed as `long` instead of `int`.
  - Documented that the `config_RunBackfillJob` backfill option isn't supported on Microsoft Customer Agreement (MCA) billing accounts or profiles ([#2113](https://github.com/microsoft/finops-toolkit/issues/2113)).
  - Updated the [backfill instructions](hubs/configure-scopes.md) to use `config_StartBackfillProcess` for the months covered by the ingestion retention setting.
    - Clarified that `config_RunBackfillJob` requires `StartDate` and `EndDate` in the same calendar month.
  - Clarified that the FinOps toolkit manages the hub virtual network, and that customer-managed private endpoints are the preferred private-access option ([#2156](https://github.com/microsoft/finops-toolkit/issues/2156)).
    - Virtual network peering is documented as a secondary option.
  - Changed hub queries to use case-insensitive comparisons that run faster on large datasets ([#2213](https://github.com/microsoft/finops-toolkit/issues/2213)).
    - Replaced redundant `tolower()` comparisons with `has`, `=~`, and `!~` so queries use the term index instead of scanning every row.
    - Replaced whole-term `contains` matches with `has` in hub queries and the query catalog, including resource ID paths, licensing phrases, and SKU description terms.
    - Added a regression harness that checks each replaced operator returns the same rows, with unit test coverage.
  - Changed dimension lookups during ingestion to a faster operator and prevented duplicate cost rows from service mappings.
    - Applies to the `PricingUnits`, `Regions`, `ResourceTypes`, and `Services` lookups in the FOCUS 1.0 and 1.2 ingestion transforms.
  - Updated the hubs data model and upgrade documentation for upgrading across multiple FOCUS versions.
- **Fixed**
  - Fixed FOCUS 1.0 cost data being labeled as FOCUS 1.2 in `x_SourceVersion`.
    - The cost transform backfilled `PricingCurrency` from `x_PricingCurrency` before detecting the FOCUS version, so every 1.0 row looked like 1.2.
    - FOCUS 1.0 rows also skipped 1.0-specific fixes, like the savings plan purchase `ChargeFrequency` correction.
    - Version detection now runs before provider columns are backfilled, so it only sees the columns the export delivered.
  - Fixed dashboard links for "Governance, policy, and risk" and "FinOps tools and services" that landed on a 404 page ([#2319](https://github.com/microsoft/finops-toolkit/issues/2319)).
    - Links now go directly to the Microsoft Learn pages.
  - Fixed Data Factory trigger deployment failures in regions without a time zone mapping, like Sweden Central ([#2157](https://github.com/microsoft/finops-toolkit/issues/2157)).
    - Deployments failed with `InvalidWorkflowTriggerRecurrence`.
    - The trigger `startTime` was missing the required `Z` suffix for the `UTC` fallback time zone.
  - Fixed Data Factory memory pressure during ingestion.
    - Affected the step that filters out empty files.
  - Fixed a `PathNotFound` error on the first ingestion for a scope, dataset, and month, most often hit by reservation recommendation exports ([#2088](https://github.com/microsoft/finops-toolkit/issues/2088)).
    - Affected the `msexports_ETL_ingestion` and analytics ingestion pipelines.
  - Fixed managed export trigger validation failing for Japan.
    - The region now maps to `Tokyo Standard Time` instead of `Japan Standard Time`.
  - Fixed commitment purchases inflating savings and effective savings rate (ESR) in the dashboard ([#2315](https://github.com/microsoft/finops-toolkit/issues/2315)).
    - Summary and Rate optimization tiles now exclude purchase rows consistently.
  - Fixed understated commitment discount savings when duplicate reservation price rows exist ([#2176](https://github.com/microsoft/finops-toolkit/issues/2176)).
    - The reservation price backfill now uses the highest on-demand price when duplicate price rows exist.
  - Fixed unnecessary `ContractedCost` rewrites that cluttered the `x_SourceValues` audit trail ([#2216](https://github.com/microsoft/finops-toolkit/issues/2216)).
    - Removed millions of no-op rewrites caused by exact floating-point comparisons.
    - Still backfills null costs, and no longer overwrites an existing cost when the unit price is missing.
  - Fixed the SQL VMs without Azure Hybrid Benefit recommendation skipping VMs with uppercase names.
    - The query matched on the case-sensitive VM name instead of joining on the SQL VM `virtualMachineResourceId`, which also dropped VMs with duplicate names.
    - Made all Azure Resource Graph join kinds explicit so no query relies on the `innerunique` default.
  - Fixed managed exports failing with an `Unauthorized` error because a required role wasn't assigned to Data Factory ([#2253](https://github.com/microsoft/finops-toolkit/issues/2253)).
    - The Role Based Access Control Administrator role is now assigned to the Data Factory identity.
    - Roles requested by a hub app are now assigned on the publisher storage account even when the app doesn't create it.
  - Fixed private-network deployments blocked by Azure Policy when default outbound access wasn't disabled ([#2258](https://github.com/microsoft/finops-toolkit/issues/2258)).
    - Private mode subnets now set `defaultOutboundAccess` to `false`.
    - An Azure Files private endpoint now supports deployment script storage, and the NAT Gateway provides the required container egress.
  - Fixed `x_CommitmentDiscountSpendEligibility` and `x_CommitmentDiscountUsageEligibility` carrying each other's values in price data ([#2279](https://github.com/microsoft/finops-toolkit/issues/2279)).
    - The spend column now reports savings plan pricing and the usage column reports reservation pricing, matching FOCUS `CommitmentDiscountCategory`.
    - Applies to the FOCUS 1.0 and 1.2 price transforms.
    - Prices ingested after upgrading carry the corrected values.
    - Previously ingested rows keep the old values until they're reingested.
  - Fixed the Reservations tab in the Rate optimization report showing no data for MCA accounts ([#1769](https://github.com/microsoft/finops-toolkit/issues/1769), [#2176](https://github.com/microsoft/finops-toolkit/issues/2176)).
  - Fixed hub redeploys and upgrades resetting data retention and purging historical data ([#2206](https://github.com/microsoft/finops-toolkit/issues/2206), [#2348](https://github.com/microsoft/finops-toolkit/issues/2348)).
    - Retention now stays as configured unless you specify a new value.
  - Fixed private network deployments with Data Explorer failing with a `ServiceIsInMaintenance` error when approving the Data Explorer private endpoint connections.
- **Known issues**
  - Two exports of the same dataset and scope that cover the same month replace each other's data with no error, even with different storage paths or FOCUS versions. This behavior isn't new in v15. For guidance, see [Use one export per dataset and scope](hubs/configure-scopes.md#use-one-export-per-dataset-and-scope) ([#2383](https://github.com/microsoft/finops-toolkit/issues/2383)).

### [Power BI reports](power-bi/reports.md) v15

- **Changed**
  - Updated report labels and documentation to use current FinOps Framework capability names, like Usage optimization and Governance, policy, and risk.
  - Changed the instance size flexibility data to use the FinOps toolkit [Instance size flexibility](open-data.md#instance-size-flexibility) open data file instead of a retired external file ([#2090](https://github.com/microsoft/finops-toolkit/issues/2090)).
    - Applies to the `InstanceSizeFlexibility` table in the storage and KQL shared datasets.
    - Replaces the retired `AutofitComboMeterData.csv` file and joins to reservation recommendations on the unique ARM SKU name.
  - Changed Azure Resource Graph queries to run per subscription batch to avoid [payload size limit](help/errors.md#response-payload-size-is-and-has-exceeded-the-limit) errors ([#1768](https://github.com/microsoft/finops-toolkit/issues/1768)).
    - Applies to the [Governance](power-bi/governance.md) and [Workload optimization](power-bi/workload-optimization.md) reports.
    - A payload size error still appears, instead of silently truncated results, if a single batch of subscriptions exceeds the limit.
    - If errors persist, [reduce the batch size](help/errors.md#option-1-reduce-the-batch-size).
  - Changed the default **Number of Months** in storage reports from 1 to 3 to show more cost history.
- **Fixed**
  - Fixed report templates opening with a preconfigured demo data source.
    - Storage and cluster settings are now empty when you open a template.
  - Fixed storage reports showing no data when they read Cost Management exports that use gzip-compressed CSV (`.csv.gz`).
  - Fixed storage report refresh errors for exports that use earlier FOCUS versions.
    - Those exports lack the `CapacityReservationId` and `CapacityReservationStatus` columns, which are now added as empty columns like `AvailabilityZone`.
  - Fixed the managed disks table on the **Virtual machines** page of the [Governance](power-bi/governance.md) report showing an error.
    - The report template didn't include the disks data.
  - Fixed storage report refresh failures for Cost Management exports that use the FOCUS 1.2 schema ([#2332](https://github.com/microsoft/finops-toolkit/issues/2332)).
    - The refresh looked for a `SkuMeterName` column instead of `SkuMeter`.
    - It also assumed FOCUS 1.0 columns (`x_InvoiceId`, `x_PricingCurrency`, and `x_SkuMeterName`) were always present, which failed for storage containers that hold only FOCUS 1.2 exports.
    - Added a lint rule that fails the build when a Power Query column name doesn't exist.
  - Fixed storage report refresh errors caused by ISO 8601 `x_SkuTerm` values like `P3Y` and empty strings in cost exports ([#2174](https://github.com/microsoft/finops-toolkit/issues/2174)).
  - Fixed advisor recommendation tables dropping rows beyond the payload limit instead of returning complete results.
    - Applies to the `AdvisorRecommendations` and `AdvisorReservationRecommendations` tables.
    - Both tables now return complete results per subscription batch, like every other batched table.
  - Fixed duplicate `Region` and `region` columns in the `AdvisorReservationRecommendations` table ([#2347](https://github.com/microsoft/finops-toolkit/issues/2347)).
    - Power BI treats the two names as the same column.
  - Fixed the [Governance](power-bi/governance.md) report template missing the policy definitions query.
  - Fixed report templates showing unused tables in the model diagram.
  - Fixed the rate optimization report data quality link landing on a Bing search page ([#2319](https://github.com/microsoft/finops-toolkit/issues/2319)).

### [FinOps workbooks](workbooks/finops-workbooks-overview.md) v15

- **Changed**
  - Updated workbook labels and documentation to use current FinOps Framework capability names, like Usage optimization and Governance, policy, and risk.
- **Fixed**
  - Fixed the savings plan workbook dropping recommendations when a subscription is missing or when several exist per subscription.
    - Recommendations now show even when the subscription is missing from `resourcecontainers`.
    - The summary and details queries no longer drop all but one recommendation per subscription, which an implicit `innerunique` join caused.
  - Fixed the AHB workbook "VM Latest Change Last 7 days" tile always returning no rows, and SQL VM queries missing VMs with uppercase names.
    - The tile joined the `resourcechanges` record ID against the resource ID.

### [FinOps alerts](alerts/finops-alerts-overview.md) v15

- **Fixed**
  - Fixed idle application gateway and idle public IP queries so they no longer silently drop results.
    - Made the join kinds explicit so the queries no longer rely on the `innerunique` default.

### [Optimization engine](optimization-engine/overview.md) v15

- **Added**
  - Added an [Azure Optimization Engine reference](optimization-engine/reference.md) for runbooks, schedules, variables, and tables ([#1271](https://github.com/microsoft/finops-toolkit/issues/1271)).
    - Covers Log Analytics tables and SQL Database tables.
- **Changed**
  - Changed Log Analytics ingestion from the Data Collection API (deprecated September 2026) to a Data Collection Rule and Ingestion API.
  - Changed the reservations and benefits workbooks to use the FinOps toolkit [Instance size flexibility](open-data.md#instance-size-flexibility) open data file instead of a retired external file ([#2090](https://github.com/microsoft/finops-toolkit/issues/2090)).
    - Replaces the retired `isfratioblob.csv` file.
- **Fixed**
  - Fixed reservations disappearing from the reservation workbooks when their SKU is no longer sold ([#2300](https://github.com/microsoft/finops-toolkit/issues/2300)).
    - Unmatched SKUs now use their own name as the flexibility group with a ratio of 1.
    - Applies to virtual machines, Redis Cache, and dedicated hosts.
  - Fixed Azure RBAC assignment exports calling the Azure Classic administrators endpoint, which was deprecated May 1, 2026 ([#2142](https://github.com/microsoft/finops-toolkit/issues/2142)).
  - Fixed a schema regression that broke the Reservations Usage workbook ([#2301](https://github.com/microsoft/finops-toolkit/issues/2301)).
    - The regression affected the `AzureOptimizationConsumptionV1_CL` table.

### [PowerShell module](powershell/powershell-commands.md) v15

- **Added**
  - Added [Initialize-FinOpsHubLocal](powershell/hubs/initialize-finopshublocal.md) to set up a local FinOps hub in a running Kusto emulator with one command.
  - Added [Get-FinOpsCommitmentDiscountEligibility](powershell/data/get-finopscommitmentdiscounteligibility.md) and [Get-FinOpsInstanceSizeFlexibility](powershell/data/get-finopsinstancesizeflexibility.md) to generate open data files.
    - Generates the commitment discount eligibility and instance size flexibility datasets.
- **Changed**
  - Updated tests for Pester 6 compatibility.
- **Fixed**
  - Fixed [Deploy-FinOpsHub](powershell/hubs/deploy-finopshub.md) failing with certain `-Version` values and concurrent deployments ([#2293](https://github.com/microsoft/finops-toolkit/issues/2293)).
    - Failed when deploying hubs 12 or later with `-Version`, and when more than one hub was deployed at the same time.
    - Failed for single-part tags like `13` and `v`-prefixed tags like `v14`.
  - Fixed [Get-FinOpsCostExport](powershell/cost/get-finopscostexport.md) `-RunHistory` not returning the complete run history ([#2063](https://github.com/microsoft/finops-toolkit/issues/2063)).
  - Fixed a missing `Get-AzAccessToken` parameter error by raising the minimum `Az.Accounts` version to 2.17.0 ([#2185](https://github.com/microsoft/finops-toolkit/issues/2185)).
    - Dependency resolution could previously land on a version missing the `-AsSecureString` parameter.
  - Fixed [Start-FinOpsCostExport](powershell/cost/start-finopscostexport.md) exporting the wrong period in positive UTC offsets ([#2255](https://github.com/microsoft/finops-toolkit/issues/2255)).
    - `-StartDate` and `-EndDate` are now treated as UTC calendar dates instead of being converted to local time.
    - Local midnight used to convert to the previous UTC day, which moved the period back a day and made `-Backfill` run one extra month.

### [Open data](open-data.md) v15

- **Added**
  - Added an [Instance size flexibility](open-data.md#instance-size-flexibility) dataset mapping each ARM SKU to its flexibility group and ratio, replacing the deprecated external ISF files ([#2090](https://github.com/microsoft/finops-toolkit/issues/2090)).
    - Sourced from the Azure Reservations Catalogs API, covers every physical Azure region instead of a fixed region list, and refreshes weekly.
    - Newly released SKUs appear and retired SKUs age out without republishing the file.
    - Uses the same ratio scale as the retired external files, matching the retired file for 1,223 of the 1,291 rows the two share.
- **Fixed**
  - Fixed the [commitment discount eligibility](open-data.md#commitment-discount-eligibility) refresh so retired meters age out and previously missed meters are included.
    - The refresh is now reproducible and complete.
  - Fixed the weekly commitment discount eligibility refresh timing out, which left the dataset unchanged since v14.
    - The refresh now walks each price type directly instead of sharding by service family.
    - It verifies completeness by comparing two independent traversals before publishing.
  - Fixed [instance size flexibility](open-data.md#instance-size-flexibility) ratio scale and region coverage; the dataset grew from 1,353 to 1,363 SKUs ([#2309](https://github.com/microsoft/finops-toolkit/issues/2309)).
    - Regenerating the dataset now produces the same output on any host.
  - Fixed `x_CommitmentDiscountSpendEligibility` and `x_CommitmentDiscountUsageEligibility` carrying each other's values since v14 ([#2279](https://github.com/microsoft/finops-toolkit/issues/2279)).
    - FOCUS classifies reservations as usage commitments and savings plans as spend commitments.
    - The spend column now reports savings plan pricing and the usage column reports reservation pricing.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download](https://github.com/microsoft/finops-toolkit/releases/tag/v15)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v14...v15)
<!-- prettier-ignore-end -->

<br>

## v14

_Released April 2026_

### [Implementing FinOps guide](../implementing-finops-guide.md) v14

- **Added**
  - Added EA enrollment 403 troubleshooting steps to the [common errors](help/errors.md#403) page ([#1754](https://github.com/microsoft/finops-toolkit/issues/1754)).
- **Changed**
  - Updated FinOps Foundation video on the overview page to use the latest public video ([#2026](https://github.com/microsoft/finops-toolkit/issues/2026)).
- **Removed**
  - Removed all references to the FinOps e-book (`aka.ms/finops/ebook`) as the e-book is no longer available ([#1813](https://github.com/microsoft/finops-toolkit/issues/1813)).

### [FinOps hubs](hubs/finops-hubs-overview.md) v14

- **Added**
  - Added [Microsoft Sovereign Cloud](/azure/azure-sovereign-clouds/microsoft-sovereign-cloud) support with environment-aware DNS suffix handling for Azure Government, Azure China, and other sovereign environments ([#2081](https://github.com/microsoft/finops-toolkit/pull/2081)).
  - Added ability to ingest recommendations from Azure Advisor and custom Azure Resource Graph queries ([#2011](https://github.com/microsoft/finops-toolkit/issues/2011)).
    - Custom recommendations include stopped VMs, unattached disks, underutilized resources, and more.
  - Added [Copilot Studio agent template](hubs/configure-ai-copilot-studio.md) with instructions, schema reference, query catalog, and weekly report guide for creating a FinOps Hub Agent in Microsoft Copilot Studio using the Kusto Query MCP Server.
  - Added typed metadata contracts between hub apps to formalize dependency management and enable compile-time verification of inter-app interfaces.
- **Changed**
  - Improved deployment UI to consolidate hub mode selection into a single radio button group with four mutually exclusive options: None (storage only for Power BI reports), Azure Data Explorer, Microsoft Fabric, or Remote Hub ([#1929](https://github.com/microsoft/finops-toolkit/issues/1929)).
    - Remote Hub configuration (storage URI, storage key, and purge protection) is now displayed in the Basics tab when Remote Hub mode is selected, making the mutual exclusivity clear.
    - Data Explorer SKU and retention settings are now only visible when Azure Data Explorer mode is selected.
  - Documented the `<ingestionId>__<originalFileName>.parquet` filename convention, full-folder replacement requirement, and manifest content rules for ingesting custom FOCUS datasets to prevent silent data loss ([#2096](https://github.com/microsoft/finops-toolkit/issues/2096)).
- **Fixed**
  - Fixed hardcoded Kusto DNS suffix to use an environment-aware lookup map with correct values for all supported clouds ([#2081](https://github.com/microsoft/finops-toolkit/pull/2081)).
  - Fixed incorrect Azure China ADX DNS suffix (`kusto.chinacloudapi.cn` → `kusto.windows.cn`) ([#2081](https://github.com/microsoft/finops-toolkit/pull/2081)).
  - Fixed `createUiDefinition.json` storage URL validation to accept sovereign cloud storage suffixes ([#2081](https://github.com/microsoft/finops-toolkit/pull/2081)).
  - Fixed `gitapp.hub.com` typo in ADF linked service URL ([#2081](https://github.com/microsoft/finops-toolkit/pull/2081)).
  - Fixed Init-DataFactory deployment script failing when an Event Grid subscription is already provisioning by checking subscription status before attempting subscribe/unsubscribe and polling separately for completion ([#1996](https://github.com/microsoft/finops-toolkit/issues/1996)).
  - Fixed `msexports_ExecuteETL` pipeline failing on empty export files by adding a row count check ([#1535](https://github.com/microsoft/finops-toolkit/issues/1535)).
  - Fixed Data Explorer dashboard cost and savings KPIs producing invalid sums in multi-billing-currency tenants by adding a Currency parameter that scopes tile queries to a single currency ([#2093](https://github.com/microsoft/finops-toolkit/issues/2093)).
  - Fixed hub deployment failure in US Government cloud regions caused by missing region-to-time-zone mappings and an invalid default value for Data Factory schedule triggers ([#2087](https://github.com/microsoft/finops-toolkit/issues/2087)).

### [Power BI reports](power-bi/reports.md) v14

- **Fixed**
  - Fixed Power BI storage report refresh errors caused by unrecognized `Term` values like `P10Y` (10-year reservations) in pricesheet exports ([#2106](https://github.com/microsoft/finops-toolkit/issues/2106)).

### [FinOps workbooks](workbooks/finops-workbooks-overview.md) v14

- **Fixed**
  - Fixed broken feedback link in the Optimization workbook that was returning a 404 error ([#1673](https://github.com/microsoft/finops-toolkit/issues/1673)).
    - Removed the Office Forms feedback link and consolidated feedback to use the GitHub issues link.
  - Excluded dev/test subscriptions from Azure Hybrid Benefit reports to align with licensing requirements ([#1819](https://github.com/microsoft/finops-toolkit/issues/1819)).
    - Azure Hybrid Benefit doesn't apply to Dev/Test resources as Windows licenses are already covered by Visual Studio subscriptions.
  - Fixed Azure Hybrid Benefit reports to include Windows VMs from all publishers, not just Microsoft-published images ([#1793](https://github.com/microsoft/finops-toolkit/issues/1793)).

### [Optimization engine](optimization-engine/overview.md) v14

- **Changed**
  - Upgraded the Azure EA/MCA Pricesheet download API version used by the pricesheet export runbook (previously used version is being deprecated June 1, 2026).
  - Improved retail prices export runbook resilience with API request retry logic, streaming each response page directly to CSV to reduce memory usage, and periodic progress logging during long exports ([#2102](https://github.com/microsoft/finops-toolkit/pull/2102)).
  - Streaming each retail prices API response page directly to CSV instead of collecting the full dataset in memory, reducing memory usage during long exports.
  - Added periodic progress logging during long retail prices exports, configurable via the `AzureOptimization_RetailPricesProgressEveryPages` automation variable (default: 25 pages).

### [PowerShell module](powershell/powershell-commands.md) v14

- **Added**
  - Added `-WhatIf` support for resource provider registration in [New-FinOpsCostExport](powershell/cost/new-finopscostexport.md).
- **Fixed**
  - Fixed inverted verbose logging in [Start-FinOpsCostExport](powershell/cost/start-finopscostexport.md) that showed blank dates when a date range was specified.

### [Open data](open-data.md) v14

**[Commitment discount eligibility](open-data.md#commitment-discount-eligibility)**

- **Added**
  - Added a new [Commitment discount eligibility](open-data.md#commitment-discount-eligibility) dataset with pre-computed reservation and savings plan eligibility per meter, sourced from the Azure Retail Prices API.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download](https://github.com/microsoft/finops-toolkit/releases/tag/v14)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v13...v14)
<!-- prettier-ignore-end -->

<br>

## v13 Update 1

_Released February 11, 2026_

This release is a minor patch to fix a bug in FinOps hub managed exports and the PowerShell Deploy-FinOpsHub command. If you are experiencing issues with managed exports in FinOps hubs v13, update to the latest v13 release. We are documenting this as a new patch release for transparency. If you downloaded **finops-hub.bicep** before February 11, 2026, update to the latest version.

### [FinOps hubs](hubs/finops-hubs-overview.md) v13 Update 1

- **Fixed**
  - Fixed incorrect PriceSheet export dataset version in managed exports to 2023-05-01.

### [PowerShell module](powershell/powershell-commands.md) v13 Update 1

- **Added**
  - Added [Deploy-FinOpsHub](powershell/hubs/Deploy-FinOpsHub.md) parameters for all remaining Bicep template options: `-EnablePurgeProtection`, `-EnableManagedExports`, `-FabricQueryUri`, `-FabricCapacityUnits`, `-TagsByResource`, `-ScopesToMonitor`, `-ExportRetentionInDays`, and `-IngestionRetentionInMonths`.
- **Fixed**
  - Fixed [Deploy-FinOpsHub](powershell/hubs/Deploy-FinOpsHub.md) failing in Cloud Shell and Linux environments due to missing TEMP environment variable (required by Bicep CLI) and cleanup errors masking the real problem ([#665](https://github.com/microsoft/finops-toolkit/issues/665)).

<br>

## v13

_Released January 31, 2026_

### [Implementing FinOps guide](../implementing-finops-guide.md) v13

- **Added**
  - Added [Data Lake Storage connectivity options](data-lake-storage-connectivity.md) documentation covering tools and services beyond Power BI.
  - Added troubleshooting guidance for [Data Explorer ingestion errors](help/errors.md#dataexploreringestionfailed), including the SEM0080 "Ingestion Failed" semantic error.
- **Changed**
  - Updated FOCUS converter documentation for newly added fields in the FOCUS 1.2-preview specification, including ServiceSubcategory, InvoiceId, PricingCurrency, and SkuMeter.
  - Removed Azure TCO calculator references for tool retirement on August 31, 2025.

### [FinOps hubs](hubs/finops-hubs-overview.md) v13

- **Added**
  - Added optional `enablePurgeProtection` parameter (default: `false`) to enable Key Vault purge protection for compliance with Azure Landing Zone policies ([#1067](https://github.com/microsoft/finops-toolkit/issues/1067)).
  - Added documentation for [how to remove private networking](hubs/private-networking.md#removing-private-networking) and switch back to public access to reduce costs ([#1342](https://github.com/microsoft/finops-toolkit/issues/1342)).
  - Added troubleshooting guidance for [ErrorCodeNotString](help/errors.md#errorcodenotstring), [DataExplorerPostIngestionDropFailed](help/errors.md#dataexplorerpostingestiondropfailed), and [DataExplorerPreIngestionDropFailed](help/errors.md#dataexplorerpreingestiondropfailed) errors.
- **Changed**
  - Reorganized Bicep modules into separate apps.
  - Changed the User Access Administrator role to RBAC Administrator and moved it to the Managed Exports app ([#1946](https://github.com/microsoft/finops-toolkit/issues/1946)).
  - Updated [Configure scopes documentation](hubs/configure-scopes.md) to clarify support for multiple Azure scopes and cross-cloud data ingestion.
  - Optimized trigger management script with retry logic and improved logging.
- **Fixed**
  - Fixed ADF triggers not starting after deployment.
  - Fixed ADF pipeline dependency logic to properly handle both array and non-array scope configurations.
  - Fixed `config_InitializeHub` pipeline failures caused by GitHub URL redirects and version format mismatches ([#1885](https://github.com/microsoft/finops-toolkit/issues/1885), [#1886](https://github.com/microsoft/finops-toolkit/issues/1886)).
  - Fixed scope generation logic and datatype mismatch (`x_PricingBlockSize`) in InitializeHub pipeline.
  - Fixed Azure Data Explorer dashboard queries by converting `todecimal(0)` to `toreal(0)` for KQL compatibility ([#1893](https://github.com/microsoft/finops-toolkit/issues/1893)).
  - Fixed `Costs_v1_2` function producing duplicate records when Services table contains multiple entries for the same resource type.
  - Fixed backward compatibility in `Costs_transform_v1_2()` to support Cost Management exports that predate FOCUS 1.2.
  - Fixed broken link for GitHub Copilot instructions download in [Configure AI documentation](hubs/configure-ai.md) ([#1803](https://github.com/microsoft/finops-toolkit/issues/1803)).

### [Power BI reports](power-bi/reports.md) v13

- **Added**
  - Added export requirements sections to all Power BI report documentation pages to clarify which Cost Management exports are needed for each report.
  - Added Azure Resource Graph as an explicit requirement for governance and workload optimization reports.
  - Added `CapacityReservationId` and `CapacityReservationStatus` columns in storage-based Power BI reports ([#1836](https://github.com/microsoft/finops-toolkit/issues/1836)).
- **Fixed**
  - Fixed tag expansion when tag names contain special characters like colons.
  - Fixed unattached disks count in the workload optimization report to show only truly unattached disks ([#1896](https://github.com/microsoft/finops-toolkit/issues/1896)).
  - Fixed "Number of Months" parameter calculation that was excluding the first 5 days of data ([#1833](https://github.com/microsoft/finops-toolkit/issues/1833)).
  - Fixed EA department scope failing on price sheet export by skipping unsupported scopes ([#1870](https://github.com/microsoft/finops-toolkit/issues/1870)).

### [Optimization engine](optimization-engine/overview.md) v13

- **Changed**
  - Changed default SQL database backup redundancy to LRS for improved cost efficiency and compatibility with non-paired Azure regions.
- **Fixed**
  - Fixed reservations-related workbooks by replacing Instance Size Flexibility ratios CSV vanity URL ([#1810](https://github.com/microsoft/finops-toolkit/issues/1810)).
  - Fixed underutilized disks recommendations not being generated for Premium SSD V2 disks ([#1831](https://github.com/microsoft/finops-toolkit/issues/1831)).
  - Fixed retail prices export runbook to fail explicitly when the API returns no records for the configured filter, avoiding silent no-op runs.
  - Small documentation improvements and fixes to broken links.
- **Changed**
  - Improved retail prices export runbook resilience by adding API request retry logic and streaming each response page directly to CSV to reduce memory usage. Added periodic progress logging during long exports.

### [FinOps workbooks](workbooks/finops-workbooks-overview.md) v13

#### [Optimization workbook](workbooks/optimization.md) v13

- **Fixed**
  - Fixed SQL Managed Instance vCores displaying incorrect values in the AHB workbook by changing vCores from string to integer type ([#1877](https://github.com/microsoft/finops-toolkit/issues/1877)).

### [PowerShell module](powershell/powershell-commands.md) v13

- **Added**
  - Added `-Format` and `-CompressionMode` parameters to [New-FinOpsCostExport](powershell/cost/New-FinOpsCostExport.md) to support Parquet format and gzip/snappy compression ([#1074](https://github.com/microsoft/finops-toolkit/issues/1074)).

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download](https://github.com/microsoft/finops-toolkit/releases/tag/v13)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v12...v13)
<!-- prettier-ignore-end -->

<br>

## v12

_Released July 16, 2025_

### [Implementing FinOps guide](../implementing-finops-guide.md) v12

- **Added**
  - Created a script to generate a template FOCUS conformance document.
- **Changed**
  - Updated FOCUS documentation to align to the 1.2-preview dataset from Cost Management.

### [FinOps hubs](hubs/finops-hubs-overview.md) v12

- **Added**
  - Added full support for FOCUS 1.2 in Azure Data Explorer and Microsoft Fabric across [all managed datasets](hubs/data-model.md#managed-datasets-in-finops-hubs).
    - This adds support for ingesting the Cost Management 1.2-preview FOCUS dataset version.
    - When FOCUS 1.0 or 1.0-preview data is ingested, it will be converted to FOCUS 1.2. Historical data will remain in the `*_final_v1_0` tables.
    - All unversioned Hub database functions, like `Costs()`, will include added and removed columns.
    - New versioned Hub database functions, like `Costs_v1_2()`, were added based on the FOCUS 1.2 schema changes.
    - Make sure you use the 1.0 functions, like `Costs_v1_0()`, to avoid breaking changes between FOCUS versions.
    - This is **not** a breaking change if you are following the prescribed guidance of using versioned functions.
    - This change does not include Power BI and Data Explorer dashboard updates. Those are still using the `*_v1_0` functions.
  - Added new columns to the [Costs managed dataset](hubs/data-model.md#costs-managed-dataset):
    - Alibaba FOCUS extended columns: `x_BillingItemCode`, `x_BillingItemName`, `x_CommodityCode`, `x_CommodityName`, `x_InstanceID`.
    - Tencent FOCUS extended columns: `x_ComponentName`, `x_ComponentType`, `x_ExportTime`, `x_OwnerAccountID`, `x_SubproductName`.
    - Discount percentage columns: `x_NegotiatedDiscountPercent`, `x_CommitmentDiscountPercent`, `x_TotalDiscountPercent`.
    - Savings columns: `x_NegotiatedDiscountSavings`, `x_CommitmentDiscountSavings`, `x_TotalSavings`.
    - Commitment discount utilization columns: `x_CommitmentDiscountUtilizationAmount`, `x_CommitmentDiscountUtilizationPotential`.
    - Azure Hybrid Benefit columns: `x_SkuLicenseQuantity`, `x_SkuLicenseStatus`, `x_SkuLicenseType`, `x_SkuLicenseUnit`.
    - SKU property columns: `x_SkuCoreCount`, `x_SkuInstanceType`, `x_SkuOperatingSystem`.
    - `x_ConsumedCoreHours` to track total core hours for the charge by multiplying `ConsumedQuantity` by `x_SkuCoreCount`.
    - `x_SourceValues` to track data changes during FinOps toolkit data ingestion.
    - Start Azure Data Explorer automatically if stopped when data is added to the ingestion container ([#1371](https://github.com/microsoft/finops-toolkit/issues/1371)).
  - Changed VNet CIDR validation to accept any subnet size from /8 to /26 (minimum /26 required) ([#1668](https://github.com/microsoft/finops-toolkit/issues/1668)).
  - Added new properties to the [Recommendations managed dataset](hubs/data-model.md#recommendations-managed-dataset) to support custom recommendations.
  - Start Azure Data Explorer automatically if stopped when data is added to the ingestion container ([#1371](https://github.com/microsoft/finops-toolkit/issues/1371)).
  - Added a new **enableManagedExports** parameter to support disabling managed exports and not requiring the ability to assign the User Access Administrator role to a hub identity ([#1600](https://github.com/microsoft/finops-toolkit/issues/1600)).
  - Document [how savings are calculated](hubs/savings-calculations.md) and how to troubleshoot negative savings.
- **Changed**
  - Changed all `decimal` columns to use `real` in raw and v1_2 tables and functions for improved performance.
  - Updated the Data Explorer dashboard to use the v1_2 schema.

### [Power BI reports](power-bi/reports.md) v12

- **Added**
  - Added a new exec summary page to the [Cost Summary report](power-bi/cost-summary.md) that shows top subscriptions, services, and resource groups for exec level view.
- **Changed**
  - Added an invoice ID filter to the [Microsoft Customer Agreement (MCA) invoice recon page](power-bi/invoicing.md#invoice-recon-mca) in the Invoicing and chargeback report.
  - Renamed the Summary page to Running total in the [Cost Summary report](power-bi/cost-summary.md).
  - Updated the KQL reports to use the FinOps hubs v1_2 schema.
- **Fixed**
  - Correctly detect the hub version in the [Data ingestion report](power-bi/data-ingestion.md).

### [Optimization engine](optimization-engine/overview.md) v12

- **Fixed**
  - Link to recommendations Power BI report in MS Learn documentation ([#1614](https://github.com/microsoft/finops-toolkit/issues/1730)).
  - Aka.ms links to point to the latest version of documentation articles in MS Learn.

### [PowerShell module](powershell/powershell-commands.md) v12

- **Changed**
  - Updated the latest API version to 2025-03-01 in all Cost Management export commands.
  - Updated the default FOCUS export version to "1.2-preview" in the [New-FinOpsCostExport command](powershell/cost/new-finopscostexport.md).

### [Open data](open-data.md) v12

**[Resource types](open-data.md#resource-types)**

- **Added**
  - Added 9 new Microsoft.Discovery resource types.
  - Added the following resource types:
    - microsoft.azurestackhci/clusters/updates/updateruns
    - microsoft.azurestackhci/clusters/updatesummaries
    - microsoft.hybridcompute/arcgatewayassociatedresources
    - microsoft.insights/datacollectionrulesresources
    - microsoft.loadtestservice/playwrightworkspaces
    - microsoft.logic/templates
    - microsoft.machinelearningservices/aistudiocreate
    - microsoft.machinelearningservices/workspacescreate
    - microsoft.maintenance/maintenanceconfigurationsaumbladeresource
    - microsoft.updatemanager/updaterules
    - microsoft.workloads/workloadinstance
- **Changed**
  - Updated the following resource types:
    - microsoft.azurestackhci/devicepools
    - microsoft.discovery/storages
    - microsoft.discovery/supercomputers
    - microsoft.discovery/workspaces
    - microsoft.elastic/monitors
    - microsoft.network/loadbalancers
    - microsoft.weightsandbiases/instances

**[Services](open-data.md#services)**

- **Added**
  - Mapped the following resource types to their respective services:
    - microsoft.durabletask/schedulers
    - microsoft.edge/contexts

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download](https://github.com/microsoft/finops-toolkit/releases/tag/v12)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v0.11...v12)
<!-- prettier-ignore-end -->

<br>

## v0.11

_Released June 2, 2025_

### [Implementing FinOps guide](../implementing-finops-guide.md) v0.11

- **Added**
  - Documented a new FOCUS 1.0 conformance gap where **ServiceName** may be empty for some purchases and adjustments.

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.11

- **Added**
  - Added instructions to tune GitHub Copilot Agent mode for FinOps hubs.
  - Top 10 request: Added architecture diagram to documentation ([#401](https://github.com/microsoft/finops-toolkit/issues/401)).
  - Added support for ingesting actual/amortized cost from the Microsoft internal C360 tool.
    - This does not support Cost Management actual/amortized data, but that can be added. Please submit a [feature request](https://aka.ms/ftk/ideas), if desired.
  - Added support for backporting FOCUS 1.2 into the existing FOCUS 1.0 schema.
    - This is a short-term solution to avoid errors if FOCUS 1.2 exports are created.
    - This has not been fully tested as FOCUS 1.2 exports are not available yet.
- **Changed**
  - Merged vnet and core-network modules into infrastructure.bicep (no functional changes).
  - Moved telemetry setting into internal config settings object.
  - Redesigned the [FinOps hubs upgrade guide](hubs/upgrade.md) to be easier to follow.
  - Updated the [compatibility guide](hubs/compatibility.md) for 0.9-11.
- **Fixed**
  - Address new data quality issues with data ingested into Data Explorer:
    - Fix BillingPeriodStart and BillingPeriodEnd to always be at the start of the month.

### [Power BI reports](power-bi/reports.md) v0.11

- **Added**
  - Added a new [Invoicing and chargeback report](power-bi/invoicing.md) that shows billed cost breakdowns, chargeback, and invoice recon pages.
  - Added a new [Usage analysis page](power-bi/cost-summary.md#usage-analysis) that shows usage over time compared to cost for a specific unit.
  - Added a new [Commitment discount utilization page](power-bi/rate-optimization.md#commitment-discount-utilization) that shows commitment discount utilization over time.
  - Added a new [Commitment discount resources page](power-bi/rate-optimization.md#commitment-discount-resources) that shows the resources that were covered by a specific commitment discount.
- **Fixed**
  - Fixed inconsistent numbers in the running total chart caused by date handling issues ([#1614](https://github.com/microsoft/finops-toolkit/issues/1614))

### [FinOps alerts](alerts/finops-alerts-overview.md) v0.11

- **Added**
  - Added telemetry to the FinOps alerts template to track usage and bugs.
    - Telemetry is not personally identifiable and only used to improve the template.
    - Disable telemetry by setting the **enableDefaultTelemetry** parameter to **false**.

### [Optimization engine](optimization-engine/overview.md) v0.11

- **Changed**
  - Upgraded Azure Resource Manager SQL Server name availability API version, used by the engine deployment script, due to upcoming deprecation of 2014-04-01 version.

### [PowerShell module](powershell/powershell-commands.md) v0.11

- **Fixed**
  - Fixed an error in the [Start-FinOpsCostExport command](powershell/cost/start-finopscostexport.md) ([#884](https://github.com/microsoft/finops-toolkit/issues/884), [#988](https://github.com/microsoft/finops-toolkit/issues/988))
  - Suppressed upcoming breaking changes warning for the Get-AzAccessToken cmdlet ([#987](https://github.com/microsoft/finops-toolkit/issues/987)).

### [Open data](open-data.md) v0.11

**[Pricing units](open-data.md#pricing-units)**

- **Added**
  - Added the "10 Seconds" unit of measure.

**[Resource types](open-data.md#resource-types)**

- **Added**
  - Added 4 new Microsoft.AszLabHardware resource types.
  - Added 3 new Microsoft.AzureCloudMetadata resource types.
  - Added 3 new Microsoft.Discovery resource types.
  - Added 2 new Microsoft.DocumentDB resource types.
  - Added 3 new Microsoft.Premonition resource types.
  - Added 2 new Microsoft.StorageHub resource types.
  - Added the following resource types:
    - microsoft.app/agents
    - microsoft.cognitiveservices/accounts/projects
    - microsoft.containerservice/managedclusters/managednamespaces
    - microsoft.management/servicegroups
    - microsoft.network/privatednszones/virtualnetworklinks
    - microsoft.web/logicappstemplate
    - oracle.database/basedb
- **Changed**
  - Updated the following resource types:
    - microsoft.azurestackhci/networksecuritygroups
    - microsoft.cache/redisenterprise
    - microsoft.cognitiveservices/accounts
    - microsoft.dashboard/dashboards
    - microsoft.datareplication/replicationvaults
    - microsoft.deviceregistry/schemaregistries
    - microsoft.devtestlab/labs/virtualmachines
    - microsoft.documentdb/fleets
    - microsoft.fileshares/fileshares
    - microsoft.healthdataaiservices/deidservices
    - microsoft.machinelearningservices/aistudio
    - microsoft.mission/approvals
    - microsoft.mission/virtualenclaves/enclaveendpoints
    - microsoft.mission/virtualenclaves/workloads
    - microsoft.monitor/pipelinegroups
    - microsoft.sovereign/landingzoneaccounts
    - microsoft.storagediscovery/storagediscoveryworkspaces
    - oracle.database/networkanchors
    - oracle.database/resourceanchors

**[Services](open-data.md#services)**

- **Added**
  - Added a service mapping for microsoft.premonition/libraries.
  - Add service mappings to separate App Service and Functions.
  - Mapped the following resource types to their respective services:
    - microsoft.batch/batchaccounts/pools
    - microsoft.compute/galleries/images/versions
    - microsoft.compute/virtualmachinescalesets/virtualmachines
    - microsoft.compute/virtualmachinescalesets/virtualmachines/networkinterfaces/ipconfigurations/publicipaddresses
    - microsoft.datafactory/factories/pipelines
    - microsoft.datafactory/factories/triggers
    - microsoft.netapp/netappaccounts/capacitypools
    - microsoft.network/dnsresolvers/outboundendpoints
    - microsoft.network/networkwatchers/connectionmonitors
    - microsoft.network/networkwatchers/flowlogs
    - microsoft.network/networkwatchers/networkwatcher_canadacentral
    - microsoft.search/searchservices/sharedprivatelinkresources
    - microsoft.sql/longtermretentionservers/longtermretentiondatabases
    - microsoft.storage/storageaccounts/blobservices
    - microsoft.storage/storageaccounts/fileservices
    - microsoft.storage/storageaccounts/queueservices
    - microsoft.storage/storageaccounts/tableservices
    - microsoft.synapse/workspaces/bigdatapools
    - microsoft.synapse/workspaces/kustopools
    - microsoft.synapse/workspaces/sqlpools
    - microsoft.web/sites/slots

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download](https://github.com/microsoft/finops-toolkit/releases/tag/v0.11)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v0.10...v0.11)
<!-- prettier-ignore-end -->

<br>

## v0.10

_Released May 4, 2025_

### [Implementing FinOps guide](../implementing-finops-guide.md) v0.10

- **Changed**
  - Updated FinOps Framework domains, principles, capabilities, and scopes to reflect the 2025 updates.

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.10

- **Added**
  - Top 10 request: Added support for connecting FinOps hubs to Microsoft Fabric Real-Time Intelligence.
  - Added support for Azure Gov and Azure operated by 21Vianet.
  - Expand deployment steps into a dedicated [Create and update FinOps hubs tutorial](hubs/deploy.md).
  - Created new bicep modules to support extensibility:
    - The **hub-app** module creates resources and tracks telemetry when an app is deployed.
    - The **hub-storage** module creates containers in the hub storage account.
    - The **hub-event-trigger** module creates a trigger in the hub Data Factory instance.
    - The **hub-database** module runs KQL scripts in the Data Explorer database.
    - The **hub-vault** module adds secrets to the hub vault.
  - Workaround subnets reordering and bicep limitation.
- **Fixed**
  - Address new data quality issues with data ingested into Data Explorer:
    - Fix x_EffectiveUnitPrice when it's calculated and there is a rounding error compared to x_BilledUnitPrice or ContractedUnitPrice.
    - Calculate PricingQuantity and ConsumedQuantity when there is cost but no quantity.
    - Set ListCost based on ContractedCost or ListUnitPrice when not specified.
    - Replaced "-2" and "Unassigned" values in the x_InvoiceSectionId and x_InvoiceSectionName columns.
    - Add new x_SourceChanges checks for "MissingConsumedQuantity", "MissingPricingQuantity", and "XEffectiveUnitPriceRoundingError".

### [Power BI reports](power-bi/reports.md) v0.10

- **Added**
  - Added support for Azure Gov and Azure operated by 21Vianet.
  - Documented that SAS tokens may require configuration at the storage account (and not a container) level ([#1418](https://github.com/microsoft/finops-toolkit/issues/1418#issuecomment-2834146702)).
  - Documented additional errors and mitigation steps.
- **Changed**
  - Updated documentation to clarify the ADLS storage requirement.
- **Fixed**
  - Reduced data amount in the NetworkSecurityGroups query to avoid size limits ([#1540](https://github.com/microsoft/finops-toolkit/issues/1540)).
  - Disabled the PolicyDefinitions query due to size limits ([#1539](https://github.com/microsoft/finops-toolkit/issues/1539)).
  - Removed the Virtual machines page in the Workload optimization report ([#1519](https://github.com/microsoft/finops-toolkit/issues/1519)).
  - Updated Resource Graph queries to handle no results ([#1550](https://github.com/microsoft/finops-toolkit/issues/1550)).
  - Fixed reservation recommendation query for raw MCA exports ([#1530](https://github.com/microsoft/finops-toolkit/issues/1530)).
  - Fixed a parsing issue with the HubScopes query ([#1521](https://github.com/microsoft/finops-toolkit/issues/1521)).
  - Added a "Remove Duplicate Resource IDs" parameter to work around a bug in Azure Resource Graph ([#1541](https://github.com/microsoft/finops-toolkit/issues/1541)).
    - This parameter is not recommended as it may return incorrect or incomplete data.
    - If you receive this error, please file a support request against the Azure Resource Graph team to resolve the bug creating duplicate rows.

### [FinOps alerts](alerts/finops-alerts-overview.md) v0.10

- **Fixed**
  - Update the `id` property for the managedApi to a valid scope.
    - This caused a deployment error because the path could not be deserialized.

### [Optimization engine](optimization-engine/overview.md) v0.10

- **Fixed**
  - Fixed issue with `Remediate-LongDeallocatedVMsFiltered` runbook that was skipping the remediation of eligible VMs due to `Az.Compute` module breaking changes ([#1456](https://github.com/microsoft/finops-toolkit/issues/1456)).
  - Fixed issue with the Reservations Usage workbook that was listing multiple display names for the same reservation in case its name changed over the course of the lookback period ([#1455](https://github.com/microsoft/finops-toolkit/issues/1455)).
  - Fixed issue with the `Recommend-AdvisorCostAugmentedToBlobStorage` runbook that was failing when Azure Advisor recommends virtual machine right-sizing for SKUs with large disk throughput capabilities ([#1526](https://github.com/microsoft/finops-toolkit/issues/1526)).
  - Fixed issue with deployment script that was using a retired and no longer needed Log Analytics workspace naming validation endpoint ([#1529](https://github.com/microsoft/finops-toolkit/issues/1529)).

### [PowerShell module](powershell/powershell-commands.md) v0.10

- **Added**
  - Documented the [Add-FinOpsServicePrincipal PowerShell command](powershell/cost/Add-FinOpsServicePrincipal.md).
- **Changed**
  - Updated the [Start-FinOpsCostExport](powershell/cost/Start-FinOpsCostExport.md) examples to include the `-Scope` parameter ([#1495](https://github.com/microsoft/finops-toolkit/issues/1495)).

### [Open data](open-data.md) v0.10

**[Pricing units](open-data.md#pricing-units)**

- **Added**
  - Added the "100000000 /Day" unit of measure.

**[Regions](open-data.md#regions)**

- **Added**
  - Added the "ussgovarizona" region.

**[Resource types](open-data.md#resource-types)**

- **Added**
  - Added 7 Microsoft.ApplicationMigration resource types.
  - Added 20 Microsoft.Migrate resource types.
  - Added the following resource types:
    - microsoft.azurecis/azcopies
    - microsoft.billingbenefits/credits
    - microsoft.billingbenefits/discounts
    - microsoft.containerservice/managedclusters/namespaces
    - microsoft.netapp/netappaccounts/backuppolicies
    - microsoft.quantum/provideraccounts
    - microsoft.relationships/servicegrouprelationships
    - microsoft.resources/virtualsubscriptionsforresourcepicker
    - microsoft.saashub/saasresources
    - microsoft.sentinelplatformservices/sentinelplatformservices
    - oracle.database/networkanchors
    - oracle.database/resourceanchors
- **Changed**
  - Updated the following resource types:
    - dell.storage/filesystems
    - lambdatest.hyperexecute/organizations
    - microsoft.billingbenefits/maccs
    - microsoft.cache/redisenterprise
    - microsoft.codesigning/codesigningaccounts
    - microsoft.fileshares/fileshares
    - microsoft.hardwaresecuritymodules/cloudhsmclusters
    - microsoft.kubernetes/connectedclusters
    - microsoft.liftrpilot/organizations
    - mongodb.atlas/organizations

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download](https://github.com/microsoft/finops-toolkit/releases/tag/v0.10)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v0.9...v0.10)
<!-- prettier-ignore-end -->

<br>

## v0.9 Update 1

_Released April 7, 2025_

This release is a minor patch to fix the FinOps hub deployment and the Power BI Rate optimization reports for storage. These files were updated in the existing 0.9 release. We are documenting this as a new patch release for transparency. If you downloaded **finops-hub.bicep**, **PowerBI-storage.zip**, or **PowerBI-demo.zip** between April 4-7, 2025, please update to the latest version.

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.9 Update 1

- **Fixed**
  - Removed a reference to old columns that are no longer applicable.
    - This may have caused new deployments to fail on April 4. Upgrades were not affected.

### [Power BI reports](power-bi/reports.md) v0.9 Update 1

- **Fixed**
  - Fixed the column type for the x_BreakEvenDate column in Power BI reports.

<br>

## v0.9

_Released April 4, 2025_

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.9

- **Added**
  - Added support for MCA reservation recommendation exports.
  - Added support for multiple reservation recommendation exports to support shared and single recommendations for all services and lookback periods.
  - Managed exports now create price, reservation detail, reservation transaction, and VM reservation recommendation exports.
  - Address new data quality issues with data ingested into Data Explorer:
    - Change `BillingAccountId` to be lowercase in both the cost and price datasets.
    - Change `CommitmentDiscountId` to be lowercase in the cost dataset.
    - Handle `x_BillingProfileId` case-sensitivity for the cost/price join (without changing data).
    - Set `ContractedCost` to `EffectiveCost` when `ContractedCost` is 0 or empty and both unit prices match to avoid rounding errors when calculating cost.
    - Set `ContractedCost` to `EffectiveCost` when `ContractedCost` and `ContractedUnitPrice` are both 0 or empty.
    - Set `ListCost` to `ContractedCost` when `ListCost` is 0 or empty and both unit prices match to avoid rounding errors when calculating cost.
    - Set `ListCost` to `ContractedCost` when `ListCost` and `ListUnitPrice` are both 0 or empty.
  - Documented the roles that will be assigned as part of the deployment in the [template details](./hubs/template.md).
- **Changed**
  - Changed the deployment template to only deploy Key Vault when configured as a remote hub.
    - This will not remove existing Key Vault instances. Please delete them manually if not using this instance as a remote (secondary) hub.
  - Added a new Data ingestion > Data quality section into the Data Explorer dashboard with a summary of missing and incorrect costs.
- **Fixed**
  - Added resource-specific tags to the stop all triggers deployment script ([#1330](https://github.com/microsoft/finops-toolkit/issues/1330)).
  - Updated the deployment script to set the settings.json scopes property to an array ([#1237](https://github.com/microsoft/finops-toolkit/issues/1237)).
  - Fixed an issue where the Data Explorer cluster could not update when re-deployed ([#1350](https://github.com/microsoft/finops-toolkit/issues/1350)).
  - Removed spaces from the MCA reservation recommendations export column names ([#1317](https://github.com/microsoft/finops-toolkit/issues/1317)).
  - Changed how reservations are summarized to ensure the latest version of each recommendation is displayed. ([#1408](https://github.com/microsoft/finops-toolkit/issues/1408)).
  - Improved how recommendation dates are calculated ([#1388](https://github.com/microsoft/finops-toolkit/issues/1388)).
  - Fixed an issue where reservation recommendations were being duplicated for the Canada Central region.
  - Fixed an issue where Recommendations.x_IngestionTime is not being populated in Data Explorer.
- **Removed**
  - Removed the Managed Identity Contributor permission assigned to managed identities used during the deployment ([#1248](https://github.com/microsoft/finops-toolkit/issues/1248)).
    - The deployment cannot remove role assignments. You can safely remove role assignments from the managed identities to limit access.
    - Please do not delete the managed identities. Deleting managed identities can result in errors during upgrades.
  - Removed the trusted external tenants setting due to an error causing redeployments to fail. Please enable this after deploying FinOps hubs the first time.

### [Power BI reports](power-bi/reports.md) v0.9

**General**

- **Added**
  - Top 10 request: Added support for promoted tags with spaces in the tag key.
- **Changed**
  - Updated the savings columns to exclude rows where costs are missing or incorrect.
  - Disabled the **Deprecated: Perform Extra Query Optimizations** parameter by default ([#1380](https://github.com/microsoft/finops-toolkit/issues/1380)).
    - This parameter will be removed on or after July 1, 2025.
    - If you rely on this setting, please [create an issue in GitHub](https://aka.ms/ftk/ideas) and let us know what you need.
  - Improved readability and performance of the Disks query.
- **Fixed**
  - Fixed the "The import Storage URL matches no exports" error ([#1344](https://github.com/microsoft/finops-toolkit/issues/1344)).
  - Updated all Resource Graph queries to address the 'properties...' column not found error ([#1357](https://github.com/microsoft/finops-toolkit/issues/1357)).

**[Rate optimization](power-bi/rate-optimization.md)**

- **Added**
  - Added support for MCA reservation recommendation exports.
  - Top 10 request: Show break-even point calculation for reservation recommendations. ([#406](https://github.com/microsoft/finops-toolkit/issues/406)).
- **Fixed**
  - Fixed core count double-counting on the Hybrid Benefit page.
  - Fixed savings to include negotiated discounts on the Total savings page.

### [FinOps alerts](alerts/finops-alerts-overview.md) v0.9

- **Added**
  - Overview documentation on how the FinOps alert tool works in the [FinOps alerts overview](./alerts/finops-alerts-overview.md).
  - Configuration steps in the [Configure FinOps alerts](./alerts/configure-finops-alerts.md).
  - FinOps alerts deployment template.

### [Optimization engine](optimization-engine/overview.md) v0.9

- **Fixed**
  - Fixed issue with breaking storage account recommendations when resource tags are duplicated after tag inheritance ([#1430](https://github.com/microsoft/finops-toolkit/issues/1430)).

### [Open data](open-data.md) v0.9

**[Pricing units](open-data.md#pricing-units)**

- **Added**
  - Added the "1K/Day" unit of measure.

**[Regions](open-data.md#regions)**

- **Added**
  - Added the "southcentralus2" region.
- **Fixed**
  - Changed a **Central Canada** reference to **Canada Central**.
    - This may have caused issues or duplication when joined with other datasets.
    - Please check your data for duplicate references to **Central Canada** and **Canada Central**.

**[Resource types](open-data.md#resource-types)**

- **Added**
  - Added 11 Microsoft.IoTOperationsMQ resource types.
  - Added 3 Microsoft.AzureStackHCI resource types.
  - Added 3 microsoft.CleanRoom resource types.
  - Added 3 microsoft.DataReplication resource types.
  - Added 6 Microsoft.DeviceRegistry resource types.
  - Added 14 Microsoft.Media resource types.
  - Added 4 Microsoft.Workloads resource types.
  - Added the following resource types:
    - microsoft.advisor/assessments
    - microsoft.advisor/resiliencyreviews
    - microsoft.appcomplianceautomation/reports/snapshots/controls
    - microsoft.appsecurity/appprotectmanagedrulesetmanifests
    - microsoft.azurearcdata/mysqlserver
    - microsoft.azurearcdata/postgressqlserver
    - microsoft.azurecis/sharedconfigvalues
    - microsoft.billing/billingaccounts/migrations
    - microsoft.dashboard/dashboards
    - microsoft.devhub/templates
    - microsoft.devhub/templates/versions
    - microsoft.documentdb/fleets
    - microsoft.edge/disconnectedoperations
    - microsoft.graph/azureadapplicationprototype
    - microsoft.hdinsight/clusterpools/clusters/instanceviews
    - microsoft.healthplatform/accounts
    - microsoft.logic/integrationserviceenvironments/health
    - microsoft.maintenance/maintenanceconfigurationsbladeresource
    - microsoft.networkcloud/kubernetesclusters/features
    - microsoft.onlineexperimentation/workspaces
    - microsoft.saashub/cloudservices
    - microsoft.secretmanagementsampleprovider/forecasts
    - microsoft.storagediscovery/storagediscoveryworkspaces
    - microsoft.toolchainorchestrator/diagnostics
- **Changed**
  - Updated the following resource types:
    - microsoft.aad/domainservices
    - microsoft.agricultureplatform/agriservices
    - microsoft.compute/virtualmachines/providers/guestconfigurationassignments
    - microsoft.computeschedule/autoactions
    - microsoft.connectedcache/cachenodes
    - microsoft.connectedcache/enterprisecustomers
    - microsoft.edgeorder/bootstrapconfigurations
    - microsoft.edgeorder/virtual_orderitems
    - microsoft.iotfirmwaredefense/workspaces
    - microsoft.manufacturingplatform/manufacturingdataservices
    - microsoft.network/networksecurityperimeters/profiles
    - microsoft.network/p2svpngateways
    - microsoft.network/trafficmanagerprofiles
    - microsoft.network/vpngateways
    - microsoft.operationalinsights/clusters
    - microsoft.sustainabilityservices/calculations
    - microsoft.zerotrustsegmentation/segmentationmanagers
    - mongodb.atlas/organizations
    - oracle.database/exadbvmclusters
    - oracle.database/exascaledbstoragevaults

**[Services](open-data.md#services)**

- **Added**
  - Mapped the "microsoft.cognitiveservices/commitmentplans" resource type to Azure AI Services service.
  - Mapped the "microsoft.deviceregistry/billingcontainers" resource type to Azure IoT Hub service.

**[Dataset examples](open-data.md#dataset-examples)**

- **Added**
  - Added sample data for MCA reservation exports.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download](https://github.com/microsoft/finops-toolkit/releases/tag/v0.9)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v0.8...v0.9)
<!-- prettier-ignore-end -->

<br>

## v0.8 Update 1

_Released February 16, 2025_

This release is a minor patch to fix Power BI reports. These files were updated in the existing 0.8 release. We are documenting this as a new patch release for transparency. If you downloaded **PowerBI-KQL.zip** or **PowerBI-storage.zip** between February 12-15, 2025, please update to the latest version.

### [Power BI reports](power-bi/reports.md) v0.8 Update 1

- **Fixed**
  - Fixed all storage reports that were failing with an "Error converting value (null) to type System.Boolean" error ([#1314](https://github.com/microsoft/finops-toolkit/issues/1314)).
  - Fixed the Reservation recommendations page on the KQL Rate optimization report.
  - Fixed the Unattached disk page on the KQL Workload optimization report.

<br>

## v0.8

_Released February 12, 2025_

### [Implementing FinOps guide](../implementing-finops-guide.md) v0.8

- **Added**
  - Added the Learning FOCUS blog series to the [FOCUS overview doc](../focus/what-is-focus.md).

### [Power BI reports](power-bi/reports.md) v0.8

- **Added**
  - Added experimental feature to populate missing prices/costs.
    - This feature requires Cost Management price sheet exports be created and configured in the same FinOps hub instance or storage path.
    - This feature performs a large join between cost and price datasets and will slow down data refresh times.
    - If you run into any issues with data at scale, please disable the parameter.
    - If you notice prices or costs that are not correct, please [submit an issue in GitHub](https://aka.ms/ftk/ideas). Do not file a support request.
  - Added the Pricing units open dataset to support price sheet data cleanup.
  - Added `PricingUnit` and `x_PricingBlockSize` columns to the **Prices** table.
  - Added Total savings page to the Rate optimization report.
  - Added Effective Savings Rate (ESR) to Cost summary and Rate optimization reports.
- **Changed**
  - Updated the visual design of all storage and KQL reports.
  - Updated the KQL reports to use Direct Query to support larger datasets.
  - Updated storage reports to match the updated visuals from the KQL reports.
  - Expanded the columns in the commitment discount purchases page and updated to show recurring purchases separately.
- **Fixed**
  - Fixed date handling bug that resulted in a "We cannot apply operator >= to types List and Number" error ([#1180](https://github.com/microsoft/finops-toolkit/issues/1180)).
    - Date parsing now uses the report locale. If you run into issues, set the report locale explicitly to the desired format.
- **Deprecated**
  - Cosmetic and informational transforms will be disabled by default in 0.9 and removed on or after July 1, 2025 to improve Power BI performance. If you rely on any of these changes, please let us know by [creating an issue in GitHub](https://aka.ms/ftk/ideas) to request an exemption. This includes:
    - Support for FOCUS 1.0 preview. Please create new FOCUS 1.0 exports and backfill historical data.
    - Fixing `x_SkuTerm` for MCA so it's the number of months rather than a display string.
    - Tracking changes in the `x_SourceChanges` column.
    - Explaining why rows have no cost in the `x_FreeReason` column.
    - Creating `*Unique` name columns for resources, resource groups, subscriptions, and commitment discounts.

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.8

<!-- cSpell:ignore daterange, datestring, monthsago, monthstring, numberstring, resourceid, startofmonth, virtualmachines -->

- **Added**
  - Added Data Explorer dashboard template.
  - Added new KQL functions in Data Explorer:
    - `monthstring(datetime, [length])` returns the name of the month at a given string length (for example, default = "January", 3 = "Jan", 1 = "J").
    - `datestring(datetime, [datetime])` returns a formatted date or date range abbreviated based on the current date (for example, "Jan 1", "Jan-Feb 2025", "Dec 15, 2024-Jan 14, 2025"). This function replaces `daterange()` and improves the return values to fix issues and covers more scenarios.
  - Add `resource_type()` KQL function to map internal resource type IDs to display names.
  - Clean up `ResourceType` values that have internal resource type IDs (for example, microsoft.compute/virtualmachines).
- **Changed**
  - Changed the **enablePublicAccess** parameter to exclude network components.
    - When disabled, a VNet will be created along with the required private endpoints and DNS zones to function in a fully private manner.
  - Updated the default setting for Data Explorer trusted external tenants from "All tenants" to "My tenant only".
    - This change may cause breaking issues for Data Explorer clusters accessed by users from external tenants.
  - Change the Data Explorer `numberstring()` function to support decimal numbers.
  - Updated `CommitmentDiscountUsage_transform_v1_0()` to use `parse_resourceid()`.
  - Update [required permissions](hubs/finops-hubs-overview.md#required-permissions) documentation.
  - Expand details about supported datasets in documentation.
  - Clean up bicep warnings in the FinOps hub deployment template.
- **Deprecated**
  - Deprecated the `daterange()` KQL function. Please use `datestring(datetime, [datetime])` instead.
  - Deprecated the `monthsago()` KQL function. Please use `startofmonth(datetime, [offset])` instead.
- **Fixed**
  - Improved performance and memory consumption in the `parse_resourceid()` function to address out of memory errors during cost data ingestion ([#1188](https://github.com/microsoft/finops-toolkit/issues/1188)).
  - Fixed time zones for Data Factory triggers to resolve issue where triggers wouldn't start due to unrecognized time zone.
  - Fixed an issue where `x_ResourceType` is using the wrong value.
    - This fix resolves the issue for all newly ingested data.
    - To fix historical data, reingest data using the `ingestion_ExecuteETL` Data Factory pipeline.
  - Added missing request body to fix the false positive `config_RunExportJobs` pipeline validation errors in Data Factory ([#1250](https://github.com/microsoft/finops-toolkit/issues/1250)).

### [FinOps workbooks](workbooks/finops-workbooks-overview.md) v0.8

#### [Optimization workbook](workbooks/optimization.md) v0.8

- **Added**
  - Azure Arc Windows license management under the **Commitment Discounts** tab.
- **Fixed**
  - Enabled "Export to CSV" option on the **Idle backups** query.
  - Corrected VM processor details on the **Compute** tab query.

### [Optimization engine](optimization-engine/overview.md) v0.8

- **Added**
  - Improved multi-tenancy support with Azure Lighthouse guidance ([#1036](https://github.com/microsoft/finops-toolkit/issues/1036)).

### [PowerShell module](powershell/powershell-commands.md) v0.8

- **Added**
  - Added explicit `-CommitmentDiscountScope`, `-CommitmentDiscountResourceType`, and `-CommitmentDiscountLookback` parameters to the [New-FinOpsCostExport command](powershell/cost/New-FinOpsCostExport.md) for reservation recommendations.
  - Added explicit `-SystemAssignedIdentity` switch parameter to the [New-FinOpsCostExport command](powershell/cost/New-FinOpsCostExport.md) to enable system-assigned identity.
  - Updated the [Remove-FinOpsHub command](powershell/hubs/Remove-FinOpsHub.md) to show a list of resources before confirming delete.
    - The name of each deleted resource is printed for better visibility during the deletion process.
    - Added ability to confirm all deletions using a `-Force` parameter or "Yes to All" option ([#1187](https://github.com/microsoft/finops-toolkit/issues/1187)).
- **Changed**
  - Updated the following `RunHistory` array item properties in [Get-FinOpsCostExport command](powershell/cost/Get-FinOpsCostExport.md) outputs:
    - Renamed `Id` to `ResourceId`
    - Renamed `StartTime` to `RunStartTime`
    - Renamed `EndTime` to `RunEndTime`
    - Added `RunId` with the GUID export run ID
    - Added `QueryStartDate` with the first day of the exported data
    - Added `QueryEndDate` with the last day of the exported data
    - Added `ErrorCode` with the error code of the run, if applicable
    - Added `ErrorMessage` with the error message of the run, if applicable
  - Fixed the following [Get-FinOpsCostExport command](powershell/cost/Get-FinOpsCostExport.md) outputs:
    - `DatasetVersion` string
    - `DatasetFilters` object
    - `OverwriteData` flag
    - `PartitionData` flag
    - `CompressionMode` flag
    - `RunHistory` array item properties:
      - `FileName` string
      - `SubmittedBy` string
      - `SubmittedTime` date/time
      - `Status` string
      - `StartTime` date/time (renamed to `RunStartTime`)
      - `EndTime` date/time (renamed to `RunEndTime`)
- **Fixed**
  - Fixed the [New-FinOpsCostExport command](powershell/cost/New-FinOpsCostExport.md) to work for prices, reservation recommendations, and reservation transactions ([#1193](https://github.com/microsoft/finops-toolkit/issues/1193)).

### [Open data](open-data.md) v0.8

#### [Pricing units](open-data.md#pricing-units) v0.8

- **Added**
  - Added the "1000 TB" unit of measure ([#1181](https://github.com/microsoft/finops-toolkit/issues/1181)).

#### [Regions](open-data.md#regions) v0.8

- **Added**
  - Added the following new region values: <!-- cSpell:disable -->
    - ase
    - aue
    - southeastus
    - taiwannorthwest <!-- cSpell:enable -->

#### [Resource types](open-data.md#resource-types) v0.8

- **Added**
  - Added 8 new Microsoft.AzureCIS resource types.
  - Added 5 new Commvault.ContentStore resource types. <!-- cSpell:disable-line -->
  - Added 6 new Microsoft.ChangeSafety resource types.
  - Added 2 new Microsoft.DeviceOnboarding resource types.
  - Added 3 new Microsoft.DurableTask resource types.
  - Added 2 new Microsoft.Network DNS resolver resource types.
  - Added 2 new Microsoft.Relationships resource types.
  - Added 3 new Microsoft.Workloads resource types.
  - Added 14 new resource types: <!-- cSpell:disable -->
    - microsoft.baremetal/peeringsettings
    - microsoft.cdn/edgeactions
    - microsoft.compute/computefleetscalesets
    - microsoft.compute/virtualmachinescalesetscomputehub
    - microsoft.liftrpilot/organizations
    - microsoft.managednetworkfabric/networkmonitors
    - microsoft.mission/approvals
    - microsoft.mysqldiscovery/mysqlsitesagents
    - microsoft.portalservices/settings
    - microsoft.proposal/proposals
    - microsoft.zerotrustsegmentation/segmentationmanagers
    - mongodb.atlas/organizations <!-- cSpell:enable -->
- **Changed**
  - Updated 9 Microsoft.AzureStackHCI and Microsoft.All resource type to rebrand Azure Stack to Azure Local.
  - Updated 8 Microsoft.AzureCIS resource types.
  - Updated 3 Microsoft.DeviceRegistry resource types.
  - Updated 7 Microsoft.MobilePacketCore resource types.
  - Updated 5 Microsoft.StandByPool resource types.
  - Updated 3 Microsoft.Workloads resource types.
  - Updated 17 resource types: <!-- cSpell:disable -->
    - arizeai.observabilityeval/organizations
    - microsoft.azurebusinesscontinuity/deletedunifiedprotecteditems
    - microsoft.azurelargeinstance/azurelargestorageinstances
    - microsoft.community/communitytrainings
    - microsoft.compute/images
    - microsoft.compute/imagescomputehub
    - microsoft.deviceonboarding/onboardingservices/policies
    - microsoft.devopsinfrastructure/pools
    - microsoft.hybridnetwork/publishers/networkfunctiondefinitiongroups
    - microsoft.kubernetes/connectedclusters
    - microsoft.machinelearningservices/aistudio
    - microsoft.manufacturingplatform/manufacturingdataservices
    - microsoft.messagingconnectors/connectors
    - microsoft.network/dnszones
    - microsoft.network/trafficmanagerprofiles
    - microsoft.network/virtualnetworktaps
    - microsoft.servicebus/namespaces <!-- cSpell:enable -->

#### [Services](open-data.md#services) v0.8

- **Added**
  - Added 4 resource types to new services: <!-- cSpell:disable -->
    - microsoft.azurefleet/fleets
    - microsoft.hybridnetwork/sitenetworkservices
    - microsoft.iotoperations/instances
    - microsoft.networkcloud/baremetalmachines <!-- cSpell:enable -->

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download](https://github.com/microsoft/finops-toolkit/releases/tag/v0.8)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v0.7...v0.8)
<!-- prettier-ignore-end -->

<br>

## v0.7 Update 1

_Released December 9, 2024_

This release is a minor patch to update documentation and fix Power BI storage reports that are reporting all usage as $0. These files were updated in the existing 0.7 release. We are documenting this as a new patch release for transparency. If you downloaded the **PowerBI-storage.zip** file between December 1-9, 2024, please update to the latest version.

### [Power BI reports](power-bi/reports.md) v0.7 Update 1

- **Fixed**
  - Corrected the EffectiveCost for usage records.
  - Updated the download links in Power BI docs to the new files:
    - PowerBI-demo.zip for demo-only reports (not intended for connecting to customer data)
    - PowerBI-storage.zip for reports that connect to raw Cost Management exports or FinOps hubs storage.
    - PowerBI-kql.zip for reports that connect to FinOps hubs with Data Explorer.

> [!NOTE]
> Some have reported a 404 or "file not found" error in storage reports. The issue seems to be transient and can be resolved within a few hours. We have not been able to reproduce the issue and cannot pinpoint the source. If you are experiencing the error, please [submit an issue](https://aka.ms/ftk/ideas).

<br>

## v0.7

_Released December 1, 2024_

### [Implementing FinOps guide](../implementing-finops-guide.md) v0.7

- **Changed**
  - Added Enterprise App Patterns links resources to the [Architecting for cloud capability](../framework/optimize/architecting.md).
  - Update cost and unit of measure handling in the [FOCUS conversion instructions](../focus/convert.md).

### [Power BI reports](power-bi/reports.md) v0.7

- **Added**
  - Added partial support for OneLake URLs.
    - Support for OneLake URLs was added based on feedback and wasn't fully tested. More changes may be needed to fully support Microsoft Fabric.
  - Added KQL-based version of the [Cost summary](power-bi/cost-summary.md), [Data ingestion](power-bi/data-ingestion.md), and [Rate optimization](power-bi/rate-optimization.md) reports that connect to FinOps hubs with Azure Data Explorer.
- **Changed**
  - Consolidated the **Hub Storage URL** and **Export Storage URL** parameters into a single **Storage URL**.
    - All datasets must be either raw exports outside of FinOps hubs or be processed through hubs. This release no longer supports some data from hubs and some from raw exports.
    - If you have existing exports that aren't running through hubs data pipelines, change the exports to point to the hub **msexports** container.
    - This change was made to simplify the setup process and avoid errors in Power BI service configuration (for example, incremental refresh).
  - Renamed the following columns:
    - The **x_DatasetChanges** column is now **x_SourceChanges**.
    - The **x_DatasetType** column is now **x_SourceType**.
    - The **x_DatasetVersion** column is now **x_SourceVersion**.
    - The **x_AccountType** column is now **x_BillingAccountAgreement**.
  - Updated supported spend estimates in the Power BI documentation.
- **Fixed**
  - Fixed EffectiveCost for savings plan purchases to work around a bug in exported data.

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.7

_**Breaking change**_

- **Added**
  - Option to ingest data into an Azure Data Explorer cluster.
  - Set missing reservation list and contracted prices/cost columns for EA and MCA accounts (Data Explorer only).
    - Requires the price sheet export to be configured.
  - Support for FOCUS 1.0r2 exports.
    - The 1.0r2 dataset only differs in date formatting. There are no functional differences compared to 1.0.
    - For example, dates in 1.0 are formatted as `2024-01-01T00:00Z` while dates in 1.0r2 are formatted as `2024-01-01T00:00:00Z`. Note the last `:00` for seconds.
    - The 1.0r2 dataset is only needed if you experience date parsing errors with the 1.0 dataset.
  - Support for private endpoints via an optional template parameter.
    - Added private endpoints for storage account, Azure Data Explorer & Keyvault.
    - Added managed virtual network & storage endpoint for Azure Data Factory Runtime.
    - All data processing now happens within a virtual network.
    - Added param to disable external access to Azure Data Lake and Azure Data Explorer.
    - Added param to specify subnet range of virtual network - minimum size = /26
  - Support for storage account infrastructure encryption.
  - Published a schema file for the hub settings.json file in this release.
- **Changed**
  - Changed dataset names in the ingestion container to facilitate Azure Data Explorer ingestion.
    > [!IMPORTANT]
    > This change requires removing previously ingested data for the current month to avoid data duplication. You do not need to re-export historical data for storage-based Power BI reports; however, historical data DOES need to be re-exported to ingest into Azure Data Explorer.
    - For FOCUS cost data, use `Costs`.
    - For price sheet data, use `Prices`.
    - For reservation details, use `CommitmentDiscountUsage`.
    - For reservation recommendations, use `Recommendations`.
    - For reservation transactions, use `Transactions`.
  - Renamed the `msexports_FileAdded` trigger to `msexports_ManifestAdded`.
- **Fixed**
  - Fix EffectiveCost for savings plan purchases to work around a bug in exported data (Data Explorer only).

### [FinOps workbooks](workbooks/finops-workbooks-overview.md) v0.7

#### [Optimization workbook](workbooks/optimization.md) v0.7

- **Added**
  - On the Storage tab, included the **RSVaultBackup** tag in the list of nonidle disks.
- **Fixed**
  - On the Azure reservations tab, fixed a configuration issue which was limiting results to 100 rows.
  - On the Compute tab, fixed incorrect virtual machine processor in processors query.
- **Removed**
  - On the Database tab, removed the idle SQL database query.
    - This query will be reevaluated and added again in a future release.

### [Optimization engine](optimization-engine/overview.md) v0.7

- **Fixed**
  - Exports ingestion issues in cases where exports come with empty lines ([#998](https://github.com/microsoft/finops-toolkit/issues/998)).
  - Missing columns in EA savings plans exports ([#1026](https://github.com/microsoft/finops-toolkit/issues/1026)).

### [Open data](open-data.md) v0.7

#### [Resource types](open-data.md#resource-types) v0.7

- **Added**
  - Added 50 new **Microsoft.AWSConnector** resource types.
  - Added eight new **Microsoft.Compute** resource types.
  - Added three new **Microsoft.ContainerInstance** resource types.
  - Added three new **Microsoft.DatabaseFleetManager** resource types.
  - Added four new **Microsoft.Fabric** resource types.
  - Added five new **Microsoft.OpenLogisticsPlatform** resource types.
  - Added three new **Microsoft.Sovereign** resource types.
  - Added 10 other new Microsoft resource types: <!-- cSpell:disable -->
    - microsoft.azurestackhci/edgedevices/jobs
    - microsoft.clouddeviceplatform/delegatedidentities
    - microsoft.compute/capacityreservationgroupscomputehub
    - microsoft.compute/galleries/imagescomputehub
    - microsoft.compute/hostgroupscomputehub
    - microsoft.hybridcompute/machinessoftwareassurance
    - microsoft.machinelearning/workspaces
    - microsoft.resources/deletedresources
    - microsoft.security/defenderforstoragesettings/malwarescans
    - microsoft.weightsandbiases/instances <!-- cSpell:enable -->
  - Added four other new third-party resource types: <!-- cSpell:disable -->
    - arizeai.observabilityeval/organizations
    - lambdatest.hyperexecute/organizations
    - neon.postgres/organizations
    - pinecone.vectordb/organizations <!-- cSpell:enable -->
- **Changed**
  - Updated 17 new **Microsoft.ComputeHub** resource types.
  - Updated nine other resource type: <!-- cSpell:disable -->
    - microsoft.appsecurity/policies
    - microsoft.compute/virtualmachines/providers/guestconfigurationassignments
    - microsoft.dbforpostgresql/flexibleservers
    - microsoft.deviceregistry/billingcontainers
    - microsoft.durabletask/namespaces
    - microsoft.durabletask/namespaces/taskhubs
    - microsoft.edge/configurations
    - microsoft.hybridcompute/machines/providers/guestconfigurationassignments
    - microsoft.securitycopilot/capacities <!-- cSpell:enable -->

#### [Services](open-data.md#services) v0.7

- **Added**
  - Added three resource types to existing services: <!-- cSpell:disable -->
    - microsoft.hardwaresecuritymodules/cloudhsmclusters
    - microsoft.healthdataaiservices/deidservices
    - microsoft.insights/datacollectionrules <!-- cSpell:enable -->

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download](https://github.com/microsoft/finops-toolkit/releases/tag/v0.7)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v0.6...v0.7)
<!-- prettier-ignore-end -->

<br>

## v0.6 Update 1

_Released October 5, 2024_

This release is a minor patch to update documentation and fix Rate optimization and Data ingestion Power BI files. These files were updated in the existing 0.6 release. We're documenting this release as a new patch release for transparency. If you downloaded these files between October 2-4, 2024, update to the latest version.

### [Power BI reports](power-bi/reports.md) v0.6 update 1

- **Added**
  - Documented the need to configure both **Hub Storage URL** and **Export Storage URL** when publishing reports to the Power BI service ([#1033](https://github.com/microsoft/finops-toolkit/issues/1033)).
- **Fixed**
  - Updated the Data ingestion report to account for storage path changes ([#1043](https://github.com/microsoft/finops-toolkit/issues/1043)).
  - Updated the Rate optimization report to remove the sensitivity level ([#1041](https://github.com/microsoft/finops-toolkit/issues/1041)).

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.6 update 1

- **Added**
  - Added [compatibility guide](hubs/compatibility.md) to identify when changes are compatible with older Power BI reports.
- **Changed**
  - Updated the [upgrade guide](hubs/upgrade.md) to account for changes in 0.5 and 0.6.
- **Fixed**
  - Fixed the reservation details mapping file.

<br>

## v0.6

_Released October 2, 2024_

### [Implementing FinOps guide](../implementing-finops-guide.md) v0.6

- **Added**
  - Started a FinOps best practices library using Azure Resource Graph (ARG) queries from the Cost optimization workbook.

### [Power BI reports](power-bi/reports.md) v0.6

#### General Power BI updates v0.6

- **Added**
  - Add sample tags to promote to separate `tag_*` columns
  - Documented [how to connect to Power BI reports using storage account SAS tokens](power-bi/setup.md).
  - Documented [how to preview reports with sample data using Power BI Desktop](hubs/finops-hubs-overview.md).
- **Changed**
  - Renamed Prices `ChargePeriodStart`/`*End` to `x_EffectivePeriodStart`/`*End`.
  - Removed autocreated date tables.
- **Fixed**
  - Improved import performance by using parquet metadata to filter files by date (if configured).
  - Improved performance of column updates in CostDetails and Prices queries.
  - In the Prices query, fixed bug where `SkuID` wasn't merged into `x_SkuId`.

#### [Governance report v0.6](power-bi/governance.md)

- **Added**
  - Added Policy compliance.
  - Added Virtual machines and managed disks.
  - Added SQL databases.
  - Added Network security groups.

#### [Workload optimization report v0.6](power-bi/workload-optimization.md)

- **Added**
  - Added Azure Advisor cost recommendations.
  - Added Unattached disks.

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.6

- **Added**
  - Support for Cost Management parquet and Gzip CSV exports.
  - Support for ingesting price, reservation recommendation, reservation detail, and reservation transaction datasets via Cost Management exports.
  - Compatibility guide to explain what versions of hubs and Power BI reports work together.
  - New UnsupportedExportFileType error when the exported file type isn't supported.
- **Changed**
  - Renamed the following pipelines to be clearer about their intent:
    - `config_BackfillData` to `config_StartBackfillProcess`.
    - `config_ExportData` to `config_StartExportProcess`.
    - `config_RunBackfill` to `config_RunBackfillJob`.
    - `config_RunExports` to `config_RunExportJobs`.
  - Changed the storage ingestion path from "{scope}/{yyyyMM}/{dataset}" to "{dataset}/{yyyy}/{MM}/{dataset}"
- **Fixed**
  - Updated the `config_RunBackfillJob` and `config_StartExportProcess` pipelines to handle when there's a single scope defined in config instead of an array.
  - Corrected the reservation details version in the schema file name in storage.
- **Removed**
  - Removed the temporary Event Grid resource from the template.

### [FinOps workbooks](workbooks/finops-workbooks-overview.md) v0.6

- **Added**
  - Created an option to deploy all [general-purpose FinOps toolkit workbooks](workbooks/finops-workbooks-overview.md) together.
    - Doesn't include workbooks specific to Optimization Engine.

### [Optimization engine](optimization-engine/overview.md) v0.6

- **Added**
  - [Troubleshooting documentation page](optimization-engine/troubleshooting.md) with the most common deployment and runtime issues and respective solutions or troubleshooting steps.
- **Changed**
  - Replaced storage account key-based authentication with Microsoft Entra ID authentication for improved security.
- **Fixed**
  - Added expiring savings plans and reservations to usage workbooks ([#1014](https://github.com/microsoft/finops-toolkit/issues/1014)).
- Deprecated
  - With the deprecation of the legacy Log Analytics agent in August 31, the `Setup-LogAnalyticsWorkspaces` script is no longer being maintained and will be removed in a future update.
    - The script was used to set up performance counters collection for machines connected to Log Analytics workspaces with the legacy agent.
    - We recommend migrating to the [Azure Monitor Agent](/azure/azure-monitor/agents/azure-monitor-agent-migration) and use the `Setup-DataCollectionRules` script to [set up performance counters collection with Data Collection Rules](optimization-engine/configure-workspaces.md).

### [PowerShell module](powershell/powershell-commands.md) v0.6

- **Changed**
  - Added a -ServiceSubcategory filter option to the [Get-FinOpsService command](powershell/data/get-finopsservice.md).

### [Open data](open-data.md) v0.6

#### [Resource types v0.6](open-data.md#resource-types)

- **Added**
  - Added 13 new **Microsoft.Billing** resource types.
  - Added 17 new **Microsoft.ComputeHub** resource types.
  - Added two new **Microsoft.DeviceOnboarding** resource types.
  - Added eight new **Microsoft.Edge** resource types.
  - Added eight other new resource types: <!-- cSpell:disable -->
    - microsoft.agricultureplatform/agriservices
    - microsoft.azurefleet/fleetscomputehub
    - microsoft.cloudtest/buildcaches
    - microsoft.contoso/employees/desks
    - microsoft.databasefleetmanager/fleets
    - microsoft.resources/databoundaries
    - microsoft.subscription/changetenantrequest
    - microsoft.sustainabilityservices/calculations <!-- cSpell:enable -->
- **Changed**
  - Updated two Microsoft.DurableTask resource types.
  - Updated four Microsoft.SignalRService resource types.
  - Updated four Microsoft.TimeSeriesInsights resource types.
  - Updated four other resource types: <!-- cSpell:disable -->
    - microsoft.network/dnsresolvers
    - microsoft.search/searchservices
    - microsoft.storagepool/diskpools/iscsitargets
    - oracle.database/oraclesubscriptions <!-- cSpell:enable -->

#### [Services v0.6](open-data.md#services)

- **Added**
  - Added a new ServiceSubcategory column to support FOCUS 1.1 ServiceSubcategory mapping.
  - Added the following resource types to existing services: <!-- cSpell:disable -->
    - microsoft.apimanagement/gateways
    - microsoft.sql/longtermretentionmanagedinstances
    - microsoft.sql/longtermretentionservers
    - microsoft.verifiedid/authorities <!-- cSpell:enable -->

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download v0.6](https://github.com/microsoft/finops-toolkit/releases/tag/v0.6)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v0.5...v0.6)
<!-- prettier-ignore-end -->

<br>

## v0.5 Update 1

_Released September 7, 2024_

This release is a minor patch to Power BI files. These files were updated in the existing 0.5 release. We're documenting the release as a new patch release for transparency.

### [Power BI reports](power-bi/reports.md) v0.5 update 1

- **Fixed**
  - Corrected a bug where Azure Data Lake Storage (ADLS) data sources couldn't be refreshed from the Power BI service ([#964](https://github.com/microsoft/finops-toolkit/issues/964)).
    > _This updated all PBIX/PBIT files downloaded between September 1-6, 2024. If you are using one of these files and plan to publish it to the Power BI service, please update to the latest version of the PBIX or PBIT files._

<br>

## v0.5

_Released September 1, 2024_

### [Implementing FinOps guide](../implementing-finops-guide.md) v0.5

- **Added**
  - Documented [how to compare FOCUS and actual/amortized data](../focus/validate.md) to learn and validate FOCUS data.

### [Power BI reports](power-bi/reports.md) v0.5

#### General Power BI updates v0.5

- **Changed**
  - Updated `ListCost`, `ListUnitPrice`, `ContractedCost`, and `ContractedUnitPrice` when not provided in Cost Management exports.
    - Contracted cost/price are set to effective cost/price when not available.
    - List cost/price are set to contracted cost/price when not available.
    - This means savings can be calculated, but aren't complete.
    - Refer to the Data quality page for details about missing or updated data.
  - Added support for pointing Power BI reports directly to Cost Management exports (without FinOps hubs).
  - Added new tables for Prices, ReservationDetails, ReservationRecommendations, and ReservationTransactions (works with exports only; doesn't work with hubs).
- **Fixed**
  - Fixed a bug in Cost Management exports where committed usage is showing as "Standard" pricing category.

#### [Cost summary report v0.5](power-bi/cost-summary.md)

- **Changed**
  - Added a table to the [Data quality page](power-bi/cost-summary.md#data-quality) to identify rows for which a unique ID can't be identified.
  - Added a table to the [Data quality page](power-bi/cost-summary.md#data-quality) to identify rows where billing currency and pricing currency are different.

#### [Rate optimization report v0.5](power-bi/rate-optimization.md)

- **Changed**
  - Commitment savings no longer filters out rows with missing list/contracted cost.
    - Since `ListCost` and `ContractedCost` are set to a fallback value when not included in Cost Management data, we can now calculate partial savings.
    - The calculated savings function is still incomplete since we don't have accurate list/contracted cost values.
  - Merged shared and single reservation recommendations into a single [Reservation recommendations](power-bi/rate-optimization.md#reservation-recommendations) page.

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.5

- **Added**
  - Added an optional `skipEventGridRegistration` template parameter to support skipping Event Grid resource provider registration.
  - Added an Event Grid section to the hubs create form.
- **Changed**
  - Changed the Event Grid location selection logic to only identify fallback regions rather than supported regions.
  - Expanded cost estimate documentation to call out Power BI pricing and include a link to the Pricing Calculator.
- **Fixed**
  - Updated the config_ConfigureExports pipeline to handle when scopes in the settings.json file aren't an object.
  - Fixed a bug where scopes added via the Add-FinOpsHubScope command aren't added correctly due to missing brackets.

### [FinOps workbooks](workbooks/finops-workbooks-overview.md) v0.5

#### [Optimization workbook v0.5](workbooks/optimization.md)

- **Added**
  - New compute query to identify VMs per processor architecture type
  - New database query to identify SQL Pool instances with zero databases
  - New storage query to identify Powered Off VMs with Premium Disks
- **Changed**
  - Redesign of the Rate Optimization tab for easier identification of the break-even point for reservations
  - Fixed the Hybrid Benefit Virtual Machine Scale Set query to count the total cores consumed per the entire scale set
  - Improved storage idle disks query to ignore disks used by Azure Kubernetes Service pods
  - Updated Storage not v2 query to exclude blockBlobStorage accounts from the list
  - Added export option for the list of idle backups to streamline data extraction

#### [Governance workbook v0.5](workbooks/governance.md)

- **Changed**
  - Removed the management group filter to simplify filtering by subscription.

### [Optimization engine](optimization-engine/overview.md) v0.5

- **Added**
  - `Register-MultitenantAutomationSchedules` PowerShell script helper to [add a different Azure tenant to the scope of AOE](optimization-engine/customize.md).
  - Zone-redundant storage (ZRS) disks included in the scope of the `Premium SSD disk has been underutilized` recommendation (besides locally redundant storage (LRS)).
  - Option to scope consumption exports to MCA Billing Profile.
- **Changed**
  - Improved SQL Database security, replacing SQL authentication by Microsoft Entra ID authentication-only.
- **Fixed**
  - `Premium SSD disk has been underutilized` recommendation wasn't showing results due to a meter name change in Cost Management ([#831](https://github.com/microsoft/finops-toolkit/issues/831)).
  - Consumption exports for pay-as-you-go MCA subscriptions were missing cost data ([#828](https://github.com/microsoft/finops-toolkit/issues/828)).

### [PowerShell module](powershell/powershell-commands.md) v0.5

- **Added**
  - Added support for FOCUS, price sheet, and reservation dataset filters in [Get-FinOpsCostExport](powershell/cost/Get-FinOpsCostExport.md).
  - Added a `-DatasetVersion` filter in [Get-FinOpsCostExport](powershell/cost/Get-FinOpsCostExport.md).
- **Changed**
  - Update Get-AzAccessToken calls to use -AsSecureString ([#946](https://github.com/microsoft/finops-toolkit/issues/946)).
- **Fixed**
  - Fixed [New-FinOpsCostExport](powershell/cost/New-FinOpsCostExport.md) to address breaking change in Cost Management when storage paths start with `/`.
  - Fixed a bug where scopes added via the Add-FinOpsHubScope command aren't added correctly due to missing brackets.

### [Open data](open-data.md) v0.5

#### [Pricing units v0.5](open-data.md#pricing-units)

- **Added**
  - Added handling for the following new UnitOfMeasure values: **1 /Minute**, **10 PiB/Hour**, **100000 /Month**, **Text**.
- **Changed**
  - Changed DistinctUnits for the **10000s** UnitOfMeasure from **Units** to **Transactions**.

#### [Regions v0.5](open-data.md#regions)

- **Added**
  - Added the following new region values: <!-- cSpell:disable -->
    - `asiapacific`
    - `australia`
    - `azure stack`
    - `eastsu2`
    - `gbs`
    - `germany west central`
    - `japan`
    - `sweden central`
    - `unitedstates`
    - `us do`
    - `central`
    - `us dod east`
    - `us gov iowa`
    - `us gov virginia`
    - `us2`
    - `usa`
    - `usv` <!-- cSpell:enable -->

#### [Resource types v0.5](open-data.md#resource-types)

- **Added**
  - Added the following new resource types: <!-- cSpell:disable enable -->
    - microsoft.app/logicapps
    - microsoft.app/logicapps/workflows
    - microsoft.azurebusinesscontinuity/deletedunifiedprotecteditems
    - microsoft.azurebusinesscontinuity/unifiedprotecteditems
    - microsoft.azurecis/publishconfigvalues
    - microsoft.compositesolutions/compositesolutiondefinitions
    - microsoft.compositesolutions/compositesolutions
    - microsoft.compute/capacityreservationgroups/capacityreservations
    - microsoft.compute/virtualmachinescalesets/virtualmachines
    - microsoft.datareplication/replicationvaults/alertsettings
    - microsoft.datareplication/replicationvaults/events
    - microsoft.datareplication/replicationvaults/jobs
    - microsoft.datareplication/replicationvaults/jobs/operations
    - microsoft.datareplication/replicationvaults/operations
    - microsoft.datareplication/replicationvaults/protecteditems
    - microsoft.datareplication/replicationvaults/protecteditems/operations
    - microsoft.datareplication/replicationvaults/protecteditems/recoverypoints
    - microsoft.datareplication/replicationvaults/replicationextensions
    - microsoft.datareplication/replicationvaults/replicationextensions/operations
    - microsoft.datareplication/replicationvaults/replicationpolicies
    - microsoft.datareplication/replicationvaults/replicationpolicies/operations
    - microsoft.deviceregistry/billingcontainers
    - microsoft.deviceregistry/discoveredassetendpointprofiles
    - microsoft.deviceregistry/discoveredassets
    - microsoft.deviceregistry/schemaregistries
    - microsoft.deviceregistry/schemaregistries/schemas
    - microsoft.deviceregistry/schemaregistries/schemas/schemaversions
    - microsoft.eventgrid/systemtopics/eventsubscriptions
    - microsoft.hardware/orders
    - microsoft.hybridcompute/machines/microsoft.awsconnector/ec2instances
    - microsoft.hybridonboarding/extensionmanagers
    - microsoft.iotoperations/instances
    - microsoft.iotoperations/instances/brokers
    - microsoft.iotoperations/instances/brokers/authentications
    - microsoft.iotoperations/instances/brokers/authorizations
    - microsoft.iotoperations/instances/brokers/listeners
    - microsoft.iotoperations/instances/dataflowendpoints
    - microsoft.iotoperations/instances/dataflowprofiles
    - microsoft.iotoperations/instances/dataflowprofiles/dataflows
    - microsoft.messagingconnectors/connectors
    - microsoft.mobilepacketcore/networkfunctions
    - microsoft.saashub/cloudservices/hidden
    - microsoft.secretsynccontroller/azurekeyvaultsecretproviderclasses
    - microsoft.secretsynccontroller/secretsyncs
    - microsoft.storagepool/diskpools/iscsitargets
    - microsoft.usagebilling/accounts/dataexports
    - microsoft.usagebilling/accounts/metricexports
    - microsoft.windowsesu/multipleactivationkeys <!-- cSpell:enable -->
- **Changed**
  - Updated the following resource types: <!-- cSpell:disable -->
    - microsoft.apimanagement/gateways
    - microsoft.azurearcdata/sqlserveresulicenses
    - microsoft.azurestackhci/edgenodepools
    - microsoft.azurestackhci/galleryimages
    - microsoft.azurestackhci/logicalnetworks
    - microsoft.azurestackhci/marketplacegalleryimages
    - microsoft.azurestackhci/networkinterfaces
    - microsoft.azurestackhci/storagecontainers
    - microsoft.cache/redisenterprise
    - microsoft.cache/redisenterprise/databases
    - microsoft.databricks/accessconnectors
    - microsoft.datareplication/replicationvaults
    - microsoft.devhub/iacprofiles
    - microsoft.edge/sites
    - microsoft.eventhub/namespaces
    - microsoft.hybridcompute/gateways
    - microsoft.impact/connectors
    - microsoft.iotoperationsorchestrator/instances
    - microsoft.iotoperationsorchestrator/solutions
    - microsoft.iotoperationsorchestrator/targets
    - microsoft.kubernetesruntime/loadbalancers
    - microsoft.manufacturingplatform/manufacturingdataservices
    - microsoft.network/dnsforwardingrulesets
    - microsoft.network/dnsresolvers
    - microsoft.network/dnszones
    - microsoft.powerbidedicated/capacities
    - microsoft.programmableconnectivity/gateways
    - microsoft.programmableconnectivity/operatorapiconnections
    - microsoft.programmableconnectivity/operatorapiplans
    - microsoft.resources/subscriptions/resourcegroups
    - microsoft.security/pricings
    - microsoft.sovereign/transparencylogs
    - microsoft.storagepool/diskpools <!-- cSpell:enable -->
  - Updated multiple resource types for the following resource providers: **microsoft.awsconnector**. <!-- cSpell:disable-line -->
  - Changed the following resource providers to be GA: **microsoft.modsimworkbench**. <!-- cSpell:disable-line -->
- **Removed**
  - Removed internal "microsoft.cognitiveservices/browse\*" resource types. <!-- cSpell:disable-line -->

#### [Services v0.5](open-data.md#services)

- **Added**
  - Added the following consumed services:
    - API Center
    - API Management
    - Bastion Scale Units
    - Microsoft.Community
    - Microsoft.DataReplication.Admin
    - Microsoft.DevOpsInfrastructure
    - Microsoft.Dynamics365FraudProtection
    - Microsoft.HybridContainerService
    - Microsoft.NetworkFunction
    - Microsoft.RecommendationsService
    - Microsoft.ServiceNetworking
    - Virtual Network
  - Added the following resource types to existing services: <!-- cSpell:disable -->
    - Microsoft.AgFoodPlatform/farmBeats
    - Microsoft.App/sessionPools
    - Microsoft.AzureActiveDirectory/ciamDirectories
    - Microsoft.AzureArcData/sqlServerEsuLicenses
    - Microsoft.Graph/accounts
    - Microsoft.MachineLearningServices/registries
    - Microsoft.Orbital/groundStations
    - PlayFabBillingService/partyVoice <!-- cSpell:enable -->
- **Changed**
  - Moved Microsoft Genomics from the **AI and Machine Learning** service category to **Analytics**.
  - Changed Microsoft Genomics from the **SaaS** service model to **PaaS**.
  - Replace **Azure Active Directory** service name references with **Microsoft Entra**.
  - Move Azure Cache for Redis from the **Storage** service category to **Databases**.
  - Move Event Hubs from the **Integration** service category to **Analytics**.
  - Rename the Microsoft.HybridCompute consumed service name from **Azure Resource Manager** to **Azure Arc**.
  - Move Microsoft Defender for Endpoint from the **Multicloud** service category to **Security**.
  - Move StorSimple from the **Multicloud** service category to **Storage**.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download v0.5](https://github.com/microsoft/finops-toolkit/releases/tag/v0.5)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v0.4...v0.5)
<!-- prettier-ignore-end -->

<br>

## v0.4

_Released July 12, 2024_

### [Implementing FinOps guide](../implementing-finops-guide.md) v0.4

- **Added**
  - Documented the [FOCUS export dataset](../focus/metadata.md) to align to the FOCUS metadata specification.
- **Changed**
  - Updated [FinOps Framework guidance](../framework/finops-framework.md) to account for the 2024 updates.
  - Updated [FOCUS guidance](../focus/what-is-focus.md) to FOCUS 1.0.

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.4

- **Added**
  - Ingest FOCUS 1.0 data in FinOps hubs.
  - Grant access to FinOps hubs to [create and manage exports](hubs/configure-scopes.md#configure-managed-exports) for you.
  - Connect to a hub instance in another Microsoft Entra ID tenant.
  - Step-by-step troubleshooting guide and expanded set of common errors for validating FinOps hubs and Power BI setup.
- **Fixed**
  - Fixed an issue where some dates are showing as off by 1 based on local time zone.
    - If you see dates that are off, upgrade to 0.4 and re-export those months. The fix is in ingestion.
    - You can re-export data in FOCUS 1.0 or FOCUS 1.0 preview. We recommend FOCUS 1.0 for slightly faster refresh times in Power BI.

### [Power BI reports](power-bi/reports.md) v0.4

#### General Power BI updates v0.4

- **Added**
  - **x_IncrementalRefreshDate** column to facilitate configuring incremental refresh in Power BI.
  - Step-by-step troubleshooting guide and expanded set of common errors for validating Power BI setup.
- **Changed**
  - Changed the **Tags** column to default to `{}` when empty to facilitate tag expansion ([#691](https://github.com/microsoft/finops-toolkit/issues/691#issuecomment-2134072033)).
  - Simplified formatting for the `BillingPeriod` and `ChargePeriod` measures in Power BI.
  - Improved error handling for derived savings columns in the CostDetails query.
  - Simplified queries and improved error handling in the START HERE query for report setup steps.
  - Changed internal storage for reports to use [Tabular Model Definition Language (TMDL)](/power-bi/developer/projects/projects-dataset#tmdl-format). <!-- cSpell:ignore TMDL -->
    - This change makes it easier to review changes to the data model in Power BI.
    - Reports continue to get released as Power BI report (.pbix) files, so this change shouldn't affect end users.
    - Visualizations aren't being switched to [Power BI Enhanced Report (PBIR)](/power-bi/developer/projects/projects-report#pbir-format) format yet due to functional limitations that would affect end users (as of June 2024). <!-- cSpell:ignore: PBIR -->
- **Fixed**
  - Improved parsing for the `x_ResourceParentName` and `x_ResourceParentType` columns ([#691](https://github.com/microsoft/finops-toolkit/issues/691#issuecomment-2134072033)).

#### [Cost summary report v0.4](power-bi/cost-summary.md)

- **Added**
  - Resource count and cost per resource in the [Inventory page](power-bi/cost-summary.md#inventory).
- **Changed**
  - Changed the [Cost summary Purchases page](power-bi/cost-summary.md#purchases) and [Rate optimization Purchases page](power-bi/rate-optimization.md#purchases) to use PricingQuantity instead of Usage/ConsumedQuantity and added the PricingUnit column.
  - Updated the [Data quality page](power-bi/cost-summary.md#data-quality) to identify empty ChargeDescription rows.
  - Updated the [Data quality page](power-bi/cost-summary.md#data-quality) to identify potentially missing rounding adjustments.

#### [Data ingestion report v0.4](power-bi/data-ingestion.md)

- **Added**
  - [Ingestion errors page](power-bi/data-ingestion.md#ingestion-errors) to help identify FinOps hub data ingestion issues.
- **Changed**
  - Optimized queries to reduce memory footprint and load faster.
- **Fixed**
  - Fixed error in queries.

#### [Rate optimization report v0.4](power-bi/rate-optimization.md)

- **Changed**
  - Renamed the "Commitment discounts" report to "Rate optimization" to align to the FinOps Framework 2024 updates.
- **Fixed**
  - Added error handling for missing `normalizedSize` and `recommendedQuantityNormalized` columns in the [Rate optimization (Commitment discounts) report](power-bi/rate-optimization.md) ([#702](https://github.com/microsoft/finops-toolkit/issues/702)).

### [FinOps workbooks](workbooks/finops-workbooks-overview.md) v0.4

#### [Optimization workbook v0.4](workbooks/optimization.md)

- **Added**
  - Added reservation recommendations with the break-even point to identify when savings would be achieved.
  - Identify idle ExpressRoute circuits to streamline costs.
  - Gain insights into the routing preferences for public IP addresses to optimize network performance.
  - Explore commitment discount savings to get a clear overview of rate optimization opportunities.
  - Quickly view public IP addresses with DDoS protection enabled and compare if it would be cheaper to enable DDoS to the virtual network instead.
  - Identify Azure Hybrid Benefit usage for SQL Database elastic pools to maximize cost efficiency.
- **Changed**
  - Redesigned the Sustainability tab to clarify recommendations.
  - Provide more accurate results by ignoring dynamic IPs in the public IP addresses list.
  - Ignore free tier web apps to provide a clearer picture of your top services.

#### [Governance workbook v0.4](workbooks/governance.md)

- **Added**
  - Added managed disk usage monitoring.
- **Changed**
  - Overview was revised to align with the latest governance principles of the cloud adoption framework.

### [Optimization engine](optimization-engine/overview.md) v0.4

- **Added**
  - Added Azure Optimization Engine (AOE), an extensible solution for custom optimization recommendations.

### [PowerShell module](powershell/powershell-commands.md) v0.4

- **Added**
  - Added progress tracking to [Start-FinOpsCostExport](powershell/cost/Start-FinOpsCostExport.md) for multi-month exports.
  - Added a 60-second delay when Cost Management returns throttling (429) errors in [Start-FinOpsCostExport](powershell/cost/Start-FinOpsCostExport.md).
- **Changed**
  - Updated [New-FinOpsCostExport](powershell/cost/New-FinOpsCostExport.md) to default to FOCUS 1.0.
- **Removed**
  - Removed support for Windows PowerShell.
    > _We discovered errors with Windows PowerShell due to incompatibilities in Windows PowerShell and PowerShell 7. Due to our limited capacity, we decided to only support [PowerShell 7](/powershell/scripting/install/installing-powershell) going forward._
  - Removed `ConvertTo-FinOpsSchema` and `Invoke-FinOpsSchemaTransform` commands which were deprecated in [0.2 (January 2024)](#v02).

### [Open data](open-data.md) v0.4

- **Added**
  - Added a new FOCUS 1.0 [dataset example](open-data.md#dataset-examples).
  - Added [dataset metadata](open-data.md#dataset-metadata) for FOCUS 1.0 and FOCUS 1.0-preview.
- **Changed**
  - Updated all [open data files](open-data.md) to include the latest data.
  - Changed the primary columns in the [Regions](open-data.md#regions) and [Services](open-data.md#services) open data files to be lowercase.
  - Updated all [sample exports](open-data.md#dataset-examples) to use the same date range as the FOCUS 1.0 dataset.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download v0.4](https://github.com/microsoft/finops-toolkit/releases/tag/v0.4)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v0.3...v0.4)
<!-- prettier-ignore-end -->

<br>

## v0.3

_Released March 28, 2024_

### [Implementing FinOps guide](../implementing-finops-guide.md) v0.3

- **Added**
  - Moved Azure FinOps documentation about how to implement and adopt FinOps into the toolkit repository.
- **Changed**
  - Rearranged documentation site to better organize content.

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.3

- **Added**
  - Started archiving template versions so they can be referenced easily via URL microsoft.github.io/finops-toolkit/deploy/finops-hub-{version}.json.
- **Fixed**
  - Fixed "missing period" error Data Factory Studio.
  - Fixed bug where `msexports_FileAdded` trigger wasn't getting started.
  - Fixed deploy to Azure buttons to point to the latest release.
- **Changed**
  - Return a single boolean value from the Remove-FinOpsHub command.

### [Power BI reports](power-bi/reports.md) v0.3

#### General Power BI updates v0.3

- **Added**
  - Added `ResourceParentId`, `ResourceParentName`, and `ResourceParentType` columns to support the usage of the user-defined `cm-resource-parent` tag.
  - Added `ToolkitVersion` and `ToolkitTool` columns to help quantify the cost of FinOps toolkit solutions.
  - Added a Data quality page to the [Commitment discounts report](power-bi/rate-optimization.md#data-quality) for data quality validations. This page can be useful in identifying data gaps in Cost Management.
  - Added `x_NegotiatedUnitPriceSavings` column to show the price reduction from negotiated discounts compared to the public, list price.
  - Added `x_IsFree` column to indicate when a row represents a free charge (based on Cost Management data). It gets used in data quality checks.
  - Added `Tags` and `TagsAsJson` columns to both the **Usage details** and **Usage details amortized** tables in the [CostManagementTemplateApp report](power-bi/template-app.md) ([#625](https://github.com/microsoft/finops-toolkit/issues/625)).
- **Changed**
  - Changed "Other" ChargeSubcategory for usage to "On-Demand" to be consistent with Cost Management exports
  - Renamed savings columns for consistency:
    - `x_OnDemandUnitPriceSavings` is now `x_CommitmentUnitPriceSavings`. It shows the commitment discount price reduction compared to the negotiated prices for the account.
    - `x_ListUnitPriceSavings` is now `x_DiscountUnitPriceSavings`. It shows the price reduction from all discounts compared to the public, list price.
    - `x_NegotiatedSavings` is now `x_NegotiatedCostSavings`. It shows the cost savings from negotiated discounts only (excluding commitment discounts).
    - `x_CommitmentSavings` is now `x_CommitmentCostSavings`. It shows the cost savings from commitment discounts compared to on-demand prices for the account (including negotiated discounts).
    - `x_DiscountSavings` is now `x_DiscountCostSavings`. It shows the cost savings from all negotiated and commitment discounts.
  - Changed the `PricingQuantity` and `UsageQuantity` columns to use three decimal places.
  - Changed all cost columns to use two decimal places.
  - Changed all unit price columns to not summarize by default and use three decimal places.
  - Changed the `x_PricingBlockSize` column to a whole number and not summarize by default.
- **Fixed**
  - Fixed data issue where Cost Management uses `1Year`, `3Years`, and `5Years` for the `x_SkuTerm`. Values should be 12, 36, and 60 ([#594](https://github.com/microsoft/finops-toolkit/issues/594)).
  - Changed the data type for the `x_Month` column to be a date.
  - Changed `x_SkuTerm` to be a whole number and to not summarize by default.
  - Changed `x_BillingExchangeRate` to not summarize by default.
  - Corrected the datatype for the `x_Month` column.

#### [Commitment discounts report v0.3](power-bi/rate-optimization.md)

- **Changed**
  - Renamed the **Coverage** pages to **Recommendations**.
- **Fixed**
  - Fixed incorrect filter ([#585](https://github.com/microsoft/finops-toolkit/issues/585)).

#### [Cost Management connector report v0.3](power-bi/connector.md)

- **Fixed**
  - Fixed numerous errors causing the report to not load for MCA accounts.
  - Corrected references to `x_InvoiceIssuerId` and `InvoiceIssuerName` columns ([#639](https://github.com/microsoft/finops-toolkit/issues/649)).

### [PowerShell module](powershell/powershell-commands.md) v0.3

- **Added**
  - [Get-FinOpsService](powershell/data/Get-FinOpsService.md) includes new `-Environment` and `-ServiceModel` filters and properties in the response ([#585](https://github.com/microsoft/finops-toolkit/issues/585)).
- **Changed**
  - [Start-FinOpsCostExport](powershell/cost/Start-FinOpsCostExport.md) includes a new `-Backfill` option to backfill multiple months.
  - [Start-FinOpsCostExport](powershell/cost/Start-FinOpsCostExport.md) includes a new `-StartDate` and `-EndDate` options to run the export for a given date range. It can include multiple months.
- **Fixed**
  - Fixed ParameterBindingException error in [New-FinOpsCostExport](powershell/cost/New-FinOpsCostExport.md).
  - Updated the FOCUS dataset version that was changed in Cost Management exports in [New-FinOpsCostExport](powershell/cost/New-FinOpsCostExport.md).
  - Changed the default `-EndDate` in [New-FinOpsCostExport](powershell/cost/New-FinOpsCostExport.md) to be the end of the month due to a breaking change in Cost Management exports.
  - Fixed internal command used in [Deploy-FinOpsHub](powershell/hubs/Deploy-FinOpsHub.md) that might cause failure for some versions of the Az PowerShell module.

### [Open data](open-data.md) v0.3

- **Added**
  - Added ServiceModel and Environment columns to the [services](open-data.md#services) data ([#585](https://github.com/microsoft/finops-toolkit/issues/585)).
  - New and updated [resource types](open-data.md#resource-types) and icons.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download v0.3](https://github.com/microsoft/finops-toolkit/releases/tag/v0.3)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v0.2...v0.3)
<!-- prettier-ignore-end -->

<br>

## v0.2

_Released January 22, 2024_

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.2

_**Breaking change**_

- **Fixed**
  - Fixed error in some China regions where deployment scripts weren't supported ([#259](https://github.com/microsoft/finops-toolkit/issues/259)).
- **Changed**
  - Switch from amortized cost exports to FOCUS cost exports.
    > [!NOTE]
    > This change requires re-ingesting historical data and isn't backwards compatible. The unified schema used in this release is aligned with the future plans for Microsoft Cost Management exports. A later release updates the schema to align to the FinOps Open Cost and Usage Specification (FOCUS).
  - Updated ingestion container month folders from `yyyyMMdd-yyyyMMdd` to `yyyyMM`.
  - Renamed **msexports_extract** pipeline to **msexports_ExecuteETL**.
  - Renamed **msexports_transform** pipeline to **msexports_ETL_ingestion**.

### [Power BI reports](power-bi/reports.md) v0.2

#### General Power BI updates v0.2

- **Changed**
  - Updated reports to [FOCUS 1.0 preview](../focus/what-is-focus.md).
  - Updated reports to only use [FinOps hubs](hubs/finops-hubs-overview.md).
  - Removed unused custom visualizations.
  - Organized setup instructions in Cost summary to match other reports.
  - Updated troubleshooting documentation.
- **Fixed**
  - Removed sensitivity labels.
  - Fixed dynamic data source error when the Power BI service refreshes data.
    - Error message: `You can't schedule refresh for this semantic model because the following data sources currently don't support refresh...`
  - Fixed error in ChargeId column when ResourceId is empty.
  - Removed the ChargeId column due to it bloating the data size.
    - The field is commented out. If interested, you can enable uncomment in the ftk_NormalizeSchema function. It can duplicate many columns to ensure uniqueness which bloats the data size significantly.
  - Fixed null error when Billing Account ID is empty ([#473](https://github.com/microsoft/finops-toolkit/issues/473)).
  - Added missing commitment discount refunds to the actual cost data ([#447](https://github.com/microsoft/finops-toolkit/issues/447)).

#### [Cost Management connector report v0.2](power-bi/connector.md)

- **Added**
  - Added new report to support the Cost Management connector.

### [FinOps workbooks](workbooks/finops-workbooks-overview.md) v0.2

#### [Optimization workbook v0.2](workbooks/optimization.md)

- **Added**
  - Storage: Identify Idle Backups: Review protected items' backup activity to spot items not backed up in the last 90 days.
  - Storage: Review Replication Settings: Evaluate and improve your backup strategy by identifying resources with default geo-redundant storage (GRS) replication.
  - Networking: Azure Firewall Premium Features: Identify Azure Firewalls with Premium SKU and ensure associated policies use premium-only features.
  - Networking: Firewall Optimization: Streamline Azure Firewall usage by centralizing instances in the hub virtual network or Virtual WAN secure hub.
- **Changed**
  - Top 10 services: Improved Monitoring tabs: Enhance your monitoring experience with updated Azure Advisor recommendations for Log Analytics.
- **Fixed**
  - Azure Hybrid Benefit: Fixed support for Windows 10/Windows 11.

### [PowerShell module](powershell/powershell-commands.md) v0.2

- **Added**
  - [New-FinOpsCostExport](powershell/cost/New-FinOpsCostExport.md) to create and update Cost Management exports.
  - [Start-FinOpsCostExport](powershell/cost/Start-FinOpsCostExport.md) to run a Cost Management export immediately.
  - [Get-FinOpsCostExport](powershell/cost/Get-FinOpsCostExport.md) now has a `-RunHistory` option to include the run history of each export.
- **Changed**
  - Updated the default API version for export commands to `2023-07-01-preview` to use new datasets and features.
    - Specify `2023-08-01` explicitly for the previous API version.
- **Fixed**
  - Fixed typo in [Deploy-FinOpsHub](powershell/hubs/Deploy-FinOpsHub.md) causing it to fail.
- Deprecated
  - `ConvertTo-FinOpsSchema` and `Invoke-FinOpsSchemaTransform` are no longer being maintained and will be removed in a future update.
    - With native support for FOCUS 1.0 preview in Cost Management, we're deprecating both commands, which only support FOCUS 0.5.
    - If you would like to see the PowerShell commands updated to 1.0 preview, let us know in discussions or via a GitHub issue.

### [Open data](open-data.md) v0.2

- **Added**
  - [Resource types](open-data.md#resource-types) to map Azure resource types to friendly display names.
  - [Get-FinOpsResourceType](powershell/data/Get-FinOpsResourceType.md) PowerShell command to support resource type to display name mapping.
  - [Sample exports](open-data.md) for each of the datasets that can be exported from Cost Management.

### [Implementing FinOps guide](../implementing-finops-guide.md) v0.2

- **Added**
  - [FinOps Open Cost and Usage Specification (FOCUS) details](../focus/what-is-focus.md).

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download v0.2](https://github.com/microsoft/finops-toolkit/releases/tag/v0.2)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v0.1.1...v0.2)
<!-- prettier-ignore-end -->

<br>

## v0.1.1

_Released October 26, 2023_

### [PowerShell module](powershell/powershell-commands.md) v0.1.1

- **Added**
  - New PowerShell commands to convert data to FOCUS 0.5:
    - ConvertTo-FinOpsSchema
    - Invoke-FinOpsSchemaTransform
  - New PowerShell commands to get and delete Cost Management exports:
    - [Get-FinOpsCostExport](powershell/cost/Get-FinOpsCostExport.md)
    - [Remove-FinOpsCostExport](powershell/cost/Remove-FinOpsCostExport.md)

### [Open data](open-data.md) v0.1.1

- **Added**
  - New PowerShell commands to integrate open data to support data cleansing:
    - [Get-FinOpsPricingUnit](powershell/data/Get-FinOpsPricingUnit.md)
    - [Get-FinOpsRegion](powershell/data/Get-FinOpsRegion.md)
    - [Get-FinOpsService](powershell/data/Get-FinOpsService.md)

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.1.1

- **Added**
  - New PowerShell commands to manage FinOps hubs 0.1:
    - [Get-FinOpsHub](powershell/hubs/Get-FinOpsHub.md)
    - [Initialize-FinOpsHubDeployment](powershell/hubs/Initialize-FinOpsHubDeployment.md)
    - [Register-FinOpsHubProviders](powershell/hubs/Register-FinOpsHubProviders.md)
    - [Remove-FinOpsHub](powershell/hubs/Remove-FinOpsHub.md)

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download v0.1.1](https://github.com/microsoft/finops-toolkit/releases/tag/v0.1.1)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v0.1...v0.1.1)
<!-- prettier-ignore-end -->

<br>

## v0.1

_Released October 22, 2023_

### [PowerShell module](powershell/powershell-commands.md) v0.1

- **Added**
  - [FinOpsToolkit module](powershell/toolkit/finops-toolkit-commands.md) released in the PowerShell Gallery.
  - [Get-FinOpsToolkitVersion](powershell/toolkit/get-finopstoolkitversion.md) to get toolkit versions.

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.1

- **Added**
  - [Deploy-FinOpsHub](powershell/hubs/Deploy-FinOpsHub.md) to deploy or update a hub instance.
  - [Get-FinOpsHub](powershell/hubs/Get-FinOpsHub.md) to get details about a hub instance.
  - Support for Microsoft Customer Agreement (MCA) accounts and Cloud Solution Provider (CSP) subscriptions in Power BI reports.
- **Fixed**
  - Storage redundancy dropdown default not set correctly in the creation form.
  - Tags specified in the creation form were causing the deployment to fail ([#331](https://github.com/microsoft/finops-toolkit/issues/331)).

### [Power BI reports](power-bi/reports.md) v0.1

- **Added**
  - Commitments, Savings, Chargeback, Purchases, and Prices pages in the [Commitment discounts report](power-bi/rate-optimization.md).
  - Prices page in the [Cost summary report](power-bi/cost-summary.md).
  - [FOCUS sample report](power-bi/reports.md) – See your data in the FinOps Open Cost and Usage Specification (FOCUS) schema.
  - [Cost Management template app](power-bi/template-app.md) (EA only) – The original Cost Management template app as a customizable PBIX file.
- **Changed**
  - Expanded the FinOps hubs Cost summary and Commitment discounts [Power BI reports](power-bi/reports.md) to support the Cost Management connector.

### [FinOps workbooks](workbooks/finops-workbooks-overview.md) v0.1

- **Added**
  - [Governance workbook](workbooks/governance.md) to centralize governance.
- **Changed**
  - [Optimization workbook](workbooks/optimization.md) updated to cover more scenarios.

### [Open data](open-data.md) v0.1

- **Added**
  - [Pricing units](open-data.md#pricing-units) to map all pricing units (UnitOfMeasure values) to distinct units with a scaling factor.
  - [Regions](open-data.md#regions) to map historical resource location values in Microsoft Cost Management to standard Azure regions.
  - [Services](open-data.md#services) to map all resource types to FOCUS service names and categories.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download v0.1](https://github.com/microsoft/finops-toolkit/releases/tag/v0.1)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/v0.0.1...v0.1)
<!-- prettier-ignore-end -->

<br>

## v0.0.1

_Released May 27, 2023_

### [FinOps hubs](hubs/finops-hubs-overview.md) v0.0.1

- **Added**
  - [FinOps hub template](hubs/finops-hubs-overview.md) to deploy a storage account and Data Factory instance.
  - [Cost summary report](power-bi/cost-summary.md) for various out-of-the-box cost breakdowns.
  - [Commitment discounts report](power-bi/rate-optimization.md) for commitment-based discount reports.

### [Bicep Registry modules](bicep-registry/modules.md) v0.0.1

- **Added**
  - [Scheduled action modules](bicep-registry/scheduled-actions.md) submitted to the Bicep Registry.

### [FinOps workbooks](workbooks/finops-workbooks-overview.md) v0.0.1

- **Added**
  - [Cost optimization workbook](workbooks/optimization.md) to centralize cost optimization.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Download v0.0.1](https://github.com/microsoft/finops-toolkit/releases/tag/v0.0.1)
> [!div class="nextstepaction"]
> [Full changelog](https://github.com/microsoft/finops-toolkit/compare/878e4864ca785db4fc13bdd2ec3a6a00058688c3...v0.0.1)
<!-- prettier-ignore-end -->

<br>

## Give feedback

Let us know how we're doing with a quick review. We use these reviews to improve and expand FinOps tools and resources.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Give feedback](https://portal.azure.com/#view/HubsExtension/InProductFeedbackBlade/extensionName/FinOpsToolkit/cesQuestion/How%20easy%20or%20hard%20is%20it%20to%20use%20FinOps%20toolkit%20tools%20and%20resources%3F/cvaQuestion/How%20valuable%20is%20the%20FinOps%20toolkit%3F/surveyId/FTK/bladeName/Toolkit/featureName/Changelog)
<!-- prettier-ignore-end -->

If you're looking for something specific, vote for an existing or create a new idea. Share ideas with others to get more votes. We focus on ideas with the most votes.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Vote on or suggest ideas](https://github.com/microsoft/finops-toolkit/issues?q=is%3Aissue+is%3Aopen+sort%3Areactions-%252B1-desc)
<!-- prettier-ignore-end -->

<br>
