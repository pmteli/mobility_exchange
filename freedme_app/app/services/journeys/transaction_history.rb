module Journeys
  # FR010/FR017: participant-visible chronology from recorded transaction facts.
  class TransactionHistory
    LABELS = {
      "requested" => ["Equipment requested", "The recipient submitted a request for this equipment."],
      "offered" => ["Offer made", "The donor approved the request and offered the equipment."],
      "reserved" => ["Equipment reserved", "The recipient accepted the offer. Pickup arrangements may still need agreement."],
      "declined" => ["Request declined", "The donor declined the request."],
      "unavailable" => ["Equipment unavailable", "The request closed because the equipment was unavailable."],
      "expired" => ["Request expired", "The response deadline passed without a response."],
      "handoff_confirmed" => ["Handoff confirmed", "A participant confirmed that the equipment was handed over."],
      "return_confirmed" => ["Return confirmed", "A participant confirmed that the loaned equipment was returned."],
      "paused" => ["Transaction paused", "The transaction was paused."],
      "resumed" => ["Transaction resumed", "The transaction resumed."]
    }.freeze

    def self.steps(exchange)
      events = ExchangeEvent.where(exchange_id: exchange.id).order(:occurred_at, :id).to_a
      proposals = HandoffProposal.where(exchange_id: exchange.id).order(:revision).to_a
      acceptances = HandoffAcceptance.where(exchange_id: exchange.id).order(:accepted_at).to_a
      actor_ids = events.map(&:actor_id) + proposals.map(&:proposed_by) + acceptances.map(&:accepted_by)
      names = Account.where(id: actor_ids.compact).pluck(:id, :display_name).to_h
      actor = ->(id) { id.nil? ? "System" : names[id].presence || "Former participant" }
      rows = events.map do |event|
        heading, details = LABELS.fetch(event.event_type, [event.event_type.humanize, "This action was recorded for the transaction."])
        if event.event_type == "cancelled"
          heading = "Request cancelled"
          details = exchange.closure_reason == "revoke" ? "The recipient revoked identity-sharing consent and cancelled the request." : "The request or offer was cancelled."
        end
        { at: event.occurred_at, heading: heading, details: details, actor: actor.call(event.actor_id) }
      end
      unless events.any? { |event| event.event_type == "requested" }
        rows << { at: exchange.requested_at, heading: "Equipment requested", details: "The recipient submitted a request for this equipment.", actor: exchange.requester.display_name }
      end
      proposals.each do |proposal|
        pickup = proposal.meeting_at.in_time_zone("America/Los_Angeles").strftime("%b %-d, %Y at %-I:%M %p %Z")
        details = "Pickup: #{pickup}. Location: #{Support.decrypt(proposal.public_location_ciphertext)}"
        rows << { at: proposal.created_at, heading: "Pickup suggested (proposal #{proposal.revision})", details: details, actor: actor.call(proposal.proposed_by) }
        acceptances.select { |acceptance| acceptance.proposal_id == proposal.id }.each do |acceptance|
          rows << { at: acceptance.accepted_at, heading: "Pickup arrangement accepted", details: "Ready for pickup. #{details}", actor: actor.call(acceptance.accepted_by) }
        end
      end
      rows.sort_by { |row| row[:at] }
    end
  end
end
