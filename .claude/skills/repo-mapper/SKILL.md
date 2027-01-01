---
name: repo-mapper
description: >
  One-page map of the repository: which folder holds what and the main ways through the code. Read it before
  searching; update it when a folder or one of those ways changes.
---

# Repo map

Read `map/_index.md`, then search in the folder it names (`git ls-files <folder>`, `grep`).

Keep it one page. It lists folders and ways through the code, **never single files one by one**: such lists go
stale and hide what they miss.

Update it when a folder appears, goes or changes its purpose, or a way through the code changes.
`tool/check_repo_map.sh` (run by CI and the pre-push script) fails on paths named here which do not exist.
