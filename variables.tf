variable "aws_region" {
  type    = string
  default = "ap-northeast-1"
}

variable "unique_suffix" {
  type        = string
  description = "A unique string to prevent S3 bucket naming collisions across AWS"
  default     = "my-data-pipeline-2026"
}

variable "quicksight_user_arn" {
  type        = string
  description = "Your QuickSight user ARN in ap-northeast-1"
}