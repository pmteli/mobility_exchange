# PostgreSQL v0.2 owns constraints, lifecycle triggers and UUID defaults.
class AuditEvent < ApplicationRecord
  self.table_name = "freedme.audit_events"
  self.primary_key = "id"
  belongs_to :actor, class_name: "Account", foreign_key: "actor_id", primary_key: "id", optional: true
  after_create_commit do
    name = {'listing_submitted' => 'listing_submitted', 'listing_approve' => 'listing_approved'}[action]
    if name && entity_type == 'Listing'
      Analytics::Collection.for_account(Listing.find_by(id: entity_id)&.donor_id, name, key: "audit:#{id}")
    end
  rescue StandardError => error
    Rails.logger.warn("Analytics outcome skipped: #{error.class.name}")
  end
end
