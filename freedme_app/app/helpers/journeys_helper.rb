module JourneysHelper
  def listing_status_label(listing)
    if listing.status == "reserved" && Exchange.exists?(listing_id: listing.id, state: "ready_for_pickup")
      "READY FOR PICKUP"
    else
      listing.status.humanize.upcase
    end
  end

  def exchange_status_label(exchange)
    exchange.state == "closed_unavailable" ? "UNAVAILABLE" : exchange.state.tr("_", " ").upcase
  end

  def donor_recipient_name(exchange)
    return exchange.requester.display_name if exchange.state == "cancelled" && exchange.donor_id == current_account.id

    name = "Recipient name unavailable"
    if exchange.donor_id == current_account.id && %w[pending offered reserved ready_for_pickup loaned].include?(exchange.state)
      sql = ApplicationRecord.sanitize_sql_array([
        "SELECT field_name, encode(value_ciphertext, 'base64') AS ciphertext FROM freedme.read_donor_identity(?, ?)",
        current_account.id, exchange.id
      ])
      fields = ApplicationRecord.connection.select_all(sql).to_a.to_h do |row|
        [row["field_name"], Journeys::Support.decrypt(Base64.decode64(row["ciphertext"]))]
      end
      verified_name = [fields["first_name"], fields["last_name"]].compact.join(" ").strip
      name = verified_name if verified_name.present?
    end
    name
  end

  def donor_request_summary(exchange)
    name = donor_recipient_name(exchange)
    requested_at = exchange.requested_at.in_time_zone
    "Requested by #{name} on #{requested_at.strftime('%b %-d, %Y')} at #{requested_at.strftime('%-I:%M %p %Z')}"
  end

  def recipient_cancellation_summary(exchange)
    return unless exchange.state == "cancelled" && [exchange.donor_id, exchange.requester_id].include?(current_account.id)
    cancellation = ExchangeEvent.where(exchange_id: exchange.id, event_type: "cancelled").order(occurred_at: :desc).first
    return unless cancellation

    category = EquipmentConfiguration.find(ListingRevision.find(exchange.revision_id).configuration_id).category.name
    cancelled_at = cancellation.occurred_at.in_time_zone
    action = if current_account.id == exchange.requester_id
      title = ListingRevision.find(exchange.revision_id).title
      if cancellation.actor_id == exchange.requester_id
        "You cancelled your request for #{title} from #{exchange.donor.display_name}"
      elsif cancellation.actor_id == exchange.donor_id
        "#{exchange.donor.display_name} cancelled the request / offer for #{title}"
      else
        "Your request for #{title} was cancelled"
      end
    elsif cancellation.actor_id == exchange.requester_id
      "#{exchange.requester.display_name} cancelled the request for your #{category}"
    elsif cancellation.actor_id == exchange.donor_id
      "You cancelled the request / offer for your #{category} to #{exchange.requester.display_name}"
    else
      "The request for your #{category} was cancelled"
    end
    "#{action} on #{cancelled_at.strftime('%b %-d, %Y')} at #{cancelled_at.strftime('%-I:%M %p %Z')}"
  end

  def reserved_equipment_summary(exchange)
    title = ListingRevision.find(exchange.revision_id).title
    name = if exchange.requester_id == current_account.id
      evidence = IdentityEvidence.where(submitted_by: current_account.id, review_state: "approved")
        .where(id: DisclosureGrant.where(exchange_id: exchange.id, revoked_at: nil).select(:evidence_id)).first
      fields = evidence&.confirmed_fields || {}
      [fields["first_name"], fields["last_name"]].compact.join(" ").strip.presence || current_account.display_name
    else
      donor_recipient_name(exchange)
    end
    text = "#{title} is reserved by #{name}."
    proposal = HandoffProposal.where(exchange_id: exchange.id).order(revision: :desc).first
    if proposal && HandoffAcceptance.exists?(exchange_id: exchange.id, proposal_id: proposal.id)
      text += " Both parties have agreed upon a meeting location and time."
    elsif proposal
      meeting_at = proposal.meeting_at.in_time_zone("America/Los_Angeles")
      text += " Last proposed pickup location: #{local_text(proposal.public_location_ciphertext)} on #{meeting_at.strftime('%b %-d, %Y')} at #{meeting_at.strftime('%-I:%M %p %Z')}. Awaiting agreement."
    else
      text += " Pickup location and time is not yet proposed."
    end
    text
  end

  def recipient_request_summary(exchange)
    requested_at = exchange.requested_at.in_time_zone
    "You requested this equipment from #{exchange.donor.display_name} on #{requested_at.strftime('%b %-d, %Y')} at #{requested_at.strftime('%-I:%M %p %Z')}"
  end

  def revision_for(listing)
    ListingRevision.find(listing.current_revision_id)
  end
  def local_text(ciphertext)
    Journeys::Support.decrypt(ciphertext)
  end
end
