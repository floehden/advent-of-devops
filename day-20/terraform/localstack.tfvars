# tofu apply -var-file=localstack.tfvars
emulator_endpoint = "http://localhost:4566"
# The database as the rotation Lambda and the cluster see it: a container on the "kind" network.
db_host = "day20-postgres"
