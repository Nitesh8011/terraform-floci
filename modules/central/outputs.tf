output "vpc_flow_log_name" {
  value = aws_s3_bucket.vpc_flow_logs.id
}


output "vpc_flow_log_arn" {
  value      = aws_s3_bucket.vpc_flow_logs.arn
  depends_on = [aws_s3_bucket_policy.vpc_flow_logs, aws_kms_key_policy.vpc_flow_logs]
}
