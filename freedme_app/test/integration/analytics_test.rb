require 'test_helper'
class AnalyticsTest < ActionDispatch::IntegrationTest
  setup do
    @previous = ENV['ANALYTICS_ENABLED']
    ENV['ANALYTICS_ENABLED'] = 'true'
  end
  teardown { ENV['ANALYTICS_ENABLED'] = @previous }
  test 'tracking defaults on but global disable still prevents collection' do
    get '/analytics/context'
    assert_equal true, response.parsed_body['enabled']
    assert_difference('AnalyticsEvent.count', 1) { post '/analytics/events', params: {name: 'page_view', page: 'home', key: SecureRandom.uuid} }
    ENV['ANALYTICS_ENABLED'] = 'false'
    post '/analytics/consent', params: {choice: 'accept'}
    get '/analytics/context'
    assert_equal false, response.parsed_body['enabled']
  end
  test 'allowlisted events deduplicate without storing submitted private data' do
    post '/analytics/consent', params: {choice: 'accept'}
    get '/analytics/context'
    assert_equal true, response.parsed_body['enabled']
    key = SecureRandom.uuid
    assert_difference('AnalyticsEvent.count', 1) do
      post '/analytics/events', params: {name: 'page_view', page: 'home', key: key, email: 'private@example.test', url: '/identity-documents/secret?token=secret'}, headers: {'User-Agent' => 'Mozilla/5.0 (iPhone) Mobile Safari/605'}
      travel 1.second
      post '/analytics/events', params: {name: 'page_view', page: 'home', key: key}
    end
    e = AnalyticsEvent.order(:occurred_at).last
    assert_equal 'mobile', e.device
    assert_not_includes e.attributes.to_json, 'secret'
    assert_not_includes e.attributes.to_json, 'private@'
    travel 1.second
    assert_no_difference('AnalyticsEvent.count') { post '/analytics/events', params: {name: 'handoff_confirmed', page: 'home', key: SecureRandom.uuid} }
    assert_response :unprocessable_entity
    post '/analytics/events', params: {name: 'page_view', page: '/identity-documents/secret', key: SecureRandom.uuid}
    assert_response :unprocessable_entity
  end
  test 'decline and browser signals prevent default tracking' do
    get '/analytics/context', headers: {'Sec-GPC' => '1'}
    assert_equal false, response.parsed_body['enabled']
    get '/analytics/context', headers: {'DNT' => '1'}
    assert_equal false, response.parsed_body['enabled']
    get '/analytics/context'
    post '/analytics/consent', params: {choice: 'decline'}
    get '/analytics/context'
    assert_equal false, response.parsed_body['enabled']
    assert_no_difference('AnalyticsEvent.count') { post '/analytics/events', params: {name: 'page_view', page: 'home', key: SecureRandom.uuid} }
    post '/analytics/consent', params: {choice: 'accept'}
    get '/analytics/context'
    assert_equal true, response.parsed_body['enabled']
  end
  test 'administrator dashboard is not public' do
    get '/admin/analytics'
    assert_response :forbidden
  end
end
