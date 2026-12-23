# ClickHouse report consumer

The application workflow builds a dedicated image from
`projects/worker_report_clickhouse`. The Deployment explicitly runs
`worker_report_clickhouse` and starts at zero replicas while
`quay.io/bot_detector/report-worker-ch:pending-first-release` is a placeholder.

The application consumes `reports.to_insert` as `report_clickhouse_worker`.
It commits offsets independently of the MySQL worker. With no committed
offsets it starts at the earliest retained records, so plan for initial lag
and catch-up traffic. A restart after an insert but before an offset commit
can replay a batch.

## First rollout

1. Merge these manifests into the Kubernetes repo's `develop` branch with
   zero replicas. The application workflow checks the command in
   `worker-report-ch/deployment.yaml` on that branch before building.
2. Confirm the production ClickHouse HTTP endpoint and provision
   `analytics.report_events` with the application schema. Grant the configured
   user (`default` unless changed in the Deployment) INSERT access. Verify
   network access from `bd-prd` to ClickHouse and Kafka, including permission
   to read the topic and join the group. Configure any object storage on
   ClickHouse itself. The worker needs no S3 credentials.
3. No production ClickHouse URL or matching Secret is defined in this repo.
   Create Secret `worker-report-ch` in `bd-prd` using the
   [repository secret instructions](../README.md#secrets). Set
   `CLICKHOUSE_URL` to the full HTTP(S) base URL with scheme and HTTP port,
   without embedded credentials, and `CLICKHOUSE_PASSWORD` to the user's
   password. Keep plaintext out of Git.
4. Once the application changes are on `develop`, dispatch
   `worker_report_ch.yml` there with **deploy to prd**. Merge the resulting
   image PR into Kubernetes `develop`. Confirm the first container now uses
   the published SHA tag in place of `pending-first-release` and still runs
   `worker_report_clickhouse`. The workflow updates only the image.
5. Register [the Argo CD Application](../argocd-apps/worker-report-ch.yaml)
   if needed and confirm HEAD tracks `develop`. Set `spec.replicas` to 1
   in Git and sync. Check pod logs, the Prometheus target (`/` on port
   8000), group lag and new rows in `analytics.report_events`. To pause
   consumption, revert replicas to 0 in Git so Argo CD honors the change.
