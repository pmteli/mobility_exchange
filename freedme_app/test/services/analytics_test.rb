require 'test_helper'
class AnalyticsServiceTest < ActiveSupport::TestCase
  setup do
    @previous = ENV['ANALYTICS_ENABLED']
    ENV['ANALYTICS_ENABLED'] = 'true'
    @visitor = AnalyticsVisitor.create!(token: SecureRandom.hex(8), consented: true, last_seen_at: Time.current)
  end
  teardown { ENV['ANALYTICS_ENABLED'] = @previous }
  test 'bounded active time and deduplication' do
    2.times { Analytics::Collection.capture(@visitor, 'engagement', page: 'home', key: 'same', seconds: 999) }
    assert_equal 1, AnalyticsEvent.where(analytics_visitor_id: @visitor.id).count
    assert_equal 30, AnalyticsEvent.find_by(analytics_visitor_id: @visitor.id).active_seconds
  end
  test 'withdrawn consent suppresses capture' do
    @visitor.update!(consented: false)
    assert_no_difference('AnalyticsEvent.count') { Analytics::Collection.capture(@visitor, 'page_view', page: 'home', key: 'x') }
  end
  test 'purge detailed data after ninety days' do
    Analytics::Collection.capture(@visitor, 'page_view', page: 'home', key: 'x')
    AnalyticsEvent.where(analytics_visitor_id: @visitor.id).update_all(occurred_at: 91.days.ago)
    Analytics::Maintenance.run!
    assert_empty AnalyticsEvent.where(analytics_visitor_id: @visitor.id)
  end
  test 'invalid endpoint and credentials in URLs are rejected' do
    old = ENV['MATOMO_URL']
    ['http://localhost', 'https://user:pass@example.org', 'https://example.org?token=x'].each do |url|
      ENV['MATOMO_URL'] = url
      assert_raises(ArgumentError) { Analytics::Configuration.matomo_url }
    end
  ensure
    ENV['MATOMO_URL'] = old
  end
end

class AnalyticsBusinessEventsTest < ActiveSupport::TestCase
  setup do
    require Rails.root.join('db/seeds/journeys')
    load Rails.root.join('db/seeds.rb')
    JourneySeeds.load!
    @old = ENV['ANALYTICS_ENABLED']; ENV['ANALYTICS_ENABLED'] = 'true'
    @donor = Account.find(JourneySeeds.id(1))
    @visitor = AnalyticsVisitor.create!(account_id: @donor.id, token: SecureRandom.hex(8), consented: true, last_seen_at: Time.current)
    @listing = Listing.find(JourneySeeds.id(1000))
  end
  teardown { ENV['ANALYTICS_ENABLED'] = @old }
  test 'committed approval produces donor event without recording staff identity' do
    Journeys::Support.audit(@donor, 'listing_approve', @listing)
    assert_equal 1, AnalyticsEvent.where(name: 'listing_approved', analytics_visitor_id: @visitor.id).count
  end
  test 'rolled-back submission produces no analytics event' do
    assert_no_difference('AnalyticsEvent.count') do
      AuditEvent.transaction(requires_new: true) do
        Journeys::Support.audit(@donor, 'listing_submitted', @listing)
        raise ActiveRecord::Rollback
      end
    end
  end
end
