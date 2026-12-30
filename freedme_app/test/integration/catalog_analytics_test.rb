require 'test_helper'
require Rails.root.join('db/seeds/journeys')

class CatalogAnalyticsTest < ActionDispatch::IntegrationTest
  setup do
    @previous = ENV['ANALYTICS_ENABLED']
    ENV['ANALYTICS_ENABLED'] = 'true'
    load Rails.root.join('db/seeds.rb')
    JourneySeeds.load!
    @moderator = Account.find(JourneySeeds.id(5))
    @listing = Listing.find(JourneySeeds.id(1000))
    Journeys::Workflow.new(@moderator).review!(@listing.id, 'approve', 'Fictional test review')
    get '/analytics/context'
  end
  teardown { ENV['ANALYTICS_ENABLED'] = @previous }

  test "category guides show only eligible equipment within their own category" do
    get equipment_category_path("walkers")
    assert_response :success
    assert_select "article a[href=?]", equipment_path(@listing), minimum: 1
    assert_select "a[href=?]", equipment_index_path(category_id: Category.find_by!(code: "walkers").id)
    get equipment_category_path("canes")
    assert_response :success
    assert_select "article a[href=?]", equipment_path(@listing), count: 0
    assert_select "article a[href=?]", equipment_path(JourneySeeds.id(1001)), count: 0
  end

  def track(name, snapshot = nil)
    post '/analytics/events', params: {name: name, key: SecureRandom.uuid, page: 'equipment', snapshot: snapshot}
  end

  def search(filters)
    get equipment_index_path, params: filters
    assert_response :success
    snapshot = css_select('[data-search-snapshot]').first['data-search-snapshot']
    track('catalog_search', snapshot)
    snapshot
  end

  test 'clicks, private search filters, signed results and dashboard' do
    get equipment_index_path
    assert_select '[data-search-snapshot]', count: 0
    get equipment_index_path, params: {query: 'abc', page: 2}
    assert_select '[data-search-snapshot]', count: 0
    assert_difference('AnalyticsEvent.count', 4) do
      track('page_view')
      Analytics::Collection::CLICKS.each { |name| track(name) }
    end
    card = AvailableListingCard.find(@listing.id)
    snapshot = search(category_id: card.category_id, offer_kind: card.offer_kind)
    result = AnalyticsEvent.find_by!(name: 'catalog_search').search_details
    assert_equal Category.find(card.category_id).name, result['category']
    assert_equal card.offer_kind, result['offer']
    assert_equal AvailableListingCard.where(category_id: card.category_id, offer_kind: card.offer_kind).count, result['total']
    assert_equal [[result['category'], card.offer_kind, result['total']]], result['results']
    assert_no_difference('AnalyticsEvent.count') do
      track('catalog_search', snapshot)
      track('catalog_search', 'fake')
      assert_response :unprocessable_entity
    end
    search(query: 'personal@example.test')
    assert_not_includes AnalyticsEvent.all.to_json, 'personal@example.test'
    travel 31.minutes
    assert_equal [0, 0, 1, 1], Analytics::SearchVisits.summary(AnalyticsEvent.all)
    login_staff_account(@moderator)
    get admin_analytics_path
    assert_response :success
    assert_select 'td', text: 'No matches'
    assert_select 'td', text: 'Request Equipment'
    assert_includes response.body, '1 visitor left without submitting'
  end

  test 'search survives sign in and only committed requests convert the visit' do
    search(query: '')
    track('request_equipment_click')
    assert_equal [0, 1, 0, 0], Analytics::SearchVisits.summary(AnalyticsEvent.all)
    post sign_in_path, params: {mobile: '+15105550103'}
    code = SimulatedSmsMessage.where(recipient: '+15105550103', template_code: 'sign_in_otp').order(created_at: :desc).first!.body[/code: (\d+)/, 1]
    post verify_sign_in_path, params: {code: code}
    get '/analytics/context'
    travel 1.second
    post equipment_request_path(@listing), params: {consent: '1', outcome: 'pass'}
    assert_equal [1, 0, 0, 0], Analytics::SearchVisits.summary(AnalyticsEvent.all)
    travel 31.minutes
    search(query: 'walker')
    travel 30.minutes
    assert_equal [1, 0, 1, 1], Analytics::SearchVisits.summary(AnalyticsEvent.all)
  end

  test 'privacy signals prevent search snapshots and clicks' do
    get equipment_index_path, params: {query: 'walker'}, headers: {'DNT' => '1'}
    assert_select '[data-search-snapshot]', count: 0
    post '/analytics/consent', params: {choice: 'decline'}
    get equipment_index_path, params: {query: 'walker'}
    assert_select '[data-search-snapshot]', count: 0
    assert_no_difference('AnalyticsEvent.count') { track('donate_equipment_click') }
  end
end
