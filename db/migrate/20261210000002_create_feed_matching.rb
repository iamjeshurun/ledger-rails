class CreateFeedMatching < ActiveRecord::Migration[8.0]
  # M2: imported settlement feed records and one match decision per record.
  # Feed records are append-only. A match is immutable except for one reviewer decision on a queued row.
  def up
    execute <<~SQL
      CREATE TABLE feed_records(
       id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
       feed text NOT NULL CHECK(feed IN ('bank','processor')),
       external_id text NOT NULL CHECK(external_id<>''),
       reference text NOT NULL CHECK(reference<>''),
       kind text NOT NULL CHECK(kind IN ('settlement','reversal')),
       amount_cents bigint NOT NULL CHECK(amount_cents>0),
       value_date date NOT NULL,
       reverses text CHECK(reverses<>''),
       raw jsonb NOT NULL,
       imported_at timestamptz NOT NULL DEFAULT clock_timestamp(),
       UNIQUE(feed,external_id),
       CHECK((kind='reversal')=(reverses IS NOT NULL))
      );
      CREATE INDEX feed_records_reference ON feed_records(reference);

      CREATE TABLE matches(
       id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
       feed_record_id bigint NOT NULL UNIQUE REFERENCES feed_records,
       operation_id uuid REFERENCES operations,
       status text NOT NULL CHECK(status IN ('auto','review','rejected')),
       reason text NOT NULL CHECK(reason<>''),
       actor text CHECK(actor<>''), note text CHECK(note<>''), decided_at timestamptz,
       created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
       CHECK(status<>'auto' OR (operation_id IS NOT NULL AND actor IS NULL)),
       CHECK(status<>'rejected' OR (operation_id IS NULL AND actor IS NOT NULL)),
       CHECK(status<>'review' OR (operation_id IS NULL)=(actor IS NULL)),
       CHECK((actor IS NULL)=(decided_at IS NULL) AND (actor IS NULL)=(note IS NULL))
      );
      CREATE INDEX matches_operation ON matches(operation_id);

      CREATE FUNCTION append_only() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN RAISE EXCEPTION 'immutable history: %', TG_TABLE_NAME; END $$;
      CREATE TRIGGER fixed_feed_records BEFORE UPDATE OR DELETE ON feed_records
        FOR EACH ROW EXECUTE FUNCTION append_only();

      CREATE FUNCTION decide_once() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
       IF TG_OP='DELETE' OR OLD.status<>'review' OR OLD.actor IS NOT NULL OR NEW.actor IS NULL
          OR NEW.status NOT IN ('review','rejected')
          OR (to_jsonb(OLD)-'{status,operation_id,actor,note,decided_at}'::text[])
             <> (to_jsonb(NEW)-'{status,operation_id,actor,note,decided_at}'::text[])
       THEN RAISE EXCEPTION 'immutable match decision'; END IF;
       RETURN NEW;
      END $$;
      CREATE TRIGGER one_decision BEFORE UPDATE OR DELETE ON matches
        FOR EACH ROW EXECUTE FUNCTION decide_once();
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
