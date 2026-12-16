# Day 17 – Serverless Deploy

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-17>
> **Difficulty:** Intermediate · **Topic:** Serverless

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

An API with no servers to run and no cost when nobody calls it: **AWS Lambda** functions behind
**API Gateway**, the users stored in **DynamoDB**, logs in **CloudWatch Logs**, all deployed with
**OpenTofu**.

```
client ──HTTP──► API Gateway (REST API, stage dev, throttled)
                   │  GET  /hello          ──► hello-dev        (no table access)
                   │  POST /users          ──► create-user-dev  ──PutItem──┐
                   │  GET  /users/{id}     ──► get-user-dev     ──GetItem──┼──► DynamoDB users-dev
                   │  GET  /users          ──► list-users-dev   ──Scan─────┘
                   │  OPTIONS (3 paths)    ──► answered by API Gateway (CORS preflight)
                   ▼
            each function logs to its own log group /aws/lambda/<fn>-dev (14 days)
```

Everything runs on **LocalStack**, an AWS emulator in Docker: no AWS account, no credentials
except the dummy `test`/`test`, no costs. The same code deploys to AWS without the
`localstack.tfvars`.

## Today's Challenge

### Description

You need to deploy an API that scales automatically, has zero idle costs, and requires minimal
infrastructure management. Enter serverless with AWS Lambda. Today you'll deploy a function-based
API.

### Task

Deploy a serverless API using AWS Lambda and API Gateway.

### Requirements

- Create a Lambda function
- Set up API Gateway endpoint
- Deploy using Infrastructure as Code
- Add environment variables
- Test the deployed API

### Targets

- [x] Lambda function deployed
- [x] API Gateway endpoint working
- [x] Function triggered via HTTP
- [x] Logs visible in CloudWatch
- [x] Deployed via IaC

### Sample app (from the page)

[page/handler.js](page/handler.js): three handlers. `hello` greets `?name=` (default `World`);
`getUser` returns a hard-coded John Doe for any id; `createUser` parses the body, requires `name`
and `email`, and returns the body with an id from `Date.now()`. Nothing is stored.

### Solution and validation (from the page)

Three ways to deploy: Serverless Framework v4 ([page/serverless.yml](page/serverless.yml), HTTP API,
four functions and a DynamoDB table), AWS SAM ([page/template.yaml](page/template.yaml), REST API,
three functions and the table) and Terraform ([page/main.tf](page/main.tf), HTTP API, only `hello`,
no table). The checklist: `aws lambda get-function`, `aws apigatewayv2 get-apis`, `curl -I` the
endpoint, `aws logs describe-log-groups`, `aws lambda invoke`, and an `Invocations` metric. Best
practices: IaC, sensible timeouts and memory, environment variables, logging, monitor cold starts;
no secrets in code, small functions, watch the costs, proper status codes, don't forget CORS.

## Key concepts

### Request path

API Gateway receives the HTTP request, finds the route, and invokes the function with an **event**:
method, path, path and query parameters, headers, the body as a string, and a `requestContext`
with the request id. The function returns `{statusCode, headers, body}`, and API Gateway turns it
into the HTTP response. With a **proxy integration** (`AWS_PROXY`) API Gateway doesn't change
anything on the way: the function decides everything, including CORS headers and error codes.

### REST API vs HTTP API

API Gateway has two products. The **HTTP API** (v2) is cheaper and simpler and has built-in CORS;
the **REST API** (v1) has more features (usage plans, API keys, request validation, per-method
throttling, WAF). The page's Serverless and Terraform versions use an HTTP API, its SAM version a
REST API. Here it's a REST API, because LocalStack's free edition only emulates v1.

A REST API only serves what was **deployed** to a **stage**: changing a method does nothing until
there's a new deployment. In OpenTofu that's an `aws_api_gateway_deployment` with a trigger on
everything that defines the API.

### Cold and warm starts

The first request to a function, or the first after a change or a quiet period, needs a new
**execution environment**: start the runtime, load the code, run everything outside the handler.
Later requests reuse it. That's why the DynamoDB client is created outside the handlers in
[src/handler.js](src/handler.js): warm calls reuse it and its connections.

