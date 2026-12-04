# Use with: tofu plan -var-file=moto.tfvars
# Start Moto first: docker compose --profile moto up -d (in day-06/)
# Known Moto limits: tags set at bucket creation are ignored (first plan shows a tag change),
# and the HTTPS-only bucket policy also blocks HTTPS requests. See the Day 6 README.
emulator_endpoint = "http://localhost:5050"
