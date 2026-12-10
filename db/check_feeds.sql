-- Independent SQL check of the fixture import (M2). Raises on any mismatch.
DO $$
DECLARE refs text[] := ARRAY['S-100','S-200','S-300','R-100'];
BEGIN
  IF (SELECT count(*) FROM feed_records WHERE reference=ANY(refs)) <> 9 THEN
    RAISE EXCEPTION 'expected 9 feed records'; END IF;
  IF (SELECT count(*) FROM feed_records f LEFT JOIN matches m ON m.feed_record_id=f.id WHERE m.id IS NULL) <> 0 THEN
    RAISE EXCEPTION 'unexplained feed records'; END IF;
  IF (SELECT array_agg(f.feed||'/'||f.external_id ORDER BY f.feed, f.external_id) FROM matches m JOIN feed_records f ON f.id=m.feed_record_id
      WHERE m.status='auto' AND f.reference=ANY(refs)) <> ARRAY['bank/B01','processor/P01'] THEN
    RAISE EXCEPTION 'expected exactly S-100 to auto-post'; END IF;
  IF (SELECT count(DISTINCT e.operation_id) || ':' || sum(CASE e.direction WHEN 'debit' THEN e.amount_cents ELSE -e.amount_cents END)
      || ':' || sum(e.amount_cents) FROM entries e
      WHERE e.operation_id IN (SELECT operation_id FROM matches m JOIN feed_records f ON f.id=m.feed_record_id WHERE m.status='auto' AND f.reference=ANY(refs)))
      <> '1:0:2500' THEN
    RAISE EXCEPTION 'expected one balanced 1250-cent operation'; END IF;
  IF (SELECT string_agg(f.reference||'='||m.reason, ',' ORDER BY f.reference, f.feed, f.external_id) FROM matches m JOIN feed_records f ON f.id=m.feed_record_id
      WHERE m.status='review' AND m.actor IS NULL AND f.reference=ANY(refs))
      <> 'R-100=reversal,R-100=reversal,S-200=duplicate,S-200=duplicate,S-200=duplicate,S-300=partial settlement,S-300=partial settlement' THEN
    RAISE EXCEPTION 'unexpected review queue'; END IF;
END $$;
