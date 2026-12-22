require 'test_helper'
require Rails.root.join('db/seeds/journeys')

class PhotoBackgroundsTest < ActionDispatch::IntegrationTest
  setup do
    load Rails.root.join('db/seeds.rb')
    JourneySeeds.load!
    @moderator = Account.find(JourneySeeds.id(5))
    @donor = Account.find(JourneySeeds.id(1))
    @listing = Listing.find(JourneySeeds.id(1000))
    @key = "#{SecureRandom.uuid}.jpg"
    FileUtils.mkdir_p(EquipmentMedia::Photos.root)
    FileUtils.cp(Rails.root.join('public/simulation/equipment-placeholder.png'), EquipmentMedia::Photos.path(@key))
    @photo = ListingPhoto.create!(revision_id: @listing.current_revision_id, slot: 1, sanitized_object_key: @key,
      mime_type: 'image/jpeg', byte_size: 100, metadata_stripped_at: Time.current, state: 'processing')
    @png = File.binread(Rails.root.join('public/simulation/equipment-placeholder.png'))
    @enabled = ENV['BACKGROUND_REMOVAL_ENABLED']
    ENV['BACKGROUND_REMOVAL_ENABLED'] = 'true'
  end
  teardown do
    FileUtils.rm_f(EquipmentMedia::Photos.path(@key))
    ENV['BACKGROUND_REMOVAL_ENABLED'] = @enabled
  end

  test 'moderator queues once previews applies and restores without changing original or screening' do
    login_staff_account(@moderator)
    assert_difference 'PhotoBackgroundEdit.count', 1 do
      2.times { patch photo_background_path(@photo), params: {operation: 'remove'} }
    end
    edit = PhotoBackgroundEdit.find_by!(listing_photo_id: @photo.id)
    assert_equal 'queued', edit.state
    edit.update!(state: 'ready', png_data: @png)
    get photo_background_path(@photo)
    assert_response :success
    assert_select 'button', text: 'Apply background removal'
    get equipment_photo_path(@photo, version: 'preview')
    assert_response :success
    assert_equal 'image/png', response.media_type
    patch photo_background_path(@photo), params: {operation: 'apply'}
    get equipment_photo_path(@photo)
    assert_equal 'image/png', response.media_type
    assert edit.reload.applied?
    patch photo_background_path(@photo), params: {operation: 'restore'}
    refute edit.reload.applied?
    get equipment_photo_path(@photo)
    assert_equal 'image/jpeg', response.media_type
    assert_equal @key, @photo.reload.sanitized_object_key
    assert_equal 'processing', @photo.state
    assert File.exist?(EquipmentMedia::Photos.path(@key))
  end

  test 'non moderators cannot edit or see private previews' do
    assert_raises(Journeys::Error) { EquipmentMedia::BackgroundRemoval.change!(@donor, @photo, 'remove') }
    patch photo_background_path(@photo), params: {operation: 'remove'}
    assert_redirected_to sign_in_path
    get equipment_photo_path(@photo, version: 'preview')
    assert_response :not_found
    assert_equal 0, PhotoBackgroundEdit.count
  end

  test 'apply requires ready preview and copied photos retain reversible edits' do
    assert_raises(Journeys::Error) { EquipmentMedia::BackgroundRemoval.change!(@moderator, @photo, 'apply') }
    edit = PhotoBackgroundEdit.create!(listing_photo_id: @photo.id, state: 'ready', png_data: @png, applied: true)
    copy = ListingPhoto.create!(**EquipmentMedia::Photos.copy(@photo), revision_id: @photo.revision_id, slot: 2)
    assert PhotoBackgroundEdit.find_by!(listing_photo_id: copy.id).applied?
    assert_equal @png, PhotoBackgroundEdit.find_by!(listing_photo_id: copy.id).png_data
    PhotoBackgroundEdit.find_by!(listing_photo_id: copy.id).update!(applied: false)
    restored_copy = ListingPhoto.create!(**EquipmentMedia::Photos.copy(copy), revision_id: copy.revision_id, slot: 3)
    refute PhotoBackgroundEdit.exists?(listing_photo_id: restored_copy.id)
    @photo.destroy!
    refute PhotoBackgroundEdit.exists?(id: edit.id)
    assert PhotoBackgroundEdit.exists?(listing_photo_id: copy.id)
  end

  test 'disabled processor does not enqueue or alter original' do
    ENV['BACKGROUND_REMOVAL_ENABLED'] = 'false'
    assert_raises(Journeys::Error) { EquipmentMedia::BackgroundRemoval.change!(@moderator, @photo, 'remove') }
    assert_equal 0, PhotoBackgroundEdit.count
  end

  test 'worker saves preview only and failures can be retried' do
    edit = EquipmentMedia::BackgroundRemoval.change!(@moderator, @photo, 'remove')
    original = EquipmentMedia::BackgroundRemoval.method(:process)
    png = @png
    EquipmentMedia::BackgroundRemoval.define_singleton_method(:process) { |_| png }
    EquipmentMedia::BackgroundRemoval.run_one!
    assert_equal 'ready', edit.reload.state
    refute edit.applied?
    assert_equal @png, edit.png_data
    edit.update!(state: 'queued', png_data: nil)
    EquipmentMedia::BackgroundRemoval.define_singleton_method(:process) { |_| raise IOError }
    EquipmentMedia::BackgroundRemoval.run_one!
    assert_equal 'failed', edit.reload.state
    EquipmentMedia::BackgroundRemoval.change!(@moderator, @photo, 'remove')
    assert_equal 'queued', edit.reload.state
    assert_equal @key, @photo.reload.sanitized_object_key
  ensure
    EquipmentMedia::BackgroundRemoval.define_singleton_method(:process, original) if original
  end
end