### Who may call what

Two separate permissions:

- **The function's role** (`aws_iam_role` + policy): what the function may do: write its logs, read
  or write the table.
- **The function's resource policy** (`aws_lambda_permission`): who may invoke the function: here,
  API Gateway, and only for one method and path.

## Where our setup differs from the page

| | Page | Here | Why |
|---|---|---|---|
| Deploy target | real AWS | LocalStack 4.14.0 in Docker ([docker-compose.yml](docker-compose.yml)) | no account, no costs, same in CI |
| IaC | Serverless v4, SAM, or Terraform (only `hello`) | OpenTofu, all four routes, the table and the log groups ([terraform/](terraform/)) | one complete version instead of three partial ones |
| API Gateway | HTTP API (Serverless, Terraform), REST API (SAM) | REST API | LocalStack's free edition has no v2: `not included in your current license plan` |
| Handlers | [page/handler.js](page/handler.js), no storage | [src/app.js](src/app.js) + [src/handler.js](src/handler.js), stored in DynamoDB, plus `listUsers` | the page's `serverless.yml` routes to `listUsers`, which doesn't exist |
| AWS provider | `~> 6.0` | `>= 6.0, < 6.58.0` | 6.58.0 waits for a REST API `status` LocalStack never returns |
| Validation | commands to run by hand | [verify.sh](verify.sh), unit tests, `tofu test`, mutations in CI | checks that it works, and that the checks can fail |

## Tools

| Tool | Version | For |
|---|---|---|
| LocalStack | 4.14.0 (last version without an account) | Lambda, API Gateway, DynamoDB, CloudWatch Logs, IAM |
| OpenTofu | 1.13.11 | deploy |
| AWS provider / archive provider | 6.57.1 / 2.8.1 | resources / the zip |
| Node.js | 24 (runtime `nodejs24.x`) | handlers, `node --test` |
| AWS CLI | 2.11 local, CI runner's | `verify.sh` |
| Docker (OrbStack) | 29.8 | LocalStack and the function containers |
| jq, shellcheck | 1.8, 0.12 | `verify.sh`, scripts |

## How to verify

```bash
cd day-17
(cd src && npm test)                      # 38 handler tests, no AWS
(cd terraform && tofu init && tofu test)  # 5 runs against a mocked AWS provider

./setup.sh                                # LocalStack + tofu apply (~1 min)
./verify.sh                               # 36 checks (~20 s)

API=$(tofu -chdir=terraform output -raw local_api_url)
curl "$API/hello?name=DevOps"
curl -i -X POST "$API/users" -H 'Content-Type: application/json' -d '{"name":"Ada","email":"ada@example.com"}'
curl "$API/users?limit=10"

./setup.sh down                           # destroy, stop LocalStack
```

