require 'test_helper'
class AnalyticsMatomoTest < ActiveSupport::TestCase
  class Fake < Analytics::Matomo
    attr_reader :calls
    def initialize(responses)
      @responses, @calls = responses, []
    end
    def post(path, values)
      @calls << [path, values]
      @responses.shift.to_json
    end
  end
  test 'erasure consumes multiple batches and verifies empty result' do
    original = ENV['MATOMO_SITE_ID']; ENV['MATOMO_SITE_ID'] = '1'
    client = Fake.new([[{'idSite'=>1, 'idVisit'=>2}], {'log_visit'=>1}, []])
    client.erase(AnalyticsVisitor.new(token: '0123456789abcdef'))
    assert_equal 3, client.calls.length
    assert_equal 'visitorId==0123456789abcdef', client.calls.first.last['segment']
    assert_equal '2', client.calls[1].last['visits[0][idvisit]']
  ensure
    ENV['MATOMO_SITE_ID'] = original
  end
  test 'API errors are not mistaken for deletion success' do
    original = ENV['MATOMO_SITE_ID']; ENV['MATOMO_SITE_ID'] = '1'
    client = Fake.new([{'result'=>'error', 'message'=>'denied'}])
    assert_raises(Analytics::Matomo::Error) { client.erase(AnalyticsVisitor.new(token: '0123456789abcdef')) }
  ensure
    ENV['MATOMO_SITE_ID'] = original
  end
  test 'Matomo gets only category, offer, keyword flag and number of matches' do
    original = ENV['MATOMO_SITE_ID']
    ENV['MATOMO_SITE_ID'] = '1'
    client = Fake.new([{}])
    event = AnalyticsEvent.new(name: 'catalog_search', page: 'equipment', occurred_at: Time.current,
      search_details: {'category' => 'Walkers', 'offer' => 'gift', 'keyword' => true, 'total' => 0})
    client.track(event, AnalyticsVisitor.new(token: '0123456789abcdef'))
    payload = client.calls.first.last
    assert_equal 'catalog_search', payload['e_a']
    assert_equal 'Walkers / gift / keyword', payload['e_n']
    assert_equal '0', payload['e_v']
  ensure
    ENV['MATOMO_SITE_ID'] = original
  end
  test 'tracking payload excludes identity and real network identifiers' do
    original = ENV['MATOMO_SITE_ID']; ENV['MATOMO_SITE_ID'] = '1'
    client = Fake.new([{}])
    event = AnalyticsEvent.new(name: 'page_view', page: 'equipment_details', browser: 'Safari', platform: 'iOS', occurred_at: Time.current)
    client.track(event, AnalyticsVisitor.new(token: '0123456789abcdef'))
    payload = client.calls.first.last
    assert_equal '0.0.0.0', payload['cip']
    assert_equal 'https://www.freedme.org/analytics-pages/equipment_details', payload['url']
    assert_nil payload['uid']
    assert_nil payload['urlref']
  ensure
    ENV['MATOMO_SITE_ID'] = original
  end
end
