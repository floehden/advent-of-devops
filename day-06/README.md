# Day 06 – Write a Small Terraform Module

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-6>
> **Difficulty:** Intermediate · **Topic:** Infrastructure as Code (Terraform)

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Days 1–5 were about containers and CI. Day 6 moves to **Infrastructure as Code (IaC)**:
describing cloud resources in code instead of clicking them together in a web console. The code
can be reviewed, versioned, tested and reused, just like application code.

Today's focus is **reuse**. A Terraform **module** packages a set of resources with good defaults
behind a small interface of inputs and outputs. Instead of copying 50 lines for every S3 bucket,
each project writes 5 lines and gets versioning, encryption and the right tags for free.

Day 7 ("Improve the Terraform Module") builds directly on today's module, so a clean structure
pays off tomorrow.

## Today's Challenge

### Scenario

Your team keeps copying and pasting Terraform code for creating S3 buckets. Each bucket needs
versioning, encryption, and proper tagging, but the code is duplicated across multiple projects.
It's time to create a reusable module.

### Task

Create a Terraform module for provisioning S3 buckets with best practices built in.

### Requirements

- [ ] Module accepts customizable inputs
- [ ] Enforces security best practices
- [ ] Provides useful outputs
- [ ] Includes documentation
- [ ] Works across multiple environments

### Targets

- Reusable module structure
- Variables for customization
- Security features enabled by default
- Clear outputs
- Successfully provisions a bucket

### Expected structure

```
terraform-aws-s3-bucket/
├── main.tf           # Main resource definitions
├── variables.tf      # Input variables
├── outputs.tf        # Output values
├── versions.tf       # Provider requirements
├── README.md         # Documentation
└── examples/
    └── basic/
        ├── main.tf
        └── variables.tf
```

The challenge expects `terraform plan` on the example to show **5 resources to add**, and outputs
like `bucket_arn = "arn:aws:s3:::my-app-data-dev"` and `bucket_name = "my-app-data-dev"`.

---

## Key concepts

### 1. Modules: root and child

Every folder of `.tf` files is a module. The one you run `terraform` commands in is the **root
module**. A **child module** is called from it:

```hcl
# examples/basic/main.tf (root module)
module "app_bucket" {
  source      = "../.."          # path to the child module (or a registry/Git address)
  bucket_name = "my-app-data"
  environment = "dev"
}

output "bucket_arn" {
  value = module.app_bucket.bucket_arn   # child module outputs are read like this
}
```

| File | Purpose |
|---|---|
| `variables.tf` | the module's **inputs**: `type`, `description`, `default`, `validation` |
| `main.tf` | the resources, plus `locals` for computed values (names, merged tags) |
| `outputs.tf` | the module's **outputs**: what callers can use (name, ARN, ...) |
| `versions.tf` | `required_version` for Terraform and `required_providers` with version constraints |

A module should declare **which** providers it needs, but **not configure** them (no
`provider "aws" { region = ... }` inside the module). The caller decides region and credentials.

### 2. An S3 bucket is several resources

Since version 4 of the AWS provider, a bucket's settings are separate resources, each pointing at
the bucket. That's where the challenge's "5 to add" comes from:

| Resource | What it does |
|---|---|
| `aws_s3_bucket` | the bucket itself, with name and tags |
| `aws_s3_bucket_versioning` | keeps old versions of every object (protection against overwrites and deletes) |
| `aws_s3_bucket_server_side_encryption_configuration` | encryption at rest: `AES256` (SSE-S3) or `aws:kms` with a KMS key |
| `aws_s3_bucket_public_access_block` | the four "block public access" switches |
| `aws_s3_bucket_ownership_controls` | `BucketOwnerEnforced`: disables ACLs, the bucket owner owns all objects |

Optional extras: a bucket policy that denies non-HTTPS requests (`aws:SecureTransport`),
lifecycle rules (e.g. delete old versions after 90 days), access logging.

### 3. Secure by default, even where AWS already is

Since 2023, AWS itself encrypts new buckets with SSE-S3, blocks public access and disables ACLs
by default. So why set them in the module?

- **Explicit beats implicit:** the code documents the intended state, and reviewers can see it.
- **Drift detection:** if someone turns on public access in the console, the next
  `terraform plan` shows it and can revert it.
- **Options:** KMS encryption, stricter policies or lifecycle rules aren't AWS defaults.

The challenge's best practice: **security should be opt-out, not opt-in.** A caller should have to
write something explicit to make a bucket *less* secure.

### 4. Good inputs: types, defaults and validation

```hcl
variable "environment" {
  description = "Deployment environment, used in the bucket name and tags."
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be one of: dev, staging, prod."
  }
}
```

