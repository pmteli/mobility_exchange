require_relative 'guard'
LoadTestGuard.check!
data = JSON.parse(File.read(Rails.root.join('loadtest/generated/dataset.json')))
active = Exchange.where(state: Journeys::Workflow::ACTIVE)
raise 'Conflicting active requests' if active.group(:listing_id).having('count(*) > 1').count.any?
raise 'Workflow left an active request behind' if active.where(listing_id: data.fetch('listings').first(10)).exists?
raise 'Cancelled request still sharing identity' if DisclosureGrant.where(revoked_at: nil, exchange_id: Exchange.where(state: 'cancelled').select(:id)).exists?
if ENV['VERIFY_CONTENTION'] == 'true'
  raise 'Contention must have exactly one winner' unless active.where(listing_id: data.fetch('contention')).count == 1
end
puts 'Database invariants passed: no duplicate active requests; workflow inventory released; cancelled sharing revoked.'
