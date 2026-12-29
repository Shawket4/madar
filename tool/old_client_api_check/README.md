# old_client_api_check

Harness used by `tool/old_client_api_check.sh` (tills rework compat guard).
Not a workspace member: the script copies it beside a temp `git worktree` of an old
release (v0.5.1 = tag `v0.5.1`, v0.6.0 = commit `97c4a29`, v0.6.1 = tag `v0.6.1`), fills `Cargo.toml.in`
with that worktree's `rust-core/crates/madar-api`, pins its `Cargo.lock`, then:

- `tests/golden_parse.rs` — decodes `MadarRust/tests/fixtures/legacy_till_api/*.json`
  (per `manifest.json`) into that release's models. Passes on the pre-rename backend.
- `src/bin/gen_envelopes.rs` (`--regen-envelopes`) — rewrites
  `MadarRust/tests/fixtures/legacy_replay/<release>/` for v0.5/v0.6.

The FIELD releases (v0.19.1, v0.20.1, v0.20.3, v0.21.7, v0.22.1, v0.23.0, v0.24.1, v0.25.0,
v0.26.0, v0.27.0, v0.28.0, v0.30.0, v0.31.0; features `v0191` … `v0310`, grouped as `field`) also decode
`MadarRust/tests/fixtures/field_till_api/` (captured by MadarRust
`scripts/field_till_golden/capture.sh`), and run every menu row's `pricing` through the
`madar_catalog` of the madar-shared their core pins (`@SHARED_PIN@`). Their
`--regen-envelopes` runs the release core's own `replay_fixture` test.

```
tool/old_client_api_check.sh                 # every release
tool/old_client_api_check.sh v0.6.0          # one
tool/old_client_api_check.sh --regen-envelopes
tool/old_client_api_check.sh --field         # the field releases only
CLEAN_TARGET=1 tool/old_client_api_check.sh  # empty the target dir after each release
MADAR_RUST=/path/MadarRust GOLDEN_DIR=/dir tool/old_client_api_check.sh
```
After the rename: re-capture golden JSON from the NEW backend
(`MadarRust/scripts/legacy_till_golden/capture.sh`) and rerun; any failure is an old
tablet that can no longer decode a response.
