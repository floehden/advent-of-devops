# terraform-aws-s3-bucket

A reusable Terraform/OpenTofu module for an S3 bucket with security best practices built in.
Security is **opt-out, not opt-in**: a bucket created with only the two required inputs is
already versioned, encrypted, private and HTTPS-only. Lifecycle rules and access logging are
available when you need them.

## Usage

```hcl
module "app_bucket" {
  source = "git::https://github.com/floehden/advent-of-devops.git//day-07/terraform-aws-s3-bucket?ref=terraform-aws-s3-bucket/v1.1.0"

  name        = "my-app-data"
  environment = "dev" # → bucket "my-app-data-dev"

  tags = {
    Project = "my-project"
  }
}
```

Pin a version with `?ref=<tag>`; see the [CHANGELOG](CHANGELOG.md) for what changed between
versions. The module doesn't configure the AWS provider. Region and credentials come from the
caller.

### Lifecycle rules

```hcl
module "logs" {
  source = "..."

  name        = "my-app-logs"
  environment = "prod"

  lifecycle_rules = [
    {
      id              = "archive"
      prefix          = "app/"
      transitions     = [{ days = 30, storage_class = "STANDARD_IA" }, { days = 90, storage_class = "GLACIER" }]
      expiration_days = 365
    },
    {
      id                                 = "clean-up-old-versions" # no prefix: whole bucket
      noncurrent_version_expiration_days = 30
    },
  ]
}
```

Your rules come in addition to a built-in rule that every bucket gets (see below).

### Access logging

Server access logs go to a second bucket, which can be created with the same module:

```hcl
module "log_bucket" {
  source = "..."

  name                            = "my-app-access-logs"
  environment                     = "prod"
  log_delivery_source_bucket_arns = ["arn:aws:s3:::my-app-data-prod"]
}

module "app_bucket" {
  source = "..."

  name        = "my-app-data"
  environment = "prod"

  access_logging = {
    target_bucket = module.log_bucket.bucket_name
    target_prefix = "s3/my-app-data-prod/"
  }
}
```

`log_delivery_source_bucket_arns` adds a bucket policy statement for the
`logging.s3.amazonaws.com` service principal. The older `log-delivery-write` ACL doesn't work
here because the module disables ACLs (`BucketOwnerEnforced`). Keep the log bucket on SSE-S3:
log delivery doesn't support SSE-KMS target buckets.

## What you get by default

| Resource | Setting | Why |
|---|---|---|
| `aws_s3_bucket` | name `<name>-<environment>[-<name_suffix>]`, tags | consistent naming, every bucket is traceable |
| `aws_s3_bucket_versioning` | `Enabled` | protects against overwrites and deletes |
| `aws_s3_bucket_server_side_encryption_configuration` | SSE-S3 (`AES256`), or SSE-KMS with S3 Bucket Keys if `kms_key_arn` is set | encryption at rest |
| `aws_s3_bucket_public_access_block` | all four blocks `true` | the bucket can never become public |
| `aws_s3_bucket_ownership_controls` | `BucketOwnerEnforced` | ACLs disabled, access only through policies |
| `aws_s3_bucket_policy` | denies every request without HTTPS (`aws:SecureTransport = false`) | encryption in transit |
| `aws_s3_bucket_lifecycle_configuration` | rule `abort-incomplete-multipart-uploads`: aborts unfinished uploads after 7 days, whole bucket | unfinished upload parts are invisible but billed |

Optional: your own lifecycle rules (`lifecycle_rules`), access logging (`access_logging`), and
accepting access logs from other buckets (`log_delivery_source_bucket_arns`).

Tags `Environment` and `ManagedBy = "Terraform"` are always set and can't be overridden by
caller tags. Invalid input fails at `plan` time: unknown environments, invalid names, a full name
longer than 63 characters, `force_destroy` in `prod`, a malformed KMS ARN, duplicate lifecycle
rule IDs, unknown storage classes or day values below 1.

## Examples

| Example | Shows |
|---|---|
| [basic](examples/basic) | one bucket with the defaults |
| [multi-environment](examples/multi-environment) | the same module for `dev`, `staging` and `prod` with `for_each` |
| [with-lifecycle](examples/with-lifecycle) | storage class transitions, expiration, cleanup of old versions |
| [encrypted](examples/encrypted) | SSE-KMS with a customer managed key (rotation on, explicit key policy) |
| [complete](examples/complete) | SSE-KMS, three lifecycle rules and access logging into a second bucket built with the module |

All examples run against real AWS by default, against LocalStack with
`-var-file=localstack.tfvars`, or against Moto with `-var-file=moto.tfvars`.

## Development

```bash
tofu fmt -recursive
tofu test                                  # 24 tests with a mocked AWS provider, no AWS account needed
tflint --init && tflint --recursive --config "$PWD/.tflint.hcl"
trivy config --severity HIGH,CRITICAL --exit-code 1 .
terraform-docs .                           # regenerates the tables below
```

