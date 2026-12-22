class AddReadyForPickupState < ActiveRecord::Migration[8.0]
  # FR010/FR042: accepted pickup arrangements stay active in their own state.
  def up
    execute <<~SQL
ALTER TABLE freedme.exchanges DROP CONSTRAINT exchanges_state_check;
ALTER TABLE freedme.exchanges ADD CONSTRAINT exchanges_state_check CHECK ((state = ANY (ARRAY['pending'::text, 'offered'::text, 'reserved'::text, 'ready_for_pickup'::text, 'loaned'::text, 'completed'::text, 'declined'::text, 'expired'::text, 'cancelled'::text, 'closed_unavailable'::text])));
ALTER TABLE freedme.exchanges DROP CONSTRAINT exchanges_check5;
ALTER TABLE freedme.exchanges ADD CONSTRAINT exchanges_check5 CHECK (((state <> ALL (ARRAY['offered'::text, 'reserved'::text, 'ready_for_pickup'::text, 'loaned'::text, 'completed'::text])) OR (offered_at IS NOT NULL)));
ALTER TABLE freedme.exchanges DROP CONSTRAINT exchanges_check7;
ALTER TABLE freedme.exchanges ADD CONSTRAINT exchanges_check7 CHECK (((state <> ALL (ARRAY['reserved'::text, 'ready_for_pickup'::text, 'loaned'::text, 'completed'::text])) OR (reserved_at IS NOT NULL)));
CREATE OR REPLACE FUNCTION freedme.guard_exchange() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'freedme', 'pg_catalog'
    AS $$
DECLARE l listings; r listing_revisions;
BEGIN
 -- All competing allocations serialize on the item, in addition to the partial unique index.
 SELECT * INTO l FROM listings WHERE id=NEW.listing_id FOR UPDATE;
 SELECT * INTO r FROM listing_revisions WHERE id=NEW.revision_id;
 IF TG_OP='INSERT' THEN
  IF NEW.state<>'pending' OR l.status<>'available' OR l.approved_revision_id IS DISTINCT FROM NEW.revision_id THEN
   RAISE EXCEPTION 'New requests require available approved inventory and pending state';
  END IF;
  IF l.availability_valid_until IS NULL OR l.availability_valid_until<=now() THEN
   RAISE EXCEPTION 'Availability must be fresh under an approved renewal policy';
  END IF;
 ELSE
  IF (NEW.listing_id,NEW.donor_id,NEW.requester_id,NEW.revision_id,NEW.representation_id,NEW.requested_at,NEW.idempotency_key)
    IS DISTINCT FROM (OLD.listing_id,OLD.donor_id,OLD.requester_id,OLD.revision_id,OLD.representation_id,OLD.requested_at,OLD.idempotency_key) THEN
   RAISE EXCEPTION 'Exchange identity and requested revision are immutable';
  END IF;
  IF NEW.state IS DISTINCT FROM OLD.state AND NOT (
   (OLD.state='pending' AND NEW.state IN ('offered','declined','expired','cancelled','closed_unavailable')) OR
   (OLD.state='offered' AND NEW.state IN ('reserved','expired','cancelled','closed_unavailable')) OR
   (OLD.state='reserved' AND NEW.state IN ('ready_for_pickup','cancelled','closed_unavailable')) OR
   (OLD.state='ready_for_pickup' AND NEW.state IN ('loaned','completed','cancelled','closed_unavailable')) OR
   (OLD.state='loaned' AND NEW.state IN ('completed','closed_unavailable'))
  ) THEN RAISE EXCEPTION 'Invalid exchange transition: % to %',OLD.state,NEW.state; END IF;
  IF NEW.state='offered' AND OLD.state='pending' AND now()>=OLD.pending_expires_at THEN
   RAISE EXCEPTION 'Pending request expired';
  END IF;
  IF NEW.state='reserved' AND OLD.state='offered' AND now()>=OLD.offer_expires_at THEN
   RAISE EXCEPTION 'Offer expired';
  END IF;
 END IF;
 IF NEW.state IN ('pending','offered','reserved','ready_for_pickup','loaned') THEN
  IF EXISTS(SELECT 1 FROM restrictions WHERE released_at IS NULL AND (listing_id=l.id OR account_id IN (NEW.donor_id,NEW.requester_id)))
    OR EXISTS(SELECT 1 FROM accounts WHERE id IN (NEW.donor_id,NEW.requester_id) AND status<>'active') THEN
   -- Holds can be imposed after allocation; closure remains possible.
   RAISE EXCEPTION 'Account or listing restriction blocks allocation progression';
  END IF;
 END IF;
 IF NEW.state='ready_for_pickup' AND NOT EXISTS (
   SELECT 1 FROM handoff_acceptances ha JOIN handoff_proposals hp ON hp.id=ha.proposal_id
   WHERE ha.exchange_id=NEW.id AND hp.revision=(SELECT max(revision) FROM handoff_proposals WHERE exchange_id=NEW.id)
 ) THEN RAISE EXCEPTION 'Ready for pickup requires an accepted current arrangement'; END IF;
 IF r.offer_kind='gift' AND (NEW.requested_loan_days IS NOT NULL OR NEW.state='loaned') THEN
  RAISE EXCEPTION 'Gifts do not carry loan periods or loaned state';
 ELSIF r.offer_kind='loan' THEN
  IF NEW.proposed_end_date IS NULL OR NEW.proposed_start_date IS NULL OR NEW.proposed_end_date>r.loan_until THEN
   RAISE EXCEPTION 'Requested calendar dates missing or beyond Loan Until';
  END IF;
  IF TG_OP='INSERT' AND NOT EXISTS(SELECT 1 FROM pilot_controls c JOIN policy_versions p ON p.id=c.loan_policy_id
    WHERE c.loans_enabled AND p.approved_at IS NOT NULL AND p.effective_at<=now()) THEN
   RAISE EXCEPTION 'Loans are disabled pending approved controls';
  END IF;
 END IF;
 RETURN NEW;
