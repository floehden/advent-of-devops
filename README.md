# advent-of-devops

My solutions for [Advent of DevOps 2026](https://devops-daily.com/advent-of-devops) by DevOps Daily:
25 hands-on DevOps challenges, one per day from December 1 to 25. Each day has its own folder
(`day-01`, `day-02`, …) with a README covering the task, the concepts behind it, and my solution.

## How each day is organized

Every README has the same core: the challenge, the key concepts, how to verify, my solution and
resources. Under "My solution", most days also have the measured results, what the tests found,
my mistakes, a comparison with the page's reference solution, and learnings.

Most days have a `verify.sh` (or `test.sh`) that checks what a user would experience, and a
workflow in [.github/workflows](.github/workflows/) that runs it on GitHub's Linux runners. From
Day 11 on, most days also have mutation tests: they break the solution on purpose and check that
the verification fails. [Day 25](day-25/) checks the repository itself: every link, anchor and
section, on every change and weekly.

## Blog

- [What the first seven days taught me](blog/2026-12-07-advent-of-devops-first-quarter.md):
  Days 1–7 and the lessons that came up more than once ([on Medium](https://medium.com/@florian.loehden/f8f5f9d06e4f?sharedUserId=florian.loehden))
- [From Kubernetes to observability, Days 8–12](blog/2026-12-12-advent-of-devops-days-8-to-12.md):
  why the calendar is a great way to learn many DevOps tools, and what Days 8–12 taught me ([on Medium](https://medium.com/@florian.loehden/9365cb2ab704))
- [Security, Scaling and the Cloud, Days 13–20](blog/2026-12-20-advent-of-devops-days-13-to-20.md):
  eight days from security scans to secrets rotation, and five lessons that came up more than once ([on Medium](https://medium.com/@florian.loehden/aac350cd70f1))
- [25 Days, Looking Back](blog/2026-12-25-advent-of-devops-looking-back.md):
  Days 21–25, the calendar in numbers, and what I'd do differently ([on Medium](https://medium.com/@florian.loehden/38745c1d534d))

## Days

Status: ✅ done · 🚧 in progress · ⬜ not started

| Day | Challenge | Topic | Difficulty | Folder | Status |
|---|---|---|---|---|---|
| 1 | [Build a Minimal Docker Image](https://devops-daily.com/advent-of-devops/day-1) | Docker | Beginner | [day-01](day-01/) | ✅ |
| 2 | [Fix the Slow Docker Build](https://devops-daily.com/advent-of-devops/day-2) | Docker | Beginner | [day-02](day-02/) | ✅ |
| 3 | [Add GitHub Actions CI](https://devops-daily.com/advent-of-devops/day-3) | CI/CD | Beginner | [day-03](day-03/) | ✅ |
| 4 | [Speed Up CI with Caching](https://devops-daily.com/advent-of-devops/day-4) | CI/CD | Intermediate | [day-04](day-04/) | ✅ |
| 5 | [Debug a Broken Container](https://devops-daily.com/advent-of-devops/day-5) | Docker | Beginner | [day-05](day-05/) | ✅ |
| 6 | [Write a Small Terraform Module](https://devops-daily.com/advent-of-devops/day-6) | IaC | Intermediate | [day-06](day-06/) | ✅ |
| 7 | [Improve the Terraform Module](https://devops-daily.com/advent-of-devops/day-7) | IaC | Advanced | [day-07](day-07/) | ✅ |
| 8 | [Deploy a Small App on Kubernetes](https://devops-daily.com/advent-of-devops/day-8) | Kubernetes | Intermediate | [day-08](day-08/) | ✅ |
| 9 | [Fix a Failing Pod](https://devops-daily.com/advent-of-devops/day-9) | Kubernetes | Intermediate | [day-09](day-09/) | ✅ |
| 10 | [Wrap the App in a Helm Chart](https://devops-daily.com/advent-of-devops/day-10) | Kubernetes | Advanced | [day-10](day-10/) | ✅ |
| 11 | [Basic Observability](https://devops-daily.com/advent-of-devops/day-11) | Prometheus/Grafana | Intermediate | [day-11](day-11/) | ✅ |
| 12 | [Log Parsing](https://devops-daily.com/advent-of-devops/day-12) | Observability | Intermediate | [day-12](day-12/) | ✅ |
| 13 | [Security Scan](https://devops-daily.com/advent-of-devops/day-13) | Security | Intermediate | [day-13](day-13/) | ✅ |
| 14 | [Networking Debugging](https://devops-daily.com/advent-of-devops/day-14) | Kubernetes | Advanced | [day-14](day-14/) | ✅ |
| 15 | [Bash Scripting Day](https://devops-daily.com/advent-of-devops/day-15) | Automation | Beginner | [day-15](day-15/) | ✅ |
| 16 | [Autoscaling](https://devops-daily.com/advent-of-devops/day-16) | Kubernetes | Intermediate | [day-16](day-16/) | ✅ |
| 17 | [Serverless Deploy](https://devops-daily.com/advent-of-devops/day-17) | AWS Lambda & API Gateway | Intermediate | [day-17](day-17/) | ✅ |
| 18 | [Deploy a Static Site](https://devops-daily.com/advent-of-devops/day-18) | S3 & CloudFront | Beginner | [day-18](day-18/) | ✅ |
| 19 | [Load Testing](https://devops-daily.com/advent-of-devops/day-19) | Performance | Intermediate | [day-19](day-19/) | ✅ |
| 20 | [Secrets Management](https://devops-daily.com/advent-of-devops/day-20) | Security | Intermediate | [day-20](day-20/) | ✅ |
| 21 | [Create a Reusable Template Repo](https://devops-daily.com/advent-of-devops/day-21) | Automation | Intermediate | [day-21](day-21/) | ✅ |
| 22 | [Run a Local Cluster](https://devops-daily.com/advent-of-devops/day-22) | Kubernetes | Beginner | [day-22](day-22/) | ✅ |
| 23 | [Container Networking Puzzle](https://devops-daily.com/advent-of-devops/day-23) | Docker | Advanced | [day-23](day-23/) | ✅ |
| 24 | [Harden a Config](https://devops-daily.com/advent-of-devops/day-24) | Security | Advanced | [day-24](day-24/) | ✅ |
| 25 | [Write Your DevOps Journey](https://devops-daily.com/advent-of-devops/day-25) | Career | Beginner | [day-25](day-25/) | ✅ |
