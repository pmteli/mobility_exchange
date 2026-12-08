# PostgreSQL v0.2 owns constraints, lifecycle triggers and UUID defaults.
class HandoffAcceptance < ApplicationRecord
  self.table_name = "freedme.handoff_acceptances"
  self.primary_key = "proposal_id"
  belongs_to :accepted_by_account, class_name: "Account", foreign_key: "accepted_by", primary_key: "id", optional: false
  after_create_commit do
    Analytics::Collection.for_account(Exchange.find(exchange_id).requester_id, 'pickup_agreed', key: "acceptance:#{proposal_id}")
  rescue StandardError => error
    Rails.logger.warn("Analytics pickup outcome skipped: #{error.class.name}")
  end
end
