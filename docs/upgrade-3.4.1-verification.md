# Airflow 3.3.1 -> 3.4.1 upgrade verification (Helm chart 1.22.0)

Verified 2026-12-18 on a local `kind` cluster.

## Conclusion

An image-only upgrade works: Helm chart 1.22.0 and `chart/values.yaml` stay
unchanged, and only the base image moves from `apache/airflow:3.3.1` to
`apache/airflow:3.4.1`. An in-place upgrade of this platform passed every
check below.

- Chart 1.22.0 is the latest chart release (`appVersion` 3.2.2); there is no
  newer chart to move to.
- The chart only gates on `<3.0.0` / `>=3.0.0`, so 3.3.1 and 3.4.1 render the
  same Kubernetes manifests.
- 3.4.1 (released 2026-12-11) is the latest Airflow release.
- Rollback is NOT an image swap: back up the metadata DB before upgrading.

## Method

The full stack (Keycloak SSO, Vault, MinIO remote logging, Postgres primary +
2 replicas, `CeleryExecutor,KubernetesExecutor`) was run from a copy of this
repo with `make up` / `make deploy`.

1. `make up` on 3.3.1 (`isliao613/airflow:3.3.1-hardened.1`).
2. Trigger all 11 DAGs; record each run's state, the 24 XCom rows and the
   alembic revision `d2f4e1b3c5a7`.
3. Change three lines and run `make deploy`:
    - `Dockerfile`: `FROM apache/airflow:3.4.1`
    - `Makefile`: `AIRFLOW_VERSION := 3.4.1`
    - `Makefile`: `IMAGE_TAG := 3.4.1-hardened.1`
4. Check migrations, component versions, old XCom, DAG re-runs, SSO and team
   isolation, and remote logs.

## Results

| Check | Result | Evidence |
| --- | --- | --- |
| `Dockerfile` builds on 3.4.1 | Pass | The DHI / Debian 13 base still has `apt-get`; `socat` 1.8.0.3 installs; `pip check` clean |
| `make test` (DAG unit tests) | Pass | All pass; the 2 skips are version-independent |
| DB migration | Pass | `db migrate` + `fab-db migrate` succeed; alembic `d2f4e1b3c5a7` -> `b4f1a7d2c903`; `check-migrations` clean |
| Component versions | Pass | api-server, scheduler, dag-processor, triggerer and the 3 worker sets all on 3.4.1, 0 restarts |
| Pre-upgrade XCom | Pass | Old table renamed to `xcom_v1`, new rows go to `xcom_v2`; pre-upgrade values still readable |
| DAG re-runs (11) | Pass | 9 succeed; `always_fails` and `hello_kubernetes` fail exactly as before the upgrade |
| DAG import errors | Pass | None |
| Metadata DB driver | Pass | Switched automatically to `postgresql+psycopg` (psycopg3) |
| Keycloak SSO + team isolation | Pass | alice signs in and sees only `team_a_pipeline`; `team_b_pipeline` returns 403 |
| Remote logs (MinIO) | Pass | Post-upgrade task logs read back from `s3://airflow-logs` |

## Production notes

Rollback matters most: the upgrade changes the DB schema, so going back needs
`airflow db downgrade`, not just the old image.

| Item | Effect | Action |
| --- | --- | --- |
| Rollback | 3.4.0 moves XCom into `xcom_v2`; a downgrade copies rows back and is slow with many XComs | Back up the metadata DB first |
| psycopg3 is the default driver | No PgBouncer here, so no effect | None |
| Second (async) pool in the api-server | Each api-server worker can open up to twice as many connections | Check `max_connections = 500` still covers it |
| New `Dag Bundles` permission | Op and Admin only by default; team users get 403 on `/dagBundles` (tested) | Expected; add it to `chart/files/roles/*.json` if a team needs it |
| HITL read endpoints | Also need Task Instance read | Team roles already have it |
| `airflowctl connections test` | airflowctl 0.1.6 gets 422 from 3.4.1 | Use the UI or REST API until a fixed airflowctl ships |
| Python 3.10 dropped | The image runs Python 3.13, unaffected | Constraints now point at `constraints-3.13.txt` |
| Debian 13 package renames | e.g. `libssl3` -> `libssl3t64` | Use the new names when adding apt packages |

Source: [Airflow 3.4.1 release notes](https://raw.githubusercontent.com/apache/airflow/3.4.1/RELEASE_NOTES.rst).

## Pre-existing issues (not caused by the upgrade)

Both already occur on 3.3.1 and are unchanged by the upgrade.

| Issue | Cause | Effect |
| --- | --- | --- |
| MinIO images cannot be pulled | `minio/minio` and `minio/mc` are no longer available from Docker Hub or quay.io | `make up` stops at the `minio` step; the test temporarily used `bitnamilegacy/minio:2025.4.22` |
| `hello_kubernetes` fails | With `workers.celery.enableDefault: false`, chart 1.22.0 does not create the `airflow-worker` ServiceAccount, but the KubernetesExecutor pod still references it | Every `executor="KubernetesExecutor"` task fails with 403 Forbidden |

## Next steps

Whether 3.4.1 fixes the targeted CVE is not yet confirmed: no CVE ID was
given and no scan was run.

- [ ] Run Trivy against `isliao613/airflow:3.4.1-hardened.1` and confirm the target CVE is gone
- [ ] Back up the metadata DB before upgrading any real environment
- [ ] Fix the MinIO image source and the `airflow-worker` ServiceAccount
- [ ] Decide whether to move the `compose/` stack to 3.4.1 as well (not verified here)
