# PostgreSQL v0.2 owns constraints, lifecycle triggers and UUID defaults.
class ExchangeEvent < ApplicationRecord
  self.table_name = "freedme.exchange_events"
  self.primary_key = "id"
  belongs_to :exchange, class_name: "Exchange", foreign_key: "exchange_id", primary_key: "id", optional: false
  belongs_to :actor, class_name: "Account", foreign_key: "actor_id", primary_key: "id", optional: true
  after_create_commit do
    name = {'requested' => 'request_submitted', 'offered' => 'offer_made', 'reserved' => 'item_reserved', 'handoff_confirmed' => 'handoff_confirmed', 'return_confirmed' => 'loan_returned', 'cancelled' => 'request_cancelled'}[event_type]
    Analytics::Collection.for_account(exchange.requester_id, name, key: "exchange:#{id}") if name
    if event_type == 'requested'
      grant = DisclosureGrant.find_by(exchange_id: exchange_id)
      if grant && DisclosureGrant.where(evidence_id: grant.evidence_id).where.not(exchange_id: exchange_id).exists?
        Analytics::Collection.for_account(exchange.requester_id, 'identity_reused', key: "reuse:#{id}")
      end
    end
  rescue StandardError => error
    Rails.logger.warn("Analytics outcome skipped: #{error.class.name}")
  end
end