END $$;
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
 IF EXISTS(SELECT 1 FROM exchanges WHERE listing_id=NEW.id AND state IN ('pending','offered','reserved','ready_for_pickup','loaned')) THEN
  RAISE EXCEPTION 'Prior allocation must be closed before reopening';
 END IF;
 IF TG_OP='UPDATE' AND OLD.status IN ('reserved','loaned','unavailable','donated','withdrawn') THEN
  -- Recipient cancellation before handoff releases the current reservation (FR025 amendment).
  IF NEW.allocation_generation <= OLD.allocation_generation OR
    ((NEW.last_possession_confirmed_at IS NULL OR NEW.last_possession_confirmed_at <= OLD.updated_at)
     AND NOT (OLD.status='reserved' AND EXISTS (
       SELECT 1 FROM exchanges e JOIN exchange_events ev ON ev.exchange_id=e.id
       WHERE e.listing_id=NEW.id AND e.revision_id=NEW.approved_revision_id
         AND e.state='cancelled' AND e.closure_reason IN ('cancel','revoke') AND e.closed_at>=OLD.updated_at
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
CREATE OR REPLACE FUNCTION freedme.guard_transfer_event() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'freedme', 'pg_catalog'
    AS $$
DECLARE ex exchanges;
BEGIN
 SELECT * INTO ex FROM exchanges WHERE id=NEW.exchange_id FOR UPDATE;
 IF NEW.event_type='handoff_confirmed' THEN
  IF NEW.actor_id IS NULL OR NEW.actor_id NOT IN(ex.donor_id,ex.requester_id) OR ex.state NOT IN('reserved','ready_for_pickup','loaned','completed')
  THEN RAISE EXCEPTION 'Only a participant may confirm a reserved handoff'; END IF;
 ELSIF NEW.event_type='return_confirmed' THEN
  IF (NEW.actor_id IS NULL OR NEW.actor_id NOT IN(ex.donor_id,ex.requester_id)) OR ex.state NOT IN('loaned','completed')
  THEN RAISE EXCEPTION 'Only an authorized participant may confirm loan return'; END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE FUNCTION freedme.read_donor_identity(actor uuid, requested_exchange uuid) RETURNS TABLE(field_name text, value_ciphertext bytea, key_version text)
    LANGUAGE plpgsql
    SET search_path TO 'freedme', 'pg_catalog'
    AS $$
DECLARE selected_grant disclosure_grants; permitted boolean;
BEGIN
 SELECT g.* INTO selected_grant FROM disclosure_grants g
 JOIN exchanges e ON e.id=g.exchange_id JOIN identity_evidence v ON v.id=g.evidence_id
 WHERE e.id=requested_exchange AND e.donor_id=actor AND g.donor_id=actor
 AND g.consented_by=e.requester_id AND v.submitted_by=e.requester_id
 AND e.state IN('pending','offered','reserved','ready_for_pickup','loaned') AND e.paused_reason IS NULL
 AND g.revoked_at IS NULL AND g.expires_at>now() AND v.review_state='approved' AND v.valid_until>now()
 ORDER BY g.granted_at DESC,g.id DESC LIMIT 1;
 permitted:=FOUND;
 INSERT INTO sensitive_access_events(actor_id,grant_id,evidence_id,purpose,allowed,field_names)
 VALUES(actor,selected_grant.id,selected_grant.evidence_id,'donor_request_review',permitted,
 CASE WHEN permitted THEN ARRAY['first_name','last_name','zip_code']::text[] ELSE '{}'::text[] END);
 IF NOT permitted THEN RETURN; END IF;
 RETURN QUERY SELECT bf.field_name,bf.value_ciphertext,bf.key_version FROM borrower_fields bf
 WHERE bf.evidence_id=selected_grant.evidence_id
 AND bf.field_name IN('first_name','last_name','zip_code') AND bf.field_name=ANY(selected_grant.allowed_fields)
 AND bf.source='document' AND bf.verification='reviewed_against_evidence';
END $$;
CREATE OR REPLACE FUNCTION freedme.validate_verified_request() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'freedme', 'pg_catalog'
    AS $$
DECLARE e exchanges;
BEGIN
 -- Retention cleanup does not create or renew a request or disclose identity.
 -- It must still complete after evidence expires or a moderator revokes it.
 IF TG_OP='UPDATE' AND
   (to_jsonb(NEW) - ARRAY['retention_ended_at','retention_end_reason','updated_at']) =
   (to_jsonb(OLD) - ARRAY['retention_ended_at','retention_end_reason','updated_at']) THEN
   RETURN NULL;
 END IF;
 SELECT * INTO e FROM exchanges WHERE id=NEW.id;
 IF e.state NOT IN ('pending','offered','reserved','ready_for_pickup') THEN RETURN NULL; END IF;
 IF NOT EXISTS(SELECT 1 FROM disclosure_grants g JOIN identity_evidence v ON v.id=g.evidence_id
  JOIN policy_versions p ON p.id=g.consent_policy_id
  WHERE g.exchange_id=e.id AND g.donor_id=e.donor_id AND g.consented_by=e.requester_id
   AND v.submitted_by=e.requester_id AND v.representation_id IS NOT DISTINCT FROM e.representation_id
   AND v.review_state='approved' AND v.valid_until>now() AND g.expires_at>now()
   AND g.revoked_at IS NULL AND p.approved_at IS NOT NULL AND p.effective_at<=now()
   AND ARRAY['first_name','last_name','zip_code']::text[] <@ g.allowed_fields
   AND (SELECT count(*) FROM borrower_fields bf WHERE bf.evidence_id=v.id
        AND bf.field_name IN ('first_name','last_name','home_address','zip_code')
        AND bf.source='document' AND bf.verification='reviewed_against_evidence')=4) THEN
  RAISE EXCEPTION 'Current verified identity evidence and request-specific consent required';
 END IF;
 RETURN NULL;
END $$;
CREATE OR REPLACE FUNCTION freedme.enqueue_handoff_followups(as_of timestamp with time zone DEFAULT now()) RETURNS integer
    LANGUAGE plpgsql
    SET search_path TO 'freedme', 'pg_catalog'
    AS $$
DECLARE n integer;
BEGIN
 INSERT INTO moderator_tasks(exchange_id,kind,due_at)
 SELECT e.id,'unconfirmed_handoff',e.reserved_at+interval '168 hours' FROM exchanges e
 WHERE e.state IN ('reserved','ready_for_pickup') AND e.reserved_at+interval '168 hours'<=as_of
 AND NOT EXISTS(SELECT 1 FROM exchange_events v WHERE v.exchange_id=e.id AND v.event_type='handoff_confirmed')
 ON CONFLICT(exchange_id,kind) DO NOTHING;
 GET DIAGNOSTICS n=ROW_COUNT; RETURN n;
END $$;
CREATE OR REPLACE VIEW freedme.available_listing_cards AS
 SELECT l.id,
    l.donor_id,
    a.display_name,
    r.title,
    r.description,
    c.category_id,
    r.offer_kind,
    r.loan_until,
    r.public_locality,
    r.condition_description,
    r.manufacturer,
    r.model,
    r.capacity_description,
    r.pickup_availability
   FROM (((freedme.listings l
     JOIN freedme.accounts a ON ((a.id = l.donor_id)))
     JOIN freedme.listing_revisions r ON ((r.id = l.approved_revision_id)))
     JOIN freedme.equipment_configurations c ON ((c.id = r.configuration_id)))
  WHERE ((l.status = 'available'::text) AND (l.current_revision_id = l.approved_revision_id) AND (a.status = 'active'::text) AND (l.availability_valid_until > now()) AND c.allowed AND (NOT (EXISTS ( SELECT 1
           FROM freedme.exchanges e
          WHERE ((e.listing_id = l.id) AND (e.state = ANY (ARRAY['pending'::text, 'offered'::text, 'reserved'::text, 'ready_for_pickup'::text, 'loaned'::text])))))) AND (NOT (EXISTS ( SELECT 1
           FROM freedme.restrictions h
          WHERE ((h.released_at IS NULL) AND ((h.listing_id = l.id) OR (h.account_id = l.donor_id)))))));

DROP INDEX freedme.one_active_allocation_per_item;
CREATE UNIQUE INDEX one_active_allocation_per_item ON freedme.exchanges(listing_id)
 WHERE state IN ('pending','offered','reserved','ready_for_pickup','loaned');
-- Relabel existing accepted arrangements without renewing identity grants or sending SMS.
-- Migration/DDL locks keep concurrent writers out until this transaction commits.
SET CONSTRAINTS ALL IMMEDIATE;
ALTER TABLE freedme.exchanges DISABLE TRIGGER exchange_guard;
ALTER TABLE freedme.exchanges DISABLE TRIGGER request_identity_required;
UPDATE freedme.exchanges e SET state='ready_for_pickup'
 WHERE e.state='reserved' AND EXISTS (
 SELECT 1 FROM freedme.handoff_acceptances ha JOIN freedme.handoff_proposals hp ON hp.id=ha.proposal_id
 WHERE ha.exchange_id=e.id AND hp.revision=(SELECT max(revision) FROM freedme.handoff_proposals WHERE exchange_id=e.id));
ALTER TABLE freedme.exchanges ENABLE TRIGGER exchange_guard;
ALTER TABLE freedme.exchanges ENABLE TRIGGER request_identity_required;
CREATE FUNCTION freedme.mark_pickup_ready() RETURNS trigger LANGUAGE plpgsql
 SET search_path TO 'freedme','pg_catalog' AS $$
BEGIN
 UPDATE exchanges SET state='ready_for_pickup' WHERE id=NEW.exchange_id AND state='reserved';
 RETURN NEW;
END $$;
CREATE TRIGGER pickup_ready AFTER INSERT ON freedme.handoff_acceptances
 FOR EACH ROW EXECUTE FUNCTION freedme.mark_pickup_ready();
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration, 'Accepted arrangements must retain their workflow state.'
  end
end
