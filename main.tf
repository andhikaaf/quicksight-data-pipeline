terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# ==========================================
# 1. STORAGE LAYER (S3)
# ==========================================
resource "aws_s3_bucket" "raw" {
  bucket        = "csv-raw-data-${var.unique_suffix}"
  force_destroy = true
}

resource "aws_s3_bucket" "processed" {
  bucket        = "csv-processed-data-${var.unique_suffix}"
  force_destroy = true
}

resource "aws_s3_bucket" "final" {
  bucket        = "csv-final-data-${var.unique_suffix}"
  force_destroy = true
}

resource "aws_s3_object" "raw_folder" {
  bucket = aws_s3_bucket.raw.id
  key    = "raw/"
}

# ==========================================
# 2. IAM SECURITY ROLES
# ==========================================
resource "aws_iam_role" "lambda_role" {
  name = "Lambda-S3-Glue-Role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "lambda_s3_full" {
  role       = aws_iam_role.lambda_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonS3FullAccess"
}

resource "aws_iam_role_policy_attachment" "lambda_basic_execution" {
  role       = aws_iam_role.lambda_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role" "glue_role" {
  name = "Glue-Service-Role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "glue.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "glue_s3_full" {
  role       = aws_iam_role.glue_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonS3FullAccess"
}

resource "aws_iam_role_policy_attachment" "glue_service_role" {
  role       = aws_iam_role.glue_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSGlueServiceRole"
}

resource "aws_iam_role_policy_attachment" "lambda_glue_access" {
  role       = aws_iam_role.lambda_role.name
  policy_arn = "arn:aws:iam::aws:policy/AWSGlueConsoleFullAccess"
}

# ==========================================
# 3. COMPUTE LAYER (LAMBDA PREPROCESSOR)
# ==========================================
resource "aws_cloudwatch_log_group" "lambda_logs" {
  name              = "/aws/lambda/CSVPreprocessorFunction"
  retention_in_days = 7
}

data "archive_file" "lambda_zip" {
  type        = "zip"
  source_file = "${path.module}/src/lambda/lambda_function.py"
  output_path = "${path.module}/lambda_function.zip"
}

resource "aws_lambda_function" "csv_preprocessor" {
  filename         = data.archive_file.lambda_zip.output_path
  function_name    = "CSVPreprocessorFunction"
  role             = aws_iam_role.lambda_role.arn
  handler          = "lambda_function.lambda_handler"
  source_code_hash = data.archive_file.lambda_zip.output_base64sha256
  runtime          = "python3.14"

  environment {
    variables = {
      PROCESSED_BUCKET = aws_s3_bucket.processed.id
    }
  }

  depends_on = [aws_cloudwatch_log_group.lambda_logs]
}

resource "aws_lambda_permission" "allow_s3_trigger" {
  statement_id  = "AllowExecutionFromS3"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.csv_preprocessor.function_name
  principal     = "s3.amazonaws.com"
  source_arn    = aws_s3_bucket.raw.arn
}

resource "aws_s3_bucket_notification" "raw_upload_trigger" {
  bucket = aws_s3_bucket.raw.id

  lambda_function {
    lambda_function_arn = aws_lambda_function.csv_preprocessor.arn
    events              = ["s3:ObjectCreated:Put"]
    filter_prefix       = "raw/"
  }

  depends_on = [aws_lambda_permission.allow_s3_trigger]
}

# ==========================================
# 4. ETL LAYER (AWS GLUE)
# ==========================================
resource "aws_glue_catalog_database" "pipeline_db" {
  name = "csv_data_pipeline_catalog"
}

resource "aws_glue_crawler" "processed_crawler" {
  database_name = aws_glue_catalog_database.pipeline_db.name
  name          = "ProcessedCSVDataCrawler"
  role          = aws_iam_role.glue_role.arn

  s3_target {
    path = "s3://${aws_s3_bucket.processed.id}/processed/"
  }
}

# Upload Glue Python script to S3
resource "aws_s3_object" "glue_script" {
  bucket = aws_s3_bucket.processed.id
  key    = "scripts/transform.py"
  source = "${path.module}/src/glue/transform.py"
  etag   = filemd5("${path.module}/src/glue/transform.py")
}

resource "aws_glue_job" "transformer" {
  name         = "CSVDataTransformation"
  role_arn     = aws_iam_role.glue_role.arn
  glue_version = "4.0"

  command {
    script_location = "s3://${aws_s3_bucket.processed.id}/${aws_s3_object.glue_script.key}"
    python_version  = "3"
  }

  default_arguments = {
    "--DATABASE_NAME" = aws_glue_catalog_database.pipeline_db.name
    "--OUTPUT_PATH"   = "s3://${aws_s3_bucket.final.id}/final_output/"
  }
}

# ==========================================
# 5. ANALYTICS LAYER (AMAZON QUICKSIGHT)
# ==========================================
resource "aws_s3_object" "quicksight_manifest" {
  bucket = aws_s3_bucket.final.id
  key    = "manifest.json"
  content = jsonencode({
    fileLocations = [
      {
        URIs = [
          "s3://${aws_s3_bucket.final.bucket}/final_output/data.csv"
        ]
      }
    ]
    globalUploadSettings = {
      format        = "CSV"
      delimiter     = ","
      textqualifier = "\""
      containsHeader = "true"
    }
  })
}

resource "aws_quicksight_data_source" "s3_source" {
  data_source_id = "ProcessedCSV"
  name           = "ProcessedCSV"
  type           = "S3"

  parameters {
    s3 {
      manifest_file_location {
        bucket = aws_s3_bucket.final.id
        key    = aws_s3_object.quicksight_manifest.key
      }
      role_arn = aws_iam_role.quicksight_s3_role.arn
    }
  }

  permission {
    actions = [
      "quicksight:DescribeDataSource",
      "quicksight:DescribeDataSourcePermissions",
      "quicksight:PassDataSource",             
      "quicksight:UpdateDataSource",
      "quicksight:DeleteDataSource",
      "quicksight:UpdateDataSourcePermissions"
    ]
    principal = var.quicksight_user_arn
  }

  depends_on = [aws_iam_role_policy.quicksight_s3_policy]
}
# IAM Role allowing QuickSight to read from S3
resource "aws_iam_role" "quicksight_s3_role" {
  name = "QuickSight-S3-Read-Role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "quicksight.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "quicksight_s3_policy" {
  name = "QuickSightS3ReadPolicy"
  role = aws_iam_role.quicksight_s3_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "s3:GetObject",
        "s3:GetObjectVersion",
        "s3:ListBucket"
      ]
      Resource = [
        aws_s3_bucket.final.arn,
        "${aws_s3_bucket.final.arn}/*"
      ]
    }]
  })
}