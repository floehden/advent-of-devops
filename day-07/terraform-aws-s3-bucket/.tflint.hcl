# TFLint: catches what `tofu validate` doesn't (unused declarations, missing docs, naming,
# provider-specific mistakes). Run from this directory: tflint --init && tflint --recursive --config "$PWD/.tflint.hcl"

config {
  call_module_type = "local" # also lint the module through the examples' module calls
}

plugin "terraform" {
  enabled = true
  preset  = "all" # every rule of the bundled Terraform ruleset, not just "recommended"
}

plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
