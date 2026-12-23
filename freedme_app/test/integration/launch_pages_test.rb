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

  test "only production public pages allow indexing" do
    get "/home"
    assert_select "meta[name=robots][content='noindex,nofollow']"
    config = Rails.configuration.x
    previous = config.production_workflows
    begin
      config.production_workflows = true
      %w[/home /equipment /how-it-works /resources /our-team].each do |path|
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
