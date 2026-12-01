-- Add optional multi-teacher support to class_occurrences without breaking legacy staff_id logic.
-- Safe rollout order:
-- 1) Add column
-- 2) Backfill from existing staff_id
-- 3) Keep staff_id in place for compatibility

BEGIN;

ALTER TABLE class_occurrences
  ADD COLUMN IF NOT EXISTS staff_ids bigint[];

UPDATE class_occurrences
SET staff_ids = ARRAY[staff_id]::bigint[]
WHERE (staff_ids IS NULL OR cardinality(staff_ids) = 0)
  AND staff_id IS NOT NULL;

-- Keep values clean and non-null for future writes.
ALTER TABLE class_occurrences
  ALTER COLUMN staff_ids SET DEFAULT ARRAY[]::bigint[];

COMMIT;
