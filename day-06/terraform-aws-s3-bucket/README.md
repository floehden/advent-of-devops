# terraform-aws-s3-bucket

A small, reusable Terraform/OpenTofu module for an S3 bucket with security best practices built
in. Security is **opt-out, not opt-in**: a bucket created with only the two required inputs is
already versioned, encrypted, private and HTTPS-only.

## Usage

```hcl
module "app_bucket" {
  source = "path/to/terraform-aws-s3-bucket"

  name        = "my-app-data"
  environment = "dev"          # → bucket "my-app-data-dev"

  tags = {
    Project = "my-project"
  }
}
```

The module doesn't configure the AWS provider. Region and credentials come from the caller.

## What you get by default

| Resource | Setting | Why |
|---|---|---|
| `aws_s3_bucket` | name `<name>-<environment>[-<name_suffix>]`, tags | consistent naming, every bucket is traceable |
| `aws_s3_bucket_versioning` | `Enabled` | protects against overwrites and deletes |
| `aws_s3_bucket_server_side_encryption_configuration` | SSE-S3 (`AES256`), or SSE-KMS with S3 Bucket Keys if `kms_key_arn` is set | encryption at rest |
| `aws_s3_bucket_public_access_block` | all four blocks `true` | the bucket can never become public |
| `aws_s3_bucket_ownership_controls` | `BucketOwnerEnforced` | ACLs disabled, access only through policies |
| `aws_s3_bucket_policy` | denies every request without HTTPS (`aws:SecureTransport = false`) | encryption in transit |

Tags `Environment` and `ManagedBy = "Terraform"` are always set and can't be overridden by
caller tags.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| `name` | `string` | **required** | Base name. Lowercase letters, digits and hyphens, at least 3 characters, no dots, no reserved prefixes (`xn--`, `sthree-`) |
| `environment` | `string` | **required** | `dev`, `staging` or `prod` |
| `name_suffix` | `string` | `""` | Appended to the name to make it globally unique, e.g. the AWS account ID |
| `tags` | `map(string)` | `{}` | Additional tags |
| `versioning_enabled` | `bool` | `true` | `false` suspends versioning |
| `kms_key_arn` | `string` | `null` | KMS key for SSE-KMS. `null` means SSE-S3 |
| `force_destroy` | `bool` | `false` | Let `destroy` delete a bucket that still has objects. **Refused for `prod`** |

Invalid input fails at `plan` time: unknown environments, invalid names, a full name longer than
63 characters, `force_destroy` in `prod`, or a malformed KMS ARN.

## Outputs

| Name | Description |
|---|---|
| `bucket_name` | Name of the bucket |
| `bucket_arn` | ARN of the bucket, for IAM policies |
| `bucket_regional_domain_name` | Regional domain name, e.g. for a CloudFront origin |
| `bucket_region` | Region the bucket was created in |
| `encryption_algorithm` | `AES256` or `aws:kms` |
| `tags` | All tags on the bucket |

## Examples

| Example | Shows |
|---|---|
| [examples/basic](examples/basic) | one bucket with the defaults |
| [examples/multi-environment](examples/multi-environment) | the same module for `dev`, `staging` and `prod` with `for_each` |

Both examples run against real AWS by default, against LocalStack with
`-var-file=localstack.tfvars`, or against Moto with `-var-file=moto.tfvars`. With Moto, expect a
tag change on the first `plan` after `apply`, and the HTTPS-only policy blocks all requests (both
are Moto limitations, not module bugs).

## Testing

```bash
tofu test                 # 14 tests with a mocked AWS provider, no AWS account needed
trivy config .            # security scan
```

The tests check the secure defaults, the HTTPS-only policy, tag merging, KMS encryption, the name
suffix, and that invalid input is rejected.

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
- **No access logging yet.** Trivy reports `S3 Bucket Logging` (low severity). Logging needs a
  separate target bucket and is a candidate for the next iteration.
