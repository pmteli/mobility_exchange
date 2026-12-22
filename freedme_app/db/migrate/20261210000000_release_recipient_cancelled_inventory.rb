class ReleaseRecipientCancelledInventory < ActiveRecord::Migration[8.0]
  def up
    execute <<~SQL
CREATE OR REPLACE FUNCTION freedme.guard_publication() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'freedme', 'pg_catalog'
    AS $$
DECLARE r listing_revisions; photo_count integer;
BEGIN
 IF NEW.status <> 'available' THEN RETURN NEW; END IF;
 SELECT * INTO r FROM listing_revisions WHERE id=NEW.approved_revision_id AND listing_id=NEW.id;
 IF NOT FOUND OR NEW.current_revision_id IS DISTINCT FROM NEW.approved_revision_id
   OR r.submitted_at IS NULL OR NOT r.free_item_affirmed OR NOT r.truthfulness_affirmed
   OR r.public_content_checked_at IS NULL OR NOT r.no_missing_parts_affirmed THEN
  RAISE EXCEPTION 'Available inventory requires a submitted screened revision';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM equipment_configurations c JOIN policy_versions p ON p.id=c.policy_id
   JOIN policy_versions g ON g.id=c.guidance_policy_id WHERE c.id=r.configuration_id AND c.allowed
   AND p.approved_at IS NOT NULL AND p.effective_at<=now() AND g.approved_at IS NOT NULL AND g.effective_at<=now()) THEN
  RAISE EXCEPTION 'Equipment configuration and guidance not approved';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM service_areas a JOIN policy_versions p ON p.id=a.policy_id WHERE a.id=r.service_area_id
   AND a.donor_eligible AND p.approved_at IS NOT NULL AND p.effective_at<=now()) THEN
  RAISE EXCEPTION 'Donor service area not approved';
 END IF;
 SELECT count(*) INTO photo_count FROM listing_photos WHERE revision_id=r.id AND state='approved';
 IF photo_count NOT BETWEEN 1 AND 5 OR EXISTS(SELECT 1 FROM listing_photos WHERE revision_id=r.id AND state<>'approved') THEN
  RAISE EXCEPTION 'One to five approved sanitized photos required';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM listing_reviews WHERE revision_id=r.id AND decision='approved' AND disclosures_checked AND recall_checked)
 OR NOT EXISTS(SELECT 1 FROM recall_reviews WHERE revision_id=r.id)
 OR EXISTS(SELECT 1 FROM recall_reviews WHERE revision_id=r.id AND result NOT IN ('no_match','resolved_under_policy')) THEN
  RAISE EXCEPTION 'Recorded disclosure and recall clearance required';
 END IF;
 IF EXISTS(SELECT 1 FROM restrictions WHERE released_at IS NULL AND (listing_id=NEW.id OR account_id=NEW.donor_id))
 OR NOT EXISTS(SELECT 1 FROM accounts WHERE id=NEW.donor_id AND status='active') THEN
  RAISE EXCEPTION 'Restricted item or owner cannot publish';
 END IF;
 IF EXISTS(SELECT 1 FROM exchanges WHERE listing_id=NEW.id AND state IN ('pending','offered','reserved','loaned')) THEN
  RAISE EXCEPTION 'Prior allocation must be closed before reopening';
 END IF;
 IF TG_OP='UPDATE' AND OLD.status IN ('reserved','loaned','unavailable','donated','withdrawn') THEN
  -- Recipient cancellation before handoff releases the current reservation (FR025 amendment).
  IF NEW.allocation_generation <= OLD.allocation_generation OR
    ((NEW.last_possession_confirmed_at IS NULL OR NEW.last_possession_confirmed_at <= OLD.updated_at)
     AND NOT (OLD.status='reserved' AND EXISTS (
       SELECT 1 FROM exchanges e JOIN exchange_events ev ON ev.exchange_id=e.id
       WHERE e.listing_id=NEW.id AND e.revision_id=NEW.approved_revision_id
         AND e.state='cancelled' AND e.closure_reason='cancel' AND e.closed_at>=OLD.updated_at
         AND ev.event_type='cancelled' AND ev.actor_id=e.requester_id
         AND NOT EXISTS (SELECT 1 FROM exchange_events handoff
           WHERE handoff.exchange_id=e.id AND handoff.event_type='handoff_confirmed')
     ))) THEN
   RAISE EXCEPTION 'Reopening requires fresh owner possession affirmation and link-generation increment';
  END IF;
 END IF;
 NEW.updated_at:=clock_timestamp();
 RETURN NEW;
