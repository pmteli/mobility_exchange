module Journeys
  # FR012: donor-owned withdrawal; explicit deletion is limited to unshared inventory.
  class ListingRemoval
    REMOVABLE = %w[draft pending_review available rejected unavailable withdrawn].freeze

    def self.shared_history?(listing)
      [Exchange, RequestIntent, IdentityDocumentUpload, EquipmentQuestion, Case, Restriction].any? do |model|
        model.where(listing_id: listing.id).exists?
      end
    end

    def self.delete!(actor, id)
      workflow = Workflow.new(actor)
      listing = workflow.listing!(id)
      keys = []
      listing.with_lock do
        Support.active!(actor, listing)
        raise Error, "This equipment cannot be deleted in its current state." unless REMOVABLE.include?(listing.status)
        raise Error, "This equipment has shared activity or review history. Withdraw it instead to preserve those records." if shared_history?(listing)
        revisions = ListingRevision.where(listing_id: listing.id)
        photos = ListingPhoto.where(revision_id: revisions.select(:id))
        keys = photos.pluck(:original_object_key, :sanitized_object_key).flatten.compact.uniq
        listing.update!(status: "withdrawn", current_revision_id: nil, approved_revision_id: nil,
          allocation_generation: listing.allocation_generation + 1)
        # Narrow database permission for deleting this owner's unrequested revisions.
        ApplicationRecord.connection.execute(ApplicationRecord.sanitize_sql_array([
          "SELECT set_config('freedme.deleting_listing_owner', ?, true)", actor.id.to_s]))
        ListingReviewAlert.where(revision_id: revisions.select(:id)).delete_all
        ListingReview.where(revision_id: revisions.select(:id)).delete_all
        RecallReview.where(revision_id: revisions.select(:id)).delete_all
        photos.delete_all
        revisions.delete_all
        AccountNotice.where(listing_id: listing.id).delete_all
        MessageJob.where(listing_id: listing.id).update_all(listing_id: nil, state: "cancelled")
        PolicyAcknowledgment.where(listing_id: listing.id).update_all(listing_id: nil)
        RegistrationSession.where(listing_id: listing.id).delete_all
        ReportingArchive.where(listing_id: listing.id).delete_all
        Support.audit(actor, "listing_deleted", listing)
        listing.destroy!
        ApplicationRecord.connection.execute("SELECT set_config('freedme.deleting_listing_owner', '', true)")
      end
      keys.each do |key|
        next if key.start_with?("simulation/") || ListingPhoto.where(original_object_key: key).or(ListingPhoto.where(sanitized_object_key: key)).exists?
        FileUtils.rm_f(EquipmentMedia::Photos.path(key))
      end
    end

    def self.withdraw!(actor, id)
      listing = Workflow.new(actor).listing!(id)
      listing.with_lock do
        Support.active!(actor, listing)
        raise Error, "Cancel the active request before withdrawing equipment. Loaned equipment must be returned first." if Exchange.where(listing_id: id, state: Workflow::ACTIVE).exists?
        raise Error, "This equipment cannot be withdrawn in its current state." unless (REMOVABLE - ["withdrawn"]).include?(listing.status)
        listing.update!(status: "withdrawn", allocation_generation: listing.allocation_generation + 1)
        Support.audit(actor, "listing_withdrawn", listing)
      end
    end
  end
end
