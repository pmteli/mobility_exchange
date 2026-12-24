require "test_helper"
require Rails.root.join("db/seeds/journeys")

class LiveJourneysTest < ActionDispatch::IntegrationTest
  setup do
    load Rails.root.join("db/seeds.rb")
    JourneySeeds.load!
    @donor = Account.find(JourneySeeds.id(1))
    @recipient = Account.find(JourneySeeds.id(3))
    @moderator = Account.find(JourneySeeds.id(5))
    @listing = Listing.find(JourneySeeds.id(1000))
  end
  def login(n)
    return login_staff_account(Account.find(JourneySeeds.id(n))) if Staff::Authentication.staff?(Account.find(JourneySeeds.id(n)))
    delete sign_out_path
    post sign_in_path, params: {mobile: "+1510555010#{n}"}
    assert_redirected_to verify_sign_in_path
    code = SimulatedSmsMessage.where(recipient: "+1510555010#{n}", template_code: "sign_in_otp").order(created_at: :desc).first!.body[/code: (\d+)/, 1]
    post verify_sign_in_path, params: {code: code}
    assert_response :redirect
  end
  def publish(listing = @listing)
    Journeys::Workflow.new(@moderator).review!(listing.id, "approve", "Fictional test review")
    listing.reload
  end
  def request_item(listing = @listing)
    Journeys::Workflow.new(@recipient).request!(listing.id, consent: "1", outcome: "pass")
  end
  def approve(exchange)
    Journeys::Workflow.new(@donor).change!(exchange.id, "approve", meeting_at: 2.days.from_now.strftime("%Y-%m-%dT12:00"), location: "Sample public library")
  end
  test "unagreed reservation stays open and reminds both participants once after 24 hours" do
    publish
    exchange = request_item
    approve(exchange)
    proposal = HandoffProposal.where(exchange_id: exchange.id).first!
    Journeys::Workflow.new(@recipient).change!(exchange.id, "propose", proposal_id: proposal.id,
      meeting_at: 3.days.from_now.strftime("%Y-%m-%dT12:00"), location: "Another public library")
    reserved_at = exchange.reload.reserved_at
    messages = -> { SimulatedSmsMessage.where(template_code: "pickup_arrangement_reminder") }
    travel_to(reserved_at + 24.hours - 1.second) do
      assert_no_difference -> { messages.call.count } do
        Journeys::PickupArrangementReminders.run!
      end
    end
    travel_to(reserved_at + 24.hours + 1.second) do
      assert_difference -> { messages.call.count }, 2 do
        Journeys::Deadlines.run!
      end
      assert_equal "reserved", exchange.reload.state
      assert_equal "reserved", @listing.reload.status
      assert_equal [@donor.id, @recipient.id].sort, messages.call.pluck(:recipient_account_id).sort
      assert messages.call.all? { |m| m.body.include?("Your reservation remains open") && m.body.include?("/s/requests") }
      assert_no_difference -> { messages.call.count } do
        2.times { Journeys::Deadlines.run! }
      end
      latest = HandoffProposal.where(exchange_id: exchange.id).order(revision: :desc).first!
      Journeys::Workflow.new(@donor).change!(exchange.id, "accept", proposal_id: latest.id)
      assert_equal "ready_for_pickup", exchange.reload.state
    end
  end

  test "agreed pickup does not receive arrangement reminder" do
    publish
    exchange = request_item
    approve(exchange)
    proposal = HandoffProposal.where(exchange_id: exchange.id).first!
    Journeys::Workflow.new(@recipient).change!(exchange.id, "accept", proposal_id: proposal.id)
    travel_to(exchange.reload.reserved_at + 25.hours) do
      assert_no_difference "SimulatedSmsMessage.where(template_code: 'pickup_arrangement_reminder').count" do
        Journeys::PickupArrangementReminders.run!
      end
    end
  end

  [1, 3].each do |actor_number|
    test "participant #{actor_number} can propose first pickup for reserved equipment" do
      publish
      exchange = request_item
      offered_at = Time.current
      exchange.update!(state: "offered", offered_at: offered_at, offer_expires_at: offered_at + 24.hours)
      exchange.update!(state: "reserved", reserved_at: Time.current)
      @listing.update!(status: "reserved")
      login(actor_number)
      get activity_path
      assert_select '#panel-requests .exchange-card-heading + p', text: /Pickup location and time is not yet proposed\./
      get transaction_path(exchange)
      assert_response :success
      assert_select 'button', text: 'Propose meeting location and time'
      post change_transaction_path(exchange), params: { event: "accept" }
      assert_equal 0, HandoffAcceptance.where(exchange_id: exchange.id).count
      assert_difference "HandoffProposal.where(exchange_id: exchange.id).count", 1 do
        post change_transaction_path(exchange), params: { event: "propose",
          meeting_at: 3.days.from_now.strftime("%Y-%m-%dT12:00"), location: "Public library entrance" }
      end
      assert_redirected_to transaction_path(exchange)
      assert_equal "reserved", exchange.reload.state
      proposal = HandoffProposal.where(exchange_id: exchange.id).first!
      assert_equal Account.find(JourneySeeds.id(actor_number)).id, proposal.proposed_by
      assert_raises(Journeys::Error) do
        Journeys::Workflow.new(@recipient).change!(exchange.id, "propose",
          meeting_at: 4.days.from_now.strftime("%Y-%m-%dT12:00"), location: "Another library")
      end
      other = actor_number == 1 ? @recipient : @donor
      Journeys::Workflow.new(other).change!(exchange.id, "accept", proposal_id: proposal.id)
      assert HandoffAcceptance.exists?(proposal_id: proposal.id)
    end
  end

  test "transaction history shows request pickup negotiation and cancellation in order" do
    publish
    exchange = request_item
    approve(exchange)
    proposal = HandoffProposal.where(exchange_id: exchange.id).first!
    Journeys::Workflow.new(@recipient).change!(exchange.id, "accept", proposal_id: proposal.id)
    Journeys::Workflow.new(@recipient).change!(exchange.id, "cancel")
    login(1)
    get transaction_path(exchange)
    assert_response :success
    assert_select '.transaction-history li', count: 6
    assert_select '.transaction-history h3', text: 'Equipment requested'
    assert_select '.transaction-history h3', text: 'Pickup arrangement accepted'
    assert_select '.transaction-history h3', text: 'Request cancelled'
    assert_select '.transaction-history time[datetime]', count: 6
    assert_select '.transaction-history p', text: /Sample public library/
    times = Journeys::TransactionHistory.steps(exchange.reload).map { |step| step[:at] }
    assert_equal times.sort, times
    login(4)
    get transaction_path(exchange)
    refute response.successful?
  end

  test "cancellation summary identifies who cancelled for both participants" do
    publish
    exchange = request_item
    Journeys::Workflow.new(@recipient).change!(exchange.id, "cancel")
    event = ExchangeEvent.find_by!(exchange_id: exchange.id, event_type: "cancelled")
    category = EquipmentConfiguration.find(ListingRevision.find(exchange.revision_id).configuration_id).category.name
    login(1)
    get activity_path
    expected = "#{@recipient.display_name} cancelled the request for your #{category} on #{event.occurred_at.in_time_zone.strftime('%b %-d, %Y')} at #{event.occurred_at.in_time_zone.strftime('%-I:%M %p %Z')}"
    assert_select '#panel-requests .exchange-card-heading + p', text: expected
    assert_select '#panel-requests p', text: /Requested by #{Regexp.escape(@recipient.display_name)} on/
    refute_includes response.body, 'Recipient name unavailable'
    login(3)
    get activity_path
    refute_includes response.body, expected
    title = ListingRevision.find(exchange.revision_id).title
    assert_select '#panel-requests .exchange-card-heading + p', text: /You cancelled your request for #{Regexp.escape(title)} from #{Regexp.escape(@donor.display_name)} on/
    other = Journeys::Workflow.new(Account.find(JourneySeeds.id(4))).request!(@listing.id, consent: "1", outcome: "pass")
    Journeys::Workflow.new(@donor).change!(other.id, "cancel")
    travel 2.minutes do
      login(1)
      get activity_path
      refute_includes response.body, "#{other.requester.display_name} cancelled the request for your"
      assert_select '#panel-requests .exchange-card-heading + p', text: /You cancelled the request \/ offer for your #{Regexp.escape(category)} to #{Regexp.escape(other.requester.display_name)} on/
      login(4)
      get activity_path
      assert_select '#panel-requests .exchange-card-heading + p', text: /#{Regexp.escape(@donor.display_name)} cancelled the request \/ offer for #{Regexp.escape(title)} on/
    end
  end

  test "activity shows newest transaction per equipment without deleting history" do
    publish
    older = request_item
    Journeys::Workflow.new(@recipient).change!(older.id, "cancel")
    newer = travel 1.minute do
      request_item
    end
    login(1)
    get activity_path
    assert_select "#panel-requests a[href='#{transaction_path(newer)}']", count: 1
    assert_select "#panel-requests a[href='#{transaction_path(older)}']", count: 0
    login(3)
    get activity_path
    assert_select "#panel-requests a[href='#{transaction_path(newer)}']", count: 1
    assert_select "#panel-requests a[href='#{transaction_path(older)}']", count: 0
    assert Exchange.exists?(older.id)
    ExchangeDisplayPreference.create!(exchange_id: newer.id, account_id: @recipient.id, hidden_at: Time.current)
    get activity_path
    assert_select "#panel-requests a[href='#{transaction_path(newer)}']", count: 0
    assert_select "#panel-requests a[href='#{transaction_path(older)}']", count: 0
    assert Exchange.exists?(newer.id)
  end

  test "pickup suggestion defaults to current Pacific time when previous proposal has passed" do
    publish
    exchange = request_item
    approve(exchange)
    first = HandoffProposal.find_by!(exchange_id: exchange.id)
    Journeys::Workflow.new(@recipient).change!(exchange.id, "propose", proposal_id: first.id,
      meeting_at: 3.days.from_now.iso8601, location: "Public library")
    proposal = HandoffProposal.where(exchange_id: exchange.id).order(revision: :desc).first!
    login(1)
    get transaction_path(exchange)
    assert_select 'input[name="meeting_at"]' do |inputs|
      assert_equal proposal.meeting_at.in_time_zone("America/Los_Angeles").strftime("%Y-%m-%dT%H:%M"), inputs.first["value"]
    end
    travel_to(proposal.meeting_at + 1.hour) do
      login(1)
      get transaction_path(exchange)
      assert_select 'input[name="meeting_at"]' do |inputs|
        assert_equal Time.current.in_time_zone("America/Los_Angeles").strftime("%Y-%m-%dT%H:%M"), inputs.first["value"]
      end
      assert_equal proposal.meeting_at, proposal.reload.meeting_at
    end
  end

  test "reserved equipment summary distinguishes proposed and agreed pickup" do
    publish
    exchange = request_item
    approve(exchange)
    proposal = HandoffProposal.find_by!(exchange_id: exchange.id)
    flow = Journeys::Workflow.new(@recipient)
    flow.change!(exchange.id, "propose", proposal_id: proposal.id, meeting_at: 3.days.from_now.iso8601, location: "Public library")
    login(1)
    get activity_path
    assert_select '#panel-inventory .badge + p', text: /is reserved by .+\. Last proposed pickup location: Public library on .+ at .+\. Awaiting agreement\./
    refute_includes response.body, "Both parties have agreed upon a meeting location and time."
    login(3)
    get activity_path
    assert_select '#panel-requests .exchange-card-heading + p', text: /is reserved by Maya Patel\. Last proposed pickup location: Public library on .+ at .+\. Awaiting agreement\./
    refute_includes response.body, "Both parties have agreed upon a meeting location and time."
    latest = HandoffProposal.where(exchange_id: exchange.id).order(revision: :desc).first
    Journeys::Workflow.new(@donor).change!(exchange.id, "accept", proposal_id: latest.id)
    get activity_path
    assert_select '#panel-requests .exchange-card-heading + p', text: /is reserved by Maya Patel\. Both parties have agreed upon a meeting location and time\./
  end

  %w[pending offered reserved ready_for_pickup].each do |request_state|
    test "recipient cancellation from #{request_state} releases equipment for another recipient" do
      publish
      exchange = request_item
      approve(exchange) unless request_state == "pending"
      if %w[reserved ready_for_pickup].include?(request_state)
        proposal = HandoffProposal.find_by!(exchange_id: exchange.id)
        Journeys::Workflow.new(@recipient).change!(exchange.id, request_state == "ready_for_pickup" ? "accept" : "propose", proposal_id: proposal.id, meeting_at: 3.days.from_now.iso8601, location: "Public library")
      end
      possession = @listing.reload.last_possession_confirmed_at
      generation = @listing.allocation_generation
      Journeys::Workflow.new(@recipient).change!(exchange.id, "cancel")
      assert_equal "cancelled", exchange.reload.state
      assert_not DisclosureGrant.where(exchange_id: exchange.id, revoked_at: nil).exists?
      assert_equal "available", @listing.reload.status
      assert AvailableListingCard.exists?(id: @listing.id)
      assert_equal possession, @listing.last_possession_confirmed_at
      assert_equal generation + 1, @listing.allocation_generation
      replacement = Journeys::Workflow.new(Account.find(JourneySeeds.id(4))).request!(@listing.id, consent: "1", outcome: "pass")
      assert_equal "pending", replacement.state
      assert_raises(Journeys::Error) { Journeys::Workflow.new(@recipient).change!(exchange.id, "cancel") }
    end
  end

  %w[pending offered reserved ready_for_pickup].each do |request_state|
    test "recipient consent revocation from #{request_state} releases equipment for another recipient" do
      publish
      exchange = request_item
      approve(exchange) unless request_state == "pending"
      if %w[reserved ready_for_pickup].include?(request_state)
        proposal = HandoffProposal.find_by!(exchange_id: exchange.id)
        Journeys::Workflow.new(@recipient).change!(exchange.id, request_state == "ready_for_pickup" ? "accept" : "propose", proposal_id: proposal.id, meeting_at: 3.days.from_now.iso8601, location: "Public library")
      end
      possession = @listing.reload.last_possession_confirmed_at
      generation = @listing.allocation_generation
      Journeys::Workflow.new(@recipient).change!(exchange.id, "revoke")
      assert_equal "cancelled", exchange.reload.state
      assert_equal "revoke", exchange.closure_reason
      assert_not DisclosureGrant.where(exchange_id: exchange.id, revoked_at: nil).exists?
      assert_equal "available", @listing.reload.status
      assert AvailableListingCard.exists?(id: @listing.id)
      assert_equal possession, @listing.last_possession_confirmed_at
      assert_equal generation + 1, @listing.allocation_generation
      replacement = Journeys::Workflow.new(Account.find(JourneySeeds.id(4))).request!(@listing.id, consent: "1", outcome: "pass")
      assert_equal "pending", replacement.state
      assert_raises(Journeys::Error) { Journeys::Workflow.new(@recipient).change!(exchange.id, "revoke") }
    end
  end

  test "recipient cancellation releases reserved loan before handoff" do
    loan = Listing.find(JourneySeeds.id(1004))
    publish(loan)
    exchange = request_item(loan)
    approve(exchange)
    proposal = HandoffProposal.find_by!(exchange_id: exchange.id)
    Journeys::Workflow.new(@recipient).change!(exchange.id, "accept", proposal_id: proposal.id)
    Journeys::Workflow.new(@recipient).change!(exchange.id, "cancel")
    assert_equal "available", loan.reload.status
  end

  [1, 3].each do |participant|
    test "cancellation by participant #{participant} revokes only this request sharing and removes redundant control" do
      publish
      exchange = request_item
      other_listing = Listing.find(JourneySeeds.id(1004))
      publish(other_listing)
      other_exchange = request_item(other_listing)
      assert DisclosureGrant.where(exchange_id: exchange.id, revoked_at: nil).exists?
      other_grants = DisclosureGrant.where(exchange_id: other_exchange.id).map(&:attributes)
      evidence = IdentityEvidence.where(submitted_by: @recipient.id).map(&:attributes)
      login(participant)
      [activity_path, transaction_path(exchange)].each do |path|
        get path
        assert_response :success
        assert_select 'button', text: 'Cancel request / offer'
        assert_select 'input[name="event"][value="revoke"]', count: 0
        assert_includes response.body, 'Cancelling also withdraws the donor’s permission'
        refute_includes response.body, 'This does not revoke'
      end
      post change_transaction_path(exchange), params: {event: 'cancel'}
      assert_response :redirect
      assert_equal 'cancelled', exchange.reload.state
      assert_not DisclosureGrant.where(exchange_id: exchange.id, revoked_at: nil).exists?
      assert_equal other_grants, DisclosureGrant.where(exchange_id: other_exchange.id).map(&:attributes)
      assert_equal evidence, IdentityEvidence.where(submitted_by: @recipient.id).map(&:attributes)
      assert Account.exists?(@recipient.id)
    end
  end

  test "donor cancellation still requires donor reopening" do
    publish
    exchange = request_item
    Journeys::Workflow.new(@donor).change!(exchange.id, "cancel")
    assert_equal "unavailable", @listing.reload.status
    assert_not DisclosureGrant.where(exchange_id: exchange.id, revoked_at: nil).exists?
    assert_raises(ActiveRecord::StatementInvalid) do
      Listing.transaction(requires_new: true) { @listing.update!(status: "available", allocation_generation: @listing.allocation_generation + 1) }
    end
  end

  test "donor sees escaped moderator rejection comment directly below status" do
    comment = 'Replace the blurred photo. <script>alert(1)</script>'
    Journeys::Workflow.new(@moderator).review!(@listing.id, "reject", comment)
    message = SimulatedSmsMessage.where(template_code: "listing_rejected").order(created_at: :desc).first!
    assert_equal "+15105550101", message.recipient
    assert_includes message.body, "Moderator comment: #{comment}"
    assert_includes message.body, "/s/items"
    login(1)
    get activity_path
    assert_response :success
    assert_select '#panel-inventory .badge + p.moderator-comment', text: "Moderator comment: #{comment}"
    assert_select '.moderator-comment script', count: 0
    login(3)
    get activity_path
    assert_select '.moderator-comment', count: 0
  end
  test "blank rejection notes do not display an empty comment block" do
    Journeys::Workflow.new(@moderator).review!(@listing.id, "reject", "")
    message = SimulatedSmsMessage.where(template_code: "listing_rejected").order(created_at: :desc).first!
    refute_includes message.body, "Moderator comment:"
    assert_includes message.body, "was rejected. Review My Activity."
    login(1)
    get activity_path
    assert_select '#panel-inventory .badge', text: 'REJECTED'
    assert_select '.moderator-comment', count: 0
  end
  test "analytics dashboard permits staff but excludes member accounts" do
    [1, 3].each do |member|
      login(member)
      get admin_analytics_path
      assert_response :forbidden
      get activity_path
      assert_select 'a[href="/admin/analytics"]', count: 0
    end
    login(5)
    get admin_analytics_path
    assert_response :success
    assert_select 'h1', 'Website analytics'
    get activity_path
    assert_select 'a[href="/admin/analytics"]', count: 1
    assert_select 'a[href="/admin/privacy/operations"]', count: 0
    AccountRole.create!(account_id: @moderator.id, role: 'administrator')
    get admin_analytics_path
    assert_response :success
  end
  test "activity failures do not redirect back to activity" do
    login(1)
    original = Journeys::Deadlines.method(:run!)
    Journeys::Deadlines.define_singleton_method(:run!) { raise ActiveRecord::StatementInvalid, "test database failure" }
    begin
      get activity_path
      assert_response :service_unavailable
      assert_nil response.headers["Location"]
      assert_includes response.body, "My Activity is temporarily unavailable"
      refute_includes response.body, "test database failure"
    ensure
      Journeys::Deadlines.define_singleton_method(:run!, original)
    end
  end

  test "donors and recipients can disable SMS while simulation is active" do
    [1, 3].each do |number|
      login(number)
      get my_account_path
      assert_select "h2", text: "SMS Preferences"
      assert_select "#sms-preferences form[action=?]", sms_preferences_path
      patch sms_preferences_path, params: {sms_consent: "1"}
      assert_redirected_to my_account_path(anchor: "sms-preferences")
      get my_account_path
      assert_select "#sms-preferences input[name=sms_consent][checked]", count: 1
      patch sms_preferences_path, params: {sms_consent: "0"}
      assert_redirected_to my_account_path(anchor: "sms-preferences")
      get my_account_path
      assert_select "#sms-preferences input[name=sms_consent][checked]", count: 0
      contact = AccountContact.find_by!(account_id: JourneySeeds.id(number), kind: "mobile", revoked_at: nil)
      refute Integrations::SmsConsent.allowed?(contact.lookup_hmac)
    end
  end

  test "equipment back link always returns to the equipment listing" do
    login(5)
    get equipment_path(@listing)
    assert_response :success
    assert_select "a.back[href=?]", equipment_index_path, text: "← Back to equipment"
    login(1)
    get equipment_path(@listing)
    assert_select "a.back[href=?]", equipment_index_path, text: "← Back to equipment"
    publish
    login(3)
    get equipment_path(@listing)
    assert_select "a.back[href=?]", equipment_index_path, text: "← Back to equipment"
    delete sign_out_path
    get equipment_path(@listing)
    assert_select "a.back[href=?]", equipment_index_path, text: "← Back to equipment"
  end

  test "OTP sign-in role permissions and private pages" do
    login(3)
    get activity_path
    assert_response :success
    assert_select "h1", text: "Hello, Maya Patel"
    post review_listing_path(@listing), params: {decision: "approve", reason: "forged"}
    assert_equal "pending_review", @listing.reload.status
    get edit_listing_path(@listing)
    assert_response :redirect
    delete sign_out_path
    get activity_path
    assert_redirected_to sign_in_path
  end
  test "failed and reused OTP codes cannot grant a session" do
    post sign_in_path, params: {mobile: "+15105550103"}
    code = SimulatedSmsMessage.where(template_code: "sign_in_otp").order(created_at: :desc).first!.body[/code: (\d+)/, 1]
    bad = code == "000000" ? "111111" : "000000"
    3.times { post verify_sign_in_path, params: {code: bad}; assert_response :unprocessable_entity }
    post verify_sign_in_path, params: {code: code}
    assert_response :unprocessable_entity
    get activity_path
    assert_redirected_to sign_in_path
  end
  test "gift journey persists proposals identity visibility and exactly one handoff" do
    publish
    exchange = request_item
    approve(exchange)
    login(1)
    get transaction_path(exchange)
    assert_response :success
    assert_includes response.body, "Maya"
    refute_includes response.body, "FICTIONAL ADDRESS"
    proposal = HandoffProposal.find_by!(exchange_id: exchange.id)
    recipient_flow = Journeys::Workflow.new(@recipient)
    recipient_flow.change!(exchange.id, "propose", proposal_id: proposal.id, meeting_at: 3.days.from_now.strftime("%Y-%m-%dT12:00"), location: "Another public library")
    assert_equal "reserved", exchange.reload.state
    latest = HandoffProposal.where(exchange_id: exchange.id).order(revision: :desc).first!
    assert_raises(Journeys::Error) { Journeys::Workflow.new(@donor).change!(exchange.id, "accept", proposal_id: proposal.id) }
    Journeys::Workflow.new(@donor).change!(exchange.id, "accept", proposal_id: latest.id)
    get transaction_path(exchange)
    refute_includes response.body, "Suggest a different day/time or location"
    assert_select 'button[disabled]', text: 'Confirm actual handoff'
    assert_includes response.body, 'You can confirm the actual handoff after the agreed pickup time'
    login(3)
    get transaction_path(exchange)
    refute_includes response.body, "Suggest a different day/time or location"
    assert_select 'button[disabled]', text: 'Confirm actual handoff'
    assert_includes response.body, 'You can confirm the actual handoff after the agreed pickup time'
    travel_to(latest.meeting_at + 1.second) { recipient_flow.change!(exchange.id, "handoff") }
    assert_equal "completed", exchange.reload.state
    assert_equal "donated", @listing.reload.status
    assert_raises(Journeys::Error) { recipient_flow.change!(exchange.id, "handoff") }
    assert_equal 1, ExchangeEvent.where(exchange_id: exchange.id, event_type: "handoff_confirmed").count
    assert SimulatedSmsMessage.where(template_code: "handoff_proposed").exists?
  end
  test "FR023 decline releases the catalog hold for another recipient without renewing the listing" do
    publish
    expiry = @listing.availability_valid_until
    exchange = request_item
    refute AvailableListingCard.exists?(@listing.id)
    Journeys::Workflow.new(@donor).change!(exchange.id, "decline")
    assert_equal "declined", exchange.reload.state
    assert_equal "available", @listing.reload.status
    assert_equal expiry, @listing.availability_valid_until
    assert AvailableListingCard.exists?(@listing.id)
    other = Journeys::Workflow.new(Account.find(JourneySeeds.id(4)))
    assert_equal "pending", other.request!(@listing.id, consent: "1", outcome: "pass").state
    refute AvailableListingCard.exists?(@listing.id)
  end

  test "FR023 explicit unavailable closes the request and keeps equipment off the catalog" do
    publish
    exchange = request_item
    Journeys::Workflow.new(@donor).change!(exchange.id, "unavailable")
    assert_equal "closed_unavailable", exchange.reload.state
    assert_equal "unavailable", @listing.reload.status
    refute AvailableListingCard.exists?(@listing.id)
  end

  test "failed identity and competing request do not notify or allocate twice" do
    publish
    failed = Journeys::Workflow.new(@recipient).request!(@listing.id, consent: "1", outcome: "fail")
    assert_equal "failed", failed.state
    assert_equal 0, Exchange.where(listing_id: @listing.id).count
    refute SimulatedSmsMessage.where(template_code: "request_received").exists?
    exchange = request_item
    other = Journeys::Workflow.new(Account.find(JourneySeeds.id(4)))
    assert_raises(Journeys::Error) { other.request!(@listing.id, consent: "1", outcome: "pass") }
    assert_raises(Journeys::Error) { other.change!(exchange.id, "decline") }
    assert_equal 1, Exchange.where(listing_id: @listing.id).count
  end
  test "loan handoff blocks revoke and allows recipient return before donor reopening" do
    loan = Listing.find(JourneySeeds.id(1004))
    publish(loan)
    exchange = request_item(loan)
    approve(exchange)
    proposal = HandoffProposal.find_by!(exchange_id: exchange.id)
    recipient_flow = Journeys::Workflow.new(@recipient)
    recipient_flow.change!(exchange.id, "accept", proposal_id: proposal.id)
    travel_to(proposal.meeting_at + 1.second) { Journeys::Workflow.new(@donor).change!(exchange.id, "handoff") }
    assert_equal "loaned", exchange.reload.state
    assert_raises(Journeys::Error) { recipient_flow.change!(exchange.id, "cancel") }
    assert_raises(Journeys::Error) { recipient_flow.change!(exchange.id, "revoke") }
    recipient_flow.change!(exchange.id, "return")
    assert_equal "loan_return_confirmed", exchange.reload.retention_end_reason
    donor_flow = Journeys::Workflow.new(@donor)
    assert_raises(Journeys::Error) { donor_flow.change!(exchange.id, "return") }
    assert_equal "unavailable", loan.reload.status
    donor_flow.reopen!(loan.id, "1")
    assert_equal "available", loan.reload.status
  end
  test "deadline migration updates an existing pending request with deferred triggers" do
    publish
    exchange = request_item
    ApplicationRecord.connection.execute("SET CONSTRAINTS ALL IMMEDIATE")
    ApplicationRecord.connection.execute("ALTER TABLE freedme.exchanges DROP CONSTRAINT exchanges_check2")
    exchange.update!(pending_expires_at: exchange.requested_at + 48.hours)
    ApplicationRecord.connection.execute("SET CONSTRAINTS ALL IMMEDIATE")
    ApplicationRecord.connection.execute("ALTER TABLE freedme.exchanges ADD CONSTRAINT exchanges_check2 CHECK (pending_expires_at = requested_at + interval '48 hours') NOT VALID")
    ApplicationRecord.connection.execute("SET CONSTRAINTS ALL DEFERRED")
    require Rails.root.join("db/migrate/20261213000000_expire_pending_requests_after_one_day")
    ExpirePendingRequestsAfterOneDay.new.up
    assert_in_delta 24.hours, exchange.reload.pending_expires_at - exchange.requested_at, 1
    assert_equal "pending", exchange.state
  end

  test "unavailable requests are hidden for both participants without resurfacing older requests" do
    publish
    previous = request_item
    Journeys::Workflow.new(@recipient).change!(previous.id, "cancel")
    travel 2.minutes do
      exchange = request_item
      Journeys::Workflow.new(@donor).change!(exchange.id, "unavailable")
      [1, 3].each do |actor|
        login(actor)
        get activity_path
        assert_response :success
        assert_select '#panel-requests article', count: 0
      end
      assert_equal "closed_unavailable", exchange.reload.state
      assert_equal "cancelled", previous.reload.state
      assert_equal 2, Exchange.where(listing_id: @listing.id).count
    end
  end

  test "completed requests are hidden for both participants and retained for reporting" do
    publish
    exchange = request_item
    approve(exchange)
    proposal = HandoffProposal.find_by!(exchange_id: exchange.id)
    Journeys::Workflow.new(@recipient).change!(exchange.id, "accept", proposal_id: proposal.id)
    travel_to(proposal.meeting_at + 1.second) do
      Journeys::Workflow.new(@donor).change!(exchange.id, "handoff")
      [1, 3].each do |actor|
        login(actor)
        get activity_path
        assert_response :success
        assert_select '#panel-requests article', count: 0
      end
      assert_equal "completed", exchange.reload.state
      assert ExchangeEvent.exists?(exchange_id: exchange.id, event_type: "handoff_confirmed")
      assert Exchange.exists?(id: exchange.id)
    end
  end

  test "donor acceptance of recipient proposal makes pickup ready for both participants" do
    publish
    exchange = request_item
    approve(exchange)
    proposal = HandoffProposal.find_by!(exchange_id: exchange.id)
    Journeys::Workflow.new(@recipient).change!(exchange.id, "propose", proposal_id: proposal.id,
      meeting_at: 3.days.from_now.iso8601, location: "Community library")
    assert_equal "reserved", exchange.reload.state
    assert_raises(ActiveRecord::StatementInvalid) do
      Exchange.transaction(requires_new: true) { exchange.update!(state: "ready_for_pickup") }
    end
    exchange.reload
    latest = HandoffProposal.where(exchange_id: exchange.id).order(revision: :desc).first!
    Journeys::Workflow.new(@donor).change!(exchange.id, "accept", proposal_id: latest.id)
    assert_equal "ready_for_pickup", exchange.reload.state
    [1, 3].each do |actor|
      login(actor)
      get activity_path
      assert_response :success
      assert_select '#panel-requests-active .badge', text: 'READY FOR PICKUP'
      assert_select '#request-history .badge', text: 'READY FOR PICKUP', count: 0
      assert_select '#panel-requests-active button[disabled]', text: 'Confirm actual handoff'
      assert_select '#panel-requests-active summary', text: 'Suggest a different day/time or location', count: 0
      assert_select '#panel-inventory .badge', text: 'READY FOR PICKUP' if actor == 1
    end
  end

  test "active cards offer participant actions inline and return to activity" do
    publish
    exchange = request_item
    login(1)
    get activity_path
    assert_response :success
    assert_select '#panel-requests-active .exchange-card-actions button', text: 'Approve'
    assert_select '#panel-requests-active .exchange-card-actions + .actions a', text: 'View Details'
    assert_select '#panel-requests-active input[name=return_to][value=activity]'
    login(3)
    get activity_path
    assert_select '#panel-requests-active button', text: 'Approve', count: 0
    assert_select '#panel-requests-active button', text: 'Cancel request / offer'
    approve(exchange)
    get activity_path
    assert_select '#panel-requests-active button', text: 'Accept suggested handoff'
    proposal = HandoffProposal.where(exchange_id: exchange.id).order(revision: :desc).first!
    post change_transaction_path(exchange), params: {event: 'accept', proposal_id: proposal.id, return_to: 'activity'}
    assert_redirected_to activity_path(anchor: 'panel-requests')
    assert_equal "ready_for_pickup", exchange.reload.state
    refute AvailableListingCard.exists?(id: exchange.listing_id)
    follow_redirect!
    assert_select "#panel-requests-active .badge", text: "READY FOR PICKUP"
    assert_select '#panel-requests-active button[disabled]', text: 'Confirm actual handoff'
    assert_select '#panel-requests-active summary', text: 'Suggest a different day/time or location', count: 0
    travel_to(proposal.meeting_at + 1.second) do
      login(3)
      get activity_path
      assert_select '#panel-requests-active button:not([disabled])', text: 'Confirm actual handoff'
    end
  end

  test "request status tabs group the latest transaction for both participants" do
    publish
    exchange = request_item
    [1, 3].each do |actor|
      login(actor)
      get activity_path
      assert_response :success
      assert_select '#panel-requests-active article', count: 1
      assert_select '#panel-requests-cancelled article', count: 0
      assert_select '#panel-requests-expired article', count: 0
      assert_select '#tab-requests-active[aria-selected=true]'
    end
    Journeys::Workflow.new(@recipient).change!(exchange.id, "cancel")
    travel 2.minutes do
      [1, 3].each do |actor|
        login(actor)
        get activity_path
        assert_response :success
        assert_select '#panel-requests-active article', count: 0
        assert_select '#panel-requests-cancelled article', count: 1
      end
    end
    replacement = request_item
    travel_to(replacement.pending_expires_at + 1.second) do
      [1, 3].each do |actor|
        login(actor)
        get activity_path
        assert_response :success
        assert_select '#panel-requests-active article', count: 0
        assert_select '#panel-requests-cancelled article', count: 0
        assert_select '#panel-requests-expired article', count: 1
        assert_select '#panel-requests-expired a', text: 'Request Again', count: actor == 3 ? 1 : 0
      end
    end
  end

  test "pending expiry at 24 hours notifies once and releases inventory" do
    publish
    exchange = request_item
    assert_in_delta 24.hours, exchange.pending_expires_at - exchange.requested_at, 1
    travel_to(exchange.pending_expires_at - 1.second) do
      Journeys::Deadlines.run!
      assert_equal "pending", exchange.reload.state
    end
    travel_to(exchange.pending_expires_at + 1.second) do
      assert_difference "SimulatedSmsMessage.where(template_code: 'request_expired', recipient_account_id: @recipient.id).count", 1 do
        Journeys::Deadlines.run!
        Journeys::Deadlines.run!
      end
      assert_equal "expired", exchange.reload.state
      assert_equal "available", @listing.reload.status
      assert AvailableListingCard.exists?(id: @listing.id)
      replacement = Journeys::Workflow.new(Account.find(JourneySeeds.id(4))).request!(@listing.id, consent: "1", outcome: "pass")
      assert_equal "pending", replacement.state
    end
  end

  test "donate page expires overdue offers without failing or duplicating notifications" do
    publish
    exchange = request_item
    offered_at = Time.current
    exchange.update!(state: "offered", offered_at: offered_at, offer_expires_at: offered_at + 24.hours)
    travel_to(offered_at + 24.hours + 1.second) do
      login(1)
      assert_difference "SimulatedSmsMessage.where(template_code: 'request_expired').count", 2 do
        get new_listing_path
        assert_response :success
        get new_listing_path
        assert_response :success
      end
      assert_equal "expired", exchange.reload.state
      assert_equal "unavailable", @listing.reload.status
      assert_equal 1, ExchangeEvent.where(exchange_id: exchange.id, event_type: "expired").count
    end
  end

  test "expiry closure retry and seven day followup" do
    publish
    exchange = request_item
    travel 25.hours do
      Journeys::Deadlines.run!
      assert_equal "expired", exchange.reload.state
      assert_equal "available", @listing.reload.status
      replacement = Journeys::Workflow.new(@recipient).request!(@listing.id, consent: "1", outcome: "pass", retry_id: exchange.id)
      assert ExchangeDisplayPreference.find_by!(exchange_id: exchange.id).hidden_at
      approve(replacement)
      proposal = HandoffProposal.find_by!(exchange_id: replacement.id)
      Journeys::Workflow.new(@recipient).change!(replacement.id, "accept", proposal_id: proposal.id)
      # PostgreSQL's clock is real; explicitly pass the simulated due date to the queue function.
      as_of = replacement.reload.reserved_at + 8.days
      2.times { ApplicationRecord.connection.execute(ApplicationRecord.sanitize_sql_array(["SELECT freedme.enqueue_handoff_followups(?)", as_of])) }
      assert_equal 1, ModeratorTask.where(exchange_id: replacement.id).count
      assert_equal "ready_for_pickup", replacement.reload.state
    end
  end
  test "registration rejects unsupported locations before issuing a code" do
    ["Los Angeles", "90001", "Sacramento", "95814", "Los Angeles · 94536", "Fremont · 90001"].each do |locality|
      assert_no_difference ["Account.count", "AuthChallenge.count", "SimulatedSmsMessage.count"] do
        post register_path, params: {mobile: "5105550199", display_name: "Tester", locality: locality}
      end
      assert_response :unprocessable_entity
      assert_includes response.body, "FreeDME is currently available only for Bay Area, California community members"
    end
  end

  test "registration rechecks location before account creation" do
    pending = Journeys::Authentication.start!(mobile: "5105550199", name: "Tester", locality: "94536", registration: true)
    code = SimulatedSmsMessage.where(recipient: "+15105550199", template_code: "sign_in_otp").order(created_at: :desc).first!.body[/code: (\d+)/, 1]
    pending["locality"] = "90001"
    assert_no_difference "Account.count" do
      assert_raises(Journeys::Error) { Journeys::Authentication.verify!(pending, code) }
    end
    assert_nil AuthChallenge.find(pending["challenge_id"]).consumed_at
  end

  test "verified registration alerts consented moderators once and welcomes the user" do
    Integrations::SmsConsent.grant!(@moderator, key: "registration-alert-test")
    pending = Journeys::Authentication.start!(mobile: "5105550198", name: "New Neighbor", locality: "94536", registration: true, sms_consent: true)
    assert_equal 0, SimulatedSmsMessage.where(template_code: "moderator_registration").count
    code = SimulatedSmsMessage.where(template_code: "sign_in_otp", recipient: "+15105550198").last!.body[/code: (\d+)/, 1]
    account = Journeys::Authentication.verify!(pending, code)
    alert = SimulatedSmsMessage.find_by!(template_code: "moderator_registration", recipient_account_id: @moderator.id)
    assert_includes alert.body, "New Neighbor"
    assert_includes alert.body, "+15105550198"
    assert_equal 1, SimulatedSmsMessage.where(template_code: "registration_welcome", recipient_account_id: account.id).count
    assert_no_difference "SimulatedSmsMessage.count" do
      Integrations::RegistrationAlert.enqueue!(account, phone: "+15105550198")
      assert_raises(Journeys::Error) { Journeys::Authentication.verify!(pending, code) }
    end
    @moderator.update!(status: "restricted")
    assert_no_difference "SimulatedSmsMessage.count" do
      Integrations::RegistrationAlert.enqueue!(@recipient, phone: "+15105550103")
    end
  end

  test "registration alerts skip moderators without SMS consent" do
    assert_no_difference "SimulatedSmsMessage.count" do
      Integrations::RegistrationAlert.enqueue!(@recipient, phone: "+15105550103")
    end
  end

  test "new registration and question answer persist" do
    post register_path, params: {mobile: "5105550111", display_name: "New Tester", locality: "Newark"}
    refute Account.exists?(display_name: "New Tester")
    refute SimulatedSmsMessage.where(template_code: "registration_welcome", recipient: "+15105550111").exists?
    code = SimulatedSmsMessage.where(template_code: "sign_in_otp").order(created_at: :desc).first!.body[/code: (\d+)/, 1]
    post verify_sign_in_path, params: {code: code}
    account = Account.find_by!(display_name: "New Tester")
    welcome = SimulatedSmsMessage.where(template_code: "registration_welcome", recipient: "+15105550111")
    assert_equal 1, welcome.count
    assert_equal "Welcome to FreeDME New Tester. Take the next step to either donate, lend or find a mobility equipment for yourself or your loved ones. Visit #{Integrations::SmsLinks.url("registration_welcome")}", welcome.first!.body
    assert_equal "/s/home", URI.parse(Integrations::SmsLinks.url("registration_welcome")).path
    assert AccountContact.where(account_id: account.id).where.not(verified_at: nil).exists?
    publish
    post equipment_questions_path(@listing), params: {question: "Does it fold?"}
    question = EquipmentQuestion.find_by!(requester_id: account.id)
    Journeys::Workflow.new(@donor).answer!(question.id, "Yes, it folds.")
    get activity_path
    assert_response :success
    assert_includes response.body, "Yes, it folds."
    assert SimulatedSmsMessage.where(template_code: "question_answered").exists?
  end
  test "donor creates and edits listing and moderator publishes through controllers" do
    login(1)
    get new_listing_path
    assert_response :success
    data = { title: "HTTP sample cane", description: "Fictional folding cane", category_id: Category.find_by!(code: "canes").id,
      public_locality: "Fremont", condition_code: "new", offer_kind: "gift", pickup_availability: "Library at noon",
      no_missing_parts_affirmed: "1", fully_functional_affirmed: "1", truthfulness_affirmed: "1" }
    post listings_path, params: {listing: data.merge(title: "")}
    assert_response :unprocessable_entity
    assert_includes response.body, "Fictional folding cane"
    post listings_path, params: {listing: data.merge(photos: [Rack::Test::UploadedFile.new(Rails.root.join("public/simulation/equipment-placeholder.png"), "image/png")])}
    assert_redirected_to activity_path(anchor: "panel-inventory")
    listing = Listing.where(donor_id: @donor.id).newest_first.first!
    assert_equal "pending_review", listing.status
    assert ListingReviewAlert.exists?(account_id: @moderator.id, revision_id: listing.current_revision_id)
    patch update_listing_path(listing), params: {listing: data.merge(title: "Revised sample cane")}
    assert_redirected_to activity_path(anchor: "panel-inventory")
    assert_equal 2, listing.revisions.count
    login(5)
    get activity_path
    assert_response :success
    post review_listing_path(listing), params: {decision: "approve", reason: "Simulation only"}
    assert_equal "available", listing.reload.status
    get equipment_path(listing)
    assert_response :success
    assert_includes response.body, "Revised sample cane"
  end

  test "recipient submits request through controller and outsider cannot view it" do
    publish
    login(3)
    get new_equipment_request_path(@listing)
    assert_response :success
    post equipment_request_path(@listing), params: {consent: "1", outcome: "pass"}
    exchange = Exchange.find_by!(listing_id: @listing.id)
    get transaction_path(exchange)
    assert_response :success
    login(4)
    get transaction_path(exchange)
    assert_response :redirect
    assert_not_includes response.body, "Maya Patel"
  end

  test "sign in and registration forms and endpoints are separate" do
    get sign_in_path
    assert_select "input[name=mobile]", count: 1
    assert_select "input[name=display_name]", count: 0
    assert_select "input[name=locality]", count: 0
    post sign_in_path, params: {mobile: "5105550122", display_name: "Injected name", locality: "Fremont"}
    assert_redirected_to register_path
    assert_nil session[:pending_login]
    follow_redirect!
    assert_select "input[name=mobile][value='5105550122']"
    assert_select "input[name=display_name][required]"
    assert_select "input[name=locality][required]"
    refute Account.exists?(display_name: "Injected name")
    post register_path, params: {mobile: "5105550101", display_name: "Duplicate", locality: "Newark"}
    assert_response :unprocessable_entity
    assert_includes response.body, "already registered"
    refute Account.exists?(display_name: "Duplicate")
    post register_path, params: {mobile: "5105550122", display_name: "", locality: ""}
    assert_response :unprocessable_entity
  end

end
