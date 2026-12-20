# docs-preview-cleanup

Deletes the documentation preview of a closed pull request. When a
same-repository pull request closes, `docs-preview-cleanup.yml` makes the same
checks in `bash` and `jq` on that pull request's copy of the workflow, without
running this script. The boundary is the cleanup role, which can only list and
delete under `en/julia/pr-*` and `ja/julia/pr-*`.

It has two actions:

- `eligibility` reads the pull request with `gh api`, which needs `GH_TOKEN`,
  and appends `should_cleanup=true` to the file named by `--github-output`
  when the pull request is closed. A closed event can be rerun after the pull
  request reopens, so the workflow reads the state again before it assumes the
  cleanup role. The script writes `should_cleanup=false` first and exits 1 when
  the number is not a positive integer or the response is not the pull request
  asked for, with a state other than open or closed. `gh` filters the response
  down to two JSON-encoded fields, so the script needs no JSON package.
- `delete` runs `aws s3 rm` on `s3://<bucket>/en/julia/pr-<number>/` with
  `--recursive`, after the same number check.

```console
$ julia \
    --startup-file=no \
    scripts/docs-preview-cleanup/docs-preview-cleanup.jl \
    eligibility \
    --repository libtmux/libtmux-julia \
    --pr 12 \
    --github-output "$(mktemp)"
```

## Tests

The tests accept a closed pull request and an open one, refuse each malformed
response and number, check the preview prefix, and run the command line on a
non-numeric number to see it exit 1 before it calls `gh` or `aws`. The two calls
run in CI when a pull request closes. The script needs only the standard
library:

```console
$ julia \
    --startup-file=no \
    scripts/docs-preview-cleanup/tests/runtests.jl
```
