-- Independent SQL check of the M3 fixture close (period 2026-10). Raises on any mismatch.
DO $$
DECLARE p bigint; v1 close_reports; v2 close_reports; delta jsonb; adj jsonb;
BEGIN
  SELECT id INTO p FROM periods WHERE starts_on='2026-10-01' AND status='closed';
  IF p IS NULL THEN RAISE EXCEPTION 'period 2026-10 not closed'; END IF;
  SELECT * INTO v1 FROM close_reports WHERE period_id=p AND version=1;
  SELECT * INTO v2 FROM close_reports WHERE period_id=p AND version=2;
  IF v2.supersedes_id IS DISTINCT FROM v1.id THEN RAISE EXCEPTION 'v2 must supersede v1'; END IF;
  IF (SELECT count(*) FROM close_reports WHERE period_id=p) <> 2 THEN RAISE EXCEPTION 'expected exactly two versions'; END IF;
  IF v1.body_sha256 <> encode(sha256(convert_to(v1.body_text,'UTF8')),'hex') THEN RAISE EXCEPTION 'v1 digest mismatch'; END IF;
  -- v1 membership is a subset of v2; every added operation is listed as an adjustment with a source.
  IF EXISTS (SELECT operation_id FROM close_report_members WHERE close_report_id=v1.id
             EXCEPT SELECT operation_id FROM close_report_members WHERE close_report_id=v2.id) THEN
    RAISE EXCEPTION 'v2 dropped a v1 member'; END IF;
  IF (SELECT array_agg(operation_id::text ORDER BY operation_id) FROM
        (SELECT operation_id FROM close_report_members WHERE close_report_id=v2.id
         EXCEPT SELECT operation_id FROM close_report_members WHERE close_report_id=v1.id) a)
     IS DISTINCT FROM
     (SELECT array_agg(x->>'operation_id' ORDER BY x->>'operation_id') FROM jsonb_array_elements(v2.body->'adjustments') x) THEN
    RAISE EXCEPTION 'adjustments differ from added membership'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(v2.body->'adjustments') x WHERE jsonb_array_length(x->'sources')=0) THEN
    RAISE EXCEPTION 'adjustment without a source event'; END IF;
  -- Each changed balance equals the sum of the adjustments' nets, recomputed from entries.
  FOR delta IN SELECT jsonb_build_object('account',k,'delta',(v->>'delta')::bigint) FROM jsonb_each(v2.body->'changes') AS c(k,v) LOOP
    IF (delta->>'delta')::bigint <> (SELECT coalesce(sum(CASE e.direction WHEN 'debit' THEN e.amount_cents ELSE -e.amount_cents END),0)
        FROM entries e WHERE e.account=delta->>'account' AND e.operation_id IN
          (SELECT (x->>'operation_id')::uuid FROM jsonb_array_elements(v2.body->'adjustments') x)) THEN
      RAISE EXCEPTION 'change in % not explained by adjustments', delta->>'account'; END IF;
  END LOOP;
  -- Issued history cannot be edited.
  BEGIN
    UPDATE close_reports SET body_text=body_text WHERE id=v1.id;
    RAISE EXCEPTION 'v1 was editable';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE 'immutable history%' THEN RAISE; END IF;
  END;
END $$;
