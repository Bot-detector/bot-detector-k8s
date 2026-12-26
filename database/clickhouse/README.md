# ClickHouse for report ingestion

The [Argo CD Application](../../argocd-apps/clickhouse.yaml) renders this
directory with Kustomize. It runs one ClickHouse server in `database` and
provides HTTP at `http://clickhouse.database.svc:8123`. Keep traffic on a
trusted cluster network. The worker sends credentials over plain HTTP.

## Before syncing

- Confirm the `zfs` StorageClass can dynamically provision a 50 GiB
  ReadWriteOnce claim and the node has room for 1 CPU and 4 GiB RAM requested.
  These are starting sizes. Monitor usage during Kafka catch-up.
- Prepare a dedicated, existing bucket with list, read, write and delete
  permissions. Use a unique bucket or prefix for this server. Keep the
  retained PVC and bucket together. The PVC holds hot parts, the 10 GiB
  cache and metadata needed to locate S3 objects. Back up both tiers.
  This single instance has no failover. Do not increase its replica count.
## Create the database accounts

| Account | Environment variables in the ClickHouse pod | Access |
|---|---|---|
| `default` | `CLICKHOUSE_PASSWORD` from `database/clickhouse-admin`, `CLICKHOUSE_DEFAULT_ACCESS_MANAGEMENT=1` | Database administration |
| `report_writer` | `REPORT_WRITER_PASSWORD` from `database/worker-report-ch` | INSERT on `analytics.report_events` |

The container entrypoint configures the `default` database account with the
Secret password on startup. Unlike the image's passwordless default, it stays
reachable on the cluster network, so keep that network trusted. The mounted
`writer.xml` creates `report_writer` from its environment variable.
The worker Deployment sets `CLICKHOUSE_USER=report_writer` and reads the
same password from `bd-prd/worker-report-ch`.

Ensure both namespaces exist and select the intended cluster context. Run
this block in Bash. Choose separate nonempty passwords. If the worker Secret
already exists, reuse its password or rotate both copies together.

```bash
(
  set -euo pipefail
  read -rsp 'ClickHouse admin password: ' admin
  echo
  read -rsp 'Report writer password: ' writer
  echo
  read -rp 'Bucket endpoint including bucket and trailing slash: ' endpoint
  read -rsp 'S3 access key: ' access
  echo
  read -rsp 'S3 secret key: ' secret
  echo
  : "${admin:?}" "${writer:?}" "${endpoint:?}" "${access:?}" "${secret:?}"

  apply_secret() {
    kubectl -n "$1" create secret generic "$2" --from-env-file=/dev/stdin \
      --dry-run=client -o yaml | kubectl -n "$1" apply --server-side -f -
  }
  printf 'CLICKHOUSE_S3_ENDPOINT=%s\nCLICKHOUSE_S3_ACCESS_KEY=%s\nCLICKHOUSE_S3_SECRET_KEY=%s\n' \
    "$endpoint" "$access" "$secret" | apply_secret database clickhouse-s3
  printf 'CLICKHOUSE_PASSWORD=%s\n' "$admin" | apply_secret database clickhouse-admin
  printf 'CLICKHOUSE_PASSWORD=%s\n' "$writer" | apply_secret database worker-report-ch
  printf 'CLICKHOUSE_PASSWORD=%s\nCLICKHOUSE_URL=http://clickhouse.database.svc:8123\n' \
    "$writer" | apply_secret bd-prd worker-report-ch
)
```

For Hetzner, the endpoint format is
`https://<region>.your-objectstorage.com/<bucket>/`. Restart affected pods
after rotating Secrets because they load credentials from environment variables.

## Bootstrap and verification

Register the database Application after provisioning storage and credentials.
Kustomize mounts `reports.sql` at `/docker-entrypoint-initdb.d/reports.sql`.
On a fresh PVC, the image entrypoint creates `analytics.report_events` with
the SSD-to-S3 policy. The reports worker needs this table. The application
repo also ships optional highscore, heatmap and equipment SQL for local use.

Run these checks before [enabling the worker](../../worker-report-ch/README.md).

```bash
kubectl -n database rollout status statefulset/clickhouse
kubectl -n database exec clickhouse-0 -- sh -ec '
  clickhouse-client --host 127.0.0.1 --user default \
    --password "$CLICKHOUSE_PASSWORD" --multiquery --query "
      SHOW CREATE TABLE analytics.report_events;
      SHOW GRANTS FOR report_writer;
    "
'
```

The account configuration loads on each startup. The schema init normally
runs only on fresh storage. If an existing PVC has no reports table, apply
the same idempotent SQL explicitly from the Kubernetes repository root.

```bash
kubectl -n database exec -i clickhouse-0 -- sh -ec '
  exec clickhouse-client --host 127.0.0.1 --user default \
    --password "$CLICKHOUSE_PASSWORD" --multiquery
' < database/clickhouse/reports.sql
```

Existing tables keep their schema when that SQL runs. If a PVC was initialized
with the older `plane` column, confirm it matches `z` before dropping the
duplicate with `ALTER TABLE analytics.report_events DROP COLUMN IF EXISTS plane`
as the admin user.

The report DDL follows `_infra/_clickhouse/initdb/01_analytics.sql` in the
application repo. Parts can move to S3 after one hour, or earlier for large
parts. The table deletes reports after 90 days based on event time.

## Index strategy

Bloom-filter skip indexes cover equality lookups on `reported_id`,
`reporting_id`, `region_id` and every equipment slot. They prune granules
for raw point queries and for aggregations that carry those filters;
unfiltered `GROUP BY` rollups gain nothing from them. For `region_id` the
index only matters on region-only lookups without a time bound;
time-scoped heatmaps and drill-downs prune through the primary key, since
`region_id` is the second ORDER BY column. There is no minmax on
`equip_ge_value` because minmax indexes do not support `Nullable`
columns; drop the Nullable first if range filters on GE value matter.
On a deployment with existing data, materialize the new indexes with
`ALTER TABLE analytics.report_events MATERIALIZE INDEX` per added index;
fresh storage gets them at creation from `reports.sql`. The application
repo keeps a matching dev DDL in `development/clickhouse/initdb/`.
