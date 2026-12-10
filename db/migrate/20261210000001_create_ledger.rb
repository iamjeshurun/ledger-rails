class CreateLedger < ActiveRecord::Migration[8.0]
  # Same DDL as the Day 2 db/schema.sql, including every constraint and trigger.
  def up
    execute <<~SQL
      CREATE TABLE accounts(code text PRIMARY KEY);
      INSERT INTO accounts VALUES ('CASH'), ('CLEARING');
      CREATE TABLE operations(
       operation_id uuid PRIMARY KEY, currency text NOT NULL CHECK(currency='USD'),
       effective_date date NOT NULL, request_digest text NOT NULL,
       ledger_seq bigint GENERATED ALWAYS AS IDENTITY UNIQUE, sealed boolean NOT NULL DEFAULT false
      );
      CREATE TABLE entries(
       id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
       operation_id uuid NOT NULL REFERENCES operations, account text NOT NULL REFERENCES accounts,
       direction text NOT NULL CHECK(direction IN ('debit','credit')), amount_cents bigint NOT NULL CHECK(amount_cents>0)
      );
      CREATE INDEX ON entries(operation_id);
      CREATE FUNCTION protect_entry() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
       IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'immutable entry'; END IF;
       IF (SELECT sealed FROM operations WHERE operation_id=NEW.operation_id FOR UPDATE) THEN
        RAISE EXCEPTION 'operation sealed';
       END IF;
       RETURN NEW;
      END $$;
      CREATE TRIGGER immutable_entries BEFORE INSERT OR UPDATE OR DELETE ON entries FOR EACH ROW EXECUTE FUNCTION protect_entry();
      CREATE FUNCTION seal_only() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
       IF TG_OP='DELETE' OR OLD.sealed OR NOT NEW.sealed OR
          (to_jsonb(OLD)-'sealed') <> (to_jsonb(NEW)-'sealed') THEN RAISE EXCEPTION 'immutable operation'; END IF;
       RETURN NEW;
      END $$;
      CREATE TRIGGER protect_operation BEFORE UPDATE OR DELETE ON operations FOR EACH ROW EXECUTE FUNCTION seal_only();
      CREATE FUNCTION verify_posting() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
       IF NOT (SELECT sealed FROM operations WHERE operation_id=NEW.operation_id)
       OR (SELECT count(*)<2 OR sum(CASE WHEN direction='debit' THEN amount_cents::numeric ELSE -amount_cents::numeric END)<>0
           FROM entries WHERE operation_id=NEW.operation_id) THEN RAISE EXCEPTION 'unbalanced or unsealed posting'; END IF;
       RETURN NULL;
      END $$;
      CREATE CONSTRAINT TRIGGER balanced AFTER INSERT ON operations DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION verify_posting();
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
