# Branches and Releases

TKTPrint ships in batches, the way
[stagemgr does](https://github.com/jwechsler/stagemgr/blob/master/docs/manual/developer/releases.md).
Work gathers on a **release branch**, is tested there, and is merged into `master` in one
step. `master` is what the box office is running, or is about to run.

| Branch | Holds | Lifetime |
|---|---|---|
| `master` | Released code. Moves only at a release or a hotfix. | Permanent |
| `release/YYYY-MM<letter>` | The next batch. Every feature PR targets it. | Until released, then deleted |
| feature branches | One change each, branched from the release branch. | Until merged |
| hotfix branches | A fix that cannot wait, branched from `master`. | Until merged |

## Names

A release is named for the week it is planned for: the year, the month, and a letter for the
week of that month. The branch is `release/2027-01a` and its tag is `2027-01a`.

| Letter | Days of the month |
|---|---|
| `a` | 1 to 7 |
| `b` | 8 to 14 |
| `c` | 15 to 21 |
| `d` | 22 to 28 |
| `e` | 29 to the end |

Skip the weeks that have no release. If a release slips, it keeps its name.

## Day to day

Branch from the newest release branch and open the PR against it, not `master`:

```sh
git fetch origin
git checkout -b my-change origin/release/2027-01a
```

GitHub offers `master` as the base of a new PR, so change it. CI runs the specs on every PR
and on every push to a release branch or `master`.

## Hotfixes

Branch from `master`, open the PR against `master`, and update the box office once it merges.
Then merge `master` into the open release branch straight away, so that the release branch
always contains all of `master`:

```sh
git checkout release/2027-01a
git merge origin/master
git push
```

## Releasing

The examples release `2027-01a` and open `2027-01b`.

1. Test the release branch: specs green, then print tickets, a receipt and a reprint from it.
   The virtual Boca covers layout; use the real Boca for anything that changes the FGL.
2. Open the next release branch from this one, so that new work has somewhere to go:
   ```sh
   git fetch origin
   git push origin origin/release/2027-01a:refs/heads/release/2027-01b
   ```
3. Retarget any PR still open against the old release branch to the new one.
4. Open a PR from the old release branch to `master` and merge it with a **merge commit**,
   not a squash, so the individual PRs stay in the history.
5. Tag the merge on `master`. The tag marks a finished release, so never tag the release
   branch itself:
   ```sh
   git fetch origin
   git tag 2027-01a origin/master
   git push origin 2027-01a
   ```
6. Update the box office machine from `master`.
7. Delete the old release branch.
