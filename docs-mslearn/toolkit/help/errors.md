---
title: Troubleshoot common FinOps toolkit errors
description: This article describes common FinOps toolkit errors and provides solutions to help you resolve issues you might encounter.
author: flanakin
ms.author: micflan
ms.date: 01/01/2027
ms.topic: troubleshooting
ms.service: finops
ms.subservice: finops-toolkit
ms.reviewer: micflan
#customer intent: As a FinOps user, I want to understand and resolve common errors I might experience with the FinOps toolkit.
---

# Troubleshoot common FinOps toolkit errors

This article describes common FinOps toolkit errors and provides information about solutions. If you get an error when using FinOps toolkit solutions that you don't understand or can't resolve, find the following corresponding error code with mitigation steps to resolve the problem.

Here's a list of common error codes with mitigation information.

If the information provided doesn't resolve the issue, try the [Troubleshooting guide](troubleshooting.md).

<!--
If the information provided doesn't help you, [Create a support request](/azure/cost-management-billing/costs/cost-management-error-codes#create-a-support-request).
-->

<br>

## 403

<sup>Severity: Critical</sup>

You might see this error when you use [Add-FinOpsServicePrincipal](../powershell/cost/add-finopsserviceprincipal.md) to assign EA enrollment reader permissions to a service principal. The billing role assignment API returns HTTP 403 when it rejects the request.

**Mitigation**:

1. Confirm you're using the service principal object ID from **Enterprise applications** in the Azure portal, not the application object ID from **App registrations**. See [Assign roles to EA service principals](/azure/cost-management-billing/manage/assign-roles-azure-service-principals).
2. Confirm your account has the **Enrollment writer** role in your Enterprise Agreement. See [Understand EA administrative roles](/azure/cost-management-billing/manage/understand-ea-roles).
3. Confirm the billing account ID matches your EA enrollment number exactly.
4. If the error persists, try assigning the role directly through the [Billing Role Assignments REST API](/rest/api/billing/2019-10-01-preview/role-assignments/put) by using the **Try it** feature.