END $$;
    SQL
  end

  def down
    execute <<~SQL
CREATE OR REPLACE FUNCTION freedme.guard_publication() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'freedme', 'pg_catalog'
    AS $$
DECLARE r listing_revisions; photo_count integer;
BEGIN
 IF NEW.status <> 'available' THEN RETURN NEW; END IF;
 SELECT * INTO r FROM listing_revisions WHERE id=NEW.approved_revision_id AND listing_id=NEW.id;
 IF NOT FOUND OR NEW.current_revision_id IS DISTINCT FROM NEW.approved_revision_id
   OR r.submitted_at IS NULL OR NOT r.free_item_affirmed OR NOT r.truthfulness_affirmed
   OR r.public_content_checked_at IS NULL OR NOT r.no_missing_parts_affirmed THEN
  RAISE EXCEPTION 'Available inventory requires a submitted screened revision';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM equipment_configurations c JOIN policy_versions p ON p.id=c.policy_id
   JOIN policy_versions g ON g.id=c.guidance_policy_id WHERE c.id=r.configuration_id AND c.allowed
   AND p.approved_at IS NOT NULL AND p.effective_at<=now() AND g.approved_at IS NOT NULL AND g.effective_at<=now()) THEN
  RAISE EXCEPTION 'Equipment configuration and guidance not approved';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM service_areas a JOIN policy_versions p ON p.id=a.policy_id WHERE a.id=r.service_area_id
   AND a.donor_eligible AND p.approved_at IS NOT NULL AND p.effective_at<=now()) THEN
  RAISE EXCEPTION 'Donor service area not approved';
 END IF;
 SELECT count(*) INTO photo_count FROM listing_photos WHERE revision_id=r.id AND state='approved';
 IF photo_count NOT BETWEEN 1 AND 5 OR EXISTS(SELECT 1 FROM listing_photos WHERE revision_id=r.id AND state<>'approved') THEN
  RAISE EXCEPTION 'One to five approved sanitized photos required';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM listing_reviews WHERE revision_id=r.id AND decision='approved' AND disclosures_checked AND recall_checked)
 OR NOT EXISTS(SELECT 1 FROM recall_reviews WHERE revision_id=r.id)
 OR EXISTS(SELECT 1 FROM recall_reviews WHERE revision_id=r.id AND result NOT IN ('no_match','resolved_under_policy')) THEN
  RAISE EXCEPTION 'Recorded disclosure and recall clearance required';
 END IF;
 IF EXISTS(SELECT 1 FROM restrictions WHERE released_at IS NULL AND (listing_id=NEW.id OR account_id=NEW.donor_id))
 OR NOT EXISTS(SELECT 1 FROM accounts WHERE id=NEW.donor_id AND status='active') THEN
  RAISE EXCEPTION 'Restricted item or owner cannot publish';
 END IF;
 IF EXISTS(SELECT 1 FROM exchanges WHERE listing_id=NEW.id AND state IN ('pending','offered','reserved','loaned')) THEN
  RAISE EXCEPTION 'Prior allocation must be closed before reopening';
 END IF;
 IF TG_OP='UPDATE' AND OLD.status IN ('reserved','loaned','unavailable','donated','withdrawn') THEN
  IF NEW.last_possession_confirmed_at IS NULL OR NEW.last_possession_confirmed_at <= OLD.updated_at
    OR NEW.allocation_generation <= OLD.allocation_generation THEN
   RAISE EXCEPTION 'Reopening requires fresh owner possession affirmation and link-generation increment';
  END IF;
 END IF;
 NEW.updated_at:=clock_timestamp();
 RETURN NEW;
END $$;
    SQL
  end
end
