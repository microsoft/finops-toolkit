# AmazonS3 app

Copies an Amazon Web Services (AWS) FOCUS data export from an S3 bucket to the **ingestion** container.

## What it provides

- **`amazonS3` linked service** — S3 connection. The secret access key is stored in Key Vault.
- **`aws_ExecuteETL` pipeline** — Runs `aws_ETL_ingestion` for the current month and the previous `monthsBack` months (default: 1).
- **`aws_ETL_ingestion` pipeline** — Copies one billing period.
- **`aws_DailySchedule` trigger** — Runs `aws_ExecuteETL` every day at 08:00 UTC.

## How it works

For each billing period, `aws_ETL_ingestion`:

1. Lists the parquet files in `{export-path}/data/billing_period={yyyy-MM}/`.
2. Copies them as is to `Costs/{yyyy}/{MM}/aws/{account-id}/{run-id}__{file}.parquet`.
3. Deletes the parquet files from previous runs. Without this step, files from different runs drop each other's rows in Data Explorer.
4. Copies the AWS manifest as `manifest.json` to trigger ingestion.

Billing periods without files are skipped and existing data is kept.

## Dependencies

- **Core app** — provides the **ingestion** container.
- **AWS data export** — FOCUS 1.2 with AWS columns, parquet, and the **Overwrite existing data export file** option.
- **AWS IAM user** — needs `s3:ListBucket` on the bucket and `s3:GetObject` on the export files.

## Limitations

- Supports one export. Use an export from the AWS management account to cover all accounts in the organization.
- Files are written to the storage account of this hub. Sending AWS data to a remote hub is not supported.
- Data Explorer may not load the AWS `Tags` column because AWS uses a parquet `MAP` type. See [discussion #2053](https://github.com/microsoft/finops-toolkit/discussions/2053).
