# CloudFront can't run on LocalStack's free edition, so this is where the distribution is checked:
# with a mocked AWS provider, against what the configuration asks for. Run: tofu test

mock_provider "aws" {
  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      id          = "E2EXAMPLE"
      arn         = "arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE"
      domain_name = "d111111abcdef8.cloudfront.net"
    }
  }
  mock_resource "aws_cloudfront_origin_access_control" {
    defaults = {
      id = "E3OACEXAMPLE"
    }
  }
  mock_resource "aws_cloudfront_response_headers_policy" {
    defaults = {
      id = "headers-policy-id"
    }
  }
  mock_resource "aws_s3_bucket" {
    defaults = {
      arn                         = "arn:aws:s3:::site-bucket"
      bucket_regional_domain_name = "site-bucket.s3.us-east-1.amazonaws.com"
    }
  }
}

run "cdn" {
  command = apply

  assert {
    condition     = length(aws_cloudfront_distribution.site[0].origin) == 1 && one(aws_cloudfront_distribution.site[0].origin).origin_access_control_id == "E3OACEXAMPLE"
    error_message = "The single origin must use the origin access control."
  }

  assert {
    condition     = one(aws_cloudfront_distribution.site[0].origin).domain_name == "site-bucket.s3.us-east-1.amazonaws.com"
    error_message = "The origin is the bucket's REST endpoint, not a website endpoint."
  }

  assert {
    condition = (
      aws_cloudfront_origin_access_control.site[0].origin_access_control_origin_type == "s3" &&
      aws_cloudfront_origin_access_control.site[0].signing_behavior == "always" &&
      aws_cloudfront_origin_access_control.site[0].signing_protocol == "sigv4"
    )
    error_message = "OAC must sign every request with SigV4."
  }

  assert {
    condition = (
      aws_cloudfront_distribution.site[0].default_cache_behavior[0].viewer_protocol_policy == "redirect-to-https" &&
      aws_cloudfront_distribution.site[0].default_cache_behavior[0].compress &&
      toset(aws_cloudfront_distribution.site[0].default_cache_behavior[0].allowed_methods) == toset(["GET", "HEAD"])
    )
    error_message = "HTTPS only, compressed, read-only methods."
  }

  assert {
    condition = (
      data.aws_cloudfront_cache_policy.optimized[0].name == "Managed-CachingOptimized" &&
      aws_cloudfront_distribution.site[0].default_cache_behavior[0].cache_policy_id == data.aws_cloudfront_cache_policy.optimized[0].id
    )
    error_message = "The managed CachingOptimized policy should be used instead of forwarded_values."
  }

  assert {
    condition     = length(aws_cloudfront_distribution.site[0].default_cache_behavior[0].forwarded_values) == 0
    error_message = "No legacy forwarded_values next to a cache policy."
  }

  assert {
    condition     = aws_cloudfront_distribution.site[0].default_cache_behavior[0].response_headers_policy_id == "headers-policy-id"
    error_message = "Every response should get the security headers."
  }

  assert {
    condition = (
      aws_cloudfront_distribution.site[0].default_root_object == "index.html" &&
      aws_cloudfront_distribution.site[0].http_version == "http2and3" &&
      aws_cloudfront_distribution.site[0].is_ipv6_enabled &&
      aws_cloudfront_distribution.site[0].price_class == "PriceClass_100"
    )
    error_message = "index.html at /, HTTP/2 and 3, IPv6, the cheapest price class."
  }

  # S3 answers 403 for a missing object (no ListBucket): both must become the 404 page, with 404.
  assert {
    condition = (
      length(aws_cloudfront_distribution.site[0].custom_error_response) == 2 &&
      alltrue([for e in aws_cloudfront_distribution.site[0].custom_error_response :
        contains([403, 404], e.error_code) && e.response_code == 404 && e.response_page_path == "/404.html"
      ])
    )
    error_message = "403 and 404 from S3 should both be answered with /404.html and status 404."
  }

  assert {
    condition = (
      aws_cloudfront_response_headers_policy.security[0].security_headers_config[0].strict_transport_security[0].access_control_max_age_sec >= 31536000 &&
      strcontains(aws_cloudfront_response_headers_policy.security[0].security_headers_config[0].content_security_policy[0].content_security_policy, "default-src 'self'") &&
      strcontains(aws_cloudfront_response_headers_policy.security[0].security_headers_config[0].content_security_policy[0].content_security_policy, "frame-ancestors 'none'") &&
      aws_cloudfront_response_headers_policy.security[0].security_headers_config[0].frame_options[0].frame_option == "DENY"
    )
    error_message = "HSTS for a year, a CSP that only allows the site itself, no framing."
  }

  # The bucket policy (from the Day 7 module) lets exactly this distribution read, and nobody else.
  assert {
    condition = [
      for s in jsondecode(module.site_bucket.bucket_policy).Statement : s.Condition.StringEquals["AWS:SourceArn"]
      if s.Sid == "AllowCloudFrontRead"
    ] == [["arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE"]]
    error_message = "The bucket policy should allow reads only for this distribution."
  }

  assert {
    condition     = output.site_url == "https://d111111abcdef8.cloudfront.net/" && output.distribution_id == "E2EXAMPLE"
    error_message = "Outputs for deploy.sh: the distribution id and the HTTPS URL."
  }
}

run "localstack_without_cdn" {
  command = plan

  variables {
    emulator_endpoint = "http://localhost:4566"
    cdn_enabled       = false
  }

  assert {
    condition     = length(aws_cloudfront_distribution.site) == 0 && output.distribution_id == null
    error_message = "Without the CDN there is no distribution and nothing to invalidate."
  }
}

run "rejects_cdn_on_localstack" {
  command = plan

  variables {
    emulator_endpoint = "http://localhost:4566"
  }

  expect_failures = [aws_cloudfront_distribution.site]
}

run "rejects_unknown_price_class" {
  command = plan

  variables {
    price_class = "PriceClass_50"
  }

  expect_failures = [var.price_class]
}
