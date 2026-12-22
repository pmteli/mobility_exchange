class AllowUnrequestedListingDeletion < ActiveRecord::Migration[8.0]
  def up
    execute <<~SQL
CREATE OR REPLACE FUNCTION freedme.frozen_revision() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'freedme', 'pg_catalog'
    AS $$
BEGIN
 IF TG_OP='DELETE' AND EXISTS (
   SELECT 1 FROM listings l WHERE l.id=OLD.listing_id AND l.status='withdrawn'
     AND l.donor_id::text=current_setting('freedme.deleting_listing_owner', true)
     AND NOT EXISTS (SELECT 1 FROM exchanges e WHERE e.listing_id=l.id)
 ) THEN RETURN OLD; END IF;
 IF OLD.submitted_at IS NOT NULL THEN
  RAISE EXCEPTION 'Submitted revisions are immutable; create a new revision';
 END IF;
 RETURN CASE WHEN TG_OP='DELETE' THEN OLD ELSE NEW END;
END $$;
    SQL
  end
  def down
    execute <<~SQL
CREATE OR REPLACE FUNCTION freedme.frozen_revision() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'freedme', 'pg_catalog'
    AS $$
BEGIN
 IF OLD.submitted_at IS NOT NULL THEN
  RAISE EXCEPTION 'Submitted revisions are immutable; create a new revision';
 END IF;
 RETURN CASE WHEN TG_OP='DELETE' THEN OLD ELSE NEW END;
END $$;
    SQL
  end
end
