# bin/rails runner loadtest/prepare.rb -- run only against the dedicated empty database.
require_relative 'guard'
require 'action_dispatch/testing/integration'
require 'nokogiri'
require 'fileutils'
LoadTestGuard.check!
abort 'Dataset already exists; use sessions.rb to refresh sessions' if Account.exists?
count = Integer(ENV.fetch('LOADTEST_LISTINGS', '500'))
abort 'Choose 50–2000 listings' unless (50..2000).cover?(count)
load Rails.root.join('db/seeds.rb')
run = SecureRandom.hex(8)
people = 20.times.map do |i|
  a = Account.create!(display_name: "Load Test Member #{i+1}", public_locality: 'Fremont 94536', status: 'active')
  %w[donor recipient].each { |role| AccountRole.create!(account_id: a.id, role: role) }
  phone = format('+1202555%04d', 100 + i)
  AccountContact.create!(account_id: a.id, kind: 'mobile', value_ciphertext: Journeys::Support.encrypt(phone),
    lookup_hmac: Journeys::Support.digest(phone), key_version: 'loadtest', verified_at: Time.current)
  a
end
staff = Account.create!(display_name: 'Load Test Moderator', public_locality: 'Fremont 94536', status: 'active')
AccountRole.create!(account_id: staff.id, role: 'moderator')
policy = Journeys::LocalPolicy.policy!
configs = EquipmentConfiguration.where(policy_id: policy.id).to_a
raise 'No category configurations' if configs.empty?
area = Journeys::LocalPolicy.area!(policy, 'Fremont 94536')
listings = count.times.map do |i|
  listing = Listing.create!(donor_id: people[i % 10].id, status: 'draft')
  revision = ListingRevision.create!(listing_id: listing.id, revision_no: 1, configuration_id: configs[i % configs.length].id,
    service_area_id: area.id, offer_kind: 'gift', title: "Load Test #{run} Equipment #{i+1}",
    description: 'FICTIONAL LOAD TEST EQUIPMENT. No real equipment or identity document.', public_locality: 'Fremont 94536',
    condition_code: 'gently_used', condition_description: 'Fictional test disclosure', no_missing_parts_affirmed: true,
    fully_functional_affirmed: true, modifications: 'None', cleaning_status: 'Test only', pickup_availability: 'To be arranged',
    free_item_affirmed: true, truthfulness_affirmed: true, submitted_at: Time.current)
  listing.update!(current_revision_id: revision.id, status: 'pending_review')
  Journeys::Workflow.new(staff).review!(listing.id, 'approve', 'Fictional load test')
  listing
end
# First 10 items are dedicated to repeated write workflows; last item to contention.
# Add cancelled history to exercise My Activity without exposing real user data.
listings[10, [100, count-11].min].each_with_index do |listing, i|
  actor = people[10 + i % 10]
  exchange = Journeys::Workflow.new(actor).request!(listing.id, consent: '1', outcome: 'pass')
  Journeys::Workflow.new(actor).change!(exchange.id, 'cancel')
end
load Rails.root.join('loadtest/photos.rb')
FileUtils.mkdir_p(Rails.root.join('loadtest/generated'), mode: 0700)
path = Rails.root.join('loadtest/generated/dataset.json')
FileUtils.cp(Rails.root.join('public/simulation/equipment-placeholder.png'), Rails.root.join('loadtest/generated/upload.png'))
File.write(path, JSON.pretty_generate({run: run, origin: ENV.fetch('LOADTEST_ORIGIN'), accounts: people.map(&:id),
  listings: listings.map(&:id), contention: listings.last.id}), perm: 0600)
# Marker checked before k6 sends traffic. No new application route/authentication bypass.
File.write(Rails.root.join('public/loadtest-marker.json'), JSON.generate({run: run, isolated: true}))
puts "Prepared #{people.size} fictional members and #{listings.size} listings; no real integrations used."
