# NFR004, PRS section 12; optional analytics, 90-day raw retention.
class CreateAnalytics < ActiveRecord::Migration[8.1]
  def change
    create_table 'freedme.analytics_visitors', id: :uuid, default: -> { 'gen_random_uuid()' } do |t|
      t.uuid :account_id
      t.string :token, null: false
      t.boolean :external_data, null: false, default: false
      t.boolean :consented, null: false, default: false
      t.datetime :last_seen_at, null: false
      t.timestamps
    end
    add_index 'freedme.analytics_visitors', :token, unique: true
    add_index 'freedme.analytics_visitors', :account_id
    add_foreign_key 'freedme.analytics_visitors', 'freedme.accounts', column: :account_id
    create_table 'freedme.analytics_events', id: :uuid, default: -> { 'gen_random_uuid()' } do |t|
      t.uuid :analytics_visitor_id, null: false
      t.string :name, null: false
      t.string :page, null: false
      t.string :device, null: false, default: 'unknown'
      t.string :browser, null: false, default: 'unknown'
      t.string :platform, null: false, default: 'unknown'
      t.string :dedup_key, null: false
      t.integer :active_seconds, null: false, default: 0
      t.datetime :occurred_at, null: false
      t.datetime :attempted_at
      t.string :delivery_status, null: false, default: 'pending'
    end
    add_index 'freedme.analytics_events', :dedup_key, unique: true
    add_index 'freedme.analytics_events', :occurred_at
    add_index 'freedme.analytics_events', :analytics_visitor_id
    add_foreign_key 'freedme.analytics_events', 'freedme.analytics_visitors', column: :analytics_visitor_id, on_delete: :cascade
  end
end
