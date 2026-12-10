class CreatePeriodClose < ActiveRecord::Migration[8.0]
  # M3: periods, issued close reports and their exact membership. Issued history is immutable;
  # a revision is a new version that supersedes the previous one.
  def up
    execute <<~SQL
      CREATE TABLE periods(
       id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
       starts_on date NOT NULL UNIQUE, ends_on date NOT NULL,
       status text NOT NULL DEFAULT 'open' CHECK(status IN ('open','closing','closed')),
       CHECK(ends_on >= starts_on)
      );
      CREATE FUNCTION period_forward_only() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
       IF TG_OP='DELETE' OR NEW.starts_on<>OLD.starts_on OR NEW.ends_on<>OLD.ends_on
          OR array_position(ARRAY['open','closing','closed'], NEW.status) < array_position(ARRAY['open','closing','closed'], OLD.status)
       THEN RAISE EXCEPTION 'period can only move forward'; END IF;
       RETURN NEW;
      END $$;
      CREATE TRIGGER forward_only BEFORE UPDATE OR DELETE ON periods FOR EACH ROW EXECUTE FUNCTION period_forward_only();

      CREATE TABLE close_reports(
       id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
       period_id bigint NOT NULL REFERENCES periods,
       version integer NOT NULL CHECK(version > 0),
       supersedes_id bigint UNIQUE REFERENCES close_reports,
       issued_at timestamptz NOT NULL DEFAULT clock_timestamp(),
       body jsonb NOT NULL,
       body_text text NOT NULL,
       body_sha256 text NOT NULL, -- set by the insert trigger from body_text
       UNIQUE(period_id, version),
       CHECK((version = 1) = (supersedes_id IS NULL))
      );
      CREATE FUNCTION check_supersedes() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
       IF NEW.supersedes_id IS NOT NULL AND NOT EXISTS (
          SELECT 1 FROM close_reports p WHERE p.id=NEW.supersedes_id AND p.period_id=NEW.period_id AND p.version=NEW.version-1)
       THEN RAISE EXCEPTION 'a revision must supersede the previous version of the same period'; END IF;
       IF NEW.body_text::jsonb <> NEW.body THEN RAISE EXCEPTION 'body and body_text differ'; END IF;
       NEW.body_sha256 := encode(sha256(convert_to(NEW.body_text,'UTF8')),'hex');
       RETURN NEW;
      END $$;
      CREATE TRIGGER supersedes_previous BEFORE INSERT ON close_reports FOR EACH ROW EXECUTE FUNCTION check_supersedes();

      CREATE TABLE close_report_members(
       close_report_id bigint NOT NULL REFERENCES close_reports,
       operation_id uuid NOT NULL REFERENCES operations,
       PRIMARY KEY(close_report_id, operation_id)
      );

      CREATE TRIGGER fixed_close_reports BEFORE UPDATE OR DELETE ON close_reports FOR EACH ROW EXECUTE FUNCTION append_only();
      CREATE TRIGGER fixed_close_members BEFORE UPDATE OR DELETE ON close_report_members FOR EACH ROW EXECUTE FUNCTION append_only();
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
