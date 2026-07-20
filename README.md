# Serverless AWS Data Pipeline with Amazon QuickSight

This repository contains the Terraform configuration and application code required to provision and run an end-to-end automated serverless data processing pipeline on AWS.

The pipeline automates:

- raw data ingestion
- preprocessing with AWS Lambda
- schema cataloging with an AWS Glue Crawler
- ETL transformations using Apache Spark on AWS Glue
- visualization through Amazon QuickSight

## 🏗 Pipeline Architecture

- **Ingestion**: A raw `.csv` file is uploaded to the landing folder `s3://csv-raw-data-.../raw/`.
- **Preprocessing**: The S3 upload triggers an AWS Lambda function. The function cleans empty rows, drops non-essential data, and saves the cleaned payload to `s3://csv-processed-data-.../processed/`.
- **Trigger Crawler**: The same Lambda function programmatically triggers the AWS Glue Crawler (`ProcessedCSVDataCrawler`).
- **Data Cataloging**: The Glue Crawler runs for 1–2 minutes, automatically discovering the schema and creating or updating the table definition in the AWS Glue Data Catalog.
- **ETL Spark Job**: The user manually triggers the AWS Glue Job (`CSVDataTransformation`). This job reads from the catalog, applies column drops, and formats the final output.
- **Output Cleanup**: The Glue Spark script renames generated partition files into a single `data.csv` with headers and removes empty metadata files in `s3://csv-final-data-.../final_output/`.
- **Visual Analytics**: Amazon QuickSight reads the final dataset via an S3 manifest file.

## 🛠 Prerequisites

Before launching the infrastructure, make sure your development environment has the following installed and configured:

- Terraform `v1.0` or higher
- AWS CLI installed and configured with administrator credentials
- Python `3.x` or higher
- An active AWS account

## ⚠️ Mandatory Pre-Deployment Setup

### Enable Amazon QuickSight (Manual Action Required)

AWS does not support initializing a new Amazon QuickSight subscription through standard infrastructure-as-code providers. You must manually activate QuickSight in your AWS account before deploying this project.

1. Sign in to the AWS Management Console.
2. Search for and navigate to Amazon QuickSight.
3. Complete the onboarding wizard (Standard or Enterprise edition).
4. After activation, run this command to fetch your QuickSight User ARN:

```bash
aws quicksight list-users --aws-account-id <YOUR_AWS_ACCOUNT_ID> --namespace default --region ap-northeast-1
```

Copy the returned ARN string. It should look like:

```text
arn:aws:quicksight:ap-northeast-1:123456789012:user/default/your-username
```

You will need this ARN for your Terraform variables.

## 🚀 Deployment Instructions

### 1. Clone the repository

```bash
git clone https://github.com/<YOUR_USERNAME>/<YOUR_REPO_NAME>.git
cd <YOUR_REPO_NAME>
```

### 2. Configure your variables

Create a file named `terraform.tfvars` in the root directory with:

```hcl
aws_region          = "ap-northeast-1"
quicksight_user_arn = "arn:aws:quicksight:ap-northeast-1:123456789012:user/default/your-username"
```

Replace the placeholder account ID and user details with the actual ARN.

### 3. Initialize and deploy

```bash
terraform init
terraform plan
terraform apply
```

When prompted, type `yes` and press Enter.

## 🔄 Running the Data Pipeline

Once Terraform completes deployment, follow these steps:

1. Upload landing data to the `raw/` prefix of the raw S3 bucket.
2. Wait for preprocessing. S3 will trigger the Lambda function and start the Glue crawler.
3. Open the AWS Glue Console > Crawlers and wait until `ProcessedCSVDataCrawler` reaches `READY`.
4. Trigger the ETL job:

```bash
aws glue start-job-run --job-name CSVDataTransformation --region ap-northeast-1
```

5. Open Amazon QuickSight, go to Datasets, select `ProcessedCSV`, then create an analysis.

## 🧹 Cleanup & Unsubscribing

To avoid ongoing charges, perform these cleanup steps after testing.

### Step 1: Unsubscribe from Amazon QuickSight

Run the following commands in order:

```bash
aws quicksight update-account-settings --aws-account-id <YOUR_AWS_ACCOUNT_ID> --default-namespace default --no-termination-protection-enabled --region ap-northeast-1
aws quicksight delete-account-subscription --aws-account-id <YOUR_AWS_ACCOUNT_ID> --region ap-northeast-1
```

### Step 2: Destroy the remaining infrastructure

```bash
terraform destroy
```

Type `yes` when prompted.

> If Terraform fails to delete an S3 bucket, empty the bucket contents manually in the S3 Console and rerun `terraform destroy`.
