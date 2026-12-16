# Changelog

All notable changes to this module are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the module uses
[Semantic Versioning](https://semver.org/). Releases are tagged `terraform-aws-s3-bucket/vX.Y.Z`.

## [Unreleased]

### Added

- `cloudfront_distribution_arns`: lets CloudFront distributions read the bucket's objects through
  origin access control (OAC). Adds a bucket policy statement for `cloudfront.amazonaws.com` with
  `s3:GetObject`, limited to the given distributions; the bucket stays private. First used by
  [Day 18](../../day-18/).
- Output `bucket_policy`: the bucket policy as JSON.

## [1.1.0] - 2026-12-05

### Added

- `lifecycle_rules`: storage class transitions and expiration for current and noncurrent
  versions, per prefix or for the whole bucket. Validated: unique IDs, known storage classes,
  day values of at least 1.
- Built-in lifecycle rule `abort-incomplete-multipart-uploads` on every bucket (7 days, configurable
  with `abort_incomplete_multipart_upload_days`).
- `access_logging`: server access logging into a target bucket.
- `log_delivery_source_bucket_arns`: lets a bucket receive access logs through a bucket policy for
  `logging.s3.amazonaws.com`, which works with ACLs disabled.
- Outputs `lifecycle_rule_ids` and `access_logging_target`.
- Examples `with-lifecycle`, `encrypted` and `complete`.
- Generated input/output documentation (terraform-docs), TFLint configuration, pre-commit hooks,
  and a CI pipeline that also applies every example against LocalStack.

### Changed

- Every bucket now gets an `aws_s3_bucket_lifecycle_configuration`. **Upgrade note:** S3 has only
  one lifecycle configuration per bucket. If an existing bucket has lifecycle rules managed
  outside this module, the next `apply` replaces them. Move them into `lifecycle_rules` first.

## [1.0.0] - 2026-12-04

### Added

- Initial module: S3 bucket named `<name>-<environment>[-<name_suffix>]` with versioning,
  SSE-S3 or SSE-KMS encryption, all public access blocks, `BucketOwnerEnforced` and an
  HTTPS-only bucket policy.
- Input validation for names, environments and KMS ARNs; `force_destroy` refused for `prod`.
- Mocked `tofu test` suite and the examples `basic` and `multi-environment`.

[Unreleased]: https://github.com/floehden/advent-of-devops/compare/terraform-aws-s3-bucket/v1.1.0...HEAD
[1.1.0]: https://github.com/floehden/advent-of-devops/releases/tag/terraform-aws-s3-bucket/v1.1.0
[1.0.0]: https://github.com/floehden/advent-of-devops/tree/5ff20cd/day-06/terraform-aws-s3-bucket
