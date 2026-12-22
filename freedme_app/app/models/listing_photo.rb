# PostgreSQL v0.2 owns constraints, lifecycle triggers and UUID defaults.
class ListingPhoto < ApplicationRecord
  self.table_name = "freedme.listing_photos"
  self.primary_key = "id"
  belongs_to :revision, class_name: "ListingRevision", foreign_key: "revision_id", primary_key: "id", optional: false
  after_create :copy_applied_background
  attr_accessor :background_source_photo_id

  private
  def copy_applied_background
    # Approval and donor edits create new photo rows referencing the same original.
    return unless background_source_photo_id
    source = PhotoBackgroundEdit.find_by(listing_photo_id: background_source_photo_id, applied: true)
    return unless source
    PhotoBackgroundEdit.create!(listing_photo_id: id, state: 'ready', applied: true, png_data: source.png_data)
  end
end
