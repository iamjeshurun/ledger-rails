BEGIN;
CREATE TABLE feed_records(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 feed text NOT NULL CHECK(feed IN ('bank','processor')), external_id text NOT NULL,
 reference text NOT NULL, kind text NOT NULL CHECK(kind IN ('settlement','reversal')),
 amount_cents bigint NOT NULL CHECK(amount_cents>0), value_date date NOT NULL,
 reverses text, raw jsonb NOT NULL, UNIQUE(feed,external_id)
);
CREATE INDEX feed_reference ON feed_records(reference);
CREATE TABLE resolutions(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 reference text NOT NULL, outcome text NOT NULL CHECK(outcome IN ('posted','rejected')),
 operation_id uuid UNIQUE REFERENCES operations, reason text NOT NULL, actor text NOT NULL,
 CHECK ((outcome='posted')=(operation_id IS NOT NULL))
);
CREATE UNIQUE INDEX one_post_per_reference ON resolutions(reference) WHERE outcome='posted';
CREATE TABLE resolved_sources(
 feed_record_id bigint PRIMARY KEY REFERENCES feed_records,
 resolution_id bigint NOT NULL REFERENCES resolutions
);
CREATE INDEX resolution_sources ON resolved_sources(resolution_id);
CREATE TABLE close_reports(
 period date NOT NULL CHECK(extract(day from period)=1), version integer NOT NULL CHECK(version>0),
 supersedes integer, issued_at timestamptz NOT NULL DEFAULT now(), members uuid[] NOT NULL,
 body text NOT NULL, PRIMARY KEY(period,version),
 CHECK ((version=1 AND supersedes IS NULL) OR (version>1 AND supersedes IS NOT NULL AND supersedes=version-1)),
 FOREIGN KEY(period,supersedes) REFERENCES close_reports(period,version)
);
CREATE FUNCTION reject_history_edit() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'immutable history: %', TG_TABLE_NAME; END $$;
CREATE TRIGGER fixed_feed BEFORE UPDATE OR DELETE ON feed_records FOR EACH ROW EXECUTE FUNCTION reject_history_edit();
CREATE TRIGGER fixed_resolution BEFORE UPDATE OR DELETE ON resolutions FOR EACH ROW EXECUTE FUNCTION reject_history_edit();
CREATE TRIGGER fixed_source BEFORE UPDATE OR DELETE ON resolved_sources FOR EACH ROW EXECUTE FUNCTION reject_history_edit();
CREATE TRIGGER fixed_report BEFORE UPDATE OR DELETE ON close_reports FOR EACH ROW EXECUTE FUNCTION reject_history_edit();
COMMIT;
