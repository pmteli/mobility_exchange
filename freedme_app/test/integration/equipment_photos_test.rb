require "test_helper"
require "tempfile"
require Rails.root.join("db/seeds/journeys")
class EquipmentPhotosTest < ActionDispatch::IntegrationTest
  setup do
    load Rails.root.join("db/seeds.rb")
    JourneySeeds.load!
    @donor = Account.find(JourneySeeds.id(1))
    @other = Account.find(JourneySeeds.id(2))
    @moderator = Account.find(JourneySeeds.id(5))
    @files_before = Dir.glob(EquipmentMedia::Photos.root.join('*'))
    @data = {title: "Photo test walker", description: "Fictional equipment for image tests", category_id: Category.find_by!(code: "walkers").id,
      public_locality: "Fremont", condition_code: "good", offer_kind: "gift",
      no_missing_parts_affirmed: "1", fully_functional_affirmed: "1", truthfulness_affirmed: "1"}
  end
  teardown do
    (Dir.glob(EquipmentMedia::Photos.root.join('*')) - @files_before).each { |p| FileUtils.rm_f(p) }
  end
  def upload
    Rack::Test::UploadedFile.new(Rails.root.join("public/simulation/equipment-placeholder.png"), "image/png")
  end
  def create_listing(count = 1)
    Journeys::Workflow.new(@donor).save_listing!(@data.merge(photos: Array.new(count) { upload }))
  end
  def sign_in(number)
    return login_staff_account(Account.find(JourneySeeds.id(number))) if Staff::Authentication.staff?(Account.find(JourneySeeds.id(number)))
    post sign_in_path, params: {mobile: "510555010#{number}"}
    code = SimulatedSmsMessage.where(template_code: "sign_in_otp", recipient: "+1510555010#{number}").order(created_at: :desc).first!.body[/code: (\d+)/, 1]
    post verify_sign_in_path, params: {code: code}
  end
  test "add and edit offer rear-camera capture without replacing the library input" do
    sign_in(1)
    listing = create_listing
    [new_listing_path, edit_listing_path(listing)].each do |path|
      get path
      assert_response :success
      assert_select 'input[data-equipment-upload][multiple][name="listing[photos][]"]'
      assert_select 'input[data-equipment-camera][accept="image/jpeg,image/png,.jpg,.jpeg,.png"]', count: 1
      assert_select 'input[data-equipment-upload][accept]', count: 0
      assert_select 'input[data-equipment-upload][capture]', count: 0
      assert_select 'input[data-equipment-camera][capture="environment"]', count: 1
      assert_select 'input[data-equipment-camera][name]', count: 0
      assert_select 'button[type="button"][data-equipment-camera-button]', text: /Take Photo/
    end
  end

  test "production offers only approved categories and guides rollator donors on stale submissions" do
    previous = Rails.configuration.x.production_workflows
    original_policy = ENV["FREEDME_EQUIPMENT_POLICY_ID"]
    sign_in(1)
    Rails.configuration.x.production_workflows = true
    ENV.delete("FREEDME_EQUIPMENT_POLICY_ID")
    get new_listing_path
    assert_select "p[role=alert]", /try again later/
    assert_select "select#listing_category_id", count: 0

    policy = PolicyVersion.create!(kind: "equipment", version: "rollators", content_sha256: "a"*64,
      content_object_key: "policy", approved_by: @moderator.id, approved_at: 1.day.ago, effective_at: 1.hour.ago)
    ENV["FREEDME_EQUIPMENT_POLICY_ID"] = policy.id
    EquipmentConfiguration.create!(category_id: @data[:category_id], policy_id: policy.id,
      guidance_policy_id: policy.id, code: "walker", allowed: true)
    get new_listing_path
    assert_response :success
    assert_select "select#listing_category_id option", count: 2
    assert_select "option[value=?]", @data[:category_id], text: "Walkers (including adult rollators)"
    other = Category.find_by!(code: "other")
    assert_no_difference("Listing.count") do
      post listings_path, params: {listing: @data.merge(category_id: other.id, photos: [upload])}
    end
    assert_response :unprocessable_entity
    assert_includes response.body, "For an adult rollator, choose Walkers."
    assert_select "select#listing_category_id option[value=?]", other.id, count: 0
    assert_select 'input#listing_title[value="Photo test walker"]'
  ensure
    ENV["FREEDME_EQUIPMENT_POLICY_ID"] = original_policy
    Rails.configuration.x.production_workflows = previous
  end

  test "Other requires a specific type and confirmation, then permits moderator reclassification" do
    other = Category.find_by!(code: "other")
    flow = Journeys::Workflow.new(@donor)
    data = @data.merge(category_id: other.id, other_eligible: "1", other_equipment_type: "Adult rollator", photos: [upload])
    assert_no_difference "Listing.count" do
      [{other_eligible: "0"}, {other_equipment_type: ""}, {other_equipment_type: "Other"},
       {other_equipment_type: "Contact me @example.org"}, {other_equipment_type: "Electric scooter"},
       {title: "Powered chair"}].each do |bad|
        assert_raises(Journeys::Error) { flow.save_listing!(data.merge(bad)) }
      end
    end
    item = flow.save_listing!(data)
    original = ListingRevision.find(item.current_revision_id)
    assert_equal "pending_review", item.status
    assert_nil item.approved_revision_id
    assert_equal "Adult rollator", original.other_equipment_type
    reviewer = Journeys::Workflow.new(@moderator)
    opts = {revision_id: original.id, review_category_id: @data[:category_id]}
    assert_raises(Journeys::Error) { reviewer.review!(item.id, "approve", "", **opts) }
    assert_raises(Journeys::Error) { reviewer.review!(item.id, "approve", "", **opts.merge(revision_id: SecureRandom.uuid), other_checked: "1") }
    sign_in(5)
    get activity_path
    assert_select "form[action='#{review_listing_path(item)}']" do
      assert_select "select[name=review_category_id]"
      assert_select "input[name=other_checked][type=checkbox]"
    end
    post review_listing_path(item), params: opts.merge(decision: "approve", other_checked: "1")
    assert_equal "available", item.reload.status
    published = ListingRevision.find(item.approved_revision_id)
    assert_equal @data[:category_id], published.configuration.category_id
    assert_nil published.other_equipment_type
    assert_equal other.id, original.reload.configuration.category_id
    assert AuditEvent.exists?(action: "listing_reclassified", entity_id: published.id)
  end

  test "moderators can reject Other without confirming eligibility" do
    item = Journeys::Workflow.new(@donor).save_listing!(@data.merge(category_id: Category.find_by!(code: "other").id,
      other_eligible: "1", other_equipment_type: "Transfer bench", photos: [upload]))
    Journeys::Workflow.new(@moderator).review!(item.id, "reject", "Unsuitable item")
    assert_equal "rejected", item.reload.status
  end

  test "pending photos private to donor and moderator then public only after review" do
    listing = create_listing(2)
    message = SimulatedSmsMessage.where(template_code: "listing_submitted", recipient: "+15105550101").order(created_at: :desc).first!
    assert_equal "FreeDME: Thank you for offering Photo test walker to a neighbor. Your listing is under review. You will be notified when it is published. #{Integrations::SmsLinks.url("listing_submitted")}", message.body
    assert_equal "To be arranged after approval.", ListingRevision.find(listing.current_revision_id).pickup_availability
    pending = ListingPhoto.where(revision_id: listing.current_revision_id).first!
    assert_equal "processing", pending.state
    assert_nil pending.original_object_key
    get equipment_photo_path(pending)
    assert_response :not_found
    sign_in(2)
    get equipment_photo_path(pending)
    assert_response :not_found
    delete sign_out_path
    sign_in(1)
    get equipment_photo_path(pending)
    assert_response :success
    assert_equal "image/jpeg", response.media_type
    assert_includes response.headers['Cache-Control'], 'no-store'
    delete sign_out_path
    sign_in(5)
    get equipment_photo_path(pending)
    assert_response :success
    Journeys::Workflow.new(@moderator).review!(listing.id, "approve", "Reviewed all photos for inappropriate content and private data")
    approved = ListingPhoto.where(revision_id: listing.reload.approved_revision_id).order(:slot)
    assert_equal 2, approved.count
    assert approved.all? { |p| p.state == 'approved' && p.content_reviewed_at }
    delete sign_out_path
    get equipment_photo_path(approved.first)
    assert_response :success
    get equipment_photo_path(pending)
    assert_response :not_found
    get equipment_path(listing)
    assert_select '.gallery-thumb', count: 2
    get equipment_index_path
    assert_select "img[src='#{equipment_photo_path(approved.first)}']"
    Journeys::Workflow.new(@donor).save_listing!(@data.merge(title: 'Changed'), id: listing.id)
    get equipment_photo_path(approved.first)
    assert_response :not_found
  end
  test "edit retains removes and replaces photos without changing history" do
    listing = create_listing(2)
    old_revision = listing.current_revision_id
    old = ListingPhoto.where(revision_id: old_revision).order(:slot).to_a
    Journeys::Workflow.new(@donor).save_listing!(@data.merge(remove_photo_ids: [old.first.id], photos: [upload]), id: listing.id)
    photos = ListingPhoto.where(revision_id: listing.reload.current_revision_id).order(:slot).to_a
    assert_equal 2, photos.length
    assert_equal old.last.sanitized_object_key, photos.first.sanitized_object_key
    refute_equal old.first.sanitized_object_key, photos.last.sanitized_object_key
    assert_equal 2, ListingPhoto.where(revision_id: old_revision).count
    assert_raises(Journeys::Error) { Journeys::Workflow.new(@other).save_listing!(@data.merge(photos: [upload]), id: listing.id) }
    assert_raises(Journeys::Error) { Journeys::Workflow.new(@donor).save_listing!(@data.merge(remove_photo_ids: [SecureRandom.uuid]), id: listing.id) }
  end
  test "photo count and corrupt or oversized uploads fail without partial listing or files" do
    flow = Journeys::Workflow.new(@donor)
    assert_no_difference('Listing.count') do
      assert_raises(Journeys::Error) { flow.save_listing!(@data) }
      assert_raises(Journeys::Error) { create_listing(6) }
      Tempfile.create(['invalid', '.png']) do |file|
        file.binmode; file.write("\x89PNG\r\n\x1a\nnot an image".b); file.flush
        invalid = Rack::Test::UploadedFile.new(file.path, 'image/png')
        assert_raises(Journeys::Error) { flow.save_listing!(@data.merge(photos: [upload, invalid])) }
        assert_equal @files_before.sort, Dir.glob(EquipmentMedia::Photos.root.join('*')).sort
        file.truncate(5.megabytes + 1)
        assert_raises(Journeys::Error) { flow.save_listing!(@data.merge(photos: [Rack::Test::UploadedFile.new(file.path, 'image/png')])) }
      end
    end
  end
  test "photo processor distinguishes unreadable, animated and high resolution files safely" do
    Tempfile.create(["private-location", ".png"]) do |file|
      file.binmode
      file.write("\x89PNG\r\n\x1a\nprivate-data".b)
      file.flush
      check_error = lambda do |message|
        error = assert_raises(Journeys::Error) do
          EquipmentMedia::Photos.prepare(Rack::Test::UploadedFile.new(file.path, "image/png"))
        end
        assert_match message, error.message
        refute_includes error.message, "private"
        assert_equal @files_before.sort, Dir.glob(EquipmentMedia::Photos.root.join("*")).sort
      end
      check_error.call(/open this photo/)
      writer = "from PIL import Image; import sys; "
      assert system("python3", "-c", writer + "Image.new('RGB',(8,8)).save(sys.argv[1],save_all=True,append_images=[Image.new('RGB',(8,8),'red')])", file.path)
      check_error.call(/still photo/)
      assert system("python3", "-c", writer + "Image.new('1',(5100,5000)).save(sys.argv[1])", file.path)
      check_error.call(/standard camera mode/)
    end
  end

  test "PNG content is accepted with missing or misleading file metadata" do
    ["walker", "walker.txt"].each do |name|
      file = Rack::Test::UploadedFile.new(Rails.root.join("public/simulation/equipment-placeholder.png"), "text/plain", original_filename: name)
      assert_equal name, file.original_filename
      assert_equal "image/jpeg", EquipmentMedia::Photos.prepare(file).fetch(:mime_type)
    end
  end

  test "metadata removed and orientation applied by actual decoder" do
    Tempfile.create(['metadata', '.jpg']) do |file|
      script = "from PIL import Image; import sys; im=Image.new('RGB',(40,20),'red'); ex=im.getexif(); ex[274]=6; ex[270]='PRIVATE LOCATION'; im.save(sys.argv[1],exif=ex)"
      assert system('python3', '-c', script, file.path)
      result = EquipmentMedia::Photos.prepare(Rack::Test::UploadedFile.new(file.path, 'image/jpeg'))
      path = EquipmentMedia::Photos.path(result[:sanitized_object_key])
      assert system('python3','-c',"from PIL import Image; import sys; im=Image.open(sys.argv[1]); assert im.size==(20,40); assert not im.getexif(); assert 'exif' not in im.info",path.to_s)
      refute_includes File.binread(path), 'PRIVATE LOCATION'
    end
  end
  test "upload errors preserve form values and existing images" do
    sign_in(1)
    post listings_path, params: {listing: @data}
    assert_response :unprocessable_entity
    assert_select 'input#listing_title[value="Photo test walker"]'
    assert_includes response.body, 'between 1 and 5'
    assert_select 'input[type=file][multiple]'
  end
  test "equipment details offer editing only to the owner for editable listings" do
    listing = Listing.where(donor_id: @donor.id, status: 'pending_review').first!
    Journeys::Workflow.new(@moderator).review!(listing.id, 'approve', '')
    get equipment_path(listing)
    assert_response :success
    assert_select "a[href='#{edit_listing_path(listing)}']", count: 0
    sign_in(2)
    get equipment_path(listing)
    assert_select "a[href='#{edit_listing_path(listing)}']", count: 0
    delete sign_out_path
    sign_in(1)
    get equipment_path(listing)
    assert_select "a.button-link[href='#{edit_listing_path(listing)}']", text: 'Edit Equipment'
    get edit_listing_path(listing)
    assert_response :success
    %w[reserved loaned donated].each do |status|
      listing.update!(status: status)
      get equipment_path(listing)
      assert_response :success
      assert_select "a[href='#{edit_listing_path(listing)}']", count: 0
    end
  end

  test "moderator deletes a pending photo and approval publishes only remaining images" do
    listing = create_listing(2)
    old_revision = listing.current_revision_id
    photo = ListingPhoto.where(revision_id: old_revision).order(:slot).first!
    path = EquipmentMedia::Photos.path(photo.sanitized_object_key)
    sign_in(5)
    get activity_path
    assert_select "form[action='#{delete_listing_photo_path(listing, photo_id: photo.id)}']"
    assert_difference('AuditEvent.where(action: "listing_photo_deleted").count', 1) do
      delete delete_listing_photo_path(listing, photo_id: photo.id)
    end
    assert_redirected_to activity_path(review: listing.id, anchor: 'panel-review')
    assert_not_equal old_revision, listing.reload.current_revision_id
    assert_not ListingPhoto.exists?(photo.id)
    assert_not path.exist?
    get equipment_photo_path(photo)
    assert_response :not_found
    remaining = ListingPhoto.where(revision_id: listing.current_revision_id).first!
    assert_equal 1, remaining.slot
    assert_equal 'pending_review', listing.status
    get activity_path
    assert_select "form[action='#{delete_listing_photo_path(listing, photo_id: remaining.id)}'] button[disabled]"
    assert_no_difference('ListingPhoto.count') { delete delete_listing_photo_path(listing, photo_id: remaining.id) }
    assert_match(/at least one/, flash[:alert])
    Journeys::Workflow.new(@moderator).review!(listing.id, 'approve', '')
    assert_equal 1, ListingPhoto.where(revision_id: listing.reload.approved_revision_id).count
  end
  test "photo deletion denies members mismatched listings stale photos and published listings" do
    listing = create_listing(2)
    photo = ListingPhoto.where(revision_id: listing.current_revision_id).first!
    sign_in(1)
    assert_no_difference('ListingPhoto.count') { delete delete_listing_photo_path(listing, photo_id: photo.id) }
    assert_match(/Moderator access/, flash[:alert])
    delete sign_out_path
    sign_in(5)
    @data = @data.merge(title: 'Another photo test walker')
    other_listing = create_listing(2)
    assert_no_difference('ListingPhoto.count') { delete delete_listing_photo_path(other_listing, photo_id: photo.id) }
    assert_match(/no longer part/, flash[:alert])
    Journeys::Workflow.new(@moderator).delete_listing_photo!(listing.id, photo.id)
    assert_raises(Journeys::Error) { Journeys::Workflow.new(@moderator).delete_listing_photo!(listing.id, photo.id) }
    Journeys::Workflow.new(@moderator).review!(other_listing.id, 'approve', '')
    current = ListingPhoto.where(revision_id: other_listing.reload.current_revision_id).first!
    assert_raises(Journeys::Error) { Journeys::Workflow.new(@moderator).delete_listing_photo!(other_listing.id, current.id) }
  end

end
