# Add sanitized synthetic fixtures to seeded listings, never real photos.
require_relative 'guard'
LoadTestGuard.check!
source = File.open(Rails.root.join('public/simulation/equipment-placeholder.png'))
upload = ActionDispatch::Http::UploadedFile.new(tempfile: source, filename: 'load-test-equipment.png', type: 'image/png')
photo = EquipmentMedia::Photos.prepare(upload)
count = 0
Listing.where("id IN (SELECT listing_id FROM freedme.listing_revisions WHERE title LIKE 'Load Test %')").find_each do |listing|
  revision = ListingRevision.find(listing.current_revision_id)
  next if ListingPhoto.where(revision_id: revision.id).where.not(sanitized_object_key: 'simulation/equipment-placeholder.png').exists?
  slot = ListingPhoto.where(revision_id: revision.id).maximum(:slot).to_i + 1
  ListingPhoto.create!(**photo, revision_id: revision.id, slot: slot, state: 'approved', content_reviewed_at: Time.current)
  count += 1
end
source.close
puts "Attached sanitized synthetic photo to #{count} listings."
