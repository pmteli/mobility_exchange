require "test_helper"

class LaunchPagesTest < ActionDispatch::IntegrationTest
  test "team and support links show contact details" do
    get "/our-team"
    assert_select "h1", text: "Our Team"
    assert_select "main li", count: 7
    assert_select "main a[href='mailto:info@MobilityExchange.org']"
    assert_select "footer a[href='/resources#support']"
    get "/resources"
    assert_select "#support a[href='mailto:inquiry@mobilityexchange.org']"
  end

  test "SMS disclosures match the live program" do
    %w[/sms-consent.html /sms-terms.html].each do |path|
      get path
      assert_response :success
      assert_no_match(/not yet enabled|when live messaging|before real messages|My Activity/, response.body)
      assert_includes response.body, "My Account → SMS Preferences"
      %w[HELP STOP].each { |word| assert_includes response.body, word }
    end
  end

  test "public search and donation entry pages have unique metadata and preserve sign-in" do
    titles = %w[/ /home /equipment /donate-equipment].map do |path|
      get path
      assert_response :success
      assert_select "meta[name=description][content*='Bay Area']", count: 1
      assert_select "a[href='/donate-equipment']"
      assert_select "title", count: 1
      css_select("title").first.text
    end
    assert_equal 4, titles.uniq.size
    assert_select "main a[href='/donate']", text: "Sign in to list equipment"
    get new_listing_path
    assert_redirected_to sign_in_path
  end

  test "each guide has crawlable links, matching structured data and a stable canonical URL" do
    get equipment_index_path
    assert_select ".guide-links a", count: 7
    EquipmentGuide::ALL.each do |slug, guide|
      path = equipment_category_path(slug)
      get path
      assert_response :success
      assert_select "h1", text: /#{Regexp.escape(guide.name)}/
      assert_select "link[rel=canonical][href=?]", "https://www.freedme.org#{path}"
      assert_select "meta[name=robots][content='noindex,nofollow']"
      assert_select ".guide-links a", count: 6
      data = JSON.parse(css_select("script[type='application/ld+json']").first.text)
      assert_equal "CollectionPage", data["@type"]
      assert_equal guide.name, data.dig("breadcrumb", "itemListElement", 1, "name")
      assert_equal guide.description, data["description"]
    end
    get "/equipment/categories/unlisted"
    assert_response :not_found
  end

  test "only production public pages allow indexing" do
    get "/home"
    assert_select "meta[name=robots][content='noindex,nofollow']"
    config = Rails.configuration.x
    previous = config.production_workflows
    begin
      config.production_workflows = true
      sitemap = Nokogiri::XML(Rails.root.join("public/sitemap.xml").read) { |cfg| cfg.strict.nonet }
      paths = %w[/ /home /equipment /donate-equipment /how-it-works /resources /our-team]
      paths += EquipmentGuide::ALL.keys.map { |slug| equipment_category_path(slug) }
      assert_equal paths.map { |path| "https://www.freedme.org#{path}" }, sitemap.css("loc").map(&:text)
      paths.each do |path|
        get path
        assert_response :success
        assert_select "meta[name=robots]", count: 0
      end
      %w[/sign-in /register /staff/sign-in /equipment?query=walker].each do |path|
        get path
        assert_response :success
        assert_select "meta[name=robots][content='noindex,nofollow']"
      end
    ensure
      config.production_workflows = previous
    end
  end
end
