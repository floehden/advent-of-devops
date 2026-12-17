# Architecture

Replace this with your service's design. Keep it short and current; diagrams as text
(e.g. Mermaid) so they change in the same pull request as the code.

## Overview

```mermaid
flowchart LR
  client[Client] -->|HTTP| app[project-template]
```

## Code

| Path                 |                                                        |
| -------------------- | ------------------------------------------------------ |
| `src/server.js`      | start, graceful shutdown on SIGTERM                    |
| `src/app.js`         | routes and error handling (Express)                    |
| `src/config.js`      | configuration from the environment, validated at start |
| `src/healthcheck.js` | the image's health check                               |
| `test/`              | `node:test` tests                                      |

## Decisions

Record decisions that are hard to reverse (a database, a framework, an API style) with their
reasons, for example as short ADRs in `docs/adr/`.
