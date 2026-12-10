DO $$
DECLARE op uuid := '17c84181-ff3c-4bff-b1da-b868029b318e';
BEGIN
  IF (SELECT count(*) FROM entries WHERE operation_id=op) <> 2 THEN
    RAISE EXCEPTION 'Expected shared fixture with two entries';
  END IF;
  BEGIN
    INSERT INTO entries(operation_id,account,direction,amount_cents) VALUES
      (op,'CASH','debit',3),(op,'CLEARING','credit',3);
    RAISE EXCEPTION 'Late append succeeded';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'operation sealed' THEN RAISE; END IF;
  END;
  BEGIN
    op := gen_random_uuid();
    INSERT INTO operations(operation_id,currency,effective_date,request_digest)
      VALUES(op,'USD',current_date,'fixture');
    INSERT INTO entries(operation_id,account,direction,amount_cents) VALUES
      (op,'CASH','debit',10),(op,'CLEARING','credit',9);
    UPDATE operations SET sealed=true WHERE operation_id=op;
    SET CONSTRAINTS ALL IMMEDIATE;
    RAISE EXCEPTION 'Unbalanced posting succeeded';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'unbalanced or unsealed posting' THEN RAISE; END IF;
  END;
END $$;
