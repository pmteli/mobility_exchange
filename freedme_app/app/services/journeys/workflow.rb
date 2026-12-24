module Journeys
  class Workflow
    ACTIVE = %w[pending offered reserved ready_for_pickup loaned].freeze
    def initialize(actor)
      Support.guard!
      @actor = actor
      Support.active!(actor)
    end
    def role?(role)
      AccountRole.exists?(account_id: @actor.id, role: role)
    end
    def staff!
      raise Error, "Moderator access required." unless role?("moderator")
    end
    def member!
      raise Error, "A donor or recipient account is required." unless role?("donor") || role?("recipient")
    end
    def title(exchange)
      ListingRevision.find(exchange.revision_id).title
    end
    def event(exchange, type)
      ExchangeEvent.create!(exchange_id: exchange.id, actor_id: @actor.id, event_type: type, idempotency_key: SecureRandom.uuid)
    end
    def listing!(id)
      listing = Listing.find(id)
      raise Error, "Only the donor can change this equipment." unless listing.donor_id == @actor.id
      listing
    end
    def listing_policy
      Support.production? ? ProductionPolicy : LocalPolicy
    end
    # FR004/006/035. Other is screened intake, never a waiver of eligibility.
    def other_type!(value, title)
      name = value.to_s.squish
      if !name.match?(/\A[\p{L}][\p{L} ’'()-]{1,79}\z/) || name.downcase.in?(%w[other unknown miscellaneous])
        raise Error, "Name the equipment, for example Transfer bench. Use up to 80 letters and leave out contact details."
      end
      if [name, title].join(" ").gsub(/\bnon[- ]powered\b/i, "").match?(/\b(electric(?:al)?|motorized|motorised|battery|powered|power)\b/i)
        raise Error, "FreeDME can only accept non-powered equipment. Please leave out powered devices."
      end
      name
    end
    private :other_type!

    def save_listing!(attributes, id: nil)
      member!
      prepared_photos = []
      data = attributes.symbolize_keys
      %i[title description public_locality].each { |key| raise Error, "#{key.to_s.humanize} is required." if data[key].to_s.strip.empty? }
      raise Error, "Title must be at most 120 characters." if data[:title].length > 120
      if id.nil?
        title_key = ApplicationRecord.connection.quote(data[:title].strip.downcase)
        if ApplicationRecord.connection.select_value("SELECT 1 FROM freedme.equipment_title_claims WHERE normalized_title = #{title_key} LIMIT 1")
          raise Error, "An equipment item with this name already exists. Please choose a different equipment name."
        end
      end
      raise Error, "Description must be at most 4000 characters." if data[:description].length > 4000
      %i[no_missing_parts_affirmed fully_functional_affirmed truthfulness_affirmed].each do |key|
        raise Error, "Confirm all required disclosures." unless data[key] == "1"
      end
      raise Error, "Choose a condition." unless %w[new gently_used good requires_repairs].include?(data[:condition_code])
      raise Error, "Choose gift or loan." unless %w[gift loan].include?(data[:offer_kind])
      ProductionPolicy.check_loan!(data[:offer_kind]) if Support.production?
      loan_until = data[:offer_kind] == "loan" ? Date.iso8601(data[:loan_until].to_s) : nil
      raise Error, "Loan Until must be a future date." if loan_until && loan_until <= Date.current
      if Category.exists?(id: data[:category_id], code: "other")
        listing_policy.configuration!(listing_policy.equipment!, data[:category_id]) if Support.production?
        other_type = other_type!(data[:other_equipment_type], data[:title])
        raise Error, "Please confirm this is a non-powered mobility or accessibility aid." unless data[:other_eligible] == "1"
      end
      original = id ? listing!(id) : nil
      source_revision_id = original&.current_revision_id
      existing = ListingPhoto.where(revision_id: source_revision_id).where.not(sanitized_object_key: "simulation/equipment-placeholder.png").order(:slot).to_a
      removed = Array(data[:remove_photo_ids]).reject(&:blank?)
      raise Error, "Invalid photo selection." unless (removed - existing.map { |p| p.id.to_s }).empty?
      retained = existing.reject { |p| removed.include?(p.id.to_s) }
      uploads = Array(data[:photos]).reject(&:blank?)
      raise Error, "Include between 1 and 5 equipment photos." unless (retained.length + uploads.length).between?(1, 5)
      uploads.each { |upload| prepared_photos << EquipmentMedia::Photos.prepare(upload) }
      photo_data = retained.map { |photo| EquipmentMedia::Photos.copy(photo) } + prepared_photos
      EquipmentMedia::Moderation.enforce_set!(photo_data, @actor)
      listing = nil
      ApplicationRecord.transaction do
        policy = listing_policy.equipment!
        config = listing_policy.configuration!(policy, data[:category_id])
        listing = id ? listing!(id) : Listing.create!(donor_id: @actor.id)
        listing.lock!
        raise Error, "Equipment was edited elsewhere. Reload before submitting." if listing.current_revision_id != source_revision_id
        Support.active!(@actor, listing)
        raise Error, "Close the active transaction before editing." if Exchange.where(listing_id: listing.id, state: ACTIVE).exists?
        raise Error, "This equipment can no longer be edited." if %w[donated loaned reserved].include?(listing.status)
        area = listing_policy.area!(policy, data[:public_locality])
        revision = ListingRevision.create!(listing_id: listing.id, revision_no: listing.revisions.maximum(:revision_no).to_i+1,
          configuration_id: config.id, other_equipment_type: other_type, service_area_id: area.id, offer_kind: data[:offer_kind], loan_until: loan_until,
          title: data[:title], description: data[:description], public_locality: data[:public_locality], condition_code: data[:condition_code],
          condition_description: data[:condition_code].humanize, no_missing_parts_affirmed: true, fully_functional_affirmed: true,
          modifications: "See description", cleaning_status: "Self-reported", pickup_availability: ListingRevision.find_by(id: source_revision_id)&.pickup_availability || "To be arranged after approval.",
          free_item_affirmed: true, truthfulness_affirmed: true, submitted_at: Time.current)
        # A concurrent submission may have claimed the name after the initial check.
        # Roll back the entire donation instead of silently accepting a suffixed name.
        if id.nil? && revision.title != data[:title].strip
          raise Error, "An equipment item with this name already exists. Please choose a different equipment name."
        end
        photo_data.each_with_index { |photo, index| ListingPhoto.create!(**photo, revision_id: revision.id, slot: index + 1) }
        listing.update!(current_revision_id: revision.id, status: "pending_review")
        ListingReviewAlert.enqueue!(revision)
        Support.audit(@actor, "listing_submitted", listing)
        Support.notify(@actor, "listing_submitted", { item_title: revision.title })
      end
      listing
    rescue Date::Error
      raise Error, "Enter a valid Loan Until date."
    rescue StandardError
      Array(prepared_photos).each { |photo| FileUtils.rm_f(EquipmentMedia::Photos.path(photo[:sanitized_object_key])) }
      raise
    end
    def delete_listing_photo!(listing_id, photo_id)
      staff!
      listing = Listing.find(listing_id)
      key = nil
      listing.with_lock do
        raise Error, "Only photos awaiting listing review can be deleted here." unless listing.status == "pending_review"
        Support.active!(listing.donor, listing)
        old = ListingRevision.find(listing.current_revision_id)
        photos = ListingPhoto.where(revision_id: old.id).order(:slot).to_a
        photo = photos.find { |item| item.id.to_s == photo_id.to_s }
        raise Error, "Photo is no longer part of this submission. Reload the review." unless photo
        raise Error, "Keep at least one photo. Reject the listing if all photos need replacing." if photos.length <= 1
        # Advance the revision so concurrent donor edits or approvals cannot restore
        # the removed photo from a stale copy of the submission.
        revision = ListingRevision.create!(old.attributes.except("id", "created_at", "revision_no").merge(revision_no: listing.revisions.maximum(:revision_no).to_i + 1))
        photos.reject { |item| item.id == photo.id }.each_with_index do |item, index|
          ListingPhoto.create!(**EquipmentMedia::Photos.copy(item), revision_id: revision.id, slot: index + 1)
        end
        key = photo.sanitized_object_key
        Support.audit(@actor, "listing_photo_deleted", photo)
        photo.destroy!
        listing.update!(current_revision_id: revision.id)
      end
      if key != "simulation/equipment-placeholder.png" && !ListingPhoto.exists?(sanitized_object_key: key)
        FileUtils.rm_f(EquipmentMedia::Photos.path(key))
      end
      listing
    end
    def review!(id, decision, reason, review_category_id: nil, other_checked: nil, revision_id: nil, recall_source: nil, product: nil, cleared: nil)
      staff!
      raise Error, "Select approve or reject." unless %w[approve reject].include?(decision)
      reason = reason.to_s.strip
      listing = Listing.find(id)
      reviewed_revision = listing.current_revision_id
      if revision_id.present? && revision_id != reviewed_revision
        raise Error, "The donor changed this listing. Please review the updated details."
      end
      if decision == "approve"
        photos = ListingPhoto.where(revision_id: reviewed_revision).reject { |photo| photo.sanitized_object_key == "simulation/equipment-placeholder.png" }
        EquipmentMedia::Moderation.enforce_set!(photos.map { |photo| EquipmentMedia::Photos.copy(photo) }, listing.donor) if photos.any?
      end
      listing.with_lock do
        raise Error, "Listing changed during review. Reload and review again." if listing.current_revision_id != reviewed_revision
        raise Error, "This listing is no longer awaiting review." unless listing.status == "pending_review"
        Support.active!(listing.donor, listing)
        old = ListingRevision.find(listing.current_revision_id)
        if decision == "approve"
          policy = listing_policy.equipment!
          submitted = old.configuration.category
          category_id = submitted.id
          if submitted.code == "other"
            listing_policy.configuration!(policy, submitted.id)
            other_type!(old.other_equipment_type, old.title)
            unless other_checked == "1" && revision_id == old.id
              raise Error, "Review the current item and confirm it is an eligible non-powered aid before approval."
            end
            category_id = review_category_id
          elsif review_category_id.present? && review_category_id != submitted.id
            raise Error, "Only Other submissions can be reclassified."
          end
          raise Error, "Please choose a listed category." unless Category.exists?(id: category_id)
          if Support.production?
            ProductionPolicy.check_loan!(old.offer_kind)
            raise Error, "Approval requires real equipment photos." if photos.empty? || photos.size != ListingPhoto.where(revision_id: old.id).count
            recall = ProductionPolicy.recall!(recall_source, product, cleared)
          else
            recall = LocalPolicy.sample_recall
          end
          revision = ListingRevision.create!(old.attributes.except("id", "created_at", "revision_no", "configuration_id", "service_area_id").merge(
            revision_no: old.revision_no+1, other_equipment_type: (old.other_equipment_type if category_id == submitted.id), configuration_id: listing_policy.configuration!(policy, category_id).id,
            service_area_id: listing_policy.area!(policy, old.public_locality).id, public_content_checked_at: Time.current))
          photos = ListingPhoto.where(revision_id: old.id).order(:slot).to_a
          if photos.empty? # Historical fictional seeds only; real submissions require photos.
            Support.require_test_tools!
            ListingPhoto.create!(revision_id: revision.id, slot: 1, sanitized_object_key: "simulation/equipment-placeholder.png", mime_type: "image/png",
              byte_size: Rails.root.join("public/simulation/equipment-placeholder.png").size, metadata_stripped_at: Time.current, content_reviewed_at: Time.current, state: "approved")
          else
            photos.each do |photo|
              ListingPhoto.create!(**EquipmentMedia::Photos.copy(photo), revision_id: revision.id, slot: photo.slot, state: "approved", content_reviewed_at: Time.current)
            end
          end
          RecallReview.create!(revision_id: revision.id, reviewer_id: @actor.id, **recall, result: "no_match", policy_id: policy.id)
          Support.audit(@actor, "listing_reclassified", revision) if category_id != submitted.id
          ListingReview.create!(revision_id: revision.id, reviewer_id: @actor.id, decision: "approved", disclosures_checked: true,
            recall_checked: true, reason: (Support.production? ? reason : "SIMULATED screening: #{reason}"))
          listing.update!(current_revision_id: revision.id, approved_revision_id: revision.id, status: "available",
            last_possession_confirmed_at: Time.current, availability_valid_until: 30.days.from_now)
        else
          ListingReview.create!(revision_id: old.id, reviewer_id: @actor.id, decision: "rejected", disclosures_checked: false, recall_checked: false, reason: reason)
          listing.update!(status: "rejected")
        end
        Support.audit(@actor, "listing_#{decision}", listing)
        parameters = { item_title: old.title }
        if decision == "reject"
          parameters[:rejection_comment] = reason.present? ? I18n.t!("sms_fragments.listing_rejection_comment", comment: reason) : ""
        end
        Support.notify(listing.donor, decision == "approve" ? "listing_published" : "listing_rejected", parameters)
      end
      listing
    end
    def request!(listing_id, consent:, outcome:, retry_id: nil, document_upload: nil)
      member!
      raise Error, "Consent to share your name and ZIP code is required." unless consent == "1"
      if Support.production?
        policy = ProductionPolicy.privacy!
        raise Error, "Confirm your identity document before submitting." unless outcome == "pass"
      end
      reusable_identity = IdentityEvidence.reusable_for(@actor) if IdentityDocuments::Intake.enabled? && !document_upload
      reusable_identity = nil if policy && reusable_identity&.policy_id != policy.id
      if IdentityDocuments::Intake.enabled? && !document_upload && !reusable_identity
        raise Error, "Upload and confirm your identity document before submitting."
      end
      if document_upload && (document_upload.account_id != @actor.id || document_upload.listing_id != listing_id || document_upload.state != 'extracted' || document_upload.purge_due_at <= Time.current)
        raise Error, "Invalid document confirmation."
      end
      listing = Listing.find(listing_id)
      result = nil
      listing.with_lock do
        Support.active!(@actor, listing)
        raise Error, "You cannot request your own equipment." if listing.donor_id == @actor.id
        raise Error, "This item is no longer available." unless listing.status == "available" && !Exchange.where(listing_id: listing.id, state: ACTIVE).exists?
        revision = ListingRevision.find(listing.approved_revision_id)
        intent = RequestIntent.create!(listing_id: listing.id, requester_id: @actor.id, expires_at: 1.day.from_now, idempotency_key: SecureRandom.uuid)
        if outcome == "fail"
          intent.update!(state: "failed")
          return intent
        end
        raise Error, "Select a verification outcome." unless outcome == "pass"
        if Support.production?
          ProductionPolicy.check_loan!(revision.offer_kind)
        else
          policy = LocalPolicy.enable_transaction_fixtures!
        end
        evidence = reusable_identity || IdentityEvidence.create!(submitted_by: @actor.id, document_kind: document_upload&.document_kind || "government_id", verification_provider: document_upload ? "textract_requester_confirmed" : "local_simulation_no_document",
          reviewer_id: document_upload ? @actor.id : nil,
          review_state: "approved", reviewed_at: Time.current, valid_until: 30.days.from_now, policy_id: policy.id)
        fields = if reusable_identity
          reusable_identity.confirmed_fields
        elsif document_upload
          document_upload.extracted_fields.slice(*IdentityDocuments::Extractor::FIELDS)
        else
          LocalPolicy.sample_fields(@actor)
        end
        if Support.production?
          zip = fields.fetch("zip_code", "").to_s[/\A\d{5}\b/]
          unless ServiceArea.exists?(policy_id: ProductionPolicy.equipment!.id, zip_code: zip, recipient_eligible: true)
            raise Error, "The verified ZIP code is outside the service area."
          end
        end
        (reusable_identity ? {} : fields).each do |name, value|
          BorrowerField.create!(evidence_id: evidence.id, field_name: name, value_ciphertext: Support.encrypt(value), key_version: Journeys::Support.key_version,
            source: "document", verification: "reviewed_against_evidence", verified_at: Time.current)
        end
        now = Time.current
        result = Exchange.create!(listing_id: listing.id, donor_id: listing.donor_id, requester_id: @actor.id, revision_id: revision.id,
          requested_at: now, pending_reminder_at: now+24.hours, pending_expires_at: now+24.hours, idempotency_key: SecureRandom.uuid,
          proposed_start_date: revision.offer_kind == "loan" ? Date.current : nil, proposed_end_date: revision.loan_until)
        DisclosureGrant.create!(exchange_id: result.id, evidence_id: evidence.id, consented_by: @actor.id, donor_id: listing.donor_id,
          consent_policy_id: policy.id, allowed_fields: %w[first_name last_name zip_code], expires_at: evidence.valid_until)
        intent.update!(state: "submitted", evidence_id: evidence.id, exchange_id: result.id)
        event(result, "requested")
        Support.notify(listing.donor, "request_received", {verified_name: (document_upload || reusable_identity) ? [fields['first_name'],fields['last_name']].join(' ') : @actor.display_name, town: (document_upload || reusable_identity) ? fields['zip_code'] : @actor.public_locality, item_title: revision.title})
        if retry_id.present?
          old = Exchange.find_by!(id: retry_id, requester_id: @actor.id, listing_id: listing.id, state: "expired")
          ExchangeDisplayPreference.find_or_create_by!(exchange_id: old.id, account_id: @actor.id).update!(hidden_at: Time.current, replaced_by_exchange_id: result.id)
        end
      end
      result
    end
    def exchange!(id)
      exchange = Exchange.find(id)
      raise Error, "You are not a participant in this request." unless [exchange.donor_id, exchange.requester_id].include?(@actor.id)
      exchange
    end
    def proposal!(exchange, date, location)
      raise Error, "Enter a public pickup location (maximum 300 characters)." unless location.to_s.strip.length.between?(1, 300)
      meeting = ActiveSupport::TimeZone["America/Los_Angeles"].parse(date.to_s) rescue nil
      raise Error, "Choose a future date and time (Pacific Time)." unless meeting && meeting > Time.current
      revision = ListingRevision.find(exchange.revision_id)
      if revision.offer_kind == "loan" && meeting.in_time_zone("America/Los_Angeles").to_date > revision.loan_until
        raise Error, "Pickup must be on or before Loan Until."
      end
      HandoffProposal.create!(exchange_id: exchange.id, revision: HandoffProposal.where(exchange_id: exchange.id).maximum(:revision).to_i+1,
        proposed_by: @actor.id, meeting_at: meeting, public_location_ciphertext: Support.encrypt(location), key_version: Journeys::Support.key_version, idempotency_key: SecureRandom.uuid)
    end
    def change!(id, action, data = {})
      exchange = exchange!(id)
      listing = Listing.find(exchange.listing_id)
      listing.with_lock do
        exchange.lock!
        donor = exchange.donor_id == @actor.id
        recipient = exchange.requester_id == @actor.id
        Support.active!(@actor, listing)
        raise Error, "This transaction is paused." if exchange.paused_reason
        case action
        when "approve"
          raise Error, "Only the donor can approve a pending request." unless donor && exchange.state == "pending"
          now = Time.current
          exchange.update!(state: "offered", offered_at: now, offer_expires_at: now+24.hours)
          proposal!(exchange, data[:meeting_at], data[:location])
          event(exchange, "offered")
          Support.notify(exchange.requester, "request_approved", {item_title: title(exchange)})
          Support.notify(@actor, "donor_approval_ack")
        when "decline", "unavailable"
          raise Error, "Only the donor can decide a pending request." unless donor && exchange.state == "pending"
          exchange.update!(state: action == "decline" ? "declined" : "closed_unavailable", closed_at: Time.current, closure_reason: action)
          # FR023: closing the pending request releases its catalog hold.
          listing.update!(status: "unavailable") if action == "unavailable"
          event(exchange, action == "decline" ? "declined" : "unavailable")
          Support.notify(exchange.requester, action == "decline" ? "request_declined" : "item_unavailable", {item_title: title(exchange)})
        when "accept", "propose"
          raise Error, "The handoff arrangement has been accepted. Pickup time and location cannot be changed." if exchange.state == "ready_for_pickup"
          raise Error, "This offer is no longer active." unless %w[offered reserved].include?(exchange.state)
          if exchange.state == "offered"
            raise Error, "Only the recipient can accept or counter the offer." unless recipient
            exchange.update!(state: "reserved", reserved_at: Time.current)
            listing.update!(status: "reserved")
            event(exchange, "reserved")
          end
          latest = HandoffProposal.where(exchange_id: exchange.id).order(revision: :desc).first
          if latest
            raise Error, "The proposal has changed. Reload and review it." unless latest.id == data[:proposal_id]
          elsif action != "propose" || data[:proposal_id].present?
            raise Error, "No pickup arrangement is available to accept. Please propose a time and location."
          end
          if action == "propose" && HandoffAcceptance.exists?(exchange_id: exchange.id)
            raise Error, "The handoff arrangement has been accepted. Pickup time and location cannot be changed."
          end
          if action == "accept"
            HandoffAcceptance.create!(proposal_id: latest.id, exchange_id: exchange.id, accepted_by: @actor.id)
            exchange.reload
            Support.notify(donor ? exchange.requester : exchange.donor, "handoff_accepted")
          else
            proposal!(exchange, data[:meeting_at], data[:location])
            Support.notify(donor ? exchange.requester : exchange.donor, "handoff_proposed")
          end
        when "handoff"
          raise Error, "Handoff can only be confirmed once from Ready for Pickup." unless exchange.state == "ready_for_pickup"
          pickup = HandoffProposal.where(exchange_id: exchange.id).order(revision: :desc).first
          unless pickup && HandoffAcceptance.exists?(proposal_id: pickup.id, exchange_id: exchange.id)
            raise Error, "Agree on a pickup time and location before confirming handoff."
          end
          raise Error, "You can confirm the actual handoff only after the agreed pickup date and time has passed." unless pickup.meeting_at < Time.current
          loan = ListingRevision.find(exchange.revision_id).offer_kind == "loan"
          exchange.update!(state: loan ? "loaned" : "completed", closed_at: loan ? nil : Time.current)
          listing.update!(status: loan ? "loaned" : "donated")
          event(exchange, "handoff_confirmed")
          ModeratorTask.where(exchange_id: exchange.id, state: %w[open in_progress]).update_all(state: "cancelled", resolved_at: Time.current)
          Support.notify(donor ? exchange.requester : exchange.donor, "handoff_confirmed", { item_title: title(exchange) })
        when "return"
          raise Error, "Only a participant can confirm return of a loaned item." unless (donor || recipient) && exchange.state == "loaned"
          exchange.update!(state: "completed", closed_at: Time.current)
          listing.update!(status: "unavailable")
          event(exchange, "return_confirmed")
          Support.notify(donor ? exchange.requester : exchange.donor, "return_confirmed", { item_title: title(exchange) })
        when "cancel", "revoke"
          raise Error, "Cancellation/consent revocation is unavailable after handoff." unless %w[pending offered reserved ready_for_pickup].include?(exchange.state)
          raise Error, "Only the recipient can revoke consent." if action == "revoke" && !recipient
          exchange.update!(state: "cancelled", closed_at: Time.current, closure_reason: action)
          DisclosureGrant.where(exchange_id: exchange.id, revoked_at: nil).update_all(revoked_at: Time.current)
          event(exchange, "cancelled")
          if recipient
            listing.update!(status: "available", availability_valid_until: 30.days.from_now,
              allocation_generation: listing.allocation_generation + 1)
          else
            listing.update!(status: "unavailable")
          end
          ModeratorTask.where(exchange_id: exchange.id, state: %w[open in_progress]).update_all(state: "cancelled", resolved_at: Time.current)
          Support.notify(donor ? exchange.requester : exchange.donor, "request_cancelled", { item_title: title(exchange) })
        when "hide"
          raise Error, "Only recipients can remove expired requests from their view." unless recipient && exchange.state == "expired"
          ExchangeDisplayPreference.find_or_create_by!(exchange_id: exchange.id, account_id: @actor.id).update!(hidden_at: Time.current)
        else
          raise Error, "Unknown action."
        end
        Privacy::ExchangeRetention.apply!(exchange) if %w[handoff return].include?(action)
        Support.audit(@actor, "exchange_#{action}", exchange)
      end
      exchange
    end
    def reopen!(id, confirmed)
      listing = listing!(id)
      raise Error, "Confirm that you still have the equipment and it is available." unless confirmed == "1"
      listing.with_lock do
        Support.active!(@actor, listing)
        raise Error, "Only unavailable or withdrawn equipment can be reopened." unless %w[unavailable withdrawn].include?(listing.status)
        listing.update!(status: "available", last_possession_confirmed_at: [Time.current, listing.updated_at + Rational(1, 1000)].max, availability_valid_until: 30.days.from_now,
          allocation_generation: listing.allocation_generation+1)
        Support.audit(@actor, "listing_reopened", listing)
      end
    end
    def ask!(id, text)
      member!
      raise Error, "Enter a question of 1–2000 characters." unless text.to_s.strip.length.between?(1,2000)
      listing = Listing.find(id)
      Support.active!(@actor, listing)
      raise Error, "Questions are only available for published equipment offered by someone else." unless listing.status == "available" && listing.donor_id != @actor.id
      ApplicationRecord.transaction do
        question = EquipmentQuestion.create!(listing_id: listing.id, donor_id: listing.donor_id, requester_id: @actor.id,
          question_ciphertext: Support.encrypt(text), key_version: Journeys::Support.key_version, idempotency_key: SecureRandom.uuid)
        Support.notify(listing.donor, "question_received")
        question
      end
    end
    def answer!(id, text)
      question = EquipmentQuestion.find_by!(id: id, donor_id: @actor.id)
      raise Error, "Enter an answer of 1–2000 characters." unless text.to_s.strip.length.between?(1,2000)
      question.with_lock do
        Support.active!(@actor, Listing.find(question.listing_id))
        raise Error, "This conversation is archived." if question.archived_at
        raise Error, "This question has already been answered." unless question.state == "pending"
        question.update!(answer_ciphertext: Support.encrypt(text), state: "answered", answered_at: Time.current, answered_by: @actor.id)
        Support.notify(Account.find(question.requester_id), "question_answered")
      end
    end
  end
end
