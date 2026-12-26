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
- Ensure both namespaces exist. Run the following in Bash against the intended
  cluster. Use a new, nonempty writer password. If you already created the
  worker Secret, reuse its password here or rotate both copies together.

```bash
(
  set -euo pipefail
  read -rsp 'Report writer password: ' writer
  echo
  read -rp 'Bucket endpoint including bucket and trailing slash: ' endpoint
  read -rsp 'S3 access key: ' access
  echo
  read -rsp 'S3 secret key: ' secret
  echo
  : "${writer:?}" "${endpoint:?}" "${access:?}" "${secret:?}"

  apply_secret() {
    kubectl -n "$1" create secret generic "$2" --from-env-file=/dev/stdin \
      --dry-run=client -o yaml | kubectl -n "$1" apply --server-side -f -
  }
  printf 'CLICKHOUSE_S3_ENDPOINT=%s\nCLICKHOUSE_S3_ACCESS_KEY=%s\nCLICKHOUSE_S3_SECRET_KEY=%s\n' \
    "$endpoint" "$access" "$secret" | apply_secret database clickhouse-s3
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
The image restricts the default user to localhost. The separate `report_writer`
account has only INSERT on the report table. Check readiness and the schema
before [enabling the worker](../../worker-report-ch/README.md).

```bash
kubectl -n database rollout status statefulset/clickhouse
kubectl -n database exec clickhouse-0 -- clickhouse-client --query 'SHOW CREATE TABLE analytics.report_events'
kubectl -n database exec clickhouse-0 -- clickhouse-client --query 'SHOW GRANTS FOR report_writer'
```

The image, storage policy and report table follow the application repo's
`development/clickhouse/docker-compose.yml`, `storage.xml` and the report DDL
in `initdb/01_analytics.sql`. Only the report table is bootstrapped.
The entrypoint runs SQL on fresh storage. Plan explicit migrations for
existing data. Parts can move to S3 after one hour, or earlier for large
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
On a deployment with existing data, run
`database/clickhouse/migrations/001_report_events_skip_indexes.sql`
instead; it adds and materializes each new index. Fresh storage gets them
at creation from `reports.sql`. The application
repo keeps a matching dev DDL in `development/clickhouse/initdb/`.
