-- migration for deployments created before the full index set in
-- reports.sql; fresh storage does not need this file
--
-- ADD INDEX is metadata-only: it is fast and covers new parts from the
-- moment it runs. MATERIALIZE INDEX backfills existing parts as a
-- background mutation; on a large table it is heavy on I/O, so stagger
-- the calls if the cluster is busy.
--
-- check progress with:
--   SELECT * FROM system.mutations WHERE table = 'report_events' AND NOT is_done;

ALTER TABLE analytics.report_events ADD INDEX idx_reporting reporting_id TYPE bloom_filter GRANULARITY 4;
ALTER TABLE analytics.report_events ADD INDEX idx_head equip_head_id TYPE bloom_filter GRANULARITY 4;
ALTER TABLE analytics.report_events ADD INDEX idx_amulet equip_amulet_id TYPE bloom_filter GRANULARITY 4;
ALTER TABLE analytics.report_events ADD INDEX idx_torso equip_torso_id TYPE bloom_filter GRANULARITY 4;
ALTER TABLE analytics.report_events ADD INDEX idx_legs equip_legs_id TYPE bloom_filter GRANULARITY 4;
ALTER TABLE analytics.report_events ADD INDEX idx_boots equip_boots_id TYPE bloom_filter GRANULARITY 4;
ALTER TABLE analytics.report_events ADD INDEX idx_cape equip_cape_id TYPE bloom_filter GRANULARITY 4;
ALTER TABLE analytics.report_events ADD INDEX idx_hands equip_hands_id TYPE bloom_filter GRANULARITY 4;
ALTER TABLE analytics.report_events ADD INDEX idx_shield equip_shield_id TYPE bloom_filter GRANULARITY 4;
ALTER TABLE analytics.report_events ADD INDEX idx_region region_id TYPE bloom_filter GRANULARITY 4;

ALTER TABLE analytics.report_events MATERIALIZE INDEX idx_reporting;
ALTER TABLE analytics.report_events MATERIALIZE INDEX idx_head;
ALTER TABLE analytics.report_events MATERIALIZE INDEX idx_amulet;
ALTER TABLE analytics.report_events MATERIALIZE INDEX idx_torso;
ALTER TABLE analytics.report_events MATERIALIZE INDEX idx_legs;
ALTER TABLE analytics.report_events MATERIALIZE INDEX idx_boots;
ALTER TABLE analytics.report_events MATERIALIZE INDEX idx_cape;
ALTER TABLE analytics.report_events MATERIALIZE INDEX idx_hands;
ALTER TABLE analytics.report_events MATERIALIZE INDEX idx_shield;
ALTER TABLE analytics.report_events MATERIALIZE INDEX idx_region;