- **Required vs optional:** no `default` means the caller must set it.
- **`validation` blocks** catch mistakes at `plan` time instead of halfway through an `apply`.
- **Specific types:** `map(string)` for tags, `bool` for switches, `object({...})` for groups of
  settings.

### 5. Bucket names are global

S3 bucket names are unique **across all AWS accounts worldwide**: 3–63 characters, lowercase
letters, numbers, dots and hyphens. A name like `my-app-data-dev` is very likely already taken by
someone else, and `apply` fails with `BucketAlreadyExists`. Common fixes: include the account ID
or a random suffix in the name, or use `bucket_prefix` and let AWS add a unique suffix. A
`validation` block can enforce the naming rules before AWS rejects them.

### 6. Multiple environments

"Works across multiple environments" usually means the **same module** is called with different
inputs, not that there are copies of it:

- an `environment` input that goes into the name (`my-app-data-dev`, `my-app-data-prod`) and tags,
- environment-specific values in separate `.tfvars` files (`dev.tfvars`, `prod.tfvars`) or
  separate root folders,
- safer defaults for production, e.g. never `force_destroy` in `prod`.

### 7. State

Terraform remembers what it created in a **state file** (`terraform.tfstate`). It maps your code
to real resources and can contain sensitive values, so it **never goes into Git**. For a team,
state belongs in a remote backend, typically an S3 bucket. Since Terraform 1.10 the S3 backend can
lock the state with a lock file (`use_lockfile = true`), so a separate DynamoDB table for locking
isn't needed anymore.

### 8. Cleaning up a versioned bucket

`terraform destroy` fails on a bucket that still contains objects, and with versioning, deleted
objects still exist as old versions. Options: delete all versions first, or set
`force_destroy = true` for test buckets only (and keep it `false` by default).

### 9. Testing a module

| Check | Command | Needs AWS? |
|---|---|---|
| Formatting | `terraform fmt -check -recursive` | no |
| Syntax and references | `terraform init -backend=false && terraform validate` | no |
| Security misconfigurations | `trivy config .` (installed here) | no |
| Logic: names, tags, defaults, validations | `terraform test` with `mock_provider` (Terraform ≥ 1.7, OpenTofu ≥ 1.8) | **no** |
| What would be created | `terraform plan` | yes (or LocalStack) |
| It really works | `terraform apply`, check with the AWS CLI, `terraform destroy` | yes (or LocalStack) |
| Automated end-to-end | Terratest (Go): apply, assert, destroy | yes |

---

## Where to run it

The challenge applies the module to a real AWS account. There are three options:

