output "vpc_flow_log_name" {
  value = aws_s3_bucket.vpc_flow_logs.id
}


output "vpc_flow_log_arn" {
  value = aws_s3_bucket.vpc_flow_logs.arn
}