If this is not an EA enrollment scenario, see [Access to the resource is forbidden](#access-to-the-resource-is-forbidden).

<br>

## Access to the resource is forbidden

<sup>Severity: Critical</sup>

This error generally means the account you are connected with does not have access to the resource you're attempting to use.

**Mitigation**: Confirm you're using the correct account in the correct Microsoft Entra ID tenant.

If this is an EA enrollment scenario, see [403](#403).

<br>

## AccessToStorageAccountDenied

<sup>Severity: Critical</sup>

Cost Management reports this error in the export run history when an export can't write to its storage account. Scheduled runs fail and no new files reach the storage container, so the FinOps hub stops getting new data for that export.

The most common cause is an export without a managed identity. Such an export uses the storage permissions of the person who created or last updated it, and Cost Management checks those permissions on every run. When that person's access is removed or expires, runs fail. With access from an eligible Privileged Identity Management (PIM) role, runs succeed only while the role is active, so failures can look random.

An export without a managed identity also fails when Shared Key access is disabled on the storage account, for example with the `disableStorageSharedKeyAccess` parameter of the FinOps hub template.

Other causes are a storage firewall that blocks Cost Management, or a managed identity that lost its role assignment on the storage account.

**Mitigation**:

1. Check whether the export uses a managed identity. The `PrincipalId` property is empty for exports that don't.

   ```powershell
   Get-FinOpsCostExport -Scope "{scope-id}" | Select-Object Name, IdentityType, PrincipalId
   ```

2. Switch the export to a system-assigned managed identity with [Enable-FinOpsCostExportIdentity](../powershell/cost/enable-finopscostexportidentity.md). The command updates the export in place and assigns the **Storage Blob Data Contributor** role on the destination container. To learn more, see [Use a managed identity for exports](../hubs/configure-scopes.md#use-a-managed-identity-for-exports).
3. If the export already uses a managed identity, confirm that the identity has the **Storage Blob Data Contributor** role on the destination container or storage account.
4. If the storage account has a firewall, confirm that **Allow Azure services on the trusted services list to access this storage account** is enabled. To learn more, see [Configure exports for storage accounts with a firewall](/azure/cost-management-billing/costs/tutorial-improved-exports#configure-exports-for-storage-accounts-with-a-firewall).
5. Run the export again with [Start-FinOpsCostExport](../powershell/cost/start-finopscostexport.md) to backfill the days that failed.

<br>

## AccountPropertyCannotBeUpdated

<sup>Severity: Critical</sup>

This error typically occurs when updating a FinOps hub deployment with a different storage account configuration than was originally used during creation. While most properties can be changed, there are a few properties that can only be set once when the storage account is created and cannot change. The one known case of this for FinOps hubs is the "requireInfrastructureEncryption" property. If this property was enabled or disabled during the first FinOps hub deployment, then it cannot be changed. You will see the following error when this happens:

> The property 'requireInfrastructureEncryption' was specified in the input, but it cannot be updated as it is read-only.

**Mitigation**: If you did not mean to change this setting, confirm whether your storage account is configured to use infrastructure encryption and re-deploy the FinOps hub template with the same value (either on or off). If you want to change the setting, we recommend deploying a new FinOps hub instance, as this will require reingesting all data.

You can try to delete the existing storage account and redeploy the template with infrastructure encryption changed; however, we have not thoroughly tested this. While we do not anticipate issues, we cannot confirm if it will cause problems.

<br>

## BadHubVersion

<sup>Severity: Critical</sup>

FinOps hubs 0.2 isn't operational. Upgrade to version 0.3 or later.

**Mitigation**: Upgrade to the latest version of [FinOps hubs](../hubs/finops-hubs-overview.md).

<br>

## Column 'id' in Table 'Resources' contains a duplicate value

<sup>Severity: Critical</sup>

If you see the following error, it means that Azure Resource Graph returns rows with the same logical value for the **id** column. This problem can occur when the resource ID values have inconsistent casing or when another column is expanded across rows.

> _Column 'id' in Table 'Resources' contains a duplicate value '{resource-id}' and this is not allowed for columns on the one side of a many-to-one relationship or for columns that are used as the primary key of a table._

**Mitigation**: Ensure you're using the [latest version](https://aka.ms/ftk/latest) of the report. Identify the cause of the duplicate values and update the query to work around the duplicate values. Also, [report this issue in GitHub](https://aka.ms/ftk/ideas) so it can be fixed in a future release. To troubleshoot the cause of the error, you might need to provide more details or schedule a meeting.

<br>

## ConflictError

<sup>Severity: Critical</sup>

There may be multiple instances of this error. The one known instance is when Key Vault returns the following error:

> _A vault with the same name already exists in deleted state. You need to either recover or purge existing key vault. Follow this link <https://go.microsoft.com/fwlink/?linkid=2149745> for more information on soft delete._

This generally means you're deploying on top of an old deployment that was deleted, but Key Vault kept the old vault instance in a recoverable delete state.

**Mitigation**: To fix this error, purge the deleted Key Vault in the Azure portal.

1. Open the [list of Key Vault instances](https://portal.azure.com/#browse/Microsoft.KeyVault%2Fvaults) in the Azure portal.
2. Select the **Manage deleted vaults** command at the top of the page.
3. Select the subscription in the dropdown.
4. Check the vaults to remove.
5. Select **Purge** at the bottom of the flyout.
6. Select **Delete** in the confirmation dialog.

You can now retry the deployment.

<br>

## ContractedCostLessThanEffectiveCost

<sup>Severity: Warning</sup>

`ContractedCost` (based on negotiated discounts) is less than `EffectiveCost` (after commitment discounts) in the data from Cost Management. This condition should never happen unless the commitment discount provides less of a discount than your existing negotiated discounts. This condition causes your savings calculations to not add up precisely.

**Mitigation**: Confirm the `ContractedUnitPrice` in the cost data matches what's in the price data. If the contracted price is correct, file a support request with the Cost Management team to confirm the `x_EffectiveUnitPrice` and `EffectiveCost` are correct. If they are correct, consider returning the commitment discount.

<br>

## Cross-tenant access policy does not allow this user

<sup>Severity: Major</sup>

If you experience the following error, it means Microsoft Entra ID is configured to not allow users from other tenants to sign in to the current tenant.

> _Message: AADSTS500213: The resource tenant's cross-tenant access policy does not allow this user to access this tenant._

This error message is not related to the FinOps toolkit.

**Mitigation**: Verify you are signed in to the correct account and that you signed in through the target directory. Contact the directory admin if you need further assistance.

<br>

## DataExplorerIngestionFailed

<sup>Severity: Critical</sup>

Data Explorer ingestion failed. The new data will not be available for reporting.

### Common error: SEM0080 assert() has failed with message 'Ingestion Failed'

If you see the following semantic error in the Azure Data Factory pipeline:

> _Semantic error: Relop semantic error: SEM0080: assert() has failed with message: 'Ingestion Failed'_

This error indicates that the Data Explorer `.ingest` command detected errors during the ingestion process. The ingestion command includes an assertion check (`assert(iff(toscalar($command_results | project-keep HasErrors) == false, true, false), "Ingestion Failed")`) that verifies the `HasErrors` column in the command results. When `HasErrors` is `true`, the assertion fails and triggers this error.

**Common root causes**:

- **Empty parquet file**: The parquet file contains no data rows. This condition is the most common cause.
  - Cost Management export generated an empty file (no data for the time period)
  - ETL pipeline created an empty parquet file during transformation
  - File was created but data write operation failed

- **Schema mismatch**: The parquet file schema doesn't match the ingestion mapping reference for the target table.
  - Columns in the parquet file may have different names or data types than expected
  - The ingestion mapping (for example, `<table>_mapping`) might be outdated or incorrect
  - New columns were added to the export schema that aren't in the mapping

- **Corrupted or invalid parquet files**: The source file may be malformed, corrupted, or not a valid parquet file.

- **Missing or incorrect ingestion mapping**: The referenced mapping (for example, `Costs_raw_mapping`) doesn't exist or has incorrect column definitions.

- **Data type conversion errors**: Data in the parquet file can't be converted to the target column types defined in the table schema.

- **File access issues**: Data Explorer can't access the parquet file in storage due to permissions or network issues.

**Mitigation steps**:

1. **Check ingestion failures in Data Explorer**:

   - Connect to your Data Explorer cluster/database
   - Run the following query to see detailed error information:

     ```kusto
     .show ingestion failures
     | where FailedOn > ago(4h) and Database == "<YourDatabaseName>"
     | project FailedOn, Table, IngestionSourcePath, ErrorCode, Details
     ```

   - Review the `Details` column for specific error messages about empty files, schema mismatches, or data issues
   - Look for error codes like `BadRequest_NoRecordsOrWrongFormat` which indicates an empty file

2. **Check if the parquet file is empty**:

   - Download the problematic parquet file from the ingestion container (path is in the error message)
   - Use a parquet viewer tool or Azure Storage Explorer to inspect the file
   - Check the file size - if it's very small (< 1KB), it's likely empty
   - Verify the file contains data rows
   - **If empty**: This condition is expected when there's no data for the time period. You can safely delete the file from the ingestion container. Cost Management might export empty files for months with no usage.

3. **Verify the ingestion mapping exists and is correct**:

   - Run this query in Data Explorer to check if the mapping exists:

     ```kusto
     .show table <TableName> ingestion mappings
     ```

   - If the mapping is missing, recreate it. Check the FinOps hub deployment logs for mapping creation errors.
   - If the mapping exists, verify it matches the expected schema for your data source

4. **Check for schema changes**:

   - If you recently updated Cost Management exports or changed export versions (for example, from FOCUS 1.0 to 1.2), the schema might have changed
   - Verify the export dataset version in the `manifest.json` file in the `msexports` container
   - Confirm FinOps hubs supports the dataset version - see [supported datasets](../hubs/data-processing.md#datasets)

5. **Check Data Explorer diagnostics**:

   - In the Azure portal, navigate to your Data Explorer cluster
   - Go to **Monitoring** > **Diagnostic settings**
   - Enable `FailedIngestion` diagnostic logs if not already enabled
   - Review logs in Log Analytics for detailed error information

6. **Redeploy FinOps hubs if mappings are missing**:

   - If ingestion mappings are missing or corrupted, redeploy FinOps hubs to recreate them
   - This action recreates all tables, mappings, and functions without data loss.

7. **Review Azure Data Explorer metrics**:

   - Check the **Ingestion result** metric in Azure Monitor
   - Filter by status to see success vs failure rates
   - See [Monitor queued ingestion](/azure/data-explorer/monitor-queued-ingestion) for more details

8. **Rerun ingestion after fixing the issue**:
   - After resolving the root cause, rerun the `ingestion_ExecuteETL` pipeline
   - Specify the folder path from the error message as the parameter
   - Monitor the pipeline execution to confirm successful ingestion
   - Note: You don't need to reingest empty files - you can safely ignore them.

**Additional resources**:

- [Azure Data Explorer ingestion error codes](/azure/data-explorer/error-codes)
- [Ingestion behavior of invalid data](/azure/data-explorer/ingest-invalid-data)
- [Data Explorer ingestion overview](/azure/data-explorer/ingest-data-overview)
- [Kusto ingestion failures command](/kusto/management/ingestion-failures)

If you continue to experience this error after following these steps, please [report the issue](https://aka.ms/ftk/ideas) with the following information:

- Complete error message from the ADF pipeline
- Output from the `.show ingestion failures` query
- Dataset type and version from the manifest.json file
- FinOps hubs version

<br>

## DataExplorerIngestionMappingFailed

<sup>Severity: Critical</sup>

Data Explorer couldn't create an ingestion mapping for the specified table.

**Mitigation**: Fix the error and rerun ingestion for the specified folder path. If you continue to see this error, report an issue at <https://aka.ms/ftk/ideas>.

<br>

## DataExplorerIngestionTimeout

<sup>Severity: Critical</sup>

Data Explorer ingestion timed out after 2 hours while waiting for available capacity.

**Mitigation**: Rerun this pipeline to reattempt ingestion. If you continue to see this error, report an issue at <https://aka.ms/ftk/ideas>.

<br>

## DataExplorerPostIngestionDropFailed

<sup>Severity: Critical</sup>

Data Explorer post-ingestion cleanup (drop extents from the final table) failed. Data from a previous ingestion may be present in reporting, which could result in duplicated and inaccurate costs.

This error can occur when:

- The Data Explorer cluster experiences capacity issues or high resource utilization.
- The drop extents command encounters an invalid expression or syntax error
- There are permission issues accessing the Data Explorer database
- Network connectivity issues exist between Data Factory and Data Explorer.

**Mitigation**:

1. **Review the detailed error message**: Go to Azure Data Factory > Monitor > Pipeline runs > select the failed run > view the "Post-Ingest Drop Failed Error" activity to see the specific Data Explorer error code and message.

2. **Common solutions based on error type**:

   - **If you see "Failed to interpret Post-Ingest Drop Failed Error fail message or error code"**: This error indicates that the dynamic expression in the Fail activity couldn't be evaluated. This error typically means:

     - The `Post-Ingest Cleanup` activity failed but didn't return error details in the expected format
     - Check the `Post-Ingest Cleanup` activity output for the actual Data Explorer error
     - See [ErrorCodeNotString](#errorcodenotstring) for more details on this specific error pattern

   - **For capacity or resource issues**:

     - Wait a few minutes and rerun the pipeline
     - Check Data Explorer cluster metrics in Azure Monitor
     - Consider scaling up the cluster if consistently hitting capacity limits

   - **For permission issues**:

     - Verify the Data Factory managed identity has proper permissions on the Data Explorer database
     - Ensure the managed identity has at least "Database Ingestor" and "Database Admin" roles

   - **For syntax or expression errors**:
     - Review the Data Explorer command logs using `.show commands` in the Data Explorer query editor
     - Check for recent schema changes that might affect the drop extents query

3. **Rerun ingestion**: Once the issue is resolved, rerun data ingestion for the specified folder using the `ingestion_ExecuteETL` pipeline in Azure Data Factory.

4. **Prevent data duplication**: If the error persists, you may need to manually clean up duplicate extents using Data Explorer commands before rerunning ingestion. Contact support for assistance.

For more information, see:

- [Azure Data Factory Fail activity error codes](/azure/data-factory/control-flow-fail-activity#understand-the-fail-activity-error-code)
- [Troubleshoot Azure Data Explorer connector](/azure/data-factory/connector-troubleshoot-azure-data-explorer)
- [Monitor Azure Data Explorer ingestion](/azure/data-explorer/monitor-data-explorer)

Report unresolved issues at <https://aka.ms/ftk/ideas>.

<br>

## DataExplorerPreIngestionDropFailed

<sup>Severity: Critical</sup>

Data Explorer pre-ingestion cleanup (drop extents from the raw table) failed. Ingestion didn't complete.

This error occurs when the Data Explorer cleanup step that runs before ingesting new data fails. This cleanup is necessary to prevent duplicate data in the raw tables.

**Mitigation**:

1. **Review the detailed error message**: Go to Azure Data Factory > Monitor > Pipeline runs > Select the failed run > View the "Pre-Ingest Drop Failed Error" activity to see the specific Data Explorer error code and message.

2. **Common solutions based on error type**:

   - **If you see "Failed to interpret Pre-Ingest Drop Failed Error fail message or error code"**: See [ErrorCodeNotString](#errorcodenotstring) for troubleshooting steps.

   - **For capacity or resource issues**:

     - Wait a few minutes and rerun the pipeline
     - Check Data Explorer cluster metrics in Azure Monitor

   - **For permission issues**:

     - Verify the Data Factory managed identity has "Database Admin" role on the Data Explorer database

   - **For syntax or expression errors**:
     - Review the Data Explorer command logs using `.show commands` in the Data Explorer query editor

3. **Rerun ingestion**: Once the issue is resolved, rerun data ingestion for the specified folder using the `ingestion_ExecuteETL` pipeline in Azure Data Factory.

For more information, see the mitigation steps for [DataExplorerPostIngestionDropFailed](#dataexplorerpostingestiondropfailed).

Report unresolved issues at <https://aka.ms/ftk/ideas>.

<br>

## DeploymentOutputEvaluationFailed

<sup>Severity: Major</sup>

FinOps hubs 0.8 sets the Azure Data Explorer "trustedExternaltenants" security setting to lock the cluster down so it can only be access from specific, trusted tenants. This setting can be set for the first deployment, but cannot be set again in a second deployment. You may see the following error if you try to redeploy FinOps hubs 0.8 on top of an existing 0.8 deployment:

> _The template output 'clusterUri' is not valid: The language expression property 'uri' doesn't exist, available properties are 'trustedExternalTenants, enableStreamingIngest, publicNetworkAccess, enableAutoStop, provisioningState'._

We are following up with the Azure Data Explorer team to identify the correct resolution.

**Mitigation**: Deploy FinOps hubs 0.9. The template no longer includes this setting.

<br>

## DeploymentScriptACIProvisioningTimeout

<sup>Severity: Major</sup>

FinOps hub deployments use `Microsoft.Resources/deploymentScripts` resources to run PowerShell setup scripts. Each deployment script provisions a temporary Azure Container Instance (ACI) to execute its script. If that container instance doesn't start in time, the deployment script — and the overall deployment — fails with `DeploymentScriptACIProvisioningTimeout`.

This error isn't caused by the script itself; it means the underlying ACI never finished provisioning. We've seen two causes:

- **Transient ACI capacity or scheduling delay.** The container instance service is momentarily unable to place the container. This condition usually resolves on its own.
- **Restrictive tenant security policies (for example, Microsoft SFI) blocking the deployment script's use of a storage account key.** The container gets stuck in a `Waiting to run` or `Creating` state and never progresses.

**Mitigation**:

1. **Retry the deployment.** Most instances of this error are transient — simply redeploying resolves it.
2. **If it keeps failing, set the `SecurityControl` tag to `Ignore` on the target resource group before deploying.** Some tenant security policies disable the shared storage account key that deployment scripts rely on; this tag bypasses that restriction for the deployment.

Report unresolved issues at <https://aka.ms/ftk/ideas>.

<br>

## ExportDataNotFound

<sup>Severity: Critical</sup>

Exports weren't found in the specified storage path.

**Mitigation**: Confirm that a [Cost Management export](https://aka.ms/exportsv2) was created and configured with the correct storage account, container, and storage path. After creating the export, select **Run now** to start the export process. Exports can take 15-30 minutes to complete depending on the size of the account. If you intended to use FinOps hubs, correct the storage URL to point to the `ingestion` container. Refer to the `storageUrlForPowerBI` output from the FinOps hub deployment for the full URL.

<br>

## ExportTypeNotDefined

<sup>Severity: Critical</sup>

Managed exports don't support this billing scope type.

**Mitigation**: Remove the unsupported billing scope from `settings.json`, confirm that FinOps hubs support the billing scope, and manually create new Cost Management exports for the billing scope.

<br>

## ExportTypeUnsupported

<sup>Severity: Critical</sup>

Managed exports don't support Microsoft Customer Agreements.

**Mitigation**: Remove the MCA billing scope from `settings.json` and manually create new Cost Management exports for each MCA billing profile for FOCUS cost, pricesheet, reservation details, reservation transactions, and reservation recommendations.

<br>

## ErrorCodeNotString

<sup>Severity: Critical</sup>

This error occurs when an Azure Data Factory Fail activity cannot evaluate its dynamic error message or error code expression to a valid string. The error message typically appears as "Failed to interpret _[activity_name]_ fail message or error code" with error code `ErrorCodeNotString`.

**Common scenarios**:

- A parent activity (like `Post-Ingest Cleanup`, `Pre-Ingest Cleanup`, or `Ingest Data`) failed but didn't produce error output in the expected format
- The dynamic expression tries to access a property that doesn't exist in the activity output
- The activity output is null, empty, or not in the expected JSON structure

**Mitigation**:

1. **Identify the root cause activity**: Look at which activity triggered the Fail activity (for example, if you see "Post-Ingest Drop Failed Error", check the "Post-Ingest Cleanup" activity).

2. **Review the parent activity output**:

   - Go to Azure Data Factory > Monitor > Pipeline runs.
   - Select the failed pipeline run.
   - Find and select the activity that ran just before the Fail activity.
   - Review the **Output** tab to see the actual error details.
   - Look for any error messages or codes that explain why the activity failed.

3. **Check for Data Explorer-specific issues** (for ingestion pipeline errors):

   - **Resource capacity**: The Data Explorer cluster might be at capacity. Check cluster metrics in Azure Monitor.
   - **Command syntax errors**: Review Data Explorer command history by running `.show commands` in the query editor.
   - **Permission issues**: Verify the managed identity has proper database permissions.
   - **Network connectivity**: Ensure Data Factory can reach the Data Explorer cluster.

4. **Common Data Explorer troubleshooting commands**:

   ```kusto
   // Check recent failed operations
   .show operations
   | where StartedOn > ago(4h) and State == "Failed"

   // Check ingestion failures
   .show ingestion failures
   | where FailedOn > ago(4h)

   // Check command history
   .show commands
   | where StartedOn > ago(4h)
   ```

5. **After resolving the underlying issue**: Rerun the failed pipeline from Azure Data Factory.

**Related errors**: You often see this error with:

- [DataExplorerPostIngestionDropFailed](#dataexplorerpostingestiondropfailed)
- [DataExplorerPreIngestionDropFailed](#dataexplorerpreingestiondropfailed)
- [DataExplorerIngestionFailed](#dataexploreringestionfailed)

For more information, see:

- [Azure Data Factory Fail activity documentation](/azure/data-factory/control-flow-fail-activity#understand-the-fail-activity-error-code)
- [Troubleshoot Azure Data Factory pipelines](/azure/data-factory/data-factory-troubleshoot-guide)
- [Azure Data Explorer troubleshooting guide](/azure/data-explorer/troubleshoot-database-table)

Report unresolved issues at <https://aka.ms/ftk/ideas>.

<br>

## HubDataNotFound

<sup>Severity: Critical</sup>

FinOps hub data was not found in the specified storage account.

**Mitigation**: This error assumes you're connecting to a FinOps hub deployment. If you're using raw exports, correct the storage path so it doesn't reference the `ingestion` container. Confirm the following conditions:

1. The storage URL matches the `StorageUrlForPowerBI` output on the FinOps hub deployment.
2. Cost Management exports are configured to point to the same storage account by using the `msexports` container.
3. Cost Management exports show a successful export in the run history.
4. FinOps hub data factory triggers are all started.
5. FinOps hub data factory pipelines are successful.

For more details and debugging steps, see [Validate your FinOps hub deployment](../help/troubleshooting.md#validate-your-finops-hub-deployment).

<br>

## HubInitializationFailed

<sup>Severity: Critical</sup>

Hub initialization failed because a Data Explorer command in the `config_InitializeHub` pipeline run failed. Hub settings or open data tables might be missing. Until they're loaded, columns that come from open data, like `PricingUnit`, stay empty on ingested data.

**Mitigation**: Open the failed pipeline run in Data Factory and check the failed activity for the error. Then do the following:

1. Re-run the `config_InitializeHub` pipeline. If the error is a throttling error (429), re-run it when no data is being ingested.
2. Confirm the open data tables are loaded. For example, run `PricingUnits | where isnotempty(PricingUnit) | count` in the `Ingestion` database. The count should be greater than zero.
3. Reingest the data that was ingested while the tables were empty. Those rows keep their empty columns until they're reingested.

If you continue to see this error, please report an issue at <https://aka.ms/ftk/ideas>.

<br>

## IngestionFilesNotFound

<sup>Severity: Critical</sup>

Unable to locate parquet files to ingest from the specified folder path.

**Mitigation**: Confirm the folder path is the full path, including the **ingestion** container and doesn't start with or end with a slash (**/**). Copy the path from the last successful **ingestion_ExecuteETL** pipeline run.

<br>

## InternalServiceError

When you ingest data, Microsoft Fabric Real-Time Intelligence might return an `InternalServiceError (520-UnknownError)` error code. The detailed error message might say:

> _Kusto client failed to send a request to the service: 'Unable to read data from the transport connection: An existing connection was forcibly closed by the remote host.'`_

The exact reason for this error is unknown. If you experience it, please file a support request with Microsoft Fabric to investigate further.

<!-- cSpell:ignore eventhouse -->

**Mitigation**: As a workaround, raise the minimum capacity for the Fabric eventhouse:

1. From the eventhouse ribbon, select **Capacity Planner** and make sure **Capacity Planner mode** is enabled.
2. In **Default minimum capacity**, enter **16** CUs, and then select **Done**.
3. Wait 30 minutes for the change to take effect, and then rerun the **ingestion_ExecuteETL** pipeline for that dataset and month.

Capacity Planner replaces the earlier minimum consumption setting, which used sizes like **Medium (18 CUs)**. Fabric maps Medium to 16 CUs in Capacity Planner. You're charged for the full minimum capacity even when the workload doesn't need it, so lower the value after ingestion succeeds. If **Capacity Planner mode** wasn't enabled before, turn it off again. That mode keeps the eventhouse active and holds at least 2 CUs even with no default set, so lowering the default alone doesn't stop the always-on cost. If the value exceeds your Fabric capacity, the pane shows a warning. If you configured a weekly schedule, scheduled blocks override the default, so make sure any block that covers the wait and the ingestion run is also set to at least 16 CUs. To learn more, see [Set the default minimum capacity](/fabric/real-time-intelligence/eventhouse-smart-capacity-control#set-the-default-minimum-capacity).

> [!WARNING]
> On an F0 capacity, or a hybrid capacity that runs **Real-Time Intelligence - Eventhouse** on demand, the minimum capacity is billed around the clock at the on-demand rate. A 16-CU minimum can cost many times more than an F2 capacity. After the rerun succeeds, turn off Capacity Planner mode or reset the minimum capacity to the previous value. To learn more, see [Fabric on-demand billing](/fabric/enterprise/on-demand-billing).

<br>

## InvalidEffectiveCost

<sup>Severity: Major</sup>

As of November 2024, Cost Management has a known bug where savings plan purchases are internally tracked as both actual and amortized costs. Because of this bug, FOCUS includes savings plan purchases in the calculation for `EffectiveCost`, which leads to inaccurate numbers in FinOps toolkit reports.

**Mitigation**: File a support request with the Microsoft Cost Management team with details about the issue to fix the underlying data. As of November 2024, the team is aware of the issue, but the fix has not yet been prioritized. In the interim, update to FinOps toolkit 0.7, which includes a workaround for FinOps hubs and storage-based Power BI reports.

<br>

## InvalidExportContainer

<sup>Severity: Critical</sup>

This file looks like it might be exported from Cost Management but it isn't in the correct container.

**Mitigation**: Update your Cost Management export to point to the `msexports` storage container. The `ingestion` container is only used for querying ingested cost data.

<br>

## InvalidExportVersion

<sup>Severity: Critical</sup>

FinOps hubs require FOCUS cost exports but this file looks like a legacy Cost Management export.

**Mitigation**: Create a new Cost Management export for FOCUS cost and either stop the current export or change it to export to a different storage container.

<br>

## InvalidHubVersion

<sup>Severity: Critical</sup>

FinOps hubs 0.1.1 and earlier don't work with the [Data ingestion Power BI report](../power-bi/data-ingestion.md).

**Mitigation**: Upgrade to the latest version of [FinOps hubs](../hubs/finops-hubs-overview.md) or download Power BI reports from [release 0.1.1](https://github.com/microsoft/finops-toolkit/releases/tag/v0.1.1).

<br>

## InvalidScopeId

<sup>Severity: Informational</sup>

The export path isn't a valid scope ID. FinOps hubs expect the export path to be an Azure resource ID for the scope the export was created to simplify management. It shouldn't cause failures, but might result in confusing results for scope-related reports.

**Mitigation**: Update the storage path for the Cost Management export to use the full Azure resource ID for the scope.

<br>

## LegacyFocusVersion

<sup>Severity: Informational</sup>

This error code is shown when the ingested data uses an older version of FOCUS. When found in the `x_SourceChanges` column, the code is informational only. When shown in Power BI storage reports when the Costs query fails to load, this means the **Deprecated: Perform Extra Query Optimizations** parameter is disabled.

FinOps hubs converts data to the latest FOCUS version so this should not cause an issue; however, the modernization transform cannot account for all scenarios and may result in unexpected results in some cases. Refer to documentation for known issues.

**Mitigation**: There are several ways to mitigate this message, depending on which tool you're using.

If using FinOps hubs with Data Explorer and seeing this in the `x_SourceChanges` column of the Costs table or related functions, update Cost Management cost exports to use the latest FOCUS version. No additional changes need to be made &nbsp; all data will be merged during Data Explorer ingestion.

If using storage reports and seeing this in the `x_SourceChanges` column of the Costs query, this message is a warning that this FOCUS version will be removed in a future update. While you can safely ignore this message, it will require an update in a future release. To avoid the message, update Cost Management exports to the latest FOCUS version, delete or move any older data using an older FOCUS version, and reexport historical data. If using FinOps hubs, delete or move data outside of the **ingestion** container. If hosting your own exports in storage, change the **Storage URL** parameter to a different folder path that does not include older FOCUS versions.

As of FinOps toolkit 0.7, support for older FOCUS versions has been deprecated to improve performance and scalability. We recommend updating to the latest FOCUS version and reexporting data to improve your experience. Set the **Deprecated: Perform Extra Query Optimizations** parameter to `TRUE` to ensure older FOCUS versions are supported and set it to `FALSE` to speed up performance and support larger datasets covering more cost or time. As of 0.7, this parameter is enabled by default for backwards compatibility. In FinOps toolkit 0.8, it will be disabled by default, but still available for backwards compatibility until on or after June 2025. If you cannot move off of old FOCUS versions or for the best performance and support for larger accounts or longer periods of time, we recommend using FinOps hubs with Data Explorer.

<br>

## ListCostLessThanContractedCost

<sup>Severity: Warning</sup>

`ListCost` (based on public, retail prices) is less than `ContractedCost` (based on negotiated discounts) in the data from Cost Management. This condition should never happen. This condition causes your savings calculations to be inaccurate.

**Mitigation**: Confirm the `ListUnitPrice` in the cost data matches the price data. If the list price is correct, file a support request with the Cost Management team to confirm both the `ListUnitPrice` and `ContractedUnitPrice` are correct and explain why the price after negotiated discounts is higher than public, retail rates.

For details on how data quality issues affect savings calculations, see [Understanding savings calculations](../hubs/savings-calculations.md).

<br>

## ManifestReadFailed

<sup>Severity: Critical</sup>

FinOps hub **msexports_ExecuteETL** pipeline failed to read the Cost Management manifest file.

**Mitigation**:

1. If the error occurred on a working hub instance when no changes were made to the hub or export, then Cost Management possibly changed the manifest schema for an existing API version.
2. If the error occurred after you create a new or change an existing export, then the export API version might use a new unsupported manifest schema.
3. If the error occurred after a hub deployment (initial install or upgrade), the deployment might have failed or there might be a bug in the pipeline.

To confirm the manifest schema (\#1) or API version (\#2):

<!-- prettier-ignore-start -->
1. Open the hub storage account in the Azure portal or storage explorer.
2. If in the Azure portal, go to **Storage browser** in the menu.
3. Select the **msexports** container.
4. Navigate down the file hierarchy for the export with the issue (see the manifest location in the error message).
5. Find the **manifest.json** file and select the menu (**⋯**), then select **View/edit**.
6. Identify the following properties:

   ```json
   {
     "exportConfig": {
       "resourceId": "<scope-id>/providers/Microsoft.CostManagement/exports/<export-name>",
       "dataVersion": "<dataset-version>",
       "apiVersion": "2023-07-01-preview",
       "type": "<dataset-type>",
       ...
     },
     ...
   }
   ```

7. Confirm they're set to the following supported values:
   - **resourceId** can be any scope ID and any export name, but it must exist with the "Microsoft.CostManagement/exports" resource type. It's case-insensitive.
   - **type** must exist, but shouldn't fail with this error for any non-null value.
   - **dataVersion** must exist, but shouldn't fail with this error for any non-null value.
   - **apiVersion** isn't used explicitly but can signify changes to the manifest schema. See [supported API versions](../hubs/data-processing.md#datasets) for details.
8. If you're using a newer API version:
   1. To track adding support for the new API version, [create a change request issue in GitHub](https://aka.ms/ftk/ideas).
   2. Delete the export in Cost Management.
   3. Create an export using the [New-FinOpsCostExport PowerShell command](../powershell/cost/New-FinOpsCostExport.md) using a supported API version.
      > [!TIP]
      > If you consider yourself a power user, you may want to try updating the pipeline yourself for the quickest resolution. To do that, open Data Factory, navigate to Author > Pipelines > msexports*ExecuteETL, and select the applicable "Set" activities and update the **Settings** > **Value** property as needed. If you do this, you do not need to re-create the export with an older version. Please still report the issue and consider sharing the new JSON from the `{}` icon at the top-right of the pipeline designer.*
9. If you notice the properties changed for a supported API version:
   1. To track the breaking change, [create a change request issue in GitHub](https://aka.ms/ftk/ideas). Include the **type**, **dataVersion**, and **apiVersion** from your manifest.json file.
   2. File a support request with Cost Management to request their change be reverted as it breaks everyone using FinOps hubs or other custom solutions. Include the following details to help the Cost Management support team identify the issue within their system. Cost Management doesn't have context about FinOps hubs, so you should keep the details focused on Cost Management functionality. Here's an example:
      > I use Cost Management exports to pull my cost data into ADLS. I have an ADF pipeline that processes the data when manifest files are written. My pipeline was built on API version `<your-supported-api-version>` which expects `exportConfig.resourceId`, `exportConfig.type`, and `exportConfig.dataVersion` properties to be delivered consistently. I noticed these files aren't included in the manifest file for this API version for my export that ran on `<your-export-date>`. I expect the manifest file to never change for an existing API version. Can you please revert these changes?
      >
      > To help you troubleshoot, here is my manifest file: {your-manifest-json}
<!-- prettier-ignore-end -->

If the manifest properties look good and it was a new or upgraded FinOps hub instance, confirm the deployment:

1. Open the hub resource group in the Azure portal.
2. Select **Settings** > **Deployments** in the menu on the left.
3. Confirm all deployments are successful. Specifically, look for the following deployment names:
   - main
   - hub
   - dataFactoryResources
   - storage
   - keyVault
4. If any deployments failed, review the error message to determine if it's something you can resolve yourself (for example, name conflict, fixable policy violation).
5. If the error seems transient, try deploying again.
6. If the error persists, create a [discussion](https://aka.ms/ftk/discuss) to see if anyone else is facing an issue or knows of a possible workaround (especially for policy issues).
7. If the error is clearly a bug or feature gap, [create a bug or feature request issue in GitHub](https://aka.ms/ftk/ideas).

We try to respond to issues and discussions within three business days. Need live help? Join our [biweekly office hours](https://aka.ms/ftk/office-hours).

<!--
TODO: Consider the following ways to streamline this in the future:
1. Opt-in telemetry/email to the FTK team when errors happen in the pipeline
2. Detect these errors from the Data ingestion report.
3. Create a hub configuration workbook to detect configuration issues.
4. Consider renaming the main deployment file so it doesn't risk conflicting with other deployments.
-->

<br>

## MissingContractedCost

<sup>Severity: Informational</sup>

This error code appears in the `x_SourceChanges` column when `ContractedCost` is either null or 0 and `EffectiveCost` is greater than 0. The error indicates Microsoft Cost Management didn't include `ContractedCost` for the specified rows, which means savings can't be calculated.

**Mitigation**: As a workaround for the missing data, FinOps toolkit reports copy the `EffectiveCost` into the `ContractedCost` column for rows flagged with this error code. Savings aren't available for these records.

To calculate complete savings, you can join cost and usage data with prices. For more information, see [issue #873](https://github.com/microsoft/finops-toolkit/issues/873).

<br>

## MissingContractedUnitPrice

<sup>Severity: Informational</sup>

This error code appears in the `x_SourceChanges` column when `ContractedUnitPrice` is either null or 0 and `EffectiveUnitPrice` is greater than 0. The error indicates Microsoft Cost Management didn't include `ContractedUnitPrice` for the specified rows, which means savings can't be calculated.

**Mitigation**: As a workaround for the missing data, FinOps toolkit reports copy the `EffectiveUnitPrice` into the `ContractedUnitPrice` column for rows flagged with this error code. Savings aren't available for these records.

To calculate complete savings, you can join cost and usage data with prices. For more information, see [issue #873](https://github.com/microsoft/finops-toolkit/issues/873).

For details on how missing prices affect savings calculations, see [Understanding savings calculations](../hubs/savings-calculations.md).

<br>

## MissingEffectiveCost

<sup>Severity: Informational</sup>

This error code appears in the `x_SourceChanges` column when commitment discount usage has a contracted cost but `EffectiveCost` is null or 0. FinOps hubs doesn't change the effective cost, so commitment discount savings for these rows are overstated.

**Mitigation**: Export the affected months from Cost Management again and reingest the data. If the effective cost is still 0, file a support request with the Cost Management team.

<br>

## MissingListCost

<sup>Severity: Informational</sup>

This error code appears in the `x_SourceChanges` column when `ListCost` is either null or 0 and `ContractedCost` is greater than 0. The error indicates Microsoft Cost Management didn't include `ListCost` for the specified rows, which means savings can't be calculated.

**Mitigation**: As a workaround for the missing data, FinOps toolkit reports copy the `ContractedCost` into the `ListCost` column for rows flagged with this error code. Savings aren't available for these records.

To calculate complete savings, you can join cost and usage data with prices. For more information, see [issue #873](https://github.com/microsoft/finops-toolkit/issues/873).

<br>

## MissingListUnitPrice

<sup>Severity: Informational</sup>

This error code appears in the `x_SourceChanges` column when `ListUnitPrice` is either null or 0 and `ContractedUnitPrice` is greater than 0. The error indicates Microsoft Cost Management didn't include `ListUnitPrice` for the specified rows, which means savings can't be calculated.

**Mitigation**: As a workaround for the missing data, FinOps toolkit reports copy the `ContractedUnitPrice` into the `ListUnitPrice` column for rows flagged with this error code. Savings aren't available for these records.

To calculate complete savings, you can join cost and usage data with prices. For more information, see [issue #873](https://github.com/microsoft/finops-toolkit/issues/873).

For details on how missing prices affect savings calculations, see [Understanding savings calculations](../hubs/savings-calculations.md).

<br>

## MissingProviderName

<sup>Severity: Informational</sup>

This error code appears in the `x_SourceChanges` column when `ProviderName` is null. The error indicates the provider of the dataset (for example, Microsoft Cost Management) didn't include a `ProviderName` value for the specified rows.

**Mitigation**: As a workaround to the missing data, FinOps toolkit reports try to identify the provider based on the available columns.

<br>

## MissingXEffectiveUnitPrice

<sup>Severity: Informational</sup>

This error code appears in the `x_SourceChanges` column when commitment discount usage has a contracted cost but `x_EffectiveUnitPrice` is null or 0. FinOps hubs doesn't change the effective unit price.

**Mitigation**: Export the affected months from Cost Management again and reingest the data. If the effective unit price is still 0, file a support request with the Cost Management team.

<br>

## Query '...' references other queries or steps

<sup>Severity: Minor</sup>

The source of this error is unknown. This error might appear randomly when refreshing Power BI data.

**Mitigation**: If you receive this error, select **Apply change** again.

This error has only been reported in storage reports. If you have long data refresh times or experience this error often, consider switching to [FinOps hubs](../hubs/finops-hubs-overview.md) with Data Explorer. Data Explorer uses KQL reports which don't require scheduling or incremental refresh. Data is pulled when you open the report, so reports always show the latest data.

<br>

## ResourceAccessForbiddenException

<sup>Severity: Major</sup>

Power BI: An exception of the 'Microsoft.Mashup.Engine.Interface.ResourceAccessForbiddenException' type was thrown

This error indicates that the account loading data in Power BI doesn't have the [Storage Blob Data Reader role](/azure/role-based-access-control/built-in-roles#storage-blob-data-reader). Grant this role to the account loading data in Power BI.

<br>

## Response payload size is... and has exceeded the limit

<sup>Severity: Major</sup>

Azure Resource Graph queries in the Governance and Usage optimization Power BI reports may return an error similar to:

> _OLE DB or ODBC error: [Expression.Error] Please provide below info when asking for support: timestamp = {timestamp}, correlationId = {guid}. Details: Response payload size is {number}, and has exceeded the limit of 16777216. Please consider querying less data at a time and make paginated call if needed._

Azure Resource Graph enforces a 16-MB response payload limit per query. FinOps toolkit reports automatically paginate queries in batches of subscriptions to stay within this limit, so most environments shouldn't encounter this error. The base batch size is 100 subscriptions (set by the `ftk_ARGBatchSize` function), but some queries multiply this value for tables that return less data per resource, so the effective batch size varies by table. If you still see this error, it means the resources in a single batch of subscriptions exceed the 16-MB limit.

**Mitigation**: Try the following options in order:

### Option 1: Reduce the batch size

Reduce the base number of subscriptions queried in each batch (some tables multiply this value, so the effective batch size for those tables will still be smaller, but proportionally reduced):

1. Open Power BI Desktop and select **Transform data** from the ribbon.
2. In the **Queries** pane on the left, expand the **Functions** folder.
3. Select the **ftk_ARGBatchSize** function.
4. Change the return value from `100` to a smaller number, such as `20` or `10`.
5. Select **Close & Apply** to save changes.

### Option 2: Filter by resource group or tags

Add a filter clause to the failing query to reduce the number of resources returned:

1. Open Power BI Desktop and select **Transform data** from the ribbon.
2. In the **Queries** pane on the left, expand the **Resource Graph** folder.
3. Select the query that's failing, such as **NetworkSecurityGroups** or **Resources**.
4. In the query editor, find the `query = "` section in the formula bar.
5. Add a filter clause after the `| where type` line and before any `| extend` clauses. For example:

   ```kusto
   | where resourceGroup in~ ('rg-production', 'rg-staging')
   ```

   Or filter by tags:

   ```kusto
   | where tags.Environment =~ 'Production'
   ```

6. Select **Close & Apply** to save changes.

### Option 3: Remove unnecessary columns

Reduce the payload size by removing columns you don't need:

1. Open the query in Power Query Editor (steps 1-3 from Option 2).
2. In the query text, remove column names from the `extend` or `project` statements that you don't need for your analysis.
3. Be careful not to remove columns that are used in report visuals or relationships.

### Option 4: Disable the failing query

If a specific query consistently fails and isn't critical to your needs:

1. In Power Query Editor, right-click the failing query in the **Queries** pane.
2. Uncheck **Enable load** to prevent the query from loading data.
3. The query will remain in the report but won't execute during refresh.

For more information about Azure Resource Graph limits, see [Working with large Azure resource data sets](/azure/governance/resource-graph/concepts/work-with-data).

<br>

## RoleAssignmentUpdateNotPermitted

<sup>Severity: Minor</sup>

If you deleted FinOps hubs and are attempting to redeploy it with the same values, including the Managed Identity name, you might encounter the following known issue:

```json
"code": "RoleAssignmentUpdateNotPermitted",
"message": "Tenant ID, application ID, principal ID, and scope are not allowed to be updated."
```

**Mitigation**: To fix that issue you have to remove the stale identity:

- Go to the storage account and select **Access control (IAM)** in the menu.
- Select the **Role assignments** tab.
- Find any role assignments with an "unknown" identity and delete them.

<br>

## RoleAssignmentExists

<sup>Severity: Minor</sup>

When you upgrade FinOps hubs from one version to another, you might encounter the following error if role assignments created in a previous deployment still exist:

```json
"code": "RoleAssignmentExists",
"message": "The role assignment already exists."
```

This is likely because a managed identity was explicitly deleted without first removing all of its role assignments.

**Mitigation**: To fix this issue, delete the orphaned role assignments in the Azure portal:

- Go to the resource group or affected resource (such as Data Explorer cluster).
- Select **Access control (IAM)** in the menu.
- Select the **Role assignments** tab.
- Find and delete any role assignments with an unknown identity.

<br>

## SchemaLoadFailed

<sup>Severity: Critical</sup>

FinOps hub **msexports_ETL_ingestion** pipeline failed to load the schema file.

**Mitigation**: Review the error message to note the dataset type and version, which are formatted with an underscore (for example, `<type>_<version>` or `FocusCost_1.0`). Confirm that the deployed version of FinOps hubs supports the dataset and type. See [supported datasets](../hubs/data-processing.md#datasets) for details.

<br>

## SchemaNotFound

<sup>Severity: Critical</sup>

FinOps hub **msexports_ExecuteETL** pipeline wasn't able to find the schema mapping file for the exported dataset.

**Mitigation**: Confirm the dataset type and version are supported. See [supported datasets](../hubs/data-processing.md#datasets) for details. If the dataset is supported, confirm the hub version with the [Data ingestion report](../power-bi/data-ingestion.md).

To add support for another dataset, create a custom mapping file and save it to `config/schemas/<dataset-type>_<dataset-version>.json`. The `<dataset-type>` `<dataset-version>` values must match what Cost Management uses. To identify the datatype for each column, use an existing schema file as a template. Some datasets have different schemas for EA and Microsoft Customer Agreement (MCA). They can't be identified by using these attributes and might cause an issue if you have both account types. We're working on adding datasets and account for the EA and MCA differences by aligning to FOCUS.

<br>

## The import Storage URL matches no exports

<sup>Severity: Major</sup>

If you see this error in FinOps toolkit 0.8 reports, the error occurs because of a reference to a parameter that doesn't exist.

**Mitigation**: This error was fixed in FinOps toolkit 0.9. Update to the latest release to apply the fix. If you need to apply the fix directly to the 0.8 reports, edit the **ftk_DemoFilter** function in the advanced editor and change the contents to: `() => ""`. Save, then close and apply all changes.

<br>

## UnknownExportFile

<sup>Severity: Informational</sup>

The file in hub storage doesn't look like it was exported from Cost Management. File is ignored.

**Mitigation**: The **msexports** container is intended for Cost Management exports only. Move other files to another storage container.

<br>

## UnknownFocusVersion

<sup>Severity: Informational</sup>

This error code is shown in the `x_SourceChanges` column when a FOCUS version could not be identified.

**Mitigation**: Validate that the FOCUS dataset is using a supported FOCUS version. Report this issue with an anonymized sample of the data at <https://aka.ms/ftk/ideas> to investigate further.

<br>

## UnknownHubVersion

<sup>Severity: Critical</sup>

Unable to identify the version of FinOps hubs from the settings file. Verify settings are correct. FinOps hubs 0.1.1 and earlier don't work with this Power BI report.

**Mitigation**: Upgrade to the latest version of [FinOps hubs](../hubs/finops-hubs-overview.md) or download Power BI reports from the [FinOps toolkit v0.1.1 release](https://github.com/microsoft/finops-toolkit/releases/tag/v0.1.1).

<br>

## UnsupportedExportFileType

<sup>Severity: Critical</sup>

Unable to ingest the specified export file because the file type isn't supported.

**Mitigation**: Either convert the file to a supported file format before adding it to the **msexports** container or add support for converting the new file type to the **msexports_ETL_ingestion** pipeline.

<br>

## UnsupportedExportType

<sup>Severity: Warning</sup>

The export manifest in hub storage indicates the export was for an unsupported dataset. The system reports the exported data as ingestion errors.

**Mitigation**: Create a new Cost Management export for FOCUS cost and either stop the current export or change it to export to a different storage container.

<br>

## The {name} resource provider isn't registered in subscription {guid}

<sup>Severity: Minor</sup>

Open the subscription in the Azure portal, then select **Settings** > **Resource providers**, select the resource provider row (for example, Microsoft.EventGrid), then select the **Register** command at the top of the page. Registration might take a few minutes.

<br>

## The sku {SkuName} is not supported in {region}

<sup>Severity: Critical</sup>

The Azure Data Explorer cluster deployment failed because the selected SKU isn't available in the target region for your subscription. Not all Data Explorer SKUs are available in every region.

**Mitigation**: Check which SKUs are available in your region and choose one that's supported.

Using Azure PowerShell (requires the [Az.Kusto](/powershell/module/az.kusto) module):

```powershell
Get-AzKustoSku -Location "westus"
```

Using Azure REST API:

```http
GET https://management.azure.com/subscriptions/{subscriptionId}/providers/Microsoft.Kusto/locations/{location}/skus?api-version=2025-02-14
```

If your preferred SKU isn't listed, choose a different SKU or deploy to a region where it's available. The default dev/test SKU is `Dev(No SLA)_Standard_D11_v2`, and the lowest-cost dev/test SKU (`Dev(No SLA)_Standard_E2a_v4`) is available in most regions. For help choosing a SKU, see [Select a SKU for your Azure Data Explorer cluster](/azure/data-explorer/manage-cluster-choose-sku).

<br>

## x_PricingSubcategory shows the commitment discount ID

Cost Management exports before February 28, 2024, had a bug where `x_PricingSubcategory` was set incorrectly for committed usage. You should expect to see values like `Committed Spend` and `Committed Usage`. Instead, you might see values like:

- `Committed /providers/Microsoft.BillingBenefits/savingsPlanOrders/###/savingsPlans/###`
- `Committed /providers/Microsoft.Capacity/reservationOrders/###/reservations/###`

If you see these values, re-export the cost data for that month. If you need to export data for an older month that isn't available, contact support to request the data be exported for you to resolve the data quality issue from the previous export runs.

<br>

## Power BI: Reports are missing data for specific dates

If your report is missing all data for one or more months, check the **Number of Months**, **RangeStart**, and **RangeEnd** parameters to ensure the data isn't being filtered out.

To check parameters, select **Transform data** > **Edit parameters** in the ribbon or select the individual parameters in the **🛠️ Setup** folder from the query editor window.

- If you want to always show a specific number of recent months, set **Number of Months** to the number of closed (completed) months. The current month is an extra month in addition to the closed number of months.
- If you want a fixed date range that doesn't change over time (for example, fiscal year reporting), set **RangeStart** and **RangeEnd**.
- If you want to report on all data available, confirm that all three date parameters are empty.

For more information, see [Set up your first report](../power-bi/setup.md).

<br>

## Power BI: Reports are empty (no data)

If you don't see any data in your Power BI or other reports or tools, try the following steps based on your data source:

1. If you're using the Cost Management connector in Power BI, check the `Billing Account ID` and `Number of Months` parameters to ensure they're set correctly. Keep in mind old billing accounts might not have data for recent months.
2. If you're using FinOps hubs, check the storage account to ensure data is populated in the **ingestion** container. You should see either a **providers** or **subscriptions** folder. Use the following sections to troubleshoot further.

### FinOps hubs: Ingestion container is empty

If the **ingestion** container is empty, open the Data Factory instance in Data Factory Studio and select **Manage** > **Author** > **Triggers**. Verify that the **msexports_FileAdded** trigger is started. If not, start it.

If the trigger fails to start with a "resource provider isn't registered" error, open the subscription in the Azure portal. Then select **Settings** > **Resource providers**, select the **Microsoft.EventGrid** row, and select the **Register** command at the top of the page. Registration might take a few minutes.

After registration completes, start the **msexports_FileAdded** trigger again.

After the trigger is started, rerun all connected Cost Management exports. Data should be fully ingested within 10-20 minutes, depending on the size of the account.

If the issue persists, check if Cost Management exports are configured with file partitioning enabled. If you find it disabled, turn it on and rerun the exports.

Confirm the **ingestion** container is populated and refresh your reports or other connected tools.

### FinOps hubs: Files available in the ingestion container

If the **ingestion** container isn't empty, confirm whether you have **parquet** or **csv.gz** files by drilling into the folders.

Once you know, verify the **FileType** parameter is set to `.parquet` or `.gz` in the Power BI report. See [Connect to your data](../power-bi/reports.md#connect-to-your-data) for details.

If you're using another tool, ensure it supports the file type you're using.

<br>

## Power BI: The remote name couldn't be resolved: '\<storage-account>.dfs.core.windows.net'

This error message indicates that the storage account name is incorrect. If you're using FinOps hubs, verify the **StorageUrl** parameter from the deployment. See [Connect to your data](../power-bi/reports.md#connect-to-your-data) for details.

<br>

## Power BI: We can't convert the value null to type Logical

This error message indicates that the **Billing Account ID** parameter is empty. If you're using FinOps hubs, set the value to the billing account ID you want. If you don't have access to the billing account or don't want to include commitment purchases and refunds, set the value to `0`. Then open the **CostDetails** query in the advanced editor and change the `2` to a `1`. This change tells the report not to load actual or billed cost data from the Cost Management connector. For more information, see [Connect to your data](../power-bi/reports.md#connect-to-your-data).

Applicable versions: **0.1 - 0.1.1** (fixed in **0.2**)

<br>

## Power BI: We cannot convert the value null to type Table

<sup>Severity: Critical</sup>

This error can occur when connecting Power BI storage reports to a storage account using the Blob endpoint instead of the required Data Lake Storage (DFS) endpoint.

**Mitigation**: Update your Storage URL parameter to use the Data Lake Storage endpoint:

1. Change `.blob.core.windows.net` to `.dfs.core.windows.net` in your Storage URL.
2. If you're using the Azure portal:
   - Open your storage account.
   - Select **Settings** > **Endpoints**.
   - Copy the **Data Lake Storage** URL (not the Blob service URL).

For example:

- ❌ Incorrect: `https://mystorageaccount.blob.core.windows.net/container`
- ✅ Correct: `https://mystorageaccount.dfs.core.windows.net/container`

If you still experience issues after using the correct endpoint, see [FinOps hubs: We can't convert the value null to type Table](#finops-hubs-we-cant-convert-the-value-null-to-type-table) for more troubleshooting steps.

<br>

## FinOps hubs: We can't convert the value null to type Table

This error typically indicates that data wasn't ingested into the **ingestion** container.

If you just upgraded to FinOps hubs 0.2, the problem could result from the Power BI report being old (from 0.1.x) or because you aren't using FOCUS exports. See the [Upgrade guide](../hubs/upgrade.md) for details.

See [Reports are empty (no data)](#power-bi-reports-are-empty-no-data) for more troubleshooting steps.

<br>

<!--
## Create a support request

If you're facing an error not listed above or need more help, file a [support request](/azure/azure-portal/supportability/how-to-create-azure-support-request) and specify the issue type as Billing.

<br>
-->

## Give feedback

Let us know how we're doing with a quick review. We use these reviews to improve and expand FinOps tools and resources.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Give feedback](https://portal.azure.com/#view/HubsExtension/InProductFeedbackBlade/extensionName/FinOpsToolkit/cesQuestion/How%20easy%20or%20hard%20is%20it%20to%20use%20FinOps%20toolkit%20tools%20and%20resources%3F/cvaQuestion/How%20valuable%20is%20the%20FinOps%20toolkit%3F/surveyId/FTK/bladeName/Toolkit/featureName/Help.DataDictionary)
<!-- prettier-ignore-end -->

If you're looking for something specific, vote for an existing idea or create a new one. Share ideas with others to get more votes. We focus on ideas with the most votes.

<!-- prettier-ignore-start -->
> [!div class="nextstepaction"]
> [Vote on or suggest ideas](https://github.com/microsoft/finops-toolkit/issues?q=is%3Aissue+is%3Aopen+sort%3Areactions-%2B1-desc)
<!-- prettier-ignore-end -->

<br>

## Related content

If you don't see the error you're experiencing, walk through the [troubleshooting guide](troubleshooting.md). If you have any questions, [start a discussion](https://aka.ms/ftk/discuss) or [create an issue](https://aka.ms/ftk/ideas) in GitHub.

<br>
