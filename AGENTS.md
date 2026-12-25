# AGENTS.md

This file provides guidance to coding agents when working with code in this repository.

## What this is

A Helm chart repository published to GitHub Pages (`gh-pages` branch, `index.yaml`) by `chart-releaser`.
Twelve charts live under `charts/`: `actions-runner`, `backstage`, `deemix`, `deluge`, `filebrowser`, `gha-runner-scale-set`, `gluetun`, `hercules-ci-agent`, `knot`, `mage-server`, `qbittorrent`, and `unifi`.

## Tooling

All tools (`helm`, `ct`, `cr`, `kind`, `nixfmt`) come from the Nix devshell in `flake.nix`, loaded automatically by direnv (`.envrc`).
Do not install them separately.

Because of the zsh/Prezto autoload issue, prefix make with `command`:

```sh
command make lint         # helm lint + ct lint, all twelve charts
command make lint-deemix
command make test         # kind cluster + Gateway API CRDs, then ct install
command make kind         # just create the .kube/config kind cluster
command make gateway-api  # kind cluster + Gateway API standard CRDs
command make changed      # ct list-changed
command make check        # nix flake check
command make fmt          # treefmt (nixfmt, mdformat, actionlint, gofmt)
command make package      # cr package into .cr-release-packages/
```

`test` runs `install`, which depends on `gateway-api` and passes `--excluded-charts actions-runner,backstage,gha-runner-scale-set,gluetun,hercules-ci-agent`, so it is not a plain `ct install --all`.
`ci.yml`'s `test` job excludes the same five through its `EXCLUDED_CHARTS` env var, but drops `--all`, so CI installs only the charts a PR changed while `make test` still installs all of them.

Hercules CI builds the flake's checks and packages through `mynix.flakeModules.ci`, and the `required` job in `ci.yml` waits for it through `unmango/ci`'s `nix-ci.yml`, alongside the `lint` and `test` jobs.
Hercules ignores a flake's `nixConfig` and enables no experimental feature, so flake code must not use `|>`.
`checks.gha-runner-scale-set` fails when the committed `templates/` and `values.yaml` differ from what the patches generate; the `renovate-fixup` app updates the source hash and regenerates them on Renovate branches.

`KUBECONFIG` is exported by the Makefile to `.kube/config`, so `kubectl`/`helm` in this directory target the local kind cluster.
`kubectl` is not in the devshell; `gateway-api` and `install` need it on `PATH` separately.

Lint or install a single chart directly:

```sh
helm dep update charts/deemix
ct lint --config .ct.yaml --charts charts/deemix
ct install --config .ct.yaml --charts charts/deemix
```

## Release flow

Versions are managed by release-please (`release-please-config.json`, `.release-please-manifest.json`), one `helm` package per chart directory.
On every push to `main` it opens or updates a `chore(main): release` PR that bumps `version` in each affected `Chart.yaml` and writes that chart's `CHANGELOG.md`.
The release-please job authenticates as the thecluster[bot] GitHub App through `vars.RELEASE_APP_CLIENT_ID` and `secrets.RELEASE_APP_PRIVATE_KEY`, so the release PR triggers CI and its commits are signed.
Never hand-edit `version` or `CHANGELOG.md`; the release PR owns them.
A chart is bumped when a `feat` or `fix` commit touches files under its directory, so use Conventional Commits and scope PR titles to the chart.
Both run in `.github/workflows/release.yml` on every push to `main`: `chart-releaser` first publishes any chart whose `version` changed (which happens when the release PR merges), then the `release-please` job runs.
release-please does not create tags or GitHub releases (`skip-github-release`); chart-releaser creates them as `<chart>-<version>`, and release-please reads those tags to find the last release, which is why it runs second.
The `release` job also pushes every package in `.cr-release-packages/` to `oci://ghcr.io/unmango/charts`, which is why it needs `packages: write`.
Each chart becomes the repository `ghcr.io/unmango/charts/<chart>`, tagged with its chart `version`.
chart-releaser packages all twelve charts on every run, so the push step skips a chart whose `version` tag is already in that repository, mirroring `skip-existing` in `.cr.yaml`.
`make push` does the same by hand against `REGISTRY` (default `ghcr.io/unmango/charts`) after a `helm registry login`, without the skip check.
`appVersion` tracks the upstream image and is bumped by Renovate via the `# renovate: image=...` comments.
Renovate updates under `charts/` commit as `fix(deps): ...` so they trigger a patch release.

## Chart conventions

