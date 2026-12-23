# NFR003: functions must not be executable by every database role.
class RestrictApplicationFunctionExecution < ActiveRecord::Migration[8.0]
  def up
    execute <<~SQL
      REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA freedme FROM PUBLIC;
      -- Schema-scoped defaults cannot subtract PostgreSQL's global PUBLIC grant.
      -- Set the default for functions created by this migration role in this database.
      ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
      ALTER DEFAULT PRIVILEGES IN SCHEMA freedme REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Do not restore broad function execution privileges."
  end
end