For `aws` commands against LocalStack, use `--endpoint-url http://localhost:4566` and the dummy
credentials, as [verify.sh](verify.sh) does. The AWS CLI only reads `AWS_ENDPOINT_URL` from 2.13
on; older versions silently go to real AWS (see [What the tests found](#what-the-tests-found)).

---

## My solution

### Files

| File | What |
|---|---|
| [src/app.js](src/app.js) | the API: validation, status codes, CORS headers, JSON logs. No AWS import: the table is passed in |
| [src/handler.js](src/handler.js) | the Lambda entry points: the DynamoDB client (created once), `get`, `put` (never overwrites), `list` |
| [test/app.test.js](test/app.test.js) | 29 tests of the handlers with an in-memory table |
| [test/page.test.js](test/page.test.js) | 9 tests that run the page's handler and document its behaviour |
| [terraform/main.tf](terraform/main.tf) | the zip, the table, log groups, one role per function, the functions |
| [terraform/api.tf](terraform/api.tf) | REST API, routes, proxy integrations, invoke permissions, CORS preflight, deployment, stage, throttling |
| [terraform/variables.tf](terraform/variables.tf) | stage (`dev`/`staging`/`prod`), memory, timeout (≤ 29 s), log retention, CORS origin, throttling |
| [terraform/tests/unit.tftest.hcl](terraform/tests/unit.tftest.hcl) | `tofu test` with a mocked AWS provider |
| [terraform/localstack.tfvars](terraform/localstack.tfvars) | the only switch between LocalStack and AWS |
| [docker-compose.yml](docker-compose.yml) | LocalStack 4.14.0, only on `127.0.0.1` |
| [setup.sh](setup.sh), [verify.sh](verify.sh) | deploy and check |
| [page/](page/) | the page's files unchanged (the email addresses in them were hidden by the site's email protection) |

### The API

| Request | Answer |
|---|---|
| `GET /hello?name=…` | 200 `{message, timestamp, requestId, stage}`; name trimmed, `World` if empty; more than 100 characters: 400 |
| `POST /users {name, email}` | 201 with `Location: /users/{id}`; id a UUID from the server; email lowercased; only `name` and `email` are taken from the body. Invalid JSON, no object, missing or invalid fields: 400 |
| `GET /users/{id}` | 200 or 404 (also for ids that aren't UUIDs, without asking the table) |
| `GET /users?limit=&nextToken=` | 200 `{items, nextToken}`; limit 1–100, default 20; a broken token: 400 |
| anything that throws | 500 `{error: "Internal server error", requestId}`; the details only in the log |

Every response is JSON with `Access-Control-Allow-Origin` and the `requestId`, which is also in
every log line: a user can report it, and it finds the log line.

### Design decisions

- **One function per route, one role per function.** `hello` can't touch the table, `get-user` can
  only `GetItem`, `create-user` only `PutItem`, `list-users` only `Scan`. Each may write only to its
  own log group. Not `AWSLambdaBasicExecutionRole`, which allows writing to every log group in the
  account.
- **API Gateway may invoke each function only for its own route** (`…/*/GET/users/*`), not `/*/*`.
- **Log groups created by OpenTofu, 14 days retention.** A log group Lambda creates on its own keeps
  logs forever and stays behind after `tofu destroy`.
- **No personal data in logs.** `createUser` logs the new id, not the body.
- **`put` never overwrites** (`attribute_not_exists(id)`), so a POST can't replace a user.
- **Logic separate from AWS.** [src/app.js](src/app.js) gets the table as a parameter: the unit
  tests need neither AWS nor mocks of the SDK.
- **The zip has two files.** The AWS SDK v3 is part of the `nodejs24.x` runtime; tests and
  `package.json` don't belong in the function. 2.8 KB.
- **arm64, 256 MB, 10 s timeout.** arm64 costs less per GB-second. The timeout is validated to at
  most 29 s, API Gateway's limit: a longer function would time out at the gateway anyway.
- **On-demand table, point-in-time recovery only for `prod`.** No idle cost, like the functions.
- **No `server_side_encryption` block.** DynamoDB always encrypts at rest with an AWS-owned key, at
  no cost. `enabled = true` switches to the AWS-managed KMS key, which is billed per request (and
  LocalStack answers it with a 500, because it needs KMS).
- **Stage throttling** (50 requests/s, burst 100): protects the functions, the table and the bill.
- **CORS preflight answered by API Gateway** (MOCK integration): no function call, no cost, and
  each path lists only the methods it has.

### Results

On LocalStack 4.14.0 on a MacBook (arm64, OrbStack):

- **Deploy:** 48 resources in 60 s on a fresh LocalStack. A second `plan`: no changes.
- **[verify.sh](verify.sh):** 36 of 36 checks in 20 s: 16 on the resources, 16 on the API, 3 on
  the logs, 1 on drift.
- **Unit tests:** 38 of 38 (`node --test`, 0.07 s). `tofu test`: 5 of 5.
- **Cold start:** the first `GET /hello` after a configuration change took 0.56 s through API
  Gateway, the next ones 14–18 ms. The function itself ran 1–43 ms per call. These are LocalStack
  numbers, not AWS ones: LocalStack starts a Docker container per execution environment and
  reports no `Init Duration`.
- **Logs:** the `create-user` log line is
  `{"level":"info","msg":"user created","stage":"dev","handler":"createUser","requestId":"f73e0060-…","userId":"37431aed-…"}`.
  The requestId is the one API Gateway returned to the client.

### What the tests found

**Mutations.** Each was deployed, then `verify.sh` ran:

| Mutation | Result |
|---|---|
| none | 36 passed |
| `createUser` logs the body too (as the page does) | 1 failed: the email is in the log |
| `log_retention_days = 0` (keep forever) | 5 failed: retention of the four log groups, and drift |
| a function's description changed by hand | 1 failed: drift, with the changed attribute |
| `get-user`'s policy deleted by hand | 2 failed: its table permissions, and drift. **The API still answered 200** |

The first two also run in CI.

**LocalStack doesn't enforce IAM** in its free edition. Without its policy, `get-user` still read
from the table. So a test that only calls the API can't show that least privilege works, or that a
permission is missing. `verify.sh` therefore checks the policy documents themselves, and
`tofu test` checks what the configuration asks for.

**What LocalStack does differently** from AWS, found while deploying:

| | Effect | What I did |
|---|---|---|
| no API Gateway v2 (HTTP API) in the free edition | `not included in your current license plan` | REST API |
| AWS provider ≥ 6.58.0 waits for the REST API's `status` | `apply` fails: `unexpected state ''` | provider `< 6.58.0` |
| DynamoDB with `server_side_encryption { enabled = true }` | 500 (needs KMS) | block removed; also the cheaper choice on AWS |
| `LoggingConfig` isn't returned | the log group can't be read back | the names match Lambda's defaults, so logs still arrive |
| `execution_arn` has no account id | `arn:aws:execute-api:us-east-1::<id>/…` | harmless: LocalStack doesn't check it |

**My own mistake.** `aws logs …` with `AWS_ENDPOINT_URL` set went to **real AWS**: AWS CLI 2.11
doesn't read that variable (2.13 does). Only the dummy credentials made it harmless (`The security
token included in the request is invalid`). `verify.sh` and `setup.sh` pass `--endpoint-url`
explicitly, use only `test`/`test`, and set `AWS_CONFIG_FILE` and `AWS_SHARED_CREDENTIALS_FILE`
to `/dev/null`, so no profile from `~/.aws` can be picked up.

**Docker hung once** during a deploy: OrbStack's engine stopped answering, cause unknown, and the
apply hung until I stopped it after 10 minutes. After Docker recovered, a fresh LocalStack and state deployed in 60 s.

**CI:** the workflow [day-17-serverless.yml](../.github/workflows/day-17-serverless.yml) runs the
unit tests, `tofu fmt`/`validate`/`test` and shellcheck, then deploys to LocalStack on an arm64
runner (the functions are arm64), runs `verify.sh`, both mutations, and `verify.sh` again on the
original.

**CI** ([run 49846278630](https://github.com/floehden/advent-of-devops/actions/runs/49846278630)):
passed on the first run, in under 5 minutes in total. On the arm64 runner (AWS CLI 2.43 was already
installed): LocalStack started and 48 resources were deployed in 1.5 minutes, then 36 of 36
checks passed. The mutations failed with the same counts as locally (1 and 5), and the original
passed again with 36 of 36.

### Comparison with the reference solution

The page shows its solution ([page/](page/)). Its handler runs in [test/page.test.js](test/page.test.js);
the runtime errors below are from LocalStack's real `nodejs24.x` runtime.

| | Page | Mine |
|---|---|---|
| Storage | none: `getUser` returns John Doe for any id, `createUser` stores nothing | DynamoDB, read back in `verify.sh` |
| `listUsers` | routed in `serverless.yml`, but not in `handler.js`: `Runtime.HandlerNotFound` on every call | implemented, with pagination |
| Invalid JSON, or no body | unhandled exception: 500 instead of 400 | 400 with a message |
| Client-chosen fields | `{id, ...data, createdAt}`: the client can set `id`, `role`, anything | only `name` and `email` |
| Ids | `Date.now()`: two requests in the same millisecond collide | UUID, and `put` never overwrites |
| Email | any string accepted | validated, lowercased |
| Logs | the whole body, with the email | the id only; JSON lines with the requestId |
| CORS | header only on `hello`; the HTTP API config allows `PUT, DELETE`, which don't exist | every response; preflight per path with its methods |
| Permissions | Serverless: one role for all functions with Query/Scan/Get/Put/Update/Delete. SAM: `DynamoDBCrudPolicy` (incl. delete) for create. Terraform: `AWSLambdaBasicExecutionRole`, invoke from `/*/*` | one role per function with one table action; own log group; invoke per route |
| Table name | SAM doesn't pass `TABLE_NAME` to the functions | `TABLE_NAME` from the table resource |
| Log retention | never expires (Lambda's own log groups) | 14 days, removed with `destroy` |
| Terraform version | only `hello`, no table, zip built by hand | all routes, table, logs; zip built by OpenTofu |
| Throttling | none | 50/s, burst 100 |
| Validation | by hand | `verify.sh`, unit tests, `tofu test`, mutations |

**Its own checklist fails on its own handler.** Step 5,
`aws lambda invoke --function-name hello-dev --payload '{"queryStringParameters":{"name":"Test"}}' response.json`:

1. With AWS CLI v2, `--payload` is read as base64: `Invalid base64`. It needs
   `--cli-binary-format raw-in-base64-out`.
2. With that fixed, `hello` crashes: `TypeError: Cannot read properties of undefined (reading
   'requestId')`. A direct invoke has no `requestContext`.

Also: step 2 (`aws apigatewayv2 get-apis`) doesn't list the SAM version's REST API, steps 6 and the
Logs Insights example use GNU `date -d`, which fails on macOS, and `logs: restApi: true` in
`serverless.yml` does nothing for `httpApi` events.

What the page does that I didn't: Serverless Framework and SAM. Both generate a lot of this
(roles, log groups, permissions) from a few lines, which is their point. But the generated defaults
are exactly the ones this table criticizes, so the short version isn't the safe one.

### Learnings

- **"It responds" isn't "it works".** The page's API answers every documented curl correctly and
  stores nothing. A test that writes and then reads back is the smallest one that shows the
  difference.
- **An emulator doesn't test permissions.** LocalStack happily ran `get-user` without its policy.
  Check the policy documents, and know which part of AWS your emulator doesn't emulate.
- **Least privilege is cheap with one function per route.** Each function needs one table action,
  so its role says exactly that.
- **Logs need a retention and no personal data**, and both are easy to test: `verify.sh` searches
  the log for the email it just sent.
- **Never trust the request body as the object.** Spreading it into the stored item lets the client
  choose fields the server should own.
- **Pin the tools to what the emulator supports**, and write down why: the provider pin has a
  comment with the reason and the version where it broke.
- **Dummy credentials are the safety net.** A CLI that ignored the endpoint variable sent requests
  to AWS; with real credentials in the environment, that would have been a real account.

---

## Resources

- [AWS Lambda: Node.js handler](https://docs.aws.amazon.com/lambda/latest/dg/nodejs-handler.html)
- [AWS Lambda: best practices](https://docs.aws.amazon.com/lambda/latest/dg/best-practices.html)
- [API Gateway: Lambda proxy integration](https://docs.aws.amazon.com/apigateway/latest/developerguide/set-up-lambda-proxy-integrations.html)
- [API Gateway: choosing between REST APIs and HTTP APIs](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-vs-rest.html)
- [DynamoDB: encryption at rest](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/EncryptionAtRest.html)
- [OpenTofu: tests and mock providers](https://opentofu.org/docs/cli/commands/test/)
- [LocalStack: Lambda](https://docs.localstack.cloud/user-guide/aws/lambda/)
- [AWS CLI: `--cli-binary-format`](https://docs.aws.amazon.com/cli/latest/userguide/cliv2-migration-changes.html#cliv2-migration-binaryparam)
