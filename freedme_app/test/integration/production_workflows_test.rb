require "test_helper"
require Rails.root.join("db/seeds/journeys")

class ProductionWorkflowsTest < ActionDispatch::IntegrationTest
  setup do
    Rails.application.routes.routes.size # Load the regular test routes before toggling the service configuration.
    @previous = Rails.configuration.x.production_workflows
    @keys = %w[SMS_PROVIDER TWILIO_ACCOUNT_SID TWILIO_AUTH_TOKEN TWILIO_VERIFY_SERVICE_SID
               TWILIO_MESSAGING_SERVICE_SID FREEDME_EQUIPMENT_POLICY_ID TEXTRACT_ENABLED FREEDME_PILOT_OPTIONAL_RECALL_DETAILS]
    @old = ENV.to_h.slice(*@keys)
    @keys.each { |key| ENV.delete(key) }
    Rails.configuration.x.production_workflows = true
    load Rails.root.join("db/seeds.rb")
    @before = Dir.glob(EquipmentMedia::Photos.root.join("*"))
  end

  teardown do
    Rails.configuration.x.production_workflows = @previous
    @keys.each { |key| ENV.delete(key) }
    ENV.update(@old)
    (Dir.glob(EquipmentMedia::Photos.root.join("*")) - @before).each { |file| FileUtils.rm_f(file) }
  end

  test "production cannot create fixtures, approve policies or simulate verification" do
    assert Journeys::Support.enabled?
    refute Journeys::Support.test_tools?
    assert_raises(RuntimeError) { JourneySeeds.load! }
    assert_raises(Journeys::Error) { Journeys::LocalPolicy.enable_transaction_fixtures! }
    assert_raises(Journeys::Error) { Journeys::ProductionPolicy.equipment! }
    assert_raises(Journeys::Error) { Journeys::ProductionPolicy.privacy! }
    assert_raises(Journeys::Error) { Journeys::ProductionPolicy.check_loan!("loan") }
    assert_no_difference ["AuthChallenge.count", "SimulatedSmsMessage.count"] do
      post register_path, params: { mobile: "5105550104", display_name: "Test", locality: "Fremont" }
      assert_response :unprocessable_entity
      assert_includes response.body, "temporarily unavailable"
      refute_includes response.body, "LOCAL TEST"
    end
    get "/test-data"
    assert_response :not_found
    Journeys::Deadlines.run!
  end

  def register_member(number)
    client = Object.new
    def client.start_verification(phone) = "VEtest"
    def client.check_verification(sid, code) = sid == "VEtest" && code == "123456"
    pending = Journeys::Authentication.start!(mobile: number, name: "Member", locality: "94536", registration: true, client: client)
    Journeys::Authentication.verify!(pending, "123456", client: client)
  end

  test "production registration, review, verified request and offer use no simulation records" do
    ENV["SMS_PROVIDER"] = "twilio"
    @keys.grep(/TWILIO/).each { |key| ENV[key] = "stub" }
    simulated_before = SimulatedSmsMessage.count
    donor = register_member("5105550191")
    recipient = register_member("5105550192")
    moderator = Account.create!(display_name: "Moderator", public_locality: "Fremont")
    AccountRole.create!(account_id: moderator.id, role: "moderator")
    policy = PolicyVersion.create!(kind: "equipment", version: "1", content_sha256: "a"*64,
      content_object_key: "policy", approved_by: moderator.id, approved_at: 1.day.ago, effective_at: 1.hour.ago)
    ENV["FREEDME_EQUIPMENT_POLICY_ID"] = policy.id
    category = Category.find_by!(code: "walkers")
    EquipmentConfiguration.create!(category_id: category.id, policy_id: policy.id, guidance_policy_id: policy.id, code: "walker", allowed: true)
    ServiceArea.create!(policy_id: policy.id, zip_code: "94536", county: "Alameda", city: "Fremont", donor_eligible: true, recipient_eligible: true)
    owner = Journeys::Workflow.new(donor)
    item = owner.save_listing!(title_hash(category))
    reviewer = Journeys::Workflow.new(moderator)
    assert_raises(Journeys::Error) { reviewer.review!(item.id, "approve", "") }
    reviewer.review!(item.id, "approve", "", recall_source: "https://www.fda.gov/", product: "Model A", cleared: "1")
    assert_equal "Model A", RecallReview.find_by!(revision_id: item.reload.approved_revision_id).product_identification
    other = Category.find_by!(code: "other")
    config = EquipmentConfiguration.create!(category_id: other.id, policy_id: policy.id, code: "other", allowed: true)
    assert_raises(Journeys::Error) { Journeys::ProductionPolicy.configuration!(policy, other.id) }
    config.update!(guidance_policy_id: policy.id)
    bench = owner.save_listing!(title_hash(other).merge(title: "Bath bench", description: "Non-powered transfer bench",
      other_equipment_type: "Transfer bench", other_eligible: "1"))
    ENV["FREEDME_PILOT_OPTIONAL_RECALL_DETAILS"] = "true"
    options = {other_checked: "1", review_category_id: other.id, revision_id: bench.current_revision_id}
    error = assert_raises(Journeys::Error) { reviewer.review!(bench.id, "approve", "", **options) }
    assert_match(/recall/, error.message)
    reviewer.review!(bench.id, "approve", "", **options, recall_source: "", product: " ", cleared: "1")
    review = RecallReview.find_by!(revision_id: bench.reload.approved_revision_id)
    assert_equal ["", "", "no_match", moderator.id], [review.source_url, review.product_identification, review.result, review.reviewer_id]
    assert_equal "Transfer bench", ListingRevision.find(bench.reload.approved_revision_id).other_equipment_type
    requester = Journeys::Workflow.new(recipient)
    assert_raises(Journeys::Error) { requester.request!(item.id, consent: "1", outcome: "pass") }
    ENV["TEXTRACT_ENABLED"] = "true"
    PilotControl.first!.update!(privacy_policy_id: policy.id, evidence_collection_enabled: true)
    assert_raises(Journeys::Error) { requester.request!(item.id, consent: "1", outcome: "pass") }
    fields = {first_name: "Test", last_name: "Recipient", home_address: "Example", zip_code: "94536"}
    upload = IdentityDocumentUpload.create!(account: recipient, listing: item, revision_id: item.approved_revision_id,
      document_kind: "government_id", state: "extracted", fields_ciphertext: IdentityDocuments::Vault.encrypt(fields.to_json),
      image_ciphertext: IdentityDocuments::Vault.encrypt("fixture"), purge_due_at: 7.days.from_now)
    exchange = requester.request!(item.id, consent: "1", outcome: "pass", document_upload: upload)
    owner.change!(exchange.id, "approve", {meeting_at: 1.day.from_now.iso8601, location: "Library"})
    assert_equal "offered", exchange.reload.state
    proposal = HandoffProposal.find_by!(exchange_id: exchange.id)
    requester.change!(exchange.id, "accept", {proposal_id: proposal.id})
    assert_equal "ready_for_pickup", exchange.reload.state
    assert_equal simulated_before, SimulatedSmsMessage.count
    assert SmsDelivery.exists?(recipient_account_id: recipient.id, template_code: "registration_welcome")
    refute PilotControl.first.loans_enabled?
    refute PolicyVersion.exists?(kind: "local_simulation")
  end

  test "only the pilot may omit recall details and clearance remains mandatory" do
    policy = Journeys::ProductionPolicy
    source = "https://www.fda.gov/"
    assert_raises(Journeys::Error) { policy.recall!(source, nil, "1") }
    assert_raises(Journeys::Error) { policy.recall!(nil, "Model A", "1") }
    ENV["FREEDME_PILOT_OPTIONAL_RECALL_DETAILS"] = "true"
    assert_equal({source_url: "", product_identification: ""}, policy.recall!(nil, nil, "1"))
    assert_equal({source_url: source, product_identification: ""}, policy.recall!(source, nil, "1"))
    assert_equal({source_url: "", product_identification: "Model A"}, policy.recall!(" ", " Model A ", "1"))
    assert_raises(Journeys::Error) { policy.recall!(source, "Model A", "0") }
    assert_raises(Journeys::Error) { policy.recall!("http://example.org/", "", "1") }
    assert_raises(Journeys::Error) { policy.recall!("bad URL", "", "1") }
  end

  def title_hash(category)
    {title: "Test walker", description: "Folding walker", category_id: category.id, public_locality: "94536",
     condition_code: "good", offer_kind: "gift", no_missing_parts_affirmed: "1", fully_functional_affirmed: "1",
     truthfulness_affirmed: "1", photos: [Rack::Test::UploadedFile.new(Rails.root.join("public/simulation/equipment-placeholder.png"), "image/png")]}
  end
end