Or everything at once with [pre-commit](https://pre-commit.com/), from the repository root:

```bash
pre-commit install --config day-07/terraform-aws-s3-bucket/.pre-commit-config.yaml
pre-commit run --all-files --config day-07/terraform-aws-s3-bucket/.pre-commit-config.yaml
```

Checkov runs in CI (`checkov -d . --framework terraform`). Three checks are skipped in `main.tf`,
each with its reason next to the code: cross-region replication and event notifications (use-case
decisions, not defaults) and a false positive caused by a dynamic block.

CI runs the same checks plus `apply` and `destroy` of every example against LocalStack.

## Things to know

- **Bucket names are global.** `my-app-data-dev` is probably taken in real AWS. Set `name_suffix`,
  for example to the account ID.
- **Two states can't own the same bucket.** Even in one account, a second configuration creating
  the same name fails with `BucketAlreadyOwnedByYou`.
- **A versioned bucket isn't empty just because it looks empty.** Deleted objects remain as old
  versions and delete markers, and `destroy` fails with `BucketNotEmpty` unless all versions are
  deleted first or `force_destroy` is `true`.
- **A failed `destroy` can leave an unprotected bucket.** Terraform deletes the bucket's
  configuration resources (encryption, public access block, policy, ...) before the bucket itself.
  If deleting the bucket then fails, the bucket and its data remain without those protections until
  the next `apply` or a successful `destroy`.
- **Lifecycle transitions have minimums.** S3 rejects a transition to `STANDARD_IA` or
  `ONEZONE_IA` before day 30, and objects smaller than 128 KB aren't transitioned by default.

<!-- The section below is generated by terraform-docs from the code. Don't edit it by hand. -->
<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.8.0 |
| aws | ~> 6.0 |

## Providers

| Name | Version |
| ---- | ------- |
| aws | ~> 6.0 |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_s3_bucket.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket) | resource |
| [aws_s3_bucket_lifecycle_configuration.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_lifecycle_configuration) | resource |
| [aws_s3_bucket_logging.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_logging) | resource |
| [aws_s3_bucket_ownership_controls.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_ownership_controls) | resource |
| [aws_s3_bucket_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_policy) | resource |
| [aws_s3_bucket_public_access_block.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_public_access_block) | resource |
| [aws_s3_bucket_server_side_encryption_configuration.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_server_side_encryption_configuration) | resource |
| [aws_s3_bucket_versioning.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_versioning) | resource |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| environment | Deployment environment. Becomes part of the bucket name and the Environment tag. | `string` | n/a | yes |
| name | Base name of the bucket. The full name is `<name>-<environment>[-<name_suffix>]`. | `string` | n/a | yes |
| abort\_incomplete\_multipart\_upload\_days | Days after which the built-in lifecycle rule aborts multipart uploads that never finished, for the whole bucket. | `number` | `7` | no |
| access\_logging | Server access logging: write a log of every request to `target_bucket` under `target_prefix`.<br/>The target bucket must be in the same account and region, must not use SSE-KMS, and must<br/>allow log delivery. Create it with this module and `log_delivery_source_bucket_arns`.<br/>Null disables access logging. | <pre>object({<br/>    target_bucket = string<br/>    target_prefix = optional(string, "")<br/>  })</pre> | `null` | no |
| cloudfront\_distribution\_arns | Lets these CloudFront distributions read objects through origin access control (OAC): adds a<br/>bucket policy statement for `cloudfront.amazonaws.com` with `s3:GetObject`, limited to the<br/>given distribution ARNs. The bucket stays private. Without `s3:ListBucket`, S3 answers 403 for<br/>a missing object, so the distribution should map 403 to its error page. | `list(string)` | `[]` | no |
| force\_destroy | Allow `destroy` to delete the bucket even if it still contains objects and versions. Not allowed in prod. | `bool` | `false` | no |
| kms\_key\_arn | ARN of a KMS key for SSE-KMS encryption. If null, objects are encrypted with S3-managed keys (SSE-S3, AES256). | `string` | `null` | no |
| lifecycle\_rules | Lifecycle rules: move objects to cheaper storage classes and expire them.<br/>Each rule applies to objects under `prefix` ("" = the whole bucket). Days are counted from<br/>object creation (current versions) or from becoming noncurrent (noncurrent versions).<br/>These rules come in addition to the built-in rule that aborts incomplete multipart uploads. | <pre>list(object({<br/>    id                                 = string<br/>    enabled                            = optional(bool, true)<br/>    prefix                             = optional(string, "")<br/>    transitions                        = optional(list(object({ days = number, storage_class = string })), [])<br/>    expiration_days                    = optional(number)<br/>    noncurrent_version_transitions     = optional(list(object({ days = number, storage_class = string })), [])<br/>    noncurrent_version_expiration_days = optional(number)<br/>  }))</pre> | `[]` | no |
| log\_delivery\_source\_bucket\_arns | Turns this bucket into a target for server access logs: ARNs of the buckets whose logs may be<br/>delivered here. Adds a bucket policy statement for the `logging.s3.amazonaws.com` service<br/>principal; ACLs stay disabled. | `list(string)` | `[]` | no |
| name\_suffix | Optional suffix to make the globally unique bucket name unique, e.g. the AWS account ID. | `string` | `""` | no |
| tags | Additional tags. Environment and ManagedBy are always set by the module and can't be overridden. | `map(string)` | `{}` | no |
| versioning\_enabled | Keep previous versions of every object. Turning it off after it was on suspends versioning. | `bool` | `true` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| access\_logging\_target | Bucket and prefix that receive this bucket's access logs, or null if access logging is off. |
| bucket\_arn | ARN of the bucket, for IAM policies. |
| bucket\_name | Name of the bucket. |
| bucket\_policy | The bucket policy as JSON, e.g. to check in a consumer's tests which principals may read. |
| bucket\_region | AWS region the bucket was created in. |
| bucket\_regional\_domain\_name | Regional domain name of the bucket, e.g. for a CloudFront origin. |
| encryption\_algorithm | Server-side encryption in use: AES256 (SSE-S3) or aws:kms (SSE-KMS). |
| lifecycle\_rule\_ids | IDs of the lifecycle rules on the bucket, starting with the built-in abort-incomplete-multipart-uploads rule. |
| tags | All tags on the bucket, including the ones the module sets. |
<!-- END_TF_DOCS -->