- `backstage`, `deemix`, `deluge`, `filebrowser`, `hercules-ci-agent`, `knot`, `mage-server`, `qbittorrent`, and `unifi` depend on `common` from `oci://registry-1.docker.io/bitnamicharts` for `common.images.image`, and wrap it in local `image` / `init.image` / `auth.image` / `mongodb.image` helpers so templates never call it directly.
  Renovate bumps the pin; a signature change upstream lands in those wrappers and nowhere else.
  Each also defines its `labels` and `selectorLabels`, which are still duplicated.
  `actions-runner` takes neither: template names are global to a release, so a library defining unprefixed names would silently override the consumer's.
  Everything it defines is prefixed `actions-runner.`.
- `gha-runner-scale-set` keeps upstream's `gha-runner-scale-set.labels` rather than this repo's `labels`.
  Upstream already emits the full `app.kubernetes.io/*` set, and its `app.kubernetes.io/name` is the scale set name that the ARC controller keys on.
- `actions-runner` is a library chart, so it renders nothing and cannot be installed; `ct install` excludes it, and its `lint-actions-runner` target is explicit because it declares no dependencies, so the `lint-%` pattern rule's `Chart.lock` prerequisite would never be produced.
  Its templates take the `nix` block as an argument rather than reading `.Values`, since a library's values land under `.Values.actions-runner` in the consumer.
  `gha-runner-scale-set` depends on it through `file://../actions-runner`, so editing the library means re-running `helm dep update charts/gha-runner-scale-set` before templating, or the stale vendored copy is what renders.
  That dependency is constrained as `>= 0.1.0` rather than pinned, so a release-please bump of the library resolves without touching `Chart.yaml`.
- `gluetun` is a library chart like `actions-runner`, with every template prefixed `gluetun.`, but it keeps its defaults in its own `values.yaml`.
  Helm merges a dependency's values into the consumer under the dependency's name, and the consumers' block is also called `gluetun`, so defaults and user overrides meet in `.Values.gluetun`.
  Templates take that block as `gluetun` in a dict, plus `inputPorts` for `gluetun.initContainers`.
  `deluge` and `qbittorrent` depend on it through `file://../gluetun` with `>= 0.1.0`, so editing the library means re-running `helm dep update` on both before templating.
  It is excluded from `ct install` and has an explicit `lint-gluetun` target for the same reasons as `actions-runner`.
- `deluge` and `qbittorrent` install in `ct` with `gluetun.enabled: false`, since the sidecar needs real VPN credentials to become Ready.
- `gha-runner-scale-set`'s `templates/` and `values.yaml` are generated: `make chart-gha-runner-scale-set` fetches the tag in `charts/gha-runner-scale-set/upstream.nix` and applies `charts/gha-runner-scale-set/patches/*.patch`.
  Edit the patches, never the generated files; `checks.gha-runner-scale-set` fails on drift.
  `Chart.yaml` is hand-written and deliberately not generated, because release-please rewrites its `version` and a regeneration would revert it.
  To change a patch, unpack the upstream chart, edit, `diff -ruN` against a pristine copy, and rewrite the patch file.
- `deemix` and `filebrowser` declare `oauth2-proxy` as an optional dependency gated on `oauth2-proxy.enabled`.
  `Chart.lock` is gitignored like `charts/*/charts/`: it is a build artifact the `charts/%/Chart.lock` rule regenerates from `Chart.yaml`, and a committed one goes stale whenever a dependency declaration in `Chart.yaml` changes, whether that is a version bump or an added or removed dependency.
  Every chart with dependencies therefore builds a lock on demand, which is what the `lint-%` pattern rule depends on.
  `lint-actions-runner` stays explicit because it has no dependencies and so produces no lock, and `lint-hercules-ci-agent` because `helm lint` needs `--values charts/hercules-ci-agent/ci/default-values.yaml` to supply the otherwise missing `clusterJoinToken`.
  Resolve dependencies before linting or templating; `helm dep build` is enough, and CI uses it rather than `helm dep update` so a stale lock cannot pass unnoticed.
- `deemix` and `filebrowser` render an `HTTPRoute`, so the Gateway API CRDs must exist before `ct install`; that is what `make gateway-api` and the equivalent CI step provide.
  Each has a `ci/httproute-values.yaml` alongside `ci/default-values.yaml`, so `ct` installs them twice.
- Every chart but `actions-runner` has a `values.schema.json` that Helm enforces at install time.
  Adding or renaming anything in `values.yaml` requires updating that schema, or installs fail with a validation error.
