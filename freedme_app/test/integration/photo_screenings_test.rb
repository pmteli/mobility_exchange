require "test_helper"
require Rails.root.join("db/seeds/journeys")
class PhotoScreeningsTest < ActionDispatch::IntegrationTest
  setup do
    load Rails.root.join("db/seeds.rb")
    JourneySeeds.load!
    @donor = Account.find(JourneySeeds.id(1))
    @before = Dir.glob(EquipmentMedia::Photos.root.join('*'))
    @photo = EquipmentMedia::Photos.prepare(upload)
    @path = EquipmentMedia::Photos.path(@photo[:sanitized_object_key])
  end
  teardown do
    (Dir.glob(EquipmentMedia::Photos.root.join('*')) - @before).each { |path| FileUtils.rm_f(path) }
  end
  def upload
    Rack::Test::UploadedFile.new(Rails.root.join('public/simulation/equipment-placeholder.png'), 'image/png')
  end
  def reply(labels=[])
    Aws.config[:rekognition] = {stub_responses: {detect_moderation_labels: {moderation_labels: labels, moderation_model_version: 'test-v7'}}}
  end
  def check
    EquipmentMedia::Moderation.check(@path, @donor)
  end
  test "clean image cached and policy changes invalidate decision" do
    reply
    assert_equal 'accepted', check[:state]
    record=PhotoScreening.last
    assert_equal 1, record.attempts
    reply([{name:'Explicit',confidence:99.0,taxonomy_level:1}])
    assert_equal 'accepted', check[:state]
    assert_equal 1, record.reload.attempts
    ENV['REKOGNITION_POLICY']='reject_explicit'
    assert_equal 'rejected', check[:state]
    assert_equal 2, PhotoScreening.where(account_id:@donor.id).count
  end
  test "adult content is rejected under either legacy policy" do
    reply([{name:'Explicit',confidence:99.0,taxonomy_level:1}])
    assert_equal 'rejected',check[:state]
    ENV['REKOGNITION_POLICY']='reject_explicit'
    reply([{name:'Explicit Nudity',parent_name:'Explicit',confidence:89.0,taxonomy_level:2}])
    assert_equal 'rejected',check[:state]
  end
  test "prohibited content is rejected and retained for moderator review" do
    ENV['REKOGNITION_POLICY']='reject_explicit'
    reply([{name:'Violence',confidence:98.0,taxonomy_level:1}])
    assert_equal 'rejected',check[:state]
    assert_includes check[:message], 'Adult or prohibited content'
    assert_raises(Journeys::Error) { EquipmentMedia::Moderation.enforce_set!([@photo], @donor) }
    assert_equal 'Violence', PhotoScreening.last.labels.first['name']
  end
  test "moderation threshold rejects content even without recognized equipment" do
    moderation = EquipmentMedia::Moderation
    %w[Explicit Violence Drugs Hate\ Symbols].each do |name|
      assert_equal 'rejected', moderation.decision([{name: name, confidence: 60.0}])
    end
    assert_equal 'accepted', moderation.decision([{name: 'Violence', confidence: 59.9}])
    reply([{name:'Explicit',confidence:98.0,taxonomy_level:1}])
    assert_raises(Journeys::Error) { moderation.enforce_set!([@photo], @donor) }
    assert_includes check[:message], 'Adult or prohibited content'
  end
  test "AWS outage cannot be mistaken for pass and retries are throttled" do
    Aws.config[:rekognition]={stub_responses:{detect_moderation_labels:'AccessDeniedException'}}
    assert_equal 'unavailable',check[:state]
    assert_raises(Journeys::Error){check}
    assert_equal 1,PhotoScreening.last.attempts
    assert_raises(Journeys::Error){EquipmentMedia::Moderation.enforce!(@photo,@donor)}
  end
  test "disabled integration blocks unchecked photos" do
    ENV['REKOGNITION_ENABLED']='false'
    assert_equal 'unavailable',check[:state]
    assert_no_difference('PhotoScreening.count'){assert_raises(Journeys::Error){EquipmentMedia::Moderation.enforce!(@photo,@donor)}}
  end
  test "endpoint requires login returns status and removes temporary file" do
    post photo_screenings_path,params:{photo:upload}
    assert_redirected_to sign_in_path
    post sign_in_path,params:{mobile:'5105550101'}
    code=SimulatedSmsMessage.where(template_code:'sign_in_otp',recipient:'+15105550101').order(created_at: :desc).first!.body[/code: (\d+)/,1]
    post verify_sign_in_path,params:{code:code}
    reply
    before=Dir.glob(EquipmentMedia::Photos.root.join('*')).sort
    post photo_screenings_path,params:{photo:upload}
    assert_response :success
    assert_equal 'accepted',response.parsed_body['state']
    assert_equal before,Dir.glob(EquipmentMedia::Photos.root.join('*')).sort
  end
  test "submission cannot bypass rejected preflight" do
    ENV['REKOGNITION_POLICY']='reject_explicit'
    Aws.config[:rekognition] = {stub_responses: {detect_moderation_labels: {moderation_labels: []}, detect_labels: {labels: [{name: 'Person', confidence: 99.0}]}}}
    data={title:'Test walker',description:'Test description',category_id:Category.find_by!(code:'walkers').id,public_locality:'Fremont',condition_code:'good',offer_kind:'gift',pickup_availability:'Library',no_missing_parts_affirmed:'1',fully_functional_affirmed:'1',truthfulness_affirmed:'1',photos:[upload]}
    assert_no_difference('Listing.count'){assert_raises(Journeys::Error){Journeys::Workflow.new(@donor).save_listing!(data)}}
    assert_equal 'rejected',PhotoScreening.last.state
  end
  test "equipment classifier distinguishes recognized unrelated and uncertain photos" do
    classifier = EquipmentMedia::EquipmentClassifier
    assert_equal 'recognized', classifier.classify([{name:'Wheelchair',confidence:90.0}])
    assert_equal 'uncertain', classifier.classify([])
    assert_equal 'uncertain', classifier.classify([{name:'Wheel',confidence:99.0}])
    dog = {name:'Dog',confidence:99.0,instances:[{confidence:99.0,area:0.7}]}
    assert_equal 'unrelated', classifier.classify([dog])
    assert_equal 'uncertain', classifier.classify([dog.merge(instances:[{confidence:99.0,area:0.1}])])
    assert_equal 'uncertain', classifier.classify([dog, {name:'Wheelchair',confidence:60.0}])
    assert_equal 'recognized', classifier.classify([dog, {name:'Crutches',confidence:95.0}])
    assert_equal 'uncertain', classifier.classify([{name:'Chair',confidence:99.0}])
  end
  test "unrelated content is accepted for moderator review and cached" do
    ENV['REKOGNITION_EQUIPMENT_ENABLED']='true'
    Aws.config[:rekognition] = {stub_responses: {
      detect_moderation_labels: {moderation_labels:[],moderation_model_version:'7'},
      detect_labels: {labels:[{name:'Dog',confidence:99.0,instances:[{confidence:99.0,bounding_box:{width:0.9,height:0.9,left:0.0,top:0.0}}]}],label_model_version:'3'}
    }}
    assert_equal 'accepted',check[:state]
    assert_includes check[:message], 'moderator approval'
    assert_equal 1,PhotoScreening.last.attempts
    assert_equal 'recognized', EquipmentMedia::Moderation.enforce!(@photo,@donor)[:equipment_category]
  end
  test "uncertain photos can form a listing alone and AWS failure fails closed" do
    ENV['REKOGNITION_EQUIPMENT_ENABLED']='true'
    Aws.config[:rekognition] = {stub_responses: {detect_moderation_labels:{moderation_labels:[]},detect_labels:{labels:[]}}}
    assert_equal 'accepted',check[:state]
    assert_equal 'recognized', check[:equipment_category]
    assert_includes check[:message], 'moderator approval'
    assert_equal 1, EquipmentMedia::Moderation.enforce_set!([@photo],@donor).size
    PhotoScreening.delete_all
    Aws.config[:rekognition] = {stub_responses: {detect_moderation_labels:{moderation_labels:[]},detect_labels:'AccessDeniedException'}}
    assert_equal 'unavailable',check[:state]
  end

  test "people override recognized equipment and cached rejection blocks submission" do
    ENV['REKOGNITION_EQUIPMENT_ENABLED']='true'
    Aws.config[:rekognition] = {stub_responses: {detect_moderation_labels: {moderation_labels: []}, detect_labels: {labels: [{name: 'Wheelchair', confidence: 99.0}, {name: 'Person', confidence: 98.0}]}}}
    assert_equal 'rejected', check[:state]
    assert_equal 'Please upload photo without people.', check[:message]
    assert_equal 1, PhotoScreening.last.attempts
    assert_raises(Journeys::Error) { EquipmentMedia::Moderation.enforce_set!([@photo], @donor) }
  end
  test "people are rejected even without equipment recognition enabled" do
    Aws.config[:rekognition] = {stub_responses: {detect_moderation_labels: {moderation_labels: []}, detect_labels: {labels: [{name: 'Person', confidence: 90.0}]}}}
    assert_equal 'rejected', check[:state]
    assert_equal 'Please upload photo without people.', check[:message]
  end
  test "person aliases and parent labels are detected regardless of size" do
    moderation = EquipmentMedia::Moderation
    assert moderation.people_present?([{name: 'Portrait', confidence: 90.0, parents: ['Person']}])
    assert moderation.people_present?([{name: 'Human', confidence: 90.0}])
    assert moderation.people_present?([{name: 'Other', confidence: 90.0, aliases: ['Person']}])
    assert_not moderation.people_present?([{name: 'Wheelchair', confidence: 99.0}])
    assert_not moderation.people_present?([{name: 'Person', confidence: 54.0}])
  end
  test "person detection failure blocks screening even with equipment check disabled" do
    Aws.config[:rekognition] = {stub_responses: {detect_moderation_labels: {moderation_labels: []}, detect_labels: 'AccessDeniedException'}}
    assert_equal 'unavailable', check[:state]
  end

  test "relaxed recognition accepts walker labels and wheeled frames but not wheels alone" do
    classifier = EquipmentMedia::EquipmentClassifier
    labels = [{name: 'Carriage', confidence: 91.834}, {name: 'Wheel', confidence: 89.532}, {name: 'Wagon', confidence: 86.715}, {name: 'E-scooter', confidence: 68.312}]
    assert_equal 'recognized', classifier.classify(labels)
    assert_equal 'recognized', classifier.classify([{name: 'Walker', confidence: 72.0}])
    assert_equal 'uncertain', classifier.classify([{name: 'Wheel', confidence: 99.0}])
    assert_equal 'uncertain', classifier.classify([{name: 'Carriage', confidence: 99.0}])
    assert_equal 'uncertain', classifier.classify([{name: 'Carriage', confidence: 84.0}, {name: 'Wheel', confidence: 99.0}])
    assert_equal 'unrelated', classifier.classify(labels + [{name: 'Car', confidence: 99.0, instances: [{confidence: 99.0, area: 0.9}]}])
  end
  test "relaxed wheeled frame passes screening but people still reject it" do
    ENV['REKOGNITION_EQUIPMENT_ENABLED']='true'
    labels = [{name: 'Carriage', confidence: 91.834}, {name: 'Wheel', confidence: 89.532}]
    Aws.config[:rekognition] = {stub_responses: {detect_moderation_labels: {moderation_labels: []}, detect_labels: {labels: labels}}}
    assert_equal 'accepted', check[:state]
    assert_equal 'recognized', check[:equipment_category]
    assert_equal 'recognized', EquipmentMedia::Moderation.enforce_set!([@photo], @donor).first[:equipment_category]
    PhotoScreening.delete_all
    Aws.config[:rekognition] = {stub_responses: {detect_moderation_labels: {moderation_labels: []}, detect_labels: {labels: labels + [{name: 'Person', confidence: 98.0}]}}}
    assert_equal 'rejected', check[:state]
    assert_equal 'Please upload photo without people.', check[:message]
  end

  test "unrecognized photos create pending listings requiring moderator approval" do
    ENV['REKOGNITION_EQUIPMENT_ENABLED']='true'
    Aws.config[:rekognition] = {stub_responses: {detect_moderation_labels:{moderation_labels:[]},detect_labels:{labels:[]}}}
    data={title:'Walker detail',description:'Test description',category_id:Category.find_by!(code:'walkers').id,public_locality:'Fremont',condition_code:'good',offer_kind:'gift',no_missing_parts_affirmed:'1',fully_functional_affirmed:'1',truthfulness_affirmed:'1',photos:[upload]}
    listing=Journeys::Workflow.new(@donor).save_listing!(data)
    assert_equal 'pending_review',listing.status
    assert_equal 1,ListingPhoto.where(revision_id:listing.current_revision_id).count
    Journeys::Workflow.new(Account.find(JourneySeeds.id(5))).review!(listing.id,'approve','')
    assert_not_equal 'pending_review',listing.reload.status
  end
  test "both reported walker label sets are recognized for moderator review" do
    [[{name:'E-scooter',confidence:87.1289},{name:'Wheel',confidence:61.8616}],
     [{name:'E-scooter',confidence:74.4706},{name:'Chair',confidence:60.035}]].each do |labels|
      PhotoScreening.delete_all
      Aws.config[:rekognition] = {stub_responses: {detect_moderation_labels:{moderation_labels:[]},detect_labels:{labels:labels}}}
      assert_equal 'accepted', check[:state]
      assert_equal 'recognized', EquipmentMedia::Moderation.enforce_set!([@photo],@donor).first[:equipment_category]
    end
  end
  test "food rejection uses names aliases and parents with a confidence threshold" do
    moderation = EquipmentMedia::Moderation
    %w[Food Fruit Fruits Vegetable Vegetables Bread Dessert].each do |name|
      assert moderation.food_present?([{name: name, confidence: 80.0}]), name
    end
    assert moderation.food_present?([{name: 'Apple', confidence: 98.0, parents: ['Fruit', 'Food']}])
    assert moderation.food_present?([{name: 'Other', confidence: 95.0, aliases: ['Food']}])
    assert_not moderation.food_present?([{name: 'Food', confidence: 79.9}])
    assert_not moderation.food_present?([{name: 'Dining Table', confidence: 99.0, parents: ['Furniture']}, {name: 'Plant', confidence: 99.0}])
  end
  test "food blocks cached checks and listing submission regardless of equipment recognition setting" do
    ['true', 'false'].each do |enabled|
      ENV['REKOGNITION_EQUIPMENT_ENABLED']=enabled
      Aws.config[:rekognition] = {stub_responses: {detect_moderation_labels: {moderation_labels: []}, detect_labels: {labels: [{name: 'Pizza', confidence: 99.0, parents: [{name: 'Food'}]}, {name: 'Walker', confidence: 99.0}]}}}
      assert_equal 'rejected', check[:state]
      assert_includes check[:message], 'fruits, vegetables or other food items'
      assert_nil check[:equipment_category]
      assert_equal 1, PhotoScreening.order(:created_at).last.attempts
      assert_raises(Journeys::Error) { EquipmentMedia::Moderation.enforce_set!([@photo], @donor) }
      data={title:'Test walker',description:'Test description',category_id:Category.find_by!(code:'walkers').id,public_locality:'Fremont',condition_code:'good',offer_kind:'gift',no_missing_parts_affirmed:'1',fully_functional_affirmed:'1',truthfulness_affirmed:'1',photos:[upload]}
      assert_no_difference('Listing.count') { assert_raises(Journeys::Error) { Journeys::Workflow.new(@donor).save_listing!(data) } }
    end
  end

end
