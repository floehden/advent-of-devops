# Day 25 – Write Your DevOps Journey

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-25>
> **Difficulty:** Beginner · **Topic:** Career

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Close the calendar: write the journey up for people who weren't there, leave a repository a
stranger can find their way through, and make sure it stays that way. The page's checklist ends
with "links verified" and "each project has basic documentation"; here those are checks that can
fail, like every other day's.

## Today's Challenge

### Description

You've completed 24 days of hands-on DevOps challenges. Today is about reflection, documentation,
and sharing: write about your journey, share your experiences on existing platforms, and give back
to the community. Rather than building yet another blog platform, use existing communities where
your insights can reach other DevOps learners.

### Task

Document your DevOps learning journey and share it with the community.

### Requirements

- Write a reflection on what you learned
- Organize your GitHub repositories from the 25 days
- Write and publish an article on existing platforms (Dev.to, DevDojo, or devops-daily)
- Share knowledge with the community
- Plan your continued learning path

### Targets

- [ ] Article published on Dev.to, DevDojo, or devops-daily: not on these platforms, on purpose.
  [The post](../blog/2026-12-25-advent-of-devops-looking-back.md) goes to Medium only, like
  parts 1–3 ([on Medium](https://medium.com/@florian.loehden/38745c1d534d), from December 25); see [Where our setup differs](#where-our-setup-differs-from-the-page)
- [x] GitHub repositories organized and documented: one repository since Day 1, one folder and
  README per day, checked by [verify.py](verify.py)
- [x] Journey reflection written: the post, plus the "Learnings" and "My mistakes" of each day
- [x] Learnings documented: in each day's README, and summed up in the post
- [ ] Shared with community on social media: a LinkedIn post every day so far; this one goes out
  with the article

## Key concepts

### Documentation is code, and it rots like code

A README breaks without anyone touching it: a page it links to moves, a heading it points to gets
renamed, a file it mentions is deleted or was never committed. Nobody notices, because nothing
runs it. The fix is the same as for code: check it on every change, and on a schedule for what
changes outside the repository.

There are four kinds of link, and each breaks differently:

| Link | Example | Breaks when | Checked against |
|---|---|---|---|
| relative | `[Day 13](../day-13/)` | a file is moved, deleted, or never committed | the files git would commit, not the disk: a file that's ignored exists locally and 404s on GitHub |
| anchor | `[Results](#results)` | a heading is renamed | the headings, turned into anchors the way GitHub does it |
| full URL into the repo | `https://github.com/…/tree/main/day-21` | a folder is renamed; used where relative links don't work (Medium) | the files on the branch |
| external | `https://www.checkov.io/…` | the other site moves a page | an HTTP request, weekly |

**GitHub's anchors:** lowercase, every character that isn't a letter, digit, space, `-` or `_`
removed, spaces turned into `-`, and `-1`, `-2` added to repeated headings. So `### Day 13: Security
scan` becomes `#day-13-security-scan`, and `## Where our setup differs from the page` keeps its
apostrophe-free words.

### Writing for an audience

The READMEs are written for someone with the repository open: they can click into `../day-13/`.
The blog posts are written for readers on Medium, who see only the text. That decides small
things: full URLs instead of relative links (relative links break on Medium), one headline number
per day instead of a results table, and the lessons before the details.

## Where our setup differs from the page

| | Page | Mine | Why |
|---|---|---|---|
| Where to publish | Dev.to, DevDojo, or a pull request to devops-daily | Medium only, as part 4 of the series | parts 1–3 are on Medium; one place to publish and to answer comments |
| Repository | create one at the end and copy the projects into it | one repository since Day 1 | nothing to move |
| The repository's README | a template: skills list, links per day, "Connect" placeholders | the existing overview, day table and Blog list, now checked | the template lists Jenkins and CloudFormation, neither of which appears in any of my 24 solutions |
| Social media | Twitter/X, tag @thedevopsdaily | LinkedIn | where I've posted every day |
| Validation | a checklist to tick by hand | [verify.py](verify.py), [mutate.sh](mutate.sh), CI on every Markdown change and weekly for external links | links rot without a commit |
| Giving back | a story as a pull request to devops-daily | the posts on Medium, and each day's README, which documents the bugs found in the reference solutions with a reproduction | Medium only, as above |

## Tools

| Tool | Version | For |
|---|---|---|
| Python | 3.15 locally, the runner's 3.12 | verify.py, standard library only |
| git | 2.51 | which files a commit would contain |
| rsync, bash | macOS's and the runner's | mutate.sh |
| ShellCheck | 0.12 | mutate.sh |

## How to verify

```bash
python3 day-25/verify.py            # structure, links, anchors, placeholders: about 1 s
python3 day-25/verify.py --online   # plus every external link: about 15 s
./day-25/mutate.sh                  # 10 mutations, each on a throwaway copy: about 15 s
./day-25/mutate.sh broken-anchor    # just one
```

Requires python3, git and rsync. Nothing is installed, and mutate.sh never touches the working
tree.

---

## My solution

### Files

| File | What |
|---|---|
| [../blog/2026-12-25-advent-of-devops-looking-back.md](../blog/2026-12-25-advent-of-devops-looking-back.md) | the article: Days 21–24, the calendar in numbers, four weeks and four lessons, key takeaways, what I'd do differently, advice, what's next |
| [verify.py](verify.py) | the page's checklist as checks: the day table, every day's README, the workflows' paths, every link and anchor, placeholders, the newest post |
| [mutate.sh](mutate.sh) | 10 ways to break the repository; each must fail exactly its check |
| [../.github/workflows/day-25-journey.yml](../.github/workflows/day-25-journey.yml) | verify.py and mutate.sh on every Markdown change; external links weekly |

### Design decisions

- **The article is part 4 of the series, not a new start.** It covers Days 21–24 in the same depth
  as parts 1–3, then the whole calendar. It follows the page's template where it fits (why I
  started, four weeks, key takeaways, what's next, advice) and leaves out what didn't happen
  ("Community is everything").
- **"In git" means what a commit would contain**: tracked and new files, not ignored or deleted
  ones. A link to `day-24/.state/` works on my disk and 404s on GitHub.
- **Medium links are KNOWN, not PASS.** Medium answers 403 to automated requests, so a check that
  "passes" them would be a check that can't fail. They're listed and checked by hand.
- **External links only weekly and on demand.** Someone else's site being down shouldn't fail a
  commit that only fixes a typo. A weekly run still catches a moved page within a week.
- **Days without CI are listed, not failed.** Days 1, 2, 5 and 6 were verified locally; the check
  says so instead of pretending otherwise. What is checked: every `paths:` trigger and
  `working-directory` in the workflows exists, because a stale one silently stops a workflow from
  running.
- **Mutations run on a copy.** Earlier days' mutate.sh changed the working tree and restored it
  afterwards; an interrupted run could leave a mutation behind. Here each mutation gets a fresh
  copy of the files a commit would contain.
- **Each mutation must fail exactly one check.** A mutation that fails three checks proves less
  about each of them.

### Results

On a MacBook: `verify.py` passes **all 18 checks** in under a second. While Day 25 was still 🚧,
17 passed and one was KNOWN. With `--online`, **19 passed and 1 KNOWN** (the 5 Medium links,
checked by hand) in about 9 s. `mutate.sh` catches **10 of 10** in about 6 s. The same on Linux with Python 3.12
(a `python:3.12-slim` container, the runner's Python version).

| What | Checked |
|---|---|
| the day table | 25 rows in order, each with its challenge link, its folder and a README in git; no day ⬜ |
| day READMEs | 25, each with the five core sections and a link to its challenge |
| workflows | 126 trigger paths and working directories exist; 21 of 25 days have a CI workflow (Days 1, 2, 5 and 6 were verified locally) |
| links | 34 Markdown files of ours: 473 relative links, 64 anchors, 12 full links into the repository |
| external links | 251 unique URLs: 246 answer 200, 5 on Medium checked by hand |
| published text | no placeholders; every blog post has the AI note; the newest post has only full URLs and the page's checklist |

| Mutation | Fails |
|---|---|
| `broken-link`: delete `day-13/REMEDIATION.md` | relative links |
| `ignored-target`: link to a file in `day-24/.state/` (ignored by git) | relative links |
| `broken-anchor`: rename the heading `#experiments` points to | anchors |
| `stale-repo-url`: link the newest post to `day-21-template` | full links into the repository |
| `missing-section`: remove `## Key concepts` from Day 8 | core sections |
| `placeholder`: the page's `[link to your article]` in the root README | placeholders |
| `not-done`: Day 10 back to 🚧 | every day is ✅ |
| `stale-trigger`: the Day 24 workflow filters on `day-24-harden/**` | workflow paths |
| `no-ai-note`: remove the AI note from part 1 | AI note |
| `relative-in-post`: `[day-24](../day-24/)` in the newest post | full URLs |

Each fails exactly that one check, and nothing else.

**On CI** (GitHub's `ubuntu-24.04` runner, Python 3.12.3): run
[51069034758](https://github.com/floehden/advent-of-devops/actions/runs/51069034758) for the first
Day 25 commit passed 17 checks with 1 KNOWN (Day 25 was still 🚧) and caught 10 of 10 mutations,
with the same counts as on the Mac. The runs for the Medium-only change
([51070002751](https://github.com/floehden/advent-of-devops/actions/runs/51070002751)) and for
the list that replaced the article's table
([51095737393](https://github.com/floehden/advent-of-devops/actions/runs/51095737393)) passed too.
The online link check runs only on the weekly schedule and by hand, so CI hasn't run it yet.

**The calendar in numbers** (also in the article): 25 days, 24 of them with code; 22 workflows
before today; 100 CI runs, 22 of them failed; 88 commits before Day 25; about 85,000 words of
README.

### What the tests found

- **A dead link on Day 13.** Checkov renamed its "Suppressions" page; the README written two weeks
  ago pointed to a 404. It now points to the new address. Everything else held: all 473 relative
  links and 64 anchors resolved on the first run.
- **Four days without CI.** Days 1, 2, 5 and 6 were verified locally only. The check lists them
  instead of failing, because adding CI to finished days isn't today's task, and pretending they
  have it would be worse.
- **Medium refuses automated requests** (403 for any URL), so its links can't be checked by a
  script. They're KNOWN, not PASS.

### My mistakes

- **Claims in the first draft of the article that I hadn't checked.** "Every day without mutation
  tests had a check that couldn't fail", "CI on Linux caught every one of them", and two more.
  They sounded right and summed up the series nicely. Rereading the posts and READMEs, I could
  only back weaker versions, so that's what the article says now. A summary is where
  exaggeration creeps in most easily.
- **A workflow check that flagged outputs.** The first version checked every `day-NN/...` path a
  workflow mentions and failed on 10 that a job creates while it runs (`coverage`,
  `node_modules`, `security-reports`). Now it checks what decides whether a workflow runs at
  all: `paths:` triggers and `working-directory`.
- **A mutation that changed nothing.** `stale-trigger` looked for single quotes; the workflow uses
  double quotes. mutate.sh reported it as "not caught", which looked like a gap in verify.py when
  the mutation itself was broken. mutate.sh now compares the copy's git tree before and after,
  and says "the mutation changed nothing" when that's the cause. I confirmed it with the old
  pattern.
- **A tool version from memory.** The first README said git 2.53; it's 2.51.

### Comparison with the reference solution

The reference for Day 25 is templates and a checklist, not code. Running them, as on every other
day, means filling them in and checking the result:

- **The README template is mostly placeholders**: `[Link to your Dev.to/DevDojo article]`,
  `@yourusername`, `[Your Profile]`. That's fine for a template and bad for a published page;
  verify.py fails on them, and the `placeholder` mutation uses the page's own text.
- **Its skills list is generic.** It names Jenkins and CloudFormation; neither appears in any of my
  24 solutions. A list of skills should come from the work, so mine is the day table.
- **Its repository setup collects the projects at the end** with `git add .` and no `.gitignore`.
  In this repository that would commit `node_modules`, reports, and Day 24's generated CA key.
  One repository with per-day `.gitignore` files from Day 1 avoided that.
- **Its validation is a checklist to tick by hand**, including "Links verified". Ticked by hand, it
  would have missed the dead Checkov link.
- **The article template is good.** Why I started, four weeks, takeaways, what's next, advice: I
  used its structure where it fit and dropped the parts that would have been made up.
- **"Don't build another blog"** is right. The posts are Markdown in the repository and on Medium;
  nothing to host.

### Learnings

- **Documentation rots like code**, and the fix is the same: check it on every change, and on a
  schedule for what changes outside the repository.
- **Check against what git commits, not against the disk.** An ignored file makes a link work on
  my machine and 404 for everyone else.
- **A mutation can be broken too.** If it doesn't change anything, it tests nothing; check that it
  did.
- **Some things can't be checked by a script.** Say so (KNOWN) instead of counting them as passed.
- **A summary is where exaggeration creeps in.** Every number and every "always" in the closing
  article went back to a README before it stayed.

---

## Resources

- [Advent of DevOps, Day 25](https://devops-daily.com/advent-of-devops/day-25)
- [DevOps Daily on GitHub](https://github.com/The-DevOps-Daily/devops-daily): the challenge pages are in `content/advent-of-devops/`
- [GitHub Docs: Basic writing and formatting syntax](https://docs.github.com/en/get-started/writing-on-github/getting-started-with-writing-and-formatting-on-github/basic-writing-and-formatting-syntax) (section links)