- `deemix` renders `Deployment` or `StatefulSet` from `.Values.kind`; PVCs only exist in the `StatefulSet` path via `volumeClaimTemplates`.
- `unifi` runs two StatefulSets, the controller and an optional MongoDB, told apart by `app.kubernetes.io/component` in their selectors.
  Its Secret generates missing passwords and reuses them through `lookup`, so `helm template` output differs on every run while a real upgrade keeps them stable.
- `knot` configures the server through `KNOT_*` environment variables rather than a rendered `config.toml`.
  Helm's `toToml` writes every integer from values as a float (`3600.0`), which the knot's typed config rejects.
  Its `config` value is a raw TOML string for that reason, and the environment overrides it.
  `podSecurityContext` sets `fsGroupChangePolicy: OnRootMismatch` because a recursive fsGroup pass adds group read to the SSH host key the knot wrote, and the knot refuses a group-readable host key on its next start.
  The master key Secret carries `helm.sh/resource-policy: keep`, and is generated and reused through `lookup` like `unifi`'s passwords.
- `backstage` cannot reach Ready in kind, since it needs Postgres and Keycloak, so `ct install` excludes it.
  It mounts `appConfig` as one more `--config` file over the image's own production config.
- `mage-server` speaks raw TCP, so it has no Ingress or HTTPRoute; its `server.*` values become `XMAGE_*` environment variables consumed by the image entrypoint.
- `filebrowser` ships `configmap/*` files (`settings.json`, `setup.sh`) rendered through `tpl` into a ConfigMap, and runs `setup.sh` in an init container to chown volumes and seed the filebrowser DB.
  Edits to `configmap/setup.sh` change runtime behavior, not just packaging.

## Adding a chart

The `lint` and `package` Makefile targets enumerate chart names explicitly; add the new chart to both.
`push` globs `.cr-release-packages/`, so it picks the chart up through `package` with no edit.
Its ghcr package starts private and needs its visibility flipped once after the first release.
A chart that cannot reach Ready in kind also needs adding to `--excluded-charts` in the Makefile's `install` target and to `EXCLUDED_CHARTS` in `ci.yml`.
CI (`.github/workflows/ci.yml`) discovers charts automatically through `ct`.

## CI notes

- `ct` validates `Chart.yaml` against `chart_schema.yaml` (yamale) and YAML style against `lintconf.yaml` (yamllint).
- `.ct.yaml` sets `check-version-increment: false` because release-please, not the chart PR, bumps `version`.
- `.ct.yaml` sets `helm-extra-args: --timeout 10m`, which `ct install` passes to `helm install`, `test`, and `uninstall` in both CI and `make test`; Helm's 5m default is short enough that a slow image pull on the runner fails charts with long startup probes.
- `ct lint` requires full git history to diff against `main`; workflows use `fetch-depth: 0`.
- `lint` and `test` run on `ubuntu-latest`: `test` needs privileged containers, and chart-testing-action needs `envsubst`, which the self-hosted `thecluster` runner lacks.
- The `test` job installs each changed chart except `actions-runner`, `backstage`, `gha-runner-scale-set`, `gluetun` and `hercules-ci-agent`.
  A `ct list-changed` step gates kind creation, the Gateway API CRDs and `ct install`, so a PR that touches no installable chart never creates a cluster and the job still reports success.
  `filebrowser` provisions a PVC and relies on the kind cluster's default `standard` StorageClass; leaving `persistence.storageClassName` empty omits the field so the cluster default applies.
- `.github/workflows/pr-title.yml` fails a PR whose title is not a Conventional Commit.
  PRs land as squash merges, so the title becomes the subject on `main` and release-please parses it; a title without a type means no chart is bumped.
  Its `types` list is `changelog-sections` from `release-please-config.json` plus `deps` and `style`, which are accepted but produce no changelog entry.
  A type in `changelog-sections` has to be in the workflow's list too, or PRs using it fail the check.
  Renovate's own titles come from `semanticCommits: enabled` in `.github/renovate.json`.
- GitHub Action versions are pinned to commit SHAs and updated by Renovate; keep the `# vN` trailing comments when editing.

## Agent skills

### Issue tracker

Issues are tracked in this repo's GitHub Issues, through the `gh` CLI.
See `docs/agents/issue-tracker.md`.

### Triage labels

The five default triage labels, each named after its role: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`.
See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `CONTEXT.md` and `docs/adr/` at the repo root.
See `docs/agents/domain.md`.
