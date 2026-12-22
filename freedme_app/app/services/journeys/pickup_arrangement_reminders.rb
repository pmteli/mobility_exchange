module Journeys
  # FR010 / FR018: one reminder per participant after 24 hours reserved
  # without an agreed pickup. A reminder never closes the reservation.
  class PickupArrangementReminders
    def self.run!
      Support.guard!
      Exchange.where(state: "reserved", paused_reason: nil).where("reserved_at <= ?", 24.hours.ago).find_each do |exchange|
        listing = Listing.find(exchange.listing_id)
        listing.with_lock do
          exchange.lock!
          next unless exchange.state == "reserved" && exchange.paused_reason.nil? && exchange.reserved_at <= 24.hours.ago
          next if Restriction.where(released_at: nil).where(
            "listing_id = ? OR account_id IN (?)", listing.id, [exchange.donor_id, exchange.requester_id]
          ).exists?
          proposal = HandoffProposal.where(exchange_id: exchange.id).order(revision: :desc).first
          next if proposal && HandoffAcceptance.exists?(proposal_id: proposal.id, exchange_id: exchange.id)

          title = ListingRevision.find(exchange.revision_id).title
          [exchange.donor, exchange.requester].each do |account|
            next unless account.status == "active"
            Support.notify(account, "pickup_arrangement_reminder", { item_title: title },
              key: "pickup-arrangement-#{exchange.id}-#{account.id}")
          end
        end
      end
    end
  end
end
