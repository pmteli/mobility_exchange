class ExpirePendingRequestsAfterOneDay < ActiveRecord::Migration[8.0]
  def up
    execute <<~SQL
      ALTER TABLE freedme.exchanges DROP CONSTRAINT exchanges_check2;
      ALTER TABLE freedme.exchanges ALTER COLUMN pending_expires_at SET DEFAULT (now() + interval '24 hours');
      ALTER TABLE freedme.exchanges ADD CONSTRAINT exchanges_check2 CHECK (
        pending_expires_at = requested_at + interval '24 hours' OR
        (state <> 'pending' AND pending_expires_at = requested_at + interval '48 hours')) NOT VALID;
      UPDATE freedme.exchanges SET pending_expires_at = requested_at + interval '24 hours' WHERE state = 'pending';
      SET CONSTRAINTS ALL IMMEDIATE;
      ALTER TABLE freedme.exchanges VALIDATE CONSTRAINT exchanges_check2;
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Expired requests cannot be restored automatically."
  end
end
