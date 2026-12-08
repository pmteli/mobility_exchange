class AllowIdentityRetentionCleanup < ActiveRecord::Migration[8.0]
  def up
    execute <<~SQL
    CREATE OR REPLACE FUNCTION freedme.validate_verified_request() RETURNS trigger LANGUAGE plpgsql SET search_path=freedme,pg_catalog AS $$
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
     IF e.state NOT IN ('pending','offered','reserved') THEN RETURN NULL; END IF;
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
    SQL
  end

  def down
    execute <<~SQL
    CREATE OR REPLACE FUNCTION freedme.validate_verified_request() RETURNS trigger LANGUAGE plpgsql SET search_path=freedme,pg_catalog AS $$
    DECLARE e exchanges;
    BEGIN
     SELECT * INTO e FROM exchanges WHERE id=NEW.id;
     IF e.state NOT IN ('pending','offered','reserved') THEN RETURN NULL; END IF;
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
    SQL
  end
end
