# FR004: distinct equipment names; revisions of the same equipment share a name.
class MakeEquipmentTitlesUnique < ActiveRecord::Migration[8.0]
  def up
    execute <<~SQL
      LOCK TABLE freedme.listings, freedme.listing_revisions IN SHARE ROW EXCLUSIVE MODE;
      CREATE TABLE freedme.equipment_title_claims (
        normalized_title text PRIMARY KEY,
        listing_id uuid NOT NULL REFERENCES freedme.listings(id) ON DELETE CASCADE
      );
      CREATE INDEX ON freedme.equipment_title_claims (listing_id);
      CREATE FUNCTION freedme.claim_equipment_title(owner_id uuid, requested_title text)
      RETURNS text LANGUAGE plpgsql SET search_path TO freedme, pg_catalog AS $$
      DECLARE
        base text := btrim(requested_title);
        candidate text := left(base, 120);
        suffix text;
        n integer := 0;
        claimed_by uuid;
      BEGIN
        IF base IS NULL OR base = '' THEN RAISE EXCEPTION 'Equipment title is required'; END IF;
        LOOP
          INSERT INTO equipment_title_claims(normalized_title, listing_id)
            VALUES (lower(candidate), owner_id)
            ON CONFLICT (normalized_title) DO UPDATE
              SET listing_id = equipment_title_claims.listing_id
            RETURNING listing_id INTO claimed_by;
          IF claimed_by = owner_id THEN RETURN candidate; END IF;
          n := n + 1;
          suffix := '_' || n;
          candidate := left(base, 120 - length(suffix)) || suffix;
        END LOOP;
      END $$;

      -- Reserve all original current names first, including names already ending in _1.
      INSERT INTO freedme.equipment_title_claims(normalized_title, listing_id)
        SELECT DISTINCT ON (lower(btrim(r.title))) lower(btrim(r.title)), l.id
        FROM freedme.listings l JOIN freedme.listing_revisions r ON r.id = l.current_revision_id
        ORDER BY lower(btrim(r.title)), l.created_at, l.id;

      -- One-time display-title correction only. Historical revisions remain unchanged.
      ALTER TABLE freedme.listing_revisions DISABLE TRIGGER freeze_submitted_revision;
      DO $$
      DECLARE item record; renamed text;
      BEGIN
        FOR item IN SELECT r.id, r.listing_id, r.title FROM freedme.listings l
          JOIN freedme.listing_revisions r ON r.id = l.current_revision_id ORDER BY l.created_at, l.id
        LOOP
          renamed := freedme.claim_equipment_title(item.listing_id, item.title);
          IF renamed IS DISTINCT FROM item.title THEN
            UPDATE freedme.listing_revisions SET title = renamed WHERE id = item.id;
          END IF;
        END LOOP;
      END $$;
      ALTER TABLE freedme.listing_revisions ENABLE TRIGGER freeze_submitted_revision;

      CREATE FUNCTION freedme.assign_equipment_title() RETURNS trigger
      LANGUAGE plpgsql SET search_path TO freedme, pg_catalog AS $$
      BEGIN
        NEW.title := claim_equipment_title(NEW.listing_id, NEW.title);
        RETURN NEW;
      END $$;
      CREATE TRIGGER assign_unique_equipment_title BEFORE INSERT OR UPDATE OF title
        ON freedme.listing_revisions FOR EACH ROW EXECUTE FUNCTION freedme.assign_equipment_title();
    SQL
  end

  def down
    execute <<~SQL
      DROP TRIGGER assign_unique_equipment_title ON freedme.listing_revisions;
      DROP FUNCTION freedme.assign_equipment_title();
      DROP FUNCTION freedme.claim_equipment_title(uuid, text);
      DROP TABLE freedme.equipment_title_claims;
    SQL
    # Assigned names remain intact to avoid changing already displayed titles again.
  end
end
