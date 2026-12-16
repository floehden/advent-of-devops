# CloudFront in front of the private bucket. Not deployable on LocalStack (its free edition has no
# CloudFront); checked by tofu test with a mocked provider.

locals {
  cdn       = var.cdn_enabled ? 1 : 0
  origin_id = "site-bucket"
}

# AWS-managed: honours the Cache-Control headers deploy.sh sets (no-cache for HTML, a year for
# fingerprinted assets), caches without cookies or query strings, gzip and Brotli.
data "aws_cloudfront_cache_policy" "optimized" {
  count = local.cdn
  name  = "Managed-CachingOptimized"
}

# CloudFront signs every request to S3 (SigV4); the bucket policy only lets this distribution read.
resource "aws_cloudfront_origin_access_control" "site" {
  count = local.cdn

  name                              = module.site_bucket.bucket_name
  description                       = "Day 18 static site"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# Security headers on every response, including error pages. The site has no inline scripts or
# styles and loads nothing from other origins, so the CSP can be strict.
resource "aws_cloudfront_response_headers_policy" "security" {
  count = local.cdn

  name    = "${module.site_bucket.bucket_name}-security"
  comment = "HSTS, CSP, no framing, no MIME sniffing"

  security_headers_config {
    strict_transport_security {
      access_control_max_age_sec = 31536000
      include_subdomains         = true
      override                   = true
    }
    content_security_policy {
      content_security_policy = "default-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; object-src 'none'"
      override                = true
    }
    content_type_options {
      override = true
    }
    frame_options {
      frame_option = "DENY"
      override     = true
    }
    referrer_policy {
      referrer_policy = "strict-origin-when-cross-origin"
      override        = true
    }
  }
}

# Accepted Trivy findings:
# - AWS-0010 access logs: a logging bucket per site is out of scope here; CloudFront's standard
#   metrics are on.
# - AWS-0011 WAF: billed per web ACL and rule; a static site without forms or logins gets
#   Shield Standard for free.
# - AWS-0013 TLS: with the default *.cloudfront.net certificate CloudFront always allows TLSv1.
#   A minimum of TLSv1.2 needs a custom domain with an ACM certificate.
#trivy:ignore:AVD-AWS-0010
#trivy:ignore:AVD-AWS-0011
#trivy:ignore:AVD-AWS-0013
resource "aws_cloudfront_distribution" "site" {
  count = local.cdn

  enabled             = true
  comment             = "Day 18 static site (${var.environment})"
  default_root_object = "index.html"
  is_ipv6_enabled     = true
  http_version        = "http2and3"
  price_class         = var.price_class

  origin {
    origin_id                = local.origin_id
    domain_name              = module.site_bucket.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.site[0].id
  }

  default_cache_behavior {
    target_origin_id           = local.origin_id
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD"] # a static site takes no writes or preflights
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = data.aws_cloudfront_cache_policy.optimized[0].id
    response_headers_policy_id = aws_cloudfront_response_headers_policy.security[0].id
  }

  # Without s3:ListBucket, S3 answers 403 for a missing object. Both become the site's 404 page
  # with status 404; error responses are cached for a minute only.
  dynamic "custom_error_response" {
    for_each = [403, 404]
    content {
      error_code            = custom_error_response.value
      response_code         = 404
      response_page_path    = "/404.html"
      error_caching_min_ttl = 60
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }

  lifecycle {
    precondition {
      condition     = !local.use_emulator
      error_message = "LocalStack's free edition has no CloudFront: set cdn_enabled = false with emulator_endpoint."
    }
  }
}