| Option | What you get | Cost and risk |
|---|---|---|
| **Real AWS account** (a personal or sandbox account) | the real thing: `plan`, `apply`, AWS CLI checks, `destroy` | S3 costs fractions of a cent for an empty test bucket. Don't use a company account without permission |
| **[LocalStack](https://www.localstack.cloud/)** in Docker | a local AWS emulation: `apply` and AWS CLI checks against `localhost` | free, no AWS account. Check whether the current image needs a (free) LocalStack account token |
| **Tests with a mocked provider** | `terraform test` checks names, tags, defaults and validations without any cloud | free, offline. Proves the module's logic, not that AWS accepts it |

### My setup: OpenTofu + mocked tests + LocalStack (+ Moto)

I use **OpenTofu** with two kinds of tests: mocked tests for the module's logic, and LocalStack
for a real `apply` without an AWS account. **Moto**, a second AWS emulator, serves as a
cross-check (see [Cross-check with Moto](#cross-check-with-moto)).

| Tool | Version | Notes |
|---|---|---|
| OpenTofu | 1.13.11 | upgraded from 1.10.6 with `brew upgrade opentofu` |
| Terraform | 1.17.3 | upgraded from 1.5.7, installed but not used here (see below) |
| AWS provider | 6.75.0 | |
| LocalStack | **4.14.0**, pinned | see below why not `latest` |
| Moto | 5.2.6 | open-source AWS emulator, as a cross-check |
| AWS CLI | 2.11.24 (x86 build, runs through Rosetta) | |
| Trivy | 0.67.2 | for `trivy config` security scans |

**Terraform vs. OpenTofu:** Terraform 1.5.7 was the last release under the open-source MPL
license. HashiCorp moved later versions to the Business Source License, and **OpenTofu** is the
open-source fork that continued from there (Linux Foundation). Both read the same `.tf` files.
Homebrew's main repository froze Terraform at 1.5.7 for the same license reason. Current versions
come from HashiCorp's own tap: `brew install hashicorp/tap/terraform`.

**Why LocalStack 4.14.0:** since 2026, the current LocalStack image requires an account and
exits without a `LOCALSTACK_AUTH_TOKEN` ("License activation failed!"). 4.14.0 (February 2026) is
the last release that runs without one. It doesn't get updates anymore, but its S3 emulation
covers everything this module needs.

#### Start the emulators

[docker-compose.yml](docker-compose.yml) runs LocalStack on `127.0.0.1:4566`, and Moto on
`127.0.0.1:5050` when asked for with a profile:

```bash
cd day-06
docker compose up -d                  # LocalStack only, healthy after a few seconds
docker compose --profile moto up -d   # LocalStack and Moto
docker compose --profile moto down    # stop everything and throw away all emulated resources
```

Moto uses host port 5050, because macOS often uses 5000 for the AirPlay Receiver.

Each example has a `localstack.tfvars` and a `moto.tfvars`. Both only set `emulator_endpoint`,
which switches the provider to that emulator with dummy credentials:

```bash
tofu apply -var-file=localstack.tfvars   # or -var-file=moto.tfvars
```

#### Point the AWS provider at LocalStack

The provider configuration belongs in the **root module** (the example), never in the module
itself:

```hcl
provider "aws" {
  region                      = "eu-central-1"
  access_key                  = "test"     # LocalStack accepts any credentials
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  s3_use_path_style           = true       # http://localhost:4566/<bucket> instead of <bucket>.localhost

  endpoints {
    s3  = "http://localhost:4566"
    sts = "http://localhost:4566"
    iam = "http://localhost:4566"
  }
}
```

#### Use the AWS CLI against LocalStack

```bash
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=eu-central-1
aws --endpoint-url http://localhost:4566 s3api get-bucket-versioning --bucket <name>
```

The dummy credentials in environment variables take precedence over `~/.aws`, so a real AWS
account is never touched. Newer AWS CLI versions (2.13+) also read the endpoint from
`AWS_ENDPOINT_URL`, but the installed 2.11 needs `--endpoint-url` on every call.

#### Mocked tests

Test files go in `tests/*.tftest.hcl` in the module and run with `tofu test`. A
`mock_provider "aws" {}` block replaces the real provider with fake responses, so no AWS and no
LocalStack are needed:

```hcl
mock_provider "aws" {}

variables {
  bucket_name = "my-app-data"
  environment = "dev"
}

run "<what this test checks>" {
  command = plan        # or apply: with a mock provider, apply is just as safe

  assert {
    condition     = <an expression about the module's resources or outputs>
    error_message = "<what went wrong>"
  }
}
```

`expect_failures = [var.environment]` in a `run` block checks that a `validation` rejects bad
input.

#### Toolchain check

Before writing the module, I checked the toolchain with a throwaway configuration:

| Check | Result |
|---|---|
| `tofu test` with `mock_provider "aws"` | ✅ passes, no AWS needed |
| `tofu apply` of the five S3 resources against LocalStack | ✅ `Apply complete! Resources: 5 added` |
| AWS CLI reads back the settings | ✅ versioning `Enabled`, `AES256`, public access blocks `True True True True`, `BucketOwnerEnforced` |
| `tofu plan` right after the apply | ✅ no changes |
| `tofu destroy` | ✅ `5 destroyed`, no buckets left |

---

## How to verify

```bash
cd day-06/terraform-aws-s3-bucket

# Static checks (no AWS needed)
tofu fmt -check -recursive
tofu init -backend=false && tofu validate
trivy config .

# Mocked tests (no AWS needed)
tofu test

# Plan and apply the example against LocalStack
cd ..; docker compose up -d; cd terraform-aws-s3-bucket/examples/basic
tofu init
tofu plan                            # expect 5 to add
tofu apply
tofu output                          # bucket_name, bucket_arn

# Check the bucket really is configured
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=eu-central-1
aws --endpoint-url http://localhost:4566 s3api get-bucket-versioning   --bucket <name>   # "Status": "Enabled"
aws --endpoint-url http://localhost:4566 s3api get-bucket-encryption   --bucket <name>
aws --endpoint-url http://localhost:4566 s3api get-public-access-block --bucket <name>   # all four true
aws --endpoint-url http://localhost:4566 s3api get-bucket-ownership-controls --bucket <name>

# Clean up
tofu destroy
cd ../../..; docker compose down
```

---

## My solution

The module is in [terraform-aws-s3-bucket/](terraform-aws-s3-bucket/), with its own
[README](terraform-aws-s3-bucket/README.md) covering usage, inputs and outputs.

```
terraform-aws-s3-bucket/
├── versions.tf                 # OpenTofu/Terraform >= 1.8, AWS provider ~> 6.0
├── variables.tf                # 7 inputs, 5 of them with validation
├── main.tf                     # 6 resources, 2 preconditions
├── outputs.tf                  # 6 outputs
├── README.md                   # module documentation
├── tests/
│   └── s3_bucket.tftest.hcl    # 14 tests with a mocked AWS provider
└── examples/
    ├── basic/                  # one bucket, like the challenge
    └── multi-environment/      # dev, staging and prod from one module call with for_each
```

### Design decisions

| Decision | Why |
|---|---|
| **Two required inputs only:** `name` and `environment` | the secure configuration is the default. Everything else is optional |
| **6 resources instead of the challenge's 5:** an extra bucket policy that denies non-HTTPS requests | encryption in transit, a standard AWS security recommendation |
| **SSE-S3 by default, SSE-KMS when `kms_key_arn` is set**, with S3 Bucket Keys | KMS is a real choice with costs, so it's opt-in. Bucket Keys cut the KMS request costs |
| **`validation` on inputs, `precondition` for rules spanning several values** | a name's format is a property of one input. "Full name ≤ 63 characters" and "no `force_destroy` in prod" need several inputs |
| **No dots in names** | S3 allows them, but they break HTTPS with virtual-hosted URLs |
| **`name_suffix` input** | bucket names are global, the example's name is probably taken in real AWS |
| **Module tags override caller tags** for `Environment` and `ManagedBy` | a caller can't mislabel a prod bucket as dev |
| **Policy built with `jsonencode`**, not the `aws_iam_policy_document` data source | the mocked tests can inspect it. A mocked data source returns a random string |
| **No `provider` block in the module** | the caller decides region and credentials. The examples switch between real AWS, LocalStack (`-var-file=localstack.tfvars`) and Moto (`-var-file=moto.tfvars`) |
| **Multiple environments with `for_each`** over one module call | no copied code, only different inputs |

### Results

| Check | Result |
|---|---|
| `tofu fmt -check` / `tofu validate` | ✅ module and both examples |
| `tofu test` (mocked provider) | ✅ **14 passed**, 8.6 s, offline |
| `trivy config .` | ✅ no medium, high or critical findings. 4 × low: "S3 Bucket Logging", once per module instance |
| `plan` on `examples/basic` (LocalStack) | ✅ `6 to add` |
| `apply` | ✅ `6 added`, outputs `bucket_name = "my-app-data-dev"`, `bucket_arn = "arn:aws:s3:::my-app-data-dev"` |
| AWS CLI checks | ✅ versioning `Enabled`, `AES256`, public access blocks `True True True True`, `BucketOwnerEnforced`, policy `DenyInsecureTransport`, tags `Day`, `Environment`, `ManagedBy`, `Project` |
| `plan` right after `apply` | ✅ no changes |
| **Drift test:** a public access block turned off with the AWS CLI | ✅ the next `plan` shows `block_public_acls = false -> true`, `apply` restores it |
| `examples/multi-environment` | ✅ `18 added` (3 × 6), each bucket with its own `Environment` tag |
| `destroy` of a versioned bucket with objects, `force_destroy = false` | ✅ refused: `BucketNotEmpty` |
| `destroy` with `force_destroy = true` (staging) | ✅ `18 destroyed`, including the bucket with objects |

LocalStack stores the bucket policy, but its free version doesn't enforce policies. Moto does
enforce it, but wrongly (see below). Whether only HTTPS requests are allowed can only be tested in
real AWS.

### What the tests found

- **A difference between mock and reality.** The first version's `bucket_name` output used
  `aws_s3_bucket.this.id`. In AWS, a bucket's `id` is its name, but the mocked provider fills
  computed attributes like `id` with random strings, and the test failed. The output now uses
  `aws_s3_bucket.this.bucket`: the same value in AWS, and taken from our input, so it's also right in
  the mock.
- **A bucket can look empty without being empty.** After uploading an object twice and deleting it,
  `aws s3 ls` showed nothing, but versioning kept 2 versions and 1 delete marker. `destroy` failed
  until all of them were deleted.
- **A failed `destroy` removes the protections first.** Terraform deleted the bucket's five
  configuration resources (encryption, public access block, policy, ...) and *then* failed on the
  bucket. For a while, a bucket with data existed **without any of its protections**.
- **Two states can't own one bucket.** Running the basic and the multi-environment example at the
  same time failed with `BucketAlreadyOwnedByYou` for `my-app-data-dev`: global names matter even
  inside one account.

### Cross-check with Moto

LocalStack 4.14.0 will never get updates, so I ran the same tests against
[Moto](https://github.com/getmoto/moto) 5.2.6, an open-source, actively maintained AWS emulator:

| | LocalStack 4.14.0 | Moto 5.2.6 |
|---|---|---|
| License / account | free, but frozen (newer versions need an account) | open source, maintained (release Nov 2026) |
| Image size / startup | 1.2 GB / ~6–10 s | 410 MB / ~1–2 s |
| `plan` + `apply`, 6 resources | ✅ | ✅ |
| Settings read back with the AWS CLI | ✅ | ✅ |
| Drift detection | ✅ | ✅ |
| Versioning, `BucketNotEmpty`, `force_destroy` | ✅ | ✅ |
| **Tags set when creating a bucket** | ✅ | ❌ ignored: the second `plan` after `apply` shows a tag change, the next `apply` adds them |
| **Tags after deleting a bucket** | ✅ removed | ❌ kept: a new bucket with the same name inherits the old bucket's tags |
| **Deleting all versions with `delete-objects`** | ✅ | ❌ `500 Internal Server Error` |
| **HTTPS-only bucket policy** | stored, **not enforced** | enforced, but **denies HTTPS too** |

Details:

- **Tags travel inside `CreateBucket`.** The provider's debug log shows the request body:
  `<CreateBucketConfiguration>…<LocationConstraint>eu-central-1</LocationConstraint><Tags><Tag>…`.
  The current AWS provider sets tags while creating the bucket, without a separate
  `PutBucketTagging` call. LocalStack handles that, Moto ignores it. Tags set later (on update, or
  directly with `put-bucket-tagging`) work in Moto.
- **The HTTPS-only policy in Moto.** I tested the policy on its own, against Moto over HTTP and over
  HTTPS (Moto with `--ssl`):

  | Request | Moto | Real AWS (expected) |
  |---|---|---|
  | HTTP, no policy | allowed | allowed |
  | HTTP, HTTPS-only policy | **denied** | denied |
  | HTTPS, HTTPS-only policy | **denied** | allowed |
  | HTTPS, policy that denies uploads | denied | denied |

  Moto evaluates bucket policies, but never treats a request as secure. With our policy, *every*
  request to the bucket is denied, so uploading test objects needed the policy removed first.

**Conclusion:** LocalStack stays the main emulator for this module. It's the more faithful one for
S3. Moto is a useful cross-check: it found a real detail (tags inside `CreateBucket`) that
LocalStack silently handled. But emulator bugs, like Moto's leftover tags or the `500` error, can
look like bugs in your own code. Neither can verify the HTTPS-only policy: LocalStack ignores it,
Moto over-enforces it. That one needs real AWS.

### Ideas for Day 7

- **Access logging** to a separate log bucket (fixes Trivy's only finding)
- **Lifecycle rules:** expire old object versions after N days, so versioning doesn't grow costs
  forever
- **Optional extra policy statements**, merged with the HTTPS rule
- **CI:** `tofu fmt`, `validate`, `test` and `trivy config` on every push, like Day 3

### Learnings

- **Secure defaults make the safe path the easy path.** With two inputs, a caller gets six
  protections without having to know about them.
- **Explicit settings enable drift detection.** AWS already blocks public access by default, but
  only because the module sets it explicitly did `plan` notice when someone turned it off.
- **Mocked tests are fast and catch logic errors, but they don't know AWS.** They proved names,
  tags, defaults and validations in seconds, offline. They can't tell you that a bucket's `id` is
  its name, or whether AWS accepts a configuration. LocalStack (and finally real AWS) cover that.
- **Validate early.** Every invalid input in the tests fails at `plan` time with a clear message,
  instead of halfway through an `apply` with an AWS error.
- **Test the unhappy paths too:** invalid input, destroying a non-empty bucket, drift. That's where
  most of today's surprises were.
- **Every emulator has blind spots, and they differ.** LocalStack and Moto each found things the
  other missed. A green run on an emulator says "probably fine," not "works in AWS."

---

## Resources

- [Terraform: Modules overview](https://developer.hashicorp.com/terraform/language/modules)
- [Terraform: Input variables and validation](https://developer.hashicorp.com/terraform/language/values/variables)
- [Terraform: Tests and mocks](https://developer.hashicorp.com/terraform/language/tests)
- [AWS provider: `aws_s3_bucket`](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket)
- [AWS: Default encryption for S3 buckets](https://docs.aws.amazon.com/AmazonS3/latest/userguide/default-bucket-encryption.html)
- [AWS: Blocking public access to S3](https://docs.aws.amazon.com/AmazonS3/latest/userguide/access-control-block-public-access.html)
- [OpenTofu](https://opentofu.org/)
