require "test_helper"
require Rails.root.join("db/seeds/journeys")

class ListingRemovalTest < ActionDispatch::IntegrationTest
  setup do
    load Rails.root.join("db/seeds.rb")
    JourneySeeds.load!
    @donor = Account.find(JourneySeeds.id(1))
    @recipient = Account.find(JourneySeeds.id(3))
    @listing = Listing.find(JourneySeeds.id(1000))
  end

  def publish
    Journeys::Workflow.new(Account.find(JourneySeeds.id(5))).review!(@listing.id, "approve", "Test")
  end

  test "donor deletes submitted listing and all revisions and photos" do
    revisions = @listing.revisions.pluck(:id)
    Journeys::ListingRemoval.delete!(@donor, @listing.id)
    refute Listing.exists?(@listing.id)
    refute ListingRevision.where(id: revisions).exists?
    refute ListingPhoto.where(revision_id: revisions).exists?
    refute ListingReviewAlert.where(revision_id: revisions).exists?
  end

  test "approved unrequested listing can be permanently deleted" do
    publish
    Journeys::ListingRemoval.delete!(@donor, @listing.id)
    refute AvailableListingCard.exists?(@listing.id)
    refute Listing.exists?(@listing.id)
  end

  test "another member cannot withdraw or delete equipment" do
    assert_raises(Journeys::Error) { Journeys::ListingRemoval.delete!(@recipient, @listing.id) }
    assert_raises(Journeys::Error) { Journeys::ListingRemoval.withdraw!(@recipient, @listing.id) }
    assert Listing.exists?(@listing.id)
  end

  test "withdraw removes from browsing and donor may reopen approved equipment" do
    publish
    Journeys::ListingRemoval.withdraw!(@donor, @listing.id)
    assert_equal "withdrawn", @listing.reload.status
    refute AvailableListingCard.exists?(@listing.id)
    Journeys::Workflow.new(@donor).reopen!(@listing.id, "1")
    assert AvailableListingCard.exists?(@listing.id)
  end

  test "request history prevents deletion even after recipient cancels" do
    publish
    exchange = Journeys::Workflow.new(@recipient).request!(@listing.id, consent: "1", outcome: "pass")
    assert_raises(Journeys::Error) { Journeys::ListingRemoval.delete!(@donor, @listing.id) }
    assert_raises(Journeys::Error) { Journeys::ListingRemoval.withdraw!(@donor, @listing.id) }
    Journeys::Workflow.new(@recipient).change!(exchange.id, "cancel")
    assert_raises(Journeys::Error) { Journeys::ListingRemoval.delete!(@donor, @listing.id) }
    Journeys::ListingRemoval.withdraw!(@donor, @listing.id)
    assert Exchange.exists?(exchange.id)
  end

  test "withdraw button is disabled during an active request and enabled after cancellation" do
    publish
    exchange = Journeys::Workflow.new(@recipient).request!(@listing.id, consent: "1", outcome: "pass")
    post sign_in_path, params: {mobile: "+15105550101"}
    code = SimulatedSmsMessage.where(recipient: "+15105550101", template_code: "sign_in_otp").order(created_at: :desc).first!.body[/code: (\d+)/, 1]
    post verify_sign_in_path, params: {code: code}
    get activity_path
    assert_response :success
    assert_select 'form[action=?] button[disabled]', withdraw_listing_path(@listing), text: 'Withdraw Equipment'
    assert_select "#withdraw-help-#{@listing.id}", text: /Equipment cannot be withdrawn while a request is active/
    post withdraw_listing_path(@listing)
    assert_equal 'pending', exchange.reload.state
    refute_equal 'withdrawn', @listing.reload.status
    Journeys::Workflow.new(@recipient).change!(exchange.id, "cancel")
    get activity_path
    assert_select 'form[action=?] button:not([disabled])', withdraw_listing_path(@listing), text: 'Withdraw Equipment'
    assert_select "#withdraw-help-#{@listing.id}", count: 0
  end

  test "questions are preserved by requiring withdrawal instead of deletion" do
    publish
    Journeys::Workflow.new(@recipient).ask!(@listing.id, "Is it folding?")
    assert_raises(Journeys::Error) { Journeys::ListingRemoval.delete!(@donor, @listing.id) }
    assert EquipmentQuestion.where(listing_id: @listing.id).exists?
  end

  test "deletion removes stored photo files" do
    publish
    @listing.reload
    photo = ListingPhoto.find_by!(revision_id: @listing.current_revision_id)
    key = "#{SecureRandom.uuid}.jpg"
    path = EquipmentMedia::Photos.path(key)
    FileUtils.mkdir_p(path.dirname)
    File.binwrite(path, "test image bytes")
    photo.update!(sanitized_object_key: key)
    Journeys::ListingRemoval.delete!(@donor, @listing.id)
    refute File.exist?(path)
  ensure
    FileUtils.rm_f(path) if path
  end

  test "donor must explicitly confirm deletion on My Equipment" do
    post sign_in_path, params: {mobile: "+15105550101"}
    code = SimulatedSmsMessage.where(recipient: "+15105550101", template_code: "sign_in_otp").order(created_at: :desc).first!.body[/code: (\d+)/, 1]
    post verify_sign_in_path, params: {code: code}
    get activity_path
    assert_response :success
    assert_select 'summary', text: 'Delete Equipment'
    assert_select "input#delete_confirmed_#{@listing.id}[required]"
    delete delete_listing_path(@listing)
    assert Listing.exists?(@listing.id)
    delete delete_listing_path(@listing), params: {confirmed: "1"}
    assert_redirected_to activity_path(anchor: "panel-inventory")
    refute Listing.exists?(@listing.id)
  end

  test "submitted revisions remain immutable outside authorized equipment deletion" do
    assert_raises(ActiveRecord::StatementInvalid) do
      ListingRevision.transaction(requires_new: true) { @listing.revisions.delete_all }
    end
  end
end
