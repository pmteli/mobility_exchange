module Journeys
  class Deadlines
    def self.run!
      Support.guard!
      Privacy::ExchangeRetention.run!
      Privacy::Reporting.run!
      IdentityDocuments::Vault.purge!
      Exchange.where("(state='pending' AND pending_expires_at<=?) OR (state='offered' AND offer_expires_at<=?)", Time.current, Time.current).find_each do |exchange|
        listing = Listing.find(exchange.listing_id)
        listing.with_lock do
          exchange.lock!
          next unless (exchange.state == "pending" && exchange.pending_expires_at <= Time.current) || (exchange.state == "offered" && exchange.offer_expires_at <= Time.current)
          pending = exchange.state == "pending"
          exchange.update!(state: "expired", closed_at: Time.current, closure_reason: "deadline")
          # Pending requests hold allocation through the active exchange, not listing status.
          # Closing the exchange releases still-approved, available inventory automatically.
          listing.update!(status: "unavailable") unless pending
          ExchangeEvent.create!(exchange_id: exchange.id, event_type: "expired", idempotency_key: SecureRandom.uuid)
          [exchange.donor, exchange.requester].each do |account|
            Support.notify(account, "request_expired", { item_title: ListingRevision.find(exchange.revision_id).title })
          end
        end
      end
      PickupArrangementReminders.run!
      PickupFollowups.run!
      ApplicationRecord.connection.execute("SELECT freedme.enqueue_handoff_followups()")
    end
  end
end
